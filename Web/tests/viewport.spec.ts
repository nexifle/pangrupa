import type { Page } from '@playwright/test'
import { test, expect, build, disableAccelerators, allowSoftwareGL } from './fixtures'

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

async function drag(
  page: Page,
  dx: number,
  dy: number,
  steps = 12,
  button: 'left' | 'middle' = 'left',
) {
  const box = (await canvas(page).boundingBox())!
  const x = box.x + box.width / 2,
    y = box.y + box.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down({ button })
  await page.mouse.move(x + dx, y + dy, { steps })
  await page.mouse.up({ button })
}

async function evidence(page: Page, name: string) {
  const directory = process.env.PANGRUPA_VIEWPORT_EVIDENCE
  if (directory) await page.screenshot({ path: `${directory}/${name}.png` })
}

async function degrees(page: Page) {
  const { width, height } = (await canvas(page).boundingBox())!
  return 180 / Math.min(Math.round(width), Math.round(height))
}

test('dense raster previews preserve edges during orbit and restore full resolution', async ({
  page,
}) => {
  await page.evaluate(disableAccelerators)
  await build(page, 'let part = Torus(30, 8, segments: 128, tubeSegments: 64)')
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const size = () => canvas(page).evaluate((el: HTMLCanvasElement) => [el.width, el.height])
  const [width, height] = await size()
  const frames: { width: number; height: number; showEdges: boolean }[] = []
  page.on('request', (r) => {
    if (r.url().endsWith('/raster')) frames.push(r.postDataJSON())
  })
  await drag(page, 75, 25)
  await expect.poll(() => frames.at(-1)).toMatchObject({ width, height, showEdges: true })
  const previews = frames.filter((f) => f.width < width && f.height < height)
  expect(previews.length).toBeGreaterThan(0)
  for (const frame of previews) {
    expect(frame.showEdges).toBe(true)
    expect(Math.max(frame.width, frame.height)).toBeLessThanOrEqual(960)
  }
  await expect.poll(size).toEqual([width, height])
})
const backends = ['raster', 'webgl2']
if (process.env.PANGRUPA_TEST_GPU === '1') backends.push('webgpu')
for (const backend of backends) {
  test(`PGS revision on ${backend}: interrupt a reveal without losing the last frame`, async ({
    page,
  }) => {
    if (backend === 'raster') await page.evaluate(disableAccelerators)
    else if (backend === 'webgl2') {
      await page.evaluate(() => Object.defineProperty(navigator, 'gpu', { value: undefined }))
      await page.evaluate(allowSoftwareGL)
    }
    await build(page)
    await expect(renderer(page)).toHaveAttribute('data-renderer', backend)
    await drag(page, 32, 10, 3)
    const cover = page.locator('.revision-cover')
    await page.addStyleTag({
      content: '.revision-cover[data-reveal]{transition-duration:5s !important}',
    })
    await build(page, 'let part = Box(42,25,20)')
    await expect(cover).toHaveAttribute('data-reveal', '')
    await cover.evaluate((node) => {
      const [fade] = node.getAnimations()
      fade.pause()
      fade.currentTime = 1500
    })
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await build(page, 'let part = Box(48,26,20)')
    await expect(cover).toHaveAttribute('data-reveal', '')
    expect(
      await cover
        .locator('canvas')
        .evaluate(
          (node: HTMLCanvasElement) =>
            node.getContext('2d')!.getImageData(node.width / 2, node.height / 2, 1, 1).data[3],
        ),
    ).toBe(255)
    await drag(page, 16, 4, 3)
    await expect(cover).toBeHidden()
    await expect(renderer(page)).toHaveAttribute('data-renderer', backend)
    await expect(page.getByTestId('dimensions')).toHaveText('48.0 × 26.0 × 20.0 mm')
  })
}
test('Swift fallback: orbit, pan, zoom, fit, theme, selection', async ({ page }) => {
  await page.evaluate(disableAccelerators)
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

test('middle drag temporarily swaps Orbit and Pan without changing the selected tool', async ({
  page,
}) => {
  await page.evaluate(disableAccelerators)
  let camera: object = {}
  page.on('request', (r) => {
    if (r.url().endsWith('/raster')) camera = r.postDataJSON()
  })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const width = await canvas(page).evaluate((el) => el.clientWidth)
  const panX = expect.closeTo(48 / width, 5)
  const azimuthDegrees = expect.closeTo(-58 - 36 * (await degrees(page)))
  await drag(page, 48, 0, 4, 'middle')
  await expect.poll(() => camera).toMatchObject({ azimuthDegrees: -58, panX, panY: 0 })
  const pan = page.getByRole('button', { name: 'Pan', exact: true })
  await pan.click()
  await drag(page, 36, 12, 4, 'middle')
  await expect.poll(() => camera).toMatchObject({ azimuthDegrees, panX, panY: 0 })
  await expect(pan).toHaveAttribute('aria-pressed', 'true')
  await drag(page, -48, 0, 4)
  await expect.poll(() => camera).toMatchObject({ azimuthDegrees, panX: expect.closeTo(0, 5) })
})
test('fit keeps the nightstand clear of both toolbars at 820×720', async ({ page }) => {
  await page.evaluate(disableAccelerators)
  await page.setViewportSize({ width: 820, height: 720 })
  await page.getByRole('button', { name: 'Edit script' }).click()
  await page.getByRole('combobox', { name: 'Load example' }).click()
  await page.getByRole('option', { name: 'Scandinavian nightstand, 350 mm' }).click()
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
  await page.evaluate(disableAccelerators)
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
  // Dimensions can arrive while the toolbar is still inert. Click as soon as the first frame lands.
  await expect(renderer(page)).not.toHaveAttribute('data-preview', '')
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const view = button('View')
  const popup = page.locator('.glass-popup[role="dialog"]')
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
      const popup = document.querySelector('.glass-popup[role="dialog"]')
      counts.push(popup?.getAnimations().length ?? 0)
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
  await page.evaluate(disableAccelerators)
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
  await page.evaluate(disableAccelerators, 'reject' as const)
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
  await page.evaluate(disableAccelerators, 'null' as const)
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
  await expect(canvas(page)).toHaveCSS('outline-style', 'none')
  await expect(canvas(page)).toHaveCSS('box-shadow', 'none')
  expect(await renderer(page).evaluate((el) => el.getAnimations({ subtree: true }).length)).toBe(0)
})

// Read the composited image, not the GL drawing buffer (cleared after presentation).
// Sample only the model area, away from the toolbars and side panels.
async function modelPixels(page: Page) {
  const { x, y, width, height } = (await canvas(page).boundingBox())!
  const side = Math.floor(Math.min(width, height) * 0.6)
  const image = await page.screenshot({
    clip: { x: x + (width - side) / 2, y: y + (height - side) / 2, width: side, height: side },
  })
  return page.evaluate(async (png) => {
    const image = new Image()
    image.src = `data:image/png;base64,${png}`
    await image.decode()
    const ctx = new OffscreenCanvas(64, 64).getContext('2d')!
    ctx.drawImage(image, 0, 0, 64, 64)
    return Array.from(ctx.getImageData(0, 0, 64, 64).data.filter((_, index) => index % 4 === 0))
  }, image.toString('base64'))
}

test('WebGL2 draws during orbit without camera requests and retains state on context loss', async ({
  page,
}) => {
  await page.evaluate(() => Object.defineProperty(navigator, 'gpu', { value: undefined }))
  await page.evaluate(allowSoftwareGL)
  const requests: string[] = []
  page.on('request', (r) => {
    if (r.url().includes('/api/')) requests.push(r.url())
  })
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'webgl2')
  const gl = page.locator('canvas[data-backend="webgl2"]')
  await expect(gl).toBeVisible()
  expect(requests.filter((url) => url.endsWith('/mesh'))).toHaveLength(1)
  expect(requests.filter((url) => url.endsWith('/raster'))).toHaveLength(0)
  requests.length = 0
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  await button('Grid').click()
  const start = await modelPixels(page)
  // Require a filled surface and background, not just a few outline pixels.
  const contrast = (pixels: number[]) => {
    const sorted = pixels.toSorted((a, b) => a - b)
    return sorted[Math.floor(sorted.length * 0.9)] - sorted[Math.floor(sorted.length * 0.1)]
  }
  expect(contrast(start)).toBeGreaterThan(20)
  await evidence(page, 'webgl2')
  const { x, y, width, height } = (await canvas(page).boundingBox())!
  await page.mouse.move(x + width / 2, y + height / 2)
  await page.mouse.down()
  await page.mouse.move(x + width / 2 + 110, y + height / 2 + 32, { steps: 12 })
  // A cleared canvas, a static box, or just moving edges cannot pass.
  await expect
    .poll(async () => {
      const moved = await modelPixels(page)
      if (contrast(moved) <= 20) return 0
      return moved.filter((v, i) => Math.abs(v - start[i]) > 12).length
    })
    .toBeGreaterThan(start.length * 0.1)
  await page.mouse.up()
  await button('Toggle theme').click()
  await button('Select part').click()
  await evidence(page, 'webgl2-moved')
  expect(requests).toEqual([])
  const raster = page.waitForRequest((r) => r.url().endsWith('/raster'))
  await gl.evaluate((el: HTMLCanvasElement) => {
    el.getContext('webgl2')!.getExtension('WEBGL_lose_context')!.loseContext()
  })
  const step = await degrees(page)
  expect((await raster).postDataJSON()).toMatchObject({
    dark: true,
    selectedPartId: 'part',
    showGrid: false,
    azimuthDegrees: expect.closeTo(-58 - 110 * step),
    elevationDegrees: expect.closeTo(20 + 32 * step),
  })
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  await expect(gl).toBeHidden()
  expect((await coverage(page)).area).toBeGreaterThan(0.04)
  await evidence(page, 'webgl2-loss')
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
