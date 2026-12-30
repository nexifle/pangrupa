import { createServer } from 'node:http'
import { once } from 'node:events'
import type { AddressInfo } from 'node:net'
import type { Page } from '@playwright/test'
import { readFile } from 'node:fs/promises'
import { test, build, expect, disableAccelerators, selectOption } from './fixtures'
import { web } from './web'

async function capture(page: Page, name: string) {
  if (!process.env.PANGRUPA_SHOTS) return
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({
    path: `${process.env.PANGRUPA_SHOTS}/${name}.png`,
    animations: 'disabled',
  })
}
async function create(page: Page, name: string) {
  await page.getByLabel('Part name').fill(name)
  await build(page)
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page).toHaveURL(/#\/projects\//)
  return page.url()
}

test('Local streaming without CORS: one paid request across navigation, disconnection and reload; stop and reopen', async ({
  page,
  context,
}) => {
  const key = 'isolated-key-42'
  const origin = new URL(page.url()).origin
  const browser: string[] = []
  context.on('request', (req) => {
    if (req.url().startsWith('http')) browser.push(req.url())
  })
  const monitor = (tab: Page) =>
    tab.on('websocket', (ws) => browser.push(ws.url().replace(/^ws:/, 'http:')))
  monitor(page)
  context.on('page', monitor)
  const calls: string[] = []
  const release = Promise.withResolvers<void>()
  const server = createServer(async (req, res) => {
    if (req.headers.authorization !== `Bearer ${key}`) return res.writeHead(401).end()
    if (req.url === '/v1/models')
      return res
        .writeHead(200, { 'Content-Type': 'application/json' })
        .end(JSON.stringify({ data: [{ id: 'gpt-4.1' }, { id: 'gpt-4o' }] }))
    if (req.url !== '/v1/chat/completions') return res.writeHead(404).end()
    let body = ''
    for await (const part of req) body += part
    calls.push(body)
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' })
    const delta = (content: string) =>
      `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`
    res.write(delta('Shaping the tray. '))
    if (calls.length === 1) {
      await release.promise
      res.end(delta('\n\n```pgs\nlet part = Box(54, 27, 8)\n```') + 'data: [DONE]\n\n')
    }
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    const endpoint = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`
    const other = await create(page, 'Other part')
    await page.getByRole('link', { name: 'New part' }).click()
    await page.locator('#settings-trigger').click()
    const sheet = page.getByRole('dialog')
    await sheet.getByLabel('Endpoint URL').fill(endpoint)
    const field = sheet.getByLabel('API key')
    await field.fill(key)
    await sheet.getByRole('button', { name: 'Test connection' }).click()
    await expect(field).toHaveValue(key)
    await sheet.getByRole('combobox', { name: 'Model', exact: true }).click()
    await page.getByRole('option', { name: 'gpt-4o' }).click()
    await expect(sheet.getByLabel('Model', { exact: true })).toHaveValue('gpt-4o')
    await capture(page, 'provider-models')
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet).toHaveCount(0)
    const status = await page.request.get(origin + '/api/v1/provider')
    expect(await status.text()).not.toContain(key)
    const message = page.getByLabel('Message', { exact: true })
    // The provider has received the prompt; lose only the browser's admission response.
    await page.route(
      '**/api/v1/jobs',
      async (route) => {
        await route.fetch()
        await route.abort('failed')
      },
      { times: 1 },
    )
    await page.getByLabel('Attachments').setInputFiles({
      name: 'reference.png',
      mimeType: 'image/png',
      buffer: Buffer.from(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
        'base64',
      ),
    })
    await message.fill('Make a small tray')
    await message.press('Enter')
    await expect(page).toHaveURL(/#\/projects\//)
    const tray = page.url()
    const log = page.getByRole('log')
    await expect(log).toContainText('Shaping the tray.')
    expect(calls).toHaveLength(1)
    expect(JSON.parse(calls[0])).toMatchObject({ stream: true, model: 'gpt-4o' })
    expect(calls[0]).toContain('image_url')
    await capture(page, 'streaming')
    await page.getByRole('link', { name: 'Other part' }).click()
    await expect(page).toHaveURL(other)
    await expect(page.getByLabel('Chat')).not.toContainText('Shaping the tray.')
    await page.goBack()
    await expect(log).toContainText('Shaping the tray.')
    await page.routeWebSocket('**/events', (ws) => ws.close())
    await page.addInitScript(disableAccelerators)
    await page.reload()
    await expect(log).toContainText('Shaping the tray.')
    const raster = () => page.waitForResponse((r) => r.url().endsWith('/raster') && r.ok())
    const light = raster()
    release.resolve()
    await expect(page.getByTestId('dimensions')).toContainText('54.0 × 27.0 × 8.0 mm', {
      timeout: 15000,
    })
    await expect(log.getByText('Make a small tray', { exact: true })).toHaveCount(1)
    await expect(log).toContainText('reference.png')
    await expect(page.getByRole('button', { name: 'Stop', exact: true })).toHaveCount(0)
    await expect(page.locator('canvas[aria-label="Model viewport"]')).toBeVisible()
    for (const theme of ['light', 'dark']) {
      const response =
        theme === 'dark'
          ? (
              await Promise.all([
                raster(),
                page.getByRole('button', { name: 'Toggle theme' }).click(),
              ])
            )[0]
          : await light
      await response.finished()
      await expect(page.locator('[data-renderer="raster"]')).toBeVisible()
      await page.evaluate(
        () =>
          new Promise<void>((done) =>
            requestAnimationFrame(() => requestAnimationFrame(() => done())),
          ),
      )
      await expect
        .poll(() =>
          page
            .getByLabel('Model viewport', { exact: true })
            .evaluate((canvas: HTMLCanvasElement) => {
              const { width, height } = canvas
              return canvas.getContext('2d')!.getImageData(width >> 1, height >> 1, 1, 1).data[3]
            }),
        )
        .toBe(255)
      await capture(page, `conversation-${theme}`)
    }
    await message.fill('Try a wider rim')
    await message.press('Enter')
    await expect.poll(() => calls.length).toBe(2)
    await page.close()
    const reopened = await context.newPage()
    await reopened.goto(tray)
    await reopened.getByRole('button', { name: 'Stop', exact: true }).click()
    await expect(reopened.getByRole('log')).toContainText('Cancelled')
    await reopened.reload()
    await expect(reopened.getByRole('log')).toContainText('Cancelled')
    await expect(reopened.getByRole('button', { name: 'Send', exact: true })).toBeVisible()
    expect(calls).toHaveLength(2)
    expect(browser.filter((url) => !url.startsWith(origin + '/'))).toEqual([])
    await test.info().attach('Browser connections', {
      contentType: 'application/json',
      body: JSON.stringify({
        origin,
        paths: [...new Set(browser.map((url) => new URL(url).pathname))],
        providerRequests: calls.length,
      }),
    })
    expect(
      await reopened.evaluate(async () =>
        JSON.stringify([
          document.body.innerHTML,
          localStorage,
          sessionStorage,
          location.href,
          await indexedDB.databases(),
        ]),
      ),
    ).not.toContain(key)
  } finally {
    release.resolve()
    server.closeAllConnections()
    server.close()
  }
})

test('Local copied link authenticates in a clean profile with the exact POST origin', async ({
  page,
  browser,
}) => {
  const other = await browser.newPage()
  try {
    const link = page.url()
    const session = other.waitForResponse((response) => response.url().endsWith('/api/v1/session'))
    await other.goto(link)
    const response = await session
    expect(await response.request().headerValue('origin')).toBe(new URL(link).origin)
    expect(response.status()).toBe(200)
    await expect(other.getByLabel('Part name')).toBeVisible()
    await other.reload()
    await expect(other.getByLabel('Part name')).toBeVisible()
  } finally {
    await other.close()
  }
})
test('Local rejects invalid session, origin, wrong launch code, missing CSRF and out-of-project paths', async ({
  page,
  localURL,
  request,
  context,
}) => {
  const { origin, hash } = new URL(localURL)
  const api = origin + '/api/v1'
  const cookies = await context.cookies(api + '/session')
  expect(cookies[0]).toMatchObject({ httpOnly: true, sameSite: 'Strict' })
  expect(new URL(page.url()).hash.startsWith(hash)).toBe(true)
  const headers = { Origin: origin }
  const session = await page.request.get(api + '/session')
  const { csrf } = await session.json()
  expect(csrf).toBeTruthy()
  expect((await request.get(api + '/provider')).status()).toBe(403)
  expect(
    (
      await page.request.get(api + '/provider', { headers: { Origin: 'https://example.invalid' } })
    ).status(),
  ).toBe(403)
  const code = 'invalid'
  expect((await page.request.post(api + '/session', { data: { code }, headers })).status()).toBe(
    403,
  )
  expect(
    (
      await page.request.post(api + '/projects', { data: { name: 'Forged', script: '' }, headers })
    ).status(),
  ).toBe(403)
  for (const path of [
    '/provider/key',
    '/projects/settings.json',
    '/projects/..%2Fsettings.json/export',
    '/files/settings.json',
  ]) {
    expect((await page.request.get(api + path)).ok()).toBe(false)
  }
  const csp = (await page.request.get(origin)).headers()['content-security-policy']
  expect(csp).toContain(`connect-src 'self' ws://${new URL(origin).host};`)
  expect(csp).toContain("frame-ancestors 'none'")
})

test('Local optimistic save keeps the stale draft until explicitly discarded', async ({
  page,
  context,
}) => {
  await page.setViewportSize({ width: 900, height: 640 })
  const url = await create(page, 'Initial')
  await page.getByLabel('Part name').fill('My local edit')
  const second = await context.newPage()
  await second.setViewportSize({ width: 900, height: 640 })
  await second.goto(url)
  await second.getByLabel('Part name').fill('Saved elsewhere')
  await second.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(second.getByRole('button', { name: 'Save', exact: true })).toHaveCount(0)
  await expect(second.getByRole('link', { name: 'Saved elsewhere' })).toBeVisible()
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText(/changed/i)
  await expect(page.getByLabel('Part name')).toHaveValue('My local edit')
  page.once('dialog', (dialog) => dialog.accept())
  await page.getByRole('button', { name: 'Discard changes' }).click()
  await expect(page.getByLabel('Part name')).toHaveValue('Saved elsewhere')
  await expect(page.getByRole('link', { name: 'Saved elsewhere' })).toBeVisible()
})

const portable = {
  schemaVersion: 1,
  name: 'Portable tray',
  script: 'let part = Box(12, 24, 6)',
  messages: [
    {
      role: 'user',
      text: 'Make a tray',
      attachments: [{ name: 'tray.stl', mime: 'model/stl', data: '' }],
    },
    { role: 'assistant', text: 'Tray is ready.', attachments: [] },
  ],
  references: [{ name: 'Notes.txt', mime: 'text/plain', data: 'SGVsbG8=' }],
}
for (const [name, run] of [
  ['Local', test],
  ['Web', web],
] as const) {
  run(`${name}: import and export preserve portable history without settings`, async ({ page }) => {
    const origin = new URL(page.url()).origin
    const unexpected: string[] = []
    page.on('request', (request) => {
      const url = new URL(request.url())
      if (
        (url.protocol.startsWith('http') && url.origin !== origin) ||
        url.pathname.startsWith('/api/')
      )
        unexpected.push(url.href)
    })
    page.on('websocket', (socket) => unexpected.push(socket.url()))
    await page.getByLabel('Project file').setInputFiles({
      name: 'tray.json',
      mimeType: 'application/json',
      buffer: Buffer.from(
        JSON.stringify({ ...portable, apiKey: 'never-store', id: 'foreign', provider: 'acp' }),
      ),
    })
    await expect(page).toHaveURL(/#\/projects\//)
    await page.reload()
    const log = page.getByRole('log')
    await expect(log).toContainText('Tray is ready.')
    await expect(log).toContainText('tray.stl')
    await expect(log).toContainText('Notes.txt')
    await page.getByRole('button', { name: 'Export', exact: true }).click()
    const file = page.waitForEvent('download')
    await page.getByRole('menuitem', { name: 'Saved project' }).click()
    expect(JSON.parse(await readFile(await (await file).path(), 'utf8'))).toEqual(portable)
    if (name === 'Web') {
      await expect(page.getByTestId('dimensions')).toHaveText('12.0 × 24.0 × 6.0 mm', {
        timeout: 30000,
      })
      await expect(page.getByRole('link', { name: 'Choose an API provider to chat' })).toBeVisible()
      const message = page.getByLabel('Message', { exact: true })
      await message.fill('Add a handle')
      await message.press('Enter')
      await expect(page.getByLabel('API key')).toBeVisible()
      await expect(page.getByRole('button', { name: 'ACP' })).toHaveCount(0)
      await expect(page.getByRole('dialog')).toContainText('the Pangrupa app for agents')
      await page.keyboard.press('Escape')
      await expect(message).toHaveValue('Add a handle')
      expect(unexpected).toEqual([])
    }
  })
}

test('Local: migrate only with consent, use a configured ACP profile without browser credentials', async ({
  page,
}) => {
  let migrated = false
  const profiles = [
    { id: 'a', name: 'First' },
    { id: 'b', name: 'Second' },
  ]
  await page.route('**/api/v1/provider', async (route) => {
    if (route.request().method() === 'POST') {
      expect(route.request().postDataJSON()).toEqual({
        provider: 'acp',
        acpAgentID: 'b',
        baseURL: '',
        model: '',
        visionModel: '',
        thinking: 'default',
        effort: 'default',
        limits: {
          maxTokens: 32768,
          timeoutSeconds: 600,
          repairMaxRounds: 3,
          turnBudgetSeconds: 900,
          maxSTLMB: 20,
        },
        useGPU: true,
      })
      return route.fulfill({ json: { ok: true } })
    }
    await route.fulfill({
      json: {
        provider: 'openai',
        baseURL: 'https://example.invalid/v1',
        model: 'text',
        visionModel: 'images',
        storage: migrated ? 'secure' : 'none',
        hasKey: migrated,
        secureAvailable: true,
        migrationPending: !migrated,
        profiles,
      },
    })
  })
  await page.route('**/api/v1/provider/migrate', async (route) => {
    expect(route.request().postDataJSON()).toEqual({ consent: true })
    migrated = true
    await route.fulfill({ json: { ok: true } })
  })
  await page.route('**/api/v1/provider/test', async (route) => {
    expect(route.request().postDataJSON()).toMatchObject({ provider: 'acp', acpAgentID: 'b' })
    await route.fulfill({ json: { models: [], vision: 'supported' } })
  })
  await page.getByRole('button', { name: 'Toggle theme' }).click()
  await page.locator('#settings-trigger').click()
  const sheet = page.getByRole('dialog')
  const move = sheet.getByRole('button', { name: 'Move key securely' })
  await expect(sheet.getByRole('switch', { name: 'Separate vision model' })).toBeChecked()
  page.once('dialog', (d) => d.dismiss())
  await move.click()
  await capture(page, 'consent')
  expect(migrated).toBe(false)
  page.once('dialog', (d) => d.accept())
  await move.click()
  await expect(sheet.getByRole('switch', { name: 'Remember key securely' })).toBeChecked()
  await sheet.getByLabel('API key').fill('discard-this')
  await sheet.getByRole('button', { name: 'ACP' }).click()
  await expect(sheet.getByLabel('API key')).toHaveCount(0)
  await selectOption(sheet.getByRole('combobox', { name: 'Agent profile' }), 'Second')
  await sheet.getByRole('button', { name: 'Test connection' }).click()
  await expect(sheet).toContainText('Image input supported.')
  await capture(page, 'acp')
  await sheet.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(sheet).toHaveCount(0)
})
