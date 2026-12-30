import { once } from 'node:events'
import { createServer, type ServerResponse } from 'node:http'
import type { AddressInfo } from 'node:net'
import { join } from 'node:path'
import { expect, test } from './fixtures'

const privateText = 'PRIVATE_REASONING_NOT_FOR_DISPLAY'
const summary = 'response.reasoning_summary_text.delta'
const output = 'response.output_text.delta'
const event = (type: string, delta: string) => `data: ${JSON.stringify({ type, delta })}\n\n`
const planning = [
  'Checking the requested dimensions.',
  'The mounting plate needs four countersunk holes, one near each corner.',
  'Placing the origin at the centre of the base keeps the hole pattern symmetric.',
  'Allowing clearance for the bolt heads and a small margin at the edges.',
  'Comparing the remaining wall thickness with the required clearance.',
].join(' ')
const tail = ' Checking the final hole spacing.'

test('Responses streams only public summary tails; expansion, motion, steering and privacy', async ({
  page,
}) => {
  const calls: { body: string; stream: ServerResponse }[] = []
  const server = createServer(async (req, stream) => {
    if (req.headers.authorization !== 'Bearer local-summary-key') return stream.writeHead(401).end()
    if (req.url !== '/v1/responses') return stream.writeHead(404).end()
    let body = ''
    for await (const data of req) body += data
    calls.push({ body, stream })
    stream.writeHead(200, { 'Content-Type': 'text/event-stream' })
    stream.write(event('response.reasoning_text.delta', privateText))
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    await page.locator('#settings-trigger').click()
    const sheet = page.getByRole('dialog')
    await sheet.getByRole('button', { name: 'Responses', exact: true }).click()
    await sheet
      .getByLabel('Endpoint URL')
      .fill(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
    await sheet.getByRole('checkbox', { name: /Allow/ }).check()
    await sheet.getByLabel('API key').fill('local-summary-key')
    await sheet.getByLabel('Model', { exact: true }).fill('gpt-5.2')
    await sheet.getByRole('combobox', { name: 'Thinking' }).selectOption('on')
    await sheet.getByRole('combobox', { name: 'Effort' }).selectOption('high')
    await sheet.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(sheet).toHaveCount(0)

    const message = page.getByLabel('Message', { exact: true })
    const activity = page.getByTestId('turn-activity')
    const label = activity.getByTestId('activity-label')
    const button = activity.getByRole('button', { name: 'Thinking', exact: true })
    const text = activity.getByTestId('thinking-summary')
    const theme = page.getByRole('button', { name: 'Toggle theme' })
    const log = page.getByRole('log')
    const capture = async (name: string) => {
      if (!process.env.PANGRUPA_SHOTS) return
      await page.evaluate(() => document.fonts.ready)
      await page.screenshot({
        path: join(process.env.PANGRUPA_SHOTS, `thinking-${name}.png`),
        animations: 'disabled',
      })
    }
    async function collapsed() {
      await expect(button).toHaveAttribute('aria-expanded', 'false')
      await expect.poll(() => text.evaluate((el) => el.clientHeight)).toBeLessThanOrEqual(36)
      await expect
        .poll(() => text.evaluate((el) => el.scrollHeight - el.scrollTop - el.clientHeight))
        .toBeLessThanOrEqual(1)
      expect(await text.evaluate((el) => el.scrollHeight > el.clientHeight)).toBe(true)
    }
    await message.fill('Design a mounting plate with four holes')
    await message.press('Enter')
    await expect.poll(() => calls.length).toBe(1)
    expect(JSON.parse(calls[0].body)).toMatchObject({
      model: 'gpt-5.2',
      stream: true,
      reasoning: { effort: 'high', summary: 'auto' },
    })
    await expect(label).toHaveText('Working')
    await expect(button).toHaveCount(0)
    await expect(label).toHaveCSS('animation-name', 'activity-sheen')
    await capture('fallback')
    calls[0].stream.write(event(summary, planning))
    await expect(text).toContainText(planning)
    await expect(label).toHaveText('Thinking')
    await collapsed()
    const before = await text.evaluate((el) => el.scrollTop)
    calls[0].stream.write(event(summary, tail))
    await expect(text).toContainText(tail.trim())
    await collapsed()
    expect(await text.evaluate((el) => el.scrollTop)).toBeGreaterThan(before)
    await expect(text.locator('span')).toHaveCSS('animation-name', 'activity-sheen')
    await expect(page.locator('body')).not.toContainText(privateText)
    for (const size of ['wide', 'narrow']) {
      if (size === 'narrow') await page.setViewportSize({ width: 820, height: 760 })
      for (const mode of ['light', 'dark']) {
        await collapsed()
        await capture(`${size}-${mode}-collapsed`)
        await button.click()
        await expect(button).toHaveAttribute('aria-expanded', 'true')
        await expect.poll(() => text.evaluate((el) => el.clientHeight)).toBeGreaterThan(36)
        await expect(text.locator('span')).toHaveCSS('animation-name', 'none')
        await capture(`${size}-${mode}-open`)
        await button.click()
        await collapsed()
        await theme.click()
      }
    }
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await expect(label).toHaveCSS('animation-name', 'none')
    await expect(text.locator('span')).toHaveCSS('animation-name', 'none')
    await button.click()
    await expect(button).toHaveAttribute('aria-expanded', 'true')
    await text.hover()
    await page.mouse.wheel(0, -1200)
    await expect.poll(() => text.evaluate((el) => el.scrollTop)).toBe(0)
    calls[0].stream.write(event(summary, ' Validating the pattern.'))
    await expect(text).toContainText('Validating the pattern.')
    expect(await text.evaluate((el) => el.scrollTop)).toBe(0)
    await text.press('Escape')
    await collapsed()
    await expect(button).toBeFocused()
    await button.press('Enter')
    await message.fill('Use square corners')
    await expect(page.getByRole('button', { name: 'Stop', exact: true })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Send', exact: true })).toBeEnabled()
    await message.press('Enter')
    await expect.poll(() => calls.length).toBe(2)
    expect(calls[1].body).not.toContain(planning)
    expect(calls[1].body).not.toContain(privateText)
    await expect(label).toHaveText('Working')
    await expect(text).toHaveCount(0)
    await expect(button).toHaveCount(0)
    calls[0].stream.end(event(summary, 'Outdated summary'))
    calls[1].stream.write(event(output, 'Plate dimensions confirmed.'))
    await expect(log).toContainText('Plate dimensions confirmed.')
    await expect(label).toHaveText('Responding')
    await expect(page.locator('body')).not.toContainText('Outdated summary')
    await expect(page.locator('body')).not.toContainText(privateText)
    calls[1].stream.end('data: {"type":"response.completed","response":{"status":"completed"}}\n\n')
    await expect(activity).toHaveCount(0)
    const project = new URL(page.url()).hash.split('/').at(-1)
    const history = await page.request.get(
      new URL(`/api/v1/projects/${project}/history`, page.url()).href,
    )
    expect(history.ok()).toBe(true)
    const saved = await history.text()
    expect(saved).toContain('Plate dimensions confirmed.')
    for (const forbidden of [planning, privateText, 'thinkingSummary', 'Outdated summary'])
      expect(saved).not.toContain(forbidden)
    expect(calls).toHaveLength(2)
  } finally {
    server.close()
    server.closeAllConnections()
  }
})
