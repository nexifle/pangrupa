# Sketch planes and sizing

## Placement

- A sketch starts on its local `Plane.XY`: local x = width, local y = height,
  normal = +z. `Plane.XY` is world XY (normal +Z), `Plane.XZ` has local x =
  world X, local y = world Z and normal −Y, `Plane.YZ` has local x = world Y,
  local y = world Z and normal +X.
- `sketch.on(plane)` places the sketch; `Plane(origin: [0, 0, 5], normal:
  [0, 0, 1])` gives any other plane. Sketch methods apply in the sketch's own
  2D frame: `.translated(x: 5, y: -3)`, `.rotated(degrees: 30)` (about the
  sketch normal), `.scaled(factor)`.
- Extrusion runs along the placed plane's NORMAL: `extrude(s.on(Plane.XZ), 10)`
  grows towards −Y (use a negative amount to grow towards +Y). When the
  direction is not obvious, check `.bounds` after building.
- Solids (`Box`, `Cylinder`, `Cone`, `Sphere`, `Torus`, `Wedge`) are centred on
  the origin with their axis along +Z. Move them with `.translated(x:, y:, z:)`
  and turn them with `.rotated(x: 90)` / `.rotated(y: 45)` / `.rotated(z: 30)` —
  one axis per call, degrees, applied about the world axes.
- Only one rotation axis per `.rotated(...)` call, and rotations compose:
  `.rotated(z: 45).rotated(x: 90)`. If a part looks wrong after two rotations,
  rebuild it in the final frame with a sketch instead of chaining rotations.
- `.baseAtZ()` centres the bounding box on X/Y and puts its bottom face on
  z = 0; `.baseAtZ(5)` puts it on z = 5. `.centered()` centres on all three
  axes. Finish a free-standing part with `.baseAtZ()` so it rests on the
  build plate.

## Sizing discipline

- `Box(length, width, height)` takes FULL extents; `Cylinder`, `Cone`,
  `Sphere` and `Circle` take RADII; `Torus(majorRadius, minorRadius)` takes
  both radii; `Slot(width, height)` is the overall width × height of the
  stadium.
- Halve every diameter: "40 mm round boss" is `Cylinder(radius: 20, …)`;
  "Ø8 hole" is `Cylinder(radius: 4, …)`.
- `RegularPolygon(radius, sides, majorRadius: true)`: with the default the
  radius is the circumradius (across corners); pass `majorRadius: false` when
  the callout is across flats, so the radius is the inradius (across-flats / 2).
  A 40 mm across-flats hexagon is `RegularPolygon(20, 6, majorRadius: false)`
  and its bounding box is 46.188 × 40 mm — the X extent is the across-corners
  width, which is derived, not a mistake.
- Angles in `sin`/`cos`/`tan` are RADIANS: convert with `radians(deg)`. Shape
  `.rotated(...)` and sketch `.rotated(degrees:)` take DEGREES.
- Position callouts on a drawing are measured from the drawing's datum, not
  from the part centre. Build the plate at the drawing's datum when the numbers
  are datum-based: a `Box(w, h, t)` spans −w/2 … +w/2, so a hole at
  (x, y) from a corner is `hole.translated(x: -w/2 + x, y: -h/2 + y)`. State the
  assumption in the reply when a callout's datum is unclear.
- Keep every cut a closed solid that overshoots the material it passes through
  by at least 1 mm on all faces (`height + 2`, translated −1) so no coincident
  faces or zero-thickness slivers are left behind.
- After a boolean, sanity-check the numbers: `.volume` must change, `.bounds`
  and `.size` must match the requested envelope. If a cut changed nothing, the
  tool missed the body — re-check its translation.
- Threaded parts: `thread(majorRadius, minorRadius, pitch, length)` gives the
  ridge along +Z from z = 0 at the MAJOR radius; union it with
  `Cylinder(radius: minorRadius, height: length)` for a stud. Pitch 0.5 mm (M3),
  0.7 mm (M4), 0.8 mm (M5); threaded length ≤ 20 mm; no rounding on threads.
