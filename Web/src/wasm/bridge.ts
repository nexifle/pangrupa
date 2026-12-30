import type { Kernel } from './generated/manifold.mjs'

// MeshGL64: both position and index triples occupy 24 bytes. Copy raw bytes,
// never JS numbers. Re-read the relevant memory view after each allocation:
// memory growth in either module invalidates that module's previous views.
export function bridge(kernel: Kernel, memory: () => WebAssembly.Memory) {
  return {
    compute(
      op: number,
      av: number,
      ac: number,
      ai: number,
      at: number,
      bv: number,
      bc: number,
      bi: number,
      bt: number,
    ) {
      const allocations: number[] = []
      function push(address: number, count: number) {
        if (count < 0 || count > (256 << 20) / 24) throw new RangeError('Invalid buffer length')
        const pointer = kernel._malloc(count * 24)
        if (!pointer && count) throw new RangeError('Manifold memory exhausted')
        allocations.push(pointer)
        kernel.HEAPU8.set(new Uint8Array(memory().buffer, address, count * 24), pointer)
        return pointer
      }
      try {
        return kernel._compute(
          op,
          push(av, ac),
          ac,
          push(ai, at),
          at,
          push(bv, bc),
          bc,
          push(bi, bt),
          bt,
        )
      } finally {
        for (const pointer of allocations) kernel._free(pointer)
      }
    },
    vertexCount: () => kernel._vertexCount(),
    triangleCount: () => kernel._triangleCount(),
    copyResult(vertices: number, indices: number) {
      const heap = new Uint8Array(memory().buffer)
      const v = kernel._vertices()
      const i = kernel._indices()
      heap.set(kernel.HEAPU8.subarray(v, v + kernel._vertexCount() * 24), vertices)
      heap.set(kernel.HEAPU8.subarray(i, i + kernel._triangleCount() * 24), indices)
    },
    releaseResult: () => kernel._releaseResult(),
  }
}
