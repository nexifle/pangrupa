// Pangrupa — glTF 2.0 binary (GLB) export.
//
// Positions are always stored in millimetres (mm), right-handed, Z-up.
// By default the viewer supplies the world transform. Standalone downloads
// can opt in to a glTF node that maps the mesh to metres, Y-up.

import Foundation

/// Encodes triangle meshes as glTF 2.0 binary (GLB).
public enum GLBExport {

    /// Encodes `mesh` as a self-contained GLB file.
    ///
    /// Layout (glTF 2.0):
    /// * Header: `glTF`, u32(2), u32 total byte length.
    /// * JSON chunk: u32 length, `JSON`, UTF-8 JSON padded with spaces to a
    ///   32-byte multiple.
    /// * BIN chunk: u32 length, `BIN\0`, little-endian geometry zero-padded
    ///   to a 4-byte multiple.
    ///
    /// The JSON has one mesh, one primitive and two accessors:
    /// * accessor 0 — indices, `UNSIGNED_INT` (5125) `SCALAR`, count 3n,
    ///   min `[0]`, max `[3n-1]`, in bufferView 0 at byte offset 0.
    /// * accessor 1 — positions, `FLOAT` (5126) `VEC3`, count 3n, with min
    ///   and max, in bufferView 1 at byte offset 12n.
    ///
    /// The buffer holds the index block (12n bytes) followed by the position
    /// block (36n bytes), so its byte length is 48n. JSON key order is fixed,
    /// so the same mesh always produces byte-identical output. An empty mesh
    /// produces a valid GLB with zero-count accessors.
    public static func data(_ mesh: Mesh) -> Data {
        data(mesh, applyGLTFWorldTransform: false)
    }

    /// The Local download path targets standard glTF readers, which use metres
    /// and a Y-up scene. Keep raw vertices and accessor bounds in model space.
    public static func data(_ mesh: Mesh, applyGLTFWorldTransform: Bool) -> Data {
        let triangles = mesh.triangles
        let count = triangles.count
        let vertexCount = count * 3
        let indexBytes = count * 3 * 4
        let positionBytes = count * 3 * 12
        let bufferLength = indexBytes + positionBytes

        // Geometry, and the float-rounded bounds glTF requires on POSITION.
        var binary = [UInt8]()
        binary.reserveCapacity(bufferLength + 4)

        // Indices: 0, 1, 2, ..., 3n-1.
        for index in 0..<vertexCount {
            let value = UInt32(index)
            binary.append(UInt8(value & 0xFF))
            binary.append(UInt8((value >> 8) & 0xFF))
            binary.append(UInt8((value >> 16) & 0xFF))
            binary.append(UInt8((value >> 24) & 0xFF))
        }

        var minX = Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        var maxZ = -Float.greatestFiniteMagnitude

        for triangle in triangles {
            for point in [triangle.a, triangle.b, triangle.c] {
                let x = Float(point.x)
                let y = Float(point.y)
                let z = Float(point.z)
                minX = min(minX, x)
                minY = min(minY, y)
                minZ = min(minZ, z)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
                maxZ = max(maxZ, z)
                appendFloat(x, to: &binary)
                appendFloat(y, to: &binary)
                appendFloat(z, to: &binary)
            }
        }

        if count == 0 {
            minX = 0; minY = 0; minZ = 0
            maxX = 0; maxY = 0; maxZ = 0
        }

        // JSON, with a fixed key order.
        var json = "{"
        json += "\"asset\":{\"version\":\"2.0\"},"
        json += "\"scene\":0,"
        json += "\"scenes\":[{\"nodes\":[0]}],"
        if applyGLTFWorldTransform {
            // Column-major matrix: (x, y, z) mm → (x, z, -y) m, preserving winding.
            json += "\"nodes\":[{\"mesh\":0,\"matrix\":[0.001,0,0,0,0,0,-0.001,0,0,0.001,0,0,0,0,0,1]}],"
        } else {
            json += "\"nodes\":[{\"mesh\":0}],"
        }
        json += "\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":1},\"indices\":0}]}],"
        json += "\"accessors\":["
        json += "{\"bufferView\":0,\"componentType\":5125,\"count\":\(vertexCount),"
        json += "\"max\":[\(max(0, vertexCount - 1))],\"min\":[0],\"type\":\"SCALAR\"},"
        json += "{\"bufferView\":1,\"componentType\":5126,\"count\":\(vertexCount),"
        json += "\"max\":[\(number(maxX)),\(number(maxY)),\(number(maxZ))],"
        json += "\"min\":[\(number(minX)),\(number(minY)),\(number(minZ))],\"type\":\"VEC3\"}"
        json += "],"
        json += "\"bufferViews\":["
        json += "{\"buffer\":0,\"byteOffset\":0,\"byteLength\":\(indexBytes)},"
        json += "{\"buffer\":0,\"byteOffset\":\(indexBytes),\"byteLength\":\(positionBytes)}"
        json += "],"
        json += "\"buffers\":[{\"byteLength\":\(bufferLength)}]"
        json += "}"

        var jsonBytes = Array(json.utf8)
        let jsonPadding = (32 - (jsonBytes.count % 32)) % 32
        if jsonPadding > 0 { jsonBytes.append(contentsOf: [UInt8](repeating: 0x20, count: jsonPadding)) }

        let binPadding = (4 - (binary.count % 4)) % 4
        if binPadding > 0 { binary.append(contentsOf: [UInt8](repeating: 0, count: binPadding)) }

        let totalLength = 12 + 8 + jsonBytes.count + 8 + binary.count
        var out = Data()
        out.reserveCapacity(totalLength)

        // Header.
        out.append(contentsOf: Array("glTF".utf8))
        appendUInt32(UInt32(2), to: &out)
        appendUInt32(UInt32(totalLength), to: &out)
        // JSON chunk.
        appendUInt32(UInt32(jsonBytes.count), to: &out)
        appendUInt32(0x4E4F_534A, to: &out)  // "JSON"
        out.append(contentsOf: jsonBytes)
        // BIN chunk.
        appendUInt32(UInt32(binary.count), to: &out)
        appendUInt32(0x004E_4942, to: &out)  // "BIN\0"
        out.append(contentsOf: binary)
        return out
    }

    // MARK: Helpers

    /// Formats a float for the JSON `min`/`max` arrays. Integral values get a
    /// `.0` suffix and non-finite values are clamped to 0, so the JSON is
    /// always valid.
    private static func number(_ value: Float) -> String {
        guard value.isFinite else { return "0.0" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int(value)) + ".0"
        }
        return String(value)
    }

    @inline(__always)
    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    private static func appendFloat(_ value: Float, to bytes: inout [UInt8]) {
        let bits = value.isFinite ? value.bitPattern : Float(0).bitPattern
        bytes.append(UInt8(bits & 0xFF))
        bytes.append(UInt8((bits >> 8) & 0xFF))
        bytes.append(UInt8((bits >> 16) & 0xFF))
        bytes.append(UInt8((bits >> 24) & 0xFF))
    }
}
