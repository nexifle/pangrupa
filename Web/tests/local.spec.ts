import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { test, expect, build, disableAccelerators } from './fixtures'
import fixture from '../../Contracts/v1.json' with { type: 'json' }
import type { Project } from '../src/runtime'

const expected = fixture.build

test('native build, rotate, save, reload, reopen and export a binary STL', async ({
  page,
  localURL,
}) => {
  const external: string[] = []
  const origin = new URL(page.url()).origin
  page.on('request', (r) => {
    // Local thumbnail blob URLs inherit the page origin.
    if (new URL(r.url()).origin !== origin) external.push(r.url())
  })
  await page.getByLabel('Part name').fill(fixture.project.name)
  const response = page.waitForResponse('**/api/v1/build')
  await build(page, fixture.project.script)
  expect(await (await response).json()).toEqual({
    ...expected,
    modelId: expect.any(String),
    builtAt: expect.any(Number),
    buildDurationMS: expect.any(Number),
  })
  const canvas = page.locator('canvas[aria-label="Model viewport"]')
  const box = await canvas.boundingBox()
  const x = box!.x + box!.width / 2,
    y = box!.y + box!.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + 75, y + 45, { steps: 6 })
  await page.mouse.up()
  const stored = page.waitForResponse(
    (r) => r.url().endsWith('/projects') && r.request().method() === 'POST',
  )
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  const project: Project = await (await stored).json()
  expect(project).toEqual({
    ...fixture.project,
    id: expect.any(String),
    updatedAt: expect.any(Number),
  })
  await expect(page).toHaveURL(`${localURL}#/projects/${project.id}`)
  await page.reload()
  await expect(page.getByTestId('dimensions')).toContainText('2.0 × 2.0 × 2.0 mm')
  await page.getByRole('link', { name: 'New part' }).click()
  await page.getByRole('link', { name: 'Cube' }).click()
  await page.getByRole('button', { name: 'Edit script' }).click()
  await expect(page.getByLabel('Script', { exact: true })).toHaveValue(fixture.project.script)
  await page.keyboard.press('Escape')
  const file = page.waitForEvent('download')
  await page.getByRole('button', { name: 'Export', exact: true }).click()
  await page.getByRole('menuitem', { name: 'STL mesh' }).click()
  const download = await file
  expect(download.suggestedFilename()).toBe('Cube.stl')
  const data = await readFile(await download.path())
  expect(data.readUInt32LE(80)).toBe(12)
  expect(data.length).toBe(84 + 12 * 50)
  expect(external).toEqual([])
})

test('preserves native script error and recovers on subsequent build', async ({ page }) => {
  const response = page.waitForResponse('**/api/v1/build')
  await page.getByRole('button', { name: 'Edit script' }).click()
  await page.getByLabel('Script', { exact: true }).fill('let x = 1')
  await page.getByRole('button', { name: 'Build', exact: true }).click()
  expect(await (await response).json()).toEqual(fixture.error)
  await expect(page.getByRole('alert')).toHaveText(fixture.error.message)
  await build(page)
  await expect(page.getByRole('alert')).toHaveCount(0)
})

test('inspector, theme, settings focus and interruption', async ({ page }, info) => {
  const capture = async (name: string) => {
    await page.evaluate(() => document.fonts.ready)
    await page.screenshot({
      path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, name + '.png'),
      animations: 'disabled',
    })
  }
  await page.addInitScript(disableAccelerators)
  await page.reload()
  await expect(page.getByLabel('Part name')).toBeVisible()
  await capture('empty')
  await page.getByRole('button', { name: 'Edit script' }).click()
  const examples = page.getByRole('combobox', { name: 'Load example' })
  await examples.press('Enter')
  await expect(page.getByRole('listbox')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(examples).toBeFocused()
  await examples.click()
  await page.getByRole('option', { name: 'Scandinavian nightstand, 350 mm' }).click()
  await capture('editor')
  await page.getByRole('button', { name: 'Build', exact: true }).click()
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page).toHaveURL(/#\/projects\//)
  const dimensions = page.getByRole('button', { name: 'Dimensions' })
  await dimensions.focus()
  await page.keyboard.press('Enter')
  await expect(dimensions).toHaveAttribute('aria-expanded', 'false')
  await page.keyboard.press('Space')
  await expect(dimensions).toHaveAttribute('aria-expanded', 'true')
  const open = page.getByRole('link', { name: 'Settings' })
  const dialog = page.getByRole('dialog')
  await page.mouse.move(0, 0)
  await dimensions.blur()
  const raster = () => page.waitForResponse((r) => r.url().endsWith('/raster') && r.ok())
  const drawn = async () =>
    page.evaluate(
      () =>
        new Promise<void>((done) =>
          requestAnimationFrame(() => requestAnimationFrame(() => done())),
        ),
    )
  for (const theme of ['light', 'dark']) {
    if (theme === 'dark') {
      await Promise.all([raster(), page.getByRole('button', { name: 'Toggle theme' }).click()])
      await drawn()
    }
    await expect(page.locator('[data-renderer="raster"]')).toBeVisible()
    await capture(theme)
    await open.click()
    await expect(dialog.getByLabel('API key')).toBeVisible()
    await capture(`settings-${theme}`)
    await page.keyboard.press('Escape')
    await expect(dialog).toHaveCount(0)
    await expect(open).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(dialog).toBeVisible()
    await page.mouse.click(20, 20)
    await expect(dialog).toHaveCount(0)
    await expect(open).toBeFocused()
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await open.click()
    await dialog.getByRole('button', { name: 'Close settings' }).click()
    await expect(open).toBeFocused()
    expect(await open.evaluate((el) => getComputedStyle(el).transitionDuration)).toBe('0s')
  }
  await Promise.all([raster(), page.getByRole('button', { name: 'Toggle theme' }).click()])
  await page.setViewportSize({ width: 820, height: 900 })
  await expect
    .poll(() =>
      page
        .getByLabel('Model viewport', { exact: true })
        .evaluate((node: HTMLCanvasElement) => node.width),
    )
    .toBe(500)
  await drawn()
  await capture('narrow')
  await page.getByRole('button', { name: 'Show inspector' }).click()
  await expect(page.getByRole('complementary', { name: 'Inspector' })).toBeVisible()
  await expect(page.getByLabel('Chat')).toHaveCount(0)
  await capture('narrow-inspector')
  await page.keyboard.press('Escape')
  await expect(page.getByLabel('Chat')).toBeVisible()
})
