import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwind from '@tailwindcss/vite'
import { tanstackRouter } from '@tanstack/router-plugin/vite'
import { offlineAssets } from './offline-assets'
import { licenseData } from './license-data'

export default defineConfig(({ mode }) => ({
  base: './',
  worker: { format: 'es' },
  plugins: [
    tanstackRouter({ target: 'react' }),
    react(),
    tailwind(),
    licenseData(),
    mode === 'web' && offlineAssets(),
    {
      name: 'select-runtime',
      transformIndexHtml: {
        order: 'pre',
        handler(html) {
          return mode === 'native' ? html.replace('main.web.tsx', 'main.local.tsx') : html
        },
      },
    },
  ],
  build: { outDir: mode === 'native' ? 'dist/local' : 'dist/web' },
}))
