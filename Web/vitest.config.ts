import { defineConfig } from 'vitest/config'
import { licenseData } from './license-data.ts'
export default defineConfig({
  plugins: [licenseData()],
  test: { include: ['src/**/*.test.{ts,tsx}'] },
})
