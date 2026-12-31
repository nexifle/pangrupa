import type { Model, ModelFormat } from '../runtime'

export type CadRequest = { id: number; modelId: string } & (
  | { type: 'build'; script: string }
  | { type: 'mesh' }
  | { type: 'raster'; request: object }
  | { type: 'export'; format: ModelFormat }
)

export type CadResponse =
  | { id: number; type: 'ready' }
  | { id: number; ok: true; value: Model | ArrayBuffer | Blob }
  | { id: number; ok: false; error: string; fatal: boolean }
