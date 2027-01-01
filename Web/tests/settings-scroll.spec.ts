import { test as local, expect } from './fixtures'
import { web } from './web'

web.use({ launchOptions: { ignoreDefaultArgs: ['--hide-scrollbars'] } })
for (const [label, test] of [
  ['Local', local],
  ['Web', web],
] as const) {
  test(`${label}: only the Settings form scrolls between fixed actions`, async ({ page }) => {
    const sheet = page.getByRole('dialog', { name: 'Settings' })
    const view = sheet.getByRole('region', { name: 'Settings content' })
    const top = () => view.evaluate((el) => el.scrollTop)
    const content = sheet
      .locator('[data-slot=scroll-area]')
      .filter({ has: page.getByRole('region', { name: 'Settings content' }) })
    const thumb = content.locator('[data-slot=scroll-thumb]')
    for (const theme of ['light', 'dark']) {
      await page.setViewportSize({ width: 1280, height: 900 })
      if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
      await page.locator('#settings-trigger').click()
      await expect(view).toBeVisible()
      await expect(sheet).toHaveCSS('opacity', '1')
      const backdrop = page.locator('.settings-backdrop')
      await expect(backdrop).toHaveCSS('opacity', '1')
      await expect(page.locator('.workspace')).toHaveCSS('filter', /blur\(/)
      await expect(backdrop).not.toHaveCSS('background-color', 'rgba(0, 0, 0, 0)')
      for (const [width, height] of [
        [980, 540],
        [459, 560],
        [365, 682],
      ]) {
        await page.setViewportSize({ width, height })
        const trigger = sheet.getByRole('button', {
          name: width < 640 ? 'More options' : 'Licenses',
        })
        await expect(sheet.locator('#storage-hint')).toBeInViewport({ ratio: 1 })
        await view.hover()
        const header = (await sheet.locator('header').boundingBox())!
        const footer = (await sheet.locator('footer').boundingBox())!
        expect(footer.y + footer.height).toBeLessThanOrEqual(height)
        await expect(trigger).toBeInViewport({ ratio: 1 })
        await expect(sheet.getByRole('button', { name: 'Save', exact: true })).toBeInViewport({
          ratio: 1,
        })
        const rail = (await content.locator('[data-slot=scrollbar]').boundingBox())!
        expect(rail.y).toBeGreaterThanOrEqual(header.y + header.height - 1)
        expect(rail.y + rail.height).toBeLessThanOrEqual(footer.y + 1)
        await page.mouse.wheel(0, 100)
        await expect.poll(top).toBeGreaterThan(0)
        const tabs = (await sheet
          .getByRole('tablist', { name: 'Settings sections' })
          .boundingBox())!
        const viewport = (await view.boundingBox())!
        expect(viewport.y - tabs.y - tabs.height).toBe(width < 640 ? 12 : 16)
        const before = await top()
        const rect = (await thumb.boundingBox())!
        const x = rect.x + rect.width / 2
        const y = rect.y + rect.height / 2
        await page.mouse.move(x, y)
        await page.mouse.down()
        await page.mouse.move(x, y + 30, { steps: 5 })
        await expect.poll(top).toBeGreaterThan(before)
        await page.mouse.move(x, y + 15, { steps: 3 })
        await page.mouse.up()
        const scrolled = await top()
        await expect(sheet.locator('#storage-hint')).toBeInViewport({ ratio: 1 })
        if (process.env.PANGRUPA_SHOTS)
          await page.screenshot({
            path: `${process.env.PANGRUPA_SHOTS}/${label}-scroll-${theme}-${width}.png`,
            animations: 'disabled',
          })
        await trigger.click()
        if (width < 640) await page.getByRole('button', { name: 'Licenses' }).click()
        await expect(page.getByRole('dialog', { name: 'Licenses' })).toBeVisible()
        await page.keyboard.press('Escape')
        await expect(trigger).toBeFocused()
        expect(await top()).toBe(scrolled)
        expect(await sheet.locator('header').boundingBox()).toEqual(header)
        expect(await sheet.locator('footer').boundingBox()).toEqual(footer)
        expect(await sheet.evaluate((el) => el.scrollHeight - el.clientHeight)).toBe(0)
        await view.hover()
        await page.mouse.wheel(0, -2000)
        await expect.poll(top).toBe(0)
      }
      await page.keyboard.press('Escape')
      await expect(sheet).toHaveCount(0)
    }
  })
}

web('Web: locked settings keep both actions accessible on short screens', async ({ page }) => {
  const open = page.locator('#settings-trigger')
  const sheet = page.getByRole('dialog', { name: 'Settings' })
  await open.click()
  await sheet.getByLabel('API key').fill('test-only-draft')
  await sheet.getByRole('switch', { name: 'Remember with password' }).click()
  await sheet.getByLabel('Encryption password').fill('test-password-long')
  await sheet.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(sheet).toHaveCount(0)
  await page.reload()
  await open.click()
  await expect(sheet.getByLabel('Encrypted settings password')).toBeVisible()
  await page.setViewportSize({ width: 365, height: 240 })
  const view = sheet.getByRole('region', { name: 'Settings content' })
  await view.hover()
  await page.mouse.wheel(0, 200)
  await expect.poll(() => view.evaluate((el) => el.scrollTop)).toBeGreaterThan(0)
  for (const name of ['Delete saved settings', 'Unlock', 'Close settings']) {
    await expect(sheet.getByRole('button', { name })).toBeInViewport({ ratio: 1 })
  }
  if (process.env.PANGRUPA_SHOTS)
    await page.screenshot({
      path: `${process.env.PANGRUPA_SHOTS}/locked.png`,
      animations: 'disabled',
    })
})
