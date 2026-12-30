import { test as local, expect } from './fixtures'
import { web } from './web'

for (const [label, test] of [
  ['Local', local],
  ['Web', web],
] as const) {
  test(`${label}: unconfigured composer opens Settings, reasoning defaults and model limits`, async ({
    page,
  }) => {
    await page.getByRole('button', { name: 'Choose model and reasoning' }).click()
    const sheet = page.getByRole('dialog')
    const model = sheet.getByLabel('Model', { exact: true })
    const effort = sheet.getByRole('combobox', { name: 'Effort' })
    const thinking = sheet.getByRole('combobox', { name: 'Thinking' })
    await expect(thinking).toHaveCount(0)
    await model.fill('o3')
    await expect(thinking).toHaveValue('default')
    await expect(thinking.locator('option[value=off]')).toHaveCount(0)
    await expect(effort.locator('option[value=xhigh]')).toHaveCount(0)
    await model.fill('gpt-5.2')
    await expect(effort).toHaveValue('default')
    await effort.selectOption('xhigh')
    await thinking.selectOption('off')
    await expect(effort).toHaveValue('default')
    await expect(effort).toBeDisabled()
    await thinking.selectOption('on')
    await expect(effort).toBeEnabled()
    await model.fill('gpt-4.1')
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
    await expect(effort.locator('option')).toHaveText(['Default · High', 'High', 'Extra high'])
    await effort.selectOption('xhigh')
    const choose = sheet.getByRole('combobox', { name: 'Choose agent model' })
    await expect(choose).toHaveText(models[1].name)
    await choose.click()
    await page.getByRole('option', { name: /Orchestrator/ }).click()
    await expect(effort).toHaveCount(0)
    await sheet.getByLabel('Agent profile').selectOption('other')
    await expect(sheet).toContainText('Support is checked when you send.')
  },
)
