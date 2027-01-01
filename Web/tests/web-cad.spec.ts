import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import type { Page } from '@playwright/test'
import { disableAccelerators, expect } from './fixtures'
import { web } from './web'
import fixture from '../../Contracts/v1.json' with { type: 'json' }

const shots = process.env.PANGRUPA_SHOTS
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
async function capture(page: Page, name: string) {
  if (!shots) return
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({ path: join(shots, `web-cad-${name}.png`), animations: 'disabled' })
}
async function download(page: Page, label: string, name: string) {
  await button(page, 'Export').click()
  const saving = page.waitForEvent('download')
  await page.getByRole('menuitem', { name: label }).click()
  const file = await saving
  if (shots) await file.saveAs(join(shots, name))
  const data = await readFile(await file.path())
  expect(data.length).toBeGreaterThan(80)
  return data
}

web(
  'PGS revision keeps a frozen preview and camera until the replacement is painted',
  async ({ page }) => {
    await page.evaluate(disableAccelerators)
    const edit = button(page, 'Edit script')
    const script = page.getByLabel('Script', { exact: true })
    const scene = page.locator('[data-renderer]')
    const cover = page.locator('.revision-cover')
    await edit.click()
    await script.fill('let part = Box(40,30,20)')
    await script.press('Control+Enter')
    await expect(scene).toHaveAttribute('data-renderer', 'raster', { timeout: 30000 })
    await button(page, 'Zoom in').click()
    const toolbar = page.getByRole('group', { name: 'Camera' })
    const bounds = await toolbar.boundingBox()
    await edit.click()
    await script.fill('let x = 1')
    await button(page, 'Build').click()
    await expect(page.getByRole('alert')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(cover).toBeVisible()
    await expect(page.getByText('Build failed · Previous preview')).toBeVisible()
    await expect(page.getByTestId('dimensions')).toHaveCount(0)
    expect(
      await cover
        .locator('canvas')
        .evaluate(
          (c: HTMLCanvasElement) =>
            c.getContext('2d')!.getImageData(c.width / 2, c.height / 2, 1, 1).data[3],
        ),
    ).toBe(255)
    await page.evaluate(() => {
      const original = window.createImageBitmap.bind(window)
      const gate = Promise.withResolvers<void>()
      window.addEventListener('release-frame', () => gate.resolve(), { once: true })
      window.createImageBitmap = new Proxy(original, {
        async apply(target, self, args) {
          await gate.promise
          return Reflect.apply(target, self, args)
        },
      })
    })
    await edit.click()
    await script.fill('let part = Box(46,30,20)')
    await script.press('Control+Enter')
    await expect(scene).toHaveAttribute('data-rebuilding', '')
    await expect(cover).toBeVisible()
    await capture(page, 'rebuilding')
    await button(page, 'Toggle theme').click()
    await capture(page, 'rebuilding-other')
    await page.evaluate(() => window.dispatchEvent(new Event('release-frame')))
    await expect(cover).toBeHidden()
    await expect(toolbar).toContainText('116%')
    expect(await toolbar.boundingBox()).toEqual(bounds)
    await expect(page.getByTestId('dimensions')).toHaveText('46.0 × 30.0 × 20.0 mm')
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await edit.click()
    await script.fill('let part = Box(42,30,20)')
    await expect(cover).toBeVisible()
    await script.press('Control+Enter')
    await expect(cover).toBeHidden()
    await expect(toolbar).toContainText('116%')
  },
)
web('Web CAD: script errors, cube, save, reload, raster and portable project', async ({ page }) => {
  const requests: string[] = []
  page.on('request', (request) => requests.push(request.url()))
  await page.addInitScript(disableAccelerators)
  await page.reload()
  await page.getByLabel('Message').fill('Draft only')
  await button(page, 'Open editor').click()
  const script = page.getByLabel('Script', { exact: true })
  await script.fill('let x = 1')
  expect(requests.filter((url) => /\.wasm$|cad\.worker-/.test(url))).toEqual([])
  await button(page, 'Build').click()
  await expect(page.getByRole('alert')).toHaveText(fixture.error.message, { timeout: 30000 })
  await capture(page, 'error')
  await script.fill('let part = extrude(Polygon([[0,0],[2,2],[0,2],[2,0]]), 1) + Box(2,2,2)')
  await button(page, 'Build').click()
  await expect(page.getByRole('alert')).toHaveText(
    'Manifold could not complete the boolean operation (status 1).',
  )
  await capture(page, 'manifold-error')
  await script.fill(fixture.project.script)
  await script.press('Control+Enter')
  await expect(page.getByTestId('dimensions')).toHaveText('2.0 × 2.0 × 2.0 mm')
  await page.getByLabel('Part name').fill('Cube')
  await button(page, 'Save').click()
  await expect(page).toHaveURL(/#\/projects\//)
  await page.getByRole('link', { name: 'New part' }).click()
  await button(page, 'Open editor').click()
  await script.fill('let part = Box(3,3,3)')
  await button(page, 'Build').click()
  await expect(page.getByTestId('dimensions')).toHaveText('3.0 × 3.0 × 3.0 mm')
  await page.getByRole('link', { name: 'Cube', exact: true }).click()
  await expect(page.getByTestId('dimensions')).toHaveText('2.0 × 2.0 × 2.0 mm')
  await download(page, 'STL mesh', 'reopened-cube.stl')
  await page.reload()
  await expect(page.locator('[data-renderer]')).toHaveAttribute('data-renderer', 'raster', {
    timeout: 30000,
  })
  const canvas = page.locator('canvas[aria-label="Model viewport"]')
  await expect
    .poll(() =>
      canvas.evaluate(
        (node: HTMLCanvasElement) =>
          node.getContext('2d')!.getImageData(node.width / 2, node.height / 2, 1, 1).data[3],
      ),
    )
    .toBe(255)
  await capture(page, 'cube')
  const bytes = await download(page, 'STL mesh', 'cube.stl')
  expect(bytes.readUInt32LE(80)).toBe(12)
  expect(bytes.length).toBe(84 + 12 * 50)
  const archive = await download(page, 'Saved project', 'cube.pangrupa.json')
  expect(JSON.parse(archive.toString())).toEqual({
    name: 'Cube',
    script: fixture.project.script,
    schemaVersion: 1,
    messages: [],
    references: [],
  })
  await page
    .getByLabel('Project file')
    .setInputFiles({ name: 'cube.pangrupa.json', mimeType: 'application/json', buffer: archive })
  await expect(page.getByRole('link', { name: 'Cube', exact: true })).toHaveCount(2)
  expect(requests.filter((url) => url.includes('/api/v1/'))).toEqual([])
})

web('Rebuild can be cancelled from the viewer without dropping the preview', async ({ page }) => {
  await page.evaluate(disableAccelerators)
  await button(page, 'Edit script').click()
  const script = page.getByLabel('Script', { exact: true })
  await script.fill('let part = Box(32,24,10)')
  await script.press('Control+Enter')
  await expect(page.locator('[data-renderer]')).toHaveAttribute('data-renderer', 'raster', {
    timeout: 30000,
  })
  await page.evaluate(() => {
    Worker.prototype.postMessage = new Proxy(Worker.prototype.postMessage, {
      apply(target, self, args) {
        if (args[0]?.type !== 'build') return Reflect.apply(target, self, args)
      },
    })
  })
  await button(page, 'Edit script').click()
  await script.fill('let part = Box(32,24,16)')
  await button(page, 'Build').click()
  await button(page, 'Close editor').click()
  const cancel = page.getByTestId('model').getByRole('button', { name: 'Cancel build' })
  await expect(cancel).toBeVisible()
  await capture(page, 'revision-cancel')
  await page.setViewportSize({ width: 390, height: 844 })
  await button(page, 'Close sidebar').click()
  await expect(page.locator('.model-surface[inert]')).toHaveCount(0)
  await expect(cancel).toBeInViewport()
  await capture(page, 'revision-narrow')
  await cancel.click()
  await expect(page.getByText('Build cancelled · Previous preview')).toBeVisible()
  await expect(page.locator('.revision-cover')).toBeVisible()
})
web.describe('Viewer build', () => {
  // The offline cache can serve the worker without passing through page.route.
  web.use({ serviceWorkers: 'block' })
  web(
    'Cancel fades without moving the build label while the renderer catches up',
    async ({ page }) => {
      await page.evaluate(disableAccelerators)
      for (const initial of [true, false]) {
        await page.evaluate(() => {
          const post = Worker.prototype.postMessage
          const build = Promise.withResolvers<void>()
          window.addEventListener('release-build', () => build.resolve(), { once: true })
          Worker.prototype.postMessage = new Proxy(post, {
            apply(target, self, args) {
              if (args[0]?.type !== 'build') return Reflect.apply(target, self, args)
              Worker.prototype.postMessage = post
              void build.promise.then(() => Reflect.apply(target, self, args))
            },
          })
          const bitmap = window.createImageBitmap
          const gate = Promise.withResolvers<void>()
          window.addEventListener('release-frame', () => gate.resolve(), { once: true })
          window.createImageBitmap = new Proxy(bitmap, {
            async apply(target, self, args) {
              await gate.promise
              window.createImageBitmap = bitmap
              return Reflect.apply(target, self, args)
            },
          })
        })
        await button(page, 'Edit script').click()
        await page
          .getByLabel('Script', { exact: true })
          .fill(`let part = Box(40,30,${initial ? 10 : 20})`)
        await button(page, 'Build').click()
        await button(page, 'Close editor').click()
        const label = page.getByText(initial ? 'Building model' : 'Rebuilding', { exact: true })
        const action = page.locator('.build-action')
        await expect(action).toBeVisible()
        await action.locator('button').focus()
        const box = await label.boundingBox()
        const fades = await page.evaluateHandle(() => {
          const seen: string[] = []
          document.addEventListener('transitionrun', (event) => {
            const el = event.target
            if (event.propertyName !== 'opacity' || !(el instanceof HTMLElement)) return
            if (el.closest('.revision-intro, .revision-status')) seen.push(el.classList[0])
          })
          return seen
        })
        await page.evaluate(() => window.dispatchEvent(new Event('release-build')))
        await expect(action).toHaveAttribute('inert', '', { timeout: 30000 })
        await expect(action).toHaveCSS('opacity', '0')
        await expect(page.locator('[data-renderer]')).toBeFocused()
        expect(await label.boundingBox()).toEqual(box)
        await expect(
          page.getByTestId('model').getByRole('button', { name: 'Cancel build' }),
        ).toHaveCount(0)
        await page.evaluate(() => window.dispatchEvent(new Event('release-frame')))
        await expect(action).toHaveCount(0)
        await expect(page.locator('.revision-intro')).toHaveCount(0)
        expect(await fades.jsonValue()).toEqual(
          expect.arrayContaining(
            initial
              ? ['build-action', 'build-copy', 'build-illustration', 'build-grid']
              : ['build-action'],
          ),
        )
        await expect(page.locator('[data-renderer]')).toHaveAttribute('data-renderer', 'raster')
        if (initial) await button(page, 'Toggle theme').click()
      }
    },
  )
  web('Web CAD: cancel from the viewer while the kernel loads', async ({ page }) => {
    const gate = Promise.withResolvers<void>()
    await page.route('**/cad.worker-*.js', async (route) => {
      await gate.promise
      await route.continue()
    })
    try {
      await button(page, 'Edit script').click()
      await button(page, 'Build').click()
      await button(page, 'Close editor').click()
      const stack = page.locator('.build-stack use').first()
      await expect(page.getByRole('dialog')).toBeHidden()
      const cancel = page.getByTestId('model').getByRole('button', { name: 'Cancel build' })
      await expect(stack).toHaveCSS('animation-name', 'assemble')
      await expect(cancel).toHaveCSS(
        'height',
        await button(page, 'Export').evaluate((el) => getComputedStyle(el).height),
      )
      await capture(page, 'stack-light')
      await button(page, 'Toggle theme').click()
      await cancel.hover()
      await capture(page, 'stack-dark')
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await expect(stack).toHaveCSS('animation-name', 'none')
      await cancel.click()
      await expect(stack).toHaveCount(0)
      await expect(button(page, 'Open editor')).toBeVisible()
    } finally {
      gate.resolve()
    }
  })
})
web(
  'Web CAD: interrupt an adapter build, recover the script and export all formats',
  async ({ page }) => {
    web.setTimeout(120000)
    await capture(page, 'empty')
    await button(page, 'Toggle theme').click()
    await page.getByRole('button', { name: 'Canon EF to Fuji X lens adapter' }).click()
    const script = page.getByLabel('Script', { exact: true })
    const source = await script.inputValue()
    expect(source).toContain('let mount')
    await button(page, 'Build').click()
    await page.getByRole('dialog').getByRole('button', { name: 'Cancel build' }).click()
    await expect(script).toHaveValue(source)
    await expect(page.getByRole('dialog')).toContainText('Build cancelled')
    await capture(page, 'cancelled')
    await button(page, 'Build').click()
    await expect(page.getByTestId('dimensions')).toHaveText('67.5 × 67.5 × 29.8 mm', {
      timeout: 30000,
    })
    await expect(page.locator('[data-renderer]')).toHaveAttribute(
      'data-renderer',
      /^(webgpu|webgl2|raster)$/,
      { timeout: 30000 },
    )
    await button(page, 'Save').click()
    await expect(page).toHaveURL(/#\/projects\//)
    await expect(page.locator('[data-renderer]')).toHaveAttribute(
      'data-renderer',
      /^(webgpu|webgl2|raster)$/,
      { timeout: 30000 },
    )
    await capture(page, 'adapter')
    await button(page, 'Edit script').click()
    await page.getByRole('combobox', { name: 'Load example' }).click()
    await page.getByRole('option', { name: 'Scandinavian nightstand, 350 mm' }).click()
    await expect(page.getByRole('alertdialog')).toBeVisible()
    await capture(page, 'replace')
    await page.keyboard.press('Escape')
    await expect(script).toHaveValue(source)
    await page.keyboard.press('Escape')
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await button(page, 'Toggle theme').click()
    for (const [format, label] of [
      ['stl', 'STL mesh'],
      ['3mf', '3MF model'],
      ['step', 'STEP model'],
      ['glb', 'GLB scene'],
    ]) {
      const bytes = await download(page, label, `adapter.${format}`)
      if (format === 'stl') expect(bytes.readUInt32LE(80)).toBeGreaterThan(10000)
      if (format === '3mf') expect(bytes.toString('ascii', 0, 2)).toBe('PK')
      if (format === 'glb') expect(bytes.toString('ascii', 0, 4)).toBe('glTF')
      if (format === 'step') expect(bytes.toString('ascii', 0, 13)).toBe('ISO-10303-21;')
    }
    await button(page, 'Export').click()
    await expect(page.getByRole('menuitem', { name: 'Saved project' })).toBeVisible()
    await capture(page, 'exports')
  },
)
