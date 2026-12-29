import { useRef, useEffect, useState } from 'react'
import { Switch } from '@base-ui/react/switch'
import { Dialog } from '@base-ui/react/dialog'
import { panels } from './state'
import { useForm, useSelector } from '@tanstack/react-form'
import { useNavigate, useRouteContext } from '@tanstack/react-router'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  MultiplicationSignIcon,
  Settings01Icon,
  Globe02Icon,
  Shield01Icon,
  Chat01Icon,
  EyeIcon,
} from '@hugeicons/core-free-icons'
import {
  providers,
  defaults,
  sameDestination,
  endpointValid,
  type Provider,
  type Runtime,
  type Status,
} from './runtime'

export function Settings({ projectId }: { projectId?: string }) {
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const navigate = useNavigate()
  const dark = useSelector(panels, (s) => s.dark)
  const [data, setData] = useState<Status>()
  const [error, setError] = useState('')
  const [version, setVersion] = useState(0)
  function refresh() {
    setVersion((n) => n + 1)
  }
  useEffect(() => {
    let active = true
    runtime.settings.read().then(
      (value) => {
        if (active) setData(value)
      },
      () => setError('Unable to load provider settings.'),
    )
    return () => {
      active = false
    }
  }, [runtime, version])
  async function close() {
    void queryClient.invalidateQueries({ queryKey: ['provider'] })
    await (projectId
      ? navigate({ to: '/projects/$projectId', params: { projectId }, replace: true })
      : navigate({ to: '/', replace: true }))
    document.querySelector<HTMLElement>('#settings-trigger')?.focus()
  }
  return (
    <Dialog.Root
      open
      onOpenChange={(open) => {
        if (!open) void close()
      }}
    >
      <Dialog.Portal className={dark ? 'dark' : ''}>
        <Dialog.Backdrop className="fixed inset-0 z-40 bg-overlay" />
        <Dialog.Popup finalFocus={false} className="sheet h-fit">
          <header className="flex items-center gap-3 border-b border-line px-5 py-4">
            <Icon icon={Settings01Icon} size={19} />
            <Dialog.Title className="grow text-heading font-bold">Settings</Dialog.Title>
            {data && (
              <span className="hidden max-w-80 truncate text-muted-foreground sm:block">
                {providers[data.provider].name} · {data.model}
              </span>
            )}
            <button aria-label="Close settings" onClick={close} className="tool">
              <Icon icon={MultiplicationSignIcon} size={16} />
            </button>
          </header>
          {error && (
            <p className="m-5" role="alert">
              {error}
            </p>
          )}
          {data && (
            <ProviderForm
              key={version}
              initial={data}
              runtime={runtime}
              close={close}
              refresh={refresh}
            />
          )}
        </Dialog.Popup>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

export function ProviderForm({
  runtime,
  initial,
  close,
  refresh,
}: {
  runtime: Runtime
  initial: Status
  close: () => void
  refresh: () => void
}) {
  const vault = runtime.credentials.vault
  const status = vault?.state()
  const locked = status === 'locked'
  const [encrypt, setEncrypt] = useState(status === 'unlocked')
  const [remove, setRemove] = useState(false)
  const [vision, setVision] = useState(Boolean(initial.visionModel))
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [failure, setFailure] = useState(false)
  const apiKey = useRef<HTMLInputElement>(null)
  const password = useRef<HTMLInputElement>(null)
  const form = useForm({
    defaultValues: {
      provider: initial.provider,
      baseURL: initial.baseURL,
      model: initial.model,
      visionModel: initial.visionModel,
    },
    validators: {
      onSubmit: ({ value }) =>
        endpointValid(value.baseURL) && value.model.trim() && (!vision || value.visionModel.trim())
          ? undefined
          : 'Check the API URL and model names.',
    },
    onSubmit: async ({ value }) => {
      await runtime.settings.save(value, secret(), encrypt ? password.current?.value : undefined)
      close()
    },
  })
  const value = useSelector(form.store, (s) => s.values)
  const changed = !sameDestination(initial, value)
  const retained = initial.hasKey && !remove && !changed
  function secret() {
    return apiKey.current?.value.trim() || (retained ? undefined : '')
  }
  function clear() {
    if (apiKey.current) apiKey.current.value = ''
    setRemove(false)
    setMessage('')
  }
  async function run(task: () => Promise<void>) {
    setBusy(true)
    setMessage('')
    setFailure(false)
    try {
      await task()
    } catch (e) {
      setFailure(true)
      setMessage(e instanceof Error ? e.message : 'Operation failed.')
    } finally {
      setBusy(false)
    }
  }
  const notice = message && (
    <p className={`text-sm ${failure ? 'text-danger' : ''}`} role={failure ? 'alert' : 'status'}>
      {message}
    </p>
  )
  if (locked)
    return (
      <form
        className="grid gap-4 p-5"
        onSubmit={(e) => {
          e.preventDefault()
          void run(async () => {
            await vault!.unlock(password.current!.value)
            refresh()
          })
        }}
      >
        <label>
          Encrypted settings password
          <input
            ref={password}
            type="password"
            autoComplete="off"
            className="field mt-2"
            required
          />
        </label>
        {notice}
        <div className="flex items-center justify-end gap-4">
          <button
            disabled={busy}
            type="button"
            onClick={() => {
              if (confirm('Delete the encrypted settings and API key?'))
                void run(async () => {
                  vault!.remove()
                  refresh()
                })
            }}
          >
            Delete saved settings
          </button>
          <button disabled={busy} className="primary">
            Unlock
          </button>
        </div>
      </form>
    )
  return (
    <form
      autoComplete="off"
      onSubmit={(e) => {
        e.preventDefault()
        void run(async () => {
          await form.handleSubmit()
          if (!form.state.isValid) throw new Error('Check the API URL and model names.')
        })
      }}
    >
      <fieldset disabled={busy} className="grid gap-8 px-5 py-3 sm:grid-cols-2 sm:min-h-134">
        <div className="flex min-w-0 flex-col gap-2">
          <h2 className="label">Provider</h2>
          <div className="flex rounded-lg bg-track p-1">
            {(Object.keys(providers) as Provider[]).map((p) => (
              <button
                key={p}
                aria-pressed={value.provider === p}
                type="button"
                className="min-h-compact flex-1 rounded-md text-ui font-bold aria-pressed:bg-card aria-pressed:shadow-xs"
                onClick={() => {
                  if (p !== value.provider) {
                    clear()
                    const next = defaults(p)
                    form.setFieldValue('provider', p)
                    form.setFieldValue('baseURL', next.baseURL)
                    form.setFieldValue('model', next.model)
                    form.setFieldValue('visionModel', '')
                    setVision(false)
                  }
                }}
              >
                {providers[p].name}
              </button>
            ))}
          </div>
          <div className="tile grid gap-2">
            <form.Field name="baseURL">
              {(f) => (
                <label className="font-semibold">
                  <Icon icon={Globe02Icon} size={15} className="mr-2 inline" />
                  Endpoint URL
                  <input
                    type="url"
                    required
                    className="field mt-1.5"
                    value={f.state.value}
                    onChange={(e) => {
                      clear()
                      f.handleChange(e.target.value)
                    }}
                  />
                </label>
              )}
            </form.Field>
            <p className="-mt-1 text-ui text-muted-foreground">
              Use HTTPS or a loopback URL with API version.
            </p>
            <label className="font-semibold">
              <Icon icon={Shield01Icon} size={15} className="mr-2 inline" />
              API key
              <input
                ref={apiKey}
                type="password"
                autoComplete="new-password"
                placeholder={retained ? 'Enter a replacement key' : 'Enter API key'}
                className="field mt-1.5"
                onInput={() => {
                  setRemove(false)
                  setMessage('')
                }}
              />
            </label>
            <div className="-mt-1 flex justify-between gap-2 text-ui text-muted-foreground">
              <span>
                {retained
                  ? 'Key set · value hidden'
                  : initial.hasKey
                    ? 'Existing key will be removed on save.'
                    : 'No key saved'}
              </span>
              {initial.hasKey && !changed && (
                <button
                  type="button"
                  className="font-semibold text-ink"
                  onClick={() => {
                    clear()
                    setRemove(!remove)
                  }}
                >
                  {remove ? 'Undo' : 'Remove key'}
                </button>
              )}
            </div>
            <form.Field name="model">
              {(f) => (
                <label className="font-semibold">
                  <Icon icon={Chat01Icon} size={15} className="mr-2 inline" />
                  Model
                  <input
                    required
                    className="field mt-1.5"
                    value={f.state.value}
                    onChange={(e) => f.handleChange(e.target.value)}
                  />
                </label>
              )}
            </form.Field>
          </div>
          <div className="tile grid gap-3">
            <label className="flex items-center justify-between font-semibold">
              <span>
                <Icon icon={EyeIcon} size={15} className="mr-2 inline" />
                Separate vision model
              </span>
              <Switch.Root
                aria-label="Separate vision model"
                className="switch"
                checked={vision}
                disabled={busy}
                onCheckedChange={(checked) => {
                  setVision(checked)
                  if (!checked) form.setFieldValue('visionModel', '')
                }}
              >
                <Switch.Thumb className="switch-thumb" />
              </Switch.Root>
            </label>
            {vision ? (
              <form.Field name="visionModel">
                {(f) => (
                  <input
                    aria-label="Vision model"
                    className="field"
                    required
                    placeholder="Vision model"
                    value={f.state.value}
                    onChange={(e) => f.handleChange(e.target.value)}
                  />
                )}
              </form.Field>
            ) : (
              <p className="-mt-1 text-ui text-muted-foreground">Images use the text model.</p>
            )}
          </div>
        </div>
        <div className="flex min-w-0 flex-col gap-3">
          <h2 className="label">Storage</h2>
          <div className="tile grid gap-2">
            <strong>{encrypt ? 'Encrypted in this browser' : 'Session only'}</strong>
            <p className="text-ui text-muted-foreground">
              {encrypt
                ? 'Settings and key are stored in localStorage. Scripts on this site can read them while unlocked.'
                : runtime.credentials.session + '.'}
            </p>
          </div>
          {vault &&
            (status === 'unavailable' ? (
              <p>Encrypted storage unavailable.</p>
            ) : (
              <label className="flex justify-between font-semibold">
                Remember with password
                <Switch.Root
                  aria-label="Remember with password"
                  className="switch"
                  checked={encrypt}
                  disabled={busy}
                  onCheckedChange={setEncrypt}
                >
                  <Switch.Thumb className="switch-thumb" />
                </Switch.Root>
              </label>
            ))}
          {encrypt && (
            <label>
              Encryption password
              <input
                ref={password}
                className="field mt-1.5"
                type="password"
                autoComplete="new-password"
                minLength={12}
                required
                placeholder="At least 12 characters"
              />
            </label>
          )}
          {!encrypt && status === 'unlocked' && <p>Saving removes the encrypted copy.</p>}
          <h2 className="label mt-3 border-t border-line pt-4">Connection</h2>
          <p className="text-ui leading-5 text-muted-foreground">
            Testing requests the model list from this endpoint using the API key. It sends no chats,
            scripts or images.
          </p>
          <button
            type="button"
            disabled={!endpointValid(value.baseURL)}
            className="action self-start"
            onClick={() =>
              void run(async () => {
                await runtime.ai.test(value, secret())
                setMessage('Connected to provider.')
              })
            }
          >
            Test connection
          </button>
          {notice}
        </div>
      </fieldset>
      <footer className="flex items-center justify-end gap-5 border-t border-line px-5 py-3 font-semibold">
        <button type="button" onClick={close}>
          Cancel
        </button>
        <button disabled={busy} className="primary min-h-compact">
          Save
        </button>
      </footer>
    </form>
  )
}
