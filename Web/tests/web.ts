import { test as base, expect } from '@playwright/test'
import { preview } from 'vite'

// No local server or credentials are involved in static-entry tests.
export const web = base.extend({
  page: async ({ page }, use) => {
    if (process.env.PANGRUPA_WEB_URL) {
      await page.goto(process.env.PANGRUPA_WEB_URL)
      await expect(page.getByLabel('Part name')).toBeVisible()
      return use(page)
    }
    const server = await preview({
      configFile: false,
      build: { outDir: process.env.PANGRUPA_WEB_DIST ?? 'dist/web' },
      preview: { port: 0, host: '127.0.0.1' },
    })
    try {
      await page.goto(server.resolvedUrls!.local[0])
      await expect(page.getByLabel('Part name')).toBeVisible()
      await use(page)
    } finally {
      await server.close()
    }
  },
})
