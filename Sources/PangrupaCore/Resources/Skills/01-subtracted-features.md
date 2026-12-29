# Subtracted features: holes, cutouts, pockets, slots

Every subtraction in the script must be a named, commented feature, and the
reply must list each one (e.g. "sound port: 1.0 mm radius cylinder through the
top face").

- A "hole" in the user's words means ANY removed volume they can see: a drilled
  cylinder, a cutout, a pocket, a slot. Never assume it maps to the feature the
  conversation named earlier — check the annotated image; the feature the user
  marks is the feature to remove.
- Cut clean: make the cutting tool OVERSHOOT the material by at least 1 mm on
  every face it passes through, so no coincident faces or zero-thickness
  slivers remain. A through hole in a 5 mm plate is
  `Cylinder(radius: r, height: 5 + 2)` translated so it sticks out both faces;
  if the tool is built centred on the origin, `Box`/`Cylinder` heights larger
  than the body do that automatically.
- A pocket (partial depth) uses a tool SHORTER than the body, positioned from
  the face it opens on — state its depth in the reply.
- A slot is a `Slot(width, height)` profile extruded and subtracted, or a box
  with `RoundedRectangle` ends; oversize the cut through the material the same
  way.
- When the user says "no hole" / "solid": remove ALL interior subtractions from
  the previous script, not just the one you think they mean, unless they named a
  specific feature to keep. Then say in the reply that the subtractions were
  removed.
- Booleans run on triangle meshes: subtract closed solids only, avoid tools that
  end exactly on a face, and avoid a tool that only touches the body along an
  edge or a single vertex (it may remove nothing).
- Self-check: after each subtraction the volume must drop. If a cut changes
  nothing, the tool missed the body — recheck its translation.
