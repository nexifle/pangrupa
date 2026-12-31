import assert from 'node:assert/strict'
import { randomBytes } from 'node:crypto'
import { get } from 'node:http'

// Use an HTTP upgrade rather than a browser WebSocket: the stalled client
// must not answer a Close frame while the package check waits for Quit.
export async function checkWebSocket(page) {
  const endpoint = new URL('/api/v1/events', page.url())
  const cookies = await page.context().cookies(endpoint.href)
  const session = cookies.find(cookie => cookie.name === `pangrupa_${endpoint.port}`)
  assert(session, 'Missing Local session cookie')
  const cookie = `${session.name}=${session.value}`

  function connect(origin, credentials) {
    return new Promise((resolve, reject) => {
      const request = get(endpoint, {
        agent: false,
        headers: {
          Connection: 'Upgrade', Upgrade: 'websocket', Origin: origin,
          'Sec-WebSocket-Version': '13', 'Sec-WebSocket-Key': randomBytes(16).toString('base64'),
          ...(credentials ? { Cookie: credentials } : {}),
        },
      })
      request.setTimeout(3000, () => request.destroy(new Error('Local WebSocket handshake stalled')))
      request.once('error', reject)
      request.once('response', response => {
        response.resume()
        resolve({ status: response.statusCode })
      })
      request.once('upgrade', (response, socket) => {
        socket.setTimeout(0)
        socket.on('error', error => { if (error.code !== 'ECONNRESET') throw error })
        socket.pause()
        resolve({ status: response.statusCode, socket })
      })
    })
  }

  for (const [origin, credentials] of [[endpoint.origin, null], ['https://invalid.example', cookie]]) {
    const rejected = await connect(origin, credentials)
    rejected.socket?.destroy()
    assert.equal(rejected.status, 400)
  }
  const accepted = await connect(endpoint.origin, cookie)
  assert.equal(accepted.status, 101)
  return accepted.socket
}
