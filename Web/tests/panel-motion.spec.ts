import { test, expect, build, disableAccelerators } from './fixtures'

for (const dark of [false, true]) {
  test(`Inspector follows the scene while waiting for a ${dark ? 'dark' : 'light'} raster`, async ({
    page,
  }) => {
    await page.evaluate(disableAccelerators)
    if (dark) await page.getByRole('button', { name: 'Toggle theme' }).click()
    await build(page, 'let part = Sphere(20, segments: 64)')
    const canvas = page.getByLabel('Model viewport', { exact: true })
    await expect(page.locator('[data-renderer]')).toHaveAttribute('data-renderer', 'raster')
    const old = (await canvas.boundingBox())!
    const session = await page.context().newCDPSession(page)
    await session.send('Animation.setPlaybackRate', { playbackRate: 0.1 })
    let release!: () => void
    const paused = new Promise<void>((r) => {
      release = r
    })
    await page.route('**/models/*/raster', async (route) => {
      await paused
      await route.continue()
    })
    try {
      await page.locator('#hide-inspector').click()
      await page.waitForFunction(
        () => document.querySelector('.inspector')!.getBoundingClientRect().left > 1220,
      )
      const sample = await canvas.evaluate((el: HTMLCanvasElement) => {
        const rect = el.getBoundingClientRect()
        const pane = document.querySelector('.inspector')!.getBoundingClientRect()
        const edge = document.querySelector('.pane-edge')!.getBoundingClientRect()
        const scene = document.querySelector('.scene-motion')!.getBoundingClientRect()
        return {
          center: scene.x + scene.width / 2,
          edge: edge.right,
          pane: pane.left,
          fit: getComputedStyle(el).objectFit,
          buffer: el.width,
          scaleX: rect.width / el.clientWidth,
          scaleY: rect.height / el.clientHeight,
        }
      })
      expect(sample.buffer).toBeCloseTo(old.width, 0)
      expect(sample.fit).toBe('contain')
      expect(sample.scaleX).toBeCloseTo(sample.scaleY, 3)
      expect(Math.abs(sample.center - (old.x + sample.pane) / 2)).toBeLessThan(3)
      expect(Math.abs(sample.edge - sample.pane)).toBeLessThanOrEqual(1)
      if (process.env.PANGRUPA_SHOTS)
        await page.screenshot({
          path: `${process.env.PANGRUPA_SHOTS}/slide-${dark ? 'dark' : 'light'}.png`,
        })
    } finally {
      release()
    }
    await session.send('Animation.setPlaybackRate', { playbackRate: 1 })
    await expect(page.locator('.inspector')).toHaveCount(0)
    await expect(canvas).toHaveAttribute('width', String(Math.round(old.width + 280)))
    await expect(canvas).toHaveCSS('transform', 'none')
    await page.locator('#show-inspector').click()
    await expect(page.locator('#resize-inspector')).toBeVisible()
    await expect(page.locator('.inspector')).toHaveCSS('transform', 'none')
    await expect(canvas).toHaveAttribute('width', String(Math.round(old.width)))
  })
}
