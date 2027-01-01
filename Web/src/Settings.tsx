import { useRef, useLayoutEffect, useState } from 'react'
import { flushSync } from 'react-dom'
import { Popover } from '@base-ui/react/popover'
import { Tabs } from '@base-ui/react/tabs'
import { MoreHorizontalIcon, PowerIcon, LicenseIcon } from '@hugeicons/core-free-icons'
import type { QueryClient } from '@tanstack/react-query'
import { catalogKey, catalogTTL, modelGroups, modelQuery } from './runtime/catalog'
import { Switch } from '@base-ui/react/switch'
import { Dialog } from '@base-ui/react/dialog'
import { Select } from './components/ui/select'
import { ConfirmAction } from './components/ui/confirm-action'
import { ScrollArea } from './components/ui/scroll-area'
import { GlassControl } from './GlassControl'
import { panels } from './state'
import { LicenseDialog, useWideSettings } from './LicenseDialog'
import { VaultLock } from './VaultLock'
import { ShutdownSwitch } from './ShutdownSwitch'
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
  ViewIcon,
  ViewOffIcon,
  Chat01Icon,
  EyeIcon,
  Delete02Icon,
  Key01Icon,
  RefreshCcwIcon,
} from '@hugeicons/core-free-icons'
import {
  providers,
  native,
  defaults,
  defaultLimits,
  limitRows,
  type ModelOption,
  type Configuration,
  type ModelSelection,
  defaultReasoning,
  type VisionCheck,
  sameDestination,
  endpointValid,
  type Provider,
  type Runtime,
  type Status,
} from './runtime'

interface ProviderDraft {
  config: Configuration
  vision: boolean
  remove?: boolean
  typed?: boolean
  models?: ModelOption[]
}

function savedDrafts(initial: Status, active = initial.provider) {
  const drafts = new Map<Configuration['provider'], ProviderDraft>()
  for (const config of initial.drafts ?? []) {
    if (config.provider !== active)
      drafts.set(config.provider, {
        config: { ...config, ...normalizeReasoning(config) },
        vision: !!config.visionModel,
      })
  }
  return drafts
}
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
      source instanceof HTMLAnchorElement && source.hasAttribute('data-settings-opener')
        ? source
        : null
    wasOpen.current = true
    setInstant(false)
    const clearSecrets = () => {
      // Base UI keeps the fading form mounted. Never retain a typed secret in it.
      popup.current
        ?.querySelectorAll<HTMLInputElement>('input[type=password], input[data-secret]')
        .forEach((field) => {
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
    // A successful unlock or deletion replaces the focused form, including its trigger.
    if (open && loaded && document.activeElement === document.body)
      popup.current?.focus({ preventScroll: true })
  }, [open, loaded])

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
  const unlocking = !error && runtime.credentials.vault?.state() === 'locked'
  if (stopped)
    return (
      <Dialog.Root open>
        <Dialog.Portal className={dark ? 'dark' : ''}>
          <Dialog.Backdrop className="sheet-backdrop settings-backdrop fixed inset-0 z-40 bg-overlay" />
          <Dialog.Popup className="sheet h-fit w-[min(21.5rem,100vw-1.75rem)] rounded-[20px] px-6 pt-5 pb-7 text-center">
            <ShutdownSwitch />
            <Dialog.Title className="mt-3.5 text-xl leading-tight font-bold tracking-[-0.04em] text-balance max-[375px]:text-lg">
              Pangrupa is shutting down
            </Dialog.Title>
            <Dialog.Description className="mt-2.5 text-ui leading-normal text-balance text-muted-foreground">
              You can close this tab. Launch Pangrupa again to start a new session.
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
          className="sheet-backdrop settings-backdrop fixed inset-0 z-40 bg-overlay"
        />
        <Dialog.Popup
          ref={popup}
          inert={!open}
          data-instant={skipMotion}
          finalFocus={false}
          className={`sheet flex flex-col overflow-clip ${unlocking ? 'vault-sheet h-fit' : 'settings-sheet'}`}
        >
          {unlocking ? (
            <>
              <button
                aria-label="Close settings"
                onClick={close}
                className="tool z-10 shrink-0 self-end text-muted-foreground"
              >
                <Icon icon={MultiplicationSignIcon} size={16} />
              </button>
              {!data && <Dialog.Title className="sr-only">Unlock settings</Dialog.Title>}
            </>
          ) : (
            <>
              <Dialog.Title className="sr-only">Settings</Dialog.Title>
              {(!data || error) && (
                <header className="flex items-center gap-2 border-b border-line px-5 py-3">
                  <Icon icon={Settings01Icon} size={21} />
                  <span className="mr-auto text-lg font-bold">Settings</span>
                  <button className="tool" aria-label="Close settings" onClick={close}>
                    <Icon icon={MultiplicationSignIcon} size={16} />
                  </button>
                </header>
              )}
            </>
          )}
          {error ? (
            <p className="m-5" role="alert">
              Unable to load provider settings.
            </p>
          ) : data ? (
            <ProviderForm
              initial={data}
              session={loaded.signal}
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
          ) : unlocking ? (
            <div aria-busy="true" inert className="h-98" />
          ) : (
            <div aria-busy="true" inert className="flex-1" />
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
  session,
  close,
  onSaved = close,
  refresh,
  onQuit,
}: {
  runtime: Runtime
  queryClient?: QueryClient
  initial: Status
  session?: AbortSignal
  close: () => void
  onSaved?: () => void
  refresh: () => void
  onQuit?: () => void
}) {
  const vault = runtime.credentials.vault
  const [tab, setTab] = useState('Provider')
  const options = useRef<HTMLButtonElement>(null)
  const quitButton = useRef<HTMLButtonElement>(null)
  const [confirmQuit, setConfirmQuit] = useState(false)
  const wide = useWideSettings()
  const dark = useSelector(panels, (s) => s.dark)
  const [licenses, setLicenses] = useState(false)
  const [menu, setMenu] = useState(false)
  if (wide && menu) setMenu(false)
  const viewport = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    if (viewport.current) viewport.current.scrollTop = 0
  }, [tab])
  const status = vault?.state()
  const locked = status === 'locked'
  const [showPassword, setShowPassword] = useState(false)
  const [encrypt, setEncrypt] = useState(status === 'unlocked')
  // Only inactive tabs live here. Never put their keys in React state, form values or queries.
  const [drafts, setDrafts] = useState(() => savedDrafts(initial))
  const keys = useRef(new Map<Configuration['provider'], string>())
  useLayoutEffect(() => {
    const pending = keys.current
    const purge = () => pending.clear()
    window.addEventListener('pagehide', purge)
    session?.addEventListener('abort', purge)
    return () => {
      window.removeEventListener('pagehide', purge)
      session?.removeEventListener('abort', purge)
      purge()
    }
  }, [session])
  const [remove, setRemove] = useState(false)
  const [vision, setVision] = useState(Boolean(initial.visionModel))
  const [busy, setBusy] = useState(false)
  const [remember, setRemember] = useState(initial.storage === 'secure')
  const [draftModels, setModels] = useState<ModelOption[]>()
  const [typedKey, setTypedKey] = useState(false)
  const discovery = useRef<AbortController | null>(null)
  const [fetching, setFetching] = useState(false)
  useLayoutEffect(() => () => discovery.current?.abort(), [])
  const profiles = native ? (initial.profiles ?? []) : []
  const [agent, setAgent] = useState(native ? initial.acpAgentID || profiles[0]?.id : undefined)
  const profile = native ? profiles.find((p) => p.id === agent) : undefined
  const [agentModel, setAgentModel] = useState(
    native ? (initial.acpModelID ?? profile?.model ?? '') : '',
  )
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
          native && value.provider === 'acp'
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
      const active = configuration()
      if (runtime.settings.saveAll && !localKeys) {
        const entries: { config: Configuration; key?: string }[] = [
          { config: active, key: secret() },
        ]
        for (const [provider, draft] of drafts) {
          const config = { ...draft.config, limits: active.limits, useGPU: active.useGPU }
          const invalid =
            !endpointValid(config.baseURL) ||
            !config.model.trim() ||
            (draft.vision && !config.visionModel.trim())
          const error = invalid
            ? 'Check the API URL and model names.'
            : reasoningError(config, false)
          if (error) {
            setTab('Provider')
            selectProvider(provider as Provider)
            throw new Error(`${providers[provider as Provider].name}: ${error}`)
          }
          entries.push({
            config,
            key:
              keys.current.get(provider) ?? (keyAvailable(provider as Provider) ? undefined : ''),
          })
        }
        const passphrase =
          status === 'unlocked'
            ? encrypt
              ? undefined
              : null
            : encrypt
              ? password.current?.value
              : undefined
        if (encrypt && status !== 'unlocked' && !passphrase)
          throw new Error('Enter an encryption password.')
        await runtime.settings.saveAll(active, entries, passphrase, session)
        if (session?.aborted) return
      } else {
        const key = secret()
        if (localKeys && apiKey.current) {
          apiKey.current.value = ''
          setTypedKey(false)
        }
        await runtime.settings.save(active, key, undefined)
      }
      onSaved()
    },
  })
  const value = useSelector(form.store, (s) => s.values)
  const previous = initial.drafts?.find((item) => item.provider === value.provider) ?? initial
  const hasKey =
    value.provider === initial.provider
      ? initial.hasKey
      : !localKeys &&
        !!initial.httpProviders?.some((item) => item.provider === value.provider && item.hasKey)
  const changed = !sameDestination(previous, value)
  function keyAvailable(provider: Provider) {
    if (value.provider === provider) return typedKey || retained
    const draft = drafts.get(provider)
    if (draft?.typed) return true
    return (
      !draft?.remove &&
      initial.httpProviders?.some(
        (item) =>
          item.provider === provider &&
          item.hasKey &&
          (!draft || sameDestination(item, draft.config)),
      )
    )
  }
  const acp = native && value.provider === 'acp'
  function updateReasoning(patch: ModelSelection) {
    setMessage('')
    if (patch.thinking !== undefined) form.setFieldValue('thinking', patch.thinking)
    if (patch.effort !== undefined) form.setFieldValue('effort', patch.effort)
    if (native && patch.acpModelID !== undefined) setAgentModel(patch.acpModelID)
  }
  function configuration() {
    if (native && acp)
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
      ...(value.useGPU ? {} : { useGPU: false }),
      revision: initial.revision,
    }
  }
  const retained = hasKey && !remove && !changed
  const saved = modelGroups(initial).find((group) =>
    native && acp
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
  // Restore only after the destination's input has mounted (ACP has no API key).
  useLayoutEffect(() => {
    const key = keys.current.get(value.provider)
    if (key && apiKey.current) apiKey.current.value = key
    keys.current.delete(value.provider)
  }, [value.provider])
  function selectProvider(provider: Configuration['provider']) {
    if (provider === value.provider) return
    const next = drafts.get(provider)
    const inactive = new Map(drafts)
    if (!acp) {
      inactive.set(value.provider, {
        config: configuration(),
        vision,
        remove,
        typed: typedKey,
        models: draftModels,
      })
      const key = apiKey.current?.value.trim()
      if (key) keys.current.set(value.provider, key)
      else keys.current.delete(value.provider)
    }
    inactive.delete(provider)
    setDrafts(inactive)
    clear()
    if (native && provider === 'acp') {
      updateReasoning(defaultReasoning)
      form.setFieldValue('provider', 'acp')
      form.setFieldValue('baseURL', '')
      form.setFieldValue('model', '')
      form.setFieldValue('visionModel', '')
      setVision(false)
      return
    }
    const config = next?.config ?? defaults(provider as Provider)
    form.setFieldValue('provider', provider)
    form.setFieldValue('baseURL', config.baseURL)
    form.setFieldValue('model', config.model)
    form.setFieldValue('visionModel', config.visionModel)
    updateReasoning({
      thinking: config.thinking ?? 'default',
      effort: config.effort ?? 'default',
    })
    setVision(next?.vision ?? false)
    setRemove(!!next?.remove)
    setModels(next?.models)
    setTypedKey(keys.current.has(provider))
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
          native && acp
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
    return (
      <ModelPicker
        models={models}
        value={value[field]}
        onChange={(id) => changeModel(field, id)}
        label={label}
        placeholder={field === 'model' ? 'Enter model ID' : 'Vision model'}
      />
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
      const config = configuration()
      if (check) {
        const result = await runtime.ai.vision(config, check, secret())
        const label = native && acp ? 'Agent' : check.kind === 'probe' ? 'Image test' : 'Metadata'
        const outcome =
          result === 'supported'
            ? 'Image input supported.'
            : result === 'unsupported'
              ? 'Image input not supported.'
              : 'Image support unknown.'
        setMessage(`${label}: ${outcome}`)
      } else {
        const result = await runtime.ai.test(config, secret())
        if (!acp) setModels([...new Set(result?.models ?? [])].map((id) => ({ id, name: id })))
        const handshake = acp && result?.vision === 'supported' ? ' Image input supported.' : ''
        setMessage(`Connected to provider.${handshake}`)
      }
    })
  }
  function reset() {
    clear()
    if (password.current) password.current.value = ''
    keys.current.clear()
    setDrafts(savedDrafts(initial, 'openai'))
    setEncrypt(status === 'unlocked')
    setRemember(initial.storage === 'secure')
    setVision(false)
    form.reset(
      { ...defaults('openai'), ...defaultReasoning, limits: defaultLimits, useGPU: true },
      { keepDefaultValues: true },
    )
  }
  function removeKeys() {
    if (!vault || session?.aborted) return
    void run(async () => {
      await vault.remove(initial.revision, session)
      if (session?.aborted) return
      clear()
      keys.current.clear()
      if (password.current) password.current.value = ''
      queryClient?.removeQueries({ queryKey: catalogKey })
      refresh()
    })
  }
  const notice = message && (
    <p className={`text-sm ${failure ? 'text-danger' : ''}`} role={failure ? 'alert' : 'status'}>
      {message}
    </p>
  )
  if (locked)
    return (
      <form
        className="flex min-h-0 flex-col"
        onSubmit={(e) => {
          e.preventDefault()
          if (busy) return
          void run(async () => {
            const input = password.current!
            const unlocking = vault!.unlock(input.value, session)
            input.value = ''
            setShowPassword(false)
            await unlocking
            refresh()
          })
        }}
      >
        <ScrollArea
          className="flex min-h-0 flex-col"
          viewportClassName="min-h-0"
          contentClassName="px-4 pt-6 pb-5 text-center min-[380px]:px-6"
          insetRail
          aria-label="Settings content"
          role="region"
        >
          <VaultLock />
          <Dialog.Title className="mt-3 text-[22px] font-bold tracking-[-0.035em]">
            Unlock settings
          </Dialog.Title>
          <p className="text-muted-foreground">For this tab only</p>
          <div className="relative mt-5">
            <input
              ref={password}
              data-secret=""
              aria-label="Encrypted settings password"
              placeholder="Password"
              type={showPassword ? 'text' : 'password'}
              autoComplete="off"
              spellCheck={false}
              autoCapitalize="none"
              className="field h-10 rounded-[10px] pr-10 text-sm"
              required
            />
            <button
              type="button"
              className="tool absolute! top-1 right-1 text-muted-foreground"
              aria-label={showPassword ? 'Hide password' : 'Show password'}
              onClick={() => setShowPassword(!showPassword)}
            >
              <Icon icon={showPassword ? ViewOffIcon : ViewIcon} size={18} />
            </button>
          </div>
          <button disabled={busy} className="primary mt-2.5 h-10 w-full rounded-[10px]">
            {busy ? 'Unlocking' : 'Unlock'}
          </button>
          {notice && <div className="mt-3">{notice}</div>}
          <Dialog.Description className="mt-3.5 text-xs leading-relaxed text-balance text-muted-foreground">
            Malicious scripts on this site could read your API key while settings are unlocked.
          </Dialog.Description>
        </ScrollArea>
        <footer className="flex shrink-0 flex-wrap items-center justify-between gap-x-2 border-t border-line px-4 py-2 min-[380px]:px-6">
          <LicenseDialog />
          <ConfirmAction
            label="Delete saved settings"
            confirm="Delete"
            destructive
            disabled={busy}
            icon={Delete02Icon}
            onConfirm={removeKeys}
          >
            This permanently deletes all encrypted provider settings and API keys from this browser.
            Your projects won’t change.
          </ConfirmAction>
        </footer>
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
    : native && acp
      ? 'Managed by agent'
      : environment
        ? 'Environment key'
        : 'Session only'
  function storageHint() {
    if (native && acp) return 'The selected profile handles authentication.'
    if (environment) return 'The server uses its environment key unless you supply a replacement.'
    if (localKeys) {
      if (remember) return 'The system key store keeps your key on this computer.'
      if (!initial.secureAvailable)
        return 'Secure storage is unavailable. The key clears when the server stops.'
      return 'Session only. Your API key is cleared when the server stops.'
    }
    if (status === 'unavailable')
      return 'Encryption is unavailable. Reloading this tab clears all keys.'
    if (encrypt) {
      const action =
        status === 'unlocked'
          ? 'All providers use the same password.'
          : 'One password protects all providers in this browser.'
      return `${action} Malicious scripts on this site could read unlocked keys.`
    }
    if (status === 'unlocked')
      return 'Saving removes the encrypted copy for all providers. Keys stay in this tab only.'
    return 'Tab only. Reloading or closing this tab clears all API keys.'
  }
  const actions = (
    <>
      <button
        type="button"
        ref={wide ? options : undefined}
        className="inline-flex h-8 items-center gap-1.5 rounded-lg px-2 font-semibold hover:bg-selection"
        onClick={() => {
          setMenu(false)
          setLicenses(true)
        }}
      >
        <Icon icon={LicenseIcon} size={16} />
        Licenses
      </button>
      {runtime.quit && (
        <button
          type="button"
          ref={quitButton}
          aria-haspopup="dialog"
          disabled={busy}
          className={wide ? 'tool hover:text-danger' : 'text-danger'}
          aria-label="Quit Pangrupa"
          title="Quit Pangrupa"
          onClick={() => {
            setMenu(false)
            setConfirmQuit(true)
          }}
        >
          <Icon icon={PowerIcon} size={16} />
          {!wide && 'Quit Pangrupa'}
        </button>
      )}
    </>
  )
  return (
    <form
      className="flex min-h-0 flex-1 flex-col"
      autoComplete="off"
      noValidate
      onSubmit={(e) => {
        e.preventDefault()
        if (busy) return
        // Reveal the first invalid field before the browser tries to focus it.
        const invalid = e.currentTarget.querySelector<HTMLInputElement>('input:invalid')
        if (invalid) {
          const panel = invalid.closest<HTMLElement>('[data-section]')?.dataset.section
          if (panel && panel !== tab) flushSync(() => setTab(panel))
          invalid.reportValidity()
          return
        }
        void run(async () => {
          await form.handleSubmit()
          if (!form.state.isValid) throw new Error('Check the API URL and model names.')
        })
      }}
    >
      <header
        data-dialog-open={licenses || confirmQuit || undefined}
        className="flex shrink-0 items-center gap-2 border-b border-line px-3 py-3 sm:px-5"
      >
        <Icon icon={Settings01Icon} size={21} />
        <h1 className="text-lg font-bold tracking-tight">Settings</h1>
        <span className="mr-auto text-xs text-muted-foreground">
          Pangrupa v{import.meta.env.PANGRUPA_VERSION}
        </span>
        <LicenseDialog open={licenses} onOpenChange={setLicenses} finalFocus={options} />
        {runtime.quit && (
          <ConfirmAction
            open={confirmQuit}
            onOpenChange={(next) => {
              if (!busy) setConfirmQuit(next)
            }}
            disabled={busy}
            finalFocus={wide ? quitButton : options}
            label="Quit Pangrupa"
            confirm={busy ? 'Quitting…' : 'Quit'}
            icon={PowerIcon}
            destructive
            onConfirm={() => {
              void run(async () => {
                await runtime.quit!()
                onQuit?.()
              }).finally(() => setConfirmQuit(false))
            }}
          >
            This stops the server for all tabs, cancels active jobs and discards unsaved settings.
          </ConfirmAction>
        )}
        {wide ? (
          actions
        ) : (
          <Popover.Root open={menu} onOpenChange={setMenu}>
            <Popover.Trigger ref={options} className="tool" aria-label="More options">
              <Icon icon={MoreHorizontalIcon} size={19} />
            </Popover.Trigger>
            <Popover.Portal className={dark ? 'dark' : ''}>
              <Popover.Positioner align="end" sideOffset={5} className="z-60">
                <Popover.Popup
                  finalFocus={!licenses && !confirmQuit}
                  className="glass-popup glass-menu text-ui text-popover-foreground grid min-w-40 rounded-xl p-1.5 font-semibold *:flex *:h-8 *:items-center *:gap-2 *:rounded-lg *:px-2 *:hover:bg-selection"
                >
                  {actions}
                </Popover.Popup>
              </Popover.Positioner>
            </Popover.Portal>
          </Popover.Root>
        )}
        <button type="button" className="tool" aria-label="Close settings" onClick={close}>
          <Icon icon={MultiplicationSignIcon} size={16} />
        </button>
      </header>
      <Tabs.Root value={tab} onValueChange={setTab} className="flex min-h-0 flex-1 flex-col">
        <Tabs.List
          aria-label="Settings sections"
          className="mx-3 my-3 flex shrink-0 gap-1 rounded-xl bg-track p-1 sm:mx-5 sm:my-4"
        >
          {['Provider', 'Processing', 'Appearance'].map((name) => (
            <Tabs.Tab
              key={name}
              value={name}
              className="min-h-8 flex-1 rounded-lg text-xs font-semibold text-muted-foreground hover:bg-selection aria-selected:bg-sidebar aria-selected:text-foreground aria-selected:shadow-sm sm:text-ui"
            >
              {name}
            </Tabs.Tab>
          ))}
        </Tabs.List>
        <ScrollArea
          ref={viewport}
          className="flex min-h-0 flex-1 flex-col"
          viewportClassName="min-h-0"
          insetRail
          aria-label="Settings content"
          role="region"
        >
          <fieldset disabled={busy} className="px-3 pb-3 sm:px-5 sm:pb-4">
            <Tabs.Panel keepMounted value="Provider" data-section="Provider">
              <div className="flex min-w-0 flex-col gap-2">
                <div className="flex rounded-lg bg-track p-1">
                  {(Object.keys(providers) as Provider[]).map((p) => (
                    <button
                      key={p}
                      aria-pressed={value.provider === p}
                      aria-description={vault && keyAvailable(p) ? 'API key set' : undefined}
                      type="button"
                      className="relative min-h-compact flex-1 rounded-md text-ui font-bold aria-pressed:bg-accent aria-pressed:text-on-accent"
                      onClick={() => selectProvider(p)}
                    >
                      {providers[p].name}
                      {vault && keyAvailable(p) && (
                        <span
                          aria-hidden
                          className="absolute top-1 right-1 size-1 sm:top-1.5 sm:right-1.5 sm:size-1.5 rounded-full bg-current opacity-70"
                        />
                      )}
                    </button>
                  ))}
                  {native && profiles.length > 0 && (
                    <button
                      type="button"
                      aria-pressed={acp}
                      className="min-h-compact flex-1 rounded-md text-ui font-bold aria-pressed:bg-accent aria-pressed:text-on-accent"
                      onClick={() => selectProvider('acp')}
                    >
                      ACP
                    </button>
                  )}
                </div>
                {native && acp ? (
                  <div className="tile grid gap-3">
                    <Select
                      label="Agent profile"
                      items={profiles.map((profile) => ({
                        value: profile.id,
                        label: profile.name,
                      }))}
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
                            onChange={(id) =>
                              updateReasoning({ ...defaultReasoning, acpModelID: id })
                            }
                            label="Agent model"
                            standalone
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
                      Only agents configured on this computer are available. Tool permissions are
                      denied by default.
                    </p>
                  </div>
                ) : (
                  <>
                    <div className="grid gap-1.5">
                      <div className="flex items-center justify-between gap-2 font-semibold">
                        <label htmlFor="settings-api-key">
                          <Icon icon={Shield01Icon} size={15} className="mr-2 inline" />
                          API key
                        </label>
                        {hasKey && !changed && (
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
                      <input
                        key={value.provider}
                        id="settings-api-key"
                        ref={apiKey}
                        type="password"
                        autoComplete={localKeys ? 'off' : 'new-password'}
                        placeholder={retained ? '••••••••••••' : 'Enter API key'}
                        aria-describedby={
                          hasKey && !typedKey ? 'key-status storage-hint' : 'storage-hint'
                        }
                        className="field"
                        onInput={(event) => {
                          setTypedKey(!!event.currentTarget.value.trim())
                          setRemove(false)
                          discardModels()
                        }}
                      />
                      {hasKey && !typedKey && (
                        <span
                          id="key-status"
                          className={retained ? 'sr-only' : '-mt-1 text-ui text-muted-foreground'}
                        >
                          {retained ? 'Saved key' : 'Existing key will be removed on save.'}
                        </span>
                      )}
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
                        <p className="-mt-1 text-ui text-muted-foreground">
                          Images use the text model.
                        </p>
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
                    {native && acp ? 'Check agent' : 'Check metadata'}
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
                  {native && acp
                    ? 'Check the agent’s image support without sending a prompt.'
                    : 'Connection lists models. Metadata checks image support without sending an image.'}
                </p>
                {vault && (
                  <p className="text-ui text-muted-foreground">
                    Web sends chat, scripts, text references and images directly to your API. Use
                    the Pangrupa app for agents or providers that block browsers.
                  </p>
                )}
                {vault && (
                  <ConfirmAction
                    className="self-start"
                    label="Remove all keys"
                    icon={Key01Icon}
                    destructive
                    disabled={
                      busy ||
                      !(
                        initial.hasKey ||
                        initial.httpProviders?.length ||
                        typedKey ||
                        [...drafts.values()].some((draft) => draft.typed) ||
                        status === 'unlocked'
                      )
                    }
                    onConfirm={removeKeys}
                  >
                    {status === 'unavailable'
                      ? 'This clears all API keys and unsaved settings in this tab. Browser storage is unavailable, so any encrypted copy will remain. Your projects won’t change.'
                      : 'This clears all API keys and unsaved settings in this tab and deletes the encrypted provider settings from this browser. Your projects won’t change.'}
                  </ConfirmAction>
                )}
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
              </div>
            </Tabs.Panel>
            <Tabs.Panel keepMounted value="Processing" data-section="Processing">
              <div className="grid gap-3">
                <Thinking
                  config={native && acp ? { ...value, acpModelID: agentModel } : value}
                  onChange={updateReasoning}
                  disabled={busy}
                  usesVariants={!!profile?.agy && acp}
                  models={models}
                />
                <h2 className="label">Limits</h2>
                <div className="tile grid grid-cols-2 gap-3">
                  {limitRows
                    .filter(([key]) => !vault || key !== 'maxSTLMB')
                    .map(([key, label, min, max]) => (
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
                      : 'Use the Pangrupa app for STL attachments.'}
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
            </Tabs.Panel>
            <Tabs.Panel keepMounted value="Appearance">
              <GlassControl />
            </Tabs.Panel>
          </fieldset>
        </ScrollArea>
      </Tabs.Root>
      {notice && <div className="max-h-16 overflow-auto px-5 pb-2 wrap-anywhere">{notice}</div>}
      <ScrollArea
        className="flex max-h-[38dvh] shrink-0 flex-col border-t border-line"
        viewportClassName="min-h-0"
        insetRail
      >
        <div className="grid gap-2 px-3 py-3 sm:px-5">
          <label className="flex items-center justify-between gap-2 font-semibold">
            <span>
              <Icon
                icon={SquareLock02Icon}
                size={15}
                className={`mr-2 inline ${acp || environment || (localKeys ? remember : encrypt) ? 'text-ink' : 'text-amber-700 dark:text-amber-300'}`}
                aria-hidden
              />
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
          <p id="storage-hint" aria-live="polite" className="pl-[23px] text-xs leading-relaxed">
            {storageHint()}
          </p>
          {encrypt && status !== 'unlocked' && (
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
      </ScrollArea>
      <footer className="flex shrink-0 flex-wrap items-center justify-end gap-1 border-t border-line px-2 py-3 font-semibold sm:gap-2 sm:px-5 *:min-h-8 *:text-xs sm:*:text-ui">
        <ConfirmAction
          label="Reset to defaults"
          confirm="Reset"
          icon={RefreshCcwIcon}
          className="mr-auto text-muted-foreground"
          disabled={busy}
          onConfirm={reset}
        >
          This replaces your unsaved changes with the default settings. Saved settings and keys
          won’t change until you choose Save.
        </ConfirmAction>
        <button
          type="button"
          className="min-w-14 sm:min-w-20 rounded-lg hover:bg-selection"
          onClick={close}
        >
          Cancel
        </button>
        <button
          disabled={busy || (native && acp && !profiles.some((p) => p.id === agent))}
          className="primary min-w-14 sm:min-w-20"
        >
          Save
        </button>
      </footer>
    </form>
  )
}
