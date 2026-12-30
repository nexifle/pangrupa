// Pangrupa — ISO 10303-21 (STEP) export of a faceted B-rep.
//
// Units: millimetres (mm). World frame: right-handed, Z-up. The exported
// shape carries the same coordinates as the mesh (no transform), and the file
// declares millimetres via SI_UNIT(.MILLI.,.METRE.).

import Foundation

/// Writes triangle meshes as ISO 10303-21 AP214 files that describe the mesh
/// as a `FACETED_BREP` solid.
public enum STEPExport {

    /// The fixed timestamp written into `FILE_NAME`, so exports are
    /// deterministic (no clock dependency).
    public static let timestamp = "1970-01-01T00:00:00"

    /// Encodes `mesh` as an ISO-10303-21 (AP214) faceted B-rep.
    ///
    /// Structure:
    /// * `HEADER` with `FILE_DESCRIPTION`, `FILE_NAME` and
    ///   `FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'))`.
    /// * `DATA` with the application/product boilerplate
    ///   (`APPLICATION_CONTEXT`, `APPLICATION_PROTOCOL_DEFINITION`,
    ///   `PRODUCT_CONTEXT`, `PRODUCT` named after `name`,
    ///   `PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE`,
    ///   `PRODUCT_DEFINITION_CONTEXT`, `PRODUCT_DEFINITION`,
    ///   `PRODUCT_DEFINITION_SHAPE`), millimetre/radian/steradian units, an
    ///   uncertainty measure and a geometric representation context.
    /// * One `CARTESIAN_POINT` per triangle corner, one `POLY_LOOP` per
    ///   triangle, one `FACE_OUTER_BOUND` (orientation `.T.`) and one `FACE`
    ///   per triangle; all faces collected in a `CLOSED_SHELL`, wrapped in a
    ///   `FACETED_BREP`, placed in a `SHAPE_REPRESENTATION` with an
    ///   `AXIS2_PLACEMENT_3D` and linked to the product through
    ///   `SHAPE_DEFINITION_REPRESENTATION`.
    ///
    /// Coordinates are written with six decimals (1 nanometre resolution, far
    /// below the meshing tolerance). Output is deterministic: the same mesh
    /// and name always give the same bytes. An empty mesh produces a valid
    /// file with an empty `CLOSED_SHELL`.
    ///
    /// The bytes are built in one preallocated buffer, so a 100 000-triangle
    /// mesh exports in a fraction of a second.
    public static func data(_ mesh: Mesh, name: String = "model") -> Data {
        let triangles = mesh.triangles
        let count = triangles.count
        let label = escape(name)

        // Entity numbering: 1...13 is the fixed boilerplate, the triangles
        // start at `firstTriangleID` with six entities each.
        let firstTriangleID = 100
        let nextID = firstTriangleID + count * 6
        let shellID = nextID
        let brepID = nextID + 1
        let originID = nextID + 2
        let axisID = nextID + 3
        let refDirectionID = nextID + 4
        let placementID = nextID + 5
        let representationID = nextID + 6
        let shapeDefinitionID = nextID + 7

        var buffer: [UInt8] = []
        buffer.reserveCapacity(2048 + count * 340)

        // MARK: Header
        buffer.append(contentsOf: "ISO-10303-21;\n".utf8)
        buffer.append(contentsOf: "HEADER;\n".utf8)
        buffer.append(contentsOf: "FILE_DESCRIPTION(('Pangrupa faceted brep'),'2;1');\n".utf8)
        buffer.append(contentsOf: "FILE_NAME('".utf8)
        buffer.append(contentsOf: label.utf8)
        buffer.append(contentsOf: ".step','".utf8)
        buffer.append(contentsOf: timestamp.utf8)
        buffer.append(contentsOf: "',('Pangrupa'),(''),'Pangrupa geometry kernel','Pangrupa','');\n".utf8)
        buffer.append(contentsOf: "FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\n".utf8)
        buffer.append(contentsOf: "ENDSEC;\n".utf8)
        buffer.append(contentsOf: "DATA;\n".utf8)

        // MARK: Product / context boilerplate
        buffer.append(contentsOf: "#1=APPLICATION_CONTEXT('automotive design');\n".utf8)
        buffer.append(contentsOf: "#2=APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#1);\n".utf8)
        buffer.append(contentsOf: "#3=PRODUCT_CONTEXT('',#1,'mechanical');\n".utf8)
        buffer.append(contentsOf: "#4=PRODUCT('".utf8)
        buffer.append(contentsOf: label.utf8)
        buffer.append(contentsOf: "','".utf8)
        buffer.append(contentsOf: label.utf8)
        buffer.append(contentsOf: "','',(#3));\n".utf8)
        buffer.append(contentsOf: "#5=PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE('','',#4,.NOT_KNOWN.);\n".utf8)
        buffer.append(contentsOf: "#6=PRODUCT_DEFINITION_CONTEXT('part definition',#1,'design');\n".utf8)
        buffer.append(contentsOf: "#7=PRODUCT_DEFINITION('design','',#5,#6);\n".utf8)
        buffer.append(contentsOf: "#8=PRODUCT_DEFINITION_SHAPE('','',#7);\n".utf8)
        buffer.append(contentsOf: "#9=(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.));\n".utf8)
        buffer.append(contentsOf: "#10=(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.));\n".utf8)
        buffer.append(contentsOf: "#11=(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT());\n".utf8)
        buffer.append(contentsOf: "#12=UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-07),#9,'distance_accuracy_value','confusion accuracy');\n".utf8)
        buffer.append(contentsOf: "#13=(GEOMETRIC_REPRESENTATION_CONTEXT(3)GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#12))GLOBAL_UNIT_ASSIGNED_CONTEXT((#9,#10,#11))REPRESENTATION_CONTEXT('',''));\n".utf8)

        // MARK: Triangles
        for (index, triangle) in triangles.enumerated() {
            let base = firstTriangleID + index * 6
            let corners: [(Vec3, Int)] = [
                (triangle.a, base),
                (triangle.b, base + 1),
                (triangle.c, base + 2),
            ]
            for (point, id) in corners {
                appendEntity(id, "CARTESIAN_POINT('',(", &buffer)
                appendFixed(point.x, &buffer)
                buffer.append(0x2C)
                appendFixed(point.y, &buffer)
                buffer.append(0x2C)
                appendFixed(point.z, &buffer)
                buffer.append(contentsOf: "));\n".utf8)
            }

            appendEntity(base + 3, "POLY_LOOP('',(#", &buffer)
            appendInteger(base, &buffer)
            buffer.append(contentsOf: ",#".utf8)
            appendInteger(base + 1, &buffer)
            buffer.append(contentsOf: ",#".utf8)
            appendInteger(base + 2, &buffer)
            buffer.append(contentsOf: "));\n".utf8)

            appendEntity(base + 4, "FACE_OUTER_BOUND('',#", &buffer)
            appendInteger(base + 3, &buffer)
            buffer.append(contentsOf: ",.T.);\n".utf8)

            appendEntity(base + 5, "FACE('',(#", &buffer)
            appendInteger(base + 4, &buffer)
            buffer.append(contentsOf: "));\n".utf8)
        }

        // MARK: Shell, brep, placement, representation
        appendEntity(shellID, "CLOSED_SHELL('',(", &buffer)
        if count > 0 {
            for index in 0..<count {
                if index > 0 { buffer.append(0x2C) }
                buffer.append(0x23)
                appendInteger(firstTriangleID + index * 6 + 5, &buffer)
            }
        }
        buffer.append(contentsOf: "));\n".utf8)

        appendEntity(brepID, "FACETED_BREP('", &buffer)
        buffer.append(contentsOf: label.utf8)
        buffer.append(contentsOf: "',#".utf8)
        appendInteger(shellID, &buffer)
        buffer.append(contentsOf: ");\n".utf8)

        appendEntity(originID, "CARTESIAN_POINT('',(0.000000,0.000000,0.000000));\n", &buffer)
        appendEntity(axisID, "DIRECTION('',(0.000000,0.000000,1.000000));\n", &buffer)
        appendEntity(refDirectionID, "DIRECTION('',(1.000000,0.000000,0.000000));\n", &buffer)

        appendEntity(placementID, "AXIS2_PLACEMENT_3D('',#", &buffer)
        appendInteger(originID, &buffer)
        buffer.append(0x2C)
        buffer.append(0x23)
        appendInteger(axisID, &buffer)
        buffer.append(0x2C)
        buffer.append(0x23)
        appendInteger(refDirectionID, &buffer)
        buffer.append(contentsOf: ");\n".utf8)

        appendEntity(representationID, "SHAPE_REPRESENTATION('", &buffer)
        buffer.append(contentsOf: label.utf8)
        buffer.append(contentsOf: "',(#".utf8)
        appendInteger(brepID, &buffer)
        buffer.append(0x2C)
        buffer.append(0x23)
        appendInteger(placementID, &buffer)
        buffer.append(contentsOf: "),#13);\n".utf8)

        appendEntity(shapeDefinitionID, "SHAPE_DEFINITION_REPRESENTATION(#8,#", &buffer)
        appendInteger(representationID, &buffer)
        buffer.append(contentsOf: ");\n".utf8)

        buffer.append(contentsOf: "ENDSEC;\nEND-ISO-10303-21;\n".utf8)
        return Data(buffer)
    }

    // MARK: - Buffer helpers

    /// `#<id>=`
    @inline(__always)
    private static func appendEntity(_ id: Int, _ text: String, _ buffer: inout [UInt8]) {
        buffer.append(0x23)
        appendInteger(id, &buffer)
        buffer.append(0x3D)
        buffer.append(contentsOf: text.utf8)
    }

    /// Appends a non-negative integer in decimal.
    @inline(__always)
    private static func appendInteger(_ value: Int, _ buffer: inout [UInt8]) {
        if value == 0 {
            buffer.append(0x30)
            return
        }
        var v = value
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 20) { scratch in
            var cursor = 20
            while v > 0 {
                cursor -= 1
                scratch[cursor] = UInt8(truncatingIfNeeded: 0x30 + (v % 10))
                v /= 10
            }
            buffer.append(contentsOf: UnsafeBufferPointer(start: scratch.baseAddress! + cursor, count: 20 - cursor))
        }
    }

    /// Appends a real number with six decimals, e.g. `-12.500000`. STEP
    /// requires a decimal point in every real literal, which this always
    /// provides. Non-finite values are written as `0.000000`.
    @inline(__always)
    private static func appendFixed(_ value: Double, _ buffer: inout [UInt8]) {
        let v = value.isFinite ? value : 0
        let scale = 1_000_000.0
        var scaled = (v * scale).rounded()
        if !(scaled.magnitude < 9.0e18) { scaled = 0 }
        var magnitude = Int64(scaled)
        if magnitude < 0 {
            buffer.append(0x2D)  // '-'
            magnitude = -magnitude
        }
        let integerPart = UInt64(magnitude / 1_000_000)
        let fractionPart = UInt64(magnitude % 1_000_000)
        appendUnsigned(integerPart, &buffer)
        buffer.append(0x2E)  // '.'
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 6) { scratch in
            var f = fractionPart
            var cursor = 5
            while cursor >= 0 {
                scratch[cursor] = UInt8(truncatingIfNeeded: 0x30 + (f % 10))
                f /= 10
                cursor -= 1
            }
            buffer.append(contentsOf: UnsafeBufferPointer(start: scratch.baseAddress!, count: 6))
        }
    }

    /// Appends an unsigned integer in decimal.
    @inline(__always)
    private static func appendUnsigned(_ value: UInt64, _ buffer: inout [UInt8]) {
        if value == 0 {
            buffer.append(0x30)
            return
        }
        var v = value
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 20) { scratch in
            var cursor = 20
            while v > 0 {
                cursor -= 1
                scratch[cursor] = UInt8(truncatingIfNeeded: 0x30 + (v % 10))
                v /= 10
            }
            buffer.append(contentsOf: UnsafeBufferPointer(start: scratch.baseAddress! + cursor, count: 20 - cursor))
        }
    }

    /// Makes a string safe to embed in a STEP string literal: single quotes
    /// are doubled and control characters are dropped.
    private static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if scalar == "'" {
                out += "''"
            } else if scalar.value >= 0x20 && scalar.value != 0x7F {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
