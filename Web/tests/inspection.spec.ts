import { test, build, expect, disableAccelerators, allowSoftwareGL } from './fixtures'
import type { Page } from '@playwright/test'
import { readFile } from 'node:fs/promises'

const hardware = process.env.PANGRUPA_TEST_GPU === '1'
const accelerated = hardware ? 'webgpu' : /webgl2|webgpu/
if (hardware) {
  test.use({
    channel: 'chrome',
    headless: false,
    launchOptions: { args: ['--enable-features=Vulkan', '--use-angle=vulkan'] },
  })
}
async function stl(page: Page) {
  await button(page, 'Export').click()
  const saved = page.waitForEvent('download')
  await page.getByRole('menuitem', { name: 'STL mesh' }).click()
  return readFile(await (await saved).path())
}
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
async function choose(page: Page, name: string) {
  await button(page, 'View').click()
  await button(page, name).click()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog', { name: 'View settings' })).toHaveCount(0)
  // Keep hover feedback on the underlying Section toolbar out of pixel comparisons.
  await page.mouse.move(0, 0)
}
const canvas = (page: Page) => page.getByLabel('Model viewport', { exact: true })
const pixels = (page: Page) =>
  canvas(page).evaluate(async (node: HTMLCanvasElement) => {
    const bytes = await new Promise<Blob>((resolve) => node.toBlob((blob) => resolve(blob!)))
    return Array.from(
      new Uint8Array(await crypto.subtle.digest('SHA-256', await bytes.arrayBuffer())),
    ).join(',')
  })

async function dragInspection(page: Page, name: string) {
  const surface = page.locator('canvas[data-backend]:visible')
  const samples = await page.locator('[data-renderer]').evaluateHandle((el) => {
    const states = new Set<string>()
    const sample = () => {
      const backend = el.getAttribute('data-renderer')
      const target = el.querySelector<HTMLCanvasElement>(`canvas[data-backend="${backend}"]`)
      states.add(`${backend}:${target?.width}x${target?.height}`)
    }
    sample()
    window.addEventListener('pointermove', sample)
    return () => {
      window.removeEventListener('pointermove', sample)
      sample()
      return [...states]
    }
  })
  const start = await surface.screenshot()
  const box = (await canvas(page).boundingBox())!
  const x = box.x + box.width / 2,
    y = box.y + box.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down()
  const t = performance.now()
  await page.mouse.move(x + 140, y + 75, { steps: 24 })
  const elapsed = performance.now() - t
  await page.mouse.up()
  const states = await samples.evaluate((finish) => finish())
  console.log(`${name}: ${elapsed.toFixed(0)}ms / 24 moves, ${states.join(', ')}`)
  expect(states).toHaveLength(1)
  expect(states[0]).toMatch(/^(webgpu|webgl2):[1-9]\d*x[1-9]\d*$/)
  expect((await surface.screenshot()).equals(start)).toBe(false)
  await capture(page, name + '-orbit')
}
async function capture(page: Page, name: string) {
  const dir = process.env.PANGRUPA_VIEWPORT_EVIDENCE
  if (dir) await page.screenshot({ path: `${dir}/${name}.png` })
}

test('Section cuts a bored block, flips, aligns to faces and restores the uncut view', async ({
  page,
}) => {
  await page.evaluate(disableAccelerators, 'readback')
  await build(
    page,
    `let part = Box(50, 35, 25) - Cylinder(10, 40)
ruler(from: [-10, 0, 0], to: [10, 0, 0], offset: 5)
guideBox(at: [0, 0, 0], size: [20, 20, 20])`,
  )
  await expect(page.locator('[data-renderer=raster]')).toBeVisible()
  const ink = () =>
    page.getByLabel('Model guides').evaluate((node: HTMLCanvasElement) => node.toDataURL())
  const auto = await ink()
  expect(auto).not.toBe('data:,')
  await capture(page, 'overall')
  await button(page, 'View').click()
  await expect(button(page, 'Explode')).toHaveCount(0)
  await page.keyboard.press('Escape')
  await choose(page, 'All')
  await expect.poll(ink).not.toBe(auto)
  await choose(page, 'Auto')
  await expect.poll(ink).toBe(auto)
  const before = await pixels(page)
  await choose(page, 'Section')
  await expect.poll(() => pixels(page)).not.toBe(before)
  await capture(page, 'section')
  const first = await pixels(page)
  const slider = page.getByRole('slider', { name: 'Section position' })
  await slider.fill('0')
  await expect.poll(() => pixels(page)).toBe(before)
  await capture(page, 'section-full')
  await slider.fill('100')
  await expect(page.getByText(/No material left/)).toBeVisible()
  const opaque = () =>
    canvas(page).evaluate((el: HTMLCanvasElement) =>
      el
        .getContext('2d')!
        .getImageData(0, 0, el.width, el.height)
        .data.some((v, i) => i % 4 === 3 && v === 255),
    )
  await expect.poll(opaque).toBe(false)
  await capture(page, 'section-empty')
  await button(page, 'Flip').click()
  await expect.poll(() => pixels(page)).toBe(before)
  await slider.fill('0')
  await expect.poll(opaque).toBe(false)
  await button(page, 'Flip').click()
  await slider.fill('50')
  await expect.poll(() => pixels(page)).toBe(first)
  await button(page, 'Flip').click()
  await expect.poll(() => pixels(page)).not.toBe(first)
  await button(page, 'Z').click()
  await page.getByRole('slider', { name: 'Section position' }).fill('65')
  await button(page, 'Align to view').click()
  await button(page, 'Face').click()
  await expect.poll(() => pixels(page)).toBe(before)
  const box = (await canvas(page).boundingBox())!
  await page.mouse.click(box.x + box.width * 0.6, box.y + box.height * 0.52)
  await expect(page.getByRole('slider', { name: 'Section position' })).toBeVisible()
  await button(page, 'Toggle theme').click()
  await capture(page, 'face-dark')
  await button(page, 'Renderer: CPU').click()
  await expect(page.getByText('Idle', { exact: true })).toBeVisible()
  await capture(page, 'renderer-dark')
  await page.keyboard.press('Escape')
  await expect(button(page, 'Face')).toHaveAttribute('aria-pressed', 'true')
  await button(page, 'Toggle theme').click()
  await button(page, 'Close Section').click()
  await expect.poll(() => pixels(page)).toBe(before)
  await page.setViewportSize({ width: 456, height: 914 })
  await button(page, 'Close sidebar').click()
  await choose(page, 'Section')
  await capture(page, 'section-small')
})

test('Auto depth-tests guides independently of Back Edges', async ({ page }) => {
  if (!hardware) await page.evaluate(allowSoftwareGL)
  await build(
    page,
    `let part = Box(50, 40, 30)
guideBox(at: [0, 0, 0], size: [36, 24, 14])
guideLine(from: [-34, 0, 1], to: [34, 0, 1])`,
  )
  const scene = page.locator('[data-renderer]')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  await choose(page, 'Top')
  for (let i = 0; i < 3; i++) await button(page, 'Zoom in').click()
  await page.mouse.move(0, 0)
  await capture(page, 'depth-auto')
  const box = (await canvas(page).boundingBox())!
  const middle = () =>
    page.screenshot({
      clip: {
        x: box.x + box.width / 2 - 85,
        y: box.y + box.height / 2 - 85,
        width: 170,
        height: 170,
      },
    })
  const auto = await middle()
  const outside = () =>
    page.screenshot({
      clip: { x: box.x + 18, y: box.y + box.height / 2 - 12, width: 65, height: 24 },
    })
  const exposed = await outside()
  await choose(page, 'Overall')
  await expect.poll(async () => (await middle()).equals(auto)).toBe(true)
  await expect.poll(async () => (await outside()).equals(exposed)).toBe(false)
  await choose(page, 'All')
  await expect.poll(async () => (await middle()).equals(auto)).toBe(false)
  await capture(page, 'depth-all')
  await choose(page, 'Auto')
  await expect.poll(async () => (await middle()).equals(auto)).toBe(true)
  await choose(page, 'Section')
  await capture(page, 'depth-section')
  await dragInspection(page, 'depth')
  // In Top, back edges of the block coincide with its visible outline.
  await choose(page, 'Iso')
  const surface = page.locator('canvas[data-backend]:visible')
  const cut = await surface.screenshot()
  await choose(page, 'Back Edges')
  await expect.poll(async () => (await surface.screenshot()).equals(cut)).toBe(false)
  await capture(page, 'depth-back-edges')
  await choose(page, 'Back Edges')
  await expect.poll(async () => (await surface.screenshot()).equals(cut)).toBe(true)
  await capture(page, 'depth-restored')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
})
test('Explode separates disconnected bodies without replacing the GPU model', async ({ page }) => {
  if (!hardware) await page.evaluate(allowSoftwareGL)
  await build(page, 'let part = Box(30,25,8) + Cylinder(10,15).translated(z: 14)')
  const scene = page.locator('[data-renderer]')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  await expect
    .poll(() => page.getByLabel('Model guides').evaluate((el: HTMLCanvasElement) => el.width))
    .toBeGreaterThan(0)
  const original = await stl(page)
  await choose(page, 'Explode')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  const webgpu = (await scene.getAttribute('data-renderer')) === 'webgpu'
  const indicator = button(page, webgpu ? 'Renderer: WebGPU' : 'Renderer: WebGL 2')
  await button(page, 'Auto rotate').click()
  await indicator.hover()
  await expect(page.getByText(webgpu ? 'WGSL' : 'GLSL ES')).toBeVisible()
  await expect(page.locator('dl').filter({ hasText: 'Renderer' }).locator('dd').last()).toHaveText(
    /^[1-9]\d*$/,
  )
  await capture(page, 'renderer')
  await page.keyboard.press('Escape')
  await button(page, 'Auto rotate').click()
  await page.mouse.move(0, 0)
  const active = page.locator('canvas[data-backend]:visible')
  const before = await active.screenshot()
  await page.getByRole('slider', { name: 'Explode position' }).fill('95')
  expect((await active.screenshot()).equals(before)).toBe(false)
  await capture(page, 'explode')
  await dragInspection(page, 'explode')
  expect((await stl(page)).equals(original)).toBe(true)
  await button(page, 'Close Explode').click()
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
})

test('Section restores the original accelerated edges at the full limit even when zoomed', async ({
  page,
}) => {
  if (!hardware) await page.evaluate(allowSoftwareGL)
  await button(page, 'Edit script').click()
  await page.getByRole('combobox', { name: 'Load example' }).click()
  await page.getByRole('option', { name: 'Scandinavian nightstand, 350 mm' }).click()
  await button(page, 'Build').click()
  const scene = page.locator('[data-renderer]')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  for (let i = 0; i < 3; i++) await button(page, 'Zoom in').click()
  await choose(page, 'Section')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  await capture(page, 'cabinet-cut')
  await dragInspection(page, 'cabinet')
  const slider = page.getByRole('slider', { name: 'Section position' })
  const panel = page.getByRole('group', { name: 'Section controls' })
  const close = (await button(page, 'Close Section').boundingBox())!
  for (const axis of ['X', 'Z', 'Y']) {
    await button(page, axis).click()
    await expect(button(page, axis)).toHaveAttribute('aria-pressed', 'true')
    await page.mouse.move(0, 0)
    await capture(page, `axis-${axis}`)
    const box = (await button(page, axis).boundingBox())!
    expect(box.width).toBe(close.width)
    expect(box.height).toBe(close.width)
  }
  const bounds = await panel.boundingBox()
  const track = (await slider.boundingBox())!
  const y = track.y + track.height / 2
  await page.mouse.move(track.x + track.width / 2, y)
  await page.mouse.down()
  for (const fraction of [0.12, 0.95, 0.5]) {
    await page.mouse.move(track.x + track.width * fraction, y, { steps: 4 })
    expect(await panel.boundingBox()).toEqual(bounds)
    expect(await slider.boundingBox()).toEqual(track)
    if (fraction === 0.12) await capture(page, 'section-drag')
  }
  await page.mouse.up()
  await slider.fill('0')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  await capture(page, 'cabinet-full')
  await slider.fill('100')
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
  await expect(page.getByText(/No material left/)).toBeVisible()
  await button(page, 'Flip').click()
  await expect(scene).toHaveAttribute('data-renderer', accelerated)
})
