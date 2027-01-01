import { it, expect } from 'vitest'
import { home, revisionCamera } from './camera'

const box = (size: number): Parameters<typeof revisionCamera>[1] => ({
  min: [0, 0, 0],
  max: [size, size, size],
})

it('keeps deliberate closeups on small edits and only reframes large clipped revisions', () => {
  const close = { ...home, azimuthDegrees: 42, panX: 0.4, zoom: 3 }
  expect(revisionCamera(close, box(10), box(12), 800, 600)).toBe(close)
  expect(revisionCamera(home, box(10), box(40), 800, 600)).toBe(home)
  expect(revisionCamera(close, box(10), box(40), 800, 600)).toEqual({
    ...home,
    azimuthDegrees: 42,
  })
  expect(revisionCamera(close, box(40), box(10), 800, 600)).toEqual({
    ...home,
    azimuthDegrees: 42,
  })
})
