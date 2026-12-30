import Foundation

/// AP214 faceted solids for CAD readers. Unlike the legacy triangle-soup
/// writer, each face has a plane and adjacent loops share point identities.
public enum FacetedSTEP {
    public enum ExportError: Error { case invalidShell, tooLarge }

    public static func data(_ mesh: Mesh, byteLimit: Int = .max) throws -> Data {
        guard !mesh.isEmpty else { throw ExportError.invalidShell }
        var writer = Writer()
        var points = [PointKey: (id: Int, position: Vec3)]()
        func point(_ p: Vec3) throws -> (id: Int, position: Vec3) {
            guard [p.x, p.y, p.z].allSatisfy({ $0.isFinite && abs($0) < 9e12 }) else {
                throw ExportError.invalidShell
            }
            let key = PointKey(p)
            if let known = points[key] { return known }
            let id = writer.entity("CARTESIAN_POINT('',\(coordinates(p)))")
            points[key] = (id, p)
            return (id, p)
        }

        // Every undirected edge must occur exactly twice in opposite directions.
        // Pairing faces also separates disconnected solids without relying on
        // the order of the triangles in the source mesh.
        var edges = [Edge: (face: Int, from: Int)]()
        var neighbors = [[Int]](repeating: [], count: mesh.triangles.count)
        var faces = [Int]()
        for (i, t) in mesh.triangles.enumerated() {
            let a = try point(t.a), b = try point(t.b), c = try point(t.c)
            let face = Tri(a.position, b.position, c.position)
            guard face.normal.length > 1e-12 else { throw ExportError.invalidShell }
            for (u, v) in [(a.id, b.id), (b.id, c.id), (c.id, a.id)] {
                let edge = Edge(low: min(u, v), high: max(u, v))
                if let other = edges[edge] {
                    guard other.from == v else { throw ExportError.invalidShell }
                    edges[edge] = (i, -1) // already paired; never accept a third face
                    neighbors[i].append(other.face)
                    neighbors[other.face].append(i)
                } else {
                    edges[edge] = (i, u)
                }
            }
            let loop = writer.entity("POLY_LOOP('',(#\(a.id),#\(b.id),#\(c.id)))")
            let bound = writer.entity("FACE_OUTER_BOUND('',#\(loop),.T.)")
            let axis = writer.entity("DIRECTION('',\(coordinates(face.unitNormal)))")
            let ref = writer.entity("DIRECTION('',\(coordinates((face.b - face.a).normalized)))")
            let placement = writer.entity("AXIS2_PLACEMENT_3D('',#\(a.id),#\(axis),#\(ref))")
            let plane = writer.entity("PLANE('',#\(placement))")
            faces.append(writer.entity("FACE_SURFACE('',(#\(bound)),#\(plane),.T.)"))
            guard writer.output.utf8.count <= byteLimit else { throw ExportError.tooLarge }
        }
        guard neighbors.allSatisfy({ $0.count == 3 }) else { throw ExportError.invalidShell }

        var items = ["#17"] // world placement
        var visited = [Bool](repeating: false, count: faces.count)
        for seed in faces.indices where !visited[seed] {
            var stack = [seed], shell = [String]()
            visited[seed] = true
            let origin = mesh.triangles[seed].a
            var volume = 0.0
            while let i = stack.popLast() {
                shell.append("#\(faces[i])")
                let t = mesh.triangles[i]
                volume += (t.a - origin).dot(t.normal)
                for j in neighbors[i] where !visited[j] {
                    visited[j] = true
                    stack.append(j)
                }
            }
            // Never turn an inward-facing cavity into a second filled solid.
            guard volume > 0 else { throw ExportError.invalidShell }
            let id = writer.entity("CLOSED_SHELL('',(\(shell.joined(separator: ","))))")
            let solid = writer.entity("FACETED_BREP('',#\(id))")
            items.append("#\(solid)")
        }
        let representation = writer.entity("FACETED_BREP_SHAPE_REPRESENTATION('',(\(items.joined(separator: ","))),#13)")
        _ = writer.entity("SHAPE_DEFINITION_REPRESENTATION(#8,#\(representation))")
        writer.output += "ENDSEC;\nEND-ISO-10303-21;\n"
        guard writer.output.utf8.count <= byteLimit else { throw ExportError.tooLarge }
        return Data(writer.output.utf8)
    }

    private struct Edge: Hashable { let low, high: Int }

    /// STEP REAL literals require a decimal point, including before an exponent.
    private static func coordinates(_ p: Vec3) -> String {
        func real(_ x: Double) -> String {
            let s = String(x)
            guard let e = s.firstIndex(of: "e") else { return s }
            let mantissa = s[..<e]
            return mantissa + (mantissa.contains(".") ? "E" : ".E") + s[s.index(after: e)...]
        }
        return "(\(real(p.x)),\(real(p.y)),\(real(p.z)))"
    }

    private struct Writer {
        var output = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('Faceted solids'),'2;1');
        FILE_NAME('model.step','1970-01-01T00:00:00',('Pangrupa'),(''),'Pangrupa','Pangrupa','');
        FILE_SCHEMA(('AUTOMOTIVE_DESIGN'));
        ENDSEC;
        DATA;
        #1=APPLICATION_CONTEXT('automotive design');
        #2=APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#1);
        #3=PRODUCT_CONTEXT('',#1,'mechanical');
        #4=PRODUCT('model','model','',(#3));
        #5=PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE('','',#4,.NOT_KNOWN.);
        #6=PRODUCT_DEFINITION_CONTEXT('part definition',#1,'design');
        #7=PRODUCT_DEFINITION('design','',#5,#6);
        #8=PRODUCT_DEFINITION_SHAPE('','',#7);
        #9=(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.));
        #10=(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.));
        #11=(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT());
        #12=UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-06),#9,'distance_accuracy_value','');
        #13=(GEOMETRIC_REPRESENTATION_CONTEXT(3)GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#12))GLOBAL_UNIT_ASSIGNED_CONTEXT((#9,#10,#11))REPRESENTATION_CONTEXT('',''));
        #14=CARTESIAN_POINT('',(0.,0.,0.));
        #15=DIRECTION('',(0.,0.,1.));
        #16=DIRECTION('',(1.,0.,0.));
        #17=AXIS2_PLACEMENT_3D('',#14,#15,#16);

        """
        var lastID = 17

        mutating func entity(_ definition: String) -> Int {
            lastID += 1
            output += "#\(lastID)=\(definition);\n"
            return lastID
        }
    }
}
