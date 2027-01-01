export class MissingItem extends Error {}

export type Point3 = [number, number, number]
export interface Model {
  modelId: string
  min: Point3
  max: Point3
  volume: number
  builtAt: number
  buildDurationMS: number
  guides?: import('../viewport/guides').Guide[]
  printability: {
    isWatertight: boolean
    components: number
    overhangFraction: number
    overhangAreaMM2: number
    baseContactAreaMM2: number
    restsOnBuildPlate: boolean
  }
  triangleCount: number
  parts: { id: string; name: string; firstTriangle: number; triangleCount: number }[]
}
export interface CADService {
  interruptible?: boolean
  build(script: string, jobId: string, signal?: AbortSignal): Promise<Model>
  mesh(modelId: string, signal?: AbortSignal): Promise<ArrayBuffer>
  raster(modelId: string, request: object, signal?: AbortSignal): Promise<Blob>
  events?(
    listener: (event: { jobId: string; state: 'running' | 'completed' | 'failed' }) => void,
  ): () => void
}
export interface Project {
  schemaVersion: 1
  id: string
  name: string
  script: string
  updatedAt: number
}
export type Draft = Pick<Project, 'name' | 'script'> & Partial<Pick<Project, 'id' | 'updatedAt'>>
export interface Attachment {
  name: string
  mime: string
  data: string
}
export interface Message {
  role: 'assistant' | 'user'
  text: string
  attachments?: Attachment[]
  buildMs?: number
  repaired?: boolean
  error?: string
  errorDetail?: string
}
export interface Turn {
  projectId: string
  jobId: string
  message: string
  attachments?: Attachment[]
}
export interface Direction {
  id: string
  message: string
}
export interface Job extends Turn {
  directions?: Direction[]
  /** Unix milliseconds at job admission, unchanged by steering. */
  startedAtMs?: number
  sequence: number
  state: 'running' | 'completed' | 'failed' | 'cancelled'
  reply: string
  /** Public provider summary for this live snapshot only. Never part of a message or archive. */
  thinkingSummary?: string
  error?: string
  phase?: string
  recorded?: boolean
}
export interface History {
  messages: Message[]
  references?: Attachment[]
  job?: Job
}
export interface Archive extends Pick<Project, 'name' | 'schemaVersion' | 'script'> {
  messages: Message[]
  references: Attachment[]
}
export interface Jobs {
  start(turn: Turn & { updatedAt: number; providerRevision?: string }): Promise<Job>
  status(jobId: string): Promise<Job>
  steer(jobId: string, direction: Direction): Promise<Job>
  cancel(jobId: string): Promise<Job>
  watch(listener: (job: Job) => void): () => void
}
export interface ProjectService {
  quotaWarning?(): Promise<string | undefined>
  list(): Promise<Project[]>
  read(id: string): Promise<Project>
  save(draft: Draft): Promise<Project>
  delete(targets: Pick<Project, 'id' | 'updatedAt'>[]): Promise<string[]>
  history(id: string): Promise<History>
  export(id: string): Promise<Archive>
  import(archive: Archive): Promise<Project>
}
export type ModelFormat = 'stl' | '3mf' | 'step' | 'glb'
export interface FileService {
  export(modelId: string, format: ModelFormat): Promise<Blob>
}
export const providers = {
  openai: { name: 'OpenAI', baseURL: 'https://api.openai.com/v1', model: 'gpt-4.1' },
  'openai-responses': { name: 'Responses', baseURL: 'https://api.openai.com/v1', model: 'gpt-4.1' },
  anthropic: {
    name: 'Anthropic',
    baseURL: 'https://api.anthropic.com/v1',
    model: 'claude-sonnet-4-6',
  },
}
export type Provider = keyof typeof providers
export const defaultLimits = {
  maxTokens: 32768,
  timeoutSeconds: 600,
  repairMaxRounds: 3,
  turnBudgetSeconds: 900,
  maxSTLMB: 20,
}
export type Limits = typeof defaultLimits
export type Capability = 'supported' | 'unsupported' | 'unknown'
export type VisionCheck = { kind: 'metadata' } | { kind: 'probe'; consent: true }
export interface Reasoning {
  thinking: 'default' | 'on' | 'off'
  effort: 'default' | 'low' | 'medium' | 'high' | 'xhigh' | 'max'
}
export const defaultReasoning: Reasoning = { thinking: 'default', effort: 'default' }
export const limitRows: [keyof Limits, string, number, number][] = [
  ['maxTokens', 'Max tokens', 256, 65536],
  ['timeoutSeconds', 'AI timeout (s)', 1, 1800],
  ['repairMaxRounds', 'Repair rounds', 0, 6],
  ['turnBudgetSeconds', 'Turn budget (s)', 1, 3600],
  ['maxSTLMB', 'STL limit (MiB)', 1, 200],
]
export function validLimits(limits: Limits) {
  return limitRows.every(([key, , min, max]) => {
    const value = limits[key]
    return (
      Number.isFinite(value) &&
      value >= min &&
      value <= max &&
      ((key !== 'maxTokens' && key !== 'repairMaxRounds') || Number.isInteger(value))
    )
  })
}
export interface Configuration extends Partial<Reasoning> {
  provider: Provider | 'acp'
  acpAgentID?: string
  acpModelID?: string
  remember?: boolean
  confirmDestination?: boolean
  baseURL: string
  model: string
  visionModel: string
  limits?: Limits
  revision?: string
  useGPU?: boolean
}
export function defaults(provider: Provider): Configuration {
  const { baseURL, model } = providers[provider]
  return {
    provider,
    baseURL,
    model,
    visionModel: '',
    limits: { ...defaultLimits },
    ...defaultReasoning,
  }
}
export interface Status extends Configuration {
  hasKey: boolean
  /** Browser provider configurations only; never includes keys. */
  drafts?: Configuration[]
  configPath?: string
  dataPath?: string
  /** Opaque session scope; independent of model choice, effort and write revision. */
  discoveryID?: string
  httpProviders?: (Pick<Configuration, 'baseURL' | 'model' | 'visionModel'> & {
    provider: Provider
    discoveryID: string
    hasKey: boolean
  })[]
  profiles?: { id: string; name: string; agy?: boolean; model?: string; discoveryID?: string }[]
  storage?: 'none' | 'secure' | 'session' | 'environment'
  secureAvailable?: boolean
  migrationPending?: boolean
}
export type ModelSelection = Partial<
  Pick<Configuration, 'provider' | 'acpAgentID' | 'model' | 'acpModelID' | 'thinking' | 'effort'>
>
// Undefined keeps an existing key only for the same destination. Empty string removes it.
export interface SettingsService {
  read(): Promise<Status>
  save(config: Configuration, apiKey?: string, password?: string): Promise<void>
  /** Browser: replace all providers. Omit password to retain encryption; null explicitly disables it. */
  saveAll?(
    active: Configuration,
    entries: { config: Configuration; key?: string }[],
    password?: string | null,
    signal?: AbortSignal,
  ): Promise<void>
  select(status: Status, patch: ModelSelection): Promise<Status>
  migrate?(): Promise<void>
}
export interface CredentialService {
  session: string
  vault?: {
    state(): 'unavailable' | 'empty' | 'locked' | 'unlocked'
    onStorageChange(listener: () => void): () => void
    unlock(password: string, signal?: AbortSignal): Promise<void>
    remove(revision?: string, signal?: AbortSignal): Promise<void>
  }
}
export interface ModelOption {
  id: string
  name: string
}
export interface AIService {
  catalog?(group: Status): Promise<ModelOption[]>
  models(config: Configuration, apiKey?: string, signal?: AbortSignal): Promise<ModelOption[]>
  vision(config: Configuration, check: VisionCheck, apiKey?: string): Promise<Capability>
  test(
    config: Configuration,
    apiKey?: string,
  ): Promise<{ models: string[]; vision: 'supported' | 'unsupported' | 'unknown' } | void>
  jobs?: Jobs
}
export interface Runtime {
  /** Projects and CAD work without a network connection. */
  offline?: boolean
  quit?(): Promise<void>
  projects: ProjectService
  storage: string
  cad?: CADService
  files?: FileService
  settings: SettingsService
  credentials: CredentialService
  ai: AIService
}
// Build-time boundary. Vitest exercises both runtimes in the same module graph.
export const native = import.meta.env.MODE === 'native' || import.meta.env.MODE === 'test'
export function endpointValid(value: string) {
  try {
    if (!/^https?:\/\/[^/]/i.test(value) || /[?#@\\\s\p{Cc}]/u.test(value)) return false
    const url = new URL(value)
    const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
    return (
      !url.username &&
      !url.password &&
      !url.hash &&
      !url.search &&
      (url.protocol === 'https:' || (local && url.protocol === 'http:'))
    )
  } catch {
    return false
  }
}
export function sameDestination(a: Configuration, b: Configuration) {
  return a.provider === b.provider && a.baseURL === b.baseURL
}
export function download(blob: Blob, filename: string) {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(blob)
  link.download = filename
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 30000)
}
