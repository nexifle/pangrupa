import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import type { Plugin } from 'vite'

const digest = (data: string | Uint8Array) => createHash('sha256').update(data)

// Inventory only the emitted app, not public/, source maps, or leftover files.
export function offlineAssets(): Plugin {
  return {
    name: 'pangrupa-offline',
    apply: 'build',
    enforce: 'post',
    // Vite rewrites dynamic-import preload lists in its own generateBundle.
    // Hash the final bytes, not the placeholders from an earlier plugin pass.
    generateBundle: {
      order: 'post',
      async handler(_, bundle) {
        const files: Record<string, string> = {}
        for (const name of Object.keys(bundle).sort()) {
          if (name !== 'index.html' && !/^assets\/[\w.-]+\.(js|css|wasm|ttf|woff2)$/.test(name))
            continue
          const file = bundle[name]
          const content = file.type === 'chunk' ? file.code : file.source
          files[name] = `sha256-${digest(content).digest('base64')}`
        }
        if (!files['index.html']) this.error('Offline build requires index.html')
        const worker = await readFile(new URL('./service-worker.js', import.meta.url), 'utf8')
        const body = `const inventory = ${JSON.stringify(files)}\n${worker}`
        this.emitFile({
          type: 'asset',
          fileName: 'sw.js',
          source: `const release = '${digest(body).digest('hex')}'\n${body}`,
        })
      },
    },
  }
}
