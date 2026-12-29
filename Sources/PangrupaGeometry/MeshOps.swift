// Pangrupa — convenience transforms and booleans on `Mesh`.
//
// Units: millimetres (mm). World frame: right-handed, Z-up.

import Foundation

extension Mesh {

    // MARK: - Transforms

    /// Rotates the mesh by `degrees` about `axis` (right-hand rule, degrees).
    ///
    /// `axis` is normalised first, so the result only depends on its
    /// direction. Rotations preserve volume and orientation.
    public func rotated(axis: Vec3, degrees: Double) -> Mesh {
        let length = axis.length
        guard length > 0 else { return self }
        return transformed(.rotation(axis: axis / length, degrees: degrees))
    }

    /// Non-uniformly scales the mesh about the origin.
    ///
    /// A negative factor on an odd number of axes mirrors the part; the
    /// triangle winding is flipped automatically so the result stays
    /// outward-facing.
    public func scaled(_ s: Vec3) -> Mesh {
        transformed(.scaling(s))
    }

    /// Mirrors the mesh through the origin plane perpendicular to `axis`.
    ///
    /// That is the plane through the origin with normal `axis`; a point `p`
    /// maps to `p - 2 * (p · n) * n` with `n = axis.normalized`. Triangle
    /// winding is flipped so the result stays outward-facing (orientation
    /// preserving as a solid).
    public func mirrored(axis: Vec3) -> Mesh {
        let length = axis.length
        guard length > 0 else { return self }
        let n = axis / length
        // Reflection matrix I - 2nn^T (row-major 4x4, last row 0 0 0 1).
        let t = Transform([
            1 - 2 * n.x * n.x, -2 * n.x * n.y, -2 * n.x * n.z, 0,
            -2 * n.y * n.x, 1 - 2 * n.y * n.y, -2 * n.y * n.z, 0,
            -2 * n.z * n.x, -2 * n.z * n.y, 1 - 2 * n.z * n.z, 0,
            0, 0, 0, 1,
        ])
        return transformed(t)
    }

    /// Translates the mesh by an explicit x/y/z offset in millimetres.
    ///
    /// Equivalent to `translated(Vec3(x, y, z))`; both overloads exist so
    /// call sites can spell either form.
    public func translated(x: Double, y: Double, z: Double) -> Mesh {
        translated(Vec3(x, y, z))
    }

    // MARK: - Booleans

    /// Union with another closed mesh (see `CSG.union`).
    public func united(_ o: Mesh) -> Mesh { CSG.union(self, o) }

    /// Difference against another closed mesh (see `CSG.subtract`).
    public func subtracted(_ o: Mesh) -> Mesh { CSG.subtract(self, o) }

    /// Intersection with another closed mesh (see `CSG.intersect`).
    public func intersected(_ o: Mesh) -> Mesh { CSG.intersect(self, o) }

    // MARK: - Placement helpers

    /// Size of the axis-aligned bounding box (full extents) in millimetres.
    /// Zero for an empty mesh.
    public var size: Vec3 { bbox.size }

    /// Translates the mesh so the bounding box is centred on the origin in X
    /// and Y. The Z position is left untouched.
    public func centeredXY() -> Mesh {
        guard !isEmpty else { return self }
        let c = bbox.center
        return translated(Vec3(-c.x, -c.y, 0))
    }

    /// Translates the mesh so its bounding box is centred on the origin on
    /// **all three** axes. Equivalent to `centeredXY()` for Z-symmetric parts
    /// and to `baseAtZ(-size.z / 2)` for any part. Returns `self` for an empty
    /// mesh.
    public func centered() -> Mesh {
        guard !isEmpty else { return self }
        let c = bbox.center
        return translated(Vec3(-c.x, -c.y, -c.z))
    }

    /// The canonical "rest on the build plate" helper: translates the mesh so
    /// that its bounding box minimum Z equals `z` (default 0, the build plate)
    /// **and** the part is centred on the origin in X and Y.
    ///
    /// Every CAD primitive in this kernel is centred on the origin, so a
    /// script that wants a part sitting on the plate where the camera looks
    /// finishes with `.baseAtZ()`. Returns `self` for an empty mesh.
    public func baseAtZ(_ z: Double = 0) -> Mesh {
        guard !isEmpty else { return self }
        let box = bbox
        let c = box.center
        return translated(Vec3(-c.x, -c.y, z - box.min.z))
    }
}
