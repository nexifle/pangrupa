// Pangrupa — STL import and export.
//
// Units: millimetres (mm). World frame: right-handed, Z-up. The STL format
// carries no units and no transform, so files written by Pangrupa are in
// millimetres, Z-up, exactly as the mesh is stored.

import Foundation

/// Errors thrown while reading an STL file. `description` (and
/// `localizedDescription`) is the exact, user-presentable message.
public enum STLError: Error, CustomStringConvertible, LocalizedError, Equatable {

    /// One of the documented failure messages.
    case message(String)

    public var description: String {
        switch self {
        case .message(let text): return text
        }
    }

    public var errorDescription: String? { description }
}

/// Writes triangle meshes as binary STL.
public enum STLExport {

    /// The 80-byte STL header written by Pangrupa ("Pangrupa binary STL",
    /// zero padded).
    public static let headerText = "Pangrupa binary STL"

    /// Encodes `mesh` as binary STL: an 80-byte header, a little-endian u32
    /// triangle count, then 50 bytes per triangle (unit normal, three
    /// vertices, u16 attribute byte count = 0).
    ///
    /// Coordinates are written as little-endian binary floats in millimetres,
    /// Z-up, with no transform. An empty mesh produces a valid file with a
    /// count of 0.
    public static func binaryData(_ mesh: Mesh) -> Data {
        let triangles = mesh.triangles
        let count = triangles.count
        var data = Data()
        data.reserveCapacity(84 + count * 50)

        // Header: 80 bytes, ASCII text then zeros.
        var header = [UInt8](repeating: 0, count: 80)
        let bytes = Array(headerText.utf8.prefix(80))
        for (index, byte) in bytes.enumerated() { header[index] = byte }
        data.append(contentsOf: header)

        appendUInt32(UInt32(truncatingIfNeeded: count), to: &data)

        for triangle in triangles {
            let normal = triangle.unitNormal
            appendFloat(clean(Float(normal.x)), to: &data)
            appendFloat(clean(Float(normal.y)), to: &data)
            appendFloat(clean(Float(normal.z)), to: &data)
            for point in [triangle.a, triangle.b, triangle.c] {
                appendFloat(clean(Float(point.x)), to: &data)
                appendFloat(clean(Float(point.y)), to: &data)
                appendFloat(clean(Float(point.z)), to: &data)
            }
            data.append(0)  // attribute byte count (u16, LE)
            data.append(0)
        }
        return data
    }

    /// Writes the binary STL for `mesh` to `url`, replacing any existing file.
    public static func write(_ mesh: Mesh, to url: URL) throws {
        try binaryData(mesh).write(to: url)
    }

    /// Normalises negative zero and non-finite values so the file never
    /// carries `-0.0` or a stray `NaN` bit pattern.
    @inline(__always)
    private static func clean(_ value: Float) -> Float {
        if !value.isFinite { return 0 }
        return value == 0 ? 0 : value
    }

    @inline(__always)
    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    private static func appendFloat(_ value: Float, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
}

/// Reads triangle meshes from STL files (binary or ASCII).
public enum STLImport {

    /// Loads a mesh from STL data, detecting ASCII from binary.
    ///
    /// Detection follows the usual convention: the first 512 bytes, left
    /// stripped of whitespace, start with `solid` **and** contain `facet`
    /// within those 512 bytes → ASCII; anything else is treated as binary.
    ///
    /// Errors (see `STLError`, whose `description` is exactly these strings):
    /// * `binary STL too short to hold a triangle count`
    /// * `corrupt binary STL (declared N triangles, room for M)`
    /// * `STL contains no triangles`
    /// * `ASCII STL contains no vertices`
    /// * `ASCII STL vertex count N is not a multiple of 3`
    /// * `ASCII STL has non-numeric vertex coordinates`
    public static func load(_ data: Data) throws -> Mesh {
        if isASCII(data) {
            return try loadASCII(data)
        }
        return try loadBinary(data)
    }

    // MARK: Detection

    private static func isASCII(_ data: Data) -> Bool {
        let prefix = data.prefix(512)
        let text = String(decoding: prefix, as: UTF8.self)
        let stripped = text.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        return stripped.hasPrefix("solid") && text.contains("facet")
    }

    // MARK: Binary

    private static func loadBinary(_ data: Data) throws -> Mesh {
        guard data.count >= 84 else {
            throw STLError.message("binary STL too short to hold a triangle count")
        }
        let bytes = [UInt8](data)
        let declared = Int(readUInt32(bytes, at: 80))
        let room = (bytes.count - 84) / 50
        guard declared <= room else {
            throw STLError.message("corrupt binary STL (declared \(declared) triangles, room for \(room))")
        }
        guard declared > 0 else {
            throw STLError.message("STL contains no triangles")
        }

        var triangles: [Tri] = []
        triangles.reserveCapacity(declared)
        var offset = 84
        for _ in 0..<declared {
            // Skip the stored normal: it is recomputed from the vertices.
            var points: [Vec3] = []
            points.reserveCapacity(3)
            var cursor = offset + 12
            for _ in 0..<3 {
                let x = readFloat(bytes, at: cursor)
                let y = readFloat(bytes, at: cursor + 4)
                let z = readFloat(bytes, at: cursor + 8)
                points.append(Vec3(Double(x), Double(y), Double(z)))
                cursor += 12
            }
            triangles.append(Tri(points[0], points[1], points[2]))
            offset += 50
        }
        return Mesh(triangles: triangles).cleaned()
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readFloat(_ bytes: [UInt8], at offset: Int) -> Float {
        Float(bitPattern: readUInt32(bytes, at: offset))
    }

    // MARK: ASCII

    private static func loadASCII(_ data: Data) throws -> Mesh {
        let text = String(decoding: data, as: UTF8.self)
        var vertices: [Vec3] = []
        var sawNonNumeric = false

        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            guard trimmed.lowercased().hasPrefix("vertex") else { continue }
            let rest = trimmed.dropFirst("vertex".count)
            let fields = rest.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            guard fields.count >= 3 else {
                sawNonNumeric = true
                continue
            }
            var values: [Double] = []
            for index in 0..<3 {
                let token = String(fields[fields.startIndex + index])
                guard let value = Double(token), value.isFinite else {
                    sawNonNumeric = true
                    break
                }
                values.append(value)
            }
            if values.count == 3 {
                vertices.append(Vec3(values[0], values[1], values[2]))
            }
        }

        if sawNonNumeric {
            throw STLError.message("ASCII STL has non-numeric vertex coordinates")
        }
        guard !vertices.isEmpty else {
            throw STLError.message("ASCII STL contains no vertices")
        }
        guard vertices.count % 3 == 0 else {
            throw STLError.message("ASCII STL vertex count \(vertices.count) is not a multiple of 3")
        }

        let triangleCount = vertices.count / 3
        var triangles: [Tri] = []
        triangles.reserveCapacity(triangleCount)
        for index in 0..<triangleCount {
            let base = index * 3
            triangles.append(Tri(vertices[base], vertices[base + 1], vertices[base + 2]))
        }
        return Mesh(triangles: triangles).cleaned()
    }
}
