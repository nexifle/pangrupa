// Nearest triangle along a world-space ray. The same test powers face alignment
// and hides detail rulers whose anchors are behind solid material.
export function hit(
  vertices: Float32Array,
  origin: number[],
  direction: number[],
  tolerance: number,
  section?: { normal: number[]; offset: number },
) {
  const [x, y, z] = origin,
    [dx, dy, dz] = direction
  let limit = Infinity
  if (section) {
    const [a, b, c] = section.normal
    const rate = a * dx + b * dy + c * dz
    if (rate > 0) limit = (section.offset - a * x - b * y - c * z) / rate
  }
  let best = Infinity,
    normal: number[] | undefined
  for (let j = 0; j < vertices.length; j += 9) {
    const ax = vertices[j],
      ay = vertices[j + 1],
      az = vertices[j + 2]
    const ux = vertices[j + 3] - ax,
      uy = vertices[j + 4] - ay,
      uz = vertices[j + 5] - az
    const vx = vertices[j + 6] - ax,
      vy = vertices[j + 7] - ay,
      vz = vertices[j + 8] - az
    const nx = uy * vz - uz * vy,
      ny = uz * vx - ux * vz,
      nz = ux * vy - uy * vx
    const det = nx * dx + ny * dy + nz * dz
    if (!det) continue
    const rx = ax - x,
      ry = ay - y,
      rz = az - z
    const t = (rx * nx + ry * ny + rz * nz) / det
    if (t <= tolerance || t >= best) continue
    const cx = ry * dz - rz * dy,
      cy = rz * dx - rx * dz,
      cz = rx * dy - ry * dx
    const a = (cx * vx + cy * vy + cz * vz) / det,
      b = -(cx * ux + cy * uy + cz * uz) / det
    if (a < -1e-7 || b < -1e-7 || a + b > 1.0000001) continue
    // An exit beyond the cut still hides an interior point behind the cap.
    if (t > limit && (det < 0 || limit <= tolerance)) continue
    best = t
    const scale = -Math.sign(det) / Math.hypot(nx, ny, nz)
    normal = [nx * scale, ny * scale, nz * scale]
  }
  return normal
}
