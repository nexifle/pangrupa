import { join } from 'node:path'
import { expect, type Locator } from '@playwright/test'
import { test as local } from './fixtures'
import { web } from './web'

// Expose native scrollbars so Chromium cannot mask an accidental second track or gutter.
web.use({ launchOptions: { ignoreDefaultArgs: ['--hide-scrollbars'] } })

const position = (view: Locator) => view.evaluate((el) => el.scrollTop)
const remaining = (view: Locator) =>
  view.evaluate((el) => el.scrollHeight - el.clientHeight - el.scrollTop)
const edges = (view: Locator) =>
  view.evaluate((el) => {
    const { left, right } = el.getBoundingClientRect()
    return [Math.round(left), Math.round(right)]
  })

async function dragAndReverse(view: Locator, name: string) {
  const page = view.page()
  const track = view.locator('..').locator('[data-slot=scrollbar]')
  const thumb = track.locator('[data-slot=scroll-thumb]')
  const width = await edges(view)
  await page.mouse.move(650, 250)
  await expect(track).toHaveCSS('opacity', '0')
  await view.hover()
  await expect(track).toHaveCSS('opacity', '1')
  expect(await edges(view)).toEqual(width)
  await expect(thumb).toBeVisible()
  expect(
    await view.evaluate((el) => Math.round(el.getBoundingClientRect().width) - el.clientWidth),
  ).toBe(0)
  const rect = (await thumb.boundingBox())!
  const x = rect.x + rect.width / 2
  const y = rect.y + rect.height / 2
  // At short window heights the resize grip can sit directly beside the thumb.
  expect(
    await thumb.evaluate((el, point) => el.contains(document.elementFromPoint(...point)), [
      x,
      y,
    ] as const),
  ).toBe(true)
  await page.mouse.move(x, y)
  await page.mouse.down()
  try {
    await page.mouse.move(x, y + 80, { steps: 5 })
    await expect.poll(() => position(view)).toBeGreaterThan(100)
    await expect(view).toHaveCSS('mask-image', /linear-gradient/)
    await expect(track).toHaveCSS('mask-image', 'none')
    if (process.env.PANGRUPA_SHOTS)
      await page.screenshot({ path: join(process.env.PANGRUPA_SHOTS, `scroll-${name}.png`) })
    // Reverse during the same drag, outside the track, to check pointer capture.
    await page.mouse.move(x - 25, y, { steps: 5 })
    await expect.poll(() => position(view)).toBe(0)
  } finally {
    await page.mouse.up()
  }
}

web(
  'conversation keeps its width and follows the latest message until scrolled away',
  async ({ page }) => {
    const messages = Array.from({ length: 20 }, (_, i) => ({
      role: i % 2 ? 'assistant' : 'user',
      text: `Check the clearance on mount ${i + 1}.`,
    }))
    const load = (count: number) =>
      page.getByLabel('Project file').setInputFiles({
        name: 'mounts.json',
        mimeType: 'application/json',
        buffer: Buffer.from(
          JSON.stringify({
            schemaVersion: 1,
            name: 'Mounts',
            script: '',
            references: [],
            messages: messages.slice(0, count),
          }),
        ),
      })
    const log = page.getByRole('log')
    const first = log.getByText(messages[0].text)
    await load(2)
    await expect(first).toBeInViewport()
    await page.evaluate(() => document.fonts.ready)
    const bubble = await edges(first)
    expect(await remaining(log)).toBe(0)
    const composer = page.locator('form.composer')
    const original = await edges(composer)
    await load(messages.length)
    await expect.poll(() => position(log)).toBeGreaterThan(100)
    await expect.poll(() => remaining(log)).toBeLessThanOrEqual(1)
    await page.setViewportSize({ width: 1440, height: 740 })
    await expect.poll(() => remaining(log)).toBeLessThanOrEqual(1)
    await expect(log.getByText(messages.at(-1)!.text)).toBeInViewport()
    for (const mode of ['light', 'dark']) {
      await log.hover()
      await page.mouse.wheel(0, -5000)
      await expect.poll(() => position(log)).toBe(0)
      await dragAndReverse(log, `conversation-${mode}`)
      expect(await edges(first)).toEqual(bubble)
      expect(await edges(log)).toEqual(original)
      expect(await edges(composer)).toEqual(original)
      await page.setViewportSize({ width: 1440, height: mode === 'light' ? 900 : 740 })
      await expect(log.getByText(messages[0].text)).toBeInViewport()
      await log.press('End')
      await expect.poll(() => remaining(log)).toBeLessThanOrEqual(1)
      if (mode === 'light') await page.getByRole('button', { name: 'Toggle theme' }).click()
    }
  },
)

local(
  'Parts scrolls virtual rows without moving the links when the list starts to overflow',
  async ({ page }) => {
    const projects = Array.from({ length: 80 }, (_, i) => ({
      id: String(i),
      name: `Mount ${i + 1}`,
      updatedAt: Date.now() - i,
      schemaVersion: 1,
      script: '',
    }))
    await page.route('**/api/v1/projects', (route) => route.fulfill({ json: projects }))
    await page.reload()
    const first = page.getByRole('link', { name: 'Mount 1', exact: true })
    const last = page.getByRole('link', { name: 'Mount 80' })
    const filter = page.getByLabel('Search parts')
    const list = page.getByRole('region', { name: 'Parts list' })
    await expect(first).toBeInViewport()
    await expect(last).toHaveCount(0)
    await filter.fill('Mount 80')
    await expect(last).toBeInViewport()
    const compact = await edges(last)
    await filter.clear()
    await expect(first).toBeInViewport()
    expect(await edges(first)).toEqual(compact)
    for (const mode of ['light', 'dark']) {
      await dragAndReverse(list, `parts-${mode}`)
      await list.press('End')
      await expect(last).toBeInViewport()
      await expect(first).toHaveCount(0)
      expect(await edges(last)).toEqual(compact)
      await page.getByRole('button', { name: 'Hide parts' }).click()
      await expect(list).toHaveCount(0)
      await expect(page.locator('.parts-fold')).toHaveCSS('height', '0px')
      await page.getByRole('button', { name: 'Show parts' }).click()
      await expect(last).toBeInViewport()
      await expect(first).toHaveCount(0)
      if (mode === 'light') await list.press('Home')
      else {
        await list.hover()
        await page.mouse.wheel(0, -10000)
      }
      await expect(first).toBeInViewport()
      await expect(last).toHaveCount(0)
      if (mode === 'light') await page.getByRole('button', { name: 'Toggle theme' }).click()
    }
  },
)
