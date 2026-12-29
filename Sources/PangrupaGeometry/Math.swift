// Pangrupa — 3D vector math primitives.

import Foundation

public struct Vec2: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }

    public var length: Double { (x * x + y * y).squareRoot() }
    public var normalized: Vec2 {
        let l = length
        return l > 0 ? self / l : self
    }

    public func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    public func cross(_ o: Vec2) -> Double { x * o.y - y * o.x }
}

public struct Vec3: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(0, 0, 0)
    public static let unitX = Vec3(1, 0, 0)
    public static let unitY = Vec3(0, 1, 0)
    public static let unitZ = Vec3(0, 0, 1)

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func * (s: Double, a: Vec3) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }

    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var lengthSquared: Double { x * x + y * y + z * z }
    public var normalized: Vec3 {
        let l = length
        return l > 0 ? self / l : self
    }

    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vec3) -> Vec3 {
        Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }

    public func distance(to o: Vec3) -> Double { (self - o).length }
    public func min(_ o: Vec3) -> Vec3 { Vec3(Swift.min(x, o.x), Swift.min(y, o.y), Swift.min(z, o.z)) }
    public func max(_ o: Vec3) -> Vec3 { Vec3(Swift.max(x, o.x), Swift.max(y, o.y), Swift.max(z, o.z)) }
}

/// Axis-aligned bounding box.
public struct BBox: Equatable, Sendable {
    public var min: Vec3
    public var max: Vec3

    public init(min: Vec3, max: Vec3) {
        self.min = min
        self.max = max
    }

    public init(points: [Vec3]) {
        guard let first = points.first else {
            self.min = .zero
            self.max = .zero
            return
        }
        var lo = first
        var hi = first
        for p in points.dropFirst() {
            lo = lo.min(p)
            hi = hi.max(p)
        }
        self.min = lo
        self.max = hi
    }

    public var size: Vec3 { max - min }
    public var center: Vec3 { (min + max) * 0.5 }
    public var isFinite: Bool {
        min.x.isFinite && min.y.isFinite && min.z.isFinite
            && max.x.isFinite && max.y.isFinite && max.z.isFinite
    }

    public func union(_ o: BBox) -> BBox { BBox(min: min.min(o.min), max: max.max(o.max)) }
}

/// A plane in 3D space: an origin, an x axis, a y axis and the normal (z axis).
public struct Plane: Equatable, Sendable {
    public var origin: Vec3
    public var xAxis: Vec3
    public var yAxis: Vec3
    public var zAxis: Vec3

    public init(origin: Vec3 = .zero, xAxis: Vec3, yAxis: Vec3, zAxis: Vec3) {
        self.origin = origin
        self.xAxis = xAxis.normalized
        self.yAxis = yAxis.normalized
        self.zAxis = zAxis.normalized
    }

    public static let xy = Plane(origin: .zero, xAxis: .unitX, yAxis: .unitY, zAxis: .unitZ)
    public static let xz = Plane(origin: .zero, xAxis: .unitX, yAxis: .unitZ, zAxis: Vec3(0, -1, 0))
    public static let yz = Plane(origin: .zero, xAxis: .unitY, yAxis: .unitZ, zAxis: .unitX)

    /// Plane through `origin` with the given normal; x axis derived deterministically.
    public init(origin: Vec3, normal: Vec3) {
        let z = normal.normalized
        let reference: Vec3 = abs(z.z) > 0.999 ? .unitX : .unitZ
        let x = reference.cross(z).normalized
        let y = z.cross(x).normalized
        self.init(origin: origin, xAxis: x, yAxis: y, zAxis: z)
    }

    public init(origin: Vec3, zAxis: Vec3, xAxis: Vec3) {
        let z = zAxis.normalized
        var x = xAxis - z * xAxis.dot(z)
        if x.length < 1e-9 {
            let reference: Vec3 = abs(z.z) > 0.999 ? .unitX : .unitZ
            x = reference.cross(z)
        }
        x = x.normalized
        let y = z.cross(x).normalized
        self.init(origin: origin, xAxis: x, yAxis: y, zAxis: z)
    }

    public func to3D(_ p: Vec2) -> Vec3 {
        origin + xAxis * p.x + yAxis * p.y
    }

    public func to2D(_ p: Vec3) -> Vec2 {
        let d = p - origin
        return Vec2(d.dot(xAxis), d.dot(yAxis))
    }

    public func translated(by offset: Vec3) -> Plane {
        Plane(origin: origin + offset, xAxis: xAxis, yAxis: yAxis, zAxis: zAxis)
    }
}

/// Rigid + uniform-scale transform, stored as a 4x4 matrix in row-major order.
public struct Transform: Equatable, Sendable {
    public var m: [Double]  // 16 elements, row-major

    public init(_ m: [Double]) {
        precondition(m.count == 16)
        self.m = m
    }

    public static let identity = Transform([
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    ])

    public static func translation(_ t: Vec3) -> Transform {
        Transform([
            1, 0, 0, t.x,
            0, 1, 0, t.y,
            0, 0, 1, t.z,
            0, 0, 0, 1,
        ])
    }

    public static func scaling(_ s: Vec3) -> Transform {
        Transform([
            s.x, 0, 0, 0,
            0, s.y, 0, 0,
            0, 0, s.z, 0,
            0, 0, 0, 1,
        ])
    }

    /// Rotation of `degrees` about a unit axis (Rodrigues).
    public static func rotation(axis: Vec3, degrees: Double) -> Transform {
        let a = axis.normalized
        let r = degrees * Double.pi / 180
        let c = cos(r)
        let s = sin(r)
        let t = 1 - c
        return Transform([
            t * a.x * a.x + c, t * a.x * a.y - s * a.z, t * a.x * a.z + s * a.y, 0,
            t * a.x * a.y + s * a.z, t * a.y * a.y + c, t * a.y * a.z - s * a.x, 0,
            t * a.x * a.z - s * a.y, t * a.y * a.z + s * a.x, t * a.z * a.z + c, 0,
            0, 0, 0, 1,
        ])
    }

    public static func rotationX(_ degrees: Double) -> Transform { rotation(axis: .unitX, degrees: degrees) }
    public static func rotationY(_ degrees: Double) -> Transform { rotation(axis: .unitY, degrees: degrees) }
    public static func rotationZ(_ degrees: Double) -> Transform { rotation(axis: .unitZ, degrees: degrees) }

    /// Maps the local frame of `plane` onto world space.
    public static func plane(_ p: Plane) -> Transform {
        Transform([
            p.xAxis.x, p.yAxis.x, p.zAxis.x, p.origin.x,
            p.xAxis.y, p.yAxis.y, p.zAxis.y, p.origin.y,
            p.xAxis.z, p.yAxis.z, p.zAxis.z, p.origin.z,
            0, 0, 0, 1,
        ])
    }

    /// Composition: `a.then(b)` applies `a` first, then `b`.
    public func then(_ o: Transform) -> Transform {
        var r = [Double](repeating: 0, count: 16)
        for i in 0..<4 {
            for j in 0..<4 {
                var sum = 0.0
                for k in 0..<4 { sum += o.m[i * 4 + k] * m[k * 4 + j] }
                r[i * 4 + j] = sum
            }
        }
        return Transform(r)
    }

    public func apply(_ p: Vec3) -> Vec3 {
        Vec3(
            m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3],
            m[4] * p.x + m[5] * p.y + m[6] * p.z + m[7],
            m[8] * p.x + m[9] * p.y + m[10] * p.z + m[11]
        )
    }

    public func applyDirection(_ v: Vec3) -> Vec3 {
        Vec3(
            m[0] * v.x + m[1] * v.y + m[2] * v.z,
            m[4] * v.x + m[5] * v.y + m[6] * v.z,
            m[8] * v.x + m[9] * v.y + m[10] * v.z
        )
    }

    /// Determinant of the upper-left 3x3; negative means the transform mirrors.
    public var orientationFlip: Bool {
        let a = m[0], b = m[1], c = m[2]
        let d = m[4], e = m[5], f = m[6]
        let g = m[8], h = m[9], i = m[10]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        return det < 0
    }
}
