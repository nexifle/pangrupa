import type { Page } from '@playwright/test'
import { test, expect, build } from './fixtures'

const canvas = (page: Page) => page.getByLabel('Model viewport', { exact: true })
const renderer = (page: Page) => page.locator('[data-renderer]')

// Alpha excludes the faint grid: a blank canvas is not a successful fallback.
async function coverage(page: Page) {
  return canvas(page).evaluate((node: HTMLCanvasElement) => {
    const { width, height } = node
    const data = node.getContext('2d')!.getImageData(0, 0, width, height).data
    let total = 0,
      x = 0
    for (let i = 3; i < data.length; i += 4)
      if (data[i] === 255) {
        total++
        x += (i >> 2) % width
      }
    return { area: total / (width * height), x: x / (total * width) }
  })
}

async function drag(page: Page, dx: number, dy: number, steps = 12) {
  const box = (await canvas(page).boundingBox())!
  const x = box.x + box.width / 2,
    y = box.y + box.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + dx, y + dy, { steps })
  await page.mouse.up()
}

async function evidence(page: Page, name: string) {
  const directory = process.env.PANGRUPA_VIEWPORT_EVIDENCE
  if (directory) await page.screenshot({ path: `${directory}/${name}.png` })
}

async function degrees(page: Page) {
  const { width, height } = (await canvas(page).boundingBox())!
  return 180 / Math.min(Math.round(width), Math.round(height))
}
test('Swift fallback: orbit, pan, zoom, fit, theme, selection', async ({ page }) => {
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'gpu', { value: undefined })
  })
  const cameras: {
    azimuthDegrees: number
    zoom: number
    dark: boolean
    selectedPartId?: string
  }[] = []
  page.on('request', (r) => {
    if (r.url().endsWith('/raster')) cameras.push(r.postDataJSON())
  })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const first = await coverage(page)
  expect(first.area).toBeGreaterThan(0.04)
  await evidence(page, 'raster')
  await canvas(page).evaluate((element: HTMLCanvasElement) => {
    const ctx = element.getContext('2d')!
    ctx.drawImage = new Proxy(ctx.drawImage, {
      apply(target, receiver, args) {
        element.dataset.frames = String(Number(element.dataset.frames ?? 0) + 1)
        return Reflect.apply(target, receiver, args)
      },
    })
  })
  const start = Date.now()
  await drag(page, 110, 32, 100)
  const count = Number(await canvas(page).getAttribute('data-frames'))
  expect(count).toBeGreaterThan(0)
  test.info().annotations.push({
    type: 'continuous drag',
    description: `${count} frames in ${Date.now() - start} ms`,
  })
  const orbit = -58 - 110 * (await degrees(page))
  await expect.poll(() => cameras.at(-1)?.azimuthDegrees).toBeCloseTo(orbit)
  await page.getByRole('button', { name: 'Pan', exact: true }).click()
  await drag(page, 38, 0)
  await expect.poll(async () => (await coverage(page)).x).toBeGreaterThan(0.53)
  const pan = await coverage(page)
  await page.mouse.wheel(0, -130)
  await expect.poll(async () => (await coverage(page)).area).toBeGreaterThan(pan.area * 1.2)
  await evidence(page, 'raster-moved')
  await page.getByRole('button', { name: 'Fit model' }).click()
  await expect.poll(async () => (await coverage(page)).area).toBeCloseTo(first.area, 3)
  await page.getByRole('button', { name: 'Toggle theme' }).click()
  await page.getByRole('button', { name: 'Select part', exact: true }).click()
  await expect
    .poll(() => cameras.at(-1))
    .toMatchObject({ dark: true, selectedPartId: 'part', zoom: 0.8 })
})

test('fit keeps the nightstand clear of both toolbars at 820×720', async ({ page }) => {
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'gpu', { value: undefined })
  })
  await page.setViewportSize({ width: 820, height: 720 })
  await page.getByRole('button', { name: 'Edit script' }).click()
  await page.getByLabel('Load example').selectOption({ label: 'Scandinavian nightstand, 350 mm' })
  await page.getByRole('button', { name: 'Build', exact: true }).click()
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const bounds = await canvas(page).evaluate((el: HTMLCanvasElement) => {
    const pixels = el.getContext('2d')!.getImageData(0, 0, el.width, el.height).data
    const edge = (i: number) => Math.floor(i / (4 * el.width))
    return [
      edge(pixels.findIndex((v, i) => i % 4 === 3 && v === 255)),
      el.height - edge(pixels.findLastIndex((v, i) => i % 4 === 3 && v === 255)),
    ]
  })
  expect((await coverage(page)).area).toBeGreaterThan(0.04)
  expect(bounds[0]).toBeGreaterThan(78)
  expect(bounds[1]).toBeGreaterThan(54)
  await evidence(page, 'narrow-fit')
})

test('View presets and automatic rotation can be interrupted', async ({ page }) => {
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'gpu', { value: null })
  })
  let last:
    | { azimuthDegrees: number; elevationDegrees: number; showEdges: boolean; showGrid: boolean }
    | undefined
  page.on('request', (r) => {
    if (r.url().endsWith('/raster')) last = r.postDataJSON()
  })
  const control = (name: string) => page.getByRole('button', { name, exact: true })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  await control('View').click()
  await page.keyboard.press('Escape')
  await expect(control('View')).toBeFocused()
  await control('View').click()
  await control('Top').click()
  await control('Grid').click()
  await control('Edges').click()
  await expect
    .poll(() => last)
    .toMatchObject({ azimuthDegrees: -90, elevationDegrees: 90, showGrid: false, showEdges: false })
  await control('Auto rotate').click()
  await expect.poll(() => last?.azimuthDegrees).toBeGreaterThan(-90)
  await drag(page, 20, -20)
  await expect(control('Auto rotate')).toHaveAttribute('aria-pressed', 'false')
  await control('Fit model').click()
  await expect
    .poll(() => last)
    .toMatchObject({ azimuthDegrees: -58, elevationDegrees: 20, showGrid: false, showEdges: false })
})

test('View and the drag lens follow input modality, not popup autofocus', async ({ page }) => {
  await build(page)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const view = button('View')
  const popup = page.locator('.glass-popup')
  const lens = page.locator('.drag-lens')
  const rect = (await view.boundingBox())!
  const trigger = () => page.mouse.click(rect.x + rect.width / 2, rect.y + rect.height / 2)
  await trigger()
  await page.keyboard.press('Escape')
  await expect(view).toHaveAttribute('aria-expanded', 'false')
  await expect(view).toBeFocused()
  await trigger()
  await expect(button('Wireframe')).toBeFocused()
  await expect(popup).toHaveCSS('transition-duration', '0.21s, 0.14s')
  await page.keyboard.press('Escape')
  await expect(popup).toHaveCount(0)
  const orbit = button('Orbit')
  await button('Pan').click()
  const point = (await orbit.boundingBox())!
  // Sample in the next click, before Base UI can unmount the keyboard-dismissed popup.
  const clicks = await orbit.evaluateHandle((el) => {
    const counts: number[] = []
    el.addEventListener('click', () => {
      counts.push(document.querySelector('.glass-popup')?.getAnimations().length ?? 0)
    })
    return counts
  })
  await view.press('Enter')
  await expect(popup).toHaveCSS('transition-duration', '0s')
  await page.keyboard.press('Escape')
  await page.mouse.click(point.x + point.width / 2, point.y + point.height / 2)
  expect(await clicks.jsonValue()).toEqual([0])
  await expect(orbit).toHaveAttribute('aria-pressed', 'true')
  await expect(lens).toHaveCSS('transition-duration', '0.21s')
  await button('Pan').press('Space')
  await expect(button('Pan')).toHaveAttribute('aria-pressed', 'true')
  await expect(lens).toHaveCSS('transition-duration', '0s')
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await orbit.click()
  await expect(lens).toHaveCSS('transition-duration', '0s')
  await trigger()
  await expect(popup).toHaveCSS('transition-duration', '0s')
})

test('manual camera commands take over automatic rotation, including reduced motion', async ({
  page,
}) => {
  await page.evaluate(() => Object.defineProperty(navigator, 'gpu', { value: undefined }))
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const spin = button('Auto rotate')
  const interrupt = async (command: () => Promise<void>) => {
    await spin.click()
    await expect(spin).toHaveAttribute('aria-pressed', 'true')
    await command()
    await expect(spin).toHaveAttribute('aria-pressed', 'false')
  }
  for (const name of ['Zoom in', 'Zoom out', 'Rotate left', 'Rotate right', 'Fit model']) {
    await interrupt(() => button(name).click())
    if (name.startsWith('Zoom'))
      await expect(page.getByRole('group', { name: 'Camera' })).toContainText(
        name === 'Zoom in' ? '116%' : '100%',
      )
  }
  await interrupt(async () => {
    await button('View').click()
    await button('Front').click()
  })
  await interrupt(async () => {
    await canvas(page).hover()
    await page.mouse.wheel(0, -80)
  })
  for (const key of ['=', '-', 'Home', 'ArrowLeft', 'Escape'])
    await interrupt(() => canvas(page).press(key))
})
test('a delayed raster cannot paint over the new selection', async ({ page }) => {
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'gpu', {
      value: {
        requestAdapter: async () => {
          throw Error('Adapter failed')
        },
      },
    })
  })
  // Hold the first real render through a selection change. When the newest
  // camera reaches the server, the stale PNG must still be unpainted.
  const requests: import('@playwright/test').Route[] = []
  await page.route('**/models/*/raster', (route) => {
    requests.push(route)
  })
  await build(page)
  await expect.poll(() => requests.length).toBe(1)
  await page.getByRole('button', { name: 'Select part', exact: true }).click()
  await requests[0].continue()
  await expect.poll(() => requests.length).toBe(2)
  expect(requests[1].request().postDataJSON()).toMatchObject({ selectedPartId: 'part' })
  expect((await coverage(page)).area).toBe(0)
  await requests[1].continue()
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  expect((await coverage(page)).area).toBeGreaterThan(0.04)
})
test('Escape interrupts drag, reduced-motion keyboard input takes effect immediately', async ({
  page,
}) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'gpu', { value: { requestAdapter: async () => null } })
  })
  let latest: object = {}
  page.on('request', (r) => {
    if (r.url().endsWith('/raster')) latest = r.postDataJSON()
  })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const box = (await canvas(page).boundingBox())!
  const x = box.x + box.width / 2,
    y = box.y + box.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + 40, y)
  await page.keyboard.press('Escape')
  await page.mouse.move(x + 80, y)
  await page.mouse.up()
  await expect(canvas(page)).toBeFocused()
  const step = await degrees(page)
  await expect.poll(() => latest).toMatchObject({ azimuthDegrees: expect.closeTo(-58 - 40 * step) })
  for (const key of ['ArrowRight', 'ArrowLeft', '=', '-', 'Home', 'ArrowDown'])
    await page.keyboard.press(key)
  await expect
    .poll(() => latest)
    .toMatchObject({
      azimuthDegrees: -58,
      elevationDegrees: expect.closeTo(20 + 20 * step),
      zoom: 0.8,
    })
  await expect(canvas(page)).toBeFocused()
  expect(await renderer(page).evaluate((el) => el.getAnimations({ subtree: true }).length)).toBe(0)
})
// Diagnostic for a machine with a display and a Vulkan adapter. No flags or
// test hooks are needed in the shipped app. The captured device is real Dawn.
if (process.env.PANGRUPA_TEST_GPU === '1') {
  test.use({
    channel: 'chrome',
    headless: false,
    launchOptions: { args: ['--enable-features=Vulkan', '--use-angle=vulkan'] },
  })
}
test.describe('hardware WebGPU', () => {
  test.skip(process.env.PANGRUPA_TEST_GPU !== '1', 'Requires windowed Chrome and a Vulkan adapter')
  test('camera is local and a lost device keeps the current selection, theme and camera', async ({
    page,
  }) => {
    const requests: string[] = []
    page.on('console', (message) => {
      if (message.text().match(/adapter|webgpu|device lost/i))
        test.info().annotations.push({ type: 'WebGPU diagnostic', description: message.text() })
    })
    page.on('request', (r) => {
      if (r.url().includes('/api/')) requests.push(r.url())
    })
    await page.evaluate(() => {
      const original = GPUAdapter.prototype.requestDevice
      GPUAdapter.prototype.requestDevice = async function (...args) {
        const device = await original.apply(this, args)
        window.addEventListener('lose-device', () => device.destroy(), { once: true })
        const { vendor, architecture, isFallbackAdapter } = this.info
        Object.assign(document.documentElement.dataset, { vendor, architecture, isFallbackAdapter })
        return device
      }
    })
    await build(page)
    await expect(renderer(page)).toHaveAttribute('data-renderer', 'webgpu')
    await expect(page.locator('html')).toHaveAttribute('data-is-fallback-adapter', 'false')
    test.info().annotations.push({
      type: 'adapter',
      description: await page
        .locator('html')
        .evaluate((element) => `${element.dataset.vendor} ${element.dataset.architecture}`),
    })
    expect(requests.filter((url) => url.endsWith('/mesh'))).toHaveLength(1)
    await evidence(page, 'gpu')
    requests.length = 0
    await drag(page, 65, 15)
    await page.getByRole('button', { name: 'Pan', exact: true }).click()
    await drag(page, 22, -10)
    await page.mouse.wheel(0, -120)
    await page.getByRole('button', { name: 'Toggle theme' }).click()
    await page.getByRole('button', { name: 'Select part', exact: true }).click()
    await evidence(page, 'gpu-moved')
    expect(requests).toEqual([])
    const raster = page.waitForRequest((r) => r.url().endsWith('/raster'))
    await page.evaluate(() => {
      window.dispatchEvent(new Event('lose-device'))
    })
    const frame = (await raster).postDataJSON()
    expect(frame).toMatchObject({ dark: true, selectedPartId: 'part' })
    const step = await degrees(page)
    expect(frame.azimuthDegrees).toBeCloseTo(-58 - 65 * step)
    expect(frame.elevationDegrees).toBeCloseTo(20 + 15 * step)
    expect(frame.zoom).toBeCloseTo(0.8 * Math.exp(0.18))
    expect(frame.panX).toBeGreaterThan(0)
    expect(frame.panY).toBeLessThan(0)
    await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
    expect((await coverage(page)).area).toBeGreaterThan(0.04)
    await evidence(page, 'gpu-loss')
    await page.getByRole('button', { name: 'Fit model' }).click()
    await expect.poll(async () => (await coverage(page)).x).toBeCloseTo(0.5, 2)
  })
})
