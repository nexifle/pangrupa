import Foundation
import PangrupaGeometry
import PangrupaScript
#if os(Linux)
import Glibc
#else
import Darwin
#endif

struct BuildCommand: Decodable {
    let script: String
    let jobId: String
}

struct Build: Codable, Equatable {
    struct Part: Codable, Equatable {
        let id, name: String
        let firstTriangle, triangleCount: Int
    }
    let modelId: String
    let triangleCount: Int
    let min, max: [Double]
    let volume: Double
    let parts: [Part]
}

struct Model: Sendable {
    let build: Build
    let mesh, stl: Data
    static let limit = 500_000

    init(script: String, id: String = UUID().uuidString.lowercased()) throws {
        let solid: Mesh
        do { solid = try ScriptEngine.run(script, timeoutSeconds: 25).mesh }
        catch let error as ScriptError { throw Failure("script", error.description) }
        let count = solid.triangles.count
        guard (1...Self.limit).contains(count) else {
            throw Failure("mesh_size", "A model must contain 1 to 500,000 triangles.")
        }
        var bytes = Data("PGM1".utf8)
        bytes.reserveCapacity(8 + count * 36)
        func append(_ bits: UInt32) {
            withUnsafeBytes(of: bits.littleEndian) { bytes.append(contentsOf: $0) }
        }
        append(UInt32(count))
        for t in solid.triangles {
            for p in [t.a, t.b, t.c] {
                for value in [p.x, p.y, p.z] {
                    guard abs(value) <= 1_000_000 else { throw Failure("coordinate", "Invalid mesh coordinate.") }
                    append(Float(value).bitPattern)
                }
            }
        }
        let box = solid.bbox
        build = Build(modelId: id, triangleCount: count,
                      min: [box.min.x, box.min.y, box.min.z], max: [box.max.x, box.max.y, box.max.z],
                      volume: solid.volume,
                      parts: [.init(id: "part", name: "part", firstTriangle: 0, triangleCount: count)])
        mesh = bytes
        // Preserve double-precision normals. Never rebuild the script for export.
        stl = STLExport.binaryData(solid)
    }

    // Private pipe framing: one compact JSON line, then PGM1 and binary STL.
    init(packet: Data) throws {
        guard let split = packet.firstIndex(of: 10) else { throw Failure.worker }
        build = try JSONDecoder().decode(Build.self, from: packet.prefix(upTo: split))
        let start = split + 1
        guard (1...Self.limit).contains(build.triangleCount),
              packet.count == start + 92 + 86 * build.triangleCount else { throw Failure.worker }
        let end = start + 8 + 36 * build.triangleCount
        mesh = packet.subdata(in: start..<end)
        stl = packet.subdata(in: end..<packet.endIndex)
    }
}

struct Raster: Codable {
    let width, height: Int
    let azimuthDegrees, elevationDegrees, zoom, panX, panY: Double
    let dark: Bool
    let selectedPartId: String?
    var showEdges: Bool? = nil

    func validate() throws {
        guard (1...2048).contains(width), (1...2048).contains(height),
              abs(azimuthDegrees) <= 1_000_000, abs(elevationDegrees) <= 90,
              (0.01...100).contains(zoom), abs(panX) <= 10, abs(panY) <= 10,
              selectedPartId == nil || selectedPartId == "part" else { throw Failure.invalid }
    }

    func render(_ bytes: Data) throws -> Data {
        try validate()
        guard bytes.count >= 8, bytes.prefix(4) == Data("PGM1".utf8) else { throw Failure.invalid }
        let solid = try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Mesh in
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
        var camera = OrbitCamera(azimuthDegrees: azimuthDegrees, elevationDegrees: elevationDegrees,
                                 zoom: zoom, target: solid.bbox.center, projection: .parallel)
        camera.panX = panX
        camera.panY = panY
        // Match ViewportRenderer's linen/clay/white matte mix without importing the desktop UI.
        let color = selectedPartId != nil ? Vec3(216, 153, 98) : Vec3(228.54258, 199.2632, 176.12216)
        let edge = dark ? Vec3(228, 224, 225) : Vec3(73, 54, 40)
        var style = RenderStyle(background: .zero, baseColor: color * (1.0 / 255),
                                showEdges: showEdges ?? true, edgeColor: edge * (1.0 / 255), supersample: 1)
        style.matteKey = Vec3(-0.43, 0.69, 0.58)
        var image = MeshRaster.render(mesh: solid, camera: camera, width: width, height: height, style: style)
        // Matte shading never produces black; remove the background for the web grid.
        for i in stride(from: 0, to: image.pixels.count, by: 4) where image.pixels[i] == 0 {
            image.pixels[i + 3] = 0
        }
        return image.pngData()
    }
}

/// A hard process boundary also bounds native CSG calls which do not poll Swift cancellation.
public enum CADWorker {
    public static func run() -> Int32 {
        #if os(Linux)
        var memory = rlimit(rlim_cur: 2 << 30, rlim_max: 2 << 30)
        guard setrlimit(Int32(RLIMIT_AS.rawValue), &memory) == 0 else { return 1 }
        #endif
        _ = alarm(30)
        let output = FileHandle.standardOutput
        do {
            let input = FileHandle.standardInput.readDataToEndOfFile()
            if input.first == 1 {
                let model = try Model(script: String(decoding: input.dropFirst(), as: UTF8.self))
                try output.write(contentsOf: JSONEncoder().encode(model.build) + Data([10]))
                try output.write(contentsOf: model.mesh)
                try output.write(contentsOf: model.stl)
            } else if input.first == 2, let split = input.firstIndex(of: 10) {
                let raster = try JSONDecoder().decode(Raster.self, from: input[1..<split])
                try output.write(contentsOf: raster.render(input[(split + 1)...]))
            } else { return 1 }
            return 0
        } catch let error as Failure {
            guard let payload = try? JSONEncoder().encode(error) else { return 1 }
            output.write(payload)
            return 2
        } catch { return 1 }
    }

    static func execute(_ input: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            // Pipe I/O and waitUntilExit must not occupy a cooperative executor or NIO thread.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try invoke(input) })
            }
        }
    }

    private static func invoke(_ input: Data) throws -> Data {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["--cad-worker"]
        process.environment = ["SWIFT_BACKTRACE": "enable=no"]
        let source = Pipe(), sink = Pipe()
        process.standardInput = source
        process.standardOutput = sink
        process.standardError = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 32, execute: watchdog)
        defer { watchdog.cancel() }
        do { try source.fileHandleForWriting.write(contentsOf: input) }
        catch {
            try? source.fileHandleForWriting.close()
            process.waitUntilExit()
            throw Failure.worker
        }
        try? source.fileHandleForWriting.close()
        let result = sink.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationReason == .uncaughtSignal {
            if [SIGALRM, SIGKILL].contains(process.terminationStatus) {
                throw Failure("timeout", "CAD processing exceeded 30 seconds.")
            }
            throw Failure.worker
        }
        if process.terminationStatus == 2 { throw try JSONDecoder().decode(Failure.self, from: result) }
        guard process.terminationStatus == 0 else { throw Failure.worker }
        return result
    }
}

actor Models {
    private var cache: [Model] = []
    private var active = 0
    private func admit() throws {
        guard active < 2 else { throw Failure("busy", "Two CAD jobs are already running.") }
        active += 1
    }

    func build(_ command: BuildCommand, events: Events) async throws -> Build {
        guard (1...128).contains(command.jobId.utf8.count), command.script.utf8.count <= 80_000 else {
            throw Failure.invalid
        }
        try admit()
        defer { active -= 1 }
        await events.send(command.jobId, "running")
        do {
            let packet = try await CADWorker.execute(Data([1]) + Data(command.script.utf8))
            let model = try Model(packet: packet)
            cache.append(model)
            while cache.count > 8 || cache.reduce(0, { $0 + $1.mesh.count + $1.stl.count }) > 64 << 20 {
                cache.removeFirst()
            }
            await events.send(command.jobId, "completed")
            return model.build
        } catch {
            await events.send(command.jobId, "failed")
            throw error
        }
    }

    func get(_ id: String) throws -> Model {
        guard let model = cache.first(where: { $0.build.modelId == id }) else { throw Failure.missing }
        return model
    }

    func render(_ id: String, camera: Raster) async throws -> Data {
        try camera.validate()
        try admit()
        defer { active -= 1 }
        return try await CADWorker.execute(Data([2]) + JSONEncoder().encode(camera) + Data([10]) + get(id).mesh)
    }
}
