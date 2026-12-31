import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { licenseEntries } from '../../Web/license-data.ts'

const root = resolve(import.meta.dirname, '../..')
const read = path => readFileSync(join(root, path), 'utf8')
const save = (name, text) => writeFileSync(join(process.argv[2], name), text)
const [app, notice, ...entries] = licenseEntries()
save('LICENSE.txt', app.text)
save('NOTICE.txt', notice.text)
save('Web-and-assets.txt', entries.map(({ name, version, license, text }) =>
  `${name} ${version ?? ''} (${license})\n\n${text}`).join('\n\n'))

const { pins } = JSON.parse(read('Package.resolved'))
const notices = pins.map(({ identity, state, location }) => {
  if (!/^[\w.-]+$/.test(identity)) throw new Error('Unexpected package identity')
  const dir = `.build/checkouts/${identity}`
  const files = readdirSync(join(root, dir), { recursive: true, withFileTypes: true })
    .filter(file => file.isFile() && /^(licen[cs]e|notice|copying)([.-]|$)/i.test(file.name))
    .map(file => join(file.parentPath, file.name)).sort()
  if (!files.some(file => /[\\/]licen[cs]e(\.|$)/i.test(file))) throw new Error(`Missing license: ${identity}`)
  return [identity, state.version, location, ...files.map(file => readFileSync(file, 'utf8'))].join('\n')
})
save('Swift-packages.txt', notices.join('\n\n'))
