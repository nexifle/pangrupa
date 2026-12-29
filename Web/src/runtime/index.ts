export type Point3 = [number, number, number]
export interface Model {
  modelId: string
  min: Point3
  max: Point3
  volume: number
  triangleCount: number
  parts: { id: string; name: string; firstTriangle: number; triangleCount: number }[]
}
export interface CADService {
  build(script: string, jobId: string): Promise<Model>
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
export interface ProjectService {
  list(): Promise<Project[]>
  read(id: string): Promise<Project>
  save(draft: Draft): Promise<Project>
}
export interface FileService {
  stl(modelId: string): Promise<Blob>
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
export interface Configuration {
  provider: Provider
  baseURL: string
  model: string
  visionModel: string
}
export function defaults(provider: Provider): Configuration {
  const { baseURL, model } = providers[provider]
  return { provider, baseURL, model, visionModel: '' }
}
export interface Status extends Configuration {
  hasKey: boolean
}
// Undefined keeps an existing key only for the same destination. Empty string removes it.
export interface SettingsService {
  read(): Promise<Status>
  save(config: Configuration, apiKey?: string, password?: string): Promise<void>
}
export interface CredentialService {
  session: string
  vault?: {
    state(): 'unavailable' | 'empty' | 'locked' | 'unlocked'
    unlock(password: string): Promise<void>
    remove(): void
  }
}
export interface AIService {
  test(config: Configuration, apiKey?: string): Promise<void>
  send?(projectId: string, prompt: string): Promise<string>
}
export interface Runtime {
  projects: ProjectService
  storage: string
  cad?: CADService
  files?: FileService
  settings: SettingsService
  credentials: CredentialService
  ai: AIService
}
export function endpointValid(value: string) {
  try {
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
