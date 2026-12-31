import { it, expect } from 'vitest'
import fixture from '../../../Contracts/v1.json'
import type { Model } from '../runtime'
import { decodeMesh } from './mesh'
import { home } from './camera'
import { dimensions, type Guide } from './guides'
import { plane, separate } from './inspection'
import { hit } from './ray'
import { displayMesh } from './displayMesh'

const cube: Model = { ...fixture.build, min: [-1, -1, -1], max: [1, 1, 1] }
const vertices = decodeMesh(
  Uint8Array.from(atob(fixture.meshBase64), (c) => c.charCodeAt(0)).buffer,
  cube,
)
const frame = { ...home, width: 800, height: 600, dark: false, elevationDegrees: 90 }

it('reuses GPU geometry on camera changes and preserves a hole in the cap', () => {
  const hollow = new Float32Array([...vertices, ...vertices.map((x) => x / 2)])
  const mesh = displayMesh(
    { ...cube, triangleCount: 24, parts: [{ ...cube.parts[0], triangleCount: 24 }] },
    hollow,
  )
  const section = plane(cube, [0, 0, 1], 0.5, false)
  const cut = mesh({ ...frame, section })
  expect(mesh({ ...frame, section: { ...section }, zoom: 2, elevationDegrees: 12 })).toBe(cut)
  let area = 0
  const v = cut.vertices
  for (let i = cut.capStart * 3; i < v.length; i += 9) {
    area +=
      ((v[i + 3] - v[i]) * (v[i + 7] - v[i + 1]) - (v[i + 6] - v[i]) * (v[i + 4] - v[i + 1])) / 2
  }
  expect(area).toBeCloseTo(4 - 1)
  expect(mesh(frame).vertices).toBe(hollow)
})

it('picks the nearest face, not the plane outside a triangle', () => {
  expect(hit(vertices, [0.6, 0.3, 3], [0, 0, -1], 0)?.[2]).toBe(1)
  expect(hit(vertices, [2, 0.3, 3], [0, 0, -1], 0)).toBeUndefined()
})
it('uses projected bounds for an oblique cut and flips without moving it', () => {
  const bounds: Pick<Model, 'min' | 'max'> = { min: [1, 2, 3], max: [3, 6, 7] }
  const n = [0.6, -0.8, 0]
  expect(plane(bounds, n, 0.25, false).offset).toBeCloseTo(-3.1)
  expect(plane(bounds, n, 0.25, true).offset).toBeCloseTo(3.1)
})
it('groups interleaved disconnected triangles without modifying the original mesh', () => {
  const mesh = new Float32Array(vertices.length * 2)
  for (let i = 0; i < vertices.length; i++) {
    const j = i + 9 * Math.floor(i / 9)
    mesh[j] = vertices[i]
    mesh[j + 9] = vertices[i] + (i % 3 === 0 ? 4 : 0)
  }
  const original = mesh.slice()
  const result = separate({ ...cube, max: [5, 1, 1], triangleCount: 24 }, mesh)
  expect(result.parts.map((p) => p.shift)).toEqual([
    [-2, 0, 0],
    [2, 0, 0],
  ])
  expect(result.mesh.slice(0, vertices.length)).toEqual(vertices)
  expect(mesh).toEqual(original)
})
it('shows overall bounds without annotations, then reveals only visible detail in Auto', () => {
  const ruler = (z: number): Guide => ({
    kind: 'dimension',
    segments: [{ a: { x: -0.5, y: 0, z }, b: { x: 0.5, y: 0, z }, strong: true }],
  })
  const guides = [ruler(0), ruler(1)]
  const model = { ...cube, guides }
  const close = { ...frame, zoom: 1.5 }
  expect(dimensions(cube, frame, 800, 600)).toHaveLength(3)
  expect(dimensions(model, frame, 800, 600, vertices)).toHaveLength(3)
  expect(dimensions(model, close, 800, 600, vertices).slice(3)).toEqual([guides[1]])
  expect(dimensions(model, { ...close, xRay: true }, 800, 600).slice(3)).toEqual(guides)
  expect(
    dimensions(model, { ...frame, section: plane(cube, [0, 0, 1], 0.5, false) }, 800, 600).slice(3),
  ).toEqual([guides[0]])
})

it('keeps dashed construction boxes out of Auto sections regardless of Back Edges', () => {
  const box: Guide = {
    kind: 'box',
    segments: [{ a: { x: -0.5, y: 0, z: 1 }, b: { x: 0.5, y: 0, z: 1 }, strong: false }],
  }
  const model = { ...cube, guides: [box] }
  const close = { ...frame, zoom: 1.5 }
  for (const showBackEdges of [false, true]) {
    expect(dimensions(model, { ...close, showBackEdges }, 800, 600, vertices)).not.toContain(box)
  }
  expect(dimensions(model, { ...close, guideMode: 'All' }, 800, 600, vertices)).toContain(box)
  expect(dimensions(model, { ...close, xRay: true }, 800, 600, vertices)).toContain(box)
  const section = plane(cube, [1, 0, 0], 0.5, false)
  const line: Guide = { ...box, kind: 'line' }
  const annotated = { ...cube, guides: [box, line] }
  for (const showBackEdges of [false, true]) {
    const cut = dimensions(annotated, { ...close, section, showBackEdges }, 800, 600, vertices)
    expect(cut.map((g) => g.kind)).toEqual(['dimension', 'dimension', 'dimension', 'line'])
    expect(cut[3].segments[0].b.x).toBe(0)
  }
  expect(dimensions(model, { ...close, section, guideMode: 'All' }, 800, 600)).toContain(box)
})
