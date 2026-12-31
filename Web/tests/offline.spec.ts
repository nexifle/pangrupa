import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { cp, mkdir, readFile, writeFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import type { Page } from '@playwright/test'
import { preview } from 'vite'
import { build, expect, test } from './fixtures'

const web = test.extend<{ site: { url: string; root: string; requests: string[] } }>({
  site: async ({}, use, info) => {
    const root = info.outputPath('web')
    await mkdir(root, { recursive: true })
    await cp(resolve(process.env.PANGRUPA_WEB_DIST ?? 'dist/web'), root, { recursive: true })
    const key = info.outputPath('test.key')
    const cert = info.outputPath('test.pem')
    execFileSync(
      'openssl',
      [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-days',
        '1',
        '-subj',
        '/CN=localhost',
        '-keyout',
        key,
        '-out',
        cert,
      ],
      { stdio: 'ignore' },
    )
    const requests: string[] = []
    const server = await preview({
      configFile: false,
      appType: 'mpa',
      build: { outDir: root },
      preview: { port: 0, host: '127.0.0.1', https: { key, cert } },
      plugins: [
        {
          name: 'record-network',
          configurePreviewServer(server) {
            server.middlewares.use((req, res, next) => {
              requests.push(req.url!)
              if (req.url?.startsWith('/api/')) {
                res.setHeader('Cache-Control', 'private')
                res.end('Private test response')
              } else next()
            })
          },
        },
      ],
    })
    try {
      await use({ url: server.resolvedUrls!.local[0], root, requests })
    } finally {
      await server.close()
    }
  },
})
// Chromium validates service worker scripts outside page-level TLS overrides.
web.use({ ignoreHTTPSErrors: true, launchOptions: { args: ['--ignore-certificate-errors'] } })

const archive = {
  schemaVersion: 1,
  name: 'Portable',
  script: 'let part = Box(4, 3, 2)',
  messages: [
    {
      role: 'user',
      text: 'Make a box',
      attachments: [{ name: 'clip.stl', mime: 'model/stl', data: 'AAEC' }],
    },
    { role: 'assistant', text: 'Built', repaired: false, buildMs: 12, attachments: [] },
  ],
  references: [{ name: 'Notes.txt', mime: 'text/plain', data: 'SGVsbG8=' }],
}

async function upload(page: Page, input: object) {
  await page.getByLabel('Project file').setInputFiles({
    name: 'box.json',
    mimeType: 'application/json',
    buffer: Buffer.from(JSON.stringify(input)),
  })
}
async function backup(page: Page) {
  const file = page.waitForEvent('download')
  await page.getByRole('button', { name: 'Export', exact: true }).click()
  await page.getByRole('menuitem', { name: 'Saved project' }).click()
  return JSON.parse(await readFile(await (await file).path(), 'utf8'))
}
async function open(page: Page, url: string) {
  await page.goto(url)
  await expect(page.getByLabel('Part name')).toBeVisible()
  await expect.poll(() => page.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true)
}
async function cached(page: Page) {
  return page.evaluate(async () => {
    const result: string[] = []
    for (const name of await caches.keys()) {
      const cache = await caches.open(name)
      for (const request of await cache.keys()) result.push(request.url)
    }
    return result
  })
}

web(
  'Local → Web OPFS → Local retains portable history and an offline edit',
  async ({ page, site, context }) => {
    await upload(page, { ...archive, apiKey: 'not portable', job: { private: true } })
    await expect(page.getByLabel('Part name')).toHaveValue(archive.name)
    const original = page.url()
    const first = await backup(page)
    expect(first).toEqual(archive)
    const browser = await context.newPage()
    await open(browser, site.url)
    await upload(browser, { ...first, provider: 'private', id: 'not portable' })
    await expect(browser.getByTestId('dimensions')).toBeVisible()
    const id = browser.url().split('/').at(-1)!
    const history = await browser.evaluate(async (id) => {
      const root = await navigator.storage.getDirectory()
      const directory = await root.getDirectoryHandle('pangrupa-v1')
      const handle = await directory.getFileHandle(`${id}.json`)
      return JSON.parse(await (await handle.getFile()).text())
    }, id)
    expect(history).toEqual({ messages: archive.messages, references: archive.references })
    await context.setOffline(true)
    await browser.reload()
    await expect(browser.getByTestId('dimensions')).toBeVisible()
    const script = 'let part = Box(8, 6, 4)'
    await build(browser, script)
    await expect(browser.getByTestId('dimensions')).toContainText('8.0 × 6.0 × 4.0 mm')
    await browser.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(browser.getByRole('button', { name: 'Save', exact: true })).toHaveCount(0)
    await browser.reload()
    await expect(browser.getByTestId('dimensions')).toContainText('8.0 × 6.0 × 4.0 mm')
    const second = await backup(browser)
    expect(second).toEqual({ ...archive, script })
    await context.setOffline(false)
    await upload(page, second)
    await expect(page).not.toHaveURL(original)
    await expect(page.getByTestId('dimensions')).toContainText('8.0 × 6.0 × 4.0 mm')
    expect(await backup(page)).toEqual(second)
  },
)

web(
  'storage estimate, OPFS fallback, v1 upgrade and stale tab conflict',
  async ({ context, site }) => {
    const page = await context.newPage()
    await page.addInitScript((data) => {
      Object.defineProperties(navigator.storage, {
        getDirectory: { value: undefined },
        estimate: { value: async () => ({ usage: 91, quota: 100 }) },
      })
      const request = indexedDB.open('pangrupa', 1)
      request.onupgradeneeded = () => {
        request.result
          .createObjectStore('projects', { keyPath: 'id' })
          .add({ ...data, id: 'legacy', name: 'Old box', updatedAt: 1 })
      }
      request.onsuccess = () => request.result.close()
    }, archive)
    await open(page, site.url)
    await expect(page.getByText(/nearly full/)).toBeVisible()
    await page.getByRole('link', { name: 'Old box' }).click()
    expect(await backup(page)).toEqual({ ...archive, name: 'Old box' })
    await upload(page, archive)
    await expect(page.getByLabel('Part name')).toHaveValue(archive.name)
    await page.reload()
    expect(await backup(page)).toEqual(archive)
    const other = await context.newPage()
    await open(other, page.url())
    await page.getByLabel('Part name').fill('Committed')
    await page.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(page.getByRole('button', { name: 'Save', exact: true })).toHaveCount(0)
    await other.getByLabel('Part name').fill('Stale')
    await other.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(other.getByText(/changed in another tab/)).toBeVisible()
    await other.reload()
    await expect(other.getByLabel('Part name')).toHaveValue('Committed')
  },
)

web('blocked IndexedDB keeps the editor available', async ({ context, site }) => {
  const page = await context.newPage()
  await page.addInitScript(() => {
    Object.defineProperty(window, 'indexedDB', {
      get() {
        throw new DOMException('Denied', 'SecurityError')
      },
    })
  })
  await open(page, site.url)
  await expect(page.getByText(/Browser storage is unavailable/)).toBeVisible()
  await build(page)
})

web('quota failure after staging a file leaves no partial import', async ({ context, site }) => {
  const page = await context.newPage()
  await open(page, site.url)
  await page.evaluate(() => {
    const add = IDBObjectStore.prototype.add
    IDBObjectStore.prototype.add = function (value, key) {
      if (this.name === 'histories') {
        sessionStorage.setItem('staged', value.file)
        throw new DOMException('Full', 'QuotaExceededError')
      }
      return add.call(this, value, key)
    }
  })
  await upload(page, archive)
  await expect(page.getByText(/Browser storage is full/)).toBeVisible()
  expect(
    await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory()
      const dir = await root.getDirectoryHandle('pangrupa-v1')
      const key = sessionStorage.getItem('staged')
      if (!key) throw new Error('No staged file')
      try {
        await dir.getFileHandle(key)
        return 'present'
      } catch (error) {
        return (error as DOMException).name
      }
    }),
  ).toBe('NotFoundError')
  await page.reload()
  await expect(page.getByLabel('Part name')).toBeVisible()
  await expect(page.getByRole('link', { name: archive.name })).toHaveCount(0)
})
web(
  'HTTPS: lazy CAD, static-only caches and release isolation while a tab is open',
  async ({ context, site }) => {
    const page = await context.newPage()
    await open(page, site.url)
    expect(site.requests.filter((url) => /\.wasm|cad\.worker/.test(url))).toEqual([])
    await page.evaluate(async () => {
      await fetch('/api/secret', { headers: { Authorization: 'Bearer test' } })
      await fetch('/api/messages', { method: 'POST', body: 'private' })
      await fetch('/?token=private')
    })
    await build(page)
    const files = await cached(page)
    expect(files.filter((url) => url.endsWith('.wasm'))).toHaveLength(2)
    expect(
      files.every((url) => url === site.url + 'index.html' || url.startsWith(site.url + 'assets/')),
    ).toBe(true)
    expect(files.some((url) => url.includes('?'))).toBe(false)
    expect(
      await page.evaluate(
        async (urls) =>
          Promise.all(urls.map(async (url) => (await fetch(url)).headers.get('content-type'))),
        files.filter((url) => url.endsWith('.wasm')),
      ),
    ).toEqual(['application/wasm', 'application/wasm'])
    const old = await page.evaluate(() => caches.keys())
    const worker = resolve(site.root, 'sw.js')
    const index = resolve(site.root, 'index.html')
    const html = await readFile(index, 'utf8')
    const updated = html.replace('<title>Pangrupa</title>', '<title>New release</title>')
    const hash = (text: string) => createHash('sha256').update(text).digest('base64')
    const sw = (await readFile(worker, 'utf8'))
      .replace(/const release = '[a-f0-9]+'/, "const release = 'next'")
      .replace(hash(html), hash(updated))
    // An incomplete deployment cannot replace the active worker.
    await writeFile(worker, sw)
    await page.evaluate(async () => {
      const registration = await navigator.serviceWorker.ready
      await registration.update()
      const candidate = registration.installing
      if (candidate)
        await new Promise<void>((done) =>
          candidate.addEventListener('statechange', () => {
            if (candidate.state === 'redundant') done()
          }),
        )
    })
    expect(await page.evaluate(() => caches.keys())).toEqual(old)
    await writeFile(index, updated)
    await writeFile(worker, sw + '\n// deployed\n')
    await page.evaluate(async () => {
      await (await navigator.serviceWorker.ready).update()
    })
    await expect
      .poll(() => page.evaluate(async () => !!(await navigator.serviceWorker.ready).waiting))
      .toBe(true)
    await page.reload()
    await expect(page).toHaveTitle('Pangrupa')
    await page.close()
    const next = await context.newPage()
    await open(next, site.url)
    await expect(next).toHaveTitle('New release')
    expect(await next.evaluate(() => caches.keys())).toEqual([expect.stringMatching(/:next$/)])
    await context.setOffline(true)
    await build(next)
  },
)
