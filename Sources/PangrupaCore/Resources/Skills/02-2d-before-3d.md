# 2D before 3D

Build complex solids from 2D sketches. A profile you can reason about on paper
(`Rectangle`, `Circle`, `Slot`, `RoundedRectangle`, `RegularPolygon`,
`Polygon`, `Ellipse`) extruded or revolved is cheaper, more accurate and far
less fragile than stacking primitives and cutting them apart.

- Draw the profile first, then give it depth:
  `extrude(RegularPolygon(acrossFlats / 2, 6, majorRadius: false), height)`.
- `extrude(sketch, amount)` starts ON the sketch plane and grows along its
  normal: positive goes along the normal, negative goes the other way. On
  `Plane.XY` that is z = 0 → z = amount, so a sketch is extruded upward by
  default; call `.baseAtZ()` at the end if the part must rest on z = 0.
- Rounding lives in 2D. There is no fillet or chamfer on solids, so a rounded
  corner is a `RoundedRectangle(width, height, radius)` and a rounded outline is
  a `Slot`, a `RegularPolygon`, or a `Polygon` whose vertices you place on the
  arc yourself (`for i in 0..<n { ... }` plus `sin`/`cos` with `radians(...)`).
  Round the profile BEFORE extruding; a rounded 3D edge after a boolean is not
  available.
- Revolve turned parts instead of stacking cylinders:
  `revolve(profile.on(Plane.XZ), 360)`. On `Plane.XZ` the sketch's local x is
  the distance from the axis (world X) and local y is the height (world Z), so
  the revolution axis is world Z. The profile must sit at x >= 0 — points at
  x < 0 are clamped to the axis. `degrees` less than 360 gives a sector.
- `sweep(profile, path)` takes a closed profile and a polyline
  `[[x, y, z], …]`; keep paths short (2–6 stations) and mitres gentle. A heavy
  sweep is the slowest thing in the language — prefer an extrude when the path
  is straight.
- Parameterise: name every critical dimension at the top of the script and
  derive the rest from those names. A follow-up correction ("make it 20 mm
  taller") must be a one-line change, not a rewrite.
- Keep the script under ~60 lines and under a handful of booleans; each
  boolean is a triangle-mesh operation on the whole solid.
- Helper functions (`func tooth(height) { return height * 0.4 }`) are
  top-level only, take positional parameters and return one value — good for
  repeated geometry (a row of ribs, a bolt-circle position).
