# Pangrupa Modeling Script

Pangrupa's language model writes a small, statically checked modelling script.
The script is executed by a pure-Swift interpreter on top of Pangrupa's own
geometry kernel; nothing outside the process runs. This document is the
contract for that language: the interpreter, the system prompt and the tests
all follow it.

File extension: `.pgs`. The final solid is whatever is bound to the variable
named `part`.

## 1. Lexical shape

- Line comments `// …`, block comments `/* … */`.
- Numbers: `12`, `1.5`, `.5`, `1e-3`.
- Strings: `"text"` with escapes `\" \\ \n \t` (`\r` is not an escape).
- Booleans: `true`, `false`.
- Identifiers: ASCII letters, digits and `_`, starting with a letter or `_`.
- Statements end at newlines or `;`. Braces `{ }` group blocks.
- Newlines are ignored inside `( … )` and `[ … ]`, so argument lists and array
  literals may span lines. A newline also continues the previous expression
  when the next line starts with `.` (method chaining) or with one of
  `+ * / % & && || == != < <= > >=`. A leading `-` always starts a new
  statement, because it is unary minus — keep it on the previous line:

  ```
  let part = Box(20, 10, 5)
      .translated(z: 5)
      .rotated(z: 45)
  ```
- Operators: `+ - * / %`, `== != < <= > >=`, `&& || !`, `&`, `..<`, `...`, `=`.
- Indexing `items[0]`; member access and method calls `shape.rotated(z: 90)`.

## 2. Statements

```
let radius = 6                 // immutable binding
var count = 0                  // mutable binding
count = count + 1              // assignment to a var
if count > 2 { … } else { … }
for i in 0..<4 { … }           // half-open range: 0,1,2,3
for i in 0...4 { … }           // closed range: 0..4
for item in [1, 2, 3] { … }
func tooth(height) {           // optional helper, positional parameters
    return height * 0.4
}
return value                   // only inside a function
```

Function definitions are top-level only, take positional parameters and
return one value. There is no module system, no import, no file or network
access, and no way to read the clock or random numbers.

## 3. Values

| Type | Literals |
|---|---|
| Number | `30`, `0.5`, `radians(45)` |
| Bool | `true`, `false` |
| String | `"z"` |
| Array | `[1, 2, 3]`, `[[0, 0], [10, 0], [10, 10]]` |
| Range | `0..<10`, `0...10` |
| Plane | `Plane.XY`, `Plane.XZ`, `Plane.YZ`, `Plane(origin: [0, 0, 5], normal: [0, 0, 1])` (`origin` defaults to `[0, 0, 0]`, `normal` to `[0, 0, 1]`) |
| Sketch | result of `Rectangle`, `Circle`, … (2D profile plus placement) |
| Shape | result of `Box`, `Cylinder`, `extrude`, booleans, … (solid mesh in mm) |
| Guide | result of `guideLine`, `ruler`, `guideBox`, `dimensions` — display-only annotation, never exported (§4a) |

Arithmetic works on numbers; `+` concatenates strings and arrays. `+ - &`
also work on shapes (union, difference, intersection), including a shape
combined with an array of shapes: `part + [rib, boss]`.

## 4. Built-in constructors

All solids are in millimetres, Z up, centred on the origin, axis along +Z.
Sizes follow the usual CAD conventions: `Box` takes full extents, round
primitives take **radii**.

| Call | Meaning |
|---|---|
| `Box(length, width, height)` | full extents along x, y, z |
| `Cylinder(radius, height, segments: 48)` | circular cylinder |
| `Cone(bottomRadius, topRadius, height, segments: 48)` | `topRadius: 0` gives a point |
| `Sphere(radius, segments: 32)` | sphere |
| `Torus(majorRadius, minorRadius, segments: 48, tubeSegments: 24)` | ring, axis +Z |
| `Wedge(length, width, height)` | right-triangular prism |

2D profiles (a `Sketch`): centred on its local origin, living on `Plane.XY`
until placed with `.on(plane)`.

| Call | Meaning |
|---|---|
| `Rectangle(width, height)` | rectangle |
| `RoundedRectangle(width, height, radius)` | rectangle with rounded corners |
| `Circle(radius, segments: 64)` | circle |
| `Ellipse(radiusX, radiusY, segments: 64)` | ellipse |
| `Slot(width, height)` | stadium: overall width × height, semicircular ends |
| `RegularPolygon(radius, sides, majorRadius: true)` | `majorRadius: false` = radius is the inradius (across-flats / 2) |
| `Polygon(points)` | `points` is `[[x, y], …]`, any simple polygon |

Sketch methods: `.translated(x:, y:)`, `.rotated(degrees:)`,
`.scaled(factor)`, `.on(plane)`.

Operations that turn a sketch into a solid:

| Call | Meaning |
|---|---|
| `extrude(sketch, amount, taperDegrees: 0)` | extrude along the sketch plane normal; negative goes the other way |
| `revolve(sketch, degrees: 360, segments: 64)` | revolve about the sketch plane's local Y axis (`x >= 0` only) |
| `sweep(profile, path)` | sweep a closed profile along a polyline `[[x, y, z], …]` |
| `thread(majorRadius, minorRadius, pitch, length, segments: 48)` | helical thread ridge along +Z from z = 0; union with a cylinder of `minorRadius` for a screw |

Arguments written `name: default` are optional and may be given positionally or
labelled; every call takes positional arguments first, then labelled ones, so
`Cylinder(5, 8)`, `Cylinder(radius: 5, height: 8)` and
`Cylinder(5, 8, segments: 24)` are all valid. Tessellation counts are clamped to
sane ranges (3…1024 for rings, 4…512 for spheres).

For `thread`, `segments` is the number of **angular steps per full turn**: the
sweep uses `ceil((length / pitch) * segments)` steps of a four-point section,
so pitch 2 / length 10 at the default 48 is about 1 900 triangles. The section
is centred on the helix, which is why the thread's bounding box overshoots by
`pitch / 4` at each end — that is intentional and makes the union with the
shank clean. `segments: 16`–`24` is the sweet spot for script-level screws: a
shank + thread union costs about a second at the default 48.

## 4a. Precision guides (display only)

Guides are an annotation layer. They are recorded separately from the solid —
never part of `part`, never part of the mesh — and are **never exported**: the
STL, STEP and GLB writers only ever see the mesh bound to `part`, so a script
with guides and the same script without them produce byte-identical exports and
identical `MeshFigures`.

| Call | Meaning |
|---|---|
| `guideLine(from: [x, y, z], to: [x, y, z], label: "…")` | plain construction line between two points |
| `ruler(from: [x, y, z], to: [x, y, z], offset: 10, label: "…")` | measured linear dimension: extension lines from both measured points, the dimension line offset `offset` mm from the segment, 45° tick marks at both ends, and the label centred on the dimension line (auto-formatted `80.0 mm`, or the explicit `label`) |
| `guideBox(at: [cx, cy, cz], size: [dx, dy, dz], label: "…")` | wireframe cuboid centred on `at` (default `[0, 0, 0]`) with full extents `size` |
| `dimensions(offset: 10)` | the three overall dimensions of the current `part` bounding box (X, Y, Z), laid out outside the solid; usable as the last line of a script |

`offset` is measured perpendicular to the measured segment: for a horizontal
measurement, positive offsets to the left of the `from → to` direction (90°
counter-clockwise seen from +Z); for a vertical measurement, toward +X. A
negative offset lays the dimension out on the other side.

Each call returns a value of type `guide`. A guide is not a Shape: it cannot be
an operand of a boolean or a transform, and `part` may not be bound to one.
Labels are trimmed; an empty label is treated as absent. The viewer draws only
digits, `.`, `,`, `m`, `×`, `-` and space, so keep labels numeric — other
characters are skipped when the label is painted. Label placement is the
viewer's job: it keeps each label off the solid, off the guide lines and off
the other labels, puts a box label above its box, and shows a dimension whose
projected line is shorter than its label just outside the end of that line.

```pgs
let part = Box(20, 40, 80).baseAtZ()
guideBox(at: [0, 0, 40], size: [20, 40, 80], label: "20.0 × 40.0 × 80.0 mm")
ruler(from: [-10, -20, 0], to: [10, -20, 0], offset: -10)
dimensions()
```

## 5. Shape methods

| Call | Result |
|---|---|
| `.translated(x: 0, y: 0, z: 5)` | moved copy (any subset of the labels) |
| `.rotated(z: 90)` / `.rotated(x: 45)` / `.rotated(y: 30)` | rotated copy about the world axes, degrees; one axis per call |
| `.scaled(factor)` / `.scaled(x: 2, y: 1, z: 1)` | scaled copy |
| `.mirrored(axis: "x")` | mirror across the plane through the origin, normal to that axis |
| `.baseAtZ()` / `.baseAtZ(5)` | centre on X/Y and put the bounding box's bottom face on z = 0 (or z = 5) |
| `.centered()` | centre the bounding box on the origin |
| `.bounds` → `[minX, minY, minZ, maxX, maxY, maxZ]` | read-only |
| `.size` → `[dx, dy, dz]` | read-only |
| `.volume` → number | read-only |
| `.united(other)`, `.subtracted(other)`, `.intersected(other)` | method forms of `+ - &` |

Missing labels default to 0 in `.translated`, to 1 in `.scaled`, and to z = 0
in `.baseAtZ()`. Scale factors must be greater than 0 — use `.mirrored(axis:)`
to flip a part.

Booleans on closed solids are computed on triangle meshes, so keep cutting
tools slightly longer than the material they pass through (1 mm overshoot) and
prefer simple profiles over heavy sweeps. Note that `extrude(sketch, h)` spans
z = 0 … h while `Box`/`Cylinder` are centred on the origin: a cutter for an
extruded body needs `Cylinder(radius, h + 2).translated(z: h / 2)`, otherwise
half of it sits below the body and the top stays solid.

## 6. Mathematics

`pi`, `e`, and the functions `sin cos tan asin acos atan atan2 sinh cosh tanh
sqrt hypot pow abs min max floor ceil round trunc exp log log10 radians
degrees fmod copysign`. Angles in `sin`/`cos`/`tan` are radians; convert
degrees with `radians(deg)`.

`min`/`max` accept either an array or several numbers.

## 7. Execution limits

| Limit | Value |
|---|---|
| source size | 20 000 characters |
| interpreter steps | 2 000 000 |
| loop iterations (total) | 200 000 |
| call depth | 64 |
| wall clock (enforced by the engine) | 60 s |
| `part` binding | required; must evaluate to a Shape |
| nesting depth | 200 while parsing, 600 while evaluating |

A **step** is one executed statement or one evaluated expression node (a
literal, identifier, operator, call, member access, index or array literal),
so the counter tracks the work done, not the size of the source. Loop
iterations are counted separately: every executed iteration of every `for`
loop adds one to a single total for the whole script.

Errors carry a line number and a short message. Every interpreter message is
a single line, so the headline shown to the user is the whole message, capped
at 300 characters. The repair prompt receives the full error text, capped at
2000 characters; a model reply that contains no code block is trimmed to its
last 1500 characters and shown to the repair prompt as well. The exact
messages are:

| Situation | Message |
|---|---|
| source too long | `generated code too large: N chars (limit 20000)` |
| syntax error | `generated code has a syntax error (line N): <detail>` |
| `random` referenced | `random is not allowed (models must be deterministic)` |
| `import`, `open`, `eval`, `exec`, `__import__` or `print` used | `<name>() is not allowed` |
| `part` never bound by the script | `` generated code never defines `part` `` |
| `part` not bound at run time | `no shape named 'part' was defined; shape-like names found: a, b` (or `none`); a `part` that was only bound inside an `if`/`for` block adds ` (`part` was bound inside a block on line N and went out of scope; bind it at the top level so the whole script can see it)` |
| `part` bound to a non-Shape | `` `part` must be a Shape, but it is a number; shape-like names found: a, b `` |
| `part` bound directly to a guide builtin (static check) | `` `part` must be a Shape, but `ruler(...)` returns a guide; guides are display-only and never exported — bind the solid to `part` and call `ruler(...)` as its own statement `` |
| `part` bound to a guide indirectly (runtime) | `` `part` must be a Shape, but it is a guide (a guide is display-only and never exported; bind the solid to `part` and keep guides as separate statements); shape-like names found: a `` |
| `dimensions()` before `part` is bound | `` dimensions() measures `part`; bind the solid to `part` before calling dimensions() `` |
| `dimensions()` when `part` is not a Shape | `` dimensions() measures `part`, which must be a Shape, but it is a sketch `` |
| guide call with zero length or size | `guideLine from and to must be different points, both are [0, 0, 0]` · `ruler from and to must be different points, it measures a length greater than 0` · `guideBox size must be greater than 0 on every axis like [20, 40, 80], got [0, 0, 0]` |
| too many guides in one run | `guide limit exceeded (4096 guides); keep guides few so the viewport stays readable` |
| step limit | `interpreter step limit exceeded (2000000 steps); …` |
| loop iteration limit | `loop iteration limit exceeded (200000 iterations); …` |
| call depth limit | `call depth limit exceeded (64 nested calls); …` |
| wall clock | `execution exceeded the 60 s wall clock` |
| nesting too deep while parsing | `generated code has a syntax error (line N): expression is nested too deeply (limit 200)` (or `blocks are nested too deeply (limit 100)`) |
| nesting too deep while evaluating | `script is nested too deeply to evaluate (limit 600)` |

## 7a. Model output format

The model replies with exactly one fenced code block tagged `pgs`, containing
the whole script, and nothing else that looks like code:

````
```pgs
let part = Box(20, 20, 5)
```
````

The script must bind `part` to a Shape; that binding is the model's output.

## 8. Worked example

```
let plate = Box(60, 40, 5)
let hole = Cylinder(radius: 5, height: 8).translated(z: 1)
let boss = Cylinder(radius: 8, height: 6).translated(z: 3)

let part = (plate - hole + boss).baseAtZ()
```
