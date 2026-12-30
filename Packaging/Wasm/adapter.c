#include "pangrupa_manifold.h"
#include <stdlib.h>

#define IMPORT(name) __attribute__((import_module("csg"), import_name(#name)))
IMPORT(compute) int compute(int, const double *, size_t, const uint64_t *, size_t,
                            const double *, size_t, const uint64_t *, size_t);
IMPORT(vertexCount) size_t vertexCount(void);
IMPORT(triangleCount) size_t triangleCount(void);
IMPORT(copyResult) void copyResult(double *, uint64_t *);
IMPORT(releaseResult) void releaseResult(void);

PangrupaManifoldResult pangrupa_manifold_boolean(PangrupaManifoldOp op,
    const double *av, size_t ac, const uint64_t *ai, size_t at,
    const double *bv, size_t bc, const uint64_t *bi, size_t bt) {
    PangrupaManifoldResult r = {0};
    r.status = compute(op, av, ac, ai, at, bv, bc, bi, bt);
    if (!r.status) {
        r.vertex_count = vertexCount();
        r.triangle_count = triangleCount();
        if (r.triangle_count) {
            if (r.vertex_count <= SIZE_MAX / 24 && r.triangle_count <= SIZE_MAX / 24) {
                r.vertices = malloc(24 * r.vertex_count);
                r.indices = malloc(24 * r.triangle_count);
            }
            if (r.vertices && r.indices) copyResult(r.vertices, r.indices);
            else r.status = 3;
        }
    }
    releaseResult();
    return r;
}

void pangrupa_manifold_free(PangrupaManifoldResult result) {
    free(result.vertices);
    free(result.indices);
}
