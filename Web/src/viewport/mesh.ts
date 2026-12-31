import type { Model } from '../runtime'

const littleEndian = new Uint8Array(new Uint16Array([1]).buffer)[0] === 1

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
  let minX = Infinity,
    minY = Infinity,
    minZ = Infinity,
    maxX = -Infinity,
    maxY = -Infinity,
    maxZ = -Infinity
  if (littleEndian) {
    vertices.set(new Float32Array(buffer, 8, count * 9))
    for (let i = 0; i < vertices.length; i += 3) {
      const x = vertices[i]
      const y = vertices[i + 1]
      const z = vertices[i + 2]
      if (
        !Number.isFinite(x) ||
        Math.abs(x) > 1e6 ||
        !Number.isFinite(y) ||
        Math.abs(y) > 1e6 ||
        !Number.isFinite(z) ||
        Math.abs(z) > 1e6
      )
        throw Error('Invalid mesh coordinate')
      if (x < minX) minX = x
      if (x > maxX) maxX = x
      if (y < minY) minY = y
      if (y > maxY) maxY = y
      if (z < minZ) minZ = z
      if (z > maxZ) maxZ = z
    }
  } else {
    for (let i = 0; i < vertices.length; i += 3) {
      const x = bytes.getFloat32(8 + i * 4, true)
      const y = bytes.getFloat32(12 + i * 4, true)
      const z = bytes.getFloat32(16 + i * 4, true)
      if (
        !Number.isFinite(x) ||
        Math.abs(x) > 1e6 ||
        !Number.isFinite(y) ||
        Math.abs(y) > 1e6 ||
        !Number.isFinite(z) ||
        Math.abs(z) > 1e6
      )
        throw Error('Invalid mesh coordinate')
      vertices[i] = x
      vertices[i + 1] = y
      vertices[i + 2] = z
      if (x < minX) minX = x
      if (x > maxX) maxX = x
      if (y < minY) minY = y
      if (y > maxY) maxY = y
      if (z < minZ) minZ = z
      if (z > maxZ) maxZ = z
    }
  }
  if (
    minX !== Math.fround(model.min[0]) ||
    minY !== Math.fround(model.min[1]) ||
    minZ !== Math.fround(model.min[2]) ||
    maxX !== Math.fround(model.max[0]) ||
    maxY !== Math.fround(model.max[1]) ||
    maxZ !== Math.fround(model.max[2])
  )
    throw Error('Mesh bounds do not match the model')
  return vertices
}
