// Pair equal undirected PGM1 edges once on upload. Keep boundaries and ≥20°
// creases unconditionally. Retain adjacent normals on smooth seams so the GPU
// can test silhouettes per camera without re-uploading the mesh.
export function featureEdges(v: Float32Array) {
  const count = v.length / 3,
    normals = new Float32Array(count)
  const cos = Math.cos((20 * Math.PI) / 180)
  for (let i = 0; i < v.length; i += 9) {
    const x = v[i + 3] - v[i],
      y = v[i + 4] - v[i + 1],
      z = v[i + 5] - v[i + 2]
    const a = v[i + 6] - v[i],
      b = v[i + 7] - v[i + 1],
      c = v[i + 8] - v[i + 2]
    const u = y * c - z * b,
      w = z * a - x * c,
      t = x * b - y * a
    const invLength = 1 / (Math.hypot(u, w, t) || 1)
    const nIdx = i / 3
    normals[nIdx] = u * invLength
    normals[nIdx + 1] = w * invLength
    normals[nIdx + 2] = t * invLength
  }
  const next = (i: number) => (i % 3 === 2 ? i - 2 : i + 1)
  const words = new Uint32Array(v.buffer, v.byteOffset, v.length)
  const hashes = new Int32Array(count)
  for (let i = 0; i < count; i++) {
    const base = i * 3
    let h = 0
    for (let k = base; k < base + 3; k++) h = Math.imul(h ^ (v[k] === 0 ? 0 : words[k]), 16777619)
    hashes[i] = h ^ (h >>> 16)
  }
  function same(i: number, j: number) {
    const a = i * 3,
      b = j * 3
    return v[a] === v[b] && v[a + 1] === v[b + 1] && v[a + 2] === v[b + 2]
  }
  const table = new Int32Array(2 ** Math.ceil(Math.log2(count * 2))).fill(-1)
  const adjacent = new Int32Array(count).fill(-1)
  const mask = table.length - 1
  for (let i = 0; i < count; i++) {
    const j = next(i)
    let slot = (hashes[i] + hashes[j]) & mask
    while (true) {
      const a = table[slot]
      if (a < 0) {
        table[slot] = i
        adjacent[i] = -2 // open boundary
        break
      }
      const b = next(a)
      if ((same(i, a) && same(j, b)) || (same(i, b) && same(j, a))) {
        const p = i - (i % 3),
          q = a - (a % 3)
        const dot =
          normals[p] * normals[q] +
          normals[p + 1] * normals[q + 1] +
          normals[p + 2] * normals[q + 2]
        adjacent[a] = dot < cos ? -2 : dot < 0.9999999 ? p : -1
        break
      }
      slot = (slot + 1) & mask
    }
  }
  let countEdges = 0
  for (let i = 0; i < count; i++) if (adjacent[i] !== -1) countEdges++
  // Instance = endpoints, then normals (zero pair indicates a permanent line).
  const edges = new Float32Array(countEdges * 12)
  let k = 0
  for (let i = 0; i < count; i++) {
    const other = adjacent[i]
    if (other === -1) continue
    const j = next(i),
      first = i - (i % 3)
    const ai = 3 * i,
      aj = 3 * j
    edges[k] = v[ai]
    edges[k + 1] = v[ai + 1]
    edges[k + 2] = v[ai + 2]
    edges[k + 3] = v[aj]
    edges[k + 4] = v[aj + 1]
    edges[k + 5] = v[aj + 2]
    if (other >= 0) {
      edges[k + 6] = normals[first]
      edges[k + 7] = normals[first + 1]
      edges[k + 8] = normals[first + 2]
      edges[k + 9] = normals[other]
      edges[k + 10] = normals[other + 1]
      edges[k + 11] = normals[other + 2]
    }
    k += 12
  }
  return edges
}
