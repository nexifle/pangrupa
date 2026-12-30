import { once } from 'node:events'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import type { Page } from '@playwright/test'
import { join } from 'node:path'
import { expect, test as base } from './fixtures'

const first = 'Make a rectangular block'
const wider = 'Set the width to 62 mm'
const lower = 'Reduce the height to 9 mm'
const final = 'let part = Box(62, 30, 9)'
const stale = 'Superseded result'
const chunks = ['Starting the block.', 'Updating the width.', 'Finishing the block.']
const delta = (content: string) =>
  `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`

type Call = { body: string; append: (text: string) => void; finish: (current?: boolean) => void }
const test = base.extend<{ calls: Call[] }>({
  calls: async ({ page }, use) => {
    // No timers: each provider stream remains open until explicitly completed or cancelled.
    const calls: Call[] = []
    const server = createServer(async (req, res) => {
      if (req.headers.authorization !== 'Bearer isolated-steering-key')
        return res.writeHead(401).end()
      if (req.url !== '/v1/chat/completions') return res.writeHead(404).end()
      let body = ''
      for await (const data of req) body += data
      res.writeHead(200, { 'Content-Type': 'text/event-stream' })
      res.write(delta(chunks[calls.length] ?? 'Unexpected call'))
      calls.push({
        body,
        append: (text) => res.write(delta(text)),
        finish(current = false) {
          const script = current ? final : 'let part = Box(11, 11, 11)'
          res.end(
            delta(`${current ? '' : stale}\n\n\`\`\`pgs\n${script}\n\`\`\``) + 'data: [DONE]\n\n',
          )
        },
      })
    })
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    try {
      await page.locator('#settings-trigger').click()
      const sheet = page.getByRole('dialog')
      await sheet
        .getByLabel('Endpoint URL')
        .fill(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
      await sheet.getByRole('checkbox', { name: /Allow/ }).check()
      await sheet.getByLabel('API key').fill('isolated-steering-key')
      await sheet.getByRole('button', { name: 'Save', exact: true }).click()
      await expect(sheet).toHaveCount(0)
      const { message, log, send, stop } = controls(page)
      await message.fill(first)
      await message.press('Enter')
      await expect(log).toContainText(chunks[0])
      await expect(stop).toBeEnabled()
      await expect(send).toHaveCount(0)
      await use(calls)
    } finally {
      server.close()
      server.closeAllConnections()
    }
  },
})

function controls(page: Page) {
  const project = new URL(page.url()).hash.split('/').at(-1)
  const path = new URL(`/api/v1/projects/${project}`, page.url()).href
  return {
    message: page.getByLabel('Message', { exact: true }),
    log: page.getByRole('log'),
    send: page.getByRole('button', { name: 'Send', exact: true }),
    stop: page.getByRole('button', { name: 'Stop', exact: true }),
    history: async () => (await page.request.get(path + '/history')).json(),
    project: async () => (await page.request.get(path)).json(),
  }
}

async function shot(page: Page, name: string) {
  const dir = process.env.PANGRUPA_SHOTS
  if (!dir) return
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({ path: join(dir, `steer-${name}.png`), animations: 'disabled' })
}

test('Enter and Send steer one turn cumulatively; only the latest response survives reload', async ({
  page,
  calls,
}) => {
  const { message, send, stop, log, project, history } = controls(page)
  const original = (await history()).job.jobId
  // Replay a real pre-steer snapshot after the replacement stream starts.
  const old = JSON.stringify((await history()).job)
  let replayed = false
  await page.routeWebSocket('**/events', (socket) => {
    const server = socket.connectToServer()
    server.onMessage((data) => {
      socket.send(data)
      if (JSON.parse(data.toString()).reply === chunks[1]) {
        socket.send(old)
        replayed = true
      }
    })
  })
  await page.reload()
  await expect(log).toContainText(chunks[0])
  await message.pressSequentially(wider)
  await message.press('Shift+Enter')
  await expect(message).toHaveValue(wider + '\n')
  await message.press('Backspace')
  await message.dispatchEvent('keydown', { key: 'Enter', isComposing: true })
  await message.dispatchEvent('keydown', { key: 'Enter', repeat: true })
  await expect(message).toHaveValue(wider)
  expect(calls).toHaveLength(1)
  await expect(send).toBeEnabled()
  async function focused(name: string) {
    const draft = await message.inputValue()
    await expect(stop).toHaveCount(0)
    const position = await send.boundingBox()
    await message.fill('')
    await expect(send).toHaveCount(0)
    await expect(stop).toBeEnabled()
    expect(await stop.boundingBox()).toEqual(position)
    await shot(page, name + '-stop')
    await message.fill(draft)
    await expect(send).toBeEnabled()
    await message.press('End')
    await expect(message).toBeFocused()
    await expect(message).toHaveCSS('outline-style', 'none')
    const composer = page.locator('form').filter({ has: message })
    await expect(composer).toHaveCSS('outline-style', 'solid')
    await expect(composer).not.toHaveCSS('border-radius', '0px')
    const gap = await log.evaluate(
      (node) =>
        node.getBoundingClientRect().bottom -
        Array.from(node.querySelectorAll('article')).at(-1)!.getBoundingClientRect().bottom,
    )
    expect(Math.abs(gap)).toBeLessThanOrEqual(16)
    await shot(page, name)
    await page.keyboard.press('Tab')
    await expect(page.getByRole('button', { name: 'Edit script', exact: true })).toBeFocused()
    await expect(composer).toHaveCSS('outline-style', 'none')
    await shot(page, name + '-tab')
    await page.keyboard.press('Shift+Tab')
    await expect(message).toBeFocused()
  }
  await focused('wide-light')
  const theme = page.getByRole('button', { name: 'Toggle theme' })
  await theme.click()
  await focused('wide-dark')
  await message.press('Enter')
  await expect(log).toContainText(chunks[1])
  await expect.poll(() => replayed).toBe(true)
  await expect(log).not.toContainText(chunks[0])
  await expect(log).toContainText(wider)
  await expect(message).toHaveValue('')
  expect(calls[1].body).toContain(first)
  expect(calls[1].body).toContain(wider)
  calls[0].finish()
  await page.setViewportSize({ width: 820, height: 760 })
  await theme.click()
  await message.fill(lower)
  await focused('narrow-light')
  await theme.click()
  await focused('narrow-dark')
  await send.dblclick()
  await expect(log).toContainText(chunks[2])
  await expect(stop).toBeEnabled()
  calls[1].finish()
  await expect(log).toContainText(lower)
  await expect(log).not.toContainText(chunks[1])
  await expect(log).not.toContainText(stale)
  const body = calls[2].body
  for (const instruction of [first, wider, lower]) expect(body).toContain(instruction)
  expect(body.indexOf(first)).toBeLessThan(body.indexOf(wider))
  expect(body.indexOf(wider)).toBeLessThan(body.indexOf(lower))
  expect(body).not.toContain(chunks[1])
  expect((await history()).messages).toEqual([])
  calls[2].finish(true)
  await expect(stop).toHaveCount(0)
  await page.reload()
  await expect(page.getByTestId('dimensions')).toContainText('62.0 × 30.0 × 9.0 mm', {
    timeout: 15000,
  })
  await expect(log).toContainText(chunks[2])
  await expect(log).not.toContainText(stale)
  expect((await project()).script.trim()).toBe(final)
  const saved = await history()
  expect(saved.job).toMatchObject({ jobId: original, state: 'completed' })
  expect(saved.messages).toHaveLength(2)
  expect(saved.messages[0].role).toBe('user')
  expect(saved.messages[0].text).toBe([first, wider, lower].join('\n\n'))
  expect(saved.messages[1]).toMatchObject({
    role: 'assistant',
    text: expect.stringContaining(chunks[2]),
  })
  expect(JSON.stringify(saved)).not.toContain(stale)
  expect(calls).toHaveLength(3)
})

test('Stop after steering preserves the unsent draft and records no partial turn', async ({
  page,
  calls,
}) => {
  const { message, stop, log, history, project } = controls(page)
  await message.fill(wider)
  await message.press('Enter')
  await expect(log).toContainText(chunks[1])
  await message.fill(lower)
  await expect(stop).toHaveCount(0)
  await message.dispatchEvent('keydown', { key: 'Escape', isComposing: true })
  await expect(message).toHaveValue(lower)
  expect((await history()).job.state).toBe('running')
  await message.press('Escape')
  await expect(log).toContainText('Cancelled')
  calls[0].finish()
  calls[1].finish()
  await expect(message).toHaveValue(lower)
  expect((await history()).messages).toEqual([])
  expect((await project()).script).toBe('')
  expect(calls).toHaveLength(2)
})

test('a steering request overtaken by completion is rejected, never sent as a new turn', async ({
  page,
  calls,
}) => {
  const { message, log, history } = controls(page)
  const release = Promise.withResolvers<void>()
  const intercepted = Promise.withResolvers<void>()
  await page.route(
    '**/jobs/*/steer',
    async (route) => {
      intercepted.resolve()
      await release.promise
      await route.continue()
    },
    { times: 1 },
  )
  try {
    await message.fill(wider)
    await message.press('Enter')
    await intercepted.promise
    calls[0].finish(true)
    await expect.poll(async () => (await history()).job.state).toBe('completed')
    const rejected = page.waitForResponse('**/jobs/*/steer')
    release.resolve()
    expect((await rejected).status()).toBe(409)
    await expect(page.getByRole('alert')).toContainText('Could not steer this turn.')
    await expect(message).toHaveValue(wider)
    await expect(log).not.toContainText(wider)
    expect((await history()).messages).toHaveLength(2)
    expect(calls).toHaveLength(1)
  } finally {
    release.resolve()
  }
})

test('completion between typing and Enter requires explicit confirmation for a new turn', async ({
  page,
  calls,
}) => {
  const { message } = controls(page)
  await message.fill(wider)
  calls[0].finish(true)
  await expect(page.getByTestId('turn-activity')).toHaveCount(0)
  await message.press('Enter')
  await expect(page.getByRole('alert')).toContainText('Send again to start a new turn.')
  await expect(message).toHaveValue(wider)
  expect(calls).toHaveLength(1)
})

test('holding Enter on Send does not activate Stop when the action changes', async ({
  page,
  calls,
}) => {
  const { message, send, stop, log, history } = controls(page)
  await message.fill(wider)
  await send.focus()
  await expect(send).toBeFocused()
  await page.keyboard.down('Enter')
  try {
    await expect(stop).toBeEnabled()
    await expect(log).toContainText(chunks[1])
    // Some browsers blur a temporarily disabled action. Exercise the repeat on Stop either way.
    await stop.focus()
    await page.keyboard.down('Enter')
  } finally {
    await page.keyboard.up('Enter')
  }
  calls[1].append(' Still working.')
  await expect(log).toContainText('Still working.')
  expect((await history()).job.state).toBe('running')
  expect(calls).toHaveLength(2)
  await stop.press('Enter')
  await expect(log).toContainText('Cancelled')
})

test('blank Enter never stops a running turn; whitespace keeps only Stop', async ({
  page,
  calls,
}) => {
  const { message, stop, send, log } = controls(page)
  await message.press('Enter')
  for (const value of ['a', '', 'b', '   ']) {
    await message.fill(value)
    await expect(value.trim() ? send : stop).toBeEnabled()
    await expect(value.trim() ? stop : send).toHaveCount(0)
  }
  await message.press('Enter')
  await expect(stop).toBeEnabled()
  await stop.click()
  await expect(log).toContainText('Cancelled')
  expect(calls).toHaveLength(1)
})

test('reading older replies pauses follow until scrolling to the bottom again', async ({
  page,
  calls,
}) => {
  const { log, stop } = controls(page)
  const bottom = () => log.evaluate((el) => el.scrollHeight - el.scrollTop - el.clientHeight)
  const oldest = log.getByText(first, { exact: true })
  calls[0].append(' Checking edge clearances.'.repeat(110) + ' First pass complete.')
  await expect(log).toContainText('First pass complete.')
  await expect.poll(bottom).toBeLessThanOrEqual(1)
  await expect(oldest).not.toBeInViewport()
  await log.hover()
  await page.mouse.wheel(0, -9000)
  await expect(oldest).toBeInViewport()
  await expect.poll(() => log.evaluate((el) => el.scrollTop)).toBe(0)
  calls[0].append(' Adding details.'.repeat(40) + ' Second pass complete.')
  await expect(log).toContainText('Second pass complete.')
  await expect(oldest).toBeInViewport()
  expect(await log.evaluate((el) => el.scrollTop)).toBe(0)
  await shot(page, 'long-oldest')
  await page.mouse.wheel(0, 9000)
  await expect.poll(bottom).toBeLessThanOrEqual(1)
  calls[0].append(' Measuring wall thickness.'.repeat(30) + ' Final pass complete.')
  await expect(log).toContainText('Final pass complete.')
  await expect.poll(bottom).toBeLessThanOrEqual(1)
  await shot(page, 'long-latest')
  await stop.click()
  await expect(log).toContainText('Cancelled')
})
