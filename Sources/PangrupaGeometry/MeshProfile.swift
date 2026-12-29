// Pangrupa — STL/mesh analysis profile: stats, eight cross-sections, four
// renders, and the exact prompt block handed to the LLM.

import Foundation

// MARK: - Model

/// A single closed cross-section loop as `[x, y]` pairs (3 dp).
public struct SectionLoop: Codable, Equatable, Sendable {
    public var points: [[Double]]

    public init(points: [[Double]]) {
        self.points = points
    }
}

/// One section plane: six `z` planes, then `x` and `y` at mid-extent.
public struct MeshSection: Codable, Equatable, Sendable {
    public var axis: String
    public var offset: Double
    /// Each loop is a list of `[x, y]` points (3 dp); the closing repeat is dropped.
    public var loops: [[[Double]]]

    public init(axis: String, offset: Double, loops: [[[Double]]]) {
        self.axis = axis
        self.offset = offset
        self.loops = loops
    }

    public var sectionLoops: [SectionLoop] {
        loops.map { SectionLoop(points: $0) }
    }
}

/// Mesh measurements; floats are rounded to 4 dp.  JSON keys follow the analysis
/// spec (`bbox_min`, `bbox_max`, `bbox_size`, `face_types`, ...).
public struct MeshStats: Codable, Equatable, Sendable {
    public var triangles: Int
    public var vertices: Int
    public var bboxMin: [Double]
    public var bboxMax: [Double]
    public var bboxSize: [Double]
    public var volume: Double
    public var area: Double
    public var watertight: Bool
    public var components: Int
    /// Face-type histogram (STEP profiles only); omitted from the JSON when nil.
    public var faceTypes: [String: Int]?

    public init(
        triangles: Int = 0,
        vertices: Int = 0,
        bboxMin: [Double] = [0, 0, 0],
        bboxMax: [Double] = [0, 0, 0],
        bboxSize: [Double] = [0, 0, 0],
        volume: Double = 0,
        area: Double = 0,
        watertight: Bool = false,
        components: Int = 0,
        faceTypes: [String: Int]? = nil
    ) {
        self.triangles = triangles
        self.vertices = vertices
        self.bboxMin = bboxMin
        self.bboxMax = bboxMax
        self.bboxSize = bboxSize
        self.volume = volume
        self.area = area
        self.watertight = watertight
        self.components = components
        self.faceTypes = faceTypes
    }

    enum CodingKeys: String, CodingKey {
        case triangles
        case vertices
        case bboxMin = "bbox_min"
        case bboxMax = "bbox_max"
        case bboxSize = "bbox_size"
        case volume
        case area
        case watertight
        case components
        case faceTypes = "face_types"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triangles = try c.decode(Int.self, forKey: .triangles)
        vertices = try c.decode(Int.self, forKey: .vertices)
        bboxMin = try c.decode([Double].self, forKey: .bboxMin)
        bboxMax = try c.decode([Double].self, forKey: .bboxMax)
        bboxSize = try c.decode([Double].self, forKey: .bboxSize)
        volume = try c.decode(Double.self, forKey: .volume)
        area = try c.decode(Double.self, forKey: .area)
        watertight = try c.decode(Bool.self, forKey: .watertight)
        components = try c.decode(Int.self, forKey: .components)
        faceTypes = try c.decodeIfPresent([String: Int].self, forKey: .faceTypes)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(triangles, forKey: .triangles)
        try c.encode(vertices, forKey: .vertices)
        try c.encode(bboxMin, forKey: .bboxMin)
        try c.encode(bboxMax, forKey: .bboxMax)
        try c.encode(bboxSize, forKey: .bboxSize)
        try c.encode(volume, forKey: .volume)
        try c.encode(area, forKey: .area)
        try c.encode(watertight, forKey: .watertight)
        try c.encode(components, forKey: .components)
        try c.encodeIfPresent(faceTypes, forKey: .faceTypes)
    }
}

/// Everything the analyzer produces for one mesh.
public struct MeshProfile: Codable, Equatable, Sendable {
    public var stats: MeshStats
    public var sections: [MeshSection]
    /// Four base64-encoded 512x512 RGB PNGs (front, top, right, iso).
    public var renders: [String]

    public init(stats: MeshStats, sections: [MeshSection], renders: [String]) {
        self.stats = stats
        self.sections = sections
        self.renders = renders
    }
}

/// 3D-printing readiness metrics derived purely from a mesh.
public struct PrintabilityReport: Codable, Equatable, Sendable {
    public var isWatertight: Bool
    public var components: Int
    /// Fraction of total surface area steeper than the overhang threshold (0…1).
    public var overhangFraction: Double
    public var overhangAreaMM2: Double
    public var baseContactAreaMM2: Double
    public var restsOnBuildPlate: Bool

    public init(
        isWatertight: Bool = false,
        components: Int = 0,
        overhangFraction: Double = 0,
        overhangAreaMM2: Double = 0,
        baseContactAreaMM2: Double = 0,
        restsOnBuildPlate: Bool = false
    ) {
        self.isWatertight = isWatertight
        self.components = components
        self.overhangFraction = overhangFraction
        self.overhangAreaMM2 = overhangAreaMM2
        self.baseContactAreaMM2 = baseContactAreaMM2
        self.restsOnBuildPlate = restsOnBuildPlate
    }
}

// MARK: - Profiler

public enum MeshProfiler {
    // Spec constants.
    static let zSections = 6
    static let loopMax = 3
    static let dpTol = 0.05
    static let dpTolLoose = 0.2
    static let pointMax = 200
    static let chainBudget = 20000
    static let loopCap = 256  // safety net; the spec's LOOP_MAX (3) is applied after sorting

    public static func profile(_ mesh: Mesh) -> MeshProfile {
        // Non-finite triangles cannot be quantised or rasterised; ignore them.
        let safe = Mesh(triangles: mesh.triangles.filter(MeshRaster.isFiniteTriangle))
        let stats = MeshProfiler.stats(for: safe)
        let sections = MeshProfiler.sections(for: safe)
        let renders = MeshRaster.orthographicViews(mesh: safe).map { $0.base64EncodedString() }
        return MeshProfile(stats: stats, sections: sections, renders: renders)
    }

    /// Evaluates watertightness, disconnected bodies, bed contact and overhang
    /// area for 3D printing. A +0.5° margin avoids flagging exact 45° chamfers.
    public static func printability(
        for mesh: Mesh,
        overhangThresholdDegrees: Double = 45.0
    ) -> PrintabilityReport {
        let triangles = mesh.triangles.filter(MeshRaster.isFiniteTriangle)
        guard !triangles.isEmpty else { return PrintabilityReport() }
        let safe = Mesh(triangles: triangles)
        let minZ = safe.bbox.min.z
        let bedTol = 0.05
        let overhangSin = sin((overhangThresholdDegrees + 0.5) * Double.pi / 180.0)

        var totalArea = 0.0
        var overhangArea = 0.0
        var baseContactArea = 0.0

        for t in triangles {
            let area = t.area
            guard area > 1e-12 else { continue }
            totalArea += area
            let n = t.unitNormal
            if max(t.a.z, max(t.b.z, t.c.z)) <= minZ + bedTol && n.z < -0.5 {
                baseContactArea += area
            } else if n.z < -overhangSin {
                overhangArea += area
            }
        }

        let fraction = totalArea > 0 ? min(1.0, max(0.0, overhangArea / totalArea)) : 0
        return PrintabilityReport(
            isWatertight: safe.isWatertight,
            components: safe.componentCount,
            overhangFraction: fraction,
            overhangAreaMM2: overhangArea,
            baseContactAreaMM2: baseContactArea,
            restsOnBuildPlate: abs(minZ) <= bedTol && baseContactArea > 0
        )
    }

    // MARK: Stats

    public static func stats(for mesh: Mesh) -> MeshStats {
        let triangles = mesh.triangles.filter(MeshRaster.isFiniteTriangle)
        if triangles.isEmpty {
            return MeshStats(
                triangles: 0, vertices: 0,
                bboxMin: [0, 0, 0], bboxMax: [0, 0, 0], bboxSize: [0, 0, 0],
                volume: 0, area: 0, watertight: false, components: 0)
        }
        var vertices = Set<PointKey>()
        vertices.reserveCapacity(triangles.count * 3)
        for t in triangles {
            vertices.insert(PointKey(t.a))
            vertices.insert(PointKey(t.b))
            vertices.insert(PointKey(t.c))
        }
        let bbox = mesh.bbox
        let size = bbox.size
        return MeshStats(
            triangles: triangles.count,
            vertices: vertices.count,
            bboxMin: [round4(bbox.min.x), round4(bbox.min.y), round4(bbox.min.z)],
            bboxMax: [round4(bbox.max.x), round4(bbox.max.y), round4(bbox.max.z)],
            bboxSize: [round4(size.x), round4(size.y), round4(size.z)],
            volume: round4(mesh.volume),
            area: round4(mesh.surfaceArea),
            watertight: mesh.isWatertight,
            components: mesh.componentCount
        )
    }

    // MARK: Sections

    public static func sections(for mesh: Mesh) -> [MeshSection] {
        let triangles = mesh.triangles.filter(MeshRaster.isFiniteTriangle)
        let bbox = Mesh(triangles: triangles).bbox
        var result: [MeshSection] = []
        result.reserveCapacity(8)

        if triangles.isEmpty {
            for _ in 0..<zSections {
                result.append(MeshSection(axis: "z", offset: 0, loops: []))
            }
            result.append(MeshSection(axis: "x", offset: 0, loops: []))
            result.append(MeshSection(axis: "y", offset: 0, loops: []))
            return result
        }

        let zmin = bbox.min.z
        let zmax = bbox.max.z
        for i in 0..<zSections {
            let h = zmin + (Double(i) + 0.5) * (zmax - zmin) / Double(zSections)
            result.append(
                MeshSection(
                    axis: "z", offset: round4(h),
                    loops: loopsForPlane(triangles: triangles, axis: .z, h: h)))
        }
        let hx = (bbox.min.x + bbox.max.x) / 2
        result.append(
            MeshSection(
                axis: "x", offset: round4(hx),
                loops: loopsForPlane(triangles: triangles, axis: .x, h: hx)))
        let hy = (bbox.min.y + bbox.max.y) / 2
        result.append(
            MeshSection(
                axis: "y", offset: round4(hy),
                loops: loopsForPlane(triangles: triangles, axis: .y, h: hy)))
        return result
    }

    enum CutAxis {
        case x, y, z

        @inline(__always)
        func coordinate(_ p: Vec3) -> Double {
            switch self {
            case .x: return p.x
            case .y: return p.y
            case .z: return p.z
            }
        }

        /// Plane-local 2D components: x -> (y, z), y -> (x, z), z -> (x, y).
        @inline(__always)
        func project(_ p: Vec3) -> Vec2 {
            switch self {
            case .x: return Vec2(p.y, p.z)
            case .y: return Vec2(p.x, p.z)
            case .z: return Vec2(p.x, p.y)
            }
        }
    }

    /// 2D point quantised to 4 dp — the stitching grid of the spec.
    struct P2Key: Hashable, Comparable {
        let x: Int64
        let y: Int64

        init(_ p: Vec2) {
            x = Int64((p.x * 10000).rounded())
            y = Int64((p.y * 10000).rounded())
        }

        var point: Vec2 { Vec2(Double(x) / 10000, Double(y) / 10000) }

        static func < (lhs: P2Key, rhs: P2Key) -> Bool {
            if lhs.x != rhs.x { return lhs.x < rhs.x }
            return lhs.y < rhs.y
        }
    }

    struct Segment {
        let a: P2Key
        let b: P2Key
    }

    /// Intersects the triangle soup with one axis plane and returns simplified loops.
    static func loopsForPlane(triangles: [Tri], axis: CutAxis, h: Double) -> [[[Double]]] {
        var segments: [Segment] = []
        segments.reserveCapacity(64)

        for t in triangles {
            let pa = t.a, pb = t.b, pc = t.c
            let da = axis.coordinate(pa) - h
            let db = axis.coordinate(pb) - h
            let dc = axis.coordinate(pc) - h
            let sa = da >= 0
            let sb = db >= 0
            let sc = dc >= 0
            if sa == sb && sb == sc { continue }  // does not cross

            var hits: [P2Key] = []
            hits.reserveCapacity(2)
            let pts = [pa, pb, pc]
            let ds = [da, db, dc]
            let sides = [sa, sb, sc]
            for e in 0..<3 {
                let i = e
                let j = (e + 1) % 3
                if sides[i] == sides[j] { continue }
                let denominator = ds[i] - ds[j]
                if denominator == 0 { continue }
                let s = ds[i] / denominator
                let p = pts[i] + (pts[j] - pts[i]) * s
                hits.append(P2Key(axis.project(p)))
            }
            if hits.count == 2, hits[0] != hits[1] {
                segments.append(Segment(a: hits[0], b: hits[1]))
            }
        }

        if segments.isEmpty { return [] }
        let chains = chainLoops(segments: segments)
        if chains.isEmpty { return [] }

        // Sort by 2D bbox area descending (ties broken deterministically).
        let sorted = chains.enumerated().sorted { lhs, rhs in
            let al = bboxArea(lhs.element)
            let ar = bboxArea(rhs.element)
            if al != ar { return al > ar }
            return lhs.offset < rhs.offset
        }

        var out: [[[Double]]] = []
        for item in sorted.prefix(loopMax) {
            let simplified = simplify(chain: item.element)
            if simplified.count >= 3 {
                out.append(simplified.map { [round3($0.x), round3($0.y)] })
            }
        }
        return out
    }

    static func bboxArea(_ pts: [Vec2]) -> Double {
        var lo = Vec2(Double.infinity, Double.infinity)
        var hi = Vec2(-Double.infinity, -Double.infinity)
        for p in pts {
            lo.x = min(lo.x, p.x)
            lo.y = min(lo.y, p.y)
            hi.x = max(hi.x, p.x)
            hi.y = max(hi.y, p.y)
        }
        if !lo.x.isFinite { return 0 }
        return max(0, hi.x - lo.x) * max(0, hi.y - lo.y)
    }

    // MARK: Chaining (undirected-segment DFS for the longest closed cycle)

    static func chainLoops(segments: [Segment]) -> [[Vec2]] {
        let n = segments.count
        var adjacency: [P2Key: [(seg: Int, to: P2Key)]] = [:]
        adjacency.reserveCapacity(n * 2)
        for (i, s) in segments.enumerated() {
            adjacency[s.a, default: []].append((seg: i, to: s.b))
            adjacency[s.b, default: []].append((seg: i, to: s.a))
        }

        var alive = [Bool](repeating: true, count: n)
        var loops: [[Vec2]] = []
        var explored = 0
        let explorationCap = 60_000_000  // last-resort guard against pathological input

        while true {
            var bestLoop: [P2Key]? = nil
            var bestSegments: [Int] = []
            var failedSteps = 0
            var dropCandidate = -1

            for i in 0..<n where alive[i] {
                for direction in 0..<2 {
                    var budget = chainBudget
                    let found = walk(
                        segments: segments, adjacency: adjacency, alive: alive,
                        start: i, direction: direction, budget: &budget)
                    let spent = chainBudget - budget
                    explored += spent
                    if let found = found {
                        if bestLoop == nil || found.points.count > bestLoop!.count {
                            bestLoop = found.points
                            bestSegments = found.segments
                        }
                    } else if spent > failedSteps {
                        failedSteps = spent
                        dropCandidate = i
                    }
                }
                if explored > explorationCap { break }
            }

            if let loop = bestLoop {
                loops.append(loop.map { $0.point })
                for s in bestSegments { alive[s] = false }
                if loops.count >= loopCap { break }
                continue
            }

            // Nothing closed: drop one segment so the walk makes progress.
            var victim = dropCandidate
            if victim < 0 {
                victim = (0..<n).first { alive[$0] } ?? -1
            }
            if victim < 0 { break }
            alive[victim] = false
            if explored > explorationCap { break }
            if !alive.contains(true) { break }
        }

        return loops
    }

    /// Depth-first walk from one segment in one direction.  Returns the longest
    /// closed cycle found within `budget` steps, together with its segments.
    static func walk(
        segments: [Segment], adjacency: [P2Key: [(seg: Int, to: P2Key)]], alive: [Bool],
        start: Int, direction: Int, budget: inout Int
    ) -> (points: [P2Key], segments: [Int])? {
        let seg = segments[start]
        let origin = direction == 0 ? seg.a : seg.b
        let first = direction == 0 ? seg.b : seg.a

        var used = [Bool](repeating: false, count: segments.count)
        used[start] = true
        var path: [P2Key] = [origin, first]
        var entering: [Int] = [start]  // entering[k] is the segment leading to path[k + 1]
        var cursorStack: [Int] = [0]
        var best: (points: [P2Key], segments: [Int])? = nil

        while !cursorStack.isEmpty && budget > 0 {
            let depth = cursorStack.count - 1
            let point = path[depth + 1]
            let options = adjacency[point] ?? []
            let cursor = cursorStack[depth]
            if cursor >= options.count {
                // Backtrack.
                cursorStack.removeLast()
                let segIn = entering.removeLast()
                used[segIn] = false
                path.removeLast()
                continue
            }
            cursorStack[depth] = cursor + 1
            budget -= 1
            let candidate = options[cursor]
            if !alive[candidate.seg] || used[candidate.seg] { continue }
            if candidate.to == origin {
                // Closed cycle.  Require at least three segments (2-gons are noise).
                if path.count >= 3 {
                    let loop = path + [origin]
                    if best == nil || loop.count > best!.points.count {
                        best = (loop, entering + [candidate.seg])
                    }
                }
                continue
            }
            used[candidate.seg] = true
            path.append(candidate.to)
            entering.append(candidate.seg)
            cursorStack.append(0)
        }
        return best
    }

    // MARK: Simplification chain

    static func simplify(chain: [Vec2]) -> [Vec2] {
        var pts = rdp(chain, tolerance: dpTol)
        if pts.count > pointMax + 1 {
            pts = rdp(chain, tolerance: dpTolLoose)
        }
        // (3) drop the closing repeat
        if pts.count > 1, pts.first == pts.last { pts.removeLast() }
        let n = pts.count
        if n < 3 { return pts }

        // (3b) remove vertices within 0.05 of the line through their cyclic neighbours
        var kept: [Vec2] = []
        kept.reserveCapacity(n)
        for i in 0..<n {
            let prev = pts[(i + n - 1) % n]
            let next = pts[(i + 1) % n]
            if distanceToLine(pts[i], prev, next) >= dpTol { kept.append(pts[i]) }
        }
        // (4) drop the loop if fewer than three points remain
        if kept.count < 3 { return [] }

        // (5) thin by stride when still too dense
        if kept.count > pointMax {
            let stride = (kept.count + pointMax - 1) / pointMax
            var thinned: [Vec2] = []
            var i = 0
            while i < kept.count {
                thinned.append(kept[i])
                i += stride
            }
            kept = thinned
        }
        return kept
    }

    /// Ramer–Douglas–Peucker on an open polyline; endpoints are always kept.
    static func rdp(_ pts: [Vec2], tolerance: Double) -> [Vec2] {
        let n = pts.count
        if n < 3 { return pts }
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true
        var stack: [(Int, Int)] = [(0, n - 1)]
        while let (i, j) = stack.popLast() {
            if j <= i + 1 { continue }
            var maxDistance = -1.0
            var index = -1
            for k in (i + 1)..<j {
                let d = distanceToLine(pts[k], pts[i], pts[j])
                if d > maxDistance {
                    maxDistance = d
                    index = k
                }
            }
            if maxDistance > tolerance && index > i && index < j {
                keep[index] = true
                stack.append((i, index))
                stack.append((index, j))
            }
        }
        var out: [Vec2] = []
        out.reserveCapacity(n)
        for i in 0..<n where keep[i] { out.append(pts[i]) }
        return out
    }

    /// Distance from `p` to the infinite line through `a` and `b` (point distance
    /// when the line degenerates).
    static func distanceToLine(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        if lengthSquared < 1e-18 {
            return (p - a).length
        }
        let cross = dx * (p.y - a.y) - dy * (p.x - a.x)
        return abs(cross) / lengthSquared.squareRoot()
    }

    // MARK: Rounding helpers

    @inline(__always)
    static func round4(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 10000).rounded() / 10000
        return r == 0 ? 0 : r
    }

    @inline(__always)
    static func round3(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 1000).rounded() / 1000
        return r == 0 ? 0 : r
    }
}

// MARK: - Prompt block

public enum MeshPromptBlock {
    public static let sectionIntro =
        "Exact cross-section outlines — closed loops, mm, absolute part coordinates, "
        + "section plane perpendicular to the axis at the given offset. Rebuild the 2D "
        + "profiles from EXACTLY these vertices; do not add, drop, or straighten edges.\n"

    public static let footer =
        "Reconstruct the DESIGN INTENT (holes, pockets, fillets, revolve profiles) as clean "
        + "parametric code — mesh import is not available. Match the bounding box and volume "
        + "within a few percent. State the dimensions you inferred.]"

    public static func header(name: String) -> String {
        "[Uploaded STL mesh \"\(name)\" — reverse-engineer this part into parametric CAD.\n"
            + "STL files are unitless; all figures are raw STL units — treat them as millimetres "
            + "unless the user says otherwise.\n"
    }

    /// The exact block appended to the user message (see the analysis spec §1.1).
    public static func format(name: String, profile: MeshProfile, maxChars: Int = 8000) -> String {
        let head = header(name: name)
        let tail = footer
        let stats = profile.stats

        var out = head
        out += "Mesh: \(grouped(stats.triangles)) triangles, \(stats.components) "
            + "\(stats.components == 1 ? "body" : "bodies"), "
            + "\(stats.watertight ? "watertight" : "not watertight"), "
            + "volume \(n2(stats.volume)), area \(n2(stats.area)).\n"

        if let faces = stats.faceTypes, let line = faceLine(faces) {
            out += line
        }

        let lo = padded(stats.bboxMin)
        let hi = padded(stats.bboxMax)
        let size = padded(stats.bboxSize)
        out += "Bounding box: x \(n2(lo[0]))..\(n2(hi[0])), y \(n2(lo[1]))..\(n2(hi[1])), "
            + "z \(n2(lo[2]))..\(n2(hi[2])) "
            + "(\(n2(size[0])) x \(n2(size[1])) x \(n2(size[2]))).\n"

        // Section block: the cap covers the intro plus the loop lines.
        let cap = max(maxChars - head.count - tail.count, 0)
        var sectionText = ""
        var omitted = 0
        if sectionIntro.count <= cap {
            sectionText = sectionIntro
            for (index, section) in profile.sections.enumerated() {
                var lines = ""
                for loop in section.loops where !loop.isEmpty {
                    let points = loop.map { "(\(n2($0.count > 0 ? $0[0] : 0)), \(n2($0.count > 1 ? $0[1] : 0)))" }
                        .joined(separator: " -> ")
                    lines += "\(section.axis)=\(n2(section.offset)): \(points) -> [closes]\n"
                }
                if lines.isEmpty { continue }
                if sectionText.count + lines.count <= cap {
                    sectionText += lines
                } else {
                    omitted = profile.sections.count - index
                    break
                }
            }
        } else {
            omitted = profile.sections.filter { !$0.loops.isEmpty }.count
        }
        if omitted > 0 {
            sectionText += "[\(omitted) later sections omitted]\n"
        }
        out += sectionText
        out += tail
        return out
    }

    /// `n2/1`: 2 dp, trailing zeros trimmed to at least one decimal, thousands
    /// separators on the integer part.
    public static func n2(_ value: Double) -> String {
        guard value.isFinite else { return "0.0" }
        let rounded = (value * 100).rounded() / 100
        let negative = rounded < 0
        let magnitude = abs(rounded)
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), magnitude)
        if !text.contains(".") { text += ".00" }
        var parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 1 { parts.append("00") }
        let integerPart = String(parts[0])
        var fractionPart = String(parts[1])
        while fractionPart.count > 1 && fractionPart.hasSuffix("0") {
            fractionPart.removeLast()
        }
        let sign = negative ? "-" : ""
        return sign + group(integerPart) + "." + fractionPart
    }

    /// Comma-grouped integer (used for triangle counts).
    public static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return value < 0 ? "-" + out : out
    }

    static func group(_ digits: String) -> String {
        var out = ""
        let chars = Array(digits)
        for (i, ch) in chars.enumerated() {
            if i > 0 && (chars.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return out
    }

    static func padded(_ values: [Double]) -> [Double] {
        var out = values
        while out.count < 3 { out.append(0) }
        return Array(out.prefix(3))
    }

    /// `Faces: 12 planes, 3 cylinders, 1 cone.` in canonical order.
    public static func faceLine(_ counts: [String: Int]) -> String? {
        let canonical: [(key: String, singular: String, plural: String)] = [
            ("plane", "plane", "planes"),
            ("cylinder", "cylinder", "cylinders"),
            ("cone", "cone", "cones"),
            ("torus", "torus", "tori"),
            ("sphere", "sphere", "spheres"),
            ("bspline", "bspline", "bsplines"),
        ]
        var parts: [String] = []
        for entry in canonical {
            guard let n = counts[entry.key], n > 0 else { continue }
            parts.append("\(n) \(n == 1 ? entry.singular : entry.plural)")
        }
        if parts.isEmpty { return nil }
        return "Faces: " + parts.joined(separator: ", ") + ".\n"
    }
}
