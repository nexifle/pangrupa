import type { Model } from '../runtime'
import type { ViewSettings } from './viewPolicy'

export type Projection = 'parallel' | 'perspective' | 'twoPointPerspective'
export function elevation(degrees: number, mode: Projection) {
  const max = mode === 'parallel' ? 90 : mode === 'perspective' ? 89.9 : 60
  return Math.max(-max, Math.min(max, degrees))
}

export const home = {
  azimuthDegrees: -58,
  elevationDegrees: 20,
  zoom: 1,
  panX: 0,
  panY: 0,
  projection: 'parallel' as Projection,
}
export const fit = 0.8
const limit = (n: number) => Math.max(-10, Math.min(10, n))
export type Camera = typeof home
export type Frame = Camera &
  Partial<ViewSettings> & {
    width: number
    height: number
    dark: boolean
    section?: { normal: number[]; offset: number }
    emptySection?: boolean
    explode?: number
    selectedPartId?: string
  }

export function drag(
  camera: Camera,
  dx: number,
  dy: number,
  pan: boolean,
  width: number,
  height: number,
): Camera {
  const degrees = 180 / Math.max(1, Math.min(width, height))
  return pan
    ? {
        ...camera,
        panX: limit(camera.panX + dx / width),
        panY: limit(camera.panY + dy / height),
      }
    : {
        ...camera,
        azimuthDegrees: (camera.azimuthDegrees - dx * degrees) % 360,
        elevationDegrees: elevation(camera.elevationDegrees + dy * degrees, camera.projection),
      }
}

export function zoom(camera: Camera, factor: number, anchor?: [number, number]): Camera {
  const zoom = Math.min(12, Math.max(0.2, camera.zoom * factor))
  if (!anchor) return { ...camera, zoom }
  const ratio = zoom / camera.zoom
  return {
    ...camera,
    zoom,
    panX: limit(camera.panX * ratio + anchor[0] * (1 - ratio)),
    panY: limit(camera.panY * ratio + anchor[1] * (1 - ratio)),
  }
}

// MeshRaster.ProjectionCamera. Pan is in viewport fractions
// with +Y down; the model is right-handed and +Z up. Target: box centre (mm).
export function projection({ min, max }: Pick<Model, 'min' | 'max'>, frame: Frame) {
  const center = min.map((x, i) => (x + max[i]) / 2)
  const radius = Math.max(1e-9, Math.hypot(...max.map((x, i) => x - center[i])))
  const az = (frame.azimuthDegrees * Math.PI) / 180
  const pitch = (elevation(frame.elevationDegrees, frame.projection) * Math.PI) / 180
  const twoPoint = frame.projection === 'twoPointPerspective'
  const el = twoPoint ? 0 : pitch
  const { sin, cos } = Math
  const right = [-sin(az), cos(az), 0]
  const up = [-cos(az) * sin(el), -sin(az) * sin(el), cos(el)]
  const eye = [cos(az) * cos(el), sin(az) * cos(el), sin(el)]
  const tanHalf = Math.tan((35 * Math.PI) / 360)
  const distance = Math.max(
    (radius * 1.08) / frame.zoom / (tanHalf * Math.min(1, frame.width / frame.height)),
    radius * 0.02 + 1e-9,
  )
  const scale = frame.height / (2 * tanHalf * distance)
  // Divide by w = (distance - camera.z) / distance. A level 2-point
  // camera shifts its lens to keep the target centred and verticals parallel.
  const invDistance = frame.projection === 'parallel' ? 0 : 1 / distance
  const shift = twoPoint ? Math.tan(pitch) : 0
  const near = Math.max(1e-6 / distance, 1e-4)
  const cx = frame.width * (0.5 + frame.panX),
    cy = frame.height * (0.5 + frame.panY)
  function project(x: number, y: number, z: number) {
    const dot = (v: number[]) =>
      (x - center[0]) * v[0] + (y - center[1]) * v[1] + (z - center[2]) * v[2]
    const depth = dot(eye)
    const w = 1 - depth * invDistance
    if (invDistance && w <= near) return null
    return { x: cx + (dot(right) * scale) / w, y: cy - ((dot(up) - shift * depth) * scale) / w }
  }
  return { right, up, eye, scale, center, radius, invDistance, shift, near, project }
}

// Projection already normalizes the bounds. Only reframe a drastic size
// change when the old pose would clip the replacement.
type Bounds = Pick<Model, 'min' | 'max'>
export function revisionCamera(
  camera: Camera,
  previous: Bounds,
  next: Bounds,
  width: number,
  height: number,
) {
  const diagonal = ({ min, max }: Bounds) => Math.hypot(...max.map((v, i) => v - min[i]))
  const ratio = diagonal(next) / Math.max(1e-9, diagonal(previous))
  if (!width || !height || (ratio > 0.5 && ratio < 2)) return camera
  const { project } = projection(next, {
    ...camera,
    width,
    height,
    zoom: camera.zoom * fit,
    dark: false,
  })
  for (const x of [next.min[0], next.max[0]])
    for (const y of [next.min[1], next.max[1]])
      for (const z of [next.min[2], next.max[2]]) {
        const p = project(x, y, z)
        if (!p || p.x < 0 || p.x > width || p.y < 0 || p.y > height)
          return { ...camera, panX: 0, panY: 0, zoom: 1 }
      }
  return camera
}
