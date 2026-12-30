import { test, expect, build } from './fixtures'
import type { Page } from '@playwright/test'

const image =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
const code = 'let part = Box(12, 20, 4)'
const files = { name: 'reference.png', mimeType: 'image/png', buffer: Buffer.from(image, 'base64') }
async function importPart(page: Page, name: string, messages: object[] = []) {
  await page.getByLabel('Project file').setInputFiles({
    name: 'part.json',
    mimeType: 'application/json',
    buffer: Buffer.from(
      JSON.stringify({ schemaVersion: 1, name, script: code, messages, references: [] }),
    ),
  })
  await expect(page.getByLabel('Part name')).toHaveValue(name)
  await expect(page.getByRole('link', { name }).locator('img')).toBeVisible()
}

test('New part and suggestions draft without sending, saving or editing script', async ({
  page,
}) => {
  let writes = 0
  page.on('request', (r) => {
    if (r.method() === 'POST' && /\/(jobs|projects)$/.test(r.url())) writes++
  })
  const message = page.getByLabel('Message', { exact: true })
  await page.getByRole('button', { name: 'New part', exact: true }).click()
  await expect(message).toBeFocused()
  await page.getByRole('button', { name: 'Toggle conversation' }).click()
  await page.getByRole('link', { name: 'New part' }).click()
  await expect(message).toBeFocused()
  await page.getByRole('button', { name: /Scandinavian/ }).click()
  await expect(message).toHaveValue(/Scandinavian/)
  await expect(message).toBeFocused()
  await message.press('Enter')
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(message).toHaveValue(/Scandinavian/)
  await page.getByRole('button', { name: 'Edit script' }).click()
  await expect(page.getByLabel('Script', { exact: true })).toHaveValue('let part = Box(40, 30, 20)')
  expect(writes).toBe(0)
})

test('attachments and text survive session changes; rejects oversized files, drops and pastes safely', async ({
  page,
}) => {
  await importPart(page, 'Original')
  const message = page.getByLabel('Message', { exact: true })
  await message.fill('One\nTwo\n'.repeat(20))
  expect(
    await message.evaluate((el) => el.scrollHeight > el.clientHeight && el.clientHeight > 45),
  ).toBe(true)
  await page.getByLabel('Attachments').setInputFiles(files)
  await message.evaluate((el, data) => {
    const pasted = new DataTransfer()
    pasted.items.add(
      new File([Uint8Array.from(atob(data), (c) => c.charCodeAt(0))], 'paste.png', {
        type: 'image/png',
      }),
    )
    el.dispatchEvent(
      new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: pasted }),
    )
    const dropped = new DataTransfer()
    dropped.items.add(new File(['solid\nendsolid'], 'model.stl'))
    el.dispatchEvent(
      new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dropped }),
    )
  }, image)
  const remove = (name: string) => page.getByRole('button', { name: `Remove ${name}` })
  await expect(remove('paste.png').locator('img')).toBeVisible()
  await expect(remove('model.stl')).toBeVisible()
  await page
    .getByLabel('Attachments')
    .setInputFiles({ ...files, buffer: Buffer.alloc(4 * 1024 * 1024 + 1) })
  await expect(page.getByRole('alert')).toContainText('4 MiB')
  await remove('paste.png').click()
  await page.getByRole('link', { name: 'Settings' }).click()
  await page.keyboard.press('Escape')
  await expect(remove('reference.png')).toBeVisible()
  await page.getByRole('link', { name: 'New part' }).click()
  await expect(message).toHaveValue('')
  await expect(remove('model.stl')).toHaveCount(0)
  await page.getByLabel('Search parts').fill('absent')
  await expect(page.getByText('No matching parts.')).toBeVisible()
  await page.getByLabel('Search parts').fill('Orig')
  await page.getByRole('link', { name: 'Original' }).click()
  await expect(remove('model.stl')).toBeVisible()
  await expect(remove('reference.png')).toBeVisible()
  await expect(message).toHaveValue(/One\nTwo/)
})

test('portable history folds long code; failed copy and error details stay readable', async ({
  page,
}) => {
  const long = `${code}\n`.repeat(1000)
  await importPart(page, 'Repaired', [
    { role: 'user', text: 'Build a tray' },
    {
      role: 'assistant',
      text: '**Tray**\n\n- Side\n- Top\n\n```pgs\n' + long + '```',
      buildMs: 70,
      repaired: true,
    },
    { role: 'user', text: 'Change dimensions' },
    {
      role: 'assistant',
      text: 'Could not change it',
      error: 'Invalid width',
      errorDetail: 'Width must be positive.',
    },
  ])
  const log = page.getByRole('log')
  await expect(log.locator('strong').first()).toHaveText('Tray')
  await expect(log.getByRole('listitem')).toHaveCount(2)
  await expect(log).toContainText('70 ms build')
  await expect(log).toContainText('Fixed automatically')
  await expect(log).toContainText('1000 lines')
  await expect(log.locator('pre')).toHaveCount(0)
  await log.getByRole('button', { name: 'Show' }).click()
  await expect(log.locator('pre')).toContainText(code)
  await log.getByRole('button', { name: 'Collapse' }).click()
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: {
        writeText: async (value: string) => {
          document.body.dataset.copied = value
        },
      },
    })
  })
  await log.getByRole('button', { name: 'Copy', exact: true }).click()
  await expect(log.getByText('Copied')).toBeVisible()
  expect(await page.locator('body').getAttribute('data-copied')).toBe(long.trimEnd())
  await page.evaluate(() =>
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: () => Promise.reject(new DOMException('Denied', 'NotAllowedError')) },
    }),
  )
  await log.getByRole('button', { name: 'Copy' }).click()
  await expect(log.getByText('Copy failed')).toBeVisible()
  await log.getByText('Error details').click()
  await expect(log.getByText('Width must be positive.')).toBeVisible()
  await log.getByRole('button', { name: 'Retry' }).click()
  await expect(page.getByRole('dialog')).toBeVisible()
})

test('narrow inspector stays right and hands off focus across 1099/1100', async ({ page }) => {
  const show = page.locator('#show-inspector'),
    hide = page.locator('#hide-inspector')
  await hide.focus()
  for (const width of [1099, 820, 1099]) {
    await page.setViewportSize({ width, height: 760 })
    await expect(show).toBeFocused()
    await show.click()
    await expect(hide).toBeFocused()
    await expect(page.getByLabel('Chat')).toHaveCount(0)
    const inspector = await page.locator('.inspector').boundingBox()
    expect(inspector!.x + inspector!.width).toEqual(width)
    await page.keyboard.press('Escape')
    await expect(page.getByLabel('Chat')).toBeVisible()
    await page.setViewportSize({ width: 1100, height: 760 })
    await expect(hide).toBeFocused()
  }
})

test('thumbnail refreshes after a saved build and reappears after filtering', async ({ page }) => {
  await importPart(page, 'Cabinet')
  const row = page.getByRole('link', { name: 'Cabinet' })
  await expect(row.locator('time')).toHaveText('Just now')
  const old = await row.locator('img').getAttribute('src')
  await build(page, 'let part = Box(15, 30, 40)')
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(row.locator('img')).toHaveAttribute('src', /^blob:/)
  await expect(row.locator('img')).not.toHaveAttribute('src', old!)
  await page.getByRole('link', { name: 'New part' }).click()
  await expect(page.getByLabel('Message', { exact: true })).toBeFocused()
  await page.getByLabel('Search parts').fill('Other')
  await expect(row).toHaveCount(0)
  await page.getByLabel('Search parts').fill('Cab')
  await expect(row.locator('img')).toBeVisible()
})

test('denied read retains draft, retry resends attachment, stream respects scroll and Stop restores input', async ({
  page,
}) => {
  await page.route('**/api/v1/provider', async (route) => {
    const response = await route.fetch()
    await route.fulfill({ json: { ...(await response.json()), hasKey: true } })
  })
  await page.reload()
  await importPart(
    page,
    'Timeline',
    Array.from({ length: 40 }, (_, i) => ({ role: 'assistant', text: `Message ${i}` })),
  )
  const log = page.getByRole('log')
  const message = page.getByLabel('Message', { exact: true })
  await message.fill('Try again')
  await page.getByLabel('Attachments').setInputFiles(files)
  await page.evaluate(() => {
    const read = FileReader.prototype.readAsDataURL
    FileReader.prototype.readAsDataURL = function () {
      FileReader.prototype.readAsDataURL = read
      this.dispatchEvent(new ProgressEvent('error'))
    }
  })
  await message.press('Enter')
  await expect(page.getByRole('alert')).toContainText('Cannot read attachment')
  await expect(message).toHaveValue('Try again')
  let job: Record<string, unknown>
  let calls = 0
  await page.route('**/api/v1/jobs', async (route) => {
    const body = route.request().postDataJSON()
    expect(body.message).toBe('Try again')
    expect(body.attachments[0].name).toBe('reference.png')
    calls++
    job = {
      ...body,
      sequence: 1,
      state: calls === 1 ? 'failed' : 'running',
      reply: calls === 1 ? 'Failed' : 'Thinking',
    }
    await route.fulfill({ json: job })
  })
  await page.route('**/api/v1/projects/*/history', async (route) => {
    const response = await route.fetch()
    await route.fulfill({ json: { ...(await response.json()), job } })
  })
  await page.route('**/api/v1/jobs/*', (route) => route.fulfill({ json: job }))
  await page.route('**/api/v1/jobs/*/cancel', (route) => {
    job = { ...job, state: 'cancelled', sequence: 3 }
    return route.fulfill({ json: job })
  })
  await message.press('Enter')
  await log.getByRole('button', { name: 'Retry' }).click()
  await expect(log).toContainText('Thinking')
  expect(calls).toBe(2)
  await expect
    .poll(() => log.evaluate((el) => el.scrollHeight - el.scrollTop - el.clientHeight))
    .toBeLessThan(2)
  await log.evaluate((el) => {
    el.scrollTop = 0
  })
  job = { ...job!, sequence: 2, reply: 'Another paragraph.\n\n'.repeat(20) }
  await expect(log).toContainText('Another paragraph.')
  expect(await log.evaluate((el) => el.scrollTop)).toBe(0)
  await page.getByRole('button', { name: 'Stop', exact: true }).click()
  await expect(message).toHaveValue('Try again')
  await expect(page.getByRole('button', { name: 'Remove reference.png' })).toBeVisible()
})
