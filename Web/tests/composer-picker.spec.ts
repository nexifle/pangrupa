import { once } from 'node:events'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { join } from 'node:path'
import { expect, test } from './fixtures'

const image =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
const selected = 'gpt-5.2'
const longID = 'experimental-' + 'long'.repeat(42)
const draft = 'Add a handle at the back'

test('composer picker: long names, interrupted close, keyboard, draft and pending selection before Send', async ({
  page,
}, info) => {
  const calls: string[] = []
  const data = [
    { id: 'gpt-4.1' },
    { id: selected },
    { id: longID, display_name: 'Experimental ' + 'Edition'.repeat(36) },
  ]
  const server = createServer(async (req, res) => {
    if (req.headers.authorization !== 'Bearer picker-test-key') return res.writeHead(401).end()
    if (req.url === '/v1/models')
      return res
        .writeHead(200, { 'Content-Type': 'application/json' })
        .end(JSON.stringify({ data }))
    if (req.url !== '/v1/chat/completions') return res.writeHead(404).end()
    let body = ''
    for await (const part of req) body += part
    calls.push(body)
    res.writeHead(200, { 'Content-Type': 'text/event-stream' })
    res.write('data: {"choices":[{"delta":{"reasoning_content":"private thoughts"}}]}\n\n')
    res.end('data: {"choices":[{"delta":{"content":"Handle added."}}]}\n\ndata: [DONE]\n\n')
  })
  const release = Promise.withResolvers<void>()
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    const shots = process.env.PANGRUPA_SHOTS ?? info.outputDir
    const trigger = page.getByRole('button', { name: 'Choose model and reasoning' })
    const picker = page.getByRole('dialog', { name: 'Model and reasoning' })
    const search = picker.getByLabel('Search models')
    const reasoning = picker.getByRole('combobox', { name: 'Reasoning', exact: true })
    const message = page.getByLabel('Message', { exact: true })
    const send = page.getByRole('button', { name: 'Send', exact: true })
    const attachment = page.getByRole('button', { name: 'Remove reference.png' })
    const button = (name: string) => picker.getByRole('button', { name, exact: true })
    const shot = async (name: string) =>
      page.screenshot({ path: join(shots, `picker-${name}.png`), animations: 'disabled' })
    await trigger.click()
    const settings = page.getByRole('dialog')
    await settings
      .getByLabel('Endpoint URL')
      .fill(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
    await settings.getByRole('checkbox', { name: /Allow/ }).check()
    await settings.getByLabel('API key').fill('picker-test-key')
    await settings.getByRole('button', { name: 'Save', exact: true }).click()
    await expect(settings).toHaveCount(0)
    await message.fill(draft)
    await page.getByLabel('Attachments').setInputFiles({
      name: 'reference.png',
      mimeType: 'image/png',
      buffer: Buffer.from(image, 'base64'),
    })
    await expect(attachment).toBeVisible()
    await expect(send).toBeEnabled()
    const point = (await trigger.boundingBox())!
    const press = () => page.mouse.click(point.x + point.width / 2, point.y + point.height / 2)
    await press()
    await expect(picker).toBeAttached()
    await page.keyboard.press('Escape')
    await press()
    await expect(button(selected)).toBeVisible()
    await expect(picker.getByText(/Experimental/).first()).toBeVisible()
    await expect(picker).toBeInViewport({ ratio: 0.99 })
    await expect(button('gpt-4.1')).toHaveAttribute('aria-pressed', 'true')
    await expect(picker.getByRole('combobox')).toHaveCount(0)
    await shot('light')
    await button(selected).click()
    await expect(picker.getByRole('combobox')).toHaveCount(1)
    await reasoning.selectOption({ label: 'High' })
    await shot('selected-light')
    await search.fill('experimental')
    await search.press('Enter')
    await expect(message).toHaveValue(draft)
    await page.keyboard.press('Escape')
    await expect(trigger).toBeFocused()
    await expect(attachment).toBeVisible()
    expect(calls).toEqual([])
    await page.setViewportSize({ width: 820, height: 760 })
    await page.getByRole('button', { name: 'Toggle theme' }).click()
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await trigger.focus()
    await trigger.press('Enter')
    await expect(button(selected)).toBeVisible()
    await expect(picker).toBeInViewport({ ratio: 0.99 })
    expect(await picker.evaluate((e) => e.scrollWidth - e.clientWidth)).toBeLessThanOrEqual(1)
    await shot('narrow-dark')
    await search.fill(selected)
    await search.press('ArrowDown')
    await expect(button(selected)).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(picker.getByRole('combobox')).toHaveCount(1)
    await reasoning.selectOption({ label: 'High' })
    await shot('selected-dark')
    const pending = page.waitForRequest('**/provider/select')
    await page.route(
      '**/provider/select',
      async (route) => {
        await release.promise
        await route.continue()
      },
      { times: 1 },
    )
    await button('Apply').click()
    const save = await pending
    expect(save.postDataJSON()).toMatchObject({ model: selected, thinking: 'on', effort: 'high' })
    await expect(send).toBeDisabled()
    await page.keyboard.press('Escape')
    await message.press('Enter')
    await expect(message).toHaveValue(draft)
    await expect(send).toBeDisabled()
    expect(calls).toEqual([])
    release.resolve()
    await expect(picker).toHaveCount(0)
    await expect(message).toHaveValue(draft)
    await expect(attachment).toBeVisible()
    await expect(send).toBeEnabled()
    await shot('applied-dark')
    // Replay the revision held by a second tab opened before this selection.
    const previous = save.postDataJSON().revision
    expect(previous).toBeTruthy()
    await page.route(
      '**/jobs',
      async (route) => {
        const job = route.request().postDataJSON()
        expect(job.providerRevision).toBeTruthy()
        expect(job.providerRevision).not.toBe(previous)
        await route.continue({ postData: JSON.stringify({ ...job, providerRevision: previous }) })
      },
      { times: 1 },
    )
    await send.click()
    await expect(page.getByRole('alert')).toContainText('Settings changed elsewhere')
    await expect(message).toHaveValue(draft)
    await expect(attachment).toBeVisible()
    expect(calls).toEqual([])
    await send.click()
    const log = page.getByRole('log')
    await expect(log).toContainText('Handle added.')
    await expect(log).not.toContainText('private thoughts')
    expect(calls).toHaveLength(1)
    expect(JSON.parse(calls[0])).toMatchObject({
      model: selected,
      stream: true,
      reasoning_effort: 'high',
      max_completion_tokens: 32768,
    })
    expect(calls[0]).toContain('image_url')
    expect(calls[0]).toContain(draft)
    await page.reload()
    await trigger.click()
    await expect(reasoning.locator('option:checked')).toHaveText('High')
  } finally {
    release.resolve()
    server.close()
  }
})
