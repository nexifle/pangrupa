import { once } from 'node:events'
import { createServer, type RequestListener } from 'node:http'
import type { AddressInfo } from 'node:net'

export async function provider(handle: RequestListener, run: (endpoint: string) => Promise<void>) {
  const server = createServer((req, res) => {
    if (!req.url?.startsWith('/blocked/')) {
      res.setHeader('Access-Control-Allow-Origin', '*')
      res.setHeader(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, x-api-key, anthropic-version, anthropic-dangerous-direct-browser-access',
      )
    }
    if (req.method === 'OPTIONS') return res.end()
    handle(req, res)
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    await run(`http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`)
  } finally {
    server.close()
    server.closeAllConnections()
  }
}
