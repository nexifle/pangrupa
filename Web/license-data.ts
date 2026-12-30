import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import type { Plugin } from 'vite'

// Resolve only the fixed credits inputs on the build host, never via the
// browser's filesystem routes. The lazy dialog works from the offline cache.
export function licenseData(): Plugin {
  const id = 'virtual:pangrupa-licenses?raw'
  return {
    name: 'pangrupa-licenses',
    resolveId(source) {
      if (source === id) return '\0' + id
    },
    load(source) {
      if (source !== '\0' + id) return
      const read = (path: string) => {
        const file = join(import.meta.dirname, path)
        this.addWatchFile(file)
        return readFileSync(file, 'utf8')
      }
      const notice = read('../NOTICE')
      const entries = [
        { name: 'Pangrupa', license: 'MIT', text: read('../LICENSE') },
        { name: 'NOTICE', license: 'Attribution', text: notice },
        {
          name: 'Manifold',
          version: notice.match(/^Manifold \(v([^)]+)\)/m)?.[1],
          license: 'Apache-2.0',
          text: read('../Sources/CManifold/manifold/LICENSE'),
        },
        { name: 'Inter', license: 'OFL-1.1', text: read('public/Inter-OFL.txt') },
        { name: 'Hugeicons', license: 'MIT', text: read('public/Hugeicons-LICENSE.txt') },
      ]
      const { packages } = JSON.parse(read('package-lock.json'))
      for (const path of Object.keys(packages)) {
        const { dev, version, license } = packages[path]
        if (!path || dev) continue
        if (
          !path.startsWith('node_modules/') ||
          !path.split('/').every((part) => /^@?[\w-][\w.-]*$/.test(part))
        )
          this.error('Unexpected dependency path in package-lock.json')
        const { name, version: installed } = JSON.parse(read(`${path}/package.json`))
        const text = readdirSync(join(import.meta.dirname, path))
          .filter((file) => /^(licen[cs]e|copying|notice)(?:[.-]|$)/i.test(file))
          .sort()
          .map((file) => read(`${path}/${file}`))
          .join('\n\n')
        if (!text || !license || version !== installed) this.error(`Check license data for ${name}`)
        entries.push({ name, version, license, text })
      }
      return `export default ${JSON.stringify(JSON.stringify(entries))}`
    },
  }
}
