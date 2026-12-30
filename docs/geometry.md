# Geometry kernel (PangrupaGeometry)

Owner: geometry kernel worker. Scope: `Sources/PangrupaGeometry/{CSG,Primitives,Sketch,SketchOps,MeshOps,STL,GLB,STEP}.swift`
plus the pre-existing `Math.swift` and `Mesh.swift` (not modified).
Tests: `Tests/PangrupaGeometryTests/GeometryKernelTests.swift`.

## 1. Conventions (apply to everything below)

| Aspect | Rule |
|---|---|
| Units | millimetres (mm), everywhere, no exceptions |
| Frame | right-handed, **Z-up** |
| Winding | triangles are counter-clockwise seen from outside, so `Mesh.signedVolume > 0` |
| Containers | `Mesh` is a triangle soup — vertices are not shared, but coordinates coincide exactly, so `Mesh.isWatertight` and `Mesh.componentCount` are meaningful |
| Orientation | every closed solid produced by the kernel has outward normals; `Mesh.transformed` flips winding for mirroring transforms |
| Centring | primitives are **centred on the origin**; a part that must sit on the build plate finishes with `Mesh.baseAtZ(_:)` |
| Size semantics | dimensions are **full extents**, never half extents: `box(length: 60, width: 40, height: 5)` is 60 mm along x, 40 mm along y and 5 mm tall, and `cylinder(radius: 6, height: 40)` is 12 mm across and 40 mm long |
| Degenerate input | a non-positive extent/radius/amount returns `Mesh.empty` instead of a broken mesh |

Sketch coordinate convention: a `Sketch` is a list of closed 2D loops in the local
frame of a `Plane`. **`loops[0]` is the outer boundary, wound counter-clockwise;
`loops[1...]` are holes, wound clockwise.** `Sketch.init` normalises winding and
drops duplicate consecutive points, so callers can pass any input order.
A 2D point `p` lands in world space at
`plane.origin + plane.xAxis * p.x + plane.yAxis * p.y`, and `plane.zAxis` is the
extrusion direction.

## 2. Primitives (`Primitives`)

All centred on the origin, axis along +Z where the shape has one, watertight,
outward wound, single shell.

| Function | Shape | Notes |
|---|---|---|
| `box(length:width:height:)` | x = length, y = width, z = height | volume exactly `l·w·h`, 12 triangles |
| `cylinder(radius:height:segments: = 48)` | +Z axis | vertices **on** the circle, so volume is the inscribed n-gon (−0.14 % at 48) |
| `cone(bottomRadius:topRadius:height:segments: = 48)` | frustum; radius 0 = apex | volume `π·h/3·(r1²+r1r2+r2²)`; both radii 0 → empty |
| `sphere(radius:segments: = 32)` | UV sphere, `max(8, segments/2)` bands | −0.6 % volume at 32 slices |
| `torus(majorRadius:minorRadius:segments: = 48, tubeSegments: = 24)` | ring in the XY plane | volume `2π²Rr²` |
| `wedge(length:width:height:)` | right-triangular prism | full height on −X, zero height at +X; volume `l·w·h/2` |

## 3. Booleans (`CSG`)

`CSG.union(a, b)`, `CSG.subtract(a, b)`, `CSG.intersect(a, b)` — polygon-BSP
solid booleans in the classic "convex polygons split by a plane, front/back/
coplanar case analysis, `all polygons` BSP build, clip/invert cascade" style.

* Plane classification tolerance: **1e-6 mm**.
* Empty operands: `union(x, ∅) = x`, `union(∅, x) = x`, `subtract(x, ∅) = x`,
  `subtract(∅, x) = ∅`, `intersect(x, ∅) = intersect(∅, x) = ∅`.
* Coplanar faces are resolved by facing direction, so the common CAD cases work:
  a box resting exactly on another box's top face, a cylinder whose end cap is
  flush with a face, two parts touching face to face (the doubled face is merged
  away rather than left in the result).
* Results are `cleaned()` (no zero-area triangles) and pass through a
  **T-junction repair** pass so `Mesh.isWatertight` holds. The repair only
  subdivides triangles; it never moves or deletes surface.
* Winding is checked at the end: a result with negative signed volume is flipped.

Robustness ladder (`CSG.perform`): if a boolean returns an empty mesh where the
operands make that impossible, it is retried at 1e-4 then 1e-3 tolerance, then
with the second operand nudged by 1.37e-4 mm and −3.71e-3 mm, and only then falls
back to a containment-based answer (`CSG.fallback`):

| Op | Last-resort fallback |
|---|---|
| union | containing solid, else both surfaces merged (non-manifold but never empty) |
| subtract | empty if `b` swallows `a`, else `a` unchanged |
| intersect | the contained solid, else empty (treated as disjoint) |

Containment is decided by ray-casting (`MeshProbe.contains`) on up to 24 triangle
centroids of the inner solid.

### Known limitations

* **Cost**: BSP booleans are super-linear in polygon count. A 48-segment
  cylinder against a box is ~0.02 s; a full thread ridge (≈2 000 triangles)
  unioned with a shank is ~0.7–1.1 s in a **debug** build. Keep `segments` low
  for script-time unions of thread-like geometry.
* Splitting may introduce extra edges (a face cut by an extended plane) — the
  surface is unchanged, but triangle counts exceed the theoretical minimum.
* Non-closed (open) input meshes are not supported: booleans assume closed
  solids, exactly like the reference implementation.
* The BSP tree depth is capped at 128; past that, polygons stay unsplit in a
  leaf (still correct, just less partitioned).

## 4. Sketches (`Sketch`)

```swift
public struct Sketch { public var loops: [[Vec2]]; public var plane: Plane }
```

Constructors (static): `rectangle(width:height:)` (centred),
`circle(radius:segments: = 64)`, `ellipse(radiusX:radiusY:segments: = 64)`,
`polygon(_ points: [Vec2])` (any simple polygon, winding normalised),
`regularPolygon(radius:sides:majorRadius: = true)` (`true` = circumradius,
`false` = inradius, i.e. half the across-flats distance),
`slot(width:height:)` (stadium, overall width × height; swapped to upright when
`height > width`, 16 segments per semicircle),
`roundedRectangle(width:height:radius:)` (radius clamped to
`min(width, height)/2`, 8 segments per corner).

Instance: `addHole(_:)`, `subtracting(_:)` (alias), `translated(x:y:)`,
`rotated(degrees:)` (CCW), `scaled(_:)` (negative factor mirrors and
re-normalises winding), `on(_ plane:)`, plus `area` and `isValid`.

Triangulation of the 2D region (outer minus holes) is ear clipping after
**hole bridging**: each hole's right-most vertex is connected to the nearest
fully visible outer vertex (visibility = no boundary crossings, no vertex on the
bridge, midpoint inside the region). Degenerate remainders fall back to clipping
the most convex corner, so the clipper always terminates.

## 5. Solid operations (`SketchOps`)

### `extrude(_:amount:taperDegrees:)`

Extrudes along `sketch.plane.zAxis` from the sketch plane. `amount` may be
negative (extrudes behind the plane; winding is fixed up accordingly). Both caps
are triangulated with holes. `taperDegrees` scales the far loop about the outer
loop's centroid by `1 − amount·tan(θ)/R` (`R` = largest centroid→outer-point
distance); positive angles shrink the far end, 45° over `amount == R` collapses it
to a point, factors below 1e-9 are snapped to 0. Holes are scaled about the same
centroid, so taper is a uniform scale, not a true wall-thickness offset.

### `revolve(_:degrees: = 360, segments: = 64)`

Revolves about the sketch plane's **local Y axis** (the line `x = 0`). The
profile must lie at `x >= 0`; negative x is clamped to 0 so the mesh stays
closed. `degrees` may be negative. Full turns are closed with no caps; partial
turns are capped at start and end. Steps = `segments` for a full turn,
proportionally fewer (≥ 2) for partial turns. Pappus: a profile of area `A` at
centroid distance `d` gives `2πdA`.

### `sweep(profile:along:closedPath: = false)`

Sweeps the profile along a polyline using rotation-minimising frames
(minimal rotation between consecutive mitred tangents). The profile's plane is
assumed perpendicular to the first path segment; the plane's `xAxis` seeds the
first frame (a plane normal pointing backwards mirrors the profile in local y).
Open paths get flat caps at both ends; `closedPath: true` joins the last point
back to the first and adds no caps. Limitations: no self-intersection detection,
no profile scaling in bends, 180° path reversals twist the profile, and a
non-planar closed path can carry a seam twist.

### `thread(majorRadius:minorRadius:pitch:length:segments: = 48)`

A helical ridge solid standing on z = 0 along +Z. The cross-section is a
trapezoid spanning `minorRadius` (root) → `majorRadius` (crest, outside diameter
`2·majorRadius`) and, axially, `±0.5·pitch` at the root narrowing to `±0.25·pitch`
at the crest — so consecutive turns never touch. It is swept along the helix
`z = pitch·θ/2π` for `θ ∈ [0, 2π·length/pitch]` (one turn per pitch) and capped
with the section at both ends. Because the section is centred on the helix, the
solid overshoots by a quarter pitch at each end: bbox z ∈
`[−0.25·pitch, length + 0.25·pitch]`. That is the intended pre-trim shape; the
script layer unions it with a shank cylinder of `minorRadius`.

## 6. Mesh convenience (`MeshOps.swift`)

`rotated(axis:degrees:)`, `scaled(_ s: Vec3)` (negative components mirror and
flip winding automatically), `mirrored(axis:)` (reflection through the origin
plane perpendicular to `axis`, winding flipped → still outward), 
`translated(x:y:z:)` (alongside the pre-existing `translated(_ offset:)`),
`united(_:)`, `subtracted(_:)`, `intersected(_:)`, `size`,
`centeredXY()` (bbox centred in XY, z untouched), `centered()` (bbox centred on
all three axes — extra helper added for the script layer), and

**`baseAtZ(_ z: Double = 0)` — the canonical "rest on the build plate" helper**:
translates so bbox `min.z == z` *and* the part is centred on the origin in X and
Y. Every script that produces a part ends with `.baseAtZ()`.

## 7. Export / import

### STL (`STLExport`, `STLImport`)

* `STLExport.binaryData(_:)` — 80-byte header `"Pangrupa binary STL"` (zero
  padded), u32 LE triangle count, 50 bytes per triangle (unit normal, three
  vertices as f32 LE, u16 attribute = 0).
* `STLExport.write(_:to:)` — writes those bytes to a file URL.
* `STLImport.load(_:)` — ASCII/binary detection: the first 512 bytes, left
  stripped, must start with `solid` **and** contain `facet` within those 512
  bytes, otherwise the file is parsed as binary. Binary normals are ignored and
  recomputed from the vertices.
* Errors are `STLError.message(String)`; `description`, `localizedDescription`
  and `String(describing:)` all return the exact strings:

| Condition | Message |
|---|---|
| binary shorter than 84 bytes | `binary STL too short to hold a triangle count` |
| declared count exceeds the data | `corrupt binary STL (declared N triangles, room for M)` |
| zero triangles (binary) | `STL contains no triangles` |
| ASCII with no `vertex` records | `ASCII STL contains no vertices` |
| ASCII vertex records not a multiple of 3 | `ASCII STL vertex count N is not a multiple of 3` |
| ASCII non-numeric coordinate | `ASCII STL has non-numeric vertex coordinates` |

`N` in the vertex-count message counts `vertex` **records** (a `vertex` line is
one vertex). A record with fewer than three numbers or a non-finite token is
reported as non-numeric.

### GLB (`GLBExport.data(_:)`)

glTF 2.0 binary: `glTF`, u32(2), u32 total length; JSON chunk padded with
**spaces to a 32-byte multiple**; BIN chunk zero-padded to 4. One mesh, one
primitive, two accessors — indices (5125 SCALAR, min `[0]`, max `[3n−1]`,
bufferView 0 at offset 0, 12n bytes) and POSITION (5126 VEC3 with min/max,
bufferView 1 at offset 12n, 36n bytes); buffer byte length 48n. By default
there is no node transform: the frame stays Z-up millimetres for the CLI and
desktop. Local browser downloads opt into `applyGLTFWorldTransform: true`,
adding a single glTF node matrix mapping `(x, y, z)` to `(x, z, −y) / 1000`
in metres, Y-up. This preserves winding and leaves accessor bounds and raw
positions in model space. JSON key order is fixed, so the same mesh and option
give byte-identical output.

### Local STEP downloads (`FacetedSTEP.data(_:byteLimit:)`)

Local writes AP214 `FACETED_BREP_SHAPE_REPRESENTATION` in mm, Z-up. Neighboring
loops share `CARTESIAN_POINT` identities on the kernel's 1 nm welding grid.
Each `FACE_SURFACE` references a plane and each connected shell becomes a solid.
The writer preserves `Double` coordinates and rejects open, non-manifold,
inconsistently oriented or inward-facing shells (including enclosed voids)
instead of treating them as filled solids. It does not test self-intersections.
The legacy writer below keeps its original byte format for existing callers;
its plain `FACE` records can import as empty geometry in CAD readers.
### STEP (`STEPExport.data(_:name: = "model")`)

ISO-10303-21 AP214, `FACETED_BREP`:

* `HEADER` with `FILE_DESCRIPTION(('Pangrupa faceted brep'),'2;1')`,
  `FILE_NAME` (fixed timestamp `1970-01-01T00:00:00` for determinism, so exports
  are reproducible) and
  `FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'))`.
* `DATA` boilerplate: `APPLICATION_CONTEXT`,
  `APPLICATION_PROTOCOL_DEFINITION`, `PRODUCT_CONTEXT`, `PRODUCT(name)`,
  `PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE`,
  `PRODUCT_DEFINITION_CONTEXT`, `PRODUCT_DEFINITION`, `PRODUCT_DEFINITION_SHAPE`,
  mm/radian/steradian units (`SI_UNIT(.MILLI.,.METRE.)`), an uncertainty measure
  and the 3D geometric representation context.
* Per triangle: 3 `CARTESIAN_POINT`, 1 `POLY_LOOP`, 1 `FACE_OUTER_BOUND`
  (`,.T.`) and 1 `FACE`; all faces listed in a `CLOSED_SHELL`, wrapped in
  `FACETED_BREP(name, …)`, placed in a `SHAPE_REPRESENTATION` with an
  `AXIS2_PLACEMENT_3D`, linked through `SHAPE_DEFINITION_REPRESENTATION`.
* Coordinates are written with six decimals (1 nm resolution) and always carry
  a decimal point; non-finite input is written as `0.000000`, so `NaN`/`inf` can
  never leak into the file.
* Built into one preallocated byte buffer: 100 000 triangles export in well
  under a second (≈ 32 MB of text, ~320 bytes per triangle).

## 8. Script-facing semantics (what the script layer relies on)

```swift
let plate = Sketch.rectangle(width: 60, height: 40)
    .addHole(Sketch.circle(radius: 5, segments: 48).translated(x: -18, y: 0).loops[0])
let part = SketchOps.extrude(plate, amount: 5).baseAtZ()      // rests on z = 0

let block = Primitives.box(length: 30, width: 30, height: 30)
    .subtracted(Primitives.cylinder(radius: 6, height: 40))   // 12 mm through bore

let shank = Primitives.cylinder(radius: 4, height: 10).baseAtZ(0)
let ridge = SketchOps.thread(majorRadius: 5, minorRadius: 4, pitch: 2, length: 10)
let screw = shank.united(ridge).baseAtZ()
```

Rules the scripts may depend on:

1. `shape + shape`, `shape - shape`, `shape & shape` map straight onto
   `CSG.union/subtract/intersect`, and every result is cleaned, outward wound and
   watertight.
2. A boolean with an empty operand follows the identity table in §3 — a script
   that builds an empty list of cutters does not destroy its part.
3. `baseAtZ()` is the only placement a script needs: it puts the part on the
   plate (bbox `min.z == z`) and centres it in XY.
4. Extrusions start on the sketch plane and grow along its normal; negative
   amounts extrude behind the plane. `revolve` always uses the sketch's local
   `x = 0` line as the axis.
5. Tessellation defaults (48 segments for cylinders/cones/threads, 64 for sketch
   circles, 32 for spheres) are a speed/accuracy compromise: expect ~0.15 %
   under-volume on curved primitives, and use higher `segments` when a script
   needs tighter volume checks.

## 9. Precision, rounding and cross-references

The kernel and the analysis/rendering profile (`docs/rendering.md` §3, owned by
the imaging worker) use compatible but distinct grids — neither doc should be
read without the other:

| Layer | Grid / rounding |
|---|---|
| Kernel geometry (`Mesh.volume`, `surfaceArea`, `signedVolume`, `bbox`) | exact `Double` arithmetic, **no rounding at all** |
| Kernel topology (`PointKey`, `EdgeKey`, `Mesh.isWatertight`, `Mesh.componentCount`) | coordinates quantised to **1e-6 mm (6 dp)**; two points are the same vertex when their quantised keys match |
| CSG plane classification | **1e-6 mm** front/back/coplanar tolerance (coarsened to 1e-4 / 1e-3 mm on the retry ladder) |
| T-junction repair | a vertex within **1e-6 mm** of a triangle edge counts as lying on it |
| STL binary export | little-endian **f32** per coordinate (plus the stored unit normal as f32), `-0.0` and non-finite normalised to `0` |
| GLB export | **f32** positions; accessor `min`/`max` are computed from the f32 values so they bound the buffer exactly |
| STEP export | fixed point with **6 decimals** (1 nm), always with a decimal point |
| `MeshProfiler` / `MeshPromptBlock` (`docs/rendering.md`) | `MeshStats` floats rounded to **4 dp**; section loop vertices emitted at **3 dp**; prompt-block numbers via `n2` (2 dp, trailing zeros trimmed); vertex dedup since the profile reuses the same **6 dp** quantisation as `PointKey` |

The 6 dp quantisation is the shared contract: a mesh that is watertight by
`PointKey` in the kernel is watertight in the profile, and the 3 dp / 4 dp values
are presentation rounding applied only at the profiling boundary — never stored
back into a mesh. Units (mm), frame (right-handed, Z-up), winding (CCW outward)
and the centring/`baseAtZ` convention from §1 apply equally to the profile, the
renderer and the exporters; the renderer's `OrbitCamera` also treats +Z as up
(`docs/rendering.md` §2).

## 10. Display-only guides (`Guide`, `GuideRaster`)

A `Guide` is an annotation in the same millimetre world frame as the mesh: a
flat list of `GuideSegment`s (two points in mm plus a `strong` flag for a
primary stroke; `false` is a lighter extension/witness line), a `GuideKind`
(`.line`, `.dimension`, `.box`) and an optional label with the world point it
is centred on and the world direction it follows.

**The one invariant: a guide never enters a mesh.** `Guides` only ever returns
`Guide` values; there is no API that turns a guide into triangles, and no
exporter reads one. `STLExport`, `STEPExport` and `GLBExport` take a `Mesh`, so
the same script with and without guides exports byte-identical files and gives
identical `MeshFigures` — asserted in `GuideExportTests`.

### Construction (`Guides`)

| Call | Result |
|---|---|
| `Guides.line(from:to:label:)` | one strong segment, no label anchor unless a label is given |
| `Guides.dimension(from:to:offset:label:)` / `shift:` | extension lines (gap `min(1 mm, 0.4·offset)`, overshoot `min(1.5 mm, 0.25·offset)`, light), the dimension line (strong), 45° ticks of half-length `clamp(0.035·length, 0.5, 2.2)` mm at both ends; label `%.1f mm` unless given |
| `Guides.box(at:size:label:)` | 12 strong edges of a wireframe cuboid; label anchor is the centre of the top face |
| `Guides.dimensions(for:offset:)` | the X, Y and Z dimensions of a `BBox`: X along the front-bottom edge shifted toward −Y, Y down the +X/front edge shifted toward −Z, Z up the +X/front corner shifted toward +X |

`perpendicular(to:)` is the offset side: `+X` for a vertical segment, and for a
horizontal one `Z × dir` (90° counter-clockwise seen from +Z). `offset` defaults
to `Guides.defaultDimensionOffset` (10 mm).

### Raster pass (`GuideRaster`)

`GuideRaster.paint(guides:width:height:colour:alpha:backdrop:silhouette:project:pixels:)`
runs **after** the solid, field, grid and vignette, directly on the RGBA frame:

* Every segment is an antialiased capsule (per-pixel max, so overlapping
  strokes of the layer never double-darken); strong strokes are
  `max(1.5, min(w,h)/420)` px wide at full strength, light strokes 62 % of that
  at 0.62 strength.
* Labels use a built-in 5×7 bitmap glyph set (digits, `.`, `,`, `m`, `M`, `×`,
  `-`, space; 6-column advance) — no font file, no text engine. Unsupported
  characters are skipped, so a label still shows its numbers. The unit `m` has
  its arches joined on the top row (`#####` over `# # #`) so `mm` does not read
  as a comb once the strokes are two pixels wide; `M` is full height. Glyph
  height is `max(1, 0.034·min(w,h))` px (the **shorter** side: the viewport
  panel is tall and narrow, and a height-scaled label would swamp the canvas;
  3.4 % keeps a glyph stroke over two pixels wide), 4×4 supersampled, rotated to
  the label direction and kept upright (a ±5° dead band around vertical
  preserves the CAD bottom-to-top reading direction and keeps the label on its
  own side of the line).
* `silhouette` is the solid's projected bounding-box corners; `convexHull` turns
  them into an outline and `rectOverlapsHull` (separating-axis test) keeps a
  label off it. `ViewportRenderer` passes the eight corners of `mesh.bbox`.
* Label placement, in order:
  1. A **dimension** label is centred on its line's midpoint, lifted by
     `max(4, 2.2·scale)` mm above the line, on the side of the line that is
     clear of the solid (`labelLayout(…, side:)` — the flip side is tried
     first; when both sides touch the outline the farther one from the
     outline's centre wins).
  2. A **box** label is centred over the box's own projected extent and sits
     just above its topmost point, not on its top face.
  3. A dimension whose projected line is **shorter than its own label** (a
     strongly foreshortened axis) carries the label just beyond one end of the
     line — the CAD "outside" placement — picking an end that is clear of the
     outline and of every strong stroke (Liang–Barsky against the text box in
     the label's own frame, `crosses(_:_:)`).
  4. The label is clamped inside the frame, then stepped outward along its own
     normal (up to 8 steps of `textHeight + 3`) until it crosses no strong
     stroke, touches no outline and overlaps no already placed label. If no
     clear spot exists inside the frame the label falls back to its preferred
     place; it is dropped only when that would overprint another label. A free
     label on a plain guide line stays on its line (it is annotation *on* it).
* **Two colours, two roles.** `colour` is the line colour — the theme's clay
  `accent` — and paints every stroke. `textColour` is the label ink — the
  theme's `text` (espresso in light, sand in dark) — and paints the glyphs;
  clay on sand is a mid-tone (2.48:1) and cannot carry small text. Omitting
  `textColour` falls back to `colour` (single-colour callers and tests).
* `backdrop` is the viewer field colour: the text coverage is dilated by one
  pixel and painted in that colour at 0.72 × alpha first, so the ink glyphs stay
  legible over the lit solid as well as over the field.
* Both channels are composited at 0.96 × alpha, strokes first and glyphs on top;
  with `guides` empty or `alpha == 0` the function returns without touching a
  pixel.

The pass is deterministic: same guides, same camera, same frame. Cost is one
pass per guide over its own screen box plus a full-frame composite pass; the
label declutter is O(labels²) in a handful of labels.
