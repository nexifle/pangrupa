// Pair equal undirected PGM1 edges once on upload. Indices reference the
// existing vertex buffer. Keep boundaries and ≥20° creases, not triangulation
// diagonals. Typed arrays bound memory even at the 500k triangle limit.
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
    const length = Math.hypot(u, w, t) || 1
    normals.set([u / length, w / length, t / length], i / 3)
  }
  const next = (i: number) => (i % 3 === 2 ? i - 2 : i + 1)
  const words = new Uint32Array(v.buffer, v.byteOffset, v.length)
  function hash(i: number) {
    let h = 0
    for (let k = i * 3; k < i * 3 + 3; k++) h = Math.imul(h ^ (v[k] === 0 ? 0 : words[k]), 16777619)
    return h ^ (h >>> 16)
  }
  function same(i: number, j: number) {
    return v[i * 3] === v[j * 3] && v[i * 3 + 1] === v[j * 3 + 1] && v[i * 3 + 2] === v[j * 3 + 2]
  }
  const table = new Int32Array(2 ** Math.ceil(Math.log2(count * 2))).fill(-1)
  const keep = new Uint8Array(count)
  for (let i = 0; i < count; i++) {
    const j = next(i)
    let slot = (hash(i) + hash(j)) & (table.length - 1)
    while (true) {
      const a = table[slot]
      if (a < 0) {
        table[slot] = i
        keep[i] = 1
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
        keep[a] = Number(dot < cos)
        break
      }
      slot = (slot + 1) & (table.length - 1)
    }
  }
  const indices = new Uint32Array(keep.reduce((a, b) => a + b, 0) * 2)
  let k = 0
  for (let i = 0; i < count; i++)
    if (keep[i]) {
      indices[k++] = i
      indices[k++] = next(i)
    }
  return indices
}
