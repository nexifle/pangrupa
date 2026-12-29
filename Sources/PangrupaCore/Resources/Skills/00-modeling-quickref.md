# Pangrupa Modeling Script — quick reference

Pangrupa Modeling Script (`.pgs`) is a small, statically checked language with
no imports, no I/O, no clock and no random numbers. Everything is deterministic
and in millimetres; Z is up. Bind the final solid to `part` — that binding is
the exported model. Centre on X/Y and rest the base on Z = 0 with
`.baseAtZ()`.

Every complete program below ends by defining `part`.

## Values and statements

- Numbers: `12`, `1.5`, `.5`, `1e-3`. Strings: `"text"`. Booleans: `true`, `false`.
- Arrays: `[1, 2, 3]`, `[[0, 0], [10, 0], [10, 10]]`. `+` joins arrays and strings.
- Ranges: `0..<10` (0…9), `0...10` (0…10): `for i in 0..<4 { … }`.
- Comments `// …` and `/* … */`. Statements end at a newline or `;`.
- `let x = 6` (immutable), `var n = 0` / `n = n + 1`, `if cond { … } else { … }`,
  `func tooth(height) { return height * 0.4 }` (top-level, positional
  parameters), `return value` only inside a function.
- Operators: `+ - * / %`, `== != < <= > >=`, `&& || !`, indexing `items[0]`,
  member access and method calls `shape.rotated(z: 90)`.
- On shapes: `+` union, `-` difference, `&` intersection — also with an array
  of shapes: `part + [rib, boss]`.

## Primitives (solids, mm, centred on the origin, axis along +Z)

| Call | Meaning |
|---|---|
| `Box(length, width, height)` | full extents along x, y, z — the ONE full-extent primitive |
| `ChamferedBox(length, width, height, chamfer)` | box with 45° bevels on all 12 edges and corners (watertight, great for 3D printing) |
| `RoundedBox(length, width, height, radius, segments: 6)` | box with rounded edges and spherical corners (watertight, zero CSG) |
| `Cylinder(radius: 6, height: 8)` | circular cylinder; `radius` is a RADIUS |
| `Cone(bottomRadius: 6, topRadius: 2, height: 8)` | `topRadius: 0` gives a point |
| `Sphere(radius: 5)` | sphere |
| `Torus(majorRadius: 10, minorRadius: 2)` | ring, axis +Z |
| `Wedge(20, 10, 8)` | right-triangular prism |

## 2D profiles (a Sketch; local `Plane.XY` until placed with `.on(plane)`)

| Call | Meaning |
|---|---|
| `Rectangle(width, height)` | rectangle |
| `RoundedRectangle(width, height, radius)` | rectangle with rounded corners (2D rounding — the only rounding the language has) |
| `Circle(radius)` | circle |
| `Ellipse(radiusX, radiusY)` | ellipse |
| `Slot(width, height)` | stadium: overall width × height, semicircular ends |
| `RegularPolygon(radius, sides, majorRadius: true)` | `majorRadius: false` → radius is the INRADIUS (across-flats / 2) |
| `Polygon([[x, y], …])` | any simple polygon |

Sketch methods: `.translated(x:, y:)`, `.rotated(degrees:)`, `.scaled(factor)`,
`.filleted(radius, segments: 8)`, `.chamfered(size)`,
`.on(plane)` where the plane is `Plane.XY`, `Plane.XZ`, `Plane.YZ` or
`Plane(origin: [0, 0, 5], normal: [0, 0, 1])`.

## Sketch → solid

| Call | Meaning |
|---|---|
| `extrude(sketch, amount, taperDegrees: 0)` | extrude along the sketch plane normal; negative goes the other way |
| `revolve(sketch, degrees: 360, segments: 64)` | revolve about the sketch plane's local Y axis (`x >= 0` only); default 360 |
| `sweep(profile, path)` | sweep a closed profile along a polyline `[[x, y, z], …]` |
| `thread(majorRadius: 1.5, minorRadius: 1.2, pitch: 0.5, length: 8, segments: 48)` | helical thread ridge along +Z from z = 0 |

Optional arguments may be passed positionally or by label, positional first,
labelled after (`Cylinder(5, 8, segments: 24)`). The `segments:` arguments
(`Cylinder`, `Cone`, `Sphere`, `Torus`, `Circle`, `Ellipse`, `revolve`,
`thread`) only control tessellation — they never change a dimension.

## Shape methods

| Call | Result |
|---|---|
| `.translated(x: 0, y: 0, z: 5)` | moved copy (any subset of the labels) |
| `.rotated(x: 45)` / `.rotated(y: 30)` / `.rotated(z: 90)` | rotated copy about a world axis, DEGREES, one axis per call |
| `.scaled(factor)` / `.scaled(x: 2, y: 1, z: 1)` | scaled copy |
| `.mirrored(axis: "x")` | mirror across the origin plane normal to that axis |
| `.baseAtZ()` / `.baseAtZ(5)` | centre on X/Y and put the bbox bottom face on z = 0 (or z = 5) |
| `.centered()` | centre the bounding box on the origin |
| `.bounds` → `[minX, minY, minZ, maxX, maxY, maxZ]` | read-only |
| `.size` → `[dx, dy, dz]` | read-only |
| `.volume` → number | read-only |
| `.united(other)`, `.subtracted(other)`, `.intersected(other)` | method forms of `+ - &` |

## Mathematics (angles in radians)

`pi`, `e`, `sin cos tan asin acos atan atan2 sinh cosh tanh sqrt hypot pow abs
min max floor ceil round trunc exp log log10 radians degrees fmod copysign`.
`min`/`max` accept an array or several numbers. Convert degree callouts with
`radians(deg)` before `sin`/`cos`/`tan`.

## Limits

| Limit | Value |
|---|---|
| source size | 20 000 characters |
| interpreter steps | 2 000 000 |
| loop iterations (total) | 200 000 |
| call depth | 64 |
| wall clock | 60 s |
| `part` binding | required; must evaluate to a Shape |

Errors carry a line number and a short message. There is no fillet or chamfer
method on arbitrary solids: use `ChamferedBox`/`RoundedBox` for boxes, or round
in 2D (`.filleted(radius)`, `.chamfered(size)`, `RoundedRectangle`) before
extruding. Cutting tools overshoot the material by at least 1 mm, and keep
loops small (each boolean is a triangle-mesh operation).

## Precision guides (display-only)

Guides are an annotation layer: they are drawn over the solid in the viewer so
the user can check that the part is the size that was asked for. They are
**never part of `part`**, never part of the mesh and never written to STL, STEP
or GLB. `part` stays the solid; a guide call is its own statement.

| Call | Meaning |
|---|---|
| `guideLine(from: [x, y, z], to: [x, y, z], label: "…")` | plain construction line |
| `ruler(from: [x, y, z], to: [x, y, z], offset: 10, label: "…")` | measured dimension: extension lines, dimension line offset `offset` mm from the segment (negative flips the side), 45° ticks, label centred on the line (auto `80.0 mm` unless given) |
| `guideBox(at: [cx, cy, cz], size: [dx, dy, dz], label: "…")` | wireframe cuboid centred on `at` with full extents `size` |
| `dimensions(offset: 10)` | the three overall dimensions of `part` (X, Y, Z), laid out outside the bounding box — call it as the last line of the script |

Labels are drawn with a compact built-in glyph set (digits, `.`, `,`, `m`,
`×`, `-`, space); keep them numeric. Guide results are values of type `guide`:
they cannot be used as a Shape, and binding one to `part` is rejected.

```pgs
let part = Box(20, 40, 80).baseAtZ()
let board = guideBox(at: [0, 0, 40], size: [20, 40, 80], label: "20.0 × 40.0 × 80.0 mm")
dimensions()
```

## Recipe 1 — mounting plate with four holes

```pgs
// 60 x 40 x 5 mm plate with four 6 mm through holes (radius 3)
let plate = Box(60, 40, 5)
let hole = Cylinder(radius: 3, height: 7)      // 2 mm taller than the 5 mm plate: overshoots both faces
let hx = 22
let hy = 12
let part = (plate
    - hole.translated(x: -hx, y: -hy)
    - hole.translated(x: hx, y: -hy)
    - hole.translated(x: -hx, y: hy)
    - hole.translated(x: hx, y: hy)).baseAtZ()
```

## Recipe 2 — hexagonal hollow spacer (36 mm across flats, 4 mm wall, 25 mm tall)

```pgs
// 36 mm across flats, 4 mm wall, 25 mm tall
let acrossFlats = 36
let wall = 4
let height = 25
let outer = extrude(RegularPolygon(acrossFlats / 2, 6, majorRadius: false), height)
let bore = extrude(RegularPolygon((acrossFlats - 2 * wall) / 2, 6, majorRadius: false), height + 2)
    .translated(z: -1)
let part = (outer - bore).baseAtZ()
// bbox is 41.569 x 36 x 25 mm: the X extent is the across-corners width (derived)
```

## Recipe 3 — pipe saddle clamp (12 mm pipe)

```pgs
// 12 mm pipe saddle clamp: 24 x 12 x 4 mm base with a snapped C clamp
let pipeRadius = 6
let base = Box(24, 12, 4).translated(z: 2)                                   // z 0..4
let outer = Cylinder(radius: 9, height: 12).rotated(x: 90).translated(z: 12.5) // axis along Y, 0.5 mm into the base
let bore = Cylinder(radius: pipeRadius, height: 14).rotated(x: 90).translated(z: 12.5)
let slot = Box(8, 14, 12).translated(z: 18)                                  // snap opening at the top
let part = (base + (outer - bore - slot)).baseAtZ()
```

## Recipe 4 — M3 threaded stud (8 mm, 0.5 mm pitch)

```pgs
// M3 thread: shank at the MINOR radius, thread ridge out to the MAJOR radius
let pitch = 0.5
let length = 8
let minorRadius = 1.2
let majorRadius = 1.5
let shank = Cylinder(radius: minorRadius, height: length)
let ridge = thread(majorRadius: majorRadius, minorRadius: minorRadius, pitch: pitch, length: length)
let part = (shank + ridge).baseAtZ()
```

Pitches: 0.5 mm for M3, 0.7 mm for M4, 0.8 mm for M5. Keep threaded length
≤ 20 mm and never attempt a fillet/chamfer on a threaded part.
