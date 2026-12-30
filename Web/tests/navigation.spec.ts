import { test as local, expect, build } from './fixtures'
import { web } from './web'
import type { Page } from '@playwright/test'
import { build as bundle } from 'vite'
import react from '@vitejs/plugin-react'
import { licenseData } from '../license-data'

async function save(page: Page, name: string, native: boolean) {
  await page.getByLabel('Part name').fill(name)
  if (native) await build(page)
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page).toHaveURL(/#\/projects\//)
  await expect(page.getByRole('link', { name })).toBeVisible()
  return page.url()
}

for (const [label, test, native] of [
  ['Local', local, true],
  ['Web', web, false],
] as const) {
  test(`${label}: Settings restores its opener and history does not replay motion`, async ({
    page,
  }) => {
    const setup = page.getByRole('link', { name: 'Set up API key' })
    const sheet = page.getByRole('dialog')
    const transition = () => sheet.evaluate((node) => getComputedStyle(node).transitionDuration)
    await page.getByLabel('Part name').fill('Untouched draft')
    await setup.focus()
    await page.keyboard.press('Enter')
    await expect(sheet.getByLabel('API key')).toBeVisible()
    expect(await transition()).toBe('0s')
    await page.keyboard.press('Escape')
    await expect(setup).toBeFocused()
    await page.locator('#settings-trigger').click()
    await sheet.getByLabel('API key').fill('discard-on-back')
    await sheet.getByRole('button', { name: 'Responses' }).click()
    await page.goBack()
    await expect(sheet).toHaveCount(0)
    await page.goForward()
    await expect(sheet.getByLabel('API key')).toHaveValue('')
    expect(await transition()).toBe('0s')
    await page.keyboard.press('Escape')
    await expect(page.locator('#settings-trigger')).toBeFocused()
    await expect(page.getByLabel('Part name')).toHaveValue('Untouched draft')
  })

  test(`${label}: a new pointer click reverses the Settings exit without retaining its secret`, async ({
    page,
  }) => {
    const trigger = page.locator('#settings-trigger')
    const bounds = (await trigger.boundingBox())!
    await trigger.click()
    const sheet = page.locator('.sheet')
    const key = sheet.getByLabel('API key')
    await key.fill('discard-on-exit')
    const original = await sheet.elementHandle()
    await expect(sheet).not.toHaveAttribute('data-starting-style', '')
    await expect(sheet).toHaveCSS('opacity', '1')
    // Hold the real CSS exit at its midpoint, without Playwright's stability wait.
    await sheet.evaluate(async (node) => {
      await Promise.allSettled(node.getAnimations().map((a) => a.finished))
      // Observe the style change synchronously with layout, before transitionrun
      // can be delayed behind other painting or a child control's transitions.
      const exit = new MutationObserver(() => {
        if (!node.hasAttribute('data-ending-style')) return
        exit.disconnect()
        getComputedStyle(node).opacity.valueOf()
        for (const animation of node.getAnimations()) {
          animation.pause()
          animation.currentTime = Number(animation.effect!.getTiming().duration) / 2
        }
      })
      exit.observe(node, { attributes: true, attributeFilter: ['data-ending-style'] })
    })
    const click = () => page.mouse.click(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
    await click()
    await expect(page).not.toHaveURL(/#\/settings/)
    await expect(sheet).toHaveAttribute('data-ending-style', '')
    await expect
      .poll(() =>
        sheet.evaluate((node) =>
          node
            .getAnimations()
            .some(
              (animation) =>
                animation.playState === 'paused' &&
                animation.currentTime === Number(animation.effect!.getTiming().duration) / 2,
            ),
        ),
      )
      .toBe(true)
    await expect(key).toHaveValue('')
    await click()
    await expect(page).toHaveURL(/#\/settings\/providers/)
    await expect(sheet).toHaveCount(1)
    expect(await sheet.evaluate((node, before) => node === before, original)).toBe(true)
    await expect(key).toHaveValue('')
    await expect(sheet).toHaveCSS('opacity', '1')
    await page.keyboard.press('Escape')
    await expect(trigger).toBeFocused()
  })
  test(`${label} production: direct project and settings URLs, refresh, back and forward`, async ({
    page,
  }) => {
    const first = await save(page, 'Tray', native)
    await page.getByRole('link', { name: 'New part' }).click()
    const second = await save(page, 'Plate', native)
    await page.goto(first)
    await page.reload()
    await expect(page.getByLabel('Part name')).toHaveValue('Tray')
    await page.getByLabel('Part name').fill('Tray draft')
    await page.getByRole('link', { name: 'Plate' }).click()
    await expect(page).toHaveURL(second)
    await expect(page.getByLabel('Part name')).toHaveValue('Plate')
    await page.goBack()
    await expect(page.getByLabel('Part name')).toHaveValue('Tray draft')
    await page.goForward()
    await expect(page.getByLabel('Part name')).toHaveValue('Plate')
    await page.goto(`${new URL(first).origin}/#/settings/providers`)
    await page.reload()
    await expect(page.getByRole('dialog').getByLabel('API key')).toBeVisible()
  })
  test(`${label} simulated active turn stays with its originating project`, async ({ page }) => {
    const first = await save(page, 'One', native)
    await page.getByRole('link', { name: 'New part' }).click()
    await save(page, 'Two', native)
    // Replace just the entry module in this test. No mocks, flags or AI prompts in distribution assets.
    const result = await bundle({
      configFile: false,
      mode: native ? 'native' : 'web',
      plugins: [react(), licenseData()],
      logLevel: 'error',
      build: { write: false, rolldownOptions: { input: 'tests/chat.ts' } },
    })
    const firstBundle = Array.isArray(result) ? result[0] : result
    if (!('output' in firstBundle)) throw new Error('Expected static bundle')
    const module = firstBundle.output.find((chunk) => chunk.type === 'chunk' && chunk.isEntry)
    if (!module || module.type !== 'chunk') throw new Error('Test composition missing')
    await page.route('**/assets/index-*.js', (route) =>
      route.fulfill({ contentType: 'text/javascript', body: module.code }),
    )
    const calls: unknown[] = []
    const waiting = Promise.withResolvers<void>()
    await page.route('**/simulated-turn', async (route) => {
      calls.push(route.request().postDataJSON())
      await waiting.promise
      await route.fulfill({ body: 'Reply to One' })
    })
    await page.goto(first)
    // Avoid serving the production entry from the offline cache instead of the fixture.
    if (!native)
      await page.evaluate(async () => {
        for (const registration of (await navigator.serviceWorker?.getRegistrations()) ?? [])
          await registration.unregister()
      })
    await page.reload()
    await page.getByLabel('Message').fill('Build One')
    await page.getByRole('button', { name: 'Send' }).click()
    await expect.poll(() => calls.length).toBe(1)
    await page.getByRole('link', { name: 'Two' }).click()
    await expect(page.getByLabel('Part name')).toHaveValue('Two')
    waiting.resolve()
    await expect(page.getByLabel('Chat')).not.toContainText('Build One')
    await page.goBack()
    await expect(page.getByLabel('Chat')).toContainText('Reply to One')
    await page.goForward()
    await expect(page.getByLabel('Part name')).toHaveValue('Two')
    await expect(page.getByLabel('Chat')).not.toContainText('Reply to One')
    expect(calls).toEqual([{ project: first.split('/').pop(), prompt: 'Build One' }])
  })
}

local('a late build cannot dismiss a reopened editor or steal focus', async ({ page }) => {
  const requested = Promise.withResolvers<void>()
  const release = Promise.withResolvers<void>()
  await page.route('**/api/v1/build', async (route) => {
    requested.resolve()
    await release.promise
    await route.continue()
  })
  const edit = () => page.getByRole('button', { name: 'Edit script' }).click()
  await edit()
  await page.getByRole('button', { name: 'Build', exact: true }).click()
  await requested.promise
  await page.keyboard.press('Escape')
  await edit()
  const script = page.getByRole('textbox', { name: 'Script' })
  await script.focus()
  release.resolve()
  await expect(page.getByRole('button', { name: 'Build', exact: true })).toBeEnabled()
  await expect(script).toBeFocused()
})

local('leaving a pending save does not navigate away from a different part', async ({ page }) => {
  const first = await save(page, 'One', true)
  await page.getByRole('link', { name: 'New part' }).click()
  await page.getByLabel('Part name').fill('Two')
  await build(page)
  const requested = Promise.withResolvers<void>()
  const release = Promise.withResolvers<void>()
  await page.route('**/api/v1/projects', async (route) => {
    if (route.request().method() === 'POST') {
      requested.resolve()
      await release.promise
    }
    await route.continue()
  })
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await requested.promise
  await page.getByRole('link', { name: 'One' }).click()
  await expect(page).toHaveURL(first)
  release.resolve()
  await expect(page.getByRole('link', { name: 'Two' })).toBeVisible()
  await expect(page).toHaveURL(first)
  await expect(page.getByLabel('Part name')).toHaveValue('One')
})

web('a stale edit cannot overwrite another tab’s save', async ({ page, context }) => {
  const url = await save(page, 'One', false)
  await page.getByLabel('Part name').fill('Unsaved')
  const other = await context.newPage()
  await other.goto(url)
  await other.getByLabel('Part name').fill('Updated')
  await other.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(other.getByRole('button', { name: 'Save', exact: true })).toHaveCount(0)
  await expect(other.getByRole('link', { name: 'Updated' })).toBeVisible()
  await page.getByRole('button', { name: 'Save', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('Part changed in another tab')
  // Unequal sidebars put the viewer center away from the window center.
  const viewer = page.getByRole('region', { name: '3D model' })
  const alert = page.getByRole('alert')
  const checkCenter = async () => {
    const bounds = (await viewer.boundingBox())!
    const notice = (await alert.boundingBox())!
    expect(Math.abs(notice.x + notice.width / 2 - (bounds.x + bounds.width / 2))).toBeLessThan(1)
    expect(notice.width).toBeLessThan(bounds.width)
  }
  await checkCenter()
  await page.setViewportSize({ width: 390, height: 844 })
  await expect(viewer).toHaveCSS('width', '390px')
  await checkCenter()
  await expect(page.getByLabel('Part name')).toHaveValue('Unsaved')
  await other.reload()
  await expect(other.getByLabel('Part name')).toHaveValue('Updated')
})
