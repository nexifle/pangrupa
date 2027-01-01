import { once } from 'node:events'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { join } from 'node:path'
import type { Locator } from '@playwright/test'
import { expect, selectOption, stubAgentCatalog, test } from './fixtures'

const image =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
const selected = 'gpt-5.2'
const longID = 'experimental-' + 'long'.repeat(42)
const draft = 'Add a handle at the back'

async function aligned(picker: Locator) {
  const form = picker.page().locator('form.composer')
  await expect
    .poll(async () => {
      const anchor = (await form.boundingBox())!
      const popup = (await picker.boundingBox())!
      return Math.max(
        Math.abs(popup.x - anchor.x),
        Math.abs(anchor.x + anchor.width - popup.x - popup.width),
        Math.abs(anchor.y - popup.y - popup.height - 8),
      )
    })
    .toBeLessThanOrEqual(1)
}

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
    await stubAgentCatalog(page)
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
    await page.locator('#settings-trigger').click()
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await settings
      .getByLabel('Endpoint URL')
      .fill(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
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
    await aligned(picker)
    await shot('light')
    await button(selected).click()
    await expect(picker.getByRole('combobox')).toHaveCount(1)
    await selectOption(reasoning, 'High')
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
    await aligned(picker)
    await shot('narrow-dark')
    await search.fill(selected)
    await search.press('ArrowDown')
    await expect(button(selected)).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(picker.getByRole('combobox')).toHaveCount(1)
    await selectOption(reasoning, 'High')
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
    await expect(reasoning).toHaveText('High')
  } finally {
    release.resolve()
    server.close()
  }
})

// Only the Local API boundary is mocked. Exercise the actual grouped picker, shared
// discovery cache and selection request without needing an ACP process or a key.
test('grouped picker reuses ACP discovery across opens and selection until refresh', async ({
  page,
}, info) => {
  const http = {
    provider: 'openai',
    baseURL: 'https://example.invalid/v1',
    hasKey: true,
    model: selected,
    visionModel: '',
    discoveryID: 'http-scope',
  }
  const agent = { id: 'studio', name: 'Studio', agy: true, model: '', discoveryID: 'agy-scope' }
  const initial = {
    provider: http.provider,
    model: http.model,
    visionModel: http.visionModel,
    hasKey: http.hasKey,
    baseURL: http.baseURL,
    revision: 'first',
    thinking: 'default',
    effort: 'xhigh',
    profiles: [agent, { id: 'generic', name: 'Workshop', agy: false, model: '' }],
    httpProviders: [http],
  }
  const variant = 'gemini-4-neon-xhigh'
  const updated = {
    ...initial,
    provider: 'acp',
    revision: 'next',
    hasKey: false,
    baseURL: '',
    model: '',
    acpAgentID: agent.id,
    acpModelID: variant,
    thinking: 'on',
    effort: 'xhigh',
    profiles: [{ ...agent, model: variant }, initial.profiles[1]],
  }
  const selections: unknown[] = []
  const catalogs: string[] = []
  const release = Promise.withResolvers<void>()
  await page.route('**/api/v1/provider', (route) =>
    route.fulfill({ json: selections.length ? updated : initial }),
  )
  await page.route('**/api/v1/provider/catalog', async (route) => {
    const body = route.request().postDataJSON()
    const acp = body.provider === 'acp'
    expect(body).toEqual({
      revision: selections.length ? 'next' : 'first',
      provider: acp ? 'acp' : 'openai',
      ...(acp ? { acpAgentID: agent.id } : {}),
    })
    catalogs.push(body.provider)
    if (acp) await release.promise
    else if (selections.length && catalogs.filter((id) => id === 'openai').length === 2)
      return route.fulfill({ status: 503, json: { message: 'Temporarily unavailable' } })
    const models = acp
      ? [
          { id: 'gemini-4-neon-high', name: 'Gemini Neon (High)' },
          { id: variant, name: 'Gemini Neon (XHigh)' },
        ]
      : [{ id: selected, name: selected }]
    if (acp && selections.length) models.push({ id: 'orchestrator', name: 'Orchestrator' })
    await route.fulfill({ json: { models } })
  })
  await page.route('**/api/v1/provider/select', async (route) => {
    selections.push(route.request().postDataJSON())
    await route.fulfill({ json: updated })
  })
  await page.reload()
  const message = page.getByLabel('Message', { exact: true })
  const trigger = page.getByRole('button', { name: 'Choose model and reasoning' })
  const picker = page.getByRole('dialog', { name: 'Model and reasoning' })
  const search = picker.getByLabel('Search models')
  const reasoning = picker.getByRole('combobox', { name: 'Reasoning' })
  const studio = picker.getByRole('group', { name: 'Studio' })
  const neon = studio.getByRole('button', { name: 'Gemini Neon', exact: true })
  const shot = (name: string) =>
    page.screenshot({
      path: join(process.env.PANGRUPA_SHOTS ?? info.outputDir, `groups-${name}.png`),
      animations: 'disabled',
    })
  await message.fill(draft)
  await trigger.press('Enter')
  await expect(search).toBeFocused()
  try {
    await expect.poll(() => catalogs).toContain('acp')
    await page.keyboard.press('Escape')
    await expect(picker).toHaveCount(0)
    await trigger.press('Enter')
    await expect(search).toBeFocused()
  } finally {
    release.resolve()
  }
  await expect(neon).toBeVisible()
  await expect(picker.getByRole('group', { name: 'Workshop' })).toBeVisible()
  await expect(trigger).toContainText('Extra high')
  await expect(reasoning).toHaveText('Extra high')
  await reasoning.press('Enter')
  await expect(page.getByRole('option')).toHaveText([
    'Default',
    'Off',
    'Low',
    'Medium',
    'High',
    'Extra high',
  ])
  await page.keyboard.press('Escape')
  await expect(picker.getByRole('button', { name: 'Apply' })).toBeDisabled()
  await aligned(picker)
  const field = picker.locator('.glass-search')
  const glintX = () =>
    field.evaluate((el) => parseFloat(getComputedStyle(el).getPropertyValue('--glint')))
  await field.hover({ position: { x: 16, y: 16 } })
  await expect.poll(glintX).toBeCloseTo(16, 0)
  await field.hover({ position: { x: 220, y: 16 } })
  await expect.poll(glintX).toBeCloseTo(220, 0)
  await shot('light')
  await page.keyboard.press('Escape')
  await expect(trigger).toBeFocused()
  const divider = page.getByRole('separator', { name: 'Resize sidebar' })
  const rect = (await divider.boundingBox())!
  await page.mouse.move(rect.x + rect.width / 2, rect.y + rect.height / 2)
  await page.mouse.down()
  await page.mouse.move(rect.x + 200, rect.y + rect.height / 2, { steps: 8 })
  await page.mouse.up()
  const form = page.locator('form.composer')
  await expect.poll(async () => (await form.boundingBox())!.width).toBeGreaterThan(450)
  const attach = (await form.getByRole('button', { name: 'Attach images or STL' }).boundingBox())!
  const model = (await trigger.getByText(selected, { exact: true }).boundingBox())!
  const gap = model.x - attach.x - attach.width
  expect(Math.abs(gap - 8)).toBeLessThanOrEqual(1)
  const send = (await form.getByRole('button', { name: 'Send', exact: true }).boundingBox())!
  const bounds = (await form.boundingBox())!
  expect(Math.abs(bounds.x + bounds.width - send.x - send.width - 10)).toBeLessThanOrEqual(1)
  await page.getByRole('button', { name: 'Toggle theme' }).click()
  await trigger.press('Enter')
  await expect(neon).toBeVisible()
  await expect(search).toBeFocused()
  await aligned(picker)
  await field.hover({ position: { x: 100, y: 16 } })
  await expect.poll(glintX).toBeCloseTo(100, 0)
  await shot('dark')
  await search.fill('neon')
  await search.press('ArrowDown')
  await expect(neon).toBeFocused()
  await shot('filtered-dark')
  await page.keyboard.press('Enter')
  await expect(neon).toHaveAttribute('aria-pressed', 'true')
  await reasoning.press('Enter')
  await expect(page.getByRole('option')).toHaveText(['High', 'Extra high'])
  await page.keyboard.press('Escape')
  await expect(reasoning).toBeFocused()
  await reasoning.press('Enter')
  await expect(page.getByRole('option', { name: 'High', exact: true })).toBeFocused()
  await page.keyboard.press('ArrowDown')
  await expect(page.getByRole('option', { name: 'Extra high' })).toBeFocused()
  await page.keyboard.press('Enter')
  await expect(reasoning).toHaveText('Extra high')
  await expect(message).toHaveValue(draft)
  await shot('selected-dark')
  await picker.getByRole('button', { name: 'Apply', exact: true }).press('Enter')
  await expect(picker).toHaveCount(0)
  expect(selections).toEqual([
    {
      provider: 'acp',
      acpAgentID: agent.id,
      acpModelID: variant,
      revision: 'first',
      thinking: 'on',
      effort: 'xhigh',
    },
  ])
  await expect(trigger).toContainText('Gemini Neon')
  await expect(trigger).toContainText('Extra high')
  await trigger.click()
  await expect(reasoning).toHaveText('Extra high')
  await expect(neon).toHaveAttribute('aria-pressed', 'true')
  await expect(studio.getByText('Orchestrator')).toHaveCount(0)
  expect([...catalogs].sort()).toEqual(['acp', 'openai'])
  await picker.getByRole('button', { name: 'Refresh models' }).click()
  await expect(picker.getByRole('button', { name: 'Refresh models' })).toBeEnabled()
  await expect(studio.getByText('Orchestrator')).toBeVisible()
  expect([...catalogs].sort()).toEqual(['acp', 'acp', 'openai', 'openai'])
  await expect(reasoning).toHaveText('Extra high')
  const retry = picker.getByRole('button', { name: 'Retry' })
  await expect(retry).toBeVisible()
  await shot('partial-failure-dark')
  await retry.click()
  await expect(retry).toHaveCount(0)
  await expect(picker.getByRole('button', { name: 'Refresh models' })).toBeEnabled()
  expect(catalogs).toHaveLength(5)
  expect(catalogs.at(-1)).toBe('openai')
  await page.keyboard.press('Escape')
  await expect(message).toHaveValue(draft)
  await expect(page.getByRole('dialog', { name: 'Settings' })).toHaveCount(0)
  // Settings can reuse this same list without launching another agent.
  await page.locator('#settings-trigger').click()
  const settings = page.getByRole('dialog', { name: 'Settings' })
  await expect(settings.getByRole('combobox', { name: 'Choose agent model' })).toBeVisible()
  await expect(settings.getByRole('button', { name: /Refresh models/ })).toBeVisible()
  expect(catalogs).toHaveLength(5)
})
