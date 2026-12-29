#include "pangrupa_manifold.h"

#include <cstdlib>
#include <cstring>
#include <exception>

#include "manifold/manifold.h"

namespace {

manifold::Manifold build_manifold(
    const double *verts,
    size_t vert_count,
    const uint64_t *tris,
    size_t tri_count
) {
    manifold::MeshGL64 mesh;
    mesh.numProp = 3;
    if (verts != nullptr && vert_count > 0) {
        mesh.vertProperties.assign(verts, verts + vert_count * 3);
    }
    if (tris != nullptr && tri_count > 0) {
        mesh.triVerts.assign(tris, tris + tri_count * 3);
    }
    manifold::Manifold m(mesh);
    if (m.Status() != manifold::Manifold::Error::NoError) {
        mesh.Merge();
        m = manifold::Manifold(mesh);
    }
    return m;
}

}  // namespace

extern "C" {

PangrupaManifoldResult pangrupa_manifold_boolean(
    PangrupaManifoldOp op,
    const double *a_vertices,
    size_t a_vertex_count,
    const uint64_t *a_indices,
    size_t a_triangle_count,
    const double *b_vertices,
    size_t b_vertex_count,
    const uint64_t *b_indices,
    size_t b_triangle_count
) {
    PangrupaManifoldResult empty{0, nullptr, 0, nullptr, 0};
    try {
        manifold::Manifold ma = build_manifold(a_vertices, a_vertex_count, a_indices, a_triangle_count);
        manifold::Manifold mb = build_manifold(b_vertices, b_vertex_count, b_indices, b_triangle_count);
        if (ma.Status() != manifold::Manifold::Error::NoError ||
            mb.Status() != manifold::Manifold::Error::NoError) {
            return PangrupaManifoldResult{1, nullptr, 0, nullptr, 0};
        }

        manifold::OpType manifold_op = manifold::OpType::Add;
        switch (op) {
            case PANGRUPA_MANIFOLD_OP_UNION:
                manifold_op = manifold::OpType::Add;
                break;
            case PANGRUPA_MANIFOLD_OP_SUBTRACT:
                manifold_op = manifold::OpType::Subtract;
                break;
            case PANGRUPA_MANIFOLD_OP_INTERSECT:
                manifold_op = manifold::OpType::Intersect;
                break;
            default:
                return PangrupaManifoldResult{1, nullptr, 0, nullptr, 0};
        }

        manifold::Manifold out = ma.Boolean(mb, manifold_op);
        if (out.Status() != manifold::Manifold::Error::NoError) {
            return PangrupaManifoldResult{2, nullptr, 0, nullptr, 0};
        }
        if (out.IsEmpty()) {
            return empty;
        }

        manifold::MeshGL64 out_mesh = out.GetMeshGL64();
        const size_t vert_count = out_mesh.NumVert();
        const size_t tri_count = out_mesh.NumTri();
        const size_t stride = out_mesh.numProp;
        if (tri_count == 0 || vert_count == 0 || stride < 3) {
            return empty;
        }

        double *out_verts = static_cast<double *>(std::malloc(vert_count * 3 * sizeof(double)));
        uint64_t *out_indices = static_cast<uint64_t *>(std::malloc(tri_count * 3 * sizeof(uint64_t)));
        if (out_verts == nullptr || out_indices == nullptr) {
            std::free(out_verts);
            std::free(out_indices);
            return PangrupaManifoldResult{3, nullptr, 0, nullptr, 0};
        }

        for (size_t i = 0; i < vert_count; ++i) {
            const size_t base = i * stride;
            out_verts[i * 3 + 0] = out_mesh.vertProperties[base + 0];
            out_verts[i * 3 + 1] = out_mesh.vertProperties[base + 1];
            out_verts[i * 3 + 2] = out_mesh.vertProperties[base + 2];
        }
        std::memcpy(out_indices, out_mesh.triVerts.data(), tri_count * 3 * sizeof(uint64_t));

        return PangrupaManifoldResult{0, out_verts, vert_count, out_indices, tri_count};
    } catch (...) {
        return PangrupaManifoldResult{4, nullptr, 0, nullptr, 0};
    }
}

void pangrupa_manifold_free(PangrupaManifoldResult result) {
    std::free(result.vertices);
    std::free(result.indices);
}

}  // extern "C"
