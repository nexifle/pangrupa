// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from 'vitest'

const originalLocalStorage = Object.getOwnPropertyDescriptor(window, 'localStorage')

beforeEach(() => {
  vi.resetModules()
  localStorage.clear()
  document.documentElement.style.removeProperty('--glass-strength')
})

afterEach(() => {
  if (originalLocalStorage) Object.defineProperty(window, 'localStorage', originalLocalStorage)
  localStorage.clear()
  document.documentElement.style.removeProperty('--glass-strength')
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

it('defaults glass strength to 33 and syncs --glass-strength without writing localStorage', async () => {
  stubSystemTheme(false)
  const { panels, defaultGlass, glassLabel } = await import('./state')
  expect(panels.state.glass).toBe(defaultGlass)
  expect(defaultGlass).toBe(33)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.33')
  expect(localStorage.length).toBe(0)
  expect(glassLabel(0)).toBe('Clear')
  expect(glassLabel(33)).toBe('Balanced')
  expect(glassLabel(67)).toBe('Frosted')
  expect(glassLabel(100)).toBe('Tinted')
})

it('persists and clamps glass strength across reloads', async () => {
  stubSystemTheme(false)
  const first = await import('./state')

  first.panel({ glass: 0 })
  expect(first.panels.state.glass).toBe(0)
  expect(localStorage.getItem(first.glassKey)).toBe('0')
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.00')

  vi.resetModules()
  const reloadedClear = await import('./state')
  expect(reloadedClear.panels.state.glass).toBe(0)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.00')

  reloadedClear.panel({ glass: 150 })
  expect(reloadedClear.panels.state.glass).toBe(100)
  expect(localStorage.getItem(reloadedClear.glassKey)).toBe('100')
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('1.00')

  reloadedClear.panel({ glass: -12 })
  expect(reloadedClear.panels.state.glass).toBe(0)
  expect(localStorage.getItem(reloadedClear.glassKey)).toBe('0')

  reloadedClear.panel({ glass: 72.6 })
  expect(reloadedClear.panels.state.glass).toBe(73)
  expect(localStorage.getItem(reloadedClear.glassKey)).toBe('73')
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.73')
})

it('falls back to defaultGlass for empty or invalid stored values', async () => {
  stubSystemTheme(false)
  for (const invalid of ['', '   ', 'abc', '-5', '150', 'NaN']) {
    vi.resetModules()
    localStorage.clear()
    localStorage.setItem('pangrupa.glass.v1', invalid)
    const mod = await import('./state')
    expect(mod.panels.state.glass).toBe(mod.defaultGlass)
    expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.33')
  }
})

it('syncs glass strength across tabs on storage events', async () => {
  stubSystemTheme(false)
  const { panels, glassKey, defaultGlass } = await import('./state')
  expect(panels.state.glass).toBe(defaultGlass)

  localStorage.setItem(glassKey, '85')
  window.dispatchEvent(
    new StorageEvent('storage', { key: glassKey, newValue: '85', storageArea: localStorage }),
  )
  expect(panels.state.glass).toBe(85)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.85')

  localStorage.clear()
  window.dispatchEvent(new StorageEvent('storage', { key: null, storageArea: localStorage }))
  expect(panels.state.glass).toBe(defaultGlass)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.33')
})

it('resiliently handles blocked localStorage and throwing setItem for glass updates', async () => {
  stubSystemTheme(false)
  Object.defineProperty(window, 'localStorage', {
    configurable: true,
    get() {
      throw new DOMException('Blocked', 'SecurityError')
    },
  })
  const blocked = await import('./state')
  expect(blocked.panels.state.glass).toBe(blocked.defaultGlass)
  expect(() => blocked.panel({ glass: 80 })).not.toThrow()
  expect(blocked.panels.state.glass).toBe(80)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.80')
  expect(() =>
    window.dispatchEvent(new StorageEvent('storage', { key: blocked.glassKey })),
  ).not.toThrow()

  if (originalLocalStorage) Object.defineProperty(window, 'localStorage', originalLocalStorage)
  vi.resetModules()
  vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
    throw new DOMException('Quota exceeded', 'QuotaExceededError')
  })
  const readOnly = await import('./state')
  expect(() => readOnly.panel({ glass: 15 })).not.toThrow()
  expect(readOnly.panels.state.glass).toBe(15)
  expect(document.documentElement.style.getPropertyValue('--glass-strength')).toBe('0.15')
})
