import { test, expect, build } from './fixtures'
import { web } from './web'
import type { Locator, Page } from '@playwright/test'

// Locator.click waits for stable geometry; deliberately hit moving targets here.
async function hit(page: Page, node: Locator) {
  const rect = (await node.boundingBox())!
  await page.mouse.click(rect.x + rect.width / 2, rect.y + rect.height / 2)
}

for (const [name, run] of [
  ['Local', test],
  ['Web', web],
] as const) {
  run(
    `${name}: pointer surfaces release input on exit; keyboard and reduced motion snap`,
    async ({ page }) => {
      if (name === 'Local') {
        await build(page)
        await expect(page.locator('.sheet')).toHaveCount(0)
      }
      const session = await page.context().newCDPSession(page)
      await session.send('Animation.setPlaybackRate', { playbackRate: 0.25 })
      const btn = (name: string) => page.getByRole('button', { name, exact: true })
      const trigger = btn('Export')
      const popup = page.locator('.glass-popup')
      for (let i = 0; i < 4; i++) {
        await hit(page, trigger)
        await page.keyboard.press('Escape')
        // Base UI queues mousedown opens one frame after the press.
        await page.evaluate(
          () =>
            new Promise<void>((done) =>
              requestAnimationFrame(() => requestAnimationFrame(() => done())),
            ),
        )
        await expect(trigger).toHaveAttribute('aria-expanded', 'false')
      }
      await hit(page, trigger)
      await expect(popup).toHaveCSS('transition-duration', '0.21s, 0.14s')
      await page.keyboard.press('ArrowDown')
      await expect(popup).toHaveCSS('transition-duration', '0s')
      await expect(page.getByRole('menuitem').first()).toBeFocused()
      await page.keyboard.press('Escape')
      await expect(trigger).toBeFocused()
      await page.keyboard.press('Enter')
      await expect(popup).toHaveCSS('transition-duration', '0s')
      await page.keyboard.press('Escape')
      const edit = btn('Edit script')
      const sheet = page.locator('.sheet')
      await hit(page, edit)
      await expect(sheet).toHaveCSS('transition-duration', '0.21s, 0.21s')
      await expect(sheet).toHaveCSS('opacity', '1')
      const initial = await sheet.elementHandle()
      await hit(page, btn('Done'))
      await expect(sheet).toHaveCSS('pointer-events', 'none')
      await hit(page, edit)
      await expect(sheet).toHaveAttribute('data-open', '')
      expect(await sheet.evaluate((e, first) => e === first, initial)).toBe(true)
      await page.keyboard.press('Escape')
      await expect(sheet).toHaveCount(0)
      await expect(edit).toBeFocused()
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await hit(page, edit)
      await expect(sheet).toHaveCSS('transition-duration', '0s')
      await page.keyboard.press('Escape')
    },
  )
}

test('pane focus, live reversal, same-slot replacement and breakpoint changes', async ({
  page,
}) => {
  const session = await page.context().newCDPSession(page)
  await session.send('Animation.setPlaybackRate', { playbackRate: 0.25 })
  const show = page.locator('#show-inspector'),
    hide = page.locator('#hide-inspector')
  const pane = page.locator('.inspector')
  const original = await pane.elementHandle()
  await hit(page, hide)
  await expect(show).toBeFocused()
  await expect(pane).toHaveAttribute('inert', '')
  await expect(pane).toHaveCSS('pointer-events', 'none')
  await hit(page, show)
  await expect(hide).toBeFocused()
  expect(await pane.evaluate((e, first) => e === first, original)).toBe(true)
  await hit(page, hide)
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await expect(pane).toHaveCount(0)
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await show.press('Enter')
  await expect(hide).toBeFocused()
  await expect(pane).toHaveCSS('transition-duration', '0s')
  await page.locator('#hide-parts').click()
  await expect(page.locator('#show-parts')).toBeFocused()
  await page.keyboard.press('Enter')
  await expect(page.locator('#hide-parts')).toBeFocused()
  const search = page.getByLabel('Search parts')
  await search.fill('preserved')
  for (const width of [1099, 820]) {
    await page.setViewportSize({ width, height: 800 })
    await show.click()
    await expect(hide).toBeFocused()
    await expect(page.locator('.pane')).toHaveCount(1)
    expect(await pane.evaluate((el) => el.getAnimations().length)).toBe(0)
    await page.keyboard.press('Escape')
    await expect(show).toBeFocused()
    await expect(search).toHaveValue('preserved')
  }
  await page.setViewportSize({ width: 819, height: 800 })
  await expect(search).toHaveValue('preserved')
  await page.setViewportSize({ width: 720, height: 800 })
  await page.getByRole('button', { name: 'Close sidebar' }).click()
  await expect(page.locator('#show-parts')).toBeFocused()
  await show.click()
  await page.setViewportSize({ width: 1100, height: 800 })
  await expect(pane).toHaveCSS('transition-duration', '0s')
  await expect(pane).toHaveCSS('transform', 'none')
})

test('glint remains local and respects live motion preferences', async ({ page }) => {
  const target = page.getByRole('button', { name: 'Toggle theme' })
  const glint = () =>
    target.evaluate((el) => el.closest<HTMLElement>('.capsule')!.style.getPropertyValue('--glint'))
  await target.hover()
  await expect.poll(glint).not.toBe('')
  const previous = await glint()
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await target.hover({ position: { x: 5, y: 5 } })
  await page.mouse.down()
  await expect(target).toHaveCSS('scale', 'none')
  await page.mouse.up()
  expect(await glint()).toBe(previous)
})

test('settings backdrop blur animates smoothly on pointer open/close and snaps on keyboard/reduced motion', async ({
  page,
}) => {
  const session = await page.context().newCDPSession(page)
  await session.send('Animation.setPlaybackRate', { playbackRate: 0.25 })
  const workspace = page.locator('.workspace')
  const backdrop = page.locator('.settings-backdrop')
  const sheet = page.getByRole('dialog', { name: 'Settings' })
  const open = page.locator('#settings-trigger')

  const blurOf = () =>
    workspace.evaluate((node) => {
      const m = getComputedStyle(node).filter.match(/blur\(([0-9.]+)px\)/)
      return m ? Number(m[1]) : 0
    })

  await hit(page, open)
  await expect(backdrop).toBeVisible()
  await expect(workspace).toHaveCSS('transition-property', /filter/)
  await expect(workspace).toHaveCSS('transition-duration', '0.21s')
  await expect(workspace).toHaveCSS('filter', /blur\([1-9]/)
  const openBlur = await blurOf()
  expect(openBlur).toBeGreaterThan(0)

  await hit(page, sheet.getByRole('button', { name: 'Cancel' }))
  await expect(backdrop).toHaveAttribute('data-ending-style', '')
  await expect(workspace).toHaveCSS('transition-duration', '0.14s')
  await expect
    .poll(() =>
      workspace.evaluate((node) =>
        node
          .getAnimations()
          .some(
            (animation) =>
              'transitionProperty' in animation && animation.transitionProperty === 'filter',
          ),
      ),
    )
    .toBe(true)
  await expect.poll(blurOf).toBeLessThan(openBlur)
  await expect(backdrop).toHaveCount(0)
  await expect(workspace).toHaveCSS('filter', 'none')

  await hit(page, open)
  await expect(backdrop).toBeVisible()
  await expect(workspace).toHaveCSS('filter', /blur\([1-9]/)
  await page.mouse.click(12, 12)
  await expect(backdrop).toHaveAttribute('data-ending-style', '')
  await expect(workspace).toHaveCSS('transition-duration', '0.14s')
  await expect.poll(blurOf).toBeLessThan(openBlur)
  await expect(backdrop).toHaveCount(0)
  await expect(workspace).toHaveCSS('filter', 'none')

  await open.focus()
  await page.keyboard.press('Enter')
  await expect(sheet).toBeVisible()
  await expect(workspace).toHaveCSS('transition-duration', '0s')
  await page.keyboard.press('Escape')
  await expect(backdrop).toHaveCount(0)
  await expect(workspace).toHaveCSS('filter', 'none')

  await page.emulateMedia({ reducedMotion: 'reduce' })
  await hit(page, open)
  await expect(sheet).toBeVisible()
  await expect(workspace).toHaveCSS('transition-duration', '0s')
  await hit(page, sheet.getByRole('button', { name: 'Cancel' }))
  await expect(backdrop).toHaveCount(0)
  await expect(workspace).toHaveCSS('filter', 'none')
})
