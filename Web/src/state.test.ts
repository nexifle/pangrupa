// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from 'vitest'

const originalLocalStorage = Object.getOwnPropertyDescriptor(window, 'localStorage')

beforeEach(() => {
  vi.resetModules()
  localStorage.clear()
})

afterEach(() => {
  if (originalLocalStorage) Object.defineProperty(window, 'localStorage', originalLocalStorage)
  localStorage.clear()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

function stubSystemTheme(dark: boolean) {
  vi.stubGlobal('matchMedia', () => ({ matches: dark }))
}

it('persists switching from dark to light across reloads', async () => {
  stubSystemTheme(true)
  const first = await import('./state')
  expect(first.panels.state.dark).toBe(true)

  first.panel({ dark: false })
  expect(first.panels.state.dark).toBe(false)
  expect(localStorage.getItem(first.themeKey)).toBe('light')

  vi.resetModules()
  const reloaded = await import('./state')
  expect(reloaded.panels.state.dark).toBe(false)
})

it('persists switching from light to dark across reloads', async () => {
  stubSystemTheme(false)
  const first = await import('./state')
  expect(first.panels.state.dark).toBe(false)

  first.panel({ dark: true })
  expect(first.panels.state.dark).toBe(true)
  expect(localStorage.getItem(first.themeKey)).toBe('dark')

  vi.resetModules()
  const reloaded = await import('./state')
  expect(reloaded.panels.state.dark).toBe(true)
})

it('falls back to system preference when storage is empty or invalid', async () => {
  for (const matches of [true, false]) {
    vi.resetModules()
    localStorage.clear()
    stubSystemTheme(matches)
    const empty = await import('./state')
    expect(empty.panels.state.dark).toBe(matches)

    vi.resetModules()
    localStorage.setItem(empty.themeKey, 'sepia')
    const invalid = await import('./state')
    expect(invalid.panels.state.dark).toBe(matches)
  }
})

it('does not write to localStorage on initial load or non-theme panel updates', async () => {
  stubSystemTheme(true)
  const { panels, panel } = await import('./state')
  expect(panels.state.dark).toBe(true)
  expect(localStorage.length).toBe(0)

  panel({ parts: false })
  expect(panels.state.parts).toBe(false)
  expect(localStorage.length).toBe(0)
})

it('resiliently handles blocked localStorage getter and throwing setItem', async () => {
  stubSystemTheme(true)
  Object.defineProperty(window, 'localStorage', {
    configurable: true,
    get() {
      throw new DOMException('Blocked', 'SecurityError')
    },
  })
  const blocked = await import('./state')
  expect(blocked.panels.state.dark).toBe(true)
  expect(() => blocked.panel({ dark: false })).not.toThrow()
  expect(blocked.panels.state.dark).toBe(false)
  expect(() =>
    window.dispatchEvent(new StorageEvent('storage', { key: blocked.themeKey })),
  ).not.toThrow()

  if (originalLocalStorage) Object.defineProperty(window, 'localStorage', originalLocalStorage)
  vi.resetModules()
  vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
    throw new DOMException('Quota exceeded', 'QuotaExceededError')
  })
  const readOnly = await import('./state')
  expect(readOnly.panels.state.dark).toBe(true)
  expect(() => readOnly.panel({ dark: false })).not.toThrow()
  expect(readOnly.panels.state.dark).toBe(false)
})

it('syncs theme across tabs on storage events', async () => {
  stubSystemTheme(true)
  const { panels, themeKey } = await import('./state')
  expect(panels.state.dark).toBe(true)

  localStorage.setItem(themeKey, 'light')
  window.dispatchEvent(
    new StorageEvent('storage', { key: themeKey, newValue: 'light', storageArea: localStorage }),
  )
  expect(panels.state.dark).toBe(false)

  localStorage.clear()
  window.dispatchEvent(new StorageEvent('storage', { key: null, storageArea: localStorage }))
  expect(panels.state.dark).toBe(true)
})
