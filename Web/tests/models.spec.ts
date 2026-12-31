import { once } from 'node:events'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { test as local, expect, selectOption } from './fixtures'
import { web } from './web'
import { provider } from './web-provider'

for (const [label, test] of [
  ['Local', local],
  ['Web', web],
] as const) {
  test(`${label}: the center of each model field opens its list without preventing custom IDs`, async ({
    page,
  }) => {
    await provider(
      (_, res) => {
        res.writeHead(200, { 'Content-Type': 'application/json' }).end(
          JSON.stringify({
            data: [
              { id: 'studio-text', display_name: 'Writing assistant' },
              { id: 'studio-vision', display_name: 'Picture assistant' },
            ],
          }),
        )
      },
      async (endpoint) => {
        const sheet = page.getByRole('dialog', { name: 'Settings' })
        const open = page.locator('#settings-trigger')
        const model = sheet.getByLabel('Model', { exact: true })
        const vision = sheet.getByLabel('Vision model', { exact: true })
        const list = page.getByRole('listbox')
        await open.click()
        await sheet.getByLabel('Endpoint URL').fill(endpoint)
        await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
        await model.click()
        await expect(list).toHaveCount(0)
        await sheet.getByRole('button', { name: 'Fetch models' }).click()
        await expect(sheet.getByRole('button', { name: /Refresh models/ })).toBeVisible()
        const chevron = sheet.getByRole('button', { name: 'Choose model', exact: true })
        await chevron.hover()
        const field = (await model.boundingBox())!
        const trigger = (await chevron.boundingBox())!
        // Leave the 1px focus border visible, allowing Firefox's subpixel rounding.
        expect(
          Math.min(
            trigger.y - field.y,
            field.y + field.height - trigger.y - trigger.height,
            field.x + field.width - trigger.x - trigger.width,
          ),
        ).toBeGreaterThanOrEqual(0.99)
        if (process.env.PANGRUPA_SHOTS)
          await page.screenshot({
            path: `${process.env.PANGRUPA_SHOTS}/${label}-model-hover.png`,
            animations: 'disabled',
          })
        for (const [input, id, filter] of [
          [model, 'studio-text', 'WRIT'],
          [vision, 'studio-vision', 'vis'],
        ] as const) {
          // Click the text input's center, not the adjacent chevron.
          await input.click()
          await expect(list.getByRole('option')).toHaveCount(2)
          await expect(input).toBeFocused()
          await expect(page.locator('.glass-popup input')).toHaveCount(0)
          await expect(page.getByLabel('Search models')).toHaveCount(0)
          await expect
            .poll(() =>
              input.evaluate(
                (el: HTMLInputElement) =>
                  el.selectionStart === 0 && el.selectionEnd === el.value.length,
              ),
            )
            .toBe(true)
          for (const letter of filter) {
            await page.keyboard.type(letter)
            await expect(input).toBeFocused()
            await expect(input).toHaveAttribute('aria-expanded', 'true')
            await expect(list).toBeVisible()
          }
          await expect(list.getByRole('option')).toHaveCount(1)
          await expect(list.getByRole('option')).toContainText(id)
          await list.getByRole('option').click()
          await expect(input).toHaveValue(id)
          await expect(list).toHaveCount(0)
          await input.click()
          await expect(list).toBeVisible()
          await input.fill('discard-this-search')
          await page.keyboard.press('Escape')
          await expect(list).toHaveCount(0)
          await expect(sheet).toBeVisible()
          await expect(input).toBeFocused()
          await expect(input).toHaveValue(id)
        }
        await model.click()
        await expect(list).toBeVisible()
        await sheet.getByLabel('Clear model', { exact: true }).click()
        await expect(model).toHaveValue('')
        await expect(model).toBeFocused()
        await page.keyboard.type('custom/model')
        await expect(page.getByText('No matching models')).toBeVisible()
        await expect(model).toBeFocused()
        await page.keyboard.press('Enter')
        await expect(model).toHaveAttribute('aria-expanded', 'false')
        await expect(model).toHaveValue('custom/model')
        await vision.click()
        await sheet.getByLabel('Clear vision model', { exact: true }).click()
        await expect(vision).toHaveValue('')
        await expect(vision).toBeFocused()
        await page.keyboard.type('custom/vision')
        await expect(page.getByText('No matching models')).toBeVisible()
        await sheet.getByLabel('Endpoint URL').click()
        await expect(vision).toHaveValue('custom/vision')
        await sheet.getByRole('button', { name: 'Save', exact: true }).click()
        await expect(sheet).toHaveCount(0)
        await open.click()
        await expect(model).toHaveValue('custom/model')
        await expect(vision).toHaveValue('custom/vision')
      },
    )
  })

  test(`${label}: explicit model lookup, search, refresh and manual fallback`, async ({ page }) => {
    const auth: string[] = []
    const changedTarget: (string | undefined)[] = []
    const server = createServer((req, res) => {
      res.setHeader('Access-Control-Allow-Origin', '*')
      res.setHeader('Access-Control-Allow-Headers', 'Authorization')
      if (req.method === 'OPTIONS') return res.end()
      if (req.url === '/other/models') {
        changedTarget.push(req.headers.authorization)
        return res.writeHead(200, { 'Content-Type': 'application/json' }).end('{"data":[]}')
      }
      if (req.url !== '/v1/models' || req.method !== 'GET') return res.writeHead(404).end()
      auth.push(req.headers.authorization || '')
      res.writeHead(200, { 'Content-Type': 'application/json' })
      res.end(
        JSON.stringify({
          data:
            auth.length > 2
              ? []
              : [
                  { id: 'gpt-4.1' },
                  { id: 'gpt-5-mini' },
                  { id: 'studio-vision' },
                  { id: 'gpt-5-mini' },
                  { id: 'danger-test-key' },
                ],
        }),
      )
    })
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    try {
      const sheet = page.getByRole('dialog')
      const open = page.locator('#settings-trigger')
      const save = sheet.getByRole('button', { name: 'Save', exact: true })
      const model = sheet.getByLabel('Model', { exact: true })
      const vision = sheet.getByLabel('Vision model', { exact: true })
      const lookup = sheet.getByRole('button', { name: 'Fetch models' })
      const choose = sheet.getByRole('button', { name: 'Choose model', exact: true })
      const shots = process.env.PANGRUPA_SHOTS
      await open.click()
      const endpoint = sheet.getByLabel('Endpoint URL')
      const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
      await endpoint.fill(`${base}/v1?query=invalid`)
      await expect(sheet.getByRole('alert')).toContainText('HTTPS or loopback')
      await expect(lookup).toBeDisabled()
      await expect(sheet.getByRole('button', { name: 'Test connection' })).toBeDisabled()
      await endpoint.fill(`${base}/v1`)
      await expect(sheet.getByRole('checkbox')).toHaveCount(0)
      await model.clear()
      await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
      await sheet.getByLabel('API key').fill('test-key')
      await expect(lookup).toBeEnabled()
      expect(auth).toEqual([])
      await lookup.click()
      await choose.click({ timeout: 8000 })
      await expect(model).toBeFocused()
      await expect(page.getByRole('listbox').getByRole('option')).toHaveCount(3)
      await expect(page.locator('.glass-popup')).toHaveCSS('opacity', '1')
      if (shots) await page.screenshot({ path: `${shots}/${label}-models-light.png` })
      await page.keyboard.press('Escape')
      await expect(model).toBeFocused()
      await expect(model).toHaveValue('')
      await choose.click()
      await model.fill('MINI')
      await expect(page.getByRole('listbox').getByRole('option')).toHaveCount(1)
      await model.press('ArrowDown')
      await model.press('Enter')
      await expect(model).toHaveValue('gpt-5-mini')
      await sheet.getByRole('button', { name: 'Choose vision model' }).click()
      await page.getByRole('option', { name: 'studio-vision' }).click()
      await expect(vision).toHaveValue('studio-vision')
      await save.click()
      await expect(sheet).toHaveCount(0)
      await page.getByRole('button', { name: 'Toggle theme' }).click()
      await open.click()
      await expect(model).toHaveValue('gpt-5-mini')
      await expect(vision).toHaveValue('studio-vision')
      await expect(choose).toHaveCount(0)
      expect(auth).toEqual(['Bearer test-key'])
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await lookup.click()
      await choose.click()
      await expect(model).toBeFocused()
      if (shots) await page.screenshot({ path: `${shots}/${label}-models-dark.png` })
      await model.fill('nothing matches')
      await expect(page.getByText('No matching models')).toBeVisible()
      await page.keyboard.press('Escape')
      await sheet.getByRole('button', { name: /Refresh models/ }).click()
      await expect(sheet).toContainText('No models returned')
      await expect(choose).toHaveCount(0)
      await expect(model).toHaveValue('gpt-5-mini')
      await model.fill('custom/model')
      await save.click()
      await expect(sheet).toHaveCount(0)
      await open.click()
      await expect(model).toHaveValue('custom/model')
      expect(auth).toEqual(Array(3).fill('Bearer test-key'))
      // Neither the saved key nor an unsaved replacement belongs to the new URL.
      const key = sheet.getByLabel('API key')
      await key.fill('replacement-key')
      await endpoint.fill(`${base}/other`)
      await expect(key).toHaveValue('')
      expect(changedTarget).toEqual([])
      await lookup.click()
      await expect(sheet).toContainText('No models returned')
      expect(changedTarget).toEqual([undefined])
    } finally {
      server.close()
    }
  })

  test(`${label}: Settings keeps saved reasoning until the text or vision model changes`, async ({
    page,
  }) => {
    const sheet = page.getByRole('dialog')
    const open = page.locator('#settings-trigger')
    const model = sheet.getByLabel('Model', { exact: true })
    const thinking = sheet.getByRole('combobox', { name: 'Thinking', exact: true })
    const effort = sheet.getByRole('combobox', { name: 'Effort', exact: true })
    const save = sheet.getByRole('button', { name: 'Save', exact: true })
    await open.click()
    await expect(model).toHaveValue('gpt-4.1')
    await expect(thinking).toHaveCount(0)
    await expect(effort).toHaveCount(0)
    await model.fill('gpt-5.2')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await selectOption(effort, 'High')
    await expect(thinking).toHaveText('Default')
    await selectOption(thinking, 'On')
    await save.click()
    await expect(sheet).toHaveCount(0)
    await open.click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveText('On')
    await expect(effort).toHaveText('High')
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    await model.fill('gpt-5-mini')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveText('Default')
    await expect(effort).toHaveText('Default')
    await selectOption(effort, 'Medium')
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
    await sheet.getByLabel('Vision model', { exact: true }).fill('gpt-4.1')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveCount(0)
    await expect(effort).toHaveCount(0)
    await save.click()
    await expect(sheet).toHaveCount(0)
    await open.click()
    await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveText('Default')
    await expect(effort).toHaveText('Default')
  })
}

local(
  'Escape dismisses only the active model picker, even before the list appears',
  async ({ page }) => {
    await page.route('**/api/v1/provider/models', (route) =>
      route.fulfill({ json: { models: [{ id: 'item-1', name: 'item-1' }] } }),
    )
    const settings = page.locator('#settings-trigger')
    const sheet = page.getByRole('dialog', { name: 'Settings' })
    const choose = sheet.getByRole('button', { name: 'Choose model', exact: true })
    const model = sheet.getByRole('combobox', { name: 'Model', exact: true })
    await settings.click()
    await sheet.getByRole('button', { name: 'Fetch models' }).click()
    await expect(choose).toBeVisible()
    // Interrupt the pointer open without waiting for the popup.
    const box = (await choose.boundingBox())!
    await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2)
    await page.keyboard.press('Escape')
    await page.evaluate(
      () =>
        new Promise<void>((done) =>
          requestAnimationFrame(() => requestAnimationFrame(() => done())),
        ),
    )
    await expect(model).toBeFocused()
    await expect(model).toHaveAttribute('aria-expanded', 'false')
    await model.press('ArrowDown')
    await expect(page.getByRole('listbox')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(model).toBeFocused()
    await expect(model).toHaveValue('gpt-4.1')
    await page.keyboard.press('Escape')
    await expect(sheet).toHaveCount(0)
    await expect(settings).toBeFocused()
  },
)
local(
  'Changing a key or endpoint discards model results even during a request',
  async ({ page }) => {
    const paused = Promise.withResolvers<void>()
    let count = 0
    await page.route('**/api/v1/provider/models', async (route) => {
      const id = `item-${++count}`
      if (count === 1) await paused.promise
      await route.fulfill({ json: { models: [{ id, name: id }] } })
    })
    await page.locator('#settings-trigger').click()
    const sheet = page.getByRole('dialog')
    const fetch = sheet.getByRole('button', { name: 'Fetch models' })
    await fetch.click()
    await expect.poll(() => count).toBe(1)
    await sheet.getByLabel('API key').fill('new-key')
    await fetch.click()
    const choose = sheet.getByRole('combobox', { name: 'Model', exact: true })
    await choose.click()
    paused.resolve()
    await expect(page.getByRole('listbox').getByRole('option')).toHaveText('item-2')
    await page.keyboard.press('Escape')
    await expect(choose).toBeFocused()
    await sheet.getByLabel('Endpoint URL').fill('https://example.invalid/v1')
    await expect(choose).toHaveCount(0)
    await expect(sheet.getByLabel('API key')).toHaveValue('')
  },
)

local(
  'agy model discovery is explicit, profile bound and saves the ID, not its label',
  async ({ page }) => {
    let fetched = 0
    const settings = {
      provider: 'acp',
      baseURL: '',
      model: '',
      visionModel: '',
      hasKey: false,
      acpAgentID: 'agy',
      acpModelID: '',
      profiles: [
        { id: 'agy', name: 'Local agy', agy: true, model: '' },
        { id: 'other', name: 'Other agent', agy: false, model: '' },
      ],
    }
    await page.route('**/api/v1/provider', async (route) => {
      if (route.request().method() === 'POST') {
        const body = route.request().postDataJSON()
        expect(body).not.toHaveProperty('apiKey')
        expect(body).toMatchObject({
          provider: 'acp',
          acpAgentID: 'agy',
          model: '',
          acpModelID: 'gemini-4-neon-high',
        })
        settings.acpModelID = body.acpModelID
      }
      await route.fulfill({ json: settings })
    })
    await page.route('**/api/v1/provider/models', async (route) => {
      expect(route.request().postDataJSON()).toEqual({
        provider: 'acp',
        baseURL: '',
        acpAgentID: 'agy',
        model: '',
        visionModel: '',
      })
      fetched++
      await route.fulfill({
        json: {
          models: [
            { id: 'gemini-4-neon-high', name: 'Gemini Neon (High)' },
            { id: 'gemini-4-carbon-low', name: 'Gemini Carbon (Low)' },
          ],
        },
      })
    })
    const open = page.locator('#settings-trigger')
    await open.click()
    const sheet = page.getByRole('dialog')
    const fetch = sheet.getByRole('button', { name: 'Fetch models' })
    const choose = sheet.getByRole('combobox', { name: 'Choose agent model' })
    await expect(fetch).toBeEnabled()
    expect(fetched).toBe(0)
    await fetch.click()
    await expect(choose).toBeVisible()
    const profile = sheet.getByRole('combobox', { name: 'Agent profile' })
    await selectOption(profile, 'Other agent')
    await expect(choose).toHaveCount(0)
    await expect(fetch).toHaveCount(0)
    await selectOption(profile, 'Local agy')
    await fetch.click()
    await choose.click()
    await page.getByLabel('Search models').fill('neon')
    await page.getByRole('option', { name: /Gemini Neon/ }).click()
    await expect(choose).toHaveText('Gemini Neon (High)')
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet).toHaveCount(0)
    await open.click()
    await expect(sheet).toContainText('gemini-4-neon-high')
    expect(fetched).toBe(2)
  },
)
