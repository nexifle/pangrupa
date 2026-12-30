// With --disable-automatic-resolution SwiftPM checks out every Package.resolved
// entry, even if its product is absent from the manifest. Give Local its own
// workspace and a subset of the same pins, without mutating the desktop lock.
import { copyFileSync, mkdirSync, readFileSync, realpathSync, symlinkSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const workspace = resolve('.build/local-package')
mkdirSync(workspace, { recursive: true })
copyFileSync('Package.swift', join(workspace, 'Package.swift'))
for (const name of ['Sources', 'Plugins', 'Web', 'Tests', 'Contracts', 'examples']) {
  const link = join(workspace, name)
  try {
    symlinkSync(resolve(name), link, 'junction')
  } catch (error) {
    if (error.code !== 'EEXIST' || realpathSync(link) !== realpathSync(name)) throw error
  }
}
// Regenerate this set from `swift package show-dependencies --format json`
// with PANGRUPA_LOCAL_ONLY=1 when changing Local's dependency graph.
const local = new Set(`async-http-client compress-nio hummingbird swift-algorithms swift-asn1
  swift-async-algorithms swift-atomics swift-certificates swift-collections swift-configuration
  swift-crypto swift-distributed-tracing swift-http-structured-headers swift-http-types swift-log
  swift-metrics swift-nio swift-nio-extras swift-nio-http2 swift-nio-ssl swift-nio-transport-services
  swift-numerics swift-service-context swift-service-lifecycle swift-system swift-websocket`.split(/\s+/))
const lock = JSON.parse(readFileSync('Package.resolved', 'utf8'))
lock.pins = lock.pins.filter(({ identity }) => local.has(identity))
if (lock.pins.length !== local.size) throw new Error('Check the Local pin set against Package.resolved')
writeFileSync(join(workspace, 'Package.resolved'), JSON.stringify(lock, null, 2) + '\n')
