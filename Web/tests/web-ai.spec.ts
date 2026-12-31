import { readFile, readdir } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, type Page } from '@playwright/test'
import { selectOption } from './fixtures'
import { web } from './web'
import { provider } from './web-provider'

const key = 'fake-web-only-secret-95'
const password = 'password-only-in-form-95'
const vault = 'pangrupa.provider.v1'
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
async function capture(page: Page, name: string) {
  if (!process.env.PANGRUPA_SHOTS) return
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({
    path: join(process.env.PANGRUPA_SHOTS, `web-ai-${name}.png`),
    animations: 'disabled',
  })
}
async function settings(page: Page) {
  await page.locator('#settings-trigger').click()
  const sheet = page.getByRole('dialog', { name: 'Settings' })
  await expect(sheet).toBeVisible()
  await expect(sheet).toHaveCSS('opacity', '1')
  return sheet
}
async function save(page: Page) {
  const sheet = page.getByRole('dialog', { name: 'Settings' })
  await sheet.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(sheet).toHaveCount(0)
}
function checkClean(text: string) {
  expect(text.includes(key) || text.includes(password)).toBe(false)
}

web('Web AI: the static release excludes native agents and test secrets', async () => {
  const root = process.env.PANGRUPA_WEB_DIST ?? 'dist/web'
  const files = await readdir(root, { recursive: true, withFileTypes: true })
  expect(files.some((file) => file.name.endsWith('.wasm'))).toBe(true)
  for (const file of files) {
    if (!file.isFile()) continue
    const content = await readFile(join(file.parentPath, file.name))
    expect(content.includes(key) || content.includes(password), file.name).toBe(false)
    if (file.name.endsWith('.js')) {
      const source = content.toString()
      expect(
        source.match(
          /\bacp\b|acp(?:Model|Agent)ID|Agent profile|Choose agent model|\/api\/v1\/provider|\bagy\b|Orchestrator Neon/i,
        )?.[0],
        file.name,
      ).toBeUndefined()
    }
  }
})

web(
  'Web AI: encrypt, replace, invalidate another tab, reject damaged data and delete',
  async ({ page, context }) => {
    const sheet = await settings(page)
    const remember = sheet.getByRole('switch', { name: 'Remember with password' })
    await expect(remember).not.toBeChecked()
    await sheet.getByLabel('API key').fill(key)
    await sheet.getByLabel('Model', { exact: true }).fill('private-model-95')
    await remember.click()
    await expect(sheet).toContainText('Malicious scripts')
    await sheet.getByLabel('Encryption password').fill(password)
    await capture(page, 'encrypt-light')
    await save(page)
    const stored = async () => {
      const ciphertext = await page.evaluate((k) => localStorage.getItem(k)!, vault)
      checkClean(ciphertext)
      expect(ciphertext).not.toMatch(/private-model|api.openai.com/)
      return JSON.parse(ciphertext)
    }
    const before = await stored()
    const other = await context.newPage()
    await other.goto(page.url())
    const locked = await settings(other)
    await locked.getByLabel('Encrypted settings password').fill(password)
    await button(other, 'Unlock').click()
    await expect(locked.getByLabel('Model', { exact: true })).toHaveValue('private-model-95')
    await button(page, 'Toggle theme').click()
    await settings(page)
    await sheet.getByLabel('API key').fill('replacement-only-95')
    await expect(sheet.getByLabel('Encryption password')).toHaveCount(0)
    await capture(page, 'replace-dark')
    await page.setViewportSize({ width: 390, height: 760 })
    await remember.scrollIntoViewIfNeeded()
    await capture(page, 'replace-narrow-dark')
    await page.setViewportSize({ width: 1440, height: 900 })
    await save(page)
    const after = await stored()
    expect(after.salt).toEqual(before.salt)
    expect(after.iv).not.toEqual(before.iv)
    await expect(locked.getByLabel('Encrypted settings password')).toBeVisible()
    await other.close()
    await page.evaluate((k) => {
      const record = JSON.parse(localStorage.getItem(k)!)
      record.data[0] ^= 1
      localStorage.setItem(k, JSON.stringify(record))
    }, vault)
    await page.reload()
    await settings(page)
    const unlock = sheet.getByLabel('Encrypted settings password')
    await unlock.fill(password)
    await button(page, 'Unlock').click()
    await expect(sheet.getByRole('alert')).toContainText('damaged settings')
    await expect(unlock).toHaveValue('')
    await capture(page, 'damaged')
    const deletion = button(page, 'Delete saved settings')
    const confirm = page.getByRole('alertdialog', { name: 'Delete saved settings?' })
    const cancel = confirm.getByRole('button', { name: 'Cancel' })
    const damaged = await stored()
    for (const method of ['Escape', 'Cancel']) {
      await deletion.click()
      await expect(cancel).toBeFocused()
      // An aria-hidden password field can still be visible behind the alert.
      await expect(page.locator('input[type="password"]:visible')).toHaveCount(0)
      if (method === 'Escape') await page.keyboard.press('Escape')
      else await cancel.click()
      await expect(confirm).toHaveCount(0)
      await expect(deletion).toBeFocused()
      await expect(unlock).toBeVisible()
      expect(await stored()).toEqual(damaged)
    }
    await deletion.click()
    await expect(cancel).toBeFocused()
    await capture(page, 'delete')
    await confirm.getByRole('button', { name: 'Delete', exact: true }).click()
    await expect(confirm).toHaveCount(0)
    await expect(sheet.getByLabel('API key')).toHaveValue('')
    expect(await page.evaluate((k) => localStorage.getItem(k), vault)).toBeNull()
  },
)

web(
  'Web AI: Remove all keys clears all three providers and ciphertext, not projects',
  async ({ page }) => {
    const project = page.getByLabel('Part name')
    await project.fill('Keep this part')
    await button(page, 'Save').click()
    await expect(button(page, 'Save')).toHaveCount(0)
    const stored = () => page.evaluate((k) => localStorage.getItem(k), vault)
    const trigger = page
      .getByRole('dialog', { name: 'Settings' })
      .getByRole('button', { name: 'Remove all keys' })
    const picker = button(page, 'Choose model and reasoning')
    const providers = ['OpenAI', 'Responses', 'Anthropic']
    await provider(
      (_, res) => res.end('{"data":[]}'),
      async (endpoint) => {
        for (const name of providers) {
          const sheet = await settings(page)
          if (name === 'OpenAI') await expect(trigger).toBeDisabled()
          await button(page, name).click()
          await sheet.getByLabel('Endpoint URL').fill(endpoint)
          await sheet.getByLabel('API key').fill(`test-only-${name}`)
          await expect(trigger).toBeEnabled()
          if (name === 'OpenAI') {
            await sheet.getByRole('switch', { name: 'Remember with password' }).click()
            await sheet.getByLabel('Encryption password').fill(password)
          }
          await save(page)
        }
        await picker.click()
        for (const name of providers)
          await expect(page.getByRole('group', { name, exact: true })).toBeVisible()
        await page.keyboard.press('Escape')
        const ciphertext = await stored()
        expect(ciphertext).toBeTruthy()
        const sheet = await settings(page)
        const draft = sheet.getByLabel('API key')
        await draft.fill('unsaved-test-only')
        const confirm = page.getByRole('alertdialog', { name: 'Remove all keys?' })
        const cancel = confirm.getByRole('button', { name: 'Cancel' })
        await trigger.click()
        await expect(cancel).toBeFocused()
        await capture(page, 'remove-all')
        await cancel.click()
        await expect(confirm).toHaveCount(0)
        await expect(trigger).toBeFocused()
        await expect(draft).toHaveValue('unsaved-test-only')
        expect(await stored()).toBe(ciphertext)
        await trigger.click()
        await confirm.getByRole('button', { name: 'Remove all keys' }).click()
        await expect(confirm).toHaveCount(0)
        await expect(trigger).toBeDisabled()
        await expect(draft).toHaveValue('')
        await expect(draft).toHaveAttribute('placeholder', 'Enter API key')
        expect(await stored()).toBeNull()
        // Removal commits immediately: cancelling the surrounding Settings form cannot undo it.
        await button(page, 'Cancel').click()
        await expect(picker).toHaveAttribute('title', 'Set up provider')
        await picker.click()
        await expect(trigger).toBeDisabled()
        await button(page, 'Cancel').click()
      },
    )
    await page.reload()
    await expect(project).toHaveValue('Keep this part')
    await expect(picker).toHaveAttribute('title', 'Set up provider')
  },
)

web(
  'Web AI: one password saves and unlocks all provider drafts and later edits',
  async ({ page, context }) => {
    const names = ['OpenAI', 'Responses', 'Anthropic']
    const logs: string[] = []
    page.on('console', (msg) => logs.push(msg.text()))
    page.on('pageerror', (err) => logs.push(err.message))
    const calls: unknown[] = []
    await provider(
      (req, res) => {
        calls.push([req.url, req.headers.authorization, req.headers['x-api-key']])
        const data = req.url?.includes('private-edited') ? [{ id: 'o3' }] : []
        res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ data }))
      },
      async (endpoint) => {
        const sheet = await settings(page)
        const api = sheet.getByLabel('API key')
        const url = sheet.getByLabel('Endpoint URL')
        const model = sheet.getByLabel('Model', { exact: true })
        const remember = sheet.getByRole('switch', { name: 'Remember with password' })
        const encryption = sheet.getByLabel('Encryption password')
        const drafts = names.map((name) => ({
          name,
          url: `${endpoint}/private-${name}/v1`,
          model: `fixture-${name}`,
          key: `test-only-${name}`,
        }))
        await remember.click()
        await encryption.fill(password)
        for (const draft of drafts) {
          await button(page, draft.name).click()
          await expect(api).toHaveValue('')
          await url.fill(draft.url)
          await api.fill(draft.key)
          await model.fill(draft.model)
        }
        // A real storage clear, unrelated to credentials, must not reset the form.
        await page.evaluate(() => {
          window.addEventListener('storage', (event) => {
            if (event.key === null) document.body.dataset.cleared = 'true'
          })
        })
        const other = await context.newPage()
        await other.goto(page.url())
        await other.evaluate(() => {
          localStorage.setItem('theme', 'light')
          localStorage.clear()
        })
        await expect(page.locator('body')).toHaveAttribute('data-cleared', 'true')
        await other.close()
        for (const draft of drafts) {
          await button(page, draft.name).click()
          await expect(api).toHaveValue(draft.key)
          await expect(model).toHaveValue(draft.model)
          await expect(url).toHaveValue(draft.url)
          await expect(encryption).toHaveValue(password)
        }
        await save(page)
        async function reloadAndCheck(active: string) {
          const storage = await page.evaluate(() =>
            JSON.stringify([localStorage, sessionStorage, location.href]),
          )
          expect(storage).toContain(vault)
          checkClean(storage)
          expect(storage).not.toMatch(/private-|fixture-|test-only-|gpt-5\.2/)
          await page.reload()
          await settings(page)
          await expect(api).toHaveCount(0)
          await sheet.getByLabel('Encrypted settings password').fill(password)
          await button(page, 'Unlock').click()
          await expect(button(page, active)).toHaveAttribute('aria-pressed', 'true')
          for (const draft of drafts) {
            await button(page, draft.name).click()
            await expect(remember).toBeChecked()
            await expect(encryption).toHaveCount(0)
            await expect(api).toHaveValue('')
            await expect(api).toHaveAttribute('placeholder', '•'.repeat(12))
            await expect(url).toHaveValue(draft.url)
            await expect(model).toHaveValue(draft.model)
          }
        }
        await reloadAndCheck('Anthropic')
        const edited = drafts[1]
        await button(page, edited.name).click()
        edited.url = `${endpoint}/private-edited/v1`
        edited.key = 'test-only-replacement'
        edited.model = 'gpt-5.2'
        await url.fill(edited.url)
        await api.fill(edited.key)
        await model.fill(edited.model)
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await selectOption(sheet.getByRole('combobox', { name: 'Thinking' }), 'On')
        await selectOption(sheet.getByRole('combobox', { name: 'Effort' }), 'High')
        await page.getByRole('tab', { name: 'Provider', exact: true }).click()
        await button(page, 'OpenAI').click()
        await save(page)
        await reloadAndCheck('OpenAI')
        await button(page, 'Cancel').click()
        expect(calls).toEqual([])
        await button(page, 'Choose model and reasoning').click()
        for (const draft of drafts) {
          const group = page.getByRole('group', { name: draft.name, exact: true })
          await expect(group.getByRole('button', { name: draft.model, exact: true })).toBeVisible()
        }
        await expect.poll(() => calls.length).toBe(3)
        for (const draft of drafts) {
          const path = new URL(draft.url).pathname + '/models'
          expect(calls).toContainEqual(
            draft.name === 'Anthropic'
              ? [path, undefined, draft.key]
              : [path, `Bearer ${draft.key}`, undefined],
          )
        }
        const picker = page.getByRole('dialog', { name: 'Model and reasoning' })
        const reasoning = picker.getByRole('combobox', { name: 'Reasoning', exact: true })
        await expect(picker).toHaveCSS('opacity', '1')
        await button(page, edited.model).click()
        await expect(reasoning).toHaveText('High')
        await capture(page, 'unlocked-picker')
        await button(page, 'o3').click()
        await expect(reasoning).toHaveText('Default')
        await button(page, edited.model).click()
        await expect(reasoning).toHaveText('High')
        await button(page, 'Apply').click()
        await expect(picker).toHaveCount(0)
        await settings(page)
        await expect(button(page, edited.name)).toHaveAttribute('aria-pressed', 'true')
        await page.getByRole('tab', { name: 'Processing', exact: true }).click()
        await expect(sheet.getByRole('combobox', { name: 'Effort' })).toHaveText('High')
        const output = logs.join('\n') + (await page.locator('body').innerText())
        checkClean(output)
        expect(output).not.toContain('test-only-')
      },
    )
  },
)

web(
  'Web AI: an invalid hidden provider blocks the whole save without losing other drafts',
  async ({ page }) => {
    const sheet = await settings(page)
    const api = sheet.getByLabel('API key')
    const url = sheet.getByLabel('Endpoint URL')
    const encryption = sheet.getByLabel('Encryption password')
    await sheet.getByRole('switch', { name: 'Remember with password' }).click()
    await encryption.fill(password)
    await url.fill('http://insecure.invalid')
    await api.fill(key)
    await button(page, 'Responses').click()
    await api.fill('test-only-other')
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet.getByRole('alert').filter({ hasText: 'OpenAI' })).toBeVisible()
    await expect(button(page, 'OpenAI')).toHaveAttribute('aria-pressed', 'true')
    await expect(url).toHaveValue('http://insecure.invalid')
    await expect(api).toHaveValue(key)
    await expect(encryption).toHaveValue(password)
    expect(await page.evaluate((k) => localStorage.getItem(k), vault)).toBeNull()
    await capture(page, 'invalid-draft')
    await url.fill('https://secure.invalid')
    await expect(api).toHaveValue('')
    await api.fill(key)
    await button(page, 'Responses').click()
    await expect(api).toHaveValue('test-only-other')
    await save(page)
  },
)

for (const first of ['password', 'API details']) {
  web(
    `Web AI: entering ${first} first keeps the password but never reuses a key at another destination`,
    async ({ page }) => {
      const calls: [string | undefined, string | undefined][] = []
      await provider(
        (req, res) => {
          calls.push([req.url, req.headers.authorization])
          res.setHeader('Content-Type', 'application/json')
          res.end(JSON.stringify({ data: [{ id: 'fixture-model' }] }))
        },
        async (endpoint) => {
          const sheet = await settings(page)
          const remember = sheet.getByRole('switch', { name: 'Remember with password' })
          const encryption = sheet.getByLabel('Encryption password')
          const api = sheet.getByLabel('API key')
          const url = sheet.getByLabel('Endpoint URL')
          const model = sheet.getByLabel('Model', { exact: true })
          const enterPassword = async () => {
            await remember.click()
            await encryption.fill(password)
            await remember.click()
            await expect(encryption).toHaveCount(0)
            await remember.click()
            await expect(encryption).toHaveValue('')
            await encryption.fill(password)
          }
          const checkPassword = async () => {
            await expect(remember).toBeChecked()
            await expect(encryption).toHaveValue(password)
          }
          const connect = async () => {
            await button(page, 'Test connection').click()
            await expect(sheet.getByText('Connected to provider.')).toBeVisible()
          }
          if (first === 'password') await enterPassword()
          await api.fill('before-provider-change')
          await button(page, 'Responses').click()
          await expect(api).toHaveValue('')
          if (first === 'password') await checkPassword()
          await api.fill('before-endpoint-change')
          await url.fill(endpoint)
          await expect(api).toHaveValue('')
          if (first === 'password') await checkPassword()
          await connect()
          expect(calls).toEqual([['/v1/models', undefined]])
          await api.fill(key)
          await model.fill('typed-model')
          await button(page, 'Fetch models').click()
          await sheet.getByRole('combobox', { name: 'Model', exact: true }).click()
          await page.getByRole('option', { name: 'fixture-model' }).click()
          await expect(model).toHaveValue('fixture-model')
          await connect()
          if (first === 'API details') await enterPassword()
          await checkPassword()
          await expect(api).toHaveValue(key)
          await save(page)
          await page.reload()
          await settings(page)
          await sheet.getByLabel('Encrypted settings password').fill(password)
          await button(page, 'Unlock').click()
          await expect(button(page, 'Responses')).toHaveAttribute('aria-pressed', 'true')
          await expect(model).toHaveValue('fixture-model')
          await expect(url).toHaveValue(endpoint)
          await expect(remember).toBeChecked()
          await expect(encryption).toHaveCount(0)
          await expect(api).toHaveValue('')
          await connect()
          await url.fill(endpoint + '/other')
          await connect()
          expect(calls.slice(1)).toEqual([
            ['/v1/models', `Bearer ${key}`],
            ['/v1/models', `Bearer ${key}`],
            ['/v1/models', `Bearer ${key}`],
            ['/v1/other/models', undefined],
          ])
          await button(page, 'Anthropic').click()
          await expect(remember).toBeChecked()
          await expect(encryption).toHaveCount(0)
          await expect(api).toHaveValue('')
        },
      )
    },
  )
}

web(
  'Web AI: a failed encrypted write never falls back to plaintext, blocked reads permit session use',
  async ({ page }) => {
    const sheet = await settings(page)
    await page.evaluate(() => {
      Storage.prototype.setItem = () => {
        throw new DOMException('Quota exceeded', 'QuotaExceededError')
      }
    })
    await sheet.getByLabel('API key').fill(key)
    await sheet.getByRole('switch', { name: 'Remember with password' }).click()
    await sheet.getByLabel('Encryption password').fill(password)
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet.getByRole('alert')).toContainText('Settings were not saved')
    await expect(sheet.getByRole('switch', { name: 'Remember with password' })).toBeChecked()
    await expect(sheet.getByLabel('Encryption password')).toHaveValue(password)
    expect(await page.evaluate((k) => localStorage.getItem(k), vault)).toBeNull()
    await button(page, 'Cancel').click()
    await page.addInitScript(() => {
      Object.defineProperty(window, 'localStorage', {
        get() {
          throw new DOMException('Blocked', 'SecurityError')
        },
      })
    })
    await page.reload()
    await settings(page)
    await expect(sheet).toContainText('Encryption is unavailable')
    await expect(sheet.getByRole('switch', { name: 'Remember with password' })).toHaveCount(0)
    await sheet.getByLabel('API key').fill(key)
    await save(page)
    await settings(page)
    await expect(sheet.getByLabel('API key')).toHaveAttribute('placeholder', '•'.repeat(12))
    await page.reload()
    await expect(sheet.getByLabel('API key')).toBeVisible()
    await expect(sheet.getByLabel('API key')).toHaveAttribute('placeholder', 'Enter API key')
  },
)

web(
  'Web AI: browser restrictions and authentication errors do not leak or reroute prompts',
  async ({ page }) => {
    const requests: string[] = []
    const logs: string[] = []
    page.on('console', (msg) => logs.push(msg.text()))
    page.on('pageerror', (err) => logs.push(err.message))
    await provider(
      (req, res) => {
        requests.push(`${req.method} ${req.url}`)
        res
          .writeHead(401, { 'Content-Type': 'application/json' })
          .end(JSON.stringify({ error: { message: `untrusted upstream: ${key}` } }))
      },
      async (endpoint) => {
        const sheet = await settings(page)
        const address = sheet.getByLabel('Endpoint URL')
        const input = sheet.getByLabel('API key')
        await address.fill(endpoint.replace('/v1', '/blocked'))
        await input.fill(key)
        await button(page, 'Fetch models').click()
        await expect(sheet.getByRole('alert')).toContainText(/CORS.*the Pangrupa app/)
        await capture(page, 'cors')
        // WebKit can deliver the GET before rejecting its response. No prompt may follow.
        expect(requests).toEqual(requests.length ? ['GET /blocked/models'] : [])
        requests.length = 0
        await address.fill(endpoint)
        await expect(input).toHaveValue('')
        await input.fill(key)
        await button(page, 'Test connection').click()
        await expect(sheet.getByRole('alert')).toContainText('401')
        await save(page)
        const message = page.getByLabel('Message', { exact: true })
        await message.fill('Make a tray')
        await message.press('Enter')
        await expect(page.getByLabel('Chat')).toContainText('401')
        expect(requests).toEqual(['GET /v1/models', 'POST /v1/chat/completions'])
        checkClean((await page.content()) + logs.join(' '))
      },
    )
  },
)

web('Changing themes from the chat drawer keeps the pending request alive', async ({ page }) => {
  const release = Promise.withResolvers<void>()
  let requests = 0
  await provider(
    async (req, res) => {
      if (req.method !== 'POST') return res.writeHead(404).end()
      requests++
      await release.promise
      res.writeHead(200, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ choices: [{ message: { content: 'Still here.' } }] }))
    },
    async (endpoint) => {
      const sheet = await settings(page)
      await sheet.getByLabel('Endpoint URL').fill(endpoint)
      await sheet.getByLabel('API key').fill(key)
      await sheet.getByLabel('Model', { exact: true }).fill('gpt-4o')
      await save(page)
      const message = page.getByLabel('Message', { exact: true })
      await message.fill('Build a box')
      await message.press('Enter')
      await expect.poll(() => requests).toBe(1)
      for (const theme of ['Light theme', 'Dark theme']) {
        await button(page, 'Toggle theme').click()
        await expect(button(page, 'Toggle theme')).toHaveAttribute('title', theme)
        await expect(page.getByTestId('turn-activity')).toBeVisible()
      }
      await page.setViewportSize({ width: 456, height: 914 })
      const elapsed = page.getByTestId('activity-elapsed')
      let seconds = 0
      for (const theme of ['Light theme', 'Dark theme']) {
        await expect(button(page, 'Stop')).toHaveAttribute('title', 'Stop')
        if (theme === 'Light theme') await message.press('Escape')
        else await page.locator('#close-chat').click()
        await expect(message).toBeHidden()
        await button(page, 'Toggle theme').click()
        await expect(button(page, 'Toggle theme')).toHaveAttribute('title', theme)
        await button(page, 'Toggle conversation').click()
        await expect(page.getByTestId('turn-activity')).toBeVisible()
        await expect.poll(async () => parseInt(await elapsed.innerText())).toBeGreaterThan(seconds)
        seconds = parseInt(await elapsed.innerText())
        await capture(page, `pending-${theme.split(' ')[0]}`)
      }
      release.resolve()
      await expect(page.getByRole('log')).toContainText('Still here.')
      expect(requests).toBe(1)
    },
  )
})
web(
  'Web AI: only the selected API receives data; stream, build, attach, export and stop',
  async ({ page, context }) => {
    web.setTimeout(90000)
    const origin = new URL(page.url()).origin
    const network: string[] = []
    const logs: string[] = []
    const calls: string[] = []
    const posts: string[] = []
    context.on('request', (request) => {
      const url = new URL(request.url())
      if (
        url.protocol.startsWith('http') &&
        (url.origin !== origin || url.pathname.startsWith('/api/'))
      )
        network.push(url.href)
      if (url.origin === origin && request.headers().authorization)
        network.push('unexpected credentials')
    })
    page.on('websocket', (socket) => network.push(socket.url()))
    page.on('console', (message) => logs.push(message.text()))
    page.on('pageerror', (error) => logs.push(error.message))
    const release = Promise.withResolvers<void>()
    let aborted = false
    const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
    await provider(
      async (req, res) => {
        calls.push(`${req.method} ${req.url}`)
        if (
          req.headers.authorization !== `Bearer ${key}` ||
          req.headers.cookie ||
          req.headers.referer
        )
          return res.writeHead(401).end()
        const json = (value: object) =>
          res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(value))
        if (req.url === '/v1/models') return json({ data: [{ id: 'gpt-4o' }, { id: key }] })
        if (req.url !== '/v1/chat/completions') return res.writeHead(404).end()
        let body = ''
        for await (const chunk of req) body += chunk
        posts.push(body)
        if (posts.length === 2)
          return json({ choices: [{ message: { content: 'I see the reference.' } }] })
        const delta = (content: string) =>
          `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`
        res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' })
        if (posts.length === 1) {
          res.write(delta('Shaping a box. '))
          await release.promise
          res.end(
            delta(key.slice(0, 8)) +
              delta(key.slice(8)) +
              delta('\n\n```pgs\nlet part = Box(40, 30, 20)\n```') +
              'data: [DONE]\n\n',
          )
        } else {
          res.on('close', () => {
            aborted = true
          })
          res.write(delta('Waiting for stop.'))
        }
      },
      async (endpoint) => {
        const sheet = await settings(page)
        await sheet.getByLabel('Endpoint URL').fill(endpoint)
        await sheet.getByLabel('API key').fill(key)
        await button(page, 'Fetch models').click()
        await sheet.getByRole('combobox', { name: 'Model', exact: true }).click()
        await expect(page.getByRole('option')).toHaveCount(1)
        await page.getByRole('option', { name: 'gpt-4o' }).click()
        await sheet.getByRole('switch', { name: 'Separate vision model' }).click()
        await sheet.getByLabel('Vision model', { exact: true }).fill('image-model')
        await page.keyboard.press('Enter')
        await save(page)
        const message = page.getByLabel('Message', { exact: true })
        async function send(text: string) {
          await message.fill(text)
          await message.press('Enter')
        }
        const log = page.getByRole('log')
        await send('Build a box')
        await expect(log).toContainText('Shaping a box.')
        await expect(button(page, 'Stop')).toBeVisible()
        await capture(page, 'stream')
        for (const theme of ['Light theme', 'Dark theme']) {
          await button(page, 'Toggle theme').click()
          await expect(button(page, 'Toggle theme')).toHaveAttribute('title', theme)
          await expect(button(page, 'Stop')).toBeVisible()
          await expect(log).toContainText('Shaping a box.')
          expect(posts).toHaveLength(1)
        }
        release.resolve()
        await expect(page.getByTestId('dimensions')).toHaveText('40.0 × 30.0 × 20.0 mm', {
          timeout: 30000,
        })
        await expect(log).toContainText('[redacted]')
        expect(JSON.parse(posts[0])).toMatchObject({ model: 'gpt-4o', stream: true })
        await page
          .getByLabel('Attachments')
          .setInputFiles({ name: 'sample.stl', mimeType: 'model/stl', buffer: Buffer.from('test') })
        await expect(page.getByRole('alert')).toContainText('the Pangrupa app')
        await page.getByLabel('Attachments').setInputFiles({
          name: 'sample.png',
          mimeType: 'image/png',
          buffer: Buffer.from(png, 'base64'),
        })
        await send('Describe the reference')
        await expect(log).toContainText('I see the reference.')
        await expect(button(page, 'Stop')).toHaveCount(0)
        expect(JSON.parse(posts[1]).model).toBe('image-model')
        expect(posts[1]).toContain(`data:image/png;base64,${png}`)
        await capture(page, 'chat')
        await button(page, 'Export').click()
        const download = page.waitForEvent('download')
        await page.getByRole('menuitem', { name: 'Saved project' }).click()
        const data = await readFile(await (await download).path(), 'utf8')
        expect(data).toContain('Build a box')
        expect(data).not.toContain(endpoint)
        await send('Please stop')
        await expect(log).toContainText('Waiting for stop.')
        await button(page, 'Stop').click()
        await expect.poll(() => aborted).toBe(true)
        await expect(button(page, 'Stop')).toHaveCount(0)
        expect(posts[2]).not.toContain(png)
        expect(calls).toEqual(['GET /v1/models', ...Array(3).fill('POST /v1/chat/completions')])
        expect([...new Set(network)].sort()).toEqual([
          `${endpoint}/chat/completions`,
          `${endpoint}/models`,
        ])
        const storage = await page.evaluate(() => JSON.stringify([localStorage, sessionStorage]))
        expect(storage).not.toContain(endpoint)
        checkClean([data, storage, await page.content(), ...logs, ...posts, ...network].join(' '))
        await page.reload()
        await expect(log).toContainText('I see the reference.')
        await expect(
          page.getByRole('link', { name: 'Choose an API provider to chat' }),
        ).toBeVisible()
      },
    )
  },
)
