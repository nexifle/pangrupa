#include "pangrupa_manifold.h"
#include <emscripten/emscripten.h>

// The worker is synchronous and owns at most one outstanding result.
// Do not expose the C ABI's aggregate return convention to JavaScript.
static PangrupaManifoldResult result{};
extern "C" {
EMSCRIPTEN_KEEPALIVE int compute(int op,
    const double *av, size_t ac, const uint64_t *ai, size_t at,
    const double *bv, size_t bc, const uint64_t *bi, size_t bt) {
    if (op < 0 || op > 2 || result.vertices || result.indices) return -1;
    result = pangrupa_manifold_boolean(static_cast<PangrupaManifoldOp>(op),
                                      av, ac, ai, at, bv, bc, bi, bt);
    return result.status;
}
EMSCRIPTEN_KEEPALIVE double *vertices() { return result.vertices; }
EMSCRIPTEN_KEEPALIVE uint64_t *indices() { return result.indices; }
EMSCRIPTEN_KEEPALIVE size_t vertexCount() { return result.vertex_count; }
EMSCRIPTEN_KEEPALIVE size_t triangleCount() { return result.triangle_count; }
EMSCRIPTEN_KEEPALIVE void releaseResult() {
    pangrupa_manifold_free(result);
    result = {};
}
}
