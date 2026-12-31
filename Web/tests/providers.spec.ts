import { createServer } from 'node:http'
import { once } from 'node:events'
import type { AddressInfo } from 'node:net'
import { test as local, expect } from './fixtures'
import { web } from './web'

for (const [label, test, native] of [
  ['Local', local, true],
  ['Web', web, false],
] as const) {
  test(`${label}: reopening Settings discards unsaved credentials and provider changes`, async ({
    page,
  }) => {
    const trigger = page.locator('#settings-trigger')
    const sheet = page.getByRole('dialog')
    const key = sheet.getByLabel('API key')
    await trigger.click()
    const model = sheet.getByLabel('Model', { exact: true })
    const url = sheet.getByLabel('Endpoint URL')
    const password = sheet.getByLabel('Encryption password')
    if (!native) {
      await sheet.getByRole('switch', { name: 'Remember with password' }).click()
      await password.fill('test-only-discard')
    }
    const names = ['OpenAI', 'Responses', 'Anthropic']
    for (const name of names) {
      await sheet.getByRole('button', { name, exact: true }).click()
      await expect(key).toHaveValue('')
      await url.fill(`https://example.invalid/${name}`)
      await key.fill(`draft-key-${name}`)
      await model.fill(`draft-model-${name}`)
    }
    for (const name of names) {
      await sheet.getByRole('button', { name, exact: true }).click()
      await expect(url).toHaveValue(`https://example.invalid/${name}`)
      await expect(key).toHaveValue(`draft-key-${name}`)
      await expect(model).toHaveValue(`draft-model-${name}`)
      if (!native) await expect(password).toHaveValue('test-only-discard')
    }
    await sheet.getByRole('button', { name: 'Cancel' }).click()
    await trigger.click()
    await expect(key).toHaveValue('')
    await expect(sheet.getByRole('button', { name: 'OpenAI' })).toHaveAttribute(
      'aria-pressed',
      'true',
    )
    await expect(sheet.getByLabel('Encryption password')).toHaveCount(0)
    await expect(page.locator('.sheet')).toHaveCount(1)
  })
  test(`${label}: provider destination binding, session, replace and clear`, async ({ page }) => {
    const keys: (string | string[] | undefined)[] = []
    const server = createServer((req, res) => {
      if (!native) res.setHeader('Access-Control-Allow-Origin', '*')
      res.setHeader(
        'Access-Control-Allow-Headers',
        'Authorization, x-api-key, anthropic-version, anthropic-dangerous-direct-browser-access',
      )
      if (req.method === 'OPTIONS') {
        res.end()
        return
      }
      keys.push(req.headers.authorization ?? req.headers['x-api-key'])
      res.setHeader('Content-Type', 'application/json')
      res.end(JSON.stringify({ data: [] }))
    })
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    try {
      const endpoint = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`
      const direct: string[] = []
      page.on('request', (request) => {
        if (request.url().startsWith(endpoint)) direct.push(request.url())
      })
      const dialog = page.getByRole('dialog')
      const open = () => page.getByRole('link', { name: 'Settings' }).click()
      const url = dialog.getByLabel('Endpoint URL')
      const key = dialog.getByLabel('API key')
      async function destination(value: string) {
        await url.fill(value)
        await expect(key).toHaveValue('')
      }
      const save = async () => {
        await dialog.getByRole('button', { name: 'Save', exact: true }).click()
        await expect(dialog).toHaveCount(0)
      }
      async function check(expected?: string) {
        const n = keys.length
        await dialog.getByRole('button', { name: 'Test connection' }).click()
        await expect.poll(() => keys.length).toBe(n + 1)
        expect(keys[n]).toBe(expected)
        await expect(dialog.getByText(/Connected to provider\./)).toBeVisible()
      }
      const shots = process.env.PANGRUPA_SHOTS
      if (!native && shots) {
        await page.evaluate(() => document.fonts.ready)
        await page.screenshot({ path: `${shots}/web.png` })
      }
      await open()
      if (!native && shots) {
        await expect(key).toBeVisible()
        await expect(dialog).toHaveCSS('opacity', '1')
        await page.screenshot({ path: `${shots}/web-settings.png`, animations: 'disabled' })
      }
      await destination(endpoint)
      await key.fill('test-only-first')
      await dialog.getByLabel('Model', { exact: true }).fill('local-test-text')
      const vision = dialog.getByRole('switch', { name: 'Separate vision model' })
      await vision.focus()
      await page.keyboard.press('Space')
      await expect(vision).toBeChecked()
      await dialog.getByLabel('Vision model', { exact: true }).fill('local-test-image')
      await check('Bearer test-only-first')
      await expect(key).toHaveValue('test-only-first')
      await save()
      await open()
      await expect(key).toHaveValue('')
      const mask = '•'.repeat(12)
      await expect(key).toHaveAttribute('placeholder', mask)
      await key.click()
      await expect(key).toHaveAttribute('placeholder', mask)
      await key.pressSequentially('draft')
      await expect(key).toHaveValue('draft')
      await key.clear()
      await expect(key).toHaveAttribute('placeholder', mask)
      await expect(key).toHaveValue('')
      if (shots)
        await page.screenshot({ path: `${shots}/${label}-masked.png`, animations: 'disabled' })
      await save()
      await open()
      await check('Bearer test-only-first')
      await expect(dialog.getByLabel('Vision model', { exact: true })).toHaveValue(
        'local-test-image',
      )
      await key.click()
      await page.keyboard.insertText('test-only-second')
      await expect(key).toHaveValue('test-only-second')
      await save()
      await open()
      await check('Bearer test-only-second')
      await key.fill('test-only-unsaved')
      await destination(endpoint + '/other')
      await expect(key).toHaveAttribute('placeholder', 'Enter API key')
      await check()
      await dialog.getByRole('button', { name: 'Responses' }).click()
      await destination(endpoint)
      await check()
      await dialog.getByRole('button', { name: 'Cancel' }).click()
      await open()
      await dialog.getByRole('button', { name: 'Remove key' }).click()
      await save()
      await open()
      await check()
      await expect(key).toHaveAttribute('placeholder', 'Enter API key')
      await key.fill('test-only-third')
      await save()
      await open()
      await destination(endpoint + '/other')
      await save()
      await open()
      await check()
      expect(direct.length).toBe(native ? 0 : 7)
      expect(
        await page.evaluate(() => JSON.stringify([localStorage, sessionStorage, location.href])),
      ).not.toContain('test-only')
    } finally {
      server.close()
    }
  })
}

local(
  'pending Settings reserves geometry and a stale read error cannot replace a newer form',
  async ({ page }) => {
    const trigger = page.locator('#settings-trigger')
    const sheet = page.getByRole('dialog')
    const model = sheet.getByLabel('Model', { exact: true })
    await expect(page.getByRole('button', { name: 'Choose model and reasoning' })).toBeVisible()
    const release = Promise.withResolvers<void>()
    const late = Promise.withResolvers<void>()
    await page.route(
      '**/api/v1/provider',
      async (route) => {
        await release.promise
        await route.fulfill({ status: 500, json: { message: 'Stale response' } })
        late.resolve()
      },
      { times: 1 },
    )
    await trigger.click()
    await expect(sheet.locator('[aria-busy=true]')).toBeVisible()
    const height = await sheet.evaluate((node: HTMLElement) => node.offsetHeight)
    await page.keyboard.press('Escape')
    await trigger.click()
    // Compare the initial form, before a model edit adds reasoning controls.
    await expect(model).toBeVisible()
    await expect(model).toHaveValue('gpt-4.1')
    expect(await sheet.evaluate((node: HTMLElement) => node.offsetHeight)).toBe(height)
    await model.fill('current-model')
    release.resolve()
    await late.promise
    await expect(model).toBeFocused()
    await expect(model).toHaveValue('current-model')
    await expect(sheet.getByRole('alert')).toHaveCount(0)
    await sheet.getByRole('tab', { name: 'Processing' }).click()
    await expect(sheet.getByRole('combobox', { name: 'Thinking' })).toBeVisible()
    await expect(sheet.getByRole('combobox', { name: 'Effort' })).toBeVisible()
  },
)

local(
  'late provider save cannot close a newer Settings session or restore stale focus',
  async ({ page }) => {
    const requested = Promise.withResolvers<void>()
    const release = Promise.withResolvers<void>()
    const trigger = page.locator('#settings-trigger')
    const sheet = page.getByRole('dialog')
    const model = sheet.getByLabel('Model', { exact: true })
    await trigger.click()
    await model.fill('previous-model')
    await page.route('**/api/v1/provider', async (route) => {
      if (route.request().method() === 'POST') {
        requested.resolve()
        await release.promise
      }
      await route.continue()
    })
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await requested.promise
    await page.keyboard.press('Escape')
    await trigger.click()
    await model.fill('new-draft')
    const refreshed = page.waitForResponse(
      (r) => r.url().endsWith('/api/v1/provider') && r.request().method() === 'GET',
    )
    release.resolve()
    await refreshed
    await expect(model).toBeFocused()
    await expect(model).toHaveValue('new-draft')
    await expect(page).toHaveURL(/#\/settings\/providers/)
  },
)

web('encrypted Web settings survive reload; wrong password, clear and forget', async ({ page }) => {
  const dialog = page.getByRole('dialog')
  await page.getByRole('link', { name: 'Settings' }).click()
  await dialog.getByLabel('API key').fill('test-secret')
  await dialog.getByRole('switch', { name: 'Remember with password' }).click()
  await dialog.getByLabel('Encryption password').fill('long-test-password')
  await dialog.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(dialog).toHaveCount(0)
  const content = await page.evaluate(() => JSON.stringify(localStorage))
  expect(content).toContain('pangrupa.provider.v1')
  expect(content).not.toMatch(/test-secret|long-test-password|api.openai.com/)
  await page.getByRole('link', { name: 'Settings' }).click()
  await page.reload()
  const password = dialog.getByLabel('Encrypted settings password')
  await password.fill('wrong')
  await dialog.getByRole('button', { name: 'Unlock' }).click()
  await expect(dialog.getByRole('alert')).toContainText('Incorrect password')
  await password.fill('long-test-password')
  await dialog.getByRole('button', { name: 'Unlock' }).click()
  await expect(dialog.getByLabel('API key')).toHaveAttribute('placeholder', '•'.repeat(12))
  await expect(dialog.getByLabel('API key')).toHaveValue('')
  await dialog.getByRole('switch', { name: 'Remember with password' }).click()
  await dialog.getByRole('button', { name: 'Remove key' }).click()
  await dialog.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(dialog).toHaveCount(0)
  expect(await page.evaluate(() => localStorage.length)).toBe(0)
})
