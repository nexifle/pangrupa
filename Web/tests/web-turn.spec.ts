import { expect } from '@playwright/test'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { web } from './web'
import { provider } from './web-provider'

web('AI revision preserves the viewer pose between successful turns', async ({ page }) => {
  let width = 30
  await provider(
    (req, res) => {
      res.setHeader('Content-Type', 'application/json')
      if (req.method === 'GET') return res.end('{"data":[]}')
      const content = 'Updated.\n```pgs\nlet part = Box(' + width + ',20,10)\n```'
      res.end(JSON.stringify({ choices: [{ message: { content } }] }))
    },
    async (endpoint) => {
      await page.locator('#settings-trigger').click()
      const sheet = page.getByRole('dialog', { name: 'Settings' })
      await sheet.getByLabel('Endpoint URL').fill(endpoint)
      await sheet.getByLabel('API key').fill('web-turn-fixture-only')
      await sheet.getByRole('button', { name: 'Save', exact: true }).click()
      const message = page.getByLabel('Message', { exact: true })
      await message.fill('Make a box')
      await message.press('Enter')
      const viewer = page.locator('[data-renderer]:not([data-preview])')
      await expect(viewer).toBeVisible({ timeout: 30000 })
      await page.getByRole('button', { name: 'Zoom in' }).click()
      const original = await viewer.elementHandle()
      width = 36
      await message.fill('Widen the box')
      await message.press('Enter')
      await expect(page.getByTestId('dimensions')).toHaveText('36.0 × 20.0 × 10.0 mm')
      await expect(viewer).toContainText('116%')
      expect(await original!.evaluate((node) => node.isConnected)).toBe(true)
    },
  )
})
web(
  'Web turns: steer, repair via WASM and reject a stale attachment commit across tabs',
  async ({ page, context }) => {
    web.setTimeout(90000)
    const requests: string[] = []
    const stale = Promise.withResolvers<void>()
    const edited = Promise.withResolvers<void>()
    await provider(
      async (req, res) => {
        res.setHeader('Content-Type', 'application/json')
        if (req.method === 'GET') return res.end('{"data":[]}')
        let body = ''
        req.setEncoding('utf8')
        for await (const chunk of req) body += chunk
        const post = JSON.parse(body)
        const n = requests.push(post.messages.at(-1).content)
        if (n === 1) await stale.promise
        if (n === 4) await edited.promise
        const content = [
          'Discard me',
          '```pgs\nlet x = 1\n```',
          'Fixed the box.\n```pgs\nlet part = Box(61, 30, 8)\n```',
          'Must not overwrite.\n```pgs\nlet part = Box(7, 7, 7)\n```',
        ][n - 1]
        res.end(JSON.stringify({ choices: [{ message: { content } }] }))
      },
      async (endpoint) => {
        await page.locator('#settings-trigger').click()
        const sheet = page.getByRole('dialog', { name: 'Settings' })
        await sheet.getByLabel('Endpoint URL').fill(endpoint)
        await sheet.getByLabel('API key').fill('web-turn-fixture-only')
        await sheet.getByRole('button', { name: 'Save', exact: true }).click()
        await expect(sheet).toHaveCount(0)
        const message = page.getByLabel('Message', { exact: true })
        const send = async (text: string) => {
          await message.fill(text)
          await message.press('Enter')
        }
        const stop = page.getByRole('button', { name: 'Stop', exact: true })
        const dimensions = page.getByTestId('dimensions')
        const log = page.getByRole('log')
        await send('Build a box')
        await expect.poll(() => requests.length).toBe(1)
        await expect(stop).toBeEnabled()
        await send('Make it 61 mm wide')
        await expect.poll(() => requests.length).toBeGreaterThanOrEqual(2)
        stale.resolve()
        expect(requests[1]).toBe('Build a box\n\nMake it 61 mm wide')
        await expect(dimensions).toHaveText('61.0 × 30.0 × 8.0 mm', { timeout: 30000 })
        expect(requests).toHaveLength(3)
        expect(requests[2]).toContain('Your Pangrupa modeling script failed.')
        expect(requests[2]).toContain('let x = 1')
        await expect(log).toContainText('Fixed the box.')
        await expect(log).not.toContainText('Discard me')
        if (process.env.PANGRUPA_SHOTS)
          await page.screenshot({ path: join(process.env.PANGRUPA_SHOTS, 'web-turn-repaired.png') })
        const second = await context.newPage()
        await second.goto(page.url())
        await expect(second.getByTestId('dimensions')).toHaveText('61.0 × 30.0 × 8.0 mm')
        await page.getByLabel('Attachments').setInputFiles({
          name: 'ref.png',
          mimeType: 'image/png',
          buffer: Buffer.from(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
            'base64',
          ),
        })
        // Private WebKit may expose getDirectory but reject storage access;
        // in that case projects use the IndexedDB fallback verified by export.
        const hasOPFS = await page.evaluate(async () => {
          try {
            const root = await navigator.storage.getDirectory()
            await root.getDirectoryHandle('pangrupa-v1', { create: true })
            return true
          } catch {
            return false
          }
        })
        await send('Do not keep this')
        await expect.poll(() => requests.length).toBe(4)
        await second.getByLabel('Part name').fill('Other edit')
        const save = second.getByRole('button', { name: 'Save', exact: true })
        await save.click()
        await expect(save).toHaveCount(0)
        edited.resolve()
        await expect(stop).toHaveCount(0, { timeout: 30000 })
        await page.reload()
        await expect(page.getByLabel('Part name')).toHaveValue('Other edit')
        await expect(dimensions).toHaveText('61.0 × 30.0 × 8.0 mm')
        await page.getByRole('button', { name: 'Export', exact: true }).click()
        const download = page.waitForEvent('download')
        await page.getByRole('menuitem', { name: 'Saved project' }).click()
        const archive = JSON.parse(await readFile(await (await download).path(), 'utf8'))
        expect(archive.messages).toMatchObject([{ text: requests[1] }, { repaired: true }])
        expect(requests).toHaveLength(4)
        if (!hasOPFS) return
        const staged = await page.evaluate(async () => {
          const root = await navigator.storage.getDirectory()
          const folder = await root.getDirectoryHandle('pangrupa-v1')
          const files: string[] = []
          for await (const name of folder.keys()) files.push(name)
          return files
        })
        expect(staged).toEqual([])
      },
    )
  },
)
