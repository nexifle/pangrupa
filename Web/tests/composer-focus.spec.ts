import { test, expect, stubAgentCatalog } from './fixtures'

test('message focus follows the outer composer and leaves keyboard focus on individual tools', async ({
  page,
}) => {
  const message = page.getByRole('textbox', { name: 'Message', exact: true })
  const form = page.locator('form:has(#composer)')
  const script = page.getByRole('button', { name: 'Edit script', exact: true })
  const shots = process.env.PANGRUPA_SHOTS
  for (const theme of ['light', 'dark']) {
    if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
    for (const width of [1440, 820]) {
      await page.setViewportSize({ width, height: width === 820 ? 760 : 900 })
      // The split group can still be settling from the previous viewport width.
      await expect
        .poll(() => form.evaluate((node) => node.clientWidth))
        .toBe(width === 820 ? 296 : 307)
      await message.fill('Make the handle 12 mm wider.')
      await script.focus()
      const bounds = (await form.boundingBox())!
      const shot = async (name: string) => {
        if (shots)
          await page.screenshot({
            path: `${shots}/focus-${theme}-${width}-${name}.png`,
            clip: {
              x: bounds.x - 8,
              y: bounds.y - 8,
              width: bounds.width + 16,
              height: bounds.height + 16,
            },
            animations: 'disabled',
          })
      }
      await message.click()
      await expect(message).toBeFocused()
      await shot('click')
      await expect(message).toHaveCSS('outline-style', 'none')
      await expect(form).toHaveCSS('outline-style', 'solid')
      await expect(form).toHaveCSS('outline-width', '1px')
      await page.keyboard.press('Tab')
      await expect(script).toBeFocused()
      await expect(script).toHaveCSS('outline-style', 'solid')
      await expect(script).toHaveCSS('outline-width', '1px')
      await expect(form).toHaveCSS('outline-style', 'none')
      await shot('tool')
      await page.keyboard.press('Shift+Tab')
      await expect(message).toBeFocused()
      await expect(form).toHaveCSS('outline-style', 'solid')
      await expect(form).toHaveCSS('outline-width', '1px')
      await expect(message).toHaveCSS('outline-style', 'none')
      expect(await form.boundingBox()).toEqual(bounds)
      await shot('tab')
    }
  }
  await page.emulateMedia({ forcedColors: 'active' })
  await message.click()
  await expect(form).toHaveCSS('outline-style', 'solid')
  await expect(form).toHaveCSS('outline-width', '1px')
  await expect(message).toHaveCSS('outline-style', 'none')
})

test('search focus stays inset on the field without shifting its contents', async ({ page }) => {
  await stubAgentCatalog(page)
  for (const name of ['Search parts', 'Search models']) {
    if (name === 'Search models')
      await page.getByRole('button', { name: 'Choose model and reasoning' }).click()
    const input = page.getByLabel(name, { exact: true })
    const field = name === 'Search parts' ? input : page.locator('label').filter({ has: input })
    await input.click()
    await expect(input).toBeFocused()
    await expect(field).toHaveCSS('outline-width', '1px')
    await expect(field).toHaveCSS('outline-offset', '-1px')
    await page.keyboard.type('bracket')
    await expect(field).toHaveCSS('outline-width', '1px')
    // The picker can still be moving; measure layout within the field, not its transform.
    const layout = () =>
      input.evaluate((el: HTMLElement) => [
        el.offsetLeft,
        el.offsetTop,
        el.offsetWidth,
        el.offsetHeight,
      ])
    const bounds = await layout()
    await page.keyboard.press('Shift+Tab')
    await expect(field).toHaveCSS('outline-style', 'none')
    expect(await layout()).toEqual(bounds)
    await page.keyboard.press('Tab')
    await expect(input).toBeFocused()
    await expect(field).toHaveCSS('outline-width', '1px')
    await expect(field).toHaveCSS('outline-offset', '-1px')
    expect(await layout()).toEqual(bounds)
    if (field !== input) await expect(input).toHaveCSS('outline-style', 'none')
  }
})
