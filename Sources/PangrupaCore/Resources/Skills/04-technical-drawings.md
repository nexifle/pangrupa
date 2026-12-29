# Technical drawings and datasheets

- Symbols: `Ø` diameter (NOT radius — halve it), `R` radius (use as-is),
  `M3`/`M4`/`M5` threaded, `⌵` countersink, `⌴` counterbore.
  `4× Ø6.6 THRU` = 4 holes × 6.6 mm diameter × through the whole part.
- Dashed lines are hidden internal features (holes, pockets, bores);
  centerlines mark hole centres and symmetry axes. A circle drawn as two
  concentric circles in one view plus an angle callout in a section view is a
  countersunk hole; two concentric circles with a depth callout is a
  counterbore.
- Cross-check every feature in at least two views (front/top/side or a
  section) before trusting it. A feature that appears in only one view is
  usually a callout on the other view.
- Printed callouts are the real part in millimetres. Never scale a number by
  the drawing scale, and never prefer a pixel measurement over a printed value.
- If the message contains an extracted section-outline text block (the
  `[Uploaded STL mesh …]` analysis, a `Reference datasheet …` block, or a
  `z=<offset>: (x, y) -> (x, y) -> … [closes]` outline), its vertices ARE the
  section outline. Build the 2D profile from exactly those points with
  `Polygon([[x, y], …])` and extrude it; do not re-trace the drawing from the
  picture and do not add, drop or straighten edges.
- A datasheet drawing usually shows a CROSS-SECTION profile plus a length.
  The part is: the closed 2D profile, extruded along the given length. With
  section outlines given at several offsets (e.g. `z=0.75`, `z=2.25`, …) use
  the outline at the offset that matches the profile you need and scale with
  ONE factor: pair the outline's LONGEST bounding-box side with the LARGEST
  dimension callout for that view.
- Features that repeat along the length (tapped holes, slots, ribs) are 3D:
  add them AFTER extruding, e.g. subtract `Cylinder(radius: r, height: L + 2)`
  at each position from the callouts.
- FIRST, before the code block, output a `Profile walk:` list: each straight
  edge of the section outline in order (clockwise) as `(x, y) -> (x, y)`,
  each with the callout that justifies it. Use the labelled callout values,
  not guesses.
- For an unlabelled callout you cannot place, state the assumption explicitly
  in the reply ("assuming the 12 mm slot is centred on the plate").
- Do NOT invent edges that are not in the drawing. If you cannot trace the
  section outline, say so in 1-3 sentences and emit no code block.
- Self-check after each boolean: the volume must change; a no-op cut means the
  tool missed the body — recheck datum alignment.

## Worked example — countersunk screw hole

Two concentric circles (outer Ø8, inner Ø4.4) with a 90° callout in a 6 mm
plate: the through hole is the inner circle's radius, the countersink is a cone
from the outer radius down to the inner radius at the top face, depth =
R − r = 1.8 mm for a 90° included angle.

```pgs
let plate = Box(40, 30, 6)       // top face at z = 3
let hx = 12                      // hole position, from the drawing's callouts
let hy = 8
let r = 2.2                      // Ø4.4 through hole
let R = 4.0                      // Ø8 countersink at the top face
let hole = Cylinder(radius: r, height: 8).translated(x: hx, y: hy, z: 1)  // overshoots both faces
let sink = Cone(bottomRadius: r, topRadius: R, height: R - r)
    .translated(x: hx, y: hy, z: 3 - (R - r) / 2)   // wide end flush with the top face
let part = (plate - hole - sink).baseAtZ()
```

(Substitute the real hole positions from the drawing's callouts; the numbers
above place one countersunk hole 12 mm and 8 mm from the centre.)
