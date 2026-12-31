import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { allowSoftwareGL, expect, stubAgentCatalog, test as local } from './fixtures'
import { web } from './web'
import { provider } from './web-provider'

// Render the examples through the real turn pipeline, with a deterministic
// loopback provider. Never publish the provider form after configuring it.
for (const [mode, test] of [
  ['Web', web],
  ['Local', local],
] as const) {
  test(`${mode}: README gallery`, async ({ page }, info) => {
    test.setTimeout(120000)
    const dir = join(process.env.PANGRUPA_SHOTS ?? info.outputDir, 'gallery')
    const button = (name: string) => page.getByRole('button', { name, exact: true })
    const shot = async (name: string) => {
      await page.mouse.move(0, 0)
      await page.evaluate(() => document.fonts.ready)
      await page.screenshot({
        path: join(dir, `${name}.png`),
        animations: 'disabled',
        caret: 'hide',
      })
    }
    const lens = mode === 'Web'
    const script = await readFile(
      `../examples/${lens ? 'lens-adapter' : 'scandi-nightstand'}.pgs`,
      'utf8',
    )
    const title = lens ? 'Lens adapter' : 'Oak nightstand'
    const prompt = lens
      ? 'Design a Canon EF to Fujifilm X adapter with a 26.2 mm flange distance. Show the dimensions.'
      : 'Design a 350 mm wide nightstand with open shelves and tapered legs. Keep the height to 550 mm.'
    const reply = lens
      ? 'The adapter has three bayonet tabs and a 42 mm bore. Seven internal ribs help reduce reflections.'
      : 'The shelves are 18 mm thick. The legs angle out at 9° and sit flat on the floor.'
    if (!lens) await stubAgentCatalog(page)
    await page.evaluate(allowSoftwareGL)
    await provider(
      async (req, res) => {
        if (req.method === 'GET') return res.end(JSON.stringify({ data: [{ id: 'gpt-4o' }] }))
        let body = ''
        for await (const chunk of req) body += chunk
        const content = `${reply}\n\n\`\`\`pgs\n${script}\n\`\`\``
        if (JSON.parse(body).stream) {
          res.setHeader('Content-Type', 'text/event-stream')
          res.end(
            `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\ndata: [DONE]\n\n`,
          )
        } else res.end(JSON.stringify({ choices: [{ message: { content } }] }))
      },
      async (endpoint) => {
        if (lens) await shot('empty')
        await page.locator('#settings-trigger').click()
        const dialog = page.getByRole('dialog', { name: 'Settings' })
        await expect(dialog).toHaveCSS('opacity', '1')
        // Local settings include private filesystem paths. Publish only Web's form.
        if (lens) await shot('settings')
        await dialog.getByLabel('Endpoint URL').fill(endpoint)
        await dialog.getByLabel('API key').fill('gallery-only')
        await dialog.getByRole('button', { name: 'Save', exact: true }).click()
        await page.getByLabel('Part name').fill(title)
        await page.getByLabel('Message', { exact: true }).fill(prompt)
        await button('Send').click()
        await expect(page.getByTestId('dimensions')).toBeVisible({ timeout: 60000 })
        // The first project save may remount the viewport while the route changes.
        await expect(page).toHaveURL(/#\/projects\//)
        await expect(
          page.getByRole('complementary', { name: 'Inspector' }).getByRole('status'),
        ).toContainText('Ready', { timeout: 30000 })
        const viewport = page.locator('[data-renderer]')
        const ready = async () => {
          await expect(viewport).toHaveAttribute('data-renderer', /^(webgpu|webgl2|raster)$/)
          await expect
            .poll(
              () =>
                viewport.evaluate((node) => {
                  const backend = node.getAttribute('data-renderer')
                  const image = node.querySelector<HTMLCanvasElement>(
                    backend === 'raster'
                      ? '[aria-label="Model viewport"]'
                      : `canvas[data-backend="${backend}"]`,
                  )!
                  if (
                    !image.clientWidth ||
                    Math.abs(image.width - image.clientWidth * devicePixelRatio) > 1
                  )
                    return false
                  if (backend !== 'raster') return true
                  const pixels = image
                    .getContext('2d')!
                    .getImageData(0, image.height >> 1, image.width, 1).data
                  return pixels.some((alpha, i) => i % 4 === 3 && alpha === 255)
                }),
              { timeout: 30000 },
            )
            .toBe(true)
        }
        await ready()
        if (lens) {
          await expect
            .poll(() =>
              page.getByLabel('Model guides').evaluate((canvas: HTMLCanvasElement) => {
                if (!canvas.width || !canvas.height) return false
                const { data } = canvas
                  .getContext('2d')!
                  .getImageData(0, 0, canvas.width, canvas.height)
                return data.some((alpha, i) => i % 4 === 3 && alpha > 0)
              }),
            )
            .toBe(true)
          await shot('guides')
          await button('Guides').click()
          await button('Export').click()
          await expect(page.getByRole('menu')).toHaveCSS('opacity', '1')
          await shot('model')
        } else {
          await button('Toggle theme').click()
          await expect(button('Toggle theme')).toHaveAttribute('title', 'Light theme')
          await ready()
          await shot('dark')
          await page.setViewportSize({ width: 880, height: 760 })
          await expect(button('Show inspector')).toBeVisible()
          await ready()
          await shot('narrow')
        }
      },
    )
  })
}
