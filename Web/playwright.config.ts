import { defineConfig } from '@playwright/test'
export default defineConfig({
  testDir: 'tests',
  workers: 2,
  timeout: 45000,
  use: { channel: process.env.PANGRUPA_BROWSER, viewport: { width: 1440, height: 900 } },
  expect: { timeout: 8000 },
})
