import Foundation
import PangrupaCore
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

/// AI scripts receive the same process isolation as scripts entered manually.
/// Only the script and private working directory cross the boundary; no API credentials.
struct TurnEngine: CadEngine {
    let directory: URL

    func execute(code: String, ownerID: String) -> EngineRun {
        guard code.utf8.count <= 80_000 else { return EngineRun(ok: false, error: "Script exceeds 80,000 bytes.") }
        do {
            let result = try CADWorker.invoke(Data([3]) + Data(code.utf8), directory: directory)
            return try JSONDecoder().decode(EngineRun.self, from: result)
        } catch {
            return EngineRun(ok: false, error: (error as? Failure)?.message ?? Failure.worker.message)
        }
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
                let metadata = try JSONEncoder().encode(model.build)
                guard metadata.count <= 10 << 20 else { throw Failure.worker }
                try output.write(contentsOf: metadata + Data([10]))
                try output.write(contentsOf: model.mesh)
                try output.write(contentsOf: model.coordinates)
            } else if input.first == 2, let split = input.firstIndex(of: 10) {
                let raster = try JSONDecoder().decode(Raster.self, from: input[1..<split])
                try output.write(contentsOf: raster.render(input[(split + 1)...]))
            } else if input.first == 3 {
                let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                let code = String(decoding: input.dropFirst(), as: UTF8.self)
                let engine = ScriptCadEngine(modelsDir: root, timeoutSeconds: 25)
                let run = engine.execute(code: code, ownerID: "turn", validate: { Model.validationError($0)?.message })
                try output.write(contentsOf: JSONEncoder().encode(run))
            } else if input.first == 4, let split = input.firstIndex(of: 10),
                      let format = ModelFormat(rawValue: String(decoding: input[1..<split], as: UTF8.self)) {
                try output.write(contentsOf: format.encode(input[(split + 1)...]))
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

    fileprivate static func invoke(_ input: Data, directory: URL? = nil) throws -> Data {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.currentDirectoryURL = directory
        process.arguments = ["--cad-worker"]
        process.environment = ["SWIFT_BACKTRACE": "enable=no"]
        let source = Pipe(), sink = Pipe()
        process.standardInput = source
        process.standardOutput = sink
        process.standardError = FileHandle.nullDevice
        try WorkerPool.shared.launch(process)
        defer { WorkerPool.shared.remove(process) }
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
    private var prepared: [String: MeshRaster.PreparedMesh] = [:]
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
            while cache.count > 8 || cache.reduce(0, { $0 + $1.packetSize }) > 64 << 20 {
                let removed = cache.removeFirst()
                prepared[removed.build.modelId] = nil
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

    private func preparedMesh(_ id: String) async throws -> MeshRaster.PreparedMesh {
        if let cached = prepared[id] { return cached }
        let bytes = try get(id).mesh
        let built = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MeshRaster.PreparedMesh, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    let solid = try Raster.decodeMesh(bytes)
                    return MeshRaster.prepare(solid)
                })
            }
        }
        if cache.contains(where: { $0.build.modelId == id }) {
            prepared[id] = built
        }
        return built
    }

    func export(_ id: String, format: ModelFormat) async throws -> Data {
        let model = try get(id)
        try admit()
        defer { active -= 1 }
        let bytes = try await CADWorker.execute(Data([4]) + Data(format.rawValue.utf8) + Data([10]) + model.coordinates)
        guard !bytes.isEmpty else { throw Failure.worker }
        return bytes
    }

    func render(_ id: String, camera: Raster) async throws -> Data {
        try camera.validate()
        try admit()
        defer { active -= 1 }
        let mesh = try await preparedMesh(id)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try camera.render(mesh) })
            }
        }
    }
}
