// Pangrupa — pure-Swift 3MF (3D Manufacturing Format) export.
//
// Units: millimetres (mm). World frame: right-handed, Z-up.
// Produces a standards-compliant OPC / PKZIP container carrying an indexed
// triangle mesh (`3D/3dmodel.model`) ready for Bambu Studio, OrcaSlicer,
// PrusaSlicer and Cura without any external zip library.

import Foundation

/// Writes triangle meshes as 3MF packages (`.3mf`).
public enum ThreeMFExport {
    /// Encodes `mesh` as a valid `.3mf` ZIP archive containing millimetres,
    /// Z-up indexed vertices and triangles.
    public static func data(_ mesh: Mesh, name: String = "part") -> Data {
        var vertexIndex: [PointKey: Int] = [:]
        var vertices: [Vec3] = []
        var indices: [(Int, Int, Int)] = []
        vertices.reserveCapacity(mesh.triangles.count)
        indices.reserveCapacity(mesh.triangles.count)

        func intern(_ p: Vec3) -> Int {
            let key = PointKey(p)
            if let existing = vertexIndex[key] { return existing }
            let idx = vertices.count
            vertexIndex[key] = idx
            vertices.append(p)
            return idx
        }

        for t in mesh.triangles where MeshRaster.isFiniteTriangle(t) {
            let i0 = intern(t.a)
            let i1 = intern(t.b)
            let i2 = intern(t.c)
            if i0 == i1 || i1 == i2 || i2 == i0 { continue }
            indices.append((i0, i1, i2))
        }

        let safeName = escapeXML(name.isEmpty ? "part" : name)

        let contentTypes = """
            <?xml version="1.0" encoding="UTF-8"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
            </Types>
            """

        let rels = """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
            </Relationships>
            """

        var modelXML = String()
        modelXML.reserveCapacity(512 + vertices.count * 48 + indices.count * 38)
        modelXML.append("""
            <?xml version="1.0" encoding="UTF-8"?>
            <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
              <metadata name="Application">Pangrupa</metadata>
              <resources>
                <object id="1" name="\(safeName)" type="model">
                  <mesh>
                    <vertices>
            
            """)
        for v in vertices {
            modelXML.append("          <vertex x=\"\(formatCoord(v.x))\" y=\"\(formatCoord(v.y))\" z=\"\(formatCoord(v.z))\"/>\n")
        }
        modelXML.append("        </vertices>\n        <triangles>\n")
        for (i0, i1, i2) in indices {
            modelXML.append("          <triangle v1=\"\(i0)\" v2=\"\(i1)\" v3=\"\(i2)\"/>\n")
        }
        modelXML.append("""
                    </triangles>
                  </mesh>
                </object>
              </resources>
              <build>
                <item objectid="1"/>
              </build>
            </model>
            """)

        return ZipWriter.build(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rels.utf8)),
            ("3D/3dmodel.model", Data(modelXML.utf8)),
        ])
    }

    /// Writes the 3MF archive for `mesh` to `url`, replacing any existing file.
    public static func write(_ mesh: Mesh, to url: URL, name: String = "part") throws {
        try data(mesh, name: name).write(to: url)
    }

    private static func formatCoord(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        var rounded = (value * 1_000_000.0).rounded() / 1_000_000.0
        if rounded == 0 { rounded = 0 }
        var text = String(format: "%.6f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private static func escapeXML(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count)
        for ch in value {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&apos;")
            default: out.append(ch)
            }
        }
        return out
    }
}

// MARK: - Minimal PKZIP writer (STORE, CRC-32, UTF-8 filenames)

private enum ZipWriter {
    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    static func build(entries: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        var central = Data()
        let utf8Flag: UInt16 = 0x0800
        let version: UInt16 = 20

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let payload = entry.data
            let crc = crc32(payload)
            let size = UInt32(payload.count)
            let localOffset = UInt32(archive.count)

            // Local file header (30 bytes + name)
            appendUInt32(0x04034B50, to: &archive)
            appendUInt16(version, to: &archive)
            appendUInt16(utf8Flag, to: &archive)
            appendUInt16(0, to: &archive) // STORE
            appendUInt16(0, to: &archive) // mod time
            appendUInt16(0, to: &archive) // mod date
            appendUInt32(crc, to: &archive)
            appendUInt32(size, to: &archive)
            appendUInt32(size, to: &archive)
            appendUInt16(UInt16(nameBytes.count), to: &archive)
            appendUInt16(0, to: &archive) // extra len
            archive.append(nameBytes)
            archive.append(payload)

            // Central directory header (46 bytes + name)
            appendUInt32(0x02014B50, to: &central)
            appendUInt16(version, to: &central)
            appendUInt16(version, to: &central)
            appendUInt16(utf8Flag, to: &central)
            appendUInt16(0, to: &central) // STORE
            appendUInt16(0, to: &central) // mod time
            appendUInt16(0, to: &central) // mod date
            appendUInt32(crc, to: &central)
            appendUInt32(size, to: &central)
            appendUInt32(size, to: &central)
            appendUInt16(UInt16(nameBytes.count), to: &central)
            appendUInt16(0, to: &central) // extra len
            appendUInt16(0, to: &central) // comment len
            appendUInt16(0, to: &central) // disk number
            appendUInt16(0, to: &central) // internal attrs
            appendUInt32(0, to: &central) // external attrs
            appendUInt32(localOffset, to: &central)
            central.append(nameBytes)
        }

        let centralOffset = UInt32(archive.count)
        let centralSize = UInt32(central.count)
        archive.append(central)

        // End of central directory record (22 bytes)
        appendUInt32(0x06054B50, to: &archive)
        appendUInt16(0, to: &archive) // disk number
        appendUInt16(0, to: &archive) // disk with CD
        appendUInt16(UInt16(entries.count), to: &archive)
        appendUInt16(UInt16(entries.count), to: &archive)
        appendUInt32(centralSize, to: &archive)
        appendUInt32(centralOffset, to: &archive)
        appendUInt16(0, to: &archive) // comment len

        return archive
    }

    @inline(__always)
    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
}
