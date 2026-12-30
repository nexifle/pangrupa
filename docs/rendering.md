# Rendering and mesh-analysis conventions

Implementation: `Sources/PangrupaGeometry/PNG.swift`, `MeshRaster.swift`, `MeshProfile.swift`.
No external imaging dependency: the PNG encoder (fixed-Huffman deflate + LZ77, zlib wrapper,
CRC-32 per chunk, Adler-32 per stream) is pure Swift.

## 1. Orthographic analysis views (`MeshRaster.orthographicViews`)

These are the four thumbnails embedded in a mesh profile and sent to the LLM. They follow the
analysis contract exactly — no colour, no anti-aliasing, no z-buffer.

| | forward `f` (into the scene) | world up | screen right `r` | screen up `u` |
|---|---|---|---|---|
| front | `(0, 1, 0)` | `(0, 0, 1)` | `+x` | `+z` |
| top | `(0, 0, −1)` | `(0, 1, 0)` | `+x` | `+y` |
| right | `(−1, 0, 0)` | `(0, 0, 1)` | `+y` | `+z` |
| iso | `(−cos25°·cos30°, −cos25°·sin30°, −sin25°)` | `(0, 0, 1)` | derived | derived |

* Basis: `r = normalize(f × up)`, `u = r × f`.
* Projection: orthographic, `px = v·r`, `py = v·u`; screen y is flipped so world up points up
  the image.
* Fit: `span = max(projected width, projected height)` clamped to `>= 1e-9`;
  `scale = size · 0.9 / span` (size default 512) → the part fills 90 % of the frame, 5 % margin
  per side, centred on both axes.
* Background: pure white `(255, 255, 255)`.
* Faces: backface culling only — kept when `normal · f < 0` (zero-length normals skipped).
  Flat greyscale shading `g = int(145 + 110 · clip(normal · light, 0, 1))`,
  `light = normalize(0.7·u − 0.5·f)`, so `g ∈ [145, 255]`.
* Depth: painter's algorithm — mean `v·f` per triangle, drawn far → near (no z-buffer).
* Fill: scanline polygon fill on pixel centres, no anti-aliasing, no edge/outline pass.
* Output: `size × size` RGB PNG (colour type 2), returned as `[Data]` in the order
  front, top, right, iso. `MeshProfile.renders` holds the same four images as bare base64
  strings (no `data:` prefix).

## 2. Viewport orbit render (`MeshRaster.render`)

The interactive 3D viewport, tuned to look like a CAD preview rather than a diagnostic image.

* `OrbitCamera`: `azimuthDegrees` (around +Z, 0 = camera on +X), `elevationDegrees` (from the XY
  plane, clamped to ±89.9°), `zoom` (1 = fit), `target` (orbit centre), `fieldOfViewDegrees`
  (vertical). World is Z-up.
* Camera position: `eye = target + distance · dir(azimuth, elevation)`, where
  `distance = radius / min(tan(fov/2), tan(fov/2)·aspect) · 1.08 / zoom` and `radius` is the
  largest distance from `target` to a bbox corner, so the whole mesh fits at `zoom = 1`.
* Basis: `forward = normalize(target − eye)`, `right = normalize(forward × worldUp)` (falls back
  to world up `(0,1,0)` when looking straight down/up), `up = right × forward`.
* Perspective projection: `focal = (pixelHeight/2) / tan(fov/2)`; screen coordinates from
  view-space `x/z`, `y/z`, y flipped. Triangles are clipped against a near plane before
  projection (Sutherland–Hodgman, single plane) and fan-triangulated, so the camera can be
  zoomed into the solid without holes.
* Depth: z-buffer of view-space depth per pixel (nearest wins), perspective-correct via
  interpolated `1/z`.
* Shading: flat per triangle. Two-sided — the normal is flipped toward the eye when it points
  away, so open meshes shade correctly. `lum = 0.26 + 0.70·max(0, n·key) + 0.28·max(0, n·fill)
  + 0.16·max(0, n·half)^28` with the key light near the camera (`−f·0.8 + u·0.55 + r·0.30`) and
  the fill light from the opposite side; the final colour is `baseColor · lum`, clamped.
* Edges (`RenderStyle.showEdges`): projected 1 px lines for (a) crease edges between adjacent
  triangles whose unit normals differ by more than 20°, (b) open boundary edges, and
  (c) silhouette edges where the two adjacent faces face opposite sides of the camera. Drawn
  with a small depth bias toward the camera so they win the depth test. Edges are ordered
  deterministically, so renders are byte-identical across runs.
* Anti-aliasing: `supersample = 2` renders at 2× resolution and box-downsamples 2×2 (lines are
  drawn at the matching thickness). `supersample = 1` disables it.
* `RenderStyle` defaults: dark slate background `(0.106, 0.114, 0.129)`, cool grey-blue base
  colour `(0.62, 0.71, 0.82)`, near-black edges, `showEdges = true`, `supersample = 2`.
* Output: `width × height` RGBA PNG (colour type 6).
* Empty mesh: returns the plain background (no crash).

## 3. Mesh analysis profile (`MeshProfiler`, `MeshPromptBlock`)

* `MeshStats` floats are rounded to 4 dp (half away from zero, `-0.0` normalised to `0.0`).
  `vertices` counts unique vertices after quantising coordinates to 6 dp; `watertight` requires
  every undirected edge of that deduped graph to occur exactly twice (false when there are no
  edges, including self-edges of collapsed triangles); `components` is the union-find count of
  the same graph. An empty mesh yields all-zero stats, `watertight: false`, `components: 0`.
* `sections` is always 8 entries: six `z` planes at `zmin + (i + 0.5)(zmax − zmin)/6`
  (1/12 … 11/12 of the extent, never on the bbox faces), then `x` and `y` at mid-extent.
  Plane-local 2D components: `x → (y, z)`, `y → (x, z)`, `z → (x, y)`. Offsets are reported to
  4 dp.
* Loops: crossing triangles give two hits quantised to 4 dp (the stitching grid); segments are
  chained by undirected DFS for the longest closed cycle from each start segment in both
  directions with a 20000-step budget per walk; segments that can never close a cycle are
  dropped one at a time. Per section the loops are sorted by 2D bbox area descending, capped at
  3, then simplified: RDP 0.05 (re-run at 0.2 on the original chain when more than 201 points
  remain), drop the closing repeat, drop vertices within 0.05 of the line through their cyclic
  neighbours, drop the loop when fewer than 3 points remain, thin by stride to at most 200
  points, emit 3 dp. `loops` may be `[]`.
* `MeshPromptBlock.format(name:profile:maxChars:)` emits the exact block described in the
  analysis spec: header, `Mesh:` line (comma-grouped triangle count, `1 body` / `N bodies`,
  `watertight` / `not watertight`, `n2`-formatted volume and area), optional `Faces:` line (only
  when `stats.faceTypes` is present, canonical order plane, cylinder, cone, torus, sphere,
  bspline, singular at 1, `torus → tori`), `Bounding box:` line, the section intro plus one
  line per loop (`z=2.5: (1.0, 0.0) -> … -> [closes]`), then the footer. `n2` = 2 dp with
  trailing zeros trimmed to at least one decimal and thousands separators on the integer part.
  The section block (intro + loop lines) is capped at `maxChars − len(header) − len(footer)`,
  and dropped sections are counted in `[N later sections omitted]`.

## 4. Known limitations

* **Section plane through a ring of vertices.** When a cut plane passes exactly through a ring
  of mesh vertices (for example `y = 0` on an axis-aligned UV sphere whose meridians sit on
  `y = 0`), the triangles that merely touch the ring produce two coincident hits and are dropped
  by the spec rule (`hits[0] != hits[1]` after 4 dp quantisation). The remaining segments can
  form an open chain instead of a closed loop, and only closed loops are reported — so that
  section comes back with `loops: []`. This is inherent to the specified rule, not an
  implementation choice; the same mesh and plane produce the same result in the reference.
  Sections whose plane is in generic position (all normal CAD tessellations) close normally.
* **Non-finite geometry.** Triangles with NaN / infinite coordinates are ignored by the
  profiler and the rasteriser (so stats, sections and renders never trap).
* **Chaining bounds.** Each walk is limited to 20000 steps (spec). In addition the search is
  capped at 256 loops per section (the spec keeps 3 after sorting by area) and at 60 M explored
  steps per section, so pathological meshes cannot hang the analyzer. Closed loops are found
  longest-first, so the cap only bites when a single plane has hundreds of loops.
* **Empty mesh.** `MeshProfiler.profile(.empty)` returns all-zero stats, `watertight: false`,
  `components: 0`, eight sections with `loops: []` and four plain white renders; the prompt
  block still renders header + footer.
* **PNG scope.** The encoder emits a single fixed-Huffman deflate block (no dynamic Huffman),
  which is valid for any input; Pillow and `zlib` read every file we produce. `PNGDecode` inflates
  stored, fixed-Huffman and dynamic-Huffman blocks (BTYPE 0/1/2). A reserved block type or a
  malformed dynamic header is `invalidStream`; everything else outside the scope (preset
  dictionary, bit depth other than 8, colour types other than RGB/RGBA, interlacing) is
  `unsupported`.

## 5. Verification

* `Tests/PangrupaGeometryTests/PNGTests.swift` — signature/chunk layout, per-chunk CRC and
  Adler-32 (including corruption detection), RGBA and RGB round trips, flat, gradient and
  random-data images, 1×1 and zero-sized requests.
* `Tests/PangrupaGeometryTests/PNGDynamicHuffmanTests.swift` — dynamic-Huffman inflate: a
  Pillow-written PNG decoded pixel-exact, stored + fixed + dynamic blocks in one stream, the
  16/17/18 repeat codes, a maximum-length match at a far distance, and refusal of reserved block
  types, truncated or over-subscribed headers and blocks without an end-of-block code.
* `Tests/PangrupaUITests/PaletteShareTests.swift` — measures ΔE*ab nearest-anchor
  shares for both [desktop fixture sets](../Tests/PangrupaUITests/PaletteFixtures/README.md).
  The historical §8 rail bands apply only to the archived layout. Glass frames
  check rendered title contrast and theme polarity instead.
* `Tests/PangrupaGeometryTests/MeshRasterTests.swift` — background/centre pixels, determinism,
  supersampling, 5k triangles at 400×300, empty mesh, camera edge cases, four valid
  orthographic PNGs, greyscale 145…255 centre, 90 % fit with 5 % margins, backface culling.
* `Tests/PangrupaGeometryTests/MeshProfileTests.swift` — cube 20 mm stats (12 triangles, 8
  vertices, volume 8000, area 2400, watertight, 1 component), eight sections with the exact
  offsets and 20×20 loops, RDP/collinear/stride behaviour, chaining, 3-loop cap and ordering,
  render base64, JSON key names, prompt-block header/footer/cap and the `n2` rules, empty mesh.
* The encoder output was additionally cross-checked out-of-tree with Python `zlib` and Pillow
  (CRCs, zlib stream, pixel-for-pixel equality for RGB and RGBA images).
