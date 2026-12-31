import Foundation
import PangrupaGeometry

/// File routes and the isolated worker share this closed set of encoders.
enum ModelFormat: String, CaseIterable {
    case stl, threeMF = "3mf", step, glb

    var mime: String {
        switch self {
        case .stl: "model/stl"
        case .threeMF: "model/3mf"
        case .step: "model/step"
        case .glb: "model/gltf-binary"
        }
    }

    func encode(_ coordinates: Data) throws -> Data {
        let count = coordinates.count / 72
        guard (1...Model.limit).contains(count), coordinates.count == 72 * count else { throw Failure.worker }
        let mesh = coordinates.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Mesh in
            var offset = 0
            func component() -> Double {
                defer { offset += 8 }
                let bits = bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                return Double(bitPattern: UInt64(littleEndian: bits))
            }
            func point() -> Vec3 { Vec3(component(), component(), component()) }
            return Mesh(triangles: (0..<count).map { _ in Tri(point(), point(), point()) })
        }
        if let error = Model.validationError(mesh) { throw error }
        let file = switch self {
        case .stl: STLExport.binaryData(mesh)
        case .threeMF: ThreeMFExport.data(mesh)
        case .step: try Self.stepFile(mesh)
        case .glb: GLBExport.data(mesh, applyGLTFWorldTransform: true)
        }
        // Reject in the worker, before writing even the first byte to the server.
        guard file.count <= 64 << 20 else {
            throw Failure("export_size", "File exceeds 64 MiB. Reduce the triangle count or choose another format.")
        }
        return file
    }

    private static func stepFile(_ mesh: Mesh) throws -> Data {
        do { return try FacetedSTEP.data(mesh, byteLimit: 64 << 20) }
        catch FacetedSTEP.ExportError.invalidShell {
            throw Failure("step_shell", "STEP needs closed, outward-facing solids. Repair the mesh or choose another format.")
        } catch {
            throw Failure("export_size", "File exceeds 64 MiB. Reduce the triangle count or choose another format.")
        }
    }
}
