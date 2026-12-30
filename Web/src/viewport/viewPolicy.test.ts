import { expect, it } from 'vitest'
import fixture from '../../../Contracts/v1.json'
import {
  availableModes,
  defaultView,
  edgePolicy,
  effectiveMode,
  guidePolicy,
  viewReducer,
} from './viewPolicy'

const part = fixture.build.parts[0]
const model = {
  parts: [part, { ...part, id: 'second' }],
  guides: [{ kind: 'line' as const, segments: [] }],
}
const close = { ...defaultView, zoom: 1.12 }
const section = { normal: [0, 1, 0], offset: 0 }

it('selecting dimensions enables guides and losing selection only temporarily falls back to Auto', () => {
  const hidden = viewReducer(defaultView, 'showGuides')
  const view = viewReducer(hidden, { guideMode: 'Selected' })
  expect(hidden.showGuides).toBe(false)
  expect(view.showGuides).toBe(true)
  expect(availableModes()).not.toContain('Selected')
  expect(effectiveMode(view.guideMode)).toBe('Auto')
  expect(effectiveMode(view.guideMode, 'second')).toBe('Selected')
})

it('Back Edges affects geometry passes but never the guide plan', () => {
  for (const state of [
    close,
    { ...close, section },
    { ...close, xRay: true },
    { ...close, section, xRay: true },
  ]) {
    const back = { ...state, showBackEdges: true }
    expect(guidePolicy(back, model)).toEqual(guidePolicy(state, model))
    expect(edgePolicy(state).dashed).toBe(false)
    expect(edgePolicy(back)).toMatchObject({ behind: true, dashed: true })
  }
  expect(edgePolicy({ ...close, xRay: true })).toMatchObject({ behind: true, dashed: false })
  expect(edgePolicy({ ...close, faceStyle: 'wireframe', showBackEdges: true })).toMatchObject({
    front: true,
    behind: false,
  })
})

it('uses the same zoom and visibility decisions for loading mesh and drawing annotations', () => {
  expect(guidePolicy({ ...close, zoom: 1.119 }, model)).toMatchObject({
    scope: 'overall',
    needsMesh: false,
  })
  expect(guidePolicy(close, model)).toMatchObject({
    scope: 'detail',
    needsMesh: true,
    boxes: false,
    testRulers: true,
  })
  expect(guidePolicy(close, { ...model, guides: [] }).needsMesh).toBe(false)
  for (const view of [
    { ...close, xRay: true },
    { ...close, faceStyle: 'wireframe' as const },
  ]) {
    expect(guidePolicy(view, model)).toMatchObject({
      boxes: true,
      depthTest: false,
      needsMesh: false,
    })
    expect(guidePolicy({ ...view, section }, model).boxes).toBe(false)
  }
  expect(guidePolicy({ ...close, section, guideMode: 'All' }, model)).toMatchObject({
    boxes: true,
    depthTest: false,
  })
})

it('suppresses annotations without erasing choices in empty sections and exploded assemblies', () => {
  const view = { ...close, guideMode: 'All' as const }
  for (const state of [{ emptySection: true }, { showGuides: false }, { explode: 0.5 }]) {
    expect(guidePolicy({ ...view, ...state }, model)).toMatchObject({
      scope: 'none',
      needsMesh: false,
    })
  }
  expect(guidePolicy({ ...view, explode: 0.5, selectedPartId: 'second' }, model)).toMatchObject({
    scope: 'selected',
    needsMesh: true,
  })
  expect(guidePolicy(view, model).scope).toBe('all')
})
