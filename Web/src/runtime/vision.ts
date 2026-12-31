import type { Capability, Configuration, VisionCheck } from './index'
import { providerRequest } from './provider-http'
import { probeImage } from './direct-ai'
export { providerRequest }

/** Only explicit input capabilities count. A model name, a successful GET and a
 * wrong probe answer are never evidence against (or for) image support. */
export function metadata(value: unknown): Capability {
  const record = (x: unknown): Record<string, unknown> =>
    x && typeof x === 'object' ? (x as Record<string, unknown>) : {}
  const root = record(value)
  let explicit = false
  const rows = [root, root.data, root.model, ...(Array.isArray(root.models) ? root.models : [])]
  for (const row of rows) {
    const node = record(row)
    for (const part of [node, node.architecture, node.capabilities, node.modalities]) {
      const details = record(part)
      for (const name of ['input_modalities', 'inputModalities', 'input']) {
        const list = details[name]
        if (!Array.isArray(list)) continue
        for (const item of list) {
          if (typeof item !== 'string') continue
          explicit = true
          if (item.trim().toLowerCase() === 'image') return 'supported'
        }
      }
      for (const [name, flag] of Object.entries(details)) {
        if (
          typeof flag !== 'boolean' ||
          !/^(supports_?)?(vision|image(_?input)?|input_?image)$/i.test(name)
        )
          continue
        explicit = true
        if (flag) return 'supported'
      }
    }
    const modality = record(node.architecture).modality
    if (typeof modality === 'string' && modality) {
      explicit = true
      if (modality.toLowerCase().includes('image')) return 'supported'
    }
  }
  return explicit ? 'unsupported' : 'unknown'
}

const palette = ['red', 'blue', 'yellow', 'lime', 'black', 'white']

export async function checkVision(
  config: Configuration,
  key: string,
  check: VisionCheck,
  signal?: AbortSignal,
): Promise<Capability> {
  const model = config.visionModel.trim() || config.model.trim()
  if (!model || model === '.' || model === '..') throw new Error('Enter a model name.')
  if (check.kind === 'metadata') {
    return metadata(
      await providerRequest(config, key, '/models/' + encodeURIComponent(model), undefined, signal),
    )
  }
  if (check.consent !== true) throw new Error('Confirm the image test first.')
  // New, unattached canvas; no project pixels, conversation or uploaded files.
  const canvas = document.createElement('canvas')
  canvas.width = 96
  canvas.height = 32
  const ctx = canvas.getContext('2d')
  if (!ctx) throw new Error('Unable to generate the test image.')
  const colors = [...palette]
  const expected = Array.from({ length: 3 }, (_, index) => {
    const [color] = colors.splice(Math.floor(Math.random() * colors.length), 1)
    ctx.fillStyle = color
    ctx.fillRect(index * 32, 0, 32, 32)
    return color === 'lime' ? 'green' : color
  })
  const answer = await probeImage(config, key, canvas.toDataURL('image/png').split(',')[1], signal)
  const words = answer
    .toLowerCase()
    .replace(/\blime\b/g, 'green')
    .split(/[^a-z]+/)
    .filter(Boolean)
  return words.join(',') === expected.join(',') ? 'supported' : 'unknown'
}
