import { useRef, useLayoutEffect, useState } from 'react'
import type { QueryClient } from '@tanstack/react-query'
import { catalogKey, catalogTTL, modelGroups, modelQuery } from './runtime/catalog'
import { Switch } from '@base-ui/react/switch'
import { Dialog } from '@base-ui/react/dialog'
import { Select } from './components/ui/select'
import { panels } from './state'
import { ModelPicker } from './ModelPicker'
import { Thinking } from './Thinking'
import { normalizeReasoning, reasoningError } from './runtime/reasoning'
import { useForm, useSelector } from '@tanstack/react-form'
import { useNavigate, useRouteContext } from '@tanstack/react-router'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  MultiplicationSignIcon,
  Settings01Icon,
  Globe02Icon,
  Shield01Icon,
  SquareLock02Icon,
  Chat01Icon,
  EyeIcon,
} from '@hugeicons/core-free-icons'
import {
  providers,
  defaults,
  defaultLimits,
  type Limits,
  type ModelOption,
  type ModelSelection,
  defaultReasoning,
  type VisionCheck,
  sameDestination,
  endpointValid,
  type Provider,
  type Runtime,
  type Status,
} from './runtime'

export function Settings({ open, projectId }: { open: boolean; projectId?: string }) {
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const navigate = useNavigate()
  const dark = useSelector(panels, (s) => s.dark)
  const popup = useRef<HTMLDivElement>(null)
  const trigger = useRef<HTMLElement | null>(null)
  const [instant, setInstant] = useState(false)
  const [version, setVersion] = useState(0)
  const [loaded, setLoaded] = useState<{ data: Status; signal: AbortSignal }>()
  const [error, setError] = useState(false)
  const [stopped, setStopped] = useState(false)
  const wasOpen = useRef(false)
  const data = loaded?.data

  useLayoutEffect(() => {
    if (!open) return
    const source = document.activeElement
    trigger.current =
      source instanceof HTMLAnchorElement && source.hash.startsWith('#/settings/providers')
        ? source
        : null
    wasOpen.current = true
    setInstant(false)
    const clearSecrets = () => {
      // Base UI keeps the fading form mounted. Never retain a typed secret in it.
      popup.current?.querySelectorAll<HTMLInputElement>('input[type=password]').forEach((field) => {
        field.value = ''
      })
    }
    window.addEventListener('pagehide', clearSecrets)
    const unsubscribe = runtime.credentials.vault?.onStorageChange(() => {
      clearSecrets()
      setVersion((n) => n + 1)
    })
    return () => {
      window.removeEventListener('pagehide', clearSecrets)
      unsubscribe?.()
      clearSecrets()
    }
  }, [open, runtime])

  useLayoutEffect(() => {
    if (!open) return
    const read = new AbortController()
    setLoaded(undefined)
    setError(false)
    runtime.settings.read().then(
      (value) => {
        if (!read.signal.aborted) setLoaded({ data: value, signal: read.signal })
      },
      () => {
        if (!read.signal.aborted) setError(true)
      },
    )
    return () => read.abort()
  }, [open, runtime, version])

  useLayoutEffect(() => {
    if (open || !wasOpen.current) return
    wasOpen.current = false
    const focused = document.activeElement
    if (focused !== document.body && !popup.current?.contains(focused)) return
    const origin = trigger.current
    const target =
      origin?.isConnected && origin.getClientRects().length
        ? origin
        : document.querySelector<HTMLElement>('#settings-trigger, #show-parts')
    target?.focus({ preventScroll: true })
  }, [open])

  function close() {
    if (!open) return
    void (projectId
      ? navigate({ to: '/projects/$projectId', params: { projectId }, replace: true })
      : navigate({ to: '/', replace: true }))
  }
  if (stopped)
    return (
      <Dialog.Root open>
        <Dialog.Portal className={dark ? 'dark' : ''}>
          <Dialog.Backdrop className="sheet-backdrop fixed inset-0 z-40 bg-overlay" />
          <Dialog.Popup className="sheet h-fit p-5">
            <Dialog.Title className="text-heading font-bold">
              Pangrupa Local is shutting down
            </Dialog.Title>
            <Dialog.Description className="mt-2">
              You can close this tab. Launch Pangrupa to open a new session.
            </Dialog.Description>
          </Dialog.Popup>
        </Dialog.Portal>
      </Dialog.Root>
    )
  const skipMotion = (!open && instant) || undefined
  return (
    <Dialog.Root
      open={open}
      onOpenChange={(next) => {
        if (!next) close()
      }}
    >
      <Dialog.Portal className={dark ? 'dark' : ''}>
        <Dialog.Backdrop
          data-instant={skipMotion}
          className="sheet-backdrop fixed inset-0 z-40 bg-overlay"
        />
        <Dialog.Popup
          ref={popup}
          inert={!open}
          data-instant={skipMotion}
          finalFocus={false}
          className="sheet h-fit"
        >
          <header className="flex items-center gap-3 border-b border-line px-5 py-4">
            <Icon icon={Settings01Icon} size={19} />
            <Dialog.Title className="grow text-heading font-bold">Settings</Dialog.Title>
            {data && runtime.credentials.vault?.state() !== 'locked' && (
              <span className="hidden max-w-80 truncate text-muted-foreground sm:block">
                {data.provider === 'acp'
                  ? data.profiles?.find((p) => p.id === data.acpAgentID)?.name
                  : `${providers[data.provider].name} · ${data.model}`}
              </span>
            )}
            <button aria-label="Close settings" onClick={close} className="tool">
              <Icon icon={MultiplicationSignIcon} size={16} />
            </button>
          </header>
          {error ? (
            <p className="m-5" role="alert">
              Unable to load provider settings.
            </p>
          ) : data ? (
            <ProviderForm
              initial={data}
              queryClient={queryClient}
              runtime={runtime}
              close={close}
              onQuit={() => setStopped(true)}
              onSaved={() => {
                void queryClient.invalidateQueries({ queryKey: ['provider'] })
                if (loaded.signal.aborted) return
                setInstant(true)
                close()
              }}
              refresh={() => {
                void queryClient.invalidateQueries({ queryKey: ['provider'] })
                if (!loaded.signal.aborted) setVersion((n) => n + 1)
              }}
            />
          ) : runtime.credentials.vault?.state() === 'locked' ? (
            <div aria-busy="true" inert className="grid gap-4 p-5">
              <div className="h-14" />
              <div className="h-9" />
            </div>
          ) : (
            <div aria-busy="true" inert>
              <div className="h-dvh sm:h-auto sm:min-h-155" />
              <div className="border-t border-line py-3">
                <div className="h-compact" />
              </div>
            </div>
          )}
        </Dialog.Popup>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

export function ProviderForm({
  runtime,
  queryClient,
  initial,
  close,
  onSaved = close,
  refresh,
  onQuit,
}: {
  runtime: Runtime
  queryClient?: QueryClient
  initial: Status
  close: () => void
  onSaved?: () => void
  refresh: () => void
  onQuit?: () => void
}) {
  const vault = runtime.credentials.vault
  const status = vault?.state()
  const locked = status === 'locked'
  const [encrypt, setEncrypt] = useState(vault?.remembered() === initial.provider)
  const [remove, setRemove] = useState(false)
  const [vision, setVision] = useState(Boolean(initial.visionModel))
  const [busy, setBusy] = useState(false)
  const [remember, setRemember] = useState(initial.storage === 'secure')
  const [draftModels, setModels] = useState<ModelOption[]>()
  const [typedKey, setTypedKey] = useState(false)
  const discovery = useRef<AbortController | null>(null)
  const [fetching, setFetching] = useState(false)
  useLayoutEffect(() => () => discovery.current?.abort(), [])
  const profiles = initial.profiles ?? []
  const [agent, setAgent] = useState(initial.acpAgentID || profiles[0]?.id)
  const profile = profiles.find((p) => p.id === agent)
  const [agentModel, setAgentModel] = useState(initial.acpModelID ?? profile?.model ?? '')
  const localKeys = Boolean(runtime.settings.migrate)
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
      limits: initial.limits ?? defaultLimits,
      useGPU: initial.useGPU ?? true,
      ...normalizeReasoning(initial),
    },
    validators: {
      onSubmit: ({ value }) =>
        (
          value.provider === 'acp'
            ? profiles.some((p) => p.id === agent)
            : endpointValid(value.baseURL) &&
              value.model.trim() &&
              (!vision || value.visionModel.trim())
        )
          ? undefined
          : 'Check the API URL and model names.',
    },
    onSubmit: async () => {
      const problem = reasoningError(configuration(), acp && !!profile?.agy)
      if (problem) throw new Error(problem)
      discovery.current?.abort()
      setFetching(false)
      await runtime.settings.save(
        configuration(),
        secret(),
        encrypt ? password.current?.value : undefined,
      )
      onSaved()
    },
  })
  const value = useSelector(form.store, (s) => s.values)
  const changed = !sameDestination(initial, value)
  const acp = value.provider === 'acp'
  function updateReasoning(patch: ModelSelection) {
    setMessage('')
    if (patch.thinking !== undefined) form.setFieldValue('thinking', patch.thinking)
    if (patch.effort !== undefined) form.setFieldValue('effort', patch.effort)
    if (patch.acpModelID !== undefined) setAgentModel(patch.acpModelID)
  }
  function configuration() {
    if (acp)
      return {
        ...value,
        acpAgentID: agent,
        acpModelID: profile?.agy ? agentModel : undefined,
        revision: initial.revision,
      }
    if (localKeys)
      return { ...value, remember, confirmDestination: changed, revision: initial.revision }
    const { provider, baseURL, model, visionModel, limits, thinking, effort } = value
    return {
      provider,
      baseURL,
      model,
      visionModel,
      limits,
      thinking,
      effort,
      revision: initial.revision,
    }
  }
  const retained = initial.hasKey && !remove && !changed
  const saved = modelGroups(initial).find((group) =>
    acp
      ? group.provider === 'acp' && group.acpAgentID === agent && profile?.agy
      : retained && !typedKey && sameDestination(group, value),
  )
  const catalog = saved?.discoveryID ? modelQuery(runtime, saved) : undefined
  const cached = catalog && queryClient?.getQueryState(catalog.queryKey)
  const models =
    draftModels ??
    (cached && Date.now() - cached.dataUpdatedAt < catalogTTL ? cached.data : undefined) ??
    []
  function secret() {
    if (acp) return undefined
    const key = apiKey.current?.value.trim()
    // A one-shot input, never part of form state, a query key or mutation variables.
    if (localKeys && apiKey.current) apiKey.current.value = ''
    return key || (retained ? undefined : '')
  }
  function discardModels() {
    discovery.current?.abort()
    discovery.current = null
    setFetching(false)
    setModels(undefined)
    setMessage('')
  }
  function clear() {
    if (apiKey.current) apiKey.current.value = ''
    setTypedKey(false)
    setRemove(false)
    discardModels()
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
  const invalidEndpoint = !acp && !endpointValid(value.baseURL)
  const cannotDiscover = acp ? !profile?.agy : invalidEndpoint
  const testDisabled =
    fetching ||
    (acp
      ? !profile
      : cannotDiscover || !value.model.trim() || (vision && !value.visionModel.trim()))
  async function discover() {
    discardModels()
    const controller = new AbortController()
    discovery.current = controller
    setFetching(true)
    setFailure(false)
    try {
      // Only this explicit action authorizes a request. Don't submit a draft model ID,
      // or retain a typed credential in React state, a cache or query parameters.
      const config = { ...configuration(), model: '', visionModel: '' }
      const key = acp ? undefined : apiKey.current?.value.trim() || (retained ? undefined : '')
      const options =
        catalog && queryClient && key === undefined
          ? await queryClient.fetchQuery({ ...catalog, staleTime: 0 })
          : await runtime.ai.models(config, key, controller.signal)
      if (controller.signal.aborted) return
      setModels(options)
      if (!options.length)
        setMessage(
          acp
            ? 'No models returned. You can use the agent default.'
            : 'No models returned. Enter a model ID manually.',
        )
    } catch (error) {
      if (controller.signal.aborted) return
      setFailure(true)
      setMessage(error instanceof Error ? error.message : 'Unable to fetch models.')
    } finally {
      if (!controller.signal.aborted) setFetching(false)
    }
  }
  const fetchButton = (
    <button
      className="text-action text-ui font-semibold text-ink"
      type="button"
      disabled={cannotDiscover || fetching}
      onClick={() => void discover()}
    >
      {fetching
        ? 'Fetching models'
        : models.length
          ? `Refresh models (${models.length})`
          : 'Fetch models'}
    </button>
  )
  function changeModel(field: 'model' | 'visionModel', id: string) {
    if (value[field].trim() !== id.trim()) updateReasoning(defaultReasoning)
    form.setFieldValue(field, id)
  }
  function modelInput(field: 'model' | 'visionModel') {
    const label = field === 'model' ? 'Model' : 'Vision model'
    const update = (id: string) => changeModel(field, id)
    return (
      <div className="relative">
        <input
          required
          aria-label={label}
          placeholder={field === 'model' ? 'Enter model ID' : 'Vision model'}
          className={`field ${models.length ? 'pr-10' : ''}`}
          value={value[field]}
          onChange={(e) => update(e.target.value)}
        />
        {!!models.length && (
          <ModelPicker
            models={models}
            value={value[field]}
            onChange={update}
            label={`Choose ${label.toLowerCase()}`}
          />
        )}
      </div>
    )
  }
  function test(check?: VisionCheck) {
    const target = value.visionModel.trim() || value.model.trim()
    if (
      check?.kind === 'probe' &&
      !confirm(
        `Send a generated color chart and one question to ${target} at ${value.baseURL}? This request may incur a charge. No project data or personal images are sent.`,
      )
    )
      return
    void run(async () => {
      const reenter =
        apiKey.current?.value.trim() && localKeys ? ' Re-enter the key to save it.' : ''
      const config = configuration()
      if (check) {
        const result = await runtime.ai.vision(config, check, secret())
        const label = acp ? 'Agent' : check.kind === 'probe' ? 'Image test' : 'Metadata'
        const outcome =
          result === 'supported'
            ? 'Image input supported.'
            : result === 'unsupported'
              ? 'Image input not supported.'
              : 'Image support unknown.'
        setMessage(`${label}: ${outcome}${reenter}`)
      } else {
        const result = await runtime.ai.test(config, secret())
        if (!acp) setModels([...new Set(result?.models ?? [])].map((id) => ({ id, name: id })))
        const handshake = acp && result?.vision === 'supported' ? ' Image input supported.' : ''
        setMessage(`Connected to provider.${handshake}${reenter}`)
      }
    })
  }
  function reset() {
    clear()
    setVision(false)
    form.reset(
      { ...defaults('openai'), ...defaultReasoning, limits: defaultLimits, useGPU: true },
      { keepDefaultValues: true },
    )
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
        <label className="font-semibold">
          <Icon icon={SquareLock02Icon} size={15} className="mr-2 inline" aria-hidden />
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
            className="text-action"
            disabled={busy}
            type="button"
            onClick={() => {
              if (confirm('Delete the encrypted settings and API key?'))
                void run(async () => {
                  vault!.remove()
                  queryClient?.removeQueries({ queryKey: catalogKey })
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
  const canRemember = localKeys
    ? !acp && initial.secureAvailable && !initial.migrationPending
    : vault && status !== 'unavailable'
  const environment = initial.storage === 'environment' && !changed && !typedKey
  const storageTitle = canRemember
    ? localKeys
      ? 'Remember key securely'
      : 'Remember with password'
    : acp
      ? 'Managed by agent'
      : environment
        ? 'Environment key'
        : 'Session only'
  function storageHint() {
    if (acp) return 'The selected profile handles authentication.'
    if (environment) return 'The server uses its environment key unless you supply a replacement.'
    if (localKeys) {
      if (remember) return 'The system key store keeps your key on this computer.'
      if (!initial.secureAvailable)
        return 'Secure storage is unavailable. The key clears when the server stops.'
      return 'The key clears when the server stops.'
    }
    if (status === 'unavailable')
      return 'Encryption is unavailable. Reloading this tab clears the key.'
    const remembered = vault?.remembered()
    if (encrypt) {
      const action =
        remembered && value.provider !== remembered
          ? 'Replaces the encrypted provider in this browser.'
          : 'Encrypts this provider in this browser.'
      return `${action} Site scripts can read the key while unlocked.`
    }
    if (remembered === value.provider)
      return 'Saving removes the encrypted copy. Reloading this tab clears the key.'
    return 'Reloading or closing this tab clears the key.'
  }
  return (
    <form
      autoComplete="off"
      onSubmit={(e) => {
        e.preventDefault()
        if (busy) return
        void run(async () => {
          await form.handleSubmit()
          if (!form.state.isValid) throw new Error('Check the API URL and model names.')
        })
      }}
    >
      <fieldset disabled={busy} className="grid gap-5 px-5 py-3 sm:grid-cols-2 sm:min-h-155">
        <div className="flex min-w-0 flex-col gap-2">
          <h2 className="label">Provider</h2>
          <div className="flex rounded-lg bg-track p-1">
            {(Object.keys(providers) as Provider[]).map((p) => (
              <button
                key={p}
                aria-pressed={value.provider === p}
                type="button"
                className="min-h-compact flex-1 rounded-md text-ui font-bold aria-pressed:bg-accent aria-pressed:text-on-accent"
                onClick={() => {
                  if (p !== value.provider) {
                    clear()
                    updateReasoning(defaultReasoning)
                    setEncrypt(vault?.remembered() === p)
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
            {profiles.length > 0 && (
              <button
                type="button"
                aria-pressed={acp}
                className="min-h-compact flex-1 rounded-md text-ui font-bold aria-pressed:bg-accent aria-pressed:text-on-accent"
                onClick={() => {
                  if (acp) return
                  clear()
                  updateReasoning(defaultReasoning)
                  form.setFieldValue('provider', 'acp')
                  form.setFieldValue('baseURL', '')
                  form.setFieldValue('model', '')
                  form.setFieldValue('visionModel', '')
                  setVision(false)
                }}
              >
                ACP
              </button>
            )}
          </div>
          {acp ? (
            <div className="tile grid gap-3">
              <Select
                label="Agent profile"
                items={profiles.map((profile) => ({ value: profile.id, label: profile.name }))}
                value={profile?.id ?? null}
                placeholder="Choose a configured profile"
                disabled={busy || !profiles.length}
                required
                onChange={(id) => {
                  discardModels()
                  setAgent(id)
                  updateReasoning(defaultReasoning)
                  setAgentModel(profiles.find((p) => p.id === id)?.model ?? '')
                }}
              />
              {profile?.agy && (
                <div className="grid min-w-0 gap-1.5">
                  <div className="flex justify-between font-semibold">
                    <span>Agent model</span>
                    {fetchButton}
                  </div>
                  {models.length ? (
                    <ModelPicker
                      models={models}
                      value={agentModel}
                      onChange={(id) => updateReasoning({ ...defaultReasoning, acpModelID: id })}
                      label="Choose agent model"
                      agent
                    />
                  ) : (
                    <span className="wrap-anywhere">{agentModel || 'Agent default'}</span>
                  )}
                  {agentModel && (
                    <button
                      className="text-action justify-self-start font-semibold"
                      type="button"
                      onClick={() => updateReasoning({ ...defaultReasoning, acpModelID: '' })}
                    >
                      Use agent default
                    </button>
                  )}
                </div>
              )}
              <p className="text-muted-foreground">
                Only agents configured on this computer are available. Tool permissions are denied
                by default.
              </p>
            </div>
          ) : (
            <>
              <div className="tile grid gap-2">
                <form.Field name="baseURL">
                  {(f) => (
                    <label className="font-semibold">
                      <Icon icon={Globe02Icon} size={15} className="mr-2 inline" />
                      Endpoint URL
                      <input
                        type="url"
                        required
                        aria-invalid={invalidEndpoint || undefined}
                        aria-describedby="endpoint-hint"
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
                <p
                  id="endpoint-hint"
                  role={invalidEndpoint ? 'alert' : undefined}
                  className={`-mt-1 text-ui ${invalidEndpoint ? 'text-danger' : 'text-muted-foreground'}`}
                >
                  {invalidEndpoint
                    ? 'Enter an HTTPS or loopback URL without credentials, a query or a fragment.'
                    : 'Use HTTPS or a loopback URL with API version.'}
                </p>
                <label className="font-semibold">
                  <Icon icon={Shield01Icon} size={15} className="mr-2 inline" />
                  API key
                  <input
                    ref={apiKey}
                    type="password"
                    autoComplete={localKeys ? 'off' : 'new-password'}
                    placeholder={retained ? 'Enter a replacement key' : 'Enter API key'}
                    className="field mt-1.5"
                    onInput={(event) => {
                      setTypedKey(!!event.currentTarget.value.trim())
                      setRemove(false)
                      discardModels()
                    }}
                  />
                </label>
                <div className="-mt-1 flex justify-between gap-2 text-ui text-muted-foreground">
                  <span>
                    {retained
                      ? 'Key set · value hidden'
                      : initial.hasKey && initial.provider !== value.provider
                        ? 'Previous provider stays available this session.'
                        : initial.hasKey
                          ? 'Existing key will be removed on save.'
                          : 'No key saved'}
                  </span>
                  {initial.hasKey && !changed && (
                    <button
                      type="button"
                      className="text-action font-semibold text-ink"
                      onClick={() => {
                        clear()
                        setRemove(!remove)
                      }}
                    >
                      {remove ? 'Undo' : 'Remove key'}
                    </button>
                  )}
                </div>
                <div className="flex items-center justify-between gap-2 font-semibold">
                  <span>
                    <Icon icon={Chat01Icon} size={15} className="mr-2 inline" />
                    Model
                  </span>
                  {fetchButton}
                </div>
                {modelInput('model')}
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
                      setMessage('')
                      if (!checked) changeModel('visionModel', '')
                    }}
                  >
                    <Switch.Thumb className="switch-thumb" />
                  </Switch.Root>
                </label>
                {vision ? (
                  modelInput('visionModel')
                ) : (
                  <p className="-mt-1 text-ui text-muted-foreground">Images use the text model.</p>
                )}
              </div>
            </>
          )}
          <div className="flex flex-wrap gap-1.5">
            <button
              type="button"
              disabled={testDisabled}
              className="action px-2"
              onClick={() => test()}
            >
              Test connection
            </button>
            <button
              type="button"
              disabled={testDisabled}
              className="action px-2"
              onClick={() => test({ kind: 'metadata' })}
            >
              {acp ? 'Check agent' : 'Check metadata'}
            </button>
            {!acp && (
              <button
                type="button"
                disabled={testDisabled}
                className="action px-2"
                onClick={() => test({ kind: 'probe', consent: true })}
              >
                Test with image
              </button>
            )}
          </div>
          <p className="text-muted-foreground">
            {acp
              ? 'Check the agent’s image support without sending a prompt.'
              : 'Connection lists models. Metadata checks image support without sending an image.'}
          </p>
          {notice}
        </div>
        <div className="flex min-w-0 flex-col gap-2">
          <h2 className="label">Storage</h2>
          <div className="tile grid gap-3">
            <label className="flex items-center justify-between gap-2 font-semibold">
              <span>
                <Icon icon={SquareLock02Icon} size={15} className="mr-2 inline" aria-hidden />
                {storageTitle}
              </span>
              {canRemember && (
                <Switch.Root
                  aria-label={storageTitle}
                  aria-describedby="storage-hint"
                  className="switch shrink-0"
                  checked={localKeys ? remember : encrypt}
                  disabled={busy}
                  onCheckedChange={localKeys ? setRemember : setEncrypt}
                >
                  <Switch.Thumb className="switch-thumb" />
                </Switch.Root>
              )}
            </label>
            <p id="storage-hint" className="-mt-1 text-ui text-muted-foreground">
              {storageHint()}
            </p>
            {encrypt && (
              <label className="font-semibold">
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
          </div>
          {initial.migrationPending && (
            <div className="space-y-2">
              <strong>Older API key found</strong>
              <p className="text-muted-foreground">
                {initial.secureAvailable
                  ? 'Move the key to system storage and remove it from settings.json after verification. This replaces session settings.'
                  : 'Secure storage is unavailable. The original file will not be changed.'}{' '}
                Until then, saves last only for this session.
              </p>
              {initial.secureAvailable && (
                <button
                  className="action"
                  type="button"
                  onClick={() => {
                    if (
                      confirm(
                        'Move the older key into secure storage and remove it from settings.json?',
                      )
                    )
                      void run(async () => {
                        clear()
                        await runtime.settings.migrate!()
                        refresh()
                      })
                  }}
                >
                  Move key securely
                </button>
              )}
            </div>
          )}
          <Thinking
            config={{ ...value, acpModelID: acp ? agentModel : undefined }}
            onChange={updateReasoning}
            disabled={busy}
            agy={!!profile?.agy && acp}
            models={models}
          />
          <h2 className="label">Limits</h2>
          <div className="tile grid grid-cols-2 gap-3">
            {limitRows.map(([key, label, min, max]) => (
              <label key={key} className="font-semibold">
                {label}
                <input
                  type="number"
                  className="field mt-1 [appearance:textfield] tabular-nums [&::-webkit-inner-spin-button]:appearance-none [&::-webkit-outer-spin-button]:appearance-none"
                  min={min}
                  max={max}
                  required
                  step={key === 'maxTokens' || key === 'repairMaxRounds' ? 1 : 'any'}
                  value={Number.isFinite(value.limits[key]) ? value.limits[key] : ''}
                  onChange={(event) =>
                    form.setFieldValue('limits', {
                      ...value.limits,
                      [key]: event.target.valueAsNumber,
                    })
                  }
                />
              </label>
            ))}
            {runtime.cad && (
              <Select
                label="3D renderer"
                disabled={busy}
                items={[
                  { value: 'auto', label: 'Auto · prefer GPU' },
                  { value: 'cpu', label: 'CPU · MeshRaster' },
                ]}
                value={value.useGPU ? 'auto' : 'cpu'}
                onChange={(next) => form.setFieldValue('useGPU', next === 'auto')}
              />
            )}
            <p className="col-span-full text-muted-foreground">
              {localKeys
                ? `Effective STL limit: ${Math.min(value.limits.maxSTLMB || 20, 20)} MiB (Local cap: 20 MiB).`
                : 'Available memory may further limit file size.'}
            </p>
          </div>
          {initial.dataPath && initial.configPath && (
            <dl className="grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 wrap-anywhere text-muted-foreground">
              <dt className="font-semibold">Data</dt>
              <dd>{initial.dataPath}</dd>
              <dt className="font-semibold">Config</dt>
              <dd>{initial.configPath}</dd>
            </dl>
          )}
        </div>
      </fieldset>
      <footer className="flex flex-wrap items-center justify-end gap-4 border-t border-line px-5 py-3 font-semibold">
        {runtime.quit && (
          <button
            type="button"
            className="text-action text-danger"
            onClick={() => {
              if (
                confirm(
                  'Quit Pangrupa Local? This stops the server for all tabs, cancels active jobs and discards unsaved settings.',
                )
              )
                void run(async () => {
                  await runtime.quit!()
                  onQuit?.()
                })
            }}
          >
            Quit
          </button>
        )}
        <button type="button" className="text-action mr-auto" disabled={busy} onClick={reset}>
          Reset to defaults
        </button>
        <button type="button" className="text-action" onClick={close}>
          Cancel
        </button>
        <button
          disabled={busy || (acp && !profiles.some((p) => p.id === agent))}
          className="primary min-h-compact"
        >
          Save
        </button>
      </footer>
    </form>
  )
}

const limitRows: [keyof Limits, string, number, number][] = [
  ['maxTokens', 'Max tokens', 256, 65536],
  ['timeoutSeconds', 'AI timeout (s)', 1, 1800],
  ['repairMaxRounds', 'Repair rounds', 0, 6],
  ['turnBudgetSeconds', 'Turn budget (s)', 1, 3600],
  ['maxSTLMB', 'STL limit (MiB)', 1, 200],
]
