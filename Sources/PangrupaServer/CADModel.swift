// Shared in-process CAD contract for the native worker and the WASI reactor.
import Foundation
import PangrupaGeometry
import PangrupaScript

struct Build: Codable, Equatable {
    struct Part: Codable, Equatable {
        let id, name: String
        let firstTriangle, triangleCount: Int
    }
    let modelId: String
    let triangleCount: Int
    let min, max: [Double]
    let volume: Double
    var builtAt, buildDurationMS: Int64
    let printability: PrintabilityReport
    let guides: [Guide]
    let parts: [Part]
}

struct Model: Sendable {
    let build: Build
    let mesh, coordinates: Data
    let packetSize: Int
    static let limit = 500_000
    private static let coordinateLimit = 1_000_000.0

    static func validationError(_ solid: Mesh) -> Failure? {
        guard (1...limit).contains(solid.triangles.count) else {
            return Failure("mesh_size", "A model must contain 1 to 500,000 triangles.")
        }
        for t in solid.triangles {
            for p in [t.a, t.b, t.c] {
                guard abs(p.x) <= coordinateLimit, abs(p.y) <= coordinateLimit, abs(p.z) <= coordinateLimit else {
                    return Failure("coordinate", "Invalid mesh coordinate.")
                }
            }
        }
        return nil
    }

    init(script: String, id: String = UUID().uuidString.lowercased()) throws {
        let started = ContinuousClock.now
        let result: ScriptRunResult
        do { result = try ScriptEngine.run(script, timeoutSeconds: 25) }
        catch let error as ScriptError { throw Failure("script", error.description) }
        let solid = result.mesh
        let count = solid.triangles.count
        if let error = Self.validationError(solid) { throw error }
        var bytes = Data("PGM1".utf8)
        bytes.reserveCapacity(8 + count * 36)
        // PGM1 rounds coordinates to Float for display. Keep originals for every
        // exporter so fine features and normals survive without re-running the script.
        var precise = Data(capacity: count * 72)
        func append(_ bits: UInt32) {
            withUnsafeBytes(of: bits.littleEndian) { bytes.append(contentsOf: $0) }
        }
        append(UInt32(count))
        for t in solid.triangles {
            for p in [t.a, t.b, t.c] {
                for value in [p.x, p.y, p.z] {
                    append(Float(value).bitPattern)
                    withUnsafeBytes(of: value.bitPattern.littleEndian) { precise.append(contentsOf: $0) }
                }
            }
        }
        let box = solid.bbox
        let report = MeshProfiler.printability(for: solid)
        let elapsed = started.duration(to: .now).components
        build = Build(modelId: id, triangleCount: count,
                      min: [box.min.x, box.min.y, box.min.z], max: [box.max.x, box.max.y, box.max.z],
                      volume: solid.volume,
                      builtAt: Int64(Date().timeIntervalSince1970 * 1000),
                      buildDurationMS: elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000,
                      printability: report, guides: result.guides,
                      parts: [.init(id: "part", name: "part", firstTriangle: 0, triangleCount: count)])
        mesh = bytes
        coordinates = precise
        packetSize = bytes.count + precise.count
    }

    // Private pipe framing: one compact JSON line, then PGM1 and nine Doubles per triangle.
    init(packet: Data) throws {
        guard packet.count <= 64 << 20, let split = packet.firstIndex(of: 10),
              split - packet.startIndex <= 10 << 20 else { throw Failure.worker }
        packetSize = packet.count
        build = try JSONDecoder().decode(Build.self, from: packet.prefix(upTo: split))
        let start = split + 1
        guard (1...Self.limit).contains(build.triangleCount),
              packet.endIndex == start + 8 + 108 * build.triangleCount else { throw Failure.worker }
        let end = start + 8 + 36 * build.triangleCount
        mesh = packet.subdata(in: start..<end)
        coordinates = packet.subdata(in: end..<packet.endIndex)
    }
}

struct Raster: Codable {
    let width, height: Int
    let azimuthDegrees, elevationDegrees, zoom, panX, panY: Double
    let dark: Bool
    let selectedPartId: String?
    var showEdges: Bool? = nil
    var projection: String? = nil
    var faceStyle: String? = nil
    var xRay: Bool? = nil
    var showBackEdges: Bool? = nil

    func validate() throws {
        guard (1...2048).contains(width), (1...2048).contains(height),
              abs(azimuthDegrees) <= 1_000_000, abs(elevationDegrees) <= 90,
              (0.01...100).contains(zoom), abs(panX) <= 10, abs(panY) <= 10,
              CameraProjection(rawValue: projection ?? "parallel") != nil,
              FaceStyle(rawValue: faceStyle ?? "shaded") != nil,
              selectedPartId == nil || selectedPartId == "part" else { throw Failure.invalid }
    }

    static func decodeMesh(_ bytes: Data) throws -> Mesh {
        guard bytes.count >= 8, bytes.prefix(4) == Data("PGM1".utf8) else { throw Failure.invalid }
        return try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Mesh in
            var cursor = 4
            func word() -> UInt32 {
                defer { cursor += 4 }
                return UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))
            }
            func number() -> Double { Double(Float(bitPattern: word())) }
            func point() -> Vec3 { Vec3(number(), number(), number()) }
            let count = Int(word())
            guard (1...Model.limit).contains(count), bytes.count == 8 + 36 * count else { throw Failure.invalid }
            return Mesh(triangles: (0..<count).map { _ in Tri(point(), point(), point()) })
        }
    }

    private func renderStyle() -> RenderStyle {
        // Match ViewportRenderer's linen/clay/white matte mix without importing the desktop UI.
        let color = selectedPartId != nil ? Vec3(216, 153, 98) : Vec3(228.54258, 199.2632, 176.12216)
        let edge = dark ? Vec3(228, 224, 225) : Vec3(73, 54, 40)
        var style = RenderStyle(background: .zero, baseColor: color * (1.0 / 255),
                                showEdges: showEdges ?? true, edgeColor: edge * (1.0 / 255), supersample: 1,
                                faceStyle: FaceStyle(rawValue: faceStyle ?? "") ?? .shaded,
                                xRay: xRay ?? false, showBackEdges: showBackEdges ?? false,
                                hiddenLineColor: (dark ? Vec3(68, 59, 53) : Vec3(251, 251, 251)) * (1.0 / 255),
                                frontFaceColor: dark ? Vec3(0.88, 0.88, 0.87) : Vec3(0.95, 0.95, 0.94))
        style.transparentBackground = true
        style.matteKey = Vec3(-0.43, 0.69, 0.58)
        return style
    }

    private func orbitCamera(target: Vec3) -> OrbitCamera {
        var camera = OrbitCamera(azimuthDegrees: azimuthDegrees, elevationDegrees: elevationDegrees,
                                 zoom: zoom, target: target,
                                 projection: CameraProjection(rawValue: projection ?? "") ?? .parallel)
        camera.panX = panX
        camera.panY = panY
        return camera
    }

    func render(_ bytes: Data) throws -> Data {
        try validate()
        let solid = try Self.decodeMesh(bytes)
        let camera = orbitCamera(target: solid.bbox.center)
        return MeshRaster.render(mesh: solid, camera: camera, width: width, height: height, style: renderStyle()).pngData()
    }

    func render(_ prepared: MeshRaster.PreparedMesh) throws -> Data {
        try validate()
        let camera = orbitCamera(target: prepared.bbox.center)
        return MeshRaster.render(prepared: prepared, camera: camera, width: width, height: height, style: renderStyle()).fastPNGData()
    }
}
