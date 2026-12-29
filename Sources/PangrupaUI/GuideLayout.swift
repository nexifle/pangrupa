import Foundation
import PangrupaGeometry

/// Platform-independent screen-space layout for display-only precision guides.
/// Both the OpenGL overlay (`GLGuides`) and the Cairo overlay (`DimensionOverlay`)
/// consume this layout so lines, ticks, leaders, dots and horizontal upright
/// labels stay identically positioned and readable across camera poses.
enum GuideLayout {
    typealias Point = SIMD2<Double>

    struct Rect: Equatable {
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double

        func intersects(_ other: Rect) -> Bool {
            minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
        }
    }

    enum StrokeKind: Equatable {
        case witness
        case dimensionLine
        case tick
        case leader
        case construction
        case boxDashed
    }

    struct Stroke: Equatable {
        let a: Point
        let b: Point
        let kind: StrokeKind
    }

    struct Dot: Equatable {
        let center: Point
        let radius: Double
    }

    struct PlacedLabel: Equatable {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let isInline: Bool
        let hasLeader: Bool
        let anchorX: Double
        let anchorY: Double
    }

    struct Result: Equatable {
        let strokes: [Stroke]
        let dots: [Dot]
        let labels: [PlacedLabel]
    }

    private struct DimensionItem {
        let a: Point
        let b: Point
        let axis: Point
        let outward: Point
        let length: Double
        let label: String?
        let isOverall: Bool
        let visible: Bool
    }

    private struct FreeLabelItem {
        let text: String
        let anchor: Point
        let preferred: Point
    }

    static func build(
        guides: [Guide],
        camera: ProjectionCamera,
        box: BBox,
        widthPt: Double,
        heightPt: Double,
        displayScale: Double,
        measureLabel: (String) -> (width: Double, height: Double)?
    ) -> Result {
        let scale = max(1.0, displayScale)
        let width = max(1.0, widthPt)
        let height = max(1.0, heightPt)

        var strokes: [Stroke] = []
        var dots: [Dot] = []
        var placedLabels: [PlacedLabel] = []
        var placedRects: [Rect] = []

        func project(_ p: Vec3) -> Point? {
            guard let v = camera.project(p) else { return nil }
            return Point(v.x, v.y) / scale
        }

        func segmentVisible(_ a: Point, _ b: Point) -> Bool {
            let minX = min(a.x, b.x)
            let maxX = max(a.x, b.x)
            let minY = min(a.y, b.y)
            let maxY = max(a.y, b.y)
            return maxX >= -24.0 && minX <= width + 24.0 && maxY >= -24.0 && minY <= height + 24.0
        }

        let center = project(box.center) ?? Point(width * 0.5, height * 0.5)
        let corners = (0..<8).map { i in
            project(Vec3(
                i & 1 == 0 ? box.min.x : box.max.x,
                i & 2 == 0 ? box.min.y : box.max.y,
                i & 4 == 0 ? box.min.z : box.max.z
            ))
        }

        func silhouette(_ segment: GuideSegment) -> (Point, Point, Point)? {
            let delta = segment.b - segment.a
            let tolerance = box.size.length * 1e-6
            let mask: Int
            if (delta - Vec3(box.size.x, 0, 0)).length < tolerance { mask = 1 }
            else if (delta - Vec3(0, box.size.y, 0)).length < tolerance { mask = 2 }
            else if (delta - Vec3(0, 0, box.size.z)).length < tolerance { mask = 4 }
            else { return nil }
            for i in 0..<8 where i & mask == 0 {
                guard let p = corners[i], let q = corners[i | mask] else { continue }
                let length = hypot(q.x - p.x, q.y - p.y)
                guard length > 1 else { continue }
                var normal = Point(p.y - q.y, q.x - p.x) / length
                if (mask == 4 ? normal.x : normal.y) < 0 { normal = -normal }
                if corners.compactMap({ $0 }).allSatisfy({ (($0 - p) * normal).sum() <= 0.01 }) {
                    return (p, q, normal)
                }
            }
            return nil
        }

        var customDimensions: [DimensionItem] = []
        var overallDimensions: [DimensionItem] = []
        var freeLabels: [FreeLabelItem] = []

        for guide in guides {
            if guide.kind != .dimension {
                var top = Double.infinity
                var left = Double.infinity
                var right = -Double.infinity
                let kind: StrokeKind = guide.kind == .box ? .boxDashed : .construction
                for segment in guide.segments {
                    guard let a = project(segment.a), let b = project(segment.b) else { continue }
                    top = min(top, a.y, b.y)
                    left = min(left, a.x, b.x)
                    right = max(right, a.x, b.x)
                    strokes.append(Stroke(a: a, b: b, kind: kind))
                }
                if let text = guide.label, !text.isEmpty,
                   let worldAnchor = guide.labelAnchor,
                   let p = project(worldAnchor),
                   top.isFinite
                {
                    if guide.kind == .box {
                        let anchor = Point((left + right) * 0.5, top)
                        freeLabels.append(FreeLabelItem(text: text, anchor: anchor, preferred: anchor + Point(0, -10.0)))
                    } else {
                        freeLabels.append(FreeLabelItem(text: text, anchor: p, preferred: p + Point(0, -10.0)))
                    }
                }
                continue
            }

            guard let main = guide.segments.first(where: \.strong),
                  var a = project(main.a), var b = project(main.b)
            else { continue }

            let witnesses = guide.segments.filter { !$0.strong }
            let edge = witnesses.count == 2 ? silhouette(main) : nil
            if let (start, end, normal) = edge {
                a = start + normal * 26.0
                b = end + normal * 26.0
            }

            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0.5 else { continue }
            let axis = (b - a) / length
            let perp = Point(-axis.y, axis.x)

            let outward: Point
            let witnessStarts: (Point, Point)?
            if let (start, end, normal) = edge {
                outward = normal
                witnessStarts = (start, end)
            } else if witnesses.count == 2,
                      let start = project(witnesses[0].a),
                      let end = project(witnesses[1].a)
            {
                let witnessShift = (a + b) * 0.5 - (start + end) * 0.5
                let signedShift = witnessShift.x * perp.x + witnessShift.y * perp.y
                if abs(signedShift) > 1.0 {
                    outward = signedShift >= 0 ? perp : -perp
                } else {
                    let midSide = (a + b) * 0.5 - center
                    outward = (midSide.x * perp.x + midSide.y * perp.y) >= 0 ? perp : -perp
                }
                let lift = max(0.0, 16.0 - abs(signedShift))
                a += outward * lift
                b += outward * lift
                witnessStarts = (start, end)
            } else {
                let midSide = (a + b) * 0.5 - center
                outward = (midSide.x * perp.x + midSide.y * perp.y) >= 0 ? perp : -perp
                witnessStarts = nil
            }

            if let (start, end) = witnessStarts {
                for (origin, tip) in [(start, a), (end, b)] {
                    let direction = (tip - origin) / max(1.0, hypot(tip.x - origin.x, tip.y - origin.y))
                    strokes.append(Stroke(a: origin + direction * 2.0, b: tip + direction * 4.0, kind: .witness))
                }
            }

            let tick = (axis + perp) * 3.4
            for point in [a, b] {
                strokes.append(Stroke(a: point - tick, b: point + tick, kind: .tick))
            }

            let item = DimensionItem(
                a: a,
                b: b,
                axis: axis,
                outward: outward,
                length: length,
                label: guide.label,
                isOverall: edge != nil,
                visible: segmentVisible(a, b)
            )
            if item.isOverall {
                overallDimensions.append(item)
            } else {
                customDimensions.append(item)
            }
        }

        let topInset = height > 420.0 ? 74.0 : 6.0
        let bottomInset = height > 420.0 ? 64.0 : 6.0
        let sideInset = 8.0

        func clamp(_ p: Point, rx: Double, ry: Double) -> Point {
            let minX = sideInset + rx
            let maxX = width - sideInset - rx
            let minY = topInset + ry
            let maxY = height - bottomInset - ry
            let x = minX <= maxX ? min(maxX, max(minX, p.x)) : width * 0.5
            let y = minY <= maxY ? min(maxY, max(minY, p.y)) : height * 0.5
            return Point(x, y)
        }

        func isInsideSafeFrame(_ p: Point, rx: Double, ry: Double) -> Bool {
            p.x >= sideInset + rx && p.x <= width - sideInset - rx
                && p.y >= topInset + ry && p.y <= height - bottomInset - ry
        }

        func rotated(_ v: Point, _ radians: Double) -> Point {
            let c = cos(radians)
            let s = sin(radians)
            return Point(v.x * c - v.y * s, v.x * s + v.y * c)
        }

        func leaderInfo(from p: Point, to anchor: Point, w: Double, h: Double) -> (start: Point, emit: Bool, edgeDist: Double, dist: Double) {
            let toAnchor = anchor - p
            let dist = hypot(toAnchor.x, toAnchor.y)
            let ux = toAnchor.x / max(1e-6, dist)
            let uy = toAnchor.y / max(1e-6, dist)
            let ex = abs(ux) > 1e-6 ? (w * 0.5 + 4.0) / abs(ux) : .infinity
            let ey = abs(uy) > 1e-6 ? (h * 0.5 + 3.0) / abs(uy) : .infinity
            let edgeDist = min(ex, ey)
            let start = p + Point(ux, uy) * edgeDist
            return (start, dist > edgeDist + 2.5, edgeDist, dist)
        }

        let deg = Double.pi / 180.0
        let orderedDimensions = customDimensions + overallDimensions

        for item in orderedDimensions {
            let a = item.a
            let b = item.b
            let axis = item.axis
            let outward = item.outward
            let length = item.length

            guard let text = item.label, !text.isEmpty,
                  item.visible,
                  let measured = measureLabel(text)
            else {
                strokes.append(Stroke(a: a - axis * 4.0, b: b + axis * 4.0, kind: .dimensionLine))
                continue
            }

            let w = measured.width
            let h = measured.height
            let rx = w * 0.5 + 4.5
            let ry = h * 0.5 + 3.5

            guard 2.0 * rx < width - 2.0 * sideInset,
                  2.0 * ry < height - topInset - bottomInset
            else {
                strokes.append(Stroke(a: a - axis * 4.0, b: b + axis * 4.0, kind: .dimensionLine))
                continue
            }

            let mid = (a + b) * 0.5
            var placed = false

            // Phase A: inline centered horizontal label with clean dimension line break.
            let breakPadX = w * 0.5 + 5.0
            let breakPadY = h * 0.5 + 3.0
            let tx = abs(axis.x) > 1e-6 ? breakPadX / abs(axis.x) : .infinity
            let ty = abs(axis.y) > 1e-6 ? breakPadY / abs(axis.y) : .infinity
            let breakHalf = min(tx, ty)
            let minStub = 7.0

            if length >= 2.0 * breakHalf + 2.0 * minStub {
                let maxSlide = max(0.0, length * 0.5 - breakHalf - minStub)
                var slides: [Double] = [0.0]
                if maxSlide >= 8.0 {
                    let s = min(maxSlide, 14.0)
                    slides.append(s)
                    slides.append(-s)
                }
                if maxSlide >= 24.0 {
                    let s = min(maxSlide, 28.0)
                    slides.append(s)
                    slides.append(-s)
                }
                if maxSlide >= 44.0 {
                    let s = min(maxSlide, length * 0.22)
                    slides.append(s)
                    slides.append(-s)
                }
                for slide in slides {
                    let rawP = mid + axis * slide
                    guard isInsideSafeFrame(rawP, rx: rx, ry: ry) else { continue }
                    let rect = Rect(minX: rawP.x - rx, minY: rawP.y - ry, maxX: rawP.x + rx, maxY: rawP.y + ry)
                    guard !placedRects.contains(where: { $0.intersects(rect) }) else { continue }
                    strokes.append(Stroke(a: a - axis * 4.0, b: rawP - axis * breakHalf, kind: .dimensionLine))
                    strokes.append(Stroke(a: rawP + axis * breakHalf, b: b + axis * 4.0, kind: .dimensionLine))
                    placedRects.append(rect)
                    placedLabels.append(PlacedLabel(
                        text: text,
                        x: rawP.x,
                        y: rawP.y,
                        width: w,
                        height: h,
                        isInline: true,
                        hasLeader: false,
                        anchorX: rawP.x,
                        anchorY: rawP.y
                    ))
                    placed = true
                    break
                }
            }

            if placed { continue }

            // Phase B: bounded external search with leader line and anchor dot.
            strokes.append(Stroke(a: a - axis * 4.0, b: b + axis * 4.0, kind: .dimensionLine))

            func boxExtent(_ dir: Point) -> Double {
                abs(dir.x) * rx + abs(dir.y) * ry
            }

            var candidates: [(pos: Point, anchor: Point, drawDot: Bool)] = []
            // 1. Outward from midpoint.
            candidates.append((mid + outward * (boxExtent(outward) + 8.0), mid, true))
            // 2. Just past either end along the axis.
            candidates.append((b + axis * (boxExtent(axis) + 8.0), b, false))
            candidates.append((a - axis * (boxExtent(axis) + 8.0), a, false))
            // 3. Fan around outward.
            for angle in [30.0, -30.0, 60.0, -60.0] {
                let dir = rotated(outward, angle * deg)
                candidates.append((mid + dir * (boxExtent(dir) + 10.0), mid, true))
            }
            // 4. Opposite side.
            candidates.append((mid - outward * (boxExtent(outward) + 8.0), mid, true))
            // 5. Ring 2.
            for angle in [0.0, 30.0, -30.0, 60.0, -60.0, 90.0, -90.0, 180.0] {
                let dir = rotated(outward, angle * deg)
                candidates.append((mid + dir * (boxExtent(dir) + 26.0), mid, true))
            }
            // 6. Ring 3.
            for angle in [0.0, 35.0, -35.0, 70.0, -70.0, 180.0] {
                let dir = rotated(outward, angle * deg)
                candidates.append((mid + dir * (boxExtent(dir) + 46.0), mid, true))
            }

            for candidate in candidates {
                let p = clamp(candidate.pos, rx: rx, ry: ry)
                let rect = Rect(minX: p.x - rx, minY: p.y - ry, maxX: p.x + rx, maxY: p.y + ry)
                guard !placedRects.contains(where: { $0.intersects(rect) }) else { continue }
                let info = leaderInfo(from: p, to: candidate.anchor, w: w, h: h)
                if info.emit {
                    strokes.append(Stroke(a: info.start, b: candidate.anchor, kind: .leader))
                    if candidate.drawDot {
                        dots.append(Dot(center: candidate.anchor, radius: 2.2))
                    }
                }
                placedRects.append(rect)
                placedLabels.append(PlacedLabel(
                    text: text,
                    x: p.x,
                    y: p.y,
                    width: w,
                    height: h,
                    isInline: false,
                    hasLeader: info.emit,
                    anchorX: candidate.anchor.x,
                    anchorY: candidate.anchor.y
                ))
                break
            }
        }

        // Free labels for construction lines and guide boxes.
        for item in freeLabels {
            guard let measured = measureLabel(item.text) else { continue }
            let w = measured.width
            let h = measured.height
            let rx = w * 0.5 + 4.5
            let ry = h * 0.5 + 3.5
            guard 2.0 * rx < width - 2.0 * sideInset,
                  2.0 * ry < height - topInset - bottomInset
            else { continue }

            var candidates: [Point] = [item.preferred]
            for lane in 1...4 {
                candidates.append(item.preferred + Point(0, -Double(lane) * (h + 8.0)))
            }
            candidates.append(item.preferred + Point(rx + 12.0, 0))
            candidates.append(item.preferred + Point(-(rx + 12.0), 0))

            for rawP in candidates {
                let p = clamp(rawP, rx: rx, ry: ry)
                let rect = Rect(minX: p.x - rx, minY: p.y - ry, maxX: p.x + rx, maxY: p.y + ry)
                guard !placedRects.contains(where: { $0.intersects(rect) }) else { continue }
                let info = leaderInfo(from: p, to: item.anchor, w: w, h: h)
                let emitLeader = info.dist > info.edgeDist + 6.0
                if emitLeader {
                    strokes.append(Stroke(a: info.start, b: item.anchor, kind: .leader))
                }
                placedRects.append(rect)
                placedLabels.append(PlacedLabel(
                    text: item.text,
                    x: p.x,
                    y: p.y,
                    width: w,
                    height: h,
                    isInline: false,
                    hasLeader: emitLeader,
                    anchorX: item.anchor.x,
                    anchorY: item.anchor.y
                ))
                break
            }
        }

        return Result(strokes: strokes, dots: dots, labels: placedLabels)
    }
}
