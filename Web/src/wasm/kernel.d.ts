// Emscripten glue is generated only for build:web. Keep this declaration
// available to tsc and Local without fetching either compiler SDK.
declare module '*generated/manifold.mjs' {
  export interface Kernel {
    HEAPU8: Uint8Array
    _malloc(size: number): number
    _free(pointer: number): void
    _compute(
      op: number,
      av: number,
      ac: number,
      ai: number,
      at: number,
      bv: number,
      bc: number,
      bi: number,
      bt: number,
    ): number
    _vertexCount(): number
    _triangleCount(): number
    _vertices(): number
    _indices(): number
    _releaseResult(): void
  }
  export default function createKernel(options: { locateFile: () => string }): Promise<Kernel>
}
