import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwind from '@tailwindcss/vite'
import { tanstackRouter } from '@tanstack/router-plugin/vite'

export default defineConfig(({ mode }) => ({
  base: './',
  plugins: [
    tanstackRouter({ target: 'react' }),
    react(),
    tailwind(),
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
