import { describe, it, expect } from 'vitest'
import fixture from '../../../Contracts/v1.json'
import type { Model } from '../runtime'
import { decodeMesh } from './mesh'
import { drag, home, projection, zoom } from './camera'
import { featureEdges } from './edges'

const model: Model = {
  ...fixture.build,
  min: fixture.build.min as Model['min'],
  max: fixture.build.max as Model['max'],
}
const bytes = () => Uint8Array.from(atob(fixture.meshBase64), (c) => c.charCodeAt(0)).buffer

describe('Swift PGM1 contract', () => {
  it('preserves identity, millimetres, CCW winding and the first +Z face', () => {
    const vertices = decodeMesh(bytes(), model)
    expect(model.parts).toEqual([{ id: 'part', name: 'part', firstTriangle: 0, triangleCount: 12 }])
    expect(Array.from(vertices.slice(0, 9))).toEqual([-1, -1, 1, 1, -1, 1, 1, 1, 1])
    let volume = 0
    for (let i = 0; i < vertices.length; i += 9) {
      const [x, y, z, a, b, c, d, e, f] = vertices.subarray(i, i + 9)
      volume += x * (b * f - e * c) + y * (c * d - f * a) + z * (a * e - d * b)
    }
    expect(volume / 6).toBe(8)
    expect(volume / 6).toBe(model.volume)
  })
  it('rejects wrong versions, lengths and ranges before drawing', () => {
    const raw = bytes()
    expect(() => decodeMesh(raw.slice(0, 7), model)).toThrow(/header/)
    expect(() => decodeMesh(raw.slice(0, -1), model)).toThrow(/length/)
    expect(() => decodeMesh(raw, { ...model, triangleCount: 11 })).toThrow(/count/)
    expect(() => decodeMesh(raw, { ...model, max: [2, 1, 1] })).toThrow(/bounds/)
    expect(() => decodeMesh(raw, { ...model, parts: [] })).toThrow(/parts/)
    const part = { ...model.parts[0], triangleCount: 6 }
    expect(() =>
      decodeMesh(raw, { ...model, parts: [part, { ...part, firstTriangle: 6 }] }),
    ).toThrow(/part/)
    expect(() => decodeMesh(raw, { ...model, parts: [{ ...part, firstTriangle: 1 }] })).toThrow(
      /part/,
    )
    new DataView(raw).setUint32(0, 0x50474d32)
    expect(() => decodeMesh(raw, model)).toThrow(/header/)
  })
  it('rejects excessive count, non-finite and out-of-world vertices', () => {
    const raw = bytes()
    const view = new DataView(raw)
    for (const x of [NaN, Infinity, -1_000_001, 1_000_001]) {
      view.setFloat32(8, x, true)
      expect(() => decodeMesh(raw, model)).toThrow(/coordinate/)
    }
    for (const count of [0, 500_001]) {
      view.setUint32(4, count, true)
      expect(() => decodeMesh(raw, { ...model, triangleCount: count })).toThrow(/count/)
    }
  })
})

describe('MeshRaster parallel camera', () => {
  it('fits a translated model with +Z up, using the shorter edge', () => {
    const frame = {
      ...home,
      width: 600,
      height: 800,
      dark: false,
      azimuthDegrees: 0,
      elevationDegrees: 0,
    }
    const { center, right, up, scale } = projection(
      { ...model, min: [1, 2, 3], max: [3, 4, 5] },
      frame,
    )
    expect(center).toEqual([2, 3, 4])
    expect(right[1]).toBe(1)
    expect(up[2]).toBe(1)
    expect(scale).toBeCloseTo(300 / (1.08 * Math.sqrt(3)))
  })
  it('clamps controls to supported values and pans in screen fractions', () => {
    expect(drag(home, 50, -20, true, 200, 200)).toEqual({ ...home, panX: 0.25, panY: -0.1 })
    expect(drag(home, 50, 200, false, 200, 200).elevationDegrees).toBe(90)
    expect(zoom(home, Infinity).zoom).toBe(12)
    expect(zoom(home, 0).zoom).toBe(0.2)
    expect(zoom(home, 2, [0.25, -0.125])).toMatchObject({ panX: -0.25, panY: 0.125 })
  })
  it('preserves the target with a shifted lens and keeps 2-point verticals parallel', () => {
    const frame = { ...home, azimuthDegrees: 0, width: 600, height: 800, dark: false, panX: 0.25 }
    const two = projection(model, { ...frame, projection: 'twoPointPerspective' })
    const perspective = projection(model, { ...frame, projection: 'perspective' })
    for (const camera of [two, perspective]) {
      expect(camera.project(0, 0, 0)).toEqual({ x: 450, y: 400 })
      expect(camera.project(1, 1, 0)!.x).toBeGreaterThan(camera.project(-1, 1, 0)!.x)
      expect(camera.project(100, 0, 0)).toBeNull()
    }
    expect(two.project(1, 1, 1)!.x).toEqual(two.project(1, 1, -1)!.x)
    expect(perspective.project(1, 1, 1)!.x).toBeGreaterThan(perspective.project(1, 1, -1)!.x)
    expect(
      drag({ ...home, projection: 'twoPointPerspective' }, 0, 200, false, 200, 200)
        .elevationDegrees,
    ).toBe(60)
  })
  it('keeps the 12 box edges but not face diagonals', () => {
    expect(featureEdges(decodeMesh(bytes(), model))).toHaveLength(12 * 12)
  })
})
