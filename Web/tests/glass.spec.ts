import { join } from 'node:path'
import { test, expect, build, disableAccelerators } from './fixtures'

test('live scene diffuses behind panes, interactive chrome and accessibility fallbacks', async ({
  page,
}, info) => {
  const shot = async (name: string) =>
    page.screenshot({
      path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `glass-${name}.png`),
      animations: 'disabled',
    })
  await page.addInitScript(disableAccelerators)
  await page.reload()
  await build(page)
  await expect(page.locator('[data-renderer="raster"]')).toBeVisible()
  const pane = page.locator('.pane').first()
  const group = page.getByRole('group', { name: 'Camera' })
  await expect(pane).toHaveCSS('backdrop-filter', /blur/)
  await expect(group).toHaveCSS('backdrop-filter', /blur/)
  await expect(pane.locator('.capsule').first()).toHaveCSS('backdrop-filter', 'none')
  const canvas = page.getByLabel('Model viewport', { exact: true })
  const bounds = (await canvas.boundingBox())!
  const mode = (name: string) => page.getByRole('button', { name, exact: true })
  // Ignore intermediate, reduced-resolution raster frames during a camera gesture.
  const settled = () =>
    page.waitForResponse(
      (r) =>
        r.url().endsWith('/raster') &&
        r.ok() &&
        r.request().postDataJSON().width === Math.round(bounds.width),
    )
  const pan = async (dx: number, dy: number) => {
    await page.mouse.move(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
    await page.mouse.down()
    const response = settled()
    await page.mouse.move(bounds.x + bounds.width / 2 + dx, bounds.y + bounds.height / 2 + dy)
    await page.mouse.up()
    await (await response).finished()
    await page.evaluate(
      () =>
        new Promise<void>((resolve) =>
          requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
        ),
    )
  }
  await mode('Pan').click()
  await mode('Orbit').click()
  await mode('Pan').click()
  await expect(mode('Pan')).toHaveAttribute('aria-pressed', 'true')
  const sample = () => page.screenshot({ clip: { x: 140, y: 200, width: 150, height: 100 } })
  const before = await sample()
  await pan(-255, -300)
  await expect.poll(sample).not.toEqual(before)
  await shot('left')
  const view = mode('View')
  await view.click()
  await page.keyboard.press('Escape')
  await view.click()
  await expect(page.getByText('Standard views')).toBeVisible()
  await expect(page.locator('.glass-menu')).toHaveCSS('opacity', '1')
  await shot('view')
  await page.keyboard.press('Escape')
  await expect(page.getByText('Standard views')).toHaveCount(0)
  for (const name of ['Toggle theme', 'Fit model']) {
    const response = settled()
    await mode(name).click()
    await (await response).finished()
  }
  const right = () => page.screenshot({ clip: { x: 1210, y: 610, width: 160, height: 78 } })
  const unlit = await right()
  await pan(360, 125)
  await expect.poll(right).not.toEqual(unlit)
  await mode('Export').click()
  await expect(page.getByRole('menuitem', { name: 'STL mesh' })).toBeVisible()
  await expect(page.locator('.glass-menu')).toHaveCSS('opacity', '1')
  await shot('right')
  await page.keyboard.press('Escape')
  await page.emulateMedia({ reducedMotion: 'reduce', contrast: 'more' })
  await expect(pane).toHaveCSS('backdrop-filter', 'none')
  await expect(group).toHaveCSS('backdrop-filter', 'none')
  await expect(mode('Pan')).toHaveCSS('transition-duration', '0s')
  await shot('opaque')
  const session = await page.context().newCDPSession(page)
  await session.send('Emulation.setEmulatedMedia', {
    features: [{ name: 'prefers-reduced-transparency', value: 'reduce' }],
  })
  await expect(pane).toHaveCSS('backdrop-filter', 'none')
})

for (const width of [1440, 820]) {
  test(`top edge stays live between floating controls at ${width}px`, async ({ page }, info) => {
    await page.addInitScript(disableAccelerators)
    await page.reload()
    await build(page)
    await page.setViewportSize({ width, height: 800 })
    const canvas = page.getByLabel('Model viewport', { exact: true })
    const header = page.locator('.model-header')
    const title = header.getByLabel('Part name')
    const mode = page.getByRole('group', { name: 'Drag mode' })
    await expect(header).toHaveCSS('backdrop-filter', 'none')
    await expect(header).toHaveCSS('background-color', 'rgba(0, 0, 0, 0)')
    await expect(header.locator('.capsule').first()).toHaveCSS('backdrop-filter', /blur/)
    await expect(canvas).toHaveCSS('height', '800px')
    await expect(page.locator('[data-renderer="raster"]')).toBeVisible()
    if (width === 820) {
      // The split layout and the raster backing store settle on separate frames.
      await expect(canvas).toHaveCSS('width', '500px')
      await expect(canvas).toHaveAttribute('width', '500')
      await expect(canvas).toHaveAttribute('height', '800')
    }
    const box = (await canvas.boundingBox())!
    expect(box.y).toBe(0)
    expect((await title.boundingBox())!.width).toBeLessThan(260)
    const gap = await title.evaluate((input) => {
      const pill = input.parentElement!
      return (
        (pill.getBoundingClientRect().right +
          pill.nextElementSibling!.getBoundingClientRect().left) /
        2
      )
    })
    const drag = async (x: number, y: number, dx: number, dy: number, sampleRow: number) => {
      await page.mouse.move(x, y)
      if (width === 820) {
        expect(
          await canvas.evaluate((el, point) => document.elementFromPoint(point.x, point.y) === el, {
            x,
            y,
          }),
        ).toBe(true)
      }
      await page.mouse.down()
      await expect(canvas).toBeFocused()
      const response = page.waitForResponse(
        (r) =>
          r.url().endsWith('/raster') &&
          r.ok() &&
          r.request().postDataJSON().width === Math.round(box.width),
      )
      await page.mouse.move(x + dx, y + dy, { steps: 4 })
      await page.mouse.up()
      await (await response).finished()
      await expect
        .poll(() =>
          canvas.evaluate((el: HTMLCanvasElement, row) => {
            if (Math.abs(el.width - el.clientWidth) > 1) return false
            return el.getContext('2d')!.getImageData(el.width >> 1, row, 1, 1).data[3] === 255
          }, sampleRow),
        )
        .toBe(true)
    }
    await drag(gap, 29, 25, 15, 400)
    await mode.getByRole('button', { name: 'Pan', exact: true }).click()
    await drag(box.x + box.width / 2, 400, 0, -370, 1)
    const shot = (theme: string) =>
      page.screenshot({
        path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `edge-${width}-${theme}.png`),
        animations: 'disabled',
      })
    await shot('light')
    await header.getByLabel('Toggle theme').click()
    await drag(gap, 2, 40, 20, 1)
    await shot('dark')
    await title.fill('X'.repeat(100))
    const hide = page.getByRole('button', { name: 'Hide parts', exact: true })
    if (await hide.isVisible()) await hide.click()
    await expect(header.getByLabel('Show parts')).toBeVisible()
    if (width === 820) {
      await page.getByRole('separator', { name: 'Resize sidebar' }).press('End')
      await expect(canvas).toHaveCSS('width', '480px')
    }
    const controls = await header
      .locator(':scope > .capsule')
      .evaluateAll((pills) => pills.map((p) => p.getBoundingClientRect()))
    const toolbar = (await mode.boundingBox())!
    for (const [i, control] of controls.entries()) {
      expect(control.bottom).toBeLessThanOrEqual(toolbar.y)
      if (i) expect(control.left).toBeGreaterThanOrEqual(controls[i - 1].right)
    }
    await shot('compact')
  })
}

test('Liquid Glass strength customizes both themes and persists across reloads', async ({
  page,
}, info) => {
  const shot = async (name: string) =>
    page.screenshot({
      path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `liquid-glass-${name}.png`),
      animations: 'disabled',
    })
  const blurOf = (el: import('@playwright/test').Locator) =>
    el.evaluate((node) => {
      const m = getComputedStyle(node).backdropFilter.match(/blur\(([0-9.]+)px\)/)
      return m ? Number(m[1]) : 0
    })
  const alphaOf = (el: import('@playwright/test').Locator) =>
    el.evaluate((node) => {
      const bg = getComputedStyle(node).backgroundColor
      const m = bg.match(/rgba?\([^)]*[,/]\s*([0-9.]+)\s*\)/)
      return m ? Number(m[1]) : 1
    })

  await page.addInitScript(disableAccelerators)
  await page.reload()
  await build(page)

  const camera = page.getByRole('group', { name: 'Camera' })
  const open = page.locator('#settings-trigger')
  const sheet = page.getByRole('dialog', { name: 'Settings' })
  const slider = sheet.getByRole('slider', { name: 'Liquid Glass' })

  for (const theme of ['light', 'dark'] as const) {
    if (theme === 'dark') {
      await page.getByRole('button', { name: 'Toggle theme' }).click()
    }
    await open.click()
    await page.getByRole('tab', { name: 'Appearance', exact: true }).click()
    await expect(sheet).toHaveCSS('opacity', '1')
    await expect(slider).toHaveValue(theme === 'light' ? '33' : '100')
    if (theme === 'dark') {
      await slider.fill('33')
    }
    await expect(slider).toHaveValue('33')
    await shot(`settings-${theme}`)

    await slider.fill('0')
    await expect
      .poll(() =>
        page.evaluate(() => document.documentElement.style.getPropertyValue('--glass-strength')),
      )
      .toBe('0.00')
    await shot(`settings-${theme}-clear`)
    await page.keyboard.press('Escape')
    await expect(sheet).toHaveCount(0)
    const clearBlur = await blurOf(camera)
    const clearAlpha = await alphaOf(camera)
    await shot(`workspace-${theme}-clear`)

    await open.click()
    await page.getByRole('tab', { name: 'Appearance', exact: true }).click()
    await expect(slider).toHaveValue('0')
    await slider.fill('100')
    await expect
      .poll(() =>
        page.evaluate(() => document.documentElement.style.getPropertyValue('--glass-strength')),
      )
      .toBe('1.00')
    await page.keyboard.press('Escape')
    await expect(sheet).toHaveCount(0)
    const tintedBlur = await blurOf(camera)
    const tintedAlpha = await alphaOf(camera)
    await shot(`workspace-${theme}-tinted`)

    expect(tintedBlur).toBeGreaterThan(clearBlur)
    expect(tintedAlpha).toBeGreaterThan(clearAlpha)
  }

  await page.reload()
  await expect
    .poll(() =>
      page.evaluate(() => document.documentElement.style.getPropertyValue('--glass-strength')),
    )
    .toBe('1.00')
  await open.click()
  await page.getByRole('tab', { name: 'Appearance', exact: true }).click()
  await expect(slider).toHaveValue('100')
  await sheet.getByRole('button', { name: 'Reset', exact: true }).click()
  await expect(slider).toHaveValue('33')
  await expect
    .poll(() =>
      page.evaluate(() => document.documentElement.style.getPropertyValue('--glass-strength')),
    )
    .toBe('0.33')
  await page.reload()
  await expect
    .poll(() =>
      page.evaluate(() => document.documentElement.style.getPropertyValue('--glass-strength')),
    )
    .toBe('0.33')
})
