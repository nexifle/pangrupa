import { test, expect, build, disableAccelerators, allowSoftwareGL, selectOption } from './fixtures'

const hardware = process.env.PANGRUPA_TEST_GPU === '1'
if (hardware) {
  test.use({
    channel: 'chrome',
    headless: false,
    launchOptions: { args: ['--enable-features=Vulkan', '--use-angle=vulkan'] },
  })
}
const script = `let part = Box(40, 30, 20)
guideBox(at: [0, 0, 0], size: [42, 32, 22])
ruler(from: [-10, 15, 10], to: [10, 15, 10], offset: 5)
guideLine(from: [0, -20, 10], to: [0, 20, 10], label: "Center")
dimensions()`

test('View gallery fits narrow screens and keeps presets reachable', async ({ page }) => {
  await build(page, script)
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const menu = page.getByRole('dialog', { name: 'View settings' })
  for (const width of [1440, 360, 320]) {
    if (width === 360) await button('Toggle theme').click()
    await page.setViewportSize({ width, height: width === 1440 ? 900 : 640 })
    if (width === 360) await button('Close sidebar').click()
    await button('View').click()
    await expect(menu).toHaveCSS('transform', 'none')
    await expect(menu.getByRole('group', { name: 'Face style' }).getByRole('button')).toHaveCount(4)
    expect(
      await menu.evaluate(
        (el) =>
          el.scrollWidth <= el.clientWidth &&
          [...el.querySelectorAll('button')].every((b) => b.scrollWidth <= b.clientWidth),
      ),
    ).toBe(true)
    if (process.env.PANGRUPA_VIEWPORT_EVIDENCE)
      await menu.screenshot({
        path: `${process.env.PANGRUPA_VIEWPORT_EVIDENCE}/gallery-${width}.png`,
      })
    await button('Right').click()
    await expect(button('Right')).toHaveAttribute('aria-pressed', 'true')
    await button('View').click()
    await expect(menu).toHaveCount(0)
  }
})
test('View switches face, edge and lens modes and preserves projected annotations', async ({
  page,
}) => {
  const backend = hardware ? 'webgpu' : 'raster'
  const scene = page.locator('[data-renderer]')
  const canvas = page.getByLabel('Model viewport', { exact: true })
  const guides = page.getByLabel('Model guides', { exact: true })
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const directory = process.env.PANGRUPA_VIEWPORT_EVIDENCE
  async function capture(name: string) {
    if (directory) await page.screenshot({ path: `${directory}/${backend}-${name}.png` })
  }
  if (!hardware) await page.evaluate(disableAccelerators)
  await page.evaluate((hardware) => {
    if (hardware) {
      const device = GPUAdapter.prototype.requestDevice
      GPUAdapter.prototype.requestDevice = async function (...args) {
        const result = await device.apply(this, args)
        window.addEventListener('lose-device', () => result.destroy(), { once: true })
        return result
      }
    }
    const proto = CanvasRenderingContext2D.prototype
    proto.drawImage = new Proxy(proto.drawImage, {
      apply(target, ctx, args) {
        const data = ctx.canvas.dataset
        data.frames = String(Number(data.frames ?? 0) + 1)
        return Reflect.apply(target, ctx, args)
      },
    })
  }, hardware)
  await build(page, script)
  await expect(scene).toHaveAttribute('data-renderer', backend)
  const ink = () => guides.evaluate((node: HTMLCanvasElement) => node.toDataURL())
  const original = await ink()
  expect(original.length).toBeGreaterThan(10000)
  await capture('guides')
  const frames = () => canvas.getAttribute('data-frames')
  async function change(name: string) {
    const before = await frames()
    await button(name).click()
    if (!hardware) await expect.poll(frames).not.toBe(before)
  }
  await change('Guides')
  await expect.poll(ink).toBe('data:,')
  await capture('guides-off')
  let previous = await scene.screenshot()
  await button('View').click()
  for (const name of ['Shaded', 'Parallel'])
    await expect(button(name)).toHaveAttribute('aria-pressed', 'true')
  await expect(page.locator('.glass-popup')).toHaveCSS('transform', 'none')
  await capture('menu')
  for (const name of [
    'Wireframe',
    'Hidden Line',
    'Monochrome',
    'Shaded',
    'Back Edges',
    'X-Ray',
    'Perspective',
    '2-Point',
    'Parallel',
  ]) {
    await expect(button(name)).toHaveAttribute('aria-pressed', 'false')
    await change(name)
    await expect(button(name)).toHaveAttribute('aria-pressed', 'true')
    await page.keyboard.press('Escape')
    await expect(page.locator('.glass-popup')).toHaveCount(0)
    await expect(scene).toHaveAttribute('data-renderer', backend)
    const image = await scene.screenshot()
    expect(image.equals(previous), name).toBe(false)
    previous = image
    await capture(name.replaceAll(' ', '-'))
    await button('View').click()
    await expect(button(name)).toHaveAttribute('aria-pressed', 'true')
  }
  await change('2-Point')
  await expect(button('2-Point')).toHaveAttribute('aria-pressed', 'true')
  await button('Back Edges').click()
  await expect(button('Back Edges')).toHaveAttribute('aria-pressed', 'false')
  await button('Back Edges').click()
  await expect(button('Back Edges')).toHaveAttribute('aria-pressed', 'true')
  await page.keyboard.press('Escape')
  await change('Guides')
  await change('Toggle theme')
  const box = (await canvas.boundingBox())!
  const x = box.x + box.width / 2,
    y = box.y + box.height / 2
  const beforeOrbit = await ink()
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + 48, y + 25, { steps: 10 })
  await page.mouse.up()
  await page.mouse.wheel(0, -60)
  await expect.poll(ink).not.toBe(beforeOrbit)
  if (!hardware)
    await expect
      .poll(() =>
        canvas.evaluate(
          (node: HTMLCanvasElement) => node.width === node.clientWidth * devicePixelRatio,
        ),
      )
      .toBe(true)
  await expect.poll(ink).not.toBe(original)
  await capture('guides-moved')
  if (hardware) {
    const projected = await ink()
    const raster = page.waitForRequest((r) => r.url().endsWith('/raster'))
    await page.evaluate(() => window.dispatchEvent(new Event('lose-device')))
    expect((await raster).postDataJSON()).toMatchObject({
      projection: 'twoPointPerspective',
      xRay: true,
      showBackEdges: true,
      showGuides: true,
      dark: true,
    })
    await expect(scene).toHaveAttribute('data-renderer', 'raster')
    expect(await ink()).toBe(projected)
    await capture('lost')
  }
})

test('manual CPU bypasses both APIs across reload and Auto restores local rendering', async ({
  page,
}) => {
  const backend = hardware ? 'webgpu' : 'webgl2'
  if (!hardware) {
    await page.evaluate(() => Object.defineProperty(navigator, 'gpu', { value: undefined }))
    await page.evaluate(allowSoftwareGL)
    await page.addInitScript(allowSoftwareGL)
  }
  const scene = page.locator('[data-renderer]')
  const dialog = page.getByRole('dialog')
  const open = () => page.getByRole('link', { name: 'Settings' }).click()
  const field = dialog.getByRole('combobox', { name: '3D renderer' })
  const save = async (value: string) => {
    await selectOption(field, value)
    await dialog.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(dialog).toHaveCount(0)
  }
  await build(page, script)
  await expect(scene).toHaveAttribute('data-renderer', backend)
  await open()
  await page.getByRole('tab', { name: 'Processing', exact: true }).click()
  await save('CPU · MeshRaster')
  await expect(scene).toHaveAttribute('data-renderer', 'raster')
  await open()
  await page.getByRole('tab', { name: 'Processing', exact: true }).click()
  await expect(field).toHaveText('CPU · MeshRaster')
  await field.scrollIntoViewIfNeeded()
  const directory = process.env.PANGRUPA_VIEWPORT_EVIDENCE
  if (directory) await page.screenshot({ path: `${directory}/manual-cpu.png` })
  await page.keyboard.press('Escape')
  await expect(dialog).toHaveCount(0)
  await page.addInitScript((hardware) => {
    if (!navigator.gpu) Object.defineProperty(navigator, 'gpu', { value: {} })
    const adapter = navigator.gpu.requestAdapter?.bind(navigator.gpu)
    navigator.gpu.requestAdapter = (options) => {
      document.documentElement.dataset.adapter = 'requested'
      return hardware ? adapter(options) : Promise.resolve(null)
    }
    const proto = HTMLCanvasElement.prototype
    proto.getContext = new Proxy(proto.getContext, {
      apply(target, canvas, args) {
        if (args[0] === 'webgl2') document.documentElement.dataset.gl = 'requested'
        return Reflect.apply(target, canvas, args)
      },
    })
  }, hardware)
  await page.reload()
  await build(page, script)
  await expect(scene).toHaveAttribute('data-renderer', 'raster')
  await expect(page.locator('html')).not.toHaveAttribute('data-adapter', 'requested')
  await expect(page.locator('html')).not.toHaveAttribute('data-gl', 'requested')
  await open()
  await page.getByRole('tab', { name: 'Processing', exact: true }).click()
  await expect(field).toHaveText('CPU · MeshRaster')
  await save('Auto · prefer GPU')
  await expect(scene).toHaveAttribute('data-renderer', backend)
  if (!hardware) await expect(page.locator('html')).toHaveAttribute('data-gl', 'requested')
  await expect(page.locator('html')).toHaveAttribute('data-adapter', 'requested')
})
