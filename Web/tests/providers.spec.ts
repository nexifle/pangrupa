import { createServer } from 'node:http'
import { once } from 'node:events'
import type { AddressInfo } from 'node:net'
import { test as local, expect } from './fixtures'
import { web } from './web'

for (const [label, test, native] of [
  ['Local', local, true],
  ['Web', web, false],
] as const) {
  test(`${label}: provider destination binding, session, replace and clear`, async ({ page }) => {
    const keys: (string | string[] | undefined)[] = []
    const server = createServer((req, res) => {
      res.setHeader('Access-Control-Allow-Origin', '*')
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
      const save = async () => {
        await dialog.getByRole('button', { name: 'Save', exact: true }).click()
        await expect(dialog).toHaveCount(0)
      }
      async function check(expected?: string) {
        const n = keys.length
        await dialog.getByRole('button', { name: 'Test connection' }).click()
        await expect.poll(() => keys.length).toBe(n + 1)
        expect(keys[n]).toBe(expected)
        await expect(dialog.getByText('Connected to provider.')).toBeVisible()
      }
      const shots = process.env.PANGRUPA_SHOTS
      if (!native && shots) {
        await page.evaluate(() => document.fonts.ready)
        await page.screenshot({ path: `${shots}/web.png` })
      }
      await open()
      if (!native && shots) {
        await expect(key).toBeVisible()
        await page.screenshot({ path: `${shots}/web-settings.png` })
      }
      await url.fill(endpoint)
      await key.fill('test-only-first')
      await dialog.getByLabel('Model', { exact: true }).fill('local-test-text')
      const vision = dialog.getByRole('switch', { name: 'Separate vision model' })
      await vision.focus()
      await page.keyboard.press('Space')
      await expect(vision).toBeChecked()
      await dialog.getByLabel('Vision model', { exact: true }).fill('local-test-image')
      await check('Bearer test-only-first')
      await save()
      await open()
      await expect(key).toHaveValue('')
      await expect(dialog.getByText('Key set · value hidden')).toBeVisible()
      await expect(dialog.getByLabel('Vision model', { exact: true })).toHaveValue(
        'local-test-image',
      )
      await key.fill('test-only-second')
      await save()
      await open()
      await check('Bearer test-only-second')
      await url.fill(endpoint + '/other')
      await check()
      await dialog.getByRole('button', { name: 'Responses' }).click()
      await url.fill(endpoint)
      await check()
      await dialog.getByRole('button', { name: 'Cancel' }).click()
      await open()
      await dialog.getByRole('button', { name: 'Remove key' }).click()
      await save()
      await open()
      await check()
      await expect(dialog.getByText('No key saved')).toBeVisible()
      await key.fill('test-only-third')
      await save()
      await open()
      await url.fill(endpoint + '/other')
      await save()
      await open()
      await check()
      expect(direct.length).toBe(native ? 0 : 6)
      expect(
        await page.evaluate(() => JSON.stringify([localStorage, sessionStorage, location.href])),
      ).not.toContain('test-only')
    } finally {
      server.close()
    }
  })
}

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
  await expect(dialog.getByText('Key set · value hidden')).toBeVisible()
  await expect(dialog.getByLabel('API key')).toHaveValue('')
  await dialog.getByRole('switch', { name: 'Remember with password' }).click()
  await dialog.getByRole('button', { name: 'Remove key' }).click()
  await dialog.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(dialog).toHaveCount(0)
  expect(await page.evaluate(() => localStorage.length)).toBe(0)
})
