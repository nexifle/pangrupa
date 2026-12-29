import type { Model } from '../runtime'

// PGM1: 4 magic bytes, u32 triangle count, then unindexed float32 triples.
// No axis swap, index remapping or normalization: ranges address the original
// counterclockwise triangle order, millimetres in a right-handed Z-up frame.
export function decodeMesh(buffer: ArrayBuffer, model: Model): Float32Array<ArrayBuffer> {
  const bytes = new DataView(buffer)
  if (buffer.byteLength < 8 || bytes.getUint32(0) !== 0x50474d31) throw Error('Invalid PGM1 header')
  const count = bytes.getUint32(4, true)
  if (
    count === 0 ||
    count > 500_000 ||
    count !== model.triangleCount ||
    buffer.byteLength !== 8 + count * 36
  )
    throw Error('Invalid triangle count or mesh length')
  const ids = new Set<string>()
  let first = 0
  for (const part of model.parts) {
    if (
      !part.id ||
      ids.has(part.id) ||
      part.firstTriangle !== first ||
      !Number.isInteger(part.triangleCount) ||
      part.triangleCount < 1
    )
      throw Error('Invalid mesh part')
    ids.add(part.id)
    first += part.triangleCount
  }
  if (first !== count) throw Error('Incomplete mesh parts')
  const vertices = new Float32Array(count * 9)
  const min = [Infinity, Infinity, Infinity],
    max = [-Infinity, -Infinity, -Infinity]
  for (let i = 0; i < vertices.length; ++i) {
    const value = bytes.getFloat32(8 + i * 4, true)
    if (!Number.isFinite(value) || Math.abs(value) > 1e6) throw Error('Invalid mesh coordinate')
    vertices[i] = value
    min[i % 3] = Math.min(min[i % 3], value)
    max[i % 3] = Math.max(max[i % 3], value)
  }
  if (min.some((n, i) => n !== Math.fround(model.min[i]) || max[i] !== Math.fround(model.max[i])))
    throw Error('Mesh bounds do not match the model')
  return vertices
}
