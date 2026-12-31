import type { Page } from '@playwright/test'
import { expect, test } from './fixtures'
import { web } from './web'

async function hit(page: Page, action: 'Hide' | 'Show') {
  const button = page.getByRole('button', { name: `${action} parts`, exact: true })
  const box = (await button.boundingBox())!
  // A newly opening fold can still clip the button on its first frame.
  await page.waitForFunction(
    ({ x, y, id }) => document.elementFromPoint(x, y)?.closest('button')?.id === id,
    { x: box.x + box.width / 2, y: box.y + box.height / 2, id: `${action.toLowerCase()}-parts` },
    { timeout: 2000 },
  )
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2)
}

for (const [name, run] of [
  ['Local', test],
  ['Web', web],
] as const) {
  run(`${name}: Parts reverses in place without moving the composer`, async ({ page }) => {
    const fold = page.locator('.parts-fold')
    const message = page.getByLabel('Message', { exact: true })
    await message.fill('Keep this draft')
    await page.getByLabel('Search parts').fill('Mount')
    const start = (await message.boundingBox())!
    const full = (await fold.boundingBox())!.height
    const session = await page.context().newCDPSession(page)
    await session.send('Animation.setPlaybackRate', { playbackRate: 0 })
    const sample = (fraction?: number) =>
      fold.evaluate((node, at) => {
        const motions = node
          .closest('.workspace')!
          .getAnimations({ subtree: true })
          .filter((a) => a instanceof CSSTransition)
        const time = node.getAnimations()[0]?.effect?.getTiming().duration
        if (at !== undefined) for (const motion of motions) motion.currentTime = Number(time) * at
        const box = node.getBoundingClientRect()
        return {
          titleX: document.querySelector('.model-header .focus-field')!.getBoundingClientRect().x,
          height:
            node.nextElementSibling!.querySelector('header')!.getBoundingClientRect().top - box.top,
          opacity: Number(getComputedStyle(node).opacity),
          fixedHeight: box.height,
        }
      }, fraction)
    for (const action of ['Hide', 'Show'] as const) {
      for (const at of [0.3, 0.7]) {
        const origin = (await sample()).titleX
        await hit(page, action)
        expect(Math.abs((await sample()).titleX - origin)).toBeLessThanOrEqual(1)
        const before = await sample(at)
        const travel = (before.titleX - origin) * (action === 'Hide' ? 1 : -1)
        expect(travel).toBeGreaterThan(0)
        expect(travel).toBeLessThanOrEqual(46)
        expect(before.height).toBeGreaterThan(0)
        expect(before.height).toBeLessThan(full)
        expect(before.fixedHeight).toBe(full)
        expect(Math.abs((await message.boundingBox())!.y - start.y)).toBeLessThanOrEqual(1)
        if (process.env.PANGRUPA_SHOTS && at === 0.3)
          await page.screenshot({ path: `${process.env.PANGRUPA_SHOTS}/${name}-${action}.png` })
        await hit(page, action === 'Hide' ? 'Show' : 'Hide')
        const after = await sample()
        expect(Math.abs(after.titleX - before.titleX)).toBeLessThanOrEqual(1)
        expect(Math.abs(after.height - before.height)).toBeLessThanOrEqual(1)
        expect(Math.abs(after.opacity - before.opacity)).toBeLessThanOrEqual(0.01)
        await fold.evaluate((node) =>
          node
            .closest('.workspace')!
            .getAnimations({ subtree: true })
            .filter((a) => a instanceof CSSTransition)
            .forEach((a) => a.finish()),
        )
      }
      await session.send('Animation.setPlaybackRate', { playbackRate: 1 })
      for (let i = 0; i < 5; i++)
        await hit(page, i % 2 ? (action === 'Hide' ? 'Show' : 'Hide') : action)
      await expect(fold).not.toHaveAttribute('data-motion', '')
      expect((await sample()).height).toBe(action === 'Hide' ? 0 : full)
      if (action === 'Hide') {
        await page.getByLabel('Toggle theme').click()
        await page.setViewportSize({ width: 960, height: 900 })
        await expect(fold).toHaveCSS('width', '320px')
        await session.send('Animation.setPlaybackRate', { playbackRate: 0 })
      }
    }
    await expect(message).toHaveValue('Keep this draft')
    await expect(page.getByLabel('Search parts')).toHaveValue('Mount')
    await page.locator('#hide-parts').press('Enter')
    await expect(page.locator('#show-parts')).toBeFocused()
    expect((await sample()).height).toBe(0)
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await hit(page, 'Show')
    expect((await sample()).height).toBe(full)
  })
}

test('Parts keeps the reading position when the taller log clamps scrollTop', async ({ page }) => {
  await page.getByLabel('Project file').setInputFiles({
    name: 'part.json',
    mimeType: 'application/json',
    buffer: Buffer.from(
      JSON.stringify({
        schemaVersion: 1,
        name: 'Timeline',
        script: 'let part = Box(12, 20, 4)',
        references: [],
        messages: Array.from({ length: 40 }, (_, i) => ({
          role: 'assistant',
          text: `Message ${i}: Keep the mounting holes aligned with the center of the back panel. Check the wall thickness before printing.`,
        })),
      }),
    ),
  })
  const log = page.getByRole('log')
  await expect(log.getByText(/^Message 39:/)).toBeVisible()
  const gap = () => log.evaluate((node) => node.scrollHeight - node.clientHeight - node.scrollTop)
  const last = log.getByText(/^Message 39:/)
  await expect.poll(gap).toBe(0)
  const baseline = (await last.boundingBox())!
  const session = await page.context().newCDPSession(page)
  await session.send('Animation.setPlaybackRate', { playbackRate: 0 })
  for (const action of ['Hide', 'Show'] as const) {
    await hit(page, action)
    if (process.env.PANGRUPA_SHOTS) {
      await page.evaluate(() => {
        for (const motion of document.getAnimations())
          if (motion instanceof CSSTransition) motion.currentTime = 55
      })
      await page.screenshot({ path: `${process.env.PANGRUPA_SHOTS}/history-${action}.png` })
    }
    const frames = await last.evaluate((row) => {
      const viewport = row.closest('[role="log"]')!
      const transitions = document.getAnimations().filter((a) => a instanceof CSSTransition)
      const fold = document.querySelector('.parts-fold')!
      const duration = Number(fold.getAnimations()[0].effect!.getTiming().duration)
      const frames = [0, 0.1, 0.3, 0.5, 0.7, 0.9].map((progress) => {
        for (const animation of transitions) animation.currentTime = duration * progress
        const { y, width, height } = row.getBoundingClientRect()
        return { y, width, height, viewport: viewport.clientHeight }
      })
      for (const animation of transitions) animation.finish()
      return frames
    })
    for (const frame of frames) {
      expect(frame.viewport).toBe(frames[0].viewport)
      expect(frame.width).toBe(baseline.width)
      expect(frame.height).toBe(baseline.height)
      expect(Math.abs(frame.y - baseline.y)).toBeLessThanOrEqual(1)
    }
    await expect(page.locator('.parts-fold')).not.toHaveAttribute('data-motion', '')
    await expect.poll(gap).toBe(0)
  }
  await session.send('Animation.setPlaybackRate', { playbackRate: 1 })
  for (const distance of [0, 600, 120]) {
    await log.evaluate((node, d) => {
      node.scrollTop = node.scrollHeight - node.clientHeight - d
    }, distance)
    await expect.poll(gap).toBe(distance)
    for (const action of ['Hide', 'Show'] as const) {
      await hit(page, action)
      await expect(page.locator('.parts-fold')).not.toHaveAttribute('data-motion', '')
      if (action === 'Hide') await expect.poll(gap).toBe(Math.max(0, distance - 360))
    }
    await expect.poll(gap).toBe(distance)
  }
})
