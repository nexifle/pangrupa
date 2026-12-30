import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import type { Page } from '@playwright/test'
import { disableAccelerators, expect } from './fixtures'
import { web } from './web'
import fixture from '../../Contracts/v1.json' with { type: 'json' }

const shots = process.env.PANGRUPA_SHOTS
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
async function capture(page: Page, name: string) {
  if (!shots) return
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({ path: join(shots, `web-cad-${name}.png`), animations: 'disabled' })
}
async function download(page: Page, label: string, name: string) {
  await button(page, 'Export').click()
  const saving = page.waitForEvent('download')
  await page.getByRole('menuitem', { name: label }).click()
  const file = await saving
  if (shots) await file.saveAs(join(shots, name))
  const data = await readFile(await file.path())
  expect(data.length).toBeGreaterThan(80)
  return data
}

web('Web CAD: script errors, cube, save, reload, raster and portable project', async ({ page }) => {
  const requests: string[] = []
  page.on('request', (request) => requests.push(request.url()))
  await page.addInitScript(disableAccelerators)
  await page.reload()
  await page.getByLabel('Message').fill('Draft only')
  await button(page, 'Open editor').click()
  const script = page.getByLabel('Script', { exact: true })
  await script.fill('let x = 1')
  expect(requests.filter((url) => /\.wasm$|cad\.worker-/.test(url))).toEqual([])
  await button(page, 'Build').click()
  await expect(page.getByRole('alert')).toHaveText(fixture.error.message, { timeout: 30000 })
  await capture(page, 'error')
  await script.fill('let part = extrude(Polygon([[0,0],[2,2],[0,2],[2,0]]), 1) + Box(2,2,2)')
  await button(page, 'Build').click()
  await expect(page.getByRole('alert')).toHaveText(
    'Manifold could not complete the boolean operation (status 1).',
  )
  await capture(page, 'manifold-error')
  await script.fill(fixture.project.script)
  await script.press('Control+Enter')
  await expect(page.getByTestId('dimensions')).toHaveText('2.0 × 2.0 × 2.0 mm')
  await page.getByLabel('Part name').fill('Cube')
  await button(page, 'Save').click()
  await expect(page).toHaveURL(/#\/projects\//)
  await page.getByRole('link', { name: 'New part' }).click()
  await button(page, 'Open editor').click()
  await script.fill('let part = Box(3,3,3)')
  await button(page, 'Build').click()
  await expect(page.getByTestId('dimensions')).toHaveText('3.0 × 3.0 × 3.0 mm')
  await page.getByRole('link', { name: 'Cube', exact: true }).click()
  await expect(page.getByTestId('dimensions')).toHaveText('2.0 × 2.0 × 2.0 mm')
  await download(page, 'STL mesh', 'reopened-cube.stl')
  await page.reload()
  await expect(page.locator('[data-renderer]')).toHaveAttribute('data-renderer', 'raster', {
    timeout: 30000,
  })
  const canvas = page.locator('canvas[aria-label="Model viewport"]')
  await expect
    .poll(() =>
      canvas.evaluate(
        (node: HTMLCanvasElement) =>
          node.getContext('2d')!.getImageData(node.width / 2, node.height / 2, 1, 1).data[3],
      ),
    )
    .toBe(255)
  await capture(page, 'cube')
  const bytes = await download(page, 'STL mesh', 'cube.stl')
  expect(bytes.readUInt32LE(80)).toBe(12)
  expect(bytes.length).toBe(84 + 12 * 50)
  const archive = await download(page, 'Saved project', 'cube.pangrupa.json')
  expect(JSON.parse(archive.toString())).toEqual({
    name: 'Cube',
    script: fixture.project.script,
    schemaVersion: 1,
    messages: [],
    references: [],
  })
  await page
    .getByLabel('Project file')
    .setInputFiles({ name: 'cube.pangrupa.json', mimeType: 'application/json', buffer: archive })
  await expect(page.getByRole('link', { name: 'Cube', exact: true })).toHaveCount(2)
  expect(requests.filter((url) => url.includes('/api/v1/'))).toEqual([])
})

web(
  'Web CAD: interrupt an adapter build, recover the script and export all formats',
  async ({ page }) => {
    web.setTimeout(120000)
    await capture(page, 'empty')
    await button(page, 'Toggle theme').click()
    await page.getByRole('button', { name: 'Canon EF to Fuji X lens adapter' }).click()
    const script = page.getByLabel('Script', { exact: true })
    const source = await script.inputValue()
    expect(source).toContain('let mount')
    await button(page, 'Build').click()
    await page.getByRole('dialog').getByRole('button', { name: 'Cancel build' }).click()
    await expect(script).toHaveValue(source)
    await expect(page.getByRole('dialog')).toContainText('Build cancelled')
    await capture(page, 'cancelled')
    await button(page, 'Build').click()
    await expect(page.getByTestId('dimensions')).toHaveText('67.5 × 67.5 × 29.8 mm', {
      timeout: 30000,
    })
    await expect(page.locator('[data-renderer]')).toHaveAttribute(
      'data-renderer',
      /^(webgpu|webgl2|raster)$/,
      { timeout: 30000 },
    )
    await button(page, 'Save').click()
    await expect(page).toHaveURL(/#\/projects\//)
    await expect(page.locator('[data-renderer]')).toHaveAttribute(
      'data-renderer',
      /^(webgpu|webgl2|raster)$/,
      { timeout: 30000 },
    )
    await capture(page, 'adapter')
    await button(page, 'Edit script').click()
    await page.getByRole('combobox', { name: 'Load example' }).click()
    await page.getByRole('option', { name: 'Scandinavian nightstand, 350 mm' }).click()
    await expect(page.getByRole('alertdialog')).toBeVisible()
    await capture(page, 'replace')
    await page.keyboard.press('Escape')
    await expect(script).toHaveValue(source)
    await page.keyboard.press('Escape')
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await button(page, 'Toggle theme').click()
    for (const [format, label] of [
      ['stl', 'STL mesh'],
      ['3mf', '3MF model'],
      ['step', 'STEP model'],
      ['glb', 'GLB scene'],
    ]) {
      const bytes = await download(page, label, `adapter.${format}`)
      if (format === 'stl') expect(bytes.readUInt32LE(80)).toBeGreaterThan(10000)
      if (format === '3mf') expect(bytes.toString('ascii', 0, 2)).toBe('PK')
      if (format === 'glb') expect(bytes.toString('ascii', 0, 4)).toBe('glTF')
      if (format === 'step') expect(bytes.toString('ascii', 0, 13)).toBe('ISO-10303-21;')
    }
    await button(page, 'Export').click()
    await expect(page.getByRole('menuitem', { name: 'Saved project' })).toBeVisible()
    await capture(page, 'exports')
  },
)
