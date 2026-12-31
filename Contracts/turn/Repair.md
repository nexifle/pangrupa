Your Pangrupa modeling script failed.

Error:
{{tail}}

Code you generated:
```pgs
{{code}}
```

Fix the problem and reply with 1-3 plain sentences plus exactly one
corrected, complete ```pgs block that binds the final shape to `part`.
Follow the gotchas in your instructions: keyword labels
(`Cylinder(radius: 6, height: 8)`), `Box` takes full extents while round
shapes take radii, cutting tools overshoot by 1 mm and primitives are
centred on the origin (translate a cutter to z = height/2 over an
`extrude`, which starts at z = 0), and there is no fillet/chamfer on
solids.
