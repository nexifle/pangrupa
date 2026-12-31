import { type Locator, type Page } from '@playwright/test'
import { join } from 'node:path'
import { expect, stubAgentCatalog, test as local } from './fixtures'
import { web } from './web'
import { provider } from './web-provider'

const script = `let part = Box(64, 36, 14) - Cylinder(10, 40)
ruler(from: [-10, 0, 7], to: [10, 0, 7], offset: 5)
dimensions()`
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
const canvas = (page: Page) => page.getByLabel('Model viewport', { exact: true })
const ink = (page: Page) =>
  page.getByLabel('Model guides').evaluate((c: HTMLCanvasElement) => c.toDataURL())

async function ready(page: Page) {
  await expect(page.locator('[data-renderer]')).toHaveAttribute(
    'data-renderer',
    /^(webgpu|webgl2|raster)$/,
    { timeout: 30000 },
  )
  await expect
    .poll(
      () =>
        page.locator('[data-renderer]').evaluate((node) => {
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
          // The hole is at the center; sample on the left half of the plate.
          return (
            image
              .getContext('2d')!
              .getImageData(Math.floor(image.width * 0.39), image.height >> 1, 1, 1).data[3] === 255
          )
        }),
      { timeout: 30000 },
    )
    .toBe(true)
}

async function drag(target: Locator, dx: number, dy: number) {
  const { mouse } = target.page()
  const rect = (await target.boundingBox())!
  const x = rect.x + rect.width / 2,
    y = rect.y + rect.height / 2
  await mouse.move(x, y)
  await mouse.down()
  try {
    await mouse.move(x + dx, y + dy, { steps: 10 })
  } finally {
    await mouse.up()
  }
}

for (const [mode, test] of [
  ['Web', web],
  ['Local', local],
] as const) {
  test(`${mode}: visual states and five-step interaction smoke`, async ({ page }, info) => {
    test.setTimeout(180000)
    const dir = join(process.env.PANGRUPA_SHOTS ?? info.outputDir, mode)
    const shot = async (name: string, target = page) => {
      await target.evaluate(() => document.fonts.ready)
      return target.screenshot({ path: join(dir, `${name}.png`), animations: 'disabled' })
    }
    const release = Promise.withResolvers<void>()
    const calls: string[] = []
    const errors: string[] = []
    page.on('pageerror', (e) => errors.push(e.message))
    if (mode === 'Local') await stubAgentCatalog(page)
    await provider(
      async (req, res) => {
        res.setHeader('Content-Type', 'application/json')
        if (req.method === 'GET')
          return res.end(
            JSON.stringify({ data: [{ id: 'gpt-4o' }], input_modalities: ['text', 'image'] }),
          )
        let body = ''
        for await (const chunk of req) body += chunk
        const n = calls.push(body)
        if (n >= 5)
          return res.writeHead(401).end(JSON.stringify({ error: { message: 'Not authorized' } }))
        const delta = (content: string) =>
          `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`
        const stream = JSON.parse(body).stream
        if (stream) res.setHeader('Content-Type', 'text/event-stream')
        if (n === 1) {
          if (stream) res.write(delta('Building the plate. '))
          await release.promise
        }
        const content =
          n === 2 || n === 4
            ? '```pgs\nlet x = 1\n```'
            : `${n === 1 ? 'Plate ready.' : 'Updated the width.'}\n\n\`\`\`pgs\n${n === 1 ? script : script.replace('64', '70')}\n\`\`\``
        if (stream) res.end(delta(content) + 'data: [DONE]\n\n')
        else res.end(JSON.stringify({ choices: [{ message: { content } }] }))
      },
      async (endpoint) => {
        const click = (name: string) => button(page, name).click()
        const sheet = page.getByRole('dialog', { name: 'Settings' })
        const open = async () => {
          await page.locator('#settings-trigger').click()
          await expect(sheet.getByLabel('Endpoint URL')).toBeVisible()
          await expect(sheet).toHaveCSS('opacity', '1')
        }
        const save = async () => {
          await sheet.getByRole('button', { name: 'Save', exact: true }).click()
          await expect(sheet).toHaveCount(0)
        }
        const message = page.getByLabel('Message', { exact: true })
        const chat = page.getByRole('log')
        const attach = page.getByRole('button', { name: /^Attach images/ })
        await expect(page.getByText('No parts yet.')).toBeVisible()
        await shot('empty')
        await open()
        await shot('settings')
        if (mode === 'Local') {
          await click('ACP')
          await expect(sheet.getByRole('combobox', { name: 'Agent profile' })).toBeVisible()
          await shot('acp')
          await click('Cancel')
          await expect(sheet).toHaveCount(0)
          await open()
        } else await expect(button(page, 'ACP')).toHaveCount(0)
        const address = sheet.getByLabel('Endpoint URL')
        await address.fill(endpoint)
        await sheet.getByLabel('API key').fill('visual-suite-only')
        await save()
        await expect(page.getByText('Try a suggestion')).toBeVisible()
        await shot('saved')
        await open()
        await expect(address).toHaveValue(endpoint)
        await click('Cancel')
        const suggestion = 'rounded 70 × 40 mm name tag'
        await click(suggestion)
        await expect(message).toHaveValue(suggestion)
        await expect(message).toBeFocused()
        await shot('i-suggestion')
        await message.press('ControlOrMeta+a')
        await page.keyboard.type('Make a 64 mm plate with a 20 mm bore')
        await expect(message).toHaveValue('Make a 64 mm plate with a 20 mm bore')
        await shot('i-typed')
        await shot('smoke-1-typed')
        try {
          await click('Send')
          await expect.poll(() => calls.length).toBe(1)
          await expect(message).toHaveValue('')
          await expect(button(page, 'Stop')).toBeEnabled()
          await shot('i-send')
          await shot('smoke-2-sent')
          await expect(chat).toContainText('Building the plate.')
          await shot('running')
          await message.fill('Use the original dimensions')
          await expect(attach).toBeDisabled()
          await expect(button(page, 'Send')).toHaveAttribute('title', 'Send instruction')
          await shot('busy')
          await message.clear()
        } finally {
          release.resolve()
        }
        await expect(chat).toContainText('Plate ready.', { timeout: 30000 })
        await ready(page)
        await shot('smoke-3-reply')
        await open()
        await shot('smoke-4-settings')
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await sheet.getByLabel('Max tokens').fill('8192')
        await save()
        await shot('smoke-5-saved')
        await open()
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await expect(sheet.getByLabel('Max tokens')).toHaveValue('8192')
        await sheet.getByLabel('Max tokens').fill('4096')
        await save()
        await shot('i-saved')
        await open()
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await expect(sheet.getByLabel('Max tokens')).toHaveValue('4096')
        await sheet.getByLabel('Max tokens').fill('1024')
        await click('Cancel')
        await expect(sheet).toHaveCount(0)
        await shot('i-cancel')
        await open()
        await expect(sheet.getByLabel('Max tokens')).toHaveValue('4096')
        await page.keyboard.press('Escape')
        await expect(sheet).toHaveCount(0)
        await shot('chat')
        await chat.getByRole('button', { name: 'Copy', exact: true }).click()
        await expect(chat.getByText('Copied')).toBeVisible()
        await shot('i-copy')
        await expect(chat.getByText('Copied')).toHaveCount(0)
        const guides = button(page, 'Guides')
        await expect.poll(() => ink(page)).not.toBe('data:,')
        await shot('guides')
        await guides.click()
        await expect.poll(() => ink(page)).toBe('data:,')
        await shot('guides-off')
        await shot('i-dock')
        // The labels are projected when a frame is actually painted, not when
        // the controls change. Also reject low-resolution drag previews.
        const redraw = async (act: () => Promise<void>) => {
          const before = await ink(page)
          await act()
          await expect
            .poll(
              async () => {
                const after = await ink(page)
                return after !== 'data:,' && after !== before
              },
              { timeout: 30000 },
            )
            .toBe(true)
          await ready(page)
        }
        await guides.click()
        await expect.poll(() => ink(page)).not.toBe('data:,')
        await redraw(() => click('Toggle theme'))
        await expect(button(page, 'Toggle theme')).toHaveAttribute('title', 'Light theme')
        await shot('i-theme')
        await shot('dark')
        await shot('guides-dark')
        await redraw(() => click('Toggle theme'))
        await expect(button(page, 'Toggle theme')).toHaveAttribute('title', 'Dark theme')
        await shot('light')
        await click('Export')
        const item = page.getByRole('menuitem', { name: 'STL mesh' })
        await expect(item).toBeEnabled()
        await expect(page.getByRole('menu')).toHaveCSS('opacity', '1')
        await shot('model')
        await page.keyboard.press('Escape')
        await click('Export')
        await expect(item).toBeVisible()
        await expect(page.getByRole('menu')).toHaveCSS('opacity', '1')
        await shot('i-export')
        await page.keyboard.press('Escape')
        await expect(item).toHaveCount(0)
        const reference = await canvas(page).screenshot()
        await redraw(() => drag(canvas(page), 88, 36))
        await shot('orbit')
        await redraw(() => page.mouse.wheel(0, -100))
        const camera = page.getByRole('group', { name: 'Camera' })
        await expect(camera).not.toContainText('100%')
        await shot('zoom')
        await redraw(() => canvas(page).press('Home'))
        await expect(camera).toContainText('100%')
        const wide = { width: 1100, height: 760 }
        const other = await page.context().newPage()
        await other.setViewportSize(wide)
        await other.goto(page.url())
        await ready(other)
        const size = (target: Page) => canvas(target).evaluate((node) => node.clientWidth)
        const width = await size(other)
        await shot('wide1100', other)
        await other.close()
        await page.bringToFront()
        await page.setViewportSize(wide)
        await expect.poll(() => size(page)).toBe(width)
        await ready(page)
        await shot('shrink')
        for (const [name, w, h] of [
          ['1024', 1024, 720],
          ['narrow', 820, 900],
        ] as const) {
          await page.setViewportSize({ width: w, height: h })
          await expect(button(page, 'Show inspector')).toBeVisible()
          await expect(message).toBeVisible()
          await ready(page)
          await shot(name)
        }
        await click('Show inspector')
        await expect(message).toBeHidden()
        await ready(page)
        await shot('narrow-inspector')
        await click('Hide inspector')
        await page.setViewportSize({ width: 1440, height: 900 })
        await expect(message).toBeVisible()
        await ready(page)
        const sidebar = page.getByRole('separator', { name: 'Resize sidebar' })
        const left = (await sidebar.boundingBox())!.x
        await drag(sidebar, 48, 0)
        await expect.poll(async () => (await sidebar.boundingBox())!.x).toBeGreaterThan(left + 40)
        await ready(page)
        await shot('resized')
        const upload = async (name: string) => {
          const picker = page.waitForEvent('filechooser')
          await attach.click()
          await (await picker).setFiles({ name, mimeType: 'image/png', buffer: reference })
          await expect(button(page, `Remove ${name}`)).toBeVisible()
        }
        await upload('Plate.png')
        await shot('attach')
        await message.fill('Make this plate 70 mm wide')
        await message.press('Enter')
        await expect(chat).toContainText('Fixed automatically after a failed attempt.', {
          timeout: 30000,
        })
        expect(calls[1]).toContain('image_url')
        expect(calls[2]).toContain('let x = 1')
        await expect(page.getByTestId('dimensions')).toContainText('70.0')
        await ready(page)
        await shot('repaired')
        await upload('Next.png')
        await expect(chat.getByText('Plate.png')).toBeVisible()
        await shot('photo')
        await click('Remove Next.png')
        await open()
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await sheet.getByLabel('Repair rounds').fill('0')
        await save()
        await message.fill('Add a bevel')
        await message.press('Enter')
        await expect(button(page, 'Retry')).toBeEnabled()
        if (mode === 'Web') {
          await chat.getByText('Error details').click()
          await expect(chat.locator('details[open] p')).toBeVisible()
        } else {
          await expect(chat.getByRole('alert')).toContainText('never defines `part`')
        }
        await shot('error')
        await redraw(() => click('Toggle theme'))
        await shot('error-dark')
        await click('Retry')
        await expect(chat).toContainText('401')
        await expect(button(page, 'Retry')).toBeEnabled()
        await shot('error-provider')
        await page.getByRole('link', { name: 'New part' }).click()
        await expect(page.getByText('Try a suggestion')).toBeVisible()
        await expect(canvas(page)).toHaveCount(0)
        await shot('i-new')
        expect(calls).toHaveLength(5)
        expect(errors).toEqual([])
      },
    )
  })
}
