import { test as local, expect, selectOption, stubAgentCatalog } from './fixtures'
import { web } from './web'

for (const [label, test] of [
  ['Local', local],
  ['Web', web],
] as const) {
  test(`${label}: Settings from the composer, reasoning defaults and model limits`, async ({
    page,
  }) => {
    if (label === 'Local') await stubAgentCatalog(page)
    await page.getByRole('button', { name: 'Choose model and reasoning' }).click()
    if (label === 'Local') await page.getByRole('button', { name: 'Provider settings' }).click()
    const sheet = page.getByRole('dialog', { name: 'Settings' })
    const model = sheet.getByLabel('Model', { exact: true })
    const effort = sheet.getByRole('combobox', { name: 'Effort' })
    const thinking = sheet.getByRole('combobox', { name: 'Thinking' })
    await expect(thinking).toHaveCount(0)
    await model.fill('o3')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveText('Default')
    await thinking.click()
    await expect(page.getByRole('option')).toHaveText(['Default', 'On'])
    await page.keyboard.press('Escape')
    await expect(thinking).toBeFocused()
    await effort.click()
    await expect(page.getByRole('option')).toHaveText(['Default', 'Low', 'Medium', 'High'])
    await page.keyboard.press('Escape')
    await expect(effort).toBeFocused()
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    await model.fill('gpt-5.2')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(effort).toHaveText('Default')
    await selectOption(effort, 'Extra high')
    await selectOption(thinking, 'Off')
    await expect(effort).toHaveText('Default')
    await expect(effort).toBeDisabled()
    await selectOption(thinking, 'On')
    await expect(effort).toBeEnabled()
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    await model.fill('gpt-4.1')
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(thinking).toHaveCount(0)
    await expect(effort).toHaveCount(0)
  })
}

local(
  'agy offers only discovered variant levels and leaves Orchestrator alone',
  async ({ page }) => {
    const models = [
      { id: 'gemini-4-neon-high', name: 'Gemini Neon (High)' },
      { id: 'gemini-4-neon-xhigh', name: 'Gemini Neon (Extra high)' },
      { id: 'orchestrator', name: 'Orchestrator' },
    ]
    await page.route('**/api/v1/provider', (route) =>
      route.fulfill({
        json: {
          provider: 'acp',
          baseURL: '',
          model: '',
          visionModel: '',
          hasKey: false,
          acpAgentID: 'agy',
          acpModelID: models[0].id,
          profiles: [
            { id: 'agy', name: 'Local agy', agy: true, model: models[0].id },
            { id: 'other', name: 'Generic agent', agy: false, model: '' },
          ],
        },
      }),
    )
    await page.route('**/api/v1/provider/models', (route) => route.fulfill({ json: { models } }))
    await page.locator('#settings-trigger').click()
    const sheet = page.getByRole('dialog')
    const effort = sheet.getByRole('combobox', { name: 'Effort' })
    await sheet.getByRole('button', { name: 'Fetch models' }).click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await effort.click()
    await expect(page.getByRole('option')).toHaveText(['Default · High', 'High', 'Extra high'])
    await page.getByRole('option', { name: 'Extra high' }).click()
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    const choose = sheet.getByRole('combobox', { name: 'Choose agent model' })
    await expect(choose).toHaveText(models[1].name)
    await choose.click()
    await page.getByRole('option', { name: /Orchestrator/ }).click()
    await page.getByRole('tab', { name: 'Processing', exact: true }).click()
    await expect(effort).toHaveCount(0)
    await page.getByRole('tab', { name: 'Provider', exact: true }).click()
    await selectOption(sheet.getByRole('combobox', { name: 'Agent profile' }), 'Generic agent')
    await expect(sheet).toContainText('Support is checked when you send.')
  },
)
