import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { build, expect, test, disableAccelerators } from './fixtures'
import type { Model } from '../src/runtime'

const script = 'let part = Box(40, 30, 20).translated(x: 3, y: 7, z: 10)'
const formats = ['stl', '3mf', 'step', 'glb', 'pgs', 'pangrupa.json']

test('Inspector edges track folding and keep the selected heading in place', async ({ page }) => {
  await page.setViewportSize({ width: 1440, height: 700 })
  await build(page, script)
  const viewport = page.getByRole('region', { name: 'Inspector sections' })
  const edges = () =>
    viewport.evaluate((el) => {
      const distance = (edge: string) =>
        parseFloat(el.style.getPropertyValue(`--scroll-area-overflow-y-${edge}`))
      return [distance('start'), distance('end')]
    })
  await expect(viewport).not.toHaveCSS('mask-image', 'none')
  await expect.poll(async () => (await edges())[1]).toBeGreaterThan(24)
  const initial = await edges()
  expect(initial[0]).toBe(0)
  await viewport.hover()
  await page.mouse.wheel(0, 36)
  await expect.poll(edges).toEqual([36, initial[1] - 36])
  const heading = viewport.getByRole('button', { name: 'Export files', exact: true })
  const y = () => heading.evaluate((el) => el.getBoundingClientRect().top)
  const before = await y()
  await heading.click()
  await expect.poll(edges).toEqual([0, 0])
  expect(await y()).toBeCloseTo(before + 36, 0)
  await heading.click()
  // Wait for the full scroll range before going to the bottom.
  await expect.poll(edges).toEqual(initial)
  await viewport.evaluate((el) => (el.scrollTop = el.scrollHeight))
  await expect.poll(async () => (await edges())[1]).toBe(0)
  await page.emulateMedia({ forcedColors: 'active' })
  await expect(viewport).toHaveCSS('mask-image', 'none')
})

test('Inspector folds reverse in place and keyboard activation skips motion', async ({ page }) => {
  await build(page, script)
  const groups = page.locator('.inspector-group')
  await expect(groups).toHaveCount(6)
  const first = groups.first()
  const trigger = first.locator('.inspector-trigger')
  const height = () => first.evaluate((el) => el.getBoundingClientRect().height)
  const full = await height()
  const box = (await trigger.boundingBox())!
  await page.mouse.click(box.x + 20, box.y + 15)
  await first.evaluate(async (el) => {
    for (let i = 0; i < 8; i++) {
      const animations = el.getAnimations({ subtree: true })
      const fold = animations.find(
        (a) => a instanceof CSSTransition && a.transitionProperty === 'height',
      )
      if (fold) {
        for (const a of animations) a.pause()
        fold.currentTime = 54
        return
      }
      await new Promise(requestAnimationFrame)
    }
    throw new Error('No height transition')
  })
  expect(await height()).toBeLessThan(full)
  expect(await height()).toBeGreaterThan(box.height)
  await page.mouse.click(box.x + 20, box.y + 15)
  await first.evaluate((el) => el.getAnimations({ subtree: true }).forEach((a) => a.play()))
  await expect.poll(height).toBe(full)
  await expect(first.locator('.inspector-chevron')).toHaveCSS('rotate', '90deg')
  await trigger.press('Enter')
  expect(await height()).toBe(box.height)
  await page.emulateMedia({ reducedMotion: 'reduce' })
  for (const group of await groups.all()) {
    const button = group.locator('.inspector-trigger')
    const open = (await button.getAttribute('aria-expanded')) === 'true'
    await button.click()
    await expect(button).toHaveAttribute('aria-expanded', String(!open))
    await expect(group.locator('.inspector-chevron')).toHaveCSS('transition-duration', '0s')
  }
})

test('downloads the same build and project from the menu and inspector', async ({ page }, info) => {
  await page.getByLabel('Part name').fill('Offset')
  const response = page.waitForResponse('**/api/v1/build')
  await build(page, script)
  const model: Model = await (await response).json()
  expect(model.printability).toMatchObject({
    isWatertight: true,
    components: 1,
    baseContactAreaMM2: 1200,
    overhangFraction: 0,
  })
  const inspector = page.getByRole('complementary', { name: 'Inspector' })
  await expect(inspector).toContainText('Watertight')
  await expect(inspector).toContainText('1,200.0 mm²')
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Select part').click()
  await button('Show script and details').click()
  await expect(inspector).toContainText(model.modelId)
  await expect(inspector).toContainText('Unsaved')
  await expect(inspector).toContainText('Not saved yet')
  await expect(inspector.getByRole('status').locator('time')).toHaveAttribute(
    'datetime',
    new Date(model.builtAt).toISOString(),
  )
  await button('Show measurements and exports').click()
  await expect(button('Select part')).toHaveAttribute('aria-pressed', 'true')
  await button('Save').click()
  await expect(page).toHaveURL(/#\/projects\//)
  const files = new Map<string, Buffer>()
  for (const source of ['menu', 'inspector']) {
    for (const format of formats) {
      if (source === 'menu') await button('Export').click()
      const entry = (
        source === 'menu' ? page.getByRole('menuitem') : inspector.getByRole('button')
      ).filter({ hasText: 'Offset.' + format })
      const pending = page.waitForEvent('download')
      await entry.click()
      const download = await pending
      expect(download.suggestedFilename()).toBe('Offset.' + format)
      const path = join(process.env.PANGRUPA_SHOTS ?? info.outputDir, source + '-Offset.' + format)
      await download.saveAs(path)
      const bytes = await readFile(path)
      if (source === 'menu') files.set(format, bytes)
      else expect(bytes).toEqual(files.get(format))
    }
  }
  expect(files.get('stl')!.readUInt32LE(80)).toBe(12)
  expect(files.get('3mf')!.readUInt32LE(0)).toBe(0x04034b50)
  expect(files.get('step')!.toString()).toContain('SI_UNIT(.MILLI.,.METRE.)')
  expect(files.get('glb')!.readUInt32LE(0)).toBe(0x46546c67)
  const glb = files.get('glb')!
  const scene = JSON.parse(glb.subarray(20, 20 + glb.readUInt32LE(12)).toString())
  expect(scene.nodes[0].matrix).toEqual([
    0.001, 0, 0, 0, 0, 0, -0.001, 0, 0, 0.001, 0, 0, 0, 0, 0, 1,
  ])
  expect(files.get('pgs')!.toString()).toBe(script)
  expect(JSON.parse(files.get('pangrupa.json')!.toString())).toMatchObject({
    name: 'Offset',
    script,
  })
})

test('details retain full-size icons, selectable IDs and single-line timestamps at both panel limits', async ({
  page,
}, info) => {
  await page.evaluate(disableAccelerators)
  const response = page.waitForResponse('**/api/v1/build')
  await build(page, script)
  const model: Model = await (await response).json()
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page).toHaveURL(/#\/projects\//)
  const inspector = page.getByRole('complementary', { name: 'Inspector' })
  const divider = page.getByRole('separator', { name: 'Resize inspector' })
  await inspector.getByRole('button', { name: 'Show script and details' }).click()
  const details = inspector.locator('dl')
  const viewport = inspector.locator('[data-slot=scroll-viewport]')
  const rail = inspector.locator('[data-slot=scrollbar]')
  const header = inspector.locator('header .capsule')
  const checkAlignment = async () => {
    const right = await header.evaluate((el) => el.getBoundingClientRect().right)
    expect(await details.evaluate((el) => el.getBoundingClientRect().right)).toBe(right)
    expect(await viewport.evaluate((el: HTMLElement) => el.offsetWidth - el.clientWidth)).toBe(0)
  }
  await expect(details.locator('code')).toHaveText(model.modelId)
  await expect(details.locator('time')).toHaveCount(2)
  await page.evaluate(() => document.fonts.ready)
  for (const theme of ['light', 'dark']) {
    if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
    for (const width of [280, 420]) {
      const box = (await divider.boundingBox())!
      const x = box.x + box.width / 2
      const y = box.y + box.height / 2
      await page.mouse.move(x, y)
      await page.mouse.down()
      await page.mouse.move(x + (width === 280 ? 160 : -160), y, { steps: 8 })
      await page.mouse.up()
      await expect.poll(async () => Math.round((await inspector.boundingBox())!.width)).toBe(width)
      await expect(details.locator('code')).toHaveCSS('user-select', 'text')
      expect(
        await details
          .locator('dt svg')
          .evaluateAll((icons) => icons.map((icon) => icon.getBoundingClientRect().width)),
      ).toEqual([16, 16, 16, 16])
      expect(
        await details
          .locator('time')
          .evaluateAll((times) => times.map((time) => time.getClientRects().length)),
      ).toEqual([1, 1])
      expect(await details.evaluate((el) => el.scrollWidth - el.clientWidth)).toBe(0)
      await expect(rail).toHaveCount(0)
      await checkAlignment()
      await page.screenshot({
        path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `details-${width}-${theme}.png`),
        animations: 'disabled',
      })
      await page.setViewportSize({ width: 1440, height: 520 })
      await viewport.hover()
      await expect(rail).toHaveCSS('opacity', '1')
      await checkAlignment()
      expect(await rail.evaluate((el) => el.getBoundingClientRect().left)).toBe(
        await header.evaluate((el) => el.getBoundingClientRect().right),
      )
      await page.mouse.wheel(0, 120)
      await expect.poll(() => viewport.evaluate((el) => el.scrollTop)).toBeGreaterThan(0)
      const thumb = (await rail.locator('[data-slot=scroll-thumb]').boundingBox())!
      await page.mouse.move(thumb.x + thumb.width / 2, thumb.y + thumb.height / 2)
      await page.mouse.down()
      await page.mouse.move(thumb.x, thumb.y - 180, { steps: 4 })
      await page.mouse.up()
      await expect.poll(() => viewport.evaluate((el) => el.scrollTop)).toBe(0)
      await page.mouse.move(700, 100)
      await expect(rail).toHaveCSS('opacity', '0')
      if (theme === 'dark' && width === 420) {
        await page.emulateMedia({ forcedColors: 'active', reducedMotion: 'reduce' })
        await expect(rail).toHaveCSS('transition-duration', '0s')
        await expect(rail).toHaveCSS('opacity', '1')
        await page.screenshot({
          path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, 'overflow-contrast.png'),
        })
        await page.emulateMedia({ forcedColors: 'none' })
      }
      await viewport.focus()
      await page.keyboard.press('End')
      await expect
        .poll(() => viewport.evaluate((el) => el.scrollHeight - el.clientHeight - el.scrollTop))
        .toBeLessThan(1)
      await expect(rail).toHaveCSS('opacity', '1')
      await page.screenshot({
        path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `overflow-${width}-${theme}.png`),
        animations: 'disabled',
      })
      await page.setViewportSize({ width: 1440, height: 900 })
    }
  }
})
test('nonmanifold touching boxes, denied clipboard, missing and failed files never claim success', async ({
  page,
}) => {
  const downloads: string[] = []
  page.on('download', (d) => downloads.push(d.suggestedFilename()))
  await build(page, 'let part = Box(10,10,10) + Box(10,10,10).translated(x:10,y:10)')
  const sidebar = page.locator('.inspector')
  await expect(sidebar).toContainText('Open mesh')
  await sidebar.getByRole('button', { name: 'Show script and details' }).click()
  await page.evaluate(() => Object.defineProperty(navigator, 'clipboard', { value: undefined }))
  await sidebar.getByRole('button', { name: 'Copy script' }).click()
  await expect(sidebar.getByRole('alert')).toContainText('Clipboard unavailable')
  await sidebar.getByRole('button', { name: 'Show measurements and exports' }).click()
  await sidebar.getByRole('button', { name: /STEP model/ }).click()
  await expect(page.getByRole('alert')).toContainText('STEP needs closed')
  await page.route('**/models/*/step', (route) =>
    route.continue({
      url: route
        .request()
        .url()
        .replace(/models\/[^/]+\//, 'models/missing/'),
    }),
  )
  await sidebar.getByRole('button', { name: /STEP model/ }).click()
  await expect(page.getByRole('alert')).toContainText('not found')
  await page.route('**/models/*/glb', (route) =>
    route.fulfill({ status: 500, json: { message: 'Worker failed' } }),
  )
  await page.getByRole('button', { name: 'Export', exact: true }).click()
  await page.getByRole('menuitem', { name: /GLB scene/ }).click()
  await expect(page.getByRole('alert')).toContainText('Worker failed')
  await expect(sidebar.getByRole('status')).toContainText('Export failed')
  expect(downloads).toEqual([])
})

test('nightstand metrics, reversible presets, copy, model details and Export in both themes', async ({
  page,
  browserName,
  context,
}, info) => {
  const shots = process.env.PANGRUPA_SHOTS ?? info.outputDir
  const name = 'A Scandinavian Nightstand'
  const script = await readFile('../examples/scandi-nightstand.pgs', 'utf8')
  await page.addInitScript(disableAccelerators)
  await page.reload()
  const raster = () => page.waitForResponse((r) => r.url().endsWith('/raster') && r.ok())
  const light = raster()
  await page.getByLabel('Part name').fill(name)
  await build(page, script)
  const inspector = page.locator('.inspector')
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await expect(inspector).toContainText('10,157,224 mm³')
  await expect(inspector).toContainText('24.0%')
  await expect(inspector).toContainText('1,380.9 mm²')
  await button('Save').click()
  await expect(page).toHaveURL(/#\/projects\//)
  await expect(inspector.getByRole('status')).toContainText(/Ready|Saved/)
  await expect(page.locator('[data-renderer="raster"]')).toBeVisible()
  const shot = async (file: string) =>
    page.screenshot({ path: join(shots, file + '.png'), animations: 'disabled' })
  for (const theme of ['light', 'dark']) {
    const frame = theme === 'dark' ? raster() : light
    if (theme === 'dark') {
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await button('Toggle theme').click()
    }
    await (await frame).finished()
    await expect
      .poll(() =>
        page
          .getByLabel('Model viewport', { exact: true })
          .evaluate(
            (canvas: HTMLCanvasElement) =>
              canvas.getContext('2d')!.getImageData(canvas.width >> 1, canvas.height >> 1, 1, 1)
                .data[3],
          ),
      )
      .toBe(255)
    await button('Show measurements and exports').click()
    await expect(button('Select part')).toBeVisible()
    await shot('summary-' + theme)
    await button('Export').click()
    await expect(page.getByRole('menu')).toHaveCSS('opacity', '1')
    await shot('export-' + theme)
    await page.keyboard.press('Escape')
    await expect(button('Export')).toBeFocused()
    for (let n = 0; n < 5; n++)
      await button(n % 2 ? 'Show measurements and exports' : 'Show script and details').click()
    await expect(inspector).toContainText('Last saved')
    await expect(inspector).toContainText('Build time')
    await expect(inspector).toContainText('Saved')
    await shot('details-' + theme)
    for (const width of [820, 1440]) {
      if (width === 820) {
        await page.setViewportSize({ width, height: 760 })
        await button('Show inspector').click()
      } else await page.setViewportSize({ width, height: 900 })
      await button('Show measurements and exports').click()
      await expect(inspector.getByRole('status')).toBeInViewport()
      if (width === 820) await shot('narrow-summary-' + theme)
      await button('Details').scrollIntoViewIfNeeded()
      await expect(button('Details')).toBeInViewport({ ratio: 0.98 })
      await button('Show script and details').click()
      await inspector.getByText('Last saved').scrollIntoViewIfNeeded()
      await expect(inspector.getByText('Last saved')).toBeInViewport()
      if (width === 820) {
        await shot('narrow-details-' + theme)
        await button('Hide inspector').click()
      }
    }
  }
  if (browserName === 'chromium') {
    await context.grantPermissions(['clipboard-read', 'clipboard-write'])
    await inspector.getByRole('button', { name: 'Copy script' }).click()
    await expect(inspector).toContainText('Copied')
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(script)
  }
})
