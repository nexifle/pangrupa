// Pangrupa — built-in constructors, math functions and argument binding.
//
// Every script-callable name is defined here: the solid and sketch
// constructors of §4 of the language contract and the math functions and
// constants of §6. The interpreter resolves an unbound identifier against this
// table, so a user variable or function with the same name shadows it.

import Foundation
import PangrupaGeometry

/// One argument at a call site, with its value already evaluated.
struct EvaluatedArgument {
    var label: String?
    var value: ScriptValue
    var line: Int
}

// MARK: - Conversion helpers

/// Shared type checks. Every failure is a runtime `ScriptError` carrying the
/// line of the offending expression.
enum ScriptConvert {
    static func fail(_ message: String, _ line: Int) -> ScriptError {
        ScriptError(message: message, line: line, stage: .runtime)
    }

    static func number(_ value: ScriptValue, _ what: String, line: Int) throws -> Double {
        guard case .number(let number) = value else {
            throw fail("\(what) must be a number, got \(value.typeName) \(value.description)", line)
        }
        guard number.isFinite else {
            throw fail("\(what) must be a finite number, got \(ScriptFormat.number(number))", line)
        }
        return number
    }

    static func positive(_ value: ScriptValue, _ what: String, line: Int) throws -> Double {
        let number = try number(value, what, line: line)
        guard number > 0 else {
            throw fail("\(what) must be greater than 0, got \(ScriptFormat.number(number))", line)
        }
        return number
    }

    static func nonNegative(_ value: ScriptValue, _ what: String, line: Int) throws -> Double {
        let number = try number(value, what, line: line)
        guard number >= 0 else {
            throw fail("\(what) must not be negative, got \(ScriptFormat.number(number))", line)
        }
        return number
    }

    static func integer(_ value: ScriptValue, _ what: String, line: Int) throws -> Int {
        let number = try number(value, what, line: line)
        guard number == number.rounded(), abs(number) < 9e15 else {
            throw fail("\(what) must be a whole number, got \(ScriptFormat.number(number))", line)
        }
        return Int(number)
    }

    static func boolean(_ value: ScriptValue, _ what: String, line: Int) throws -> Bool {
        guard case .bool(let flag) = value else {
            throw fail("\(what) must be true or false, got \(value.typeName) \(value.description)", line)
        }
        return flag
    }

    static func string(_ value: ScriptValue, _ what: String, line: Int) throws -> String {
        guard case .string(let text) = value else {
            throw fail("\(what) must be a string like \"x\", got \(value.typeName) \(value.description)", line)
        }
        return text
    }

    static func shape(_ value: ScriptValue, _ what: String, line: Int) throws -> Mesh {
        guard case .shape(let mesh) = value else {
            throw fail("\(what) must be a Shape, got \(value.typeName) \(value.description)", line)
        }
        return mesh
    }

    static func sketch(_ value: ScriptValue, _ what: String, line: Int) throws -> Sketch {
        guard case .sketch(let sketch) = value else {
            throw fail("\(what) must be a Sketch, got \(value.typeName) \(value.description)", line)
        }
        return sketch
    }

    static func plane(_ value: ScriptValue, _ what: String, line: Int) throws -> Plane {
        guard case .plane(let plane) = value else {
            throw fail("\(what) must be a Plane such as Plane.XY, got \(value.typeName) \(value.description)", line)
        }
        return plane
    }

    static func numbers(_ value: ScriptValue, _ what: String, line: Int) throws -> [Double] {
        guard case .array(let items) = value else {
            throw fail("\(what) must be an array of numbers, got \(value.typeName) \(value.description)", line)
        }
        return try items.map { try number($0, "every element of \(what)", line: line) }
    }

    static func vec3(_ value: ScriptValue, _ what: String, line: Int) throws -> Vec3 {
        let components = try numbers(value, what, line: line)
        guard components.count == 3 else {
            throw fail("\(what) must be 3 numbers like [x, y, z], got \(components.count)", line)
        }
        return Vec3(components[0], components[1], components[2])
    }

    static func vec2(_ value: ScriptValue, _ what: String, line: Int) throws -> Vec2 {
        let components = try numbers(value, what, line: line)
        guard components.count == 2 else {
            throw fail("\(what) must be 2 numbers like [x, y], got \(components.count)", line)
        }
        return Vec2(components[0], components[1])
    }
}

// MARK: - Argument binding

/// Maps a call site's positional and labelled arguments onto the declared
/// parameter list of a builtin.
struct ArgumentBinder {
    let functionName: String
    let parameters: [String]
    let line: Int

    init(_ functionName: String, _ parameters: [String], line: Int) {
        self.functionName = functionName
        self.parameters = parameters
        self.line = line
    }

    /// Returns the value of every parameter that was supplied (defaults are
    /// applied by the caller) or throws a `ScriptError` describing what is
    /// wrong with the call.
    func bind(_ arguments: [EvaluatedArgument]) throws -> [String: ScriptValue] {
        var values: [String: ScriptValue] = [:]
        var nextPositional = 0
        var sawLabel = false

        for argument in arguments {
            if let label = argument.label {
                sawLabel = true
                guard parameters.contains(label) else {
                    throw ScriptConvert.fail(
                        "\(functionName)() has no argument named `\(label)`; it takes \(parameterList)",
                        argument.line
                    )
                }
                guard values[label] == nil else {
                    throw ScriptConvert.fail(
                        "\(functionName)() got `\(label)` twice",
                        argument.line
                    )
                }
                values[label] = argument.value
            } else {
                if sawLabel {
                    throw ScriptConvert.fail(
                        "\(functionName)() takes positional arguments before labelled ones, but \(argument.value.description) came after a labelled argument",
                        argument.line
                    )
                }
                guard nextPositional < parameters.count else {
                    throw ScriptConvert.fail(
                        "\(functionName)() takes \(parameters.count) argument\(parameters.count == 1 ? "" : "s") (\(parameterList)), got \(arguments.count)",
                        argument.line
                    )
                }
                values[parameters[nextPositional]] = argument.value
                nextPositional += 1
            }
        }
        return values
    }

    var parameterList: String {
        parameters.isEmpty ? "no arguments" : parameters.joined(separator: ", ")
    }

    /// Looks up a parameter that has a default; throws when it is missing and
    /// has no default.
    func value(
        _ name: String,
        from values: [String: ScriptValue],
        default fallback: ScriptValue? = nil
    ) throws -> ScriptValue {
        if let value = values[name] { return value }
        if let fallback { return fallback }
        throw ScriptConvert.fail(
            "\(functionName)() needs the argument `\(name)`; it takes \(parameterList)",
            line
        )
    }
}

// MARK: - Builtins

enum Builtins {
    /// Constants usable as bare identifiers.
    static func constant(_ name: String) -> ScriptValue? {
        switch name {
        case "pi": return .number(Double.pi)
        case "e": return .number(2.718281828459045)
        default: return nil
        }
    }

    /// Segment counts are clamped to this range so a runaway number cannot make
    /// the tessellation allocate unbounded memory.
    static let segmentRange = 3...1024
    static let tubeSegmentRange = 3...512

    static let mathFunctions: [String: Int] = [
        "sin": 1, "cos": 1, "tan": 1, "asin": 1, "acos": 1, "atan": 1,
        "sinh": 1, "cosh": 1, "tanh": 1, "sqrt": 1, "abs": 1, "floor": 1,
        "ceil": 1, "round": 1, "trunc": 1, "exp": 1, "log": 1, "log10": 1,
        "radians": 1, "degrees": 1,
        "atan2": 2, "hypot": 2, "pow": 2, "fmod": 2, "copysign": 2,
        "min": -1, "max": -1,  // -1: variadic or a single array
    ]

    static let constructorNames: Set<String> = [
        "Box", "ChamferedBox", "RoundedBox", "Cylinder", "Cone", "Sphere", "Torus", "Wedge",
        "Rectangle", "RoundedRectangle", "Circle", "Ellipse", "Slot",
        "RegularPolygon", "Polygon", "Plane",
        "extrude", "revolve", "sweep", "thread",
    ]

    /// Display-only precision guides. They produce a `guide` value, never a
    /// Shape, and are recorded in the run's guide list — never in `part`.
    static let guideNames: Set<String> = [
        "guideLine", "ruler", "guideBox", "dimensions",
    ]

    /// Every name that can be called without being defined by the script.
    static var functionNames: Set<String> {
        constructorNames.union(guideNames).union(mathFunctions.keys)
    }

    static func isKnownFunction(_ name: String) -> Bool {
        constructorNames.contains(name) || guideNames.contains(name) || mathFunctions[name] != nil
    }

    /// Suggests a known builtin for a mistyped name (`box` → `Box`), or nil.
    static func suggestion(for name: String) -> String? {
        if isKnownFunction(name) || constant(name) != nil { return nil }
        let lowered = name.lowercased()
        let candidates = functionNames.sorted()
        for candidate in candidates where candidate.lowercased() == lowered {
            return candidate
        }
        for candidate in candidates where candidate.lowercased() == lowered + "s" || lowered == candidate.lowercased() + "s" {
            return candidate
        }
        return nil
    }

    /// Calls a builtin. `line` is the line of the call expression.
    static func call(_ name: String, arguments: [EvaluatedArgument], line: Int) throws -> ScriptValue {
        if let parameterCount = mathFunctions[name] {
            return try callMath(name, parameterCount: parameterCount, arguments: arguments, line: line)
        }
        switch name {
        case "Box":
            let binder = ArgumentBinder("Box", ["length", "width", "height"], line: line)
            let values = try binder.bind(arguments)
            let length = try ScriptConvert.positive(try binder.value("length", from: values), "Box length", line: line)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "Box width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Box height", line: line)
            return .shape(Primitives.box(length: length, width: width, height: height))

        case "ChamferedBox":
            let binder = ArgumentBinder("ChamferedBox", ["length", "width", "height", "chamfer"], line: line)
            let values = try binder.bind(arguments)
            let length = try ScriptConvert.positive(try binder.value("length", from: values), "ChamferedBox length", line: line)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "ChamferedBox width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "ChamferedBox height", line: line)
            let chamfer = try ScriptConvert.positive(try binder.value("chamfer", from: values), "ChamferedBox chamfer", line: line)
            let limit = min(length, min(width, height)) * 0.5
            guard chamfer < limit else {
                throw ScriptConvert.fail(
                    "ChamferedBox chamfer \(ScriptFormat.number(chamfer)) must be smaller than \(ScriptFormat.number(limit)) (half the shortest side)",
                    line
                )
            }
            return .shape(Primitives.chamferedBox(length: length, width: width, height: height, chamfer: chamfer))

        case "RoundedBox":
            let binder = ArgumentBinder("RoundedBox", ["length", "width", "height", "radius", "segments"], line: line)
            let values = try binder.bind(arguments)
            let length = try ScriptConvert.positive(try binder.value("length", from: values), "RoundedBox length", line: line)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "RoundedBox width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "RoundedBox height", line: line)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "RoundedBox radius", line: line)
            let limit = min(length, min(width, height)) * 0.5
            guard radius < limit else {
                throw ScriptConvert.fail(
                    "RoundedBox radius \(ScriptFormat.number(radius)) must be smaller than \(ScriptFormat.number(limit)) (half the shortest side)",
                    line
                )
            }
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(6)),
                "RoundedBox segments",
                range: 2...32,
                line: line
            )
            return .shape(Primitives.roundedBox(length: length, width: width, height: height, radius: radius, segments: segments))

        case "Cylinder":
            let binder = ArgumentBinder("Cylinder", ["radius", "height", "segments"], line: line)
            let values = try binder.bind(arguments)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "Cylinder radius", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Cylinder height", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(48)),
                "Cylinder segments",
                range: segmentRange,
                line: line
            )
            return .shape(Primitives.cylinder(radius: radius, height: height, segments: segments))

        case "Cone":
            let binder = ArgumentBinder("Cone", ["bottomRadius", "topRadius", "height", "segments"], line: line)
            let values = try binder.bind(arguments)
            let bottomRadius = try ScriptConvert.nonNegative(try binder.value("bottomRadius", from: values), "Cone bottomRadius", line: line)
            let topRadius = try ScriptConvert.nonNegative(try binder.value("topRadius", from: values), "Cone topRadius", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Cone height", line: line)
            guard bottomRadius > 0 || topRadius > 0 else {
                throw ScriptConvert.fail("Cone needs bottomRadius > 0 or topRadius > 0; both are 0", line)
            }
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(48)),
                "Cone segments",
                range: segmentRange,
                line: line
            )
            return .shape(
                Primitives.cone(
                    bottomRadius: bottomRadius,
                    topRadius: topRadius,
                    height: height,
                    segments: segments
                )
            )

        case "Sphere":
            let binder = ArgumentBinder("Sphere", ["radius", "segments"], line: line)
            let values = try binder.bind(arguments)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "Sphere radius", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(32)),
                "Sphere segments",
                range: 4...512,
                line: line
            )
            return .shape(Primitives.sphere(radius: radius, segments: segments))

        case "Torus":
            let binder = ArgumentBinder("Torus", ["majorRadius", "minorRadius", "segments", "tubeSegments"], line: line)
            let values = try binder.bind(arguments)
            let majorRadius = try ScriptConvert.positive(try binder.value("majorRadius", from: values), "Torus majorRadius", line: line)
            let minorRadius = try ScriptConvert.positive(try binder.value("minorRadius", from: values), "Torus minorRadius", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(48)),
                "Torus segments",
                range: segmentRange,
                line: line
            )
            let tubeSegments = try segmentCount(
                try binder.value("tubeSegments", from: values, default: .number(24)),
                "Torus tubeSegments",
                range: tubeSegmentRange,
                line: line
            )
            return .shape(
                Primitives.torus(
                    majorRadius: majorRadius,
                    minorRadius: minorRadius,
                    segments: segments,
                    tubeSegments: tubeSegments
                )
            )

        case "Wedge":
            let binder = ArgumentBinder("Wedge", ["length", "width", "height"], line: line)
            let values = try binder.bind(arguments)
            let length = try ScriptConvert.positive(try binder.value("length", from: values), "Wedge length", line: line)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "Wedge width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Wedge height", line: line)
            return .shape(Primitives.wedge(length: length, width: width, height: height))

        case "Rectangle":
            let binder = ArgumentBinder("Rectangle", ["width", "height"], line: line)
            let values = try binder.bind(arguments)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "Rectangle width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Rectangle height", line: line)
            return .sketch(Sketch.rectangle(width: width, height: height))

        case "RoundedRectangle":
            let binder = ArgumentBinder("RoundedRectangle", ["width", "height", "radius"], line: line)
            let values = try binder.bind(arguments)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "RoundedRectangle width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "RoundedRectangle height", line: line)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "RoundedRectangle radius", line: line)
            guard radius <= min(width, height) * 0.5 + 1e-9 else {
                throw ScriptConvert.fail(
                    "RoundedRectangle radius \(ScriptFormat.number(radius)) is too large for a \(ScriptFormat.number(width)) × \(ScriptFormat.number(height)) rectangle (max \(ScriptFormat.number(min(width, height) * 0.5)))",
                    line
                )
            }
            return .sketch(Sketch.roundedRectangle(width: width, height: height, radius: radius))

        case "Circle":
            let binder = ArgumentBinder("Circle", ["radius", "segments"], line: line)
            let values = try binder.bind(arguments)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "Circle radius", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(64)),
                "Circle segments",
                range: segmentRange,
                line: line
            )
            return .sketch(Sketch.circle(radius: radius, segments: segments))

        case "Ellipse":
            let binder = ArgumentBinder("Ellipse", ["radiusX", "radiusY", "segments"], line: line)
            let values = try binder.bind(arguments)
            let radiusX = try ScriptConvert.positive(try binder.value("radiusX", from: values), "Ellipse radiusX", line: line)
            let radiusY = try ScriptConvert.positive(try binder.value("radiusY", from: values), "Ellipse radiusY", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(64)),
                "Ellipse segments",
                range: segmentRange,
                line: line
            )
            return .sketch(Sketch.ellipse(radiusX: radiusX, radiusY: radiusY, segments: segments))

        case "Slot":
            let binder = ArgumentBinder("Slot", ["width", "height"], line: line)
            let values = try binder.bind(arguments)
            let width = try ScriptConvert.positive(try binder.value("width", from: values), "Slot width", line: line)
            let height = try ScriptConvert.positive(try binder.value("height", from: values), "Slot height", line: line)
            guard width >= height else {
                throw ScriptConvert.fail(
                    "Slot width (\(ScriptFormat.number(width))) must be at least the height (\(ScriptFormat.number(height))); the semicircular ends span the height",
                    line
                )
            }
            return .sketch(Sketch.slot(width: width, height: height))

        case "RegularPolygon":
            let binder = ArgumentBinder("RegularPolygon", ["radius", "sides", "majorRadius"], line: line)
            let values = try binder.bind(arguments)
            let radius = try ScriptConvert.positive(try binder.value("radius", from: values), "RegularPolygon radius", line: line)
            let sides = try ScriptConvert.integer(try binder.value("sides", from: values), "RegularPolygon sides", line: line)
            guard sides >= 3, sides <= 360 else {
                throw ScriptConvert.fail(
                    "RegularPolygon sides must be between 3 and 360, got \(sides)",
                    line
                )
            }
            let majorRadius = try ScriptConvert.boolean(
                try binder.value("majorRadius", from: values, default: .bool(true)),
                "RegularPolygon majorRadius",
                line: line
            )
            return .sketch(
                Sketch.regularPolygon(radius: radius, sides: sides, majorRadius: majorRadius)
            )

        case "Polygon":
            let binder = ArgumentBinder("Polygon", ["points"], line: line)
            let values = try binder.bind(arguments)
            let rawPoints = try binder.value("points", from: values)
            guard case .array(let elements) = rawPoints else {
                throw ScriptConvert.fail(
                    "Polygon points must be an array of [x, y] pairs like [[0, 0], [10, 0], [10, 10]], got \(rawPoints.typeName)",
                    line
                )
            }
            guard elements.count >= 3 else {
                throw ScriptConvert.fail(
                    "Polygon needs at least 3 points, got \(elements.count)",
                    line
                )
            }
            guard elements.count <= 20_000 else {
                throw ScriptConvert.fail("Polygon needs at most 20000 points, got \(elements.count)", line)
            }
            var points: [Vec2] = []
            points.reserveCapacity(elements.count)
            for (index, element) in elements.enumerated() {
                points.append(try ScriptConvert.vec2(element, "Polygon point \(index)", line: line))
            }
            return .sketch(Sketch.polygon(points))

        case "Plane":
            let binder = ArgumentBinder("Plane", ["origin", "normal"], line: line)
            let values = try binder.bind(arguments)
            let originValue = try binder.value("origin", from: values, default: .array([
                .number(0), .number(0), .number(0),
            ]))
            let normalValue = try binder.value("normal", from: values, default: .array([
                .number(0), .number(0), .number(1),
            ]))
            let origin = try ScriptConvert.vec3(originValue, "Plane origin", line: line)
            let normal = try ScriptConvert.vec3(normalValue, "Plane normal", line: line)
            guard normal.length > 1e-12 else {
                throw ScriptConvert.fail("Plane normal must not be the zero vector", line)
            }
            return .plane(Plane(origin: origin, normal: normal))

        case "extrude":
            let binder = ArgumentBinder("extrude", ["sketch", "amount", "taperDegrees"], line: line)
            let values = try binder.bind(arguments)
            let sketch = try ScriptConvert.sketch(try binder.value("sketch", from: values), "extrude sketch", line: line)
            let amount = try ScriptConvert.number(try binder.value("amount", from: values), "extrude amount", line: line)
            guard amount != 0 else {
                throw ScriptConvert.fail("extrude amount must not be 0", line)
            }
            let taper = try ScriptConvert.number(
                try binder.value("taperDegrees", from: values, default: .number(0)),
                "extrude taperDegrees",
                line: line
            )
            guard abs(taper) < 89.5 else {
                throw ScriptConvert.fail(
                    "extrude taperDegrees must be between -89 and 89, got \(ScriptFormat.number(taper))",
                    line
                )
            }
            return .shape(SketchOps.extrude(sketch, amount: amount, taperDegrees: taper))

        case "revolve":
            let binder = ArgumentBinder("revolve", ["sketch", "degrees", "segments"], line: line)
            let values = try binder.bind(arguments)
            let sketch = try ScriptConvert.sketch(try binder.value("sketch", from: values), "revolve sketch", line: line)
            let degrees = try ScriptConvert.number(
                try binder.value("degrees", from: values, default: .number(360)),
                "revolve degrees",
                line: line
            )
            guard degrees != 0, abs(degrees) <= 360 else {
                throw ScriptConvert.fail(
                    "revolve degrees must be between -360 and 360 and not 0, got \(ScriptFormat.number(degrees))",
                    line
                )
            }
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(64)),
                "revolve segments",
                range: segmentRange,
                line: line
            )
            return .shape(SketchOps.revolve(sketch, degrees: degrees, segments: segments))

        case "sweep":
            let binder = ArgumentBinder("sweep", ["profile", "path"], line: line)
            let values = try binder.bind(arguments)
            let profile = try ScriptConvert.sketch(try binder.value("profile", from: values), "sweep profile", line: line)
            let rawPath = try binder.value("path", from: values)
            guard case .array(let elements) = rawPath else {
                throw ScriptConvert.fail(
                    "sweep path must be an array of [x, y, z] points, got \(rawPath.typeName)",
                    line
                )
            }
            guard elements.count >= 2 else {
                throw ScriptConvert.fail("sweep path needs at least 2 points, got \(elements.count)", line)
            }
            guard elements.count <= 5_000 else {
                throw ScriptConvert.fail("sweep path needs at most 5000 points, got \(elements.count)", line)
            }
            var path: [Vec3] = []
            path.reserveCapacity(elements.count)
            for (index, element) in elements.enumerated() {
                path.append(try ScriptConvert.vec3(element, "sweep path point \(index)", line: line))
            }
            return .shape(SketchOps.sweep(profile: profile, along: path, closedPath: false))

        case "thread":
            let binder = ArgumentBinder("thread", ["majorRadius", "minorRadius", "pitch", "length", "segments"], line: line)
            let values = try binder.bind(arguments)
            let majorRadius = try ScriptConvert.positive(try binder.value("majorRadius", from: values), "thread majorRadius", line: line)
            let minorRadius = try ScriptConvert.positive(try binder.value("minorRadius", from: values), "thread minorRadius", line: line)
            let pitch = try ScriptConvert.positive(try binder.value("pitch", from: values), "thread pitch", line: line)
            let length = try ScriptConvert.positive(try binder.value("length", from: values), "thread length", line: line)
            let segments = try segmentCount(
                try binder.value("segments", from: values, default: .number(48)),
                "thread segments",
                range: segmentRange,
                line: line
            )
            guard minorRadius < majorRadius else {
                throw ScriptConvert.fail(
                    "thread minorRadius (\(ScriptFormat.number(minorRadius))) must be smaller than majorRadius (\(ScriptFormat.number(majorRadius)))",
                    line
                )
            }
            return .shape(
                SketchOps.thread(
                    majorRadius: majorRadius,
                    minorRadius: minorRadius,
                    pitch: pitch,
                    length: length,
                    segments: segments
                )
            )
        case "guideLine":
            let binder = ArgumentBinder("guideLine", ["from", "to", "label"], line: line)
            let values = try binder.bind(arguments)
            let from = try ScriptConvert.vec3(
                try binder.value("from", from: values), "guideLine from", line: line)
            let to = try ScriptConvert.vec3(
                try binder.value("to", from: values), "guideLine to", line: line)
            guard (to - from).length > 1e-9 else {
                throw ScriptConvert.fail(
                    "guideLine from and to must be different points, both are \(ScriptFormat.vector(from))",
                    line)
            }
            let label = try optionalLabel(values, "label", "guideLine label", line: line)
            return .guide(Guides.line(from: from, to: to, label: label))

        case "ruler":
            let binder = ArgumentBinder("ruler", ["from", "to", "offset", "label"], line: line)
            let values = try binder.bind(arguments)
            let from = try ScriptConvert.vec3(
                try binder.value("from", from: values), "ruler from", line: line)
            let to = try ScriptConvert.vec3(
                try binder.value("to", from: values), "ruler to", line: line)
            guard (to - from).length > 1e-9 else {
                throw ScriptConvert.fail(
                    "ruler from and to must be different points, it measures a length greater than 0",
                    line)
            }
            let offset = try ScriptConvert.number(
                try binder.value("offset", from: values, default: .number(Guides.defaultDimensionOffset)),
                "ruler offset", line: line)
            let label = try optionalLabel(values, "label", "ruler label", line: line)
            return .guide(Guides.dimension(from: from, to: to, offset: offset, label: label))

        case "guideBox":
            let binder = ArgumentBinder("guideBox", ["at", "size", "label"], line: line)
            let values = try binder.bind(arguments)
            let centre = try ScriptConvert.vec3(
                try binder.value("at", from: values, default: .array([.number(0), .number(0), .number(0)])),
                "guideBox at", line: line)
            let size = try ScriptConvert.vec3(
                try binder.value("size", from: values), "guideBox size", line: line)
            guard size.x > 0, size.y > 0, size.z > 0 else {
                throw ScriptConvert.fail(
                    "guideBox size must be greater than 0 on every axis like [20, 40, 80], got \(ScriptFormat.vector(size))",
                    line)
            }
            let label = try optionalLabel(values, "label", "guideBox label", line: line)
            return .guide(Guides.box(at: centre, size: size, label: label))

        case "dimensions":
            // `dimensions()` measures the `part` binding, which only the
            // interpreter can see; reaching this branch means it was called
            // outside a script run.
            throw ScriptConvert.fail(
                "dimensions() needs the script's `part` binding and only works inside a script run",
                line)

        default:
            if let suggestion = suggestion(for: name) {
                throw ScriptConvert.fail("unknown function `\(name)`; did you mean `\(suggestion)`?", line)
            }
            throw ScriptConvert.fail("unknown function `\(name)`", line)
        }
    }

    /// An optional string label: absent or `null` means no label, and an empty
    /// string is treated as absent.
    private static func optionalLabel(
        _ values: [String: ScriptValue],
        _ key: String,
        _ what: String,
        line: Int
    ) throws -> String? {
        guard let value = values[key], !value.isNull else { return nil }
        let text = try ScriptConvert.string(value, what, line: line)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Validates and clamps a segment count argument.
    private static func segmentCount(
        _ value: ScriptValue,
        _ what: String,
        range: ClosedRange<Int>,
        line: Int
    ) throws -> Int {
        let count = try ScriptConvert.integer(value, what, line: line)
        guard range.contains(count) else {
            throw ScriptConvert.fail(
                "\(what) must be between \(range.lowerBound) and \(range.upperBound), got \(count)",
                line
            )
        }
        return count
    }

    // MARK: - Math

    private static func callMath(
        _ name: String,
        parameterCount: Int,
        arguments: [EvaluatedArgument],
        line: Int
    ) throws -> ScriptValue {
        // Math helpers take plain numbers only; labelled arguments are not
        // meaningful here, so reject them with a clear message.
        for argument in arguments {
            if let label = argument.label {
                throw ScriptConvert.fail("\(name)() does not take named arguments, but got `\(label):`", argument.line)
            }
        }
        let values = arguments.map { $0.value }

        if parameterCount < 0 {
            // min / max: several numbers or a single array.
            let numbers: [Double]
            if values.count == 1, case .array(let items) = values[0] {
                guard !items.isEmpty else {
                    throw ScriptConvert.fail("\(name)([]) needs at least one number", line)
                }
                numbers = try items.map { try ScriptConvert.number($0, "\(name) element", line: line) }
            } else {
                guard !values.isEmpty else {
                    throw ScriptConvert.fail("\(name)() needs at least one number", line)
                }
                numbers = try values.map { try ScriptConvert.number($0, "\(name) argument", line: line) }
            }
            var result = numbers[0]
            for number in numbers.dropFirst() {
                result = name == "min" ? Swift.min(result, number) : Swift.max(result, number)
            }
            return .number(result)
        }

        guard values.count == parameterCount else {
            throw ScriptConvert.fail(
                "\(name)() takes \(parameterCount) argument\(parameterCount == 1 ? "" : "s"), got \(values.count)",
                line
            )
        }
        let argumentsAsNumbers = try values.enumerated().map { index, value in
            try ScriptConvert.number(value, "\(name)() argument \(index + 1)", line: line)
        }
        let first = argumentsAsNumbers[0]

        switch name {
        case "sin": return .number(sin(first))
        case "cos": return .number(cos(first))
        case "tan": return .number(tan(first))
        case "asin": return .number(asin(first))
        case "acos": return .number(acos(first))
        case "atan": return .number(atan(first))
        case "sinh": return .number(sinh(first))
        case "cosh": return .number(cosh(first))
        case "tanh": return .number(tanh(first))
        case "sqrt": return .number(first.squareRoot())
        case "abs": return .number(abs(first))
        case "floor": return .number(floor(first))
        case "ceil": return .number(ceil(first))
        case "round": return .number(first.rounded())
        case "trunc": return .number(trunc(first))
        case "exp": return .number(exp(first))
        case "log": return .number(log(first))
        case "log10": return .number(log10(first))
        case "radians": return .number(first * Double.pi / 180)
        case "degrees": return .number(first * 180 / Double.pi)
        case "atan2": return .number(atan2(first, argumentsAsNumbers[1]))
        case "hypot": return .number(hypot(first, argumentsAsNumbers[1]))
        case "pow": return .number(pow(first, argumentsAsNumbers[1]))
        case "fmod": return .number(fmod(first, argumentsAsNumbers[1]))
        case "copysign": return .number(copysign(first, argumentsAsNumbers[1]))
        default:
            throw ScriptConvert.fail("unknown function `\(name)`", line)
        }
    }
}
