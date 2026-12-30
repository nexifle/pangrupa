import Foundation
import PangrupaCore
import PangrupaGeometry
import PangrupaScript
#if os(Linux)
import Glibc
#elseif os(Windows)
import WinSDK
#else
import Darwin
#endif

struct BuildCommand: Decodable {
    let script: String
    let jobId: String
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
        #if os(Windows)
        // Apply the limit before reading any untrusted CAD input. The kernel
        // retains the job until the last assigned process exits.
        guard let job = CreateJobObjectW(nil, nil) else { return 1 }
        defer { CloseHandle(job) }
        var limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limits.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_PROCESS_MEMORY)
        limits.ProcessMemoryLimit = 2 << 30
        guard SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits,
                                      DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)),
              AssignProcessToJobObject(job, GetCurrentProcess()) else { return 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { ExitProcess(124) }
        #else
        _ = alarm(30)
        #endif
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

    #if os(Windows)
    private static func moduleURL(_ module: HMODULE?) throws -> URL {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = buffer.withUnsafeMutableBufferPointer { GetModuleFileNameW(module, $0.baseAddress, DWORD($0.count)) }
        guard length > 0, Int(length) < buffer.count else { throw Failure.worker }
        return URL(fileURLWithPath: String(decoding: buffer.prefix(Int(length)), as: UTF16.self))
    }

    static func configureWindowsWorker(_ process: Process, directory: URL?, environment: [String: String]) throws {
        let executable = try moduleURL(nil)
        process.executableURL = executable
        process.currentDirectoryURL = directory ?? executable.deletingLastPathComponent()
        // The Windows installer supplies Swift separately. Foundation 6.4 injects
        // the parent's exact-case "Path" when omitted, missing uppercase PATH or
        // inheriting unrelated search locations. Use only already-loaded runtimes.
        var directories = [String]()
        for name in ["swiftCore.dll", "Foundation.dll", "dispatch.dll"] {
            guard let module = name.withCString(encodedAs: UTF16.self, { GetModuleHandleW($0) }) else { continue }
            let path = try moduleURL(module).deletingLastPathComponent().path.replacingOccurrences(of: "/", with: "\\")
            guard !path.contains(";") else { throw Failure.worker }
            if !directories.contains(path) { directories.append(path) }
        }
        var child = ["SWIFT_BACKTRACE": "enable=no", "Path": directories.joined(separator: ";")]
        child["SystemRoot"] = environment.first { $0.key.uppercased() == "SYSTEMROOT" }?.value
        process.environment = child
    }
    #endif

    fileprivate static func invoke(_ input: Data, directory: URL? = nil) throws -> Data {
        let process = Process()
        process.arguments = ["--cad-worker"]
        #if os(Windows)
        try configureWindowsWorker(process, directory: directory, environment: ProcessInfo.processInfo.environment)
        #else
        process.executableURL = Bundle.main.executableURL
        process.currentDirectoryURL = directory
        process.environment = ["SWIFT_BACKTRACE": "enable=no"]
        #endif
        let source = Pipe(), sink = Pipe()
        process.standardInput = source
        process.standardOutput = sink
        process.standardError = FileHandle.nullDevice
        try WorkerPool.shared.launch(process)
        defer { WorkerPool.shared.remove(process) }
        let watchdog = DispatchWorkItem {
            ProcessACPTransport.forceStop(process)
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
        #if os(Windows)
        if process.terminationStatus == 124 { throw Failure("timeout", "CAD processing exceeded 30 seconds.") }
        #else
        if process.terminationReason == .uncaughtSignal {
            if [SIGALRM, SIGKILL].contains(process.terminationStatus) {
                throw Failure("timeout", "CAD processing exceeded 30 seconds.")
            }
            throw Failure.worker
        }
        #endif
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
