import { expect, type Page } from '@playwright/test'
import { build, disableAccelerators } from './fixtures'
import { web } from './web'

async function capture(page: Page, name: string) {
  if (process.env.PANGRUPA_SHOTS)
    await page.screenshot({
      path: `${process.env.PANGRUPA_SHOTS}/${name}.png`,
      animations: 'disabled',
    })
}

web(
  'Narrow drawers isolate the canvas, restore focus and preserve the conversation',
  async ({ page }) => {
    const close = page.getByRole('button', { name: 'Close sidebar' })
    const parts = page.locator('#show-parts')
    const chat = page.locator('#toggle-chat')
    const inspector = page.locator('#show-inspector')
    const message = page.getByLabel('Message', { exact: true })
    const toggles = page.locator('[data-pane-toggle]:visible')
    await page.setViewportSize({ width: 360, height: 690 })
    await expect(close).toBeVisible()
    await expect(toggles).toHaveCount(1)
    await expect(inspector).not.toBeVisible()
    await expect(page.locator('.model-surface[inert]')).toHaveCSS('filter', /blur\(/)
    await capture(page, 'parts')
    await message.fill('Keep this draft')
    await page.mouse.click(345, 27)
    await expect(parts).toBeFocused()
    await expect(page.locator('.pane')).toHaveCount(0)
    await capture(page, 'canvas')
    await chat.click()
    await expect(close).toBeFocused()
    await capture(page, 'chat-light')
    await close.click()
    await page.getByRole('button', { name: 'Toggle theme' }).click()
    await inspector.click()
    await expect(page.locator('#hide-inspector')).toBeFocused()
    await expect(toggles).toHaveCount(1)
    await capture(page, 'inspector')
    await page.mouse.click(25, 27)
    await expect(inspector).toBeFocused()
    await inspector.press('Enter')
    await page.keyboard.press('Escape')
    await expect(inspector).toBeFocused()
    await chat.click()
    await expect(close).toBeFocused()
    await expect(message).toHaveValue('Keep this draft')
    await capture(page, 'chat')
    await close.click()
    await expect(chat).toBeFocused()
    await parts.click()
    await expect(close).toBeFocused()
    await capture(page, 'parts-dark')
    const settings = page.locator('#settings-trigger')
    await settings.click()
    await expect(page.getByRole('dialog')).toHaveCSS('opacity', '1')
    await capture(page, 'settings')
    // Keep the exiting sheet mounted across the second keypress, even on fast machines.
    await page.addStyleTag({
      content: '.sheet[data-ending-style] { transition: opacity 2s !important }',
    })
    await page.keyboard.press('Escape')
    await expect(settings).toBeFocused()
    await expect(page.locator('.sheet[inert]')).toBeAttached()
    await expect(close).toBeVisible()
    await page.getByLabel('Search parts').press('Escape')
    await expect(parts).toBeFocused()
    await page.setViewportSize({ width: 820, height: 690 })
    await expect(page.locator('.drawer-backdrop')).toHaveCount(0)
    await expect(message).toHaveValue('Keep this draft')
    await inspector.click()
    await expect(page.locator('#hide-inspector')).toBeFocused()
  },
)

for (const theme of ['light', 'dark']) {
  web(`Narrow chat overlays a live ${theme} raster`, async ({ page }) => {
    await page.evaluate(disableAccelerators)
    if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
    await build(page)
    await page.setViewportSize({ width: 360, height: 690 })
    await page.getByRole('button', { name: 'Close sidebar' }).click()
    const canvas = page.getByLabel('Model viewport', { exact: true })
    const pixel = () =>
      canvas.evaluate((el: HTMLCanvasElement) => {
        if (el.width !== 360) return null
        const rgba = el.getContext('2d')!.getImageData(el.width >> 1, el.height >> 1, 1, 1).data
        return rgba[3] === 255 ? rgba.join() : null
      })
    await expect.poll(pixel).not.toBeNull()
    const previous = await pixel()
    await capture(page, `model-${theme}`)
    await page.locator('#toggle-chat').click()
    await expect(page.locator('.model-surface')).toHaveAttribute('inert', '')
    await capture(page, `chat-model-${theme}`)
    await page.keyboard.press('Escape')
    await expect(page.locator('#toggle-chat')).toBeFocused()
    expect(await pixel()).toBe(previous)
  })
}
