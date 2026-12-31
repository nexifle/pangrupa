import { createServer } from 'node:http'
import { once } from 'node:events'
import type { AddressInfo } from 'node:net'
import { test as local, expect, selectOption } from './fixtures'
import { web } from './web'

for (const [label, test, native] of [
  ['Local', local, true],
  ['Web', web, false],
] as const) {
  test(`${label}: limits, reset, cancellation and reopening`, async ({ page }) => {
    const open = page.locator('#settings-trigger')
    const sheet = page.getByRole('dialog')
    const save = sheet.getByRole('button', { name: 'Save', exact: true })
    const renderer = sheet.getByRole('combobox', { name: '3D renderer' })
    const fields = [
      'Max tokens',
      'AI timeout (s)',
      'Repair rounds',
      'Turn budget (s)',
      ...(native ? ['STL limit (MiB)'] : []),
    ]
    const saved = ['4096', '50', '0', '150', '2']
    const defaults = ['32768', '600', '3', '900', '20']
    const shots = process.env.PANGRUPA_SHOTS
    for (const theme of ['light', 'dark']) {
      if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
      await open.click()
      await expect(sheet.getByLabel('Max tokens')).toHaveValue('32768')
      await expect(sheet).toHaveCSS('opacity', '1')
      await page.evaluate(() => document.fonts.ready)
      if (shots) await page.screenshot({ path: `${shots}/${label}-settings-${theme}.png` })
      if (theme === 'light') await sheet.getByRole('button', { name: 'Cancel' }).click()
    }
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await sheet.getByLabel('Max tokens').fill('65537')
    await page.getByRole('tab', { name: 'Appearance', exact: true }).click()
    await save.click()
    await expect(sheet.getByLabel('Max tokens')).toBeFocused()
    for (const [i, name] of fields.entries()) await sheet.getByLabel(name).fill(saved[i])
    if (native) {
      await expect(sheet).toContainText('settings.json')
      await expect(sheet).toContainText('Effective STL limit: 2 MiB')
      await selectOption(renderer, 'CPU · MeshRaster')
    } else {
      await expect(sheet).not.toContainText('settings.json')
      await expect(sheet.getByLabel('STL limit (MiB)')).toHaveCount(0)
      await expect(sheet).toContainText('the Pangrupa app for STL attachments')
      await expect(sheet.getByRole('button', { name: 'Quit' })).toHaveCount(0)
      await expect(sheet.getByRole('button', { name: 'ACP' })).toHaveCount(0)
    }
    await save.click()
    await expect(sheet).toHaveCount(0)
    if (native) await page.reload()
    await open.click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    for (const [i, name] of fields.entries())
      await expect(sheet.getByLabel(name)).toHaveValue(saved[i])
    if (native) await expect(renderer).toHaveText('CPU · MeshRaster')
    const reset = sheet.getByRole('button', { name: 'Reset to defaults' })
    const confirm = page.getByRole('alertdialog', { name: 'Reset to defaults?' })
    const applyReset = async () => {
      await reset.click()
      await expect(confirm.getByRole('button', { name: 'Cancel' })).toBeFocused()
      await confirm.getByRole('button', { name: 'Reset', exact: true }).click()
      await expect(confirm).toHaveCount(0)
    }
    await sheet.getByLabel('Max tokens').fill('5000')
    await reset.click()
    // Escape during entry must dismiss only the nested alert, not Settings.
    await page.keyboard.press('Escape')
    await expect(confirm).toHaveCount(0)
    await expect(reset).toBeFocused()
    await expect(sheet.getByLabel('Max tokens')).toHaveValue('5000')
    await applyReset()
    for (const [i, name] of fields.entries())
      await expect(sheet.getByLabel(name)).toHaveValue(defaults[i])
    if (native) await expect(renderer).toHaveText('Auto · prefer GPU')
    await page.keyboard.press('Escape')
    await open.click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(sheet.getByLabel('Max tokens')).toHaveValue('4096')
    await applyReset()
    await save.click()
    await open.click()
    await expect(sheet.getByLabel('Max tokens')).toHaveValue('32768')
  })

  test(`${label}: explicit metadata and one consented synthetic image request`, async ({
    page,
  }) => {
    const calls: string[] = []
    const images: string[] = []
    const server = createServer(async (req, res) => {
      if (!native) {
        res.setHeader('Access-Control-Allow-Origin', '*')
        res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type')
      }
      if (req.method === 'OPTIONS') return res.end()
      calls.push(`${req.method} ${req.url}`)
      if (req.headers.authorization !== 'Bearer test-vision-key') return res.writeHead(401).end()
      res.setHeader('Content-Type', 'application/json')
      if (req.method === 'GET')
        return res.end(JSON.stringify({ input_modalities: ['text', 'image'] }))
      let body = ''
      for await (const part of req) body += part
      images.push(body)
      res.end(JSON.stringify({ choices: [{ message: { content: 'not a color' } }] }))
    })
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    try {
      await page.locator('#settings-trigger').click()
      const sheet = page.getByRole('dialog', { name: 'Settings' })
      const endpoint = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`
      await sheet.getByLabel('Endpoint URL').fill(endpoint)
      await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
      await sheet.getByLabel('Vision model', { exact: true }).fill('image-model')
      const key = sheet.getByLabel('API key')
      await key.fill('test-vision-key')
      expect(calls).toEqual([])
      await sheet.getByRole('button', { name: 'Check metadata' }).click()
      await expect(sheet).toContainText('Metadata: Image input supported.')
      if (native) await key.fill('test-vision-key')
      const probe = sheet.getByRole('button', { name: 'Test with image' })
      page.once('dialog', (dialog) => dialog.dismiss())
      await probe.click()
      expect(calls).toEqual(['GET /v1/models/image-model'])
      page.once('dialog', (dialog) => dialog.accept())
      await probe.click()
      await expect(sheet).toContainText('Image test: Image support unknown.')
      expect(calls).toEqual(['GET /v1/models/image-model', 'POST /v1/chat/completions'])
      const request = JSON.parse(images[0])
      expect(request.model).toBe('image-model')
      expect(request.messages).toHaveLength(1)
      expect(request.max_tokens).toBe(64)
      expect(images[0]).toContain('data:image/png;base64,iVBOR')
      expect(images[0]).not.toContain('test-vision-key')
      await sheet.getByLabel('Vision model', { exact: true }).fill('different')
      await expect(sheet).not.toContainText('Image test:')
    } finally {
      server.close()
    }
  })
}

for (const theme of ['light', 'dark']) {
  local(
    `Quit requires confirmation and stops the server without closing the tab (${theme})`,
    async ({ page }) => {
      if (theme === 'dark') await page.getByRole('button', { name: 'Toggle theme' }).click()
      await page.locator('#settings-trigger').click()
      if (theme === 'dark') await page.setViewportSize({ width: 360, height: 640 })
      const menu = page.getByRole('button', { name: 'More options', exact: true })
      const button = page.getByRole('button', { name: 'Quit Pangrupa', exact: true })
      const dialog = page.getByRole('alertdialog', { name: 'Quit Pangrupa?' })
      const cancel = dialog.getByRole('button', { name: 'Cancel' })
      async function ask() {
        if (theme === 'dark') await menu.click()
        await button.click()
        await expect(cancel).toBeFocused()
      }
      await ask()
      await expect(dialog).toHaveAccessibleDescription(/all tabs.*active jobs.*unsaved settings/)
      if (theme === 'dark') await page.keyboard.press('Escape')
      else await cancel.click()
      await expect(dialog).toHaveCount(0)
      await expect(theme === 'dark' ? menu : button).toBeFocused()
      await ask()
      if (process.env.PANGRUPA_SHOTS)
        await dialog.screenshot({
          path: `${process.env.PANGRUPA_SHOTS}/confirm-quit-${theme}.png`,
          animations: 'disabled',
        })
      const quit = dialog.getByRole('button', { name: 'Quit', exact: true })
      const endpoint = '**/api/v1/quit'
      await page.route(
        endpoint,
        (route) => route.fulfill({ status: 503, json: { message: 'Shutdown failed' } }),
        { times: 1 },
      )
      await quit.click()
      await expect(page.getByText('Shutdown failed')).toBeVisible()
      await ask()

      const pending = new Promise<import('@playwright/test').Route>((resolve) => {
        void page.route(endpoint, resolve, { times: 1 })
      })
      await quit.click()
      const route = await pending
      await page.keyboard.press('Escape')
      await expect(cancel).toBeDisabled()
      await expect(page.locator('.settings-sheet')).toBeHidden()
      await expect(dialog.getByRole('button', { name: 'Quitting…' })).toBeDisabled()
      await route.continue()
      const shutdown = page.getByRole('dialog', { name: 'Pangrupa is shutting down' })
      await expect(shutdown).toBeVisible()
      if (theme === 'dark') await page.setViewportSize({ width: 320, height: 560 })
      await expect(shutdown).toBeInViewport({ ratio: 1 })
      await expect(shutdown).toHaveAccessibleDescription(
        'You can close this tab. Launch Pangrupa again to start a new session.',
      )
      if (process.env.PANGRUPA_SHOTS)
        await shutdown.screenshot({
          path: `${process.env.PANGRUPA_SHOTS}/shutdown-${theme}.png`,
          animations: 'disabled',
        })
      await expect
        .poll(async () =>
          page.request.get(new URL(page.url()).origin, { timeout: 500 }).then(
            () => true,
            () => false,
          ),
        )
        .toBe(false)
    },
  )
}

local('a second Settings tab cannot overwrite a newer revision', async ({ page, context }) => {
  const other = await context.newPage()
  await other.goto(page.url())
  for (const tab of [page, other]) {
    await tab.locator('#settings-trigger').click()
    await tab.getByRole('tab', { name: 'Processing' }).click()
    await expect(tab.getByLabel('Max tokens')).toHaveValue('32768')
  }
  await page.getByLabel('Max tokens').fill('4096')
  await page.getByRole('dialog').getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await other.getByLabel('Max tokens').fill('8192')
  await other.getByRole('dialog').getByRole('button', { name: 'Save', exact: true }).click()
  await expect(other.getByRole('alert')).toContainText('Settings changed elsewhere')
  await other.keyboard.press('Escape')
  await other.locator('#settings-trigger').click()
  await expect(other.getByLabel('Max tokens')).toHaveValue('4096')
  await other.close()
})

local('saved token limit reaches the next Local turn with reduced motion', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  const limits: number[] = []
  const server = createServer(async (req, res) => {
    if (req.headers.authorization !== 'Bearer new-turn-key') return res.writeHead(401).end()
    if (req.url !== '/v1/chat/completions') return res.writeHead(404).end()
    let body = ''
    for await (const part of req) body += part
    limits.push(JSON.parse(body).max_tokens)
    res.writeHead(200, { 'Content-Type': 'text/event-stream' })
    res.end('data: {"choices":[{"delta":{"content":"Which size?"}}]}\n\ndata: [DONE]\n\n')
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    await page.locator('#settings-trigger').click()
    const sheet = page.getByRole('dialog')
    await sheet
      .getByLabel('Endpoint URL')
      .fill(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
    await sheet.getByLabel('API key').fill('new-turn-key')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await sheet.getByLabel('Max tokens').fill('4096')
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet).toHaveCount(0)
    const message = page.getByLabel('Message', { exact: true })
    await message.fill('Build a small box')
    await message.press('Enter')
    await expect.poll(() => limits).toEqual([4096])
    await expect(page.getByText('Which size?', { exact: true })).toBeVisible()
  } finally {
    server.close()
  }
})
