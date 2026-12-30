import Foundation
import PangrupaGeometry

// This reactor runs synchronously in one dedicated Worker. Input is borrowed
// for execute only. The host copies the result and calls releaseOutput before
// any subsequent request. The previous model survives a rejected build.
private let capacity = 512 << 10
private let request = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
private var model: Model?
private var response: UnsafeMutablePointer<UInt8>?

@_cdecl("input") public func input() -> UnsafeMutablePointer<UInt8> { request }
@_cdecl("output") public func output() -> UnsafeMutablePointer<UInt8>? { response }
@_cdecl("releaseOutput") public func releaseOutput() {
    response?.deallocate()
    response = nil
}

private func write(_ data: Data) -> Int32 {
    let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
    data.copyBytes(to: bytes, count: data.count)
    response = bytes
    return Int32(data.count)
}

private struct Request: Decodable {
    let type, modelId: String
    let script, format: String?
    let request: Raster?
}

private func run(_ command: Request) throws -> Data {
    if command.type == "build" {
        guard let script = command.script, script.utf8.count <= 80_000 else { throw Failure.invalid }
        CSG.failureStatus = nil
        let candidate: Model
        do { candidate = try Model(script: script, id: command.modelId) }
        catch where CSG.failureStatus != nil { throw booleanFailure() }
        guard CSG.failureStatus == nil else { throw booleanFailure() }
        let metadata = try JSONEncoder().encode(candidate.build)
        guard metadata.count <= 10 << 20 else { throw Failure.worker }
        model = candidate
        return metadata
    }
    guard let model, command.modelId == model.build.modelId else { throw Failure.missing }
    switch command.type {
    case "mesh": return model.mesh
    case "raster":
        guard let raster = command.request else { throw Failure.invalid }
        return try raster.render(model.mesh)
    case "export":
        guard let format = ModelFormat(rawValue: command.format ?? "") else { throw Failure.invalid }
        return try format.encode(model.coordinates)
    default: throw Failure.invalid
    }
}

private func booleanFailure() -> Failure {
    Failure("manifold", "Manifold could not complete the boolean operation (status \(CSG.failureStatus ?? -1)).")
}

// Signed length: positive binary or JSON success, negative UTF-8 failure.
@_cdecl("execute") public func execute(_ length: Int32) -> Int32 {
    guard length > 0, length <= capacity, response == nil else { return 0 }
    do {
        let bytes = Data(bytesNoCopy: request, count: Int(length), deallocator: .none)
        return write(try run(JSONDecoder().decode(Request.self, from: bytes)))
    } catch let failure as Failure { return -write(Data(failure.message.utf8)) }
    catch { return -write(Data(Failure.invalid.message.utf8)) }
}
