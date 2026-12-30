import type { Locator, Page } from '@playwright/test'
import { join } from 'node:path'
import { build, expect, test, disableAccelerators } from './fixtures'
import { web } from './web'

const draft = 'Add a bevel to the top edge'
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true })
const width = (element: Locator) =>
  element.evaluate((node) => Math.round(node.getBoundingClientRect().width))
const near = async (element: Locator, goal: number) =>
  expect.poll(async () => Math.abs((await width(element)) - goal)).toBeLessThanOrEqual(1)

function layout(page: Page) {
  return {
    left: page.getByRole('separator', { name: 'Resize sidebar' }),
    right: page.getByRole('separator', { name: 'Resize inspector' }),
    sidebar: page.getByLabel('Chat', { exact: true }),
    inspector: page.getByRole('complementary', { name: 'Inspector' }),
    message: page.getByLabel('Message', { exact: true }),
    canvas: page.getByLabel('Model viewport', { exact: true }),
  }
}

async function drag(target: Locator, dx: number, activeShot?: string) {
  const { mouse } = target.page()
  const box = (await target.boundingBox())!
  const x = box.x + box.width / 2
  const y = box.y + box.height / 2
  await mouse.move(x, y)
  await mouse.down()
  try {
    await mouse.move(x + dx, y, { steps: 12 })
    if (activeShot) {
      await expect(target).toHaveAttribute('data-separator', 'active')
      await capture(target.page(), activeShot)
    }
  } finally {
    await mouse.up()
  }
}

async function ready(page: Page) {
  const { canvas } = layout(page)
  await expect
    .poll(() =>
      canvas.evaluate((node: HTMLCanvasElement) => {
        const { width, height } = node
        return (
          Math.abs(width - node.clientWidth) <= 1 &&
          width >= 479 &&
          node.getContext('2d')!.getImageData(width >> 1, height >> 1, 1, 1).data[3] === 255
        )
      }),
    )
    .toBe(true)
}

async function capture(page: Page, name: string) {
  await ready(page)
  if (!process.env.PANGRUPA_SHOTS) return
  await page.screenshot({
    path: join(process.env.PANGRUPA_SHOTS, `panels-${name}.png`),
    animations: 'disabled',
  })
}

test.describe('Local', () => {
  test.beforeEach(async ({ page }) => {
    await page.evaluate(disableAccelerators)
    await build(page)
    await ready(page)
    await layout(page).message.fill(draft)
  })

  test('both dividers: drag limits, accessible keyboard resize and double-click defaults', async ({
    page,
  }) => {
    const { left, right, sidebar, inspector, canvas, message } = layout(page)
    await near(sidebar, 331)
    await near(inspector, 280)
    for (const divider of [left, right]) {
      await expect(divider).toHaveAttribute('aria-orientation', 'vertical')
      await expect(divider).toHaveAttribute('tabindex', '0')
      await expect(divider).toHaveAttribute('aria-valuenow', /\d/)
      await expect(divider).toHaveAttribute('aria-controls', /\S/)
    }
    await drag(left, 250)
    await near(sidebar, 480)
    await drag(right, -240)
    await near(inspector, 420)
    await near(canvas, 540)
    await capture(page, 'maximum')
    await drag(left, -210)
    await drag(right, 200)
    await near(sidebar, 320)
    await near(inspector, 280)
    await near(canvas, 840)
    await capture(page, 'minimum')
    for (const [divider, pane, key, min] of [
      [left, sidebar, 'ArrowRight', 320],
      [right, inspector, 'ArrowLeft', 280],
    ] as const) {
      await divider.focus()
      const before = await divider.getAttribute('aria-valuenow')
      await page.keyboard.press(key)
      await expect(divider).toBeFocused()
      await expect.poll(() => width(pane)).toBeGreaterThan(min)
      await expect(divider).not.toHaveAttribute('aria-valuenow', before!)
      await divider.dblclick()
    }
    await near(sidebar, 331)
    await near(inspector, 280)
    await expect(message).toHaveValue(draft)
    await ready(page)
  })

  test('resized panes remember their preferred widths and draft across toggles', async ({
    page,
  }) => {
    const { left, right, sidebar, inspector, message } = layout(page)
    await drag(left, 65, 'active-sidebar-light')
    await button(page, 'Toggle theme').click()
    await drag(right, -50, 'active-inspector-dark')
    await near(sidebar, 396)
    await near(inspector, 330)
    await button(page, 'Hide inspector').click()
    await expect(right).toHaveCount(0)
    await button(page, 'Show inspector').click()
    await near(inspector, 330)
    await button(page, 'Hide parts').click()
    await button(page, 'Toggle conversation').click()
    await expect(left).toHaveCount(0)
    await button(page, 'Show parts').click()
    await button(page, 'Toggle conversation').click()
    await near(sidebar, 396)
    await expect(message).toHaveValue(draft)
  })

  test('resized panes preserve draft and camera across narrow replacements and breakpoints', async ({
    page,
  }) => {
    const { left, right, sidebar, inspector, canvas, message } = layout(page)
    const toggleTheme = async (dark: boolean) => {
      const frame = page.waitForResponse(
        (r) => r.url().endsWith('/raster') && r.ok() && r.request().postDataJSON().dark === dark,
      )
      await button(page, 'Toggle theme').click()
      await (await frame).finished()
    }
    const azimuths: number[] = []
    page.on('request', (req) => {
      if (req.url().endsWith('/raster')) azimuths.push(req.postDataJSON().azimuthDegrees)
    })
    await drag(left, 65)
    await drag(right, -50)
    await near(sidebar, 396)
    await near(inspector, 330)
    await ready(page)
    const settled = page.waitForResponse((r) => {
      if (!r.url().endsWith('/raster') || !r.ok()) return false
      const frame = r.request().postDataJSON()
      return frame.azimuthDegrees < -58 && frame.height > 480
    })
    await drag(canvas, 44)
    await (await settled).finished()
    const orbit = azimuths.at(-1)
    await message.click()
    await page.keyboard.press('End')
    await page.keyboard.type(' only')
    await capture(page, 'wide-light')
    await toggleTheme(true)
    await capture(page, 'wide-dark')
    for (const target of [1100, 1099, 820]) {
      await page.setViewportSize({ width: target, height: 760 })
      await expect(right).toHaveCount(target >= 1100 ? 1 : 0)
      await expect(left).toBeVisible()
      await expect(message).toHaveValue(draft + ' only')
      await capture(page, `${target}-dark`)
      if (target === 820) {
        await drag(left, 120)
        await near(sidebar, 340)
        await near(canvas, 480)
        await toggleTheme(false)
        await capture(page, '820-light')
        await button(page, 'Show inspector').click()
        await expect(left).toHaveCount(0)
        await expect(message).toHaveCount(0)
        await expect(right).toBeVisible()
        await drag(right, -150)
        await near(inspector, 340)
        await capture(page, '820-inspector-light')
        await toggleTheme(true)
        await capture(page, '820-inspector-dark')
        await page.keyboard.press('Escape')
        await expect(message).toHaveValue(draft + ' only')
      }
    }
    await page.setViewportSize({ width: 819, height: 760 })
    await expect(left).toHaveCount(0)
    await expect(right).toHaveCount(0)
    await page.setViewportSize({ width: 1440, height: 900 })
    await expect(left).toBeVisible()
    await expect(right).toBeVisible()
    await expect(message).toHaveValue(draft + ' only')
    await ready(page)
    expect(azimuths.at(-1)).toBe(orbit)
    await button(page, 'Fit model').click()
    await expect.poll(() => azimuths.at(-1)).toBe(-58)
  })
})

web(
  'Web: resized panels restore preferred sizes and hand off focus when handles disappear',
  async ({ page }) => {
    const { left, right, sidebar, inspector } = layout(page)
    await drag(left, 65)
    await drag(right, -50)
    await near(sidebar, 396)
    await near(inspector, 330)
    await right.focus()
    await page.setViewportSize({ width: 1099, height: 760 })
    await expect(button(page, 'Show inspector')).toBeFocused()
    await page.setViewportSize({ width: 820, height: 760 })
    await left.focus()
    await page.setViewportSize({ width: 819, height: 760 })
    await expect(button(page, 'Close sidebar')).toBeFocused()
    await page.setViewportSize({ width: 1440, height: 900 })
    await near(sidebar, 396)
    await near(inspector, 330)
  },
)
