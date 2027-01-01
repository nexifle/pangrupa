import { expect, test } from './fixtures'
import { web } from './web'

async function importPart(page: import('@playwright/test').Page, name: string) {
  await page.getByLabel('Project file').setInputFiles({
    name: 'part.json',
    mimeType: 'application/json',
    buffer: Buffer.from(
      JSON.stringify({
        schemaVersion: 1,
        name,
        script: 'let part = Box(40, 30, 20)',
        messages: [],
        references: [{ name: 'Notes.txt', mime: 'text/plain', data: 'SGVsbG8=' }],
      }),
    ),
  })
  await expect(page.getByLabel('Part name')).toHaveValue(name)
}

for (const [mode, run] of [
  ['Local', test],
  ['Web', web],
] as const) {
  run(`${mode}: changing one part in another tab protects the entire batch`, async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    const save = (tab: typeof page) => tab.getByRole('button', { name: 'Save', exact: true })
    for (const name of ['Base', 'Cover']) await importPart(page, name)
    const other = await page.context().newPage()
    await other.goto(page.url())
    await expect(other.getByLabel('Part name')).toHaveValue('Cover')
    await page.getByRole('button', { name: 'Select', exact: true }).click()
    for (const name of ['Base', 'Cover']) await page.getByRole('checkbox', { name }).click()
    await page.getByRole('button', { name: 'Delete', exact: true }).click()
    await other.getByLabel('Part name').fill('New cover')
    await save(other).click()
    await expect(save(other)).toHaveCount(0)
    await other.close()
    const dialog = page.getByRole('alertdialog')
    await dialog.getByRole('button', { name: 'Delete' }).click()
    await expect(dialog.getByRole('alert')).toContainText('changed')
    await page.reload()
    for (const name of ['Base', 'New cover'])
      await expect(page.getByRole('link', { name, exact: true })).toBeVisible()
  })

  run(`${mode}: confirm individual and filtered batch deletion`, async ({ page }) => {
    const button = (name: string) => page.getByRole('button', { name, exact: true })
    const dialog = page.getByRole('alertdialog')
    const confirm = dialog.getByRole('button', { name: 'Delete', exact: true })
    const search = page.getByLabel('Search parts')
    const nameField = page.getByLabel('Part name')
    const shots = process.env.PANGRUPA_SHOTS
    for (const name of ['Mount', 'Gear', 'Axle']) await importPart(page, name)
    await nameField.fill('Spindle')
    const trigger = button('Delete Gear')
    await trigger.click()
    await page.keyboard.press('Escape')
    await expect(dialog).toBeHidden()
    await expect(trigger).toBeFocused()
    await trigger.click()
    await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeFocused()
    if (shots)
      await dialog.screenshot({ path: `${shots}/${mode}-single.png`, animations: 'disabled' })
    await confirm.click()
    await expect(trigger).toHaveCount(0)
    await expect(nameField).toHaveValue('Spindle')
    if (mode === 'Web') await button('Toggle theme').click()
    await button('Select').click()
    const check = (name: string) => page.getByRole('checkbox', { name, exact: true })
    await check('Mount').click()
    if (shots)
      await page.screenshot({
        path: `${shots}/${mode}-select.png`,
        animations: 'disabled',
        clip: { x: 0, y: 0, width: 335, height: 376 },
      })
    await search.fill('spin')
    await check('Spindle').click()
    await button('Delete').click()
    await expect(dialog).toContainText('Delete 2 parts?')
    await expect(dialog).toContainText('Mount')
    await expect(dialog).toContainText('Spindle')
    if (shots)
      await dialog.screenshot({ path: `${shots}/${mode}-multi.png`, animations: 'disabled' })
    await dialog.getByRole('button', { name: 'Cancel' }).click()
    await expect(check('Spindle')).toBeChecked()
    await page.getByTestId('sidebar').getByRole('button', { name: 'Delete', exact: true }).click()
    await confirm.click()
    await expect(page.getByText('No parts yet.')).toBeVisible()
    await expect(nameField).toHaveValue('New part')
    await page.reload()
    await expect(page.getByText('No parts yet.')).toBeVisible()
    if (mode === 'Web')
      expect(
        await page.evaluate(async () => {
          const folder = await (
            await navigator.storage.getDirectory()
          ).getDirectoryHandle('pangrupa-v1')
          const files: string[] = []
          for await (const file of folder.keys()) files.push(file)
          return files
        }),
      ).toEqual([])
  })
}
