// Static entry only. A blocked worker must not prevent online CAD use.
async function register() {
  if (!import.meta.env.PROD || !isSecureContext || !('serviceWorker' in navigator)) return
  const workers = navigator.serviceWorker
  try {
    await workers.register('./sw.js', { updateViaCache: 'none' })
    if (!workers.controller)
      await new Promise<void>((resolve) => {
        workers.addEventListener('controllerchange', () => resolve(), { once: true })
      })
  } catch {
    // Offline storage is optional, e.g. private browsing.
  }
}

export const offlineReady = Promise.race([
  register(),
  new Promise<void>((resolve) => setTimeout(resolve, 5000)),
])
