import { join } from 'node:path'
import { test, expect, build } from './fixtures'

test('live scene diffuses behind panes, interactive chrome and accessibility fallbacks', async ({
  page,
}, info) => {
  const shot = async (name: string) =>
    page.screenshot({
      path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `glass-${name}.png`),
      animations: 'disabled',
    })
  await page.addInitScript(() => Object.defineProperty(navigator, 'gpu', { value: undefined }))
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
