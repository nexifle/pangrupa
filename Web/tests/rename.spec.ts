import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, test } from './fixtures'
import { web } from './web'

const archive = {
  schemaVersion: 1,
  name: '==========',
  script: 'let part = Box(40, 30, 20)',
  messages: [{ role: 'user', text: 'Make a box', attachments: [] }],
  references: [{ name: 'Notes.txt', mime: 'text/plain', data: 'SGVsbG8=' }],
}

for (const [mode, run] of [
  ['Local', test],
  ['Web', web],
] as const) {
  run(`${mode}: draft rename follows the part and downloads without saving`, async ({ page }) => {
    const button = (name: string) => page.getByRole('button', { name, exact: true })
    const name = page.getByLabel('Part name')
    const canon = page.getByRole('link', { name: 'canon', exact: true })
    const saved = page.locator('.inspector button').filter({ hasText: 'Saved project' })
    const capture = async (state: string) => {
      if (process.env.PANGRUPA_SHOTS)
        await page.screenshot({
          path: join(process.env.PANGRUPA_SHOTS, `rename-${mode}-${state}.png`),
          animations: 'disabled',
        })
    }
    const checkArchive = async () => {
      const file = page.waitForEvent('download')
      await saved.click()
      const download = await file
      expect(download.suggestedFilename()).toBe('canon.pangrupa.json')
      expect(JSON.parse(await readFile(await download.path(), 'utf8'))).toEqual({
        ...archive,
        name: 'canon',
      })
    }
    await page.getByLabel('Project file').setInputFiles({
      name: 'box.json',
      mimeType: 'application/json',
      buffer: Buffer.from(JSON.stringify(archive)),
    })
    await expect(name).toHaveValue(archive.name)
    const url = page.url()
    await name.fill('canon')
    await expect(canon).toBeVisible()
    const search = page.getByLabel('Search parts')
    await search.fill('===')
    await expect(page.getByText('No matching parts.')).toBeVisible()
    await search.fill('CaNoN')
    await expect(canon).toBeVisible()
    await search.clear()
    await page.getByRole('link', { name: 'New part' }).click()
    await expect(page).not.toHaveURL(url)
    await canon.click()
    await expect(page).toHaveURL(url)
    await expect(name).toHaveValue('canon')
    if (mode === 'Local') await expect(page.getByTestId('dimensions')).toBeVisible()
    await expect(saved).toContainText('canon.pangrupa.json')
    await button('Export').click()
    const menu = page.getByRole('menuitem')
    await expect(menu.filter({ hasText: 'canon.' })).toHaveCount(mode === 'Local' ? 6 : 2)
    await capture('edited')
    await page.keyboard.press('Escape')
    await button('Toggle theme').click()
    await name.fill('Mounting bracket ' + 'A'.repeat(80))
    await expect(saved.locator('svg')).toHaveCount(2)
    expect(
      await saved.locator('svg').evaluateAll((icons) => icons.map((icon) => icon.clientWidth)),
    ).toEqual([16, 15])
    await button('Export').click()
    const suffix = menu.getByText('.pangrupa.json', { exact: true })
    await expect(suffix).toBeInViewport({ ratio: 1 })
    await capture('long')
    await page.keyboard.press('Escape')
    await name.fill('canon')
    await button('Edit script').click()
    await page.getByRole('textbox', { name: 'Script', exact: true }).fill('let part = Box(5,5,5)')
    await button('Close editor').click()
    await checkArchive()
    await page.reload()
    await expect(name).toHaveValue(archive.name)
    await name.fill('canon')
    await button('Save').click()
    await expect(button('Save')).toHaveCount(0)
    await expect(canon).toBeVisible()
    await page.reload()
    await expect(page).toHaveURL(url)
    await expect(name).toHaveValue('canon')
    await checkArchive()
  })
}

web('a script-only draft does not rename an archive updated in another tab', async ({ page }) => {
  await page.getByLabel('Project file').setInputFiles({
    name: 'box.json',
    mimeType: 'application/json',
    buffer: Buffer.from(JSON.stringify(archive)),
  })
  await expect(page.getByLabel('Part name')).toHaveValue(archive.name)
  await page.getByRole('button', { name: 'Edit script', exact: true }).click()
  await page.getByRole('textbox', { name: 'Script', exact: true }).fill('let part = Box(5,5,5)')
  await page.getByRole('button', { name: 'Close editor' }).click()
  const other = await page.context().newPage()
  await other.goto(page.url())
  await other.getByLabel('Part name').fill('Saved elsewhere')
  const save = other.getByRole('button', { name: 'Save', exact: true })
  await save.click()
  await expect(save).toHaveCount(0)
  await page.getByRole('button', { name: 'Export', exact: true }).click()
  const file = page.waitForEvent('download')
  await page.getByRole('menuitem', { name: 'Saved project' }).click()
  expect(JSON.parse(await readFile(await (await file).path(), 'utf8'))).toEqual({
    ...archive,
    name: 'Saved elsewhere',
  })
})
