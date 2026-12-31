import { expect, test } from './fixtures'

test('missing pages and parts replace the workspace and link back to Parts', async ({ page }) => {
  for (const [path, title] of [
    ['projeawf', 'Page not found'],
    ['projects/00000000-0000-4000-8000-000000000001', 'Part not found'],
  ]) {
    const home = await page.getByRole('link', { name: 'New part' }).getAttribute('href')
    await page.goto(`${new URL(home!, page.url())}${path}`)
    await expect(page.getByRole('heading', { name: title })).toBeVisible()
    await expect(page.locator('.workspace')).toHaveCount(0)
    await page.getByRole('link', { name: 'Return to Parts' }).click()
    await expect(page.getByLabel('Part name')).toBeVisible()
  }
})
