import type { Page } from '@playwright/test'
import { test as local, build, expect, disableAccelerators, allowSoftwareGL } from './fixtures'
import { web } from './web'
import type { Frame } from '../src/viewport/camera'

const hardware = process.env.PANGRUPA_TEST_GPU === '1'
const viewport = (page: Page) => page.getByLabel('Model viewport', { exact: true })
const renderer = (page: Page) => page.locator('[data-renderer]')
const evidence = process.env.PANGRUPA_VIEWPORT_EVIDENCE

// Observe the production transports, without substituting either CAD implementation.
function observe() {
  const frames: Frame[] = []
  let meshes = 0
  const worker = Worker.prototype
  worker.postMessage = new Proxy(worker.postMessage, {
    apply(target, receiver, args) {
      if (args[0].type === 'mesh') meshes++
      if (args[0].type === 'raster') frames.push(args[0].request)
      return Reflect.apply(target, receiver, args)
    },
  })
  window.fetch = new Proxy(window.fetch, {
    apply(target, receiver, args) {
      if (String(args[0]).endsWith('/mesh')) meshes++
      if (String(args[0]).endsWith('/raster')) frames.push(JSON.parse(args[1].body))
      return Reflect.apply(target, receiver, args)
    },
  })
  // Every normal draw refreshes the dimension layer synchronously. Sample the
  // next animation frame, not the zoom label, network reply or Playwright clock.
  let start: number | undefined
  const samples: number[] = []
  let draws = 0
  const mark = () => (start ??= performance.now())
  addEventListener(
    'pointermove',
    (event) => {
      if (event.buttons === 1) mark()
    },
    true,
  )
  addEventListener('wheel', mark, true)
  const context = CanvasRenderingContext2D.prototype
  context.clearRect = new Proxy(context.clearRect, {
    apply(target, receiver, args) {
      if (receiver.canvas.ariaLabel === 'Model guides') draws++
      if (receiver.canvas.ariaLabel === 'Model guides' && start !== undefined) {
        const from = start
        start = undefined
        requestAnimationFrame(() => samples.push(performance.now() - from))
      }
      return Reflect.apply(target, receiver, args)
    },
  })
  return () => ({ meshes, frames, samples, draws })
}

// Sample the actual composited image. The material is warmer than the neutral
// grid and background in both themes. Ignore controls above/below the model.
async function capture(page: Page, name: string) {
  const box = (await viewport(page).boundingBox())!
  const png = await page.screenshot({ path: evidence && `${evidence}/${name}.png` })
  const mask = await page.evaluate(
    async ({ box, data }) => {
      const image = new Image()
      image.src = `data:image/png;base64,${data}`
      await image.decode()
      const ctx = new OffscreenCanvas(200, 180).getContext('2d')!
      ctx.drawImage(image, box.x, box.y + 90, box.width, box.height - 180, 0, 0, 200, 180)
      const pixels = ctx.getImageData(0, 0, 200, 180).data
      const hits = []
      for (let i = 0; i < pixels.length; i += 4) {
        if (pixels[i] - pixels[i + 2] > 25) hits.push(i / 4)
      }
      return hits
    },
    { box, data: png.toString('base64') },
  )
  expect(mask.length, `${name} material coverage`).toBeGreaterThan(3600)
  return new Set(mask)
}

function overlap(a: Set<number>, b: Set<number>) {
  const common = [...a].filter((i) => b.has(i)).length
  return common / (a.size + b.size - common)
}

if (hardware)
  local.use({
    channel: 'chrome',
    headless: false,
    launchOptions: { args: ['--enable-features=Vulkan', '--use-angle=vulkan'] },
  })
for (const [mode, test] of [
  ['Web', web],
  ['Local', local],
] as const) {
  test.describe(`${mode} Auto`, () => {
    for (const backend of ['webgpu', 'webgl2', 'raster'] as const) {
      test(`${backend}: orbit, zoom and camera continuity`, async ({ page }) => {
        test.skip(backend === 'webgpu' && !hardware, 'Run with PANGRUPA_TEST_GPU=1 and Vulkan')
        const id = `${mode}-${backend}`
        if (backend === 'raster') await page.evaluate(disableAccelerators)
        if (backend === 'webgl2') {
          await page.evaluate(() => {
            Object.defineProperty(navigator, 'gpu', { value: undefined })
          })
          if (!hardware) await page.evaluate(allowSoftwareGL)
        }
        if (backend === 'webgpu')
          await page.evaluate(() => {
            const request = GPUAdapter.prototype.requestDevice
            GPUAdapter.prototype.requestDevice = async function (...args) {
              const device = await request.apply(this, args)
              document.documentElement.dataset.adapter = `${this.info.vendor} ${this.info.architecture}`
              window.addEventListener('lose-device', () => device.destroy(), { once: true })
              return device
            }
          })
        const probe = await page.evaluateHandle(observe)
        const read = () => probe.evaluate((get) => get())
        await build(page)
        await expect(renderer(page)).toHaveAttribute('data-renderer', backend)
        const box = (await viewport(page).boundingBox())!
        const x = box.x + box.width / 2,
          y = box.y + box.height / 2
        const step = 180 / Math.min(Math.round(box.width), Math.round(box.height))
        const initial = await capture(page, `${id}-home`)
        async function move(direction: number, raster: boolean) {
          const count = (await read()).samples.length
          await page.mouse.move(x, y)
          await page.mouse.down()
          await page.mouse.move(x + 110 * direction, y + 32 * direction)
          await expect.poll(async () => (await read()).samples.length).toBe(count + 1)
          await page.mouse.up()
          const full = async () => {
            if (raster)
              await expect
                .poll(() =>
                  viewport(page).evaluate((c: HTMLCanvasElement) => c.width === c.clientWidth),
                )
                .toBe(true)
          }
          await full()
          const orbit = await capture(page, `${id}-${direction === 1 ? 'orbit' : 'reverse'}`)
          // Off-centre zoom leaves nonzero pan on both axes across the switch.
          await page.mouse.move(x + 120, y - 80)
          await page.mouse.wheel(0, -120 * direction)
          await expect.poll(async () => (await read()).samples.length).toBe(count + 2)
          await full()
          const zoom = await capture(page, `${id}-${direction === 1 ? 'zoom' : 'return'}`)
          expect((zoom.size / orbit.size) ** direction).toBeGreaterThan(1.25)
          return { orbit, zoom }
        }
        const { orbit, zoom } = await move(1, backend === 'raster')
        expect(overlap(initial, orbit)).toBeLessThan(0.94)
        await expect(renderer(page)).toHaveAttribute('data-renderer', backend)
        const before = await read()
        let similarity: number | undefined
        if (backend !== 'raster') {
          expect(before.meshes).toBe(1)
          expect(before.frames).toHaveLength(0)
          if (backend === 'webgpu')
            await page.evaluate(() => window.dispatchEvent(new Event('lose-device')))
          else
            await page.locator('[data-backend="webgl2"]').evaluate((node: HTMLCanvasElement) => {
              node.getContext('webgl2')!.getExtension('WEBGL_lose_context')!.loseContext()
            })
          await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
          similarity = overlap(zoom, await capture(page, `${id}-loss`))
          expect(similarity).toBeGreaterThan(0.97)
        }
        const frames = (await read()).frames
        expect(backend === 'raster' ? frames.at(-1) : frames[0]).toMatchObject({
          azimuthDegrees: expect.closeTo(-58 - 110 * step),
          elevationDegrees: expect.closeTo(20 + 32 * step),
          zoom: expect.closeTo(0.8 * Math.exp(0.18)),
          panX: expect.closeTo((120 / box.width) * (1 - Math.exp(0.18)), 3),
          panY: expect.closeTo((-80 / box.height) * (1 - Math.exp(0.18)), 3),
          projection: 'parallel',
        })
        const priorDraws = (await read()).draws
        await page.getByRole('button', { name: 'Toggle theme' }).click()
        await expect.poll(async () => (await read()).draws).toBeGreaterThan(priorDraws)
        const reverse = await move(-1, true)
        expect(overlap(initial, reverse.zoom)).toBeGreaterThan(0.97)
        await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
        console.log(
          id,
          JSON.stringify({
            adapter: await page.locator('html').getAttribute('data-adapter'),
            similarity,
            samples: (await read()).samples,
          }),
        )
      })
    }
  })
}

local('delayed Face result cannot replace a newer section axis', async ({ page }) => {
  await page.evaluate(disableAccelerators)
  await build(page)
  await expect(renderer(page)).toHaveAttribute('data-renderer', 'raster')
  const button = (name: string) => page.getByRole('button', { name, exact: true })
  const gate = Promise.withResolvers<void>()
  await page.route('**/mesh', async (route) => {
    await gate.promise
    await route.continue()
  })
  const requested = page.waitForRequest('**/mesh')
  await button('View').click()
  await button('Section').click()
  await requested
  await button('Face').click()
  await viewport(page).click()
  await button('X').click()
  const prior = await viewport(page).evaluate((c: HTMLCanvasElement) => c.toDataURL())
  gate.resolve()
  await expect
    .poll(() => viewport(page).evaluate((c: HTMLCanvasElement) => c.toDataURL()))
    .not.toBe(prior)
  await expect(button('X')).toHaveAttribute('aria-pressed', 'true')
})
