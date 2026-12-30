// @vitest-environment jsdom
import { afterEach, expect, it, vi } from 'vitest'
import { cleanup, render, screen, fireEvent, waitFor } from '@testing-library/react'
import { defaults } from './runtime'
import { webRuntime } from './runtime/web'

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})
it('switches destination, clears a typed key and leaves only the selected provider in the saved form', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { ProviderForm } = await import('./Settings')
  const runtime = webRuntime()
  const save = vi.spyOn(runtime.settings, 'save')
  const initial = { ...defaults('openai'), hasKey: true }
  render(<ProviderForm initial={initial} runtime={runtime} refresh={() => {}} close={() => {}} />)
  fireEvent.input(screen.getByLabelText('API key'), { target: { value: 'test-never-forward' } })
  fireEvent.click(screen.getByRole('button', { name: 'Anthropic' }))
  expect(screen.getByRole('button', { name: 'Anthropic' }).getAttribute('aria-pressed')).toBe(
    'true',
  )
  expect((screen.getByLabelText('API key') as HTMLInputElement).value).toBe('')
  fireEvent.click(screen.getByRole('button', { name: 'Save' }))
  await waitFor(() => expect(save).toHaveBeenCalledWith(defaults('anthropic'), '', undefined))
})

it('does not submit stale saved thinking overrides hidden for a non-reasoning model', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { ProviderForm } = await import('./Settings')
  const runtime = webRuntime()
  const save = vi.spyOn(runtime.settings, 'save')
  const initial = { ...defaults('openai'), hasKey: false, thinking: 'on', effort: 'high' } as const
  render(<ProviderForm initial={initial} runtime={runtime} refresh={() => {}} close={() => {}} />)
  expect(screen.queryByLabelText('Thinking')).toBeNull()
  expect(screen.queryByLabelText('Effort')).toBeNull()
  fireEvent.click(screen.getByRole('button', { name: 'Save' }))
  await waitFor(() => expect(save).toHaveBeenCalledWith(defaults('openai'), '', undefined))
})
it('routes completed saves separately from immediate Cancel actions', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { ProviderForm } = await import('./Settings')
  const runtime = webRuntime()
  const pending = Promise.withResolvers<void>()
  const save = vi.spyOn(runtime.settings, 'save').mockReturnValue(pending.promise)
  const close = vi.fn()
  const saved = vi.fn()
  const initial = { ...defaults('openai'), hasKey: false }
  render(
    <ProviderForm
      initial={initial}
      runtime={runtime}
      refresh={() => {}}
      close={close}
      onSaved={saved}
    />,
  )
  fireEvent.click(screen.getByRole('button', { name: 'Save' }))
  await waitFor(() => expect(save).toHaveBeenCalledOnce())
  expect(saved).not.toHaveBeenCalled()
  pending.resolve()
  await waitFor(() => expect(saved).toHaveBeenCalledOnce())
  expect(close).not.toHaveBeenCalled()
})

it('clears a replacement before a slow Local save, even if secure storage fails', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { ProviderForm } = await import('./Settings')
  const pending = Promise.withResolvers<void>()
  const save = vi.fn(() => pending.promise)
  const initial = { ...defaults('openai'), hasKey: false, secureAvailable: true }
  const runtime = {
    ...webRuntime(),
    credentials: { session: 'Server memory' },
    settings: { read: async () => initial, migrate: async () => {}, save, select: vi.fn() },
  }
  const close = vi.fn()
  render(<ProviderForm initial={initial} runtime={runtime} refresh={() => {}} close={close} />)
  const field = screen.getByLabelText('API key') as HTMLInputElement
  fireEvent.input(field, { target: { value: 'ephemeral' } })
  fireEvent.click(screen.getByRole('switch', { name: 'Remember key securely' }))
  fireEvent.click(screen.getByRole('button', { name: 'Save' }))
  await waitFor(() =>
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({ remember: true }),
      'ephemeral',
      undefined,
    ),
  )
  expect(field.value).toBe('')
  pending.reject(new Error('Storage unavailable'))
  expect((await screen.findByRole('alert')).textContent).toBe('Storage unavailable')
  expect(field.value).toBe('')
  expect(close).not.toHaveBeenCalled()
})

it('sends a new Local destination only on explicit actions and keeps the key from fetch to save', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { ProviderForm } = await import('./Settings')
  const runtime = webRuntime()
  runtime.settings.migrate = vi.fn()
  const initial = { ...defaults('openai'), hasKey: true }
  const save = vi.spyOn(runtime.settings, 'save').mockResolvedValue(undefined)
  const models = vi.spyOn(runtime.ai, 'models').mockResolvedValue([])
  render(<ProviderForm initial={initial} runtime={runtime} refresh={() => {}} close={() => {}} />)
  const endpoint = screen.getByLabelText('Endpoint URL')
  const key = screen.getByLabelText<HTMLInputElement>('API key')
  const fetch = screen.getByRole<HTMLButtonElement>('button', { name: 'Fetch models' })
  fireEvent.input(key, { target: { value: 'not-for-new-destination' } })
  fireEvent.input(endpoint, { target: { value: 'http://example.org' } })
  expect(key.value).toBe('')
  expect(fetch.disabled).toBe(true)
  expect(screen.getByRole('alert').textContent).toContain('HTTPS')
  const baseURL = 'https://api.example.org/v1'
  fireEvent.input(endpoint, { target: { value: baseURL } })
  fireEvent.input(key, { target: { value: 'new-key' } })
  expect(models).not.toHaveBeenCalled()
  expect(save).not.toHaveBeenCalled()
  expect(fetch.disabled).toBe(false)
  fireEvent.click(fetch)
  const config = expect.objectContaining({ baseURL, confirmDestination: true })
  await waitFor(() =>
    expect(models).toHaveBeenCalledWith(config, 'new-key', expect.any(AbortSignal)),
  )
  expect(key.value).toBe('new-key')
  fireEvent.click(screen.getByRole('button', { name: 'Save' }))
  await waitFor(() => expect(save).toHaveBeenCalledWith(config, 'new-key', undefined))
  expect(key.value).toBe('')
})
