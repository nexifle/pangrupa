// Pangrupa — display-only precision guides: construction lines, measured
// dimensions (rulers) and wireframe guide boxes.
//
// A guide is a handful of line segments in millimetres plus an optional label.
// It is annotation only: a `Guide` is never part of a `Mesh`, never enters the
// CSG kernel, and is never written by the STL, STEP or GLB exporters. The
// viewport paints guides on top of the solid as an annotation layer so the
// user can check that the generated part is the size that was asked for.
//
// Dimension layout follows the CAD convention (extension lines, a dimension
// line offset from the measured segment, 45° tick marks at both ends and a
// label centred on the dimension line):
//
//     |<-------- 80.0 mm -------->|
//     |                            |   <- extension (witness) lines, lighter
//     +----------------------------+   <- dimension line, heavier
//     ^ 45° ticks at both ends
//
// The label is rotated to follow the dimension line by the viewport renderer.

import Foundation

/// What a guide was created for.
public enum GuideKind: String, Codable, Equatable, Sendable {
    /// A plain construction line (`guideLine`).
    case line
    /// A measured linear dimension: extension lines, dimension line, ticks and
    /// a label (`ruler`, `dimensions`).
    case dimension
    /// A wireframe cuboid (`guideBox`).
    case box
}

/// One line of a guide, in millimetres, in the world frame.
public struct GuideSegment: Codable, Equatable, Sendable {
    /// Start point.
    public var a: Vec3
    /// End point.
    public var b: Vec3
    /// `true` for a primary stroke (dimension line, guide line, box edge,
    /// tick); `false` for an extension (witness) line, which reads lighter.
    public var strong: Bool

    public init(a: Vec3, b: Vec3, strong: Bool = true) {
        self.a = a
        self.b = b
        self.strong = strong
    }
}

/// One display-only guide. Never exported.
public struct Guide: Codable, Equatable, Sendable {
    /// Which kind of guide this is.
    public var kind: GuideKind
    /// Every stroke of the guide, in millimetres.
    public var segments: [GuideSegment]
    /// Label text, if any. Dimensions always carry one (auto-formatted
    /// `80.0 mm` unless the script passed an explicit label).
    public var label: String?
    /// World point the label is centred on.
    public var labelAnchor: Vec3?
    /// World direction the label follows (dimension lines); `nil` draws the
    /// label upright.
    public var labelDirection: Vec3?

    public init(
        kind: GuideKind,
        segments: [GuideSegment],
        label: String? = nil,
        labelAnchor: Vec3? = nil,
        labelDirection: Vec3? = nil
    ) {
        self.kind = kind
        self.segments = segments
        self.label = label
        self.labelAnchor = labelAnchor
        self.labelDirection = labelDirection
    }
}

/// Pure builders for the three guide primitives and the bounding-box
/// dimensions. Kept in the geometry module so the script interpreter, the
/// tests and any future host share one layout.
public enum Guides {
    /// Default distance (mm) between the measured segment and the dimension
    /// line. Chosen so a dimension clears a typical part.
    public static let defaultDimensionOffset: Double = 10

    /// A plain construction line from `a` to `b`.
    public static func line(from a: Vec3, to b: Vec3, label: String? = nil) -> Guide {
        let cleanLabel = normalizedLabel(label)
        return Guide(
            kind: .line,
            segments: [GuideSegment(a: a, b: b, strong: true)],
            label: cleanLabel,
            labelAnchor: cleanLabel == nil ? nil : (a + b) * 0.5,
            labelDirection: nil
        )
    }

    /// A measured dimension between `a` and `b`: the dimension line sits
    /// `offset` mm from the measured segment, perpendicular to it, with
    /// extension lines from both measured points, 45° ticks at both ends and
    /// the label (auto `80.0 mm` unless given) centred on the dimension line.
    ///
    /// `offset` lays the dimension line out perpendicular to `a → b`: for a
    /// horizontal measurement, positive offsets to the left of the direction
    /// (90° counter-clockwise seen from +Z); for a vertical measurement,
    /// positive offsets toward +X. A negative offset uses the other side.
    public static func dimension(
        from a: Vec3,
        to b: Vec3,
        offset: Double = defaultDimensionOffset,
        label: String? = nil
    ) -> Guide {
        let delta = b - a
        let length = delta.length
        let dir = length > 1e-12 ? delta / length : Vec3.unitX
        let side = perpendicular(to: dir)
        return dimension(from: a, to: b, shift: side * offset, label: label)
    }

    /// The general form: the dimension line is `a → b` displaced by an
    /// arbitrary world `shift` (which sets both the side and the distance), and
    /// the extension lines run from the measured points in that direction.
    public static func dimension(from a: Vec3, to b: Vec3, shift: Vec3, label: String? = nil) -> Guide {
        let delta = b - a
        let length = delta.length
        let dir = length > 1e-12 ? delta / length : Vec3.unitX
        let magnitude = shift.length
        let side = magnitude > 1e-12 ? shift / magnitude : Vec3.zero
        let a1 = a + shift
        let b1 = b + shift

        var segments: [GuideSegment] = []
        if magnitude > 1e-9 {
            // Extension lines start with a small gap from the measured point
            // and overshoot the dimension line slightly.
            let toward = side
            let gap = min(1.0, magnitude * 0.4)
            let end = magnitude + min(1.5, magnitude * 0.25)
            if end > gap + 1e-9 {
                segments.append(
                    GuideSegment(a: a + toward * gap, b: a + toward * end, strong: false))
                segments.append(
                    GuideSegment(a: b + toward * gap, b: b + toward * end, strong: false))
            }
        }
        // The dimension line itself.
        segments.append(GuideSegment(a: a1, b: b1, strong: true))
        // 45° ticks at both ends, in the plane of the dimension. A zero shift
        // (offset 0) still ticks diagonally across the segment.
        let tickSide = magnitude > 1e-12 ? side : perpendicular(to: dir)
        let tickDir = (dir + tickSide).normalized
        let tickHalf = min(max(length * 0.035, 0.5), 2.2)
        for end in [a1, b1] {
            segments.append(
                GuideSegment(
                    a: end - tickDir * tickHalf, b: end + tickDir * tickHalf, strong: true))
        }

        let text = normalizedLabel(label) ?? formattedLength(length)
        return Guide(
            kind: .dimension,
            segments: segments,
            label: text,
            labelAnchor: (a1 + b1) * 0.5,
            labelDirection: dir
        )
    }

    /// A wireframe cuboid centred on `centre` with full extents `size`.
    public static func box(at centre: Vec3, size: Vec3, label: String? = nil) -> Guide {
        let hx = size.x * 0.5
        let hy = size.y * 0.5
        let hz = size.z * 0.5
        let corners: [Vec3] = [
            Vec3(centre.x - hx, centre.y - hy, centre.z - hz),
            Vec3(centre.x + hx, centre.y - hy, centre.z - hz),
            Vec3(centre.x + hx, centre.y + hy, centre.z - hz),
            Vec3(centre.x - hx, centre.y + hy, centre.z - hz),
            Vec3(centre.x - hx, centre.y - hy, centre.z + hz),
            Vec3(centre.x + hx, centre.y - hy, centre.z + hz),
            Vec3(centre.x + hx, centre.y + hy, centre.z + hz),
            Vec3(centre.x - hx, centre.y + hy, centre.z + hz),
        ]
        let edges: [(Int, Int)] = [
            (0, 1), (1, 2), (2, 3), (3, 0),
            (4, 5), (5, 6), (6, 7), (7, 4),
            (0, 4), (1, 5), (2, 6), (3, 7),
        ]
        let segments = edges.map { GuideSegment(a: corners[$0.0], b: corners[$0.1], strong: true) }
        let cleanLabel = normalizedLabel(label)
        return Guide(
            kind: .box,
            segments: segments,
            label: cleanLabel,
            labelAnchor: cleanLabel == nil ? nil : centre + Vec3(0, 0, hz),
            labelDirection: nil
        )
    }

    /// The three overall dimensions of a bounding box (X, Y, Z), each laid out
    /// clear of the part: X in front of the box (toward −Y), Y below it (toward
    /// −Z) and Z beside the +X corner (toward +X), which keeps every dimension
    /// line and label outside the silhouette from the default view. Axes with
    /// zero extent are skipped.
    public static func dimensions(for box: BBox, offset: Double = defaultDimensionOffset) -> [Guide] {
        var out: [Guide] = []
        let size = box.size
        let min = box.min
        let max = box.max
        if size.x > 1e-9 {
            let a = Vec3(min.x, min.y, min.z)
            let b = Vec3(max.x, min.y, min.z)
            out.append(dimension(from: a, to: b, shift: Vec3(0, -offset, 0)))
        }
        if size.y > 1e-9 {
            let a = Vec3(max.x, min.y, min.z)
            let b = Vec3(max.x, max.y, min.z)
            out.append(dimension(from: a, to: b, shift: Vec3(0, 0, -offset)))
        }
        if size.z > 1e-9 {
            let a = Vec3(max.x, min.y, min.z)
            let b = Vec3(max.x, min.y, max.z)
            out.append(dimension(from: a, to: b, shift: Vec3(offset, 0, 0)))
        }
        return out
    }

    /// `80.0 mm` — the auto dimension label, always millimetres with one
    /// decimal.
    public static func formattedLength(_ value: Double) -> String {
        let safe = value.isFinite ? value : 0
        return String(format: "%.1f mm", safe)
    }

    /// The perpendicular used to offset a dimension or place a tick: in the XY
    /// plane for a horizontal measurement, toward +X for a vertical one.
    static func perpendicular(to dir: Vec3) -> Vec3 {
        if abs(dir.z) > 0.9 {
            let candidate = Vec3.unitX - dir * dir.x
            return candidate.length > 1e-9 ? candidate.normalized : Vec3.unitX
        }
        let candidate = Vec3.unitZ.cross(dir)
        return candidate.length > 1e-9 ? candidate.normalized : Vec3.unitY
    }

    /// Trims a label and treats an empty one as absent.
    static func normalizedLabel(_ label: String?) -> String? {
        guard let label else { return nil }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The size the guide spans, for diagnostics.
    public static func extent(of guide: Guide) -> Vec3 {
        var minV = Vec3(.infinity, .infinity, .infinity)
        var maxV = Vec3(-.infinity, -.infinity, -.infinity)
        for segment in guide.segments {
            for point in [segment.a, segment.b] {
                minV = Vec3(Swift.min(minV.x, point.x), Swift.min(minV.y, point.y), Swift.min(minV.z, point.z))
                maxV = Vec3(Swift.max(maxV.x, point.x), Swift.max(maxV.y, point.y), Swift.max(maxV.z, point.z))
            }
        }
        guard minV.x.isFinite else { return .zero }
        return maxV - minV
    }
}
