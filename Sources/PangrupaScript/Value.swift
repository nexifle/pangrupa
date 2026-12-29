// Pangrupa — runtime values of the modelling script language.

import Foundation
import PangrupaGeometry

/// A numeric range value.
///
/// `0..<4` is stored as `start: 0, end: 3, isClosed: false` (an inclusive upper
/// bound plus a flag remembering the written form); `0...4` as `start: 0,
/// end: 4, isClosed: true`. `ClosedRange<Int>` cannot express `4..<4` without
/// trapping, which is why this type exists.
public struct ScriptRange: Equatable, Hashable, Sendable, CustomStringConvertible {
    /// Inclusive lower bound.
    public var start: Int
    /// Inclusive upper bound. Values below `start` mean an empty range.
    public var end: Int
    /// True when the source used `...` (closed range).
    public var isClosed: Bool

    public init(start: Int, end: Int, isClosed: Bool) {
        self.start = start
        self.end = end
        self.isClosed = isClosed
    }

    /// `0..<4` given the written half-open bounds.
    public static func halfOpen(start: Int, end: Int) -> ScriptRange {
        ScriptRange(start: start, end: end - 1, isClosed: false)
    }

    public var isEmpty: Bool { end < start }

    /// Number of elements, saturating instead of overflowing on huge bounds.
    public var count: Int {
        if isEmpty { return 0 }
        let (difference, overflow) = end.subtractingReportingOverflow(start)
        if overflow { return Int.max }
        let (total, overflow2) = difference.addingReportingOverflow(1)
        return overflow2 ? Int.max : total
    }

    public var description: String {
        if isClosed { return "\(start)...\(end)" }
        return "\(start)..<\(end + 1)"
    }
}

/// A value produced by evaluating a script expression.
public enum ScriptValue: Equatable, Sendable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case array([ScriptValue])
    case range(ScriptRange)
    case plane(Plane)
    case sketch(Sketch)
    case shape(Mesh)
    /// A display-only precision guide (ruler, construction line, guide box).
    /// Never part of the solid and never exported.
    case guide(Guide)
    case null
}

extension ScriptValue: CustomStringConvertible {
    /// Name of the value's type as it appears in diagnostics.
    public var typeName: String {
        switch self {
        case .number: return "number"
        case .bool: return "bool"
        case .string: return "string"
        case .array: return "array"
        case .range: return "range"
        case .plane: return "plane"
        case .sketch: return "sketch"
        case .shape: return "shape"
        case .guide: return "guide"
        case .null: return "null"
        }
    }

    /// The type name with its indefinite article ("a number", "an array",
    /// "null"), for messages that read as English sentences.
    public var articleDescription: String {
        switch self {
        case .array: return "an array"
        case .null: return "null"
        default: return "a \(typeName)"
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var numberValue: Double? {
        if case .number(let v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var arrayValue: [ScriptValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    public var rangeValue: ScriptRange? {
        if case .range(let v) = self { return v }
        return nil
    }

    public var planeValue: Plane? {
        if case .plane(let v) = self { return v }
        return nil
    }

    public var sketchValue: Sketch? {
        if case .sketch(let v) = self { return v }
        return nil
    }

    public var shapeValue: Mesh? {
        if case .shape(let v) = self { return v }
        return nil
    }

    public var guideValue: Guide? {
        if case .guide(let v) = self { return v }
        return nil
    }
    /// Human-readable rendering used in diagnostics and in `?variables`.
    public var description: String {
        switch self {
        case .number(let value):
            return ScriptFormat.number(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .string(let value):
            return "\"\(value)\""
        case .array(let values):
            if values.count > 24 {
                let head = values.prefix(24).map { $0.description }.joined(separator: ", ")
                return "[\(head), … (\(values.count) items)]"
            }
            return "[" + values.map { $0.description }.joined(separator: ", ") + "]"
        case .range(let range):
            return range.description
        case .plane(let plane):
            let normal = plane.zAxis
            return "Plane(origin: \(ScriptFormat.vector(plane.origin)), normal: \(ScriptFormat.vector(normal)))"
        case .sketch:
            return "sketch"
        case .shape(let mesh):
            let box = mesh.bbox
            return "shape(bounds: \(ScriptFormat.array([box.min.x, box.min.y, box.min.z, box.max.x, box.max.y, box.max.z])), triangles: \(mesh.triangles.count))"
        case .guide(let guide):
            return ScriptFormat.guide(guide)
        case .null:
            return "null"
        }
    }
}

/// Formatting helpers shared by the value description and diagnostics.
enum ScriptFormat {
    /// Compact number rendering: whole numbers without a decimal point,
    /// everything else with up to six significant digits.
    static func number(_ value: Double) -> String {
        if value.isNaN { return "nan" }
        if value.isInfinite { return value < 0 ? "-inf" : "inf" }
        if value == 0 { return "0" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(format: "%.6g", value)
    }

    static func array(_ values: [Double]) -> String {
        "[" + values.map { number($0) }.joined(separator: ", ") + "]"
    }

    static func vector(_ v: Vec3) -> String {
        array([v.x, v.y, v.z])
    }

    /// One-line summary of a guide for diagnostics and `?variables`.
    static func guide(_ guide: Guide) -> String {
        let labelled = guide.label.map { " \"\($0)\"" } ?? ""
        switch guide.kind {
        case .line:
            let segment = guide.segments.first(where: { $0.strong }) ?? guide.segments.first
            let from = segment.map { vector($0.a) } ?? "[]"
            let to = segment.map { vector($0.b) } ?? "[]"
            return "guide(line from \(from) to \(to)\(labelled))"
        case .dimension:
            return "guide(dimension\(labelled.isEmpty ? "" : labelled))"
        case .box:
            let size = Guides.extent(of: guide)
            let text = "guide(box \(number(size.x)) x \(number(size.y)) x \(number(size.z))\(guide.label.map { " \"\($0)\"" } ?? ""))"
            return text
        }
    }

    static func vector2(_ v: Vec2) -> String {
        array([v.x, v.y])
    }

    /// Renders a duration without trailing zeros, for wall-clock messages.
    static func duration(_ seconds: Double) -> String {
        if seconds == seconds.rounded() { return String(Int64(seconds)) }
        return String(format: "%g", seconds)
    }
}
