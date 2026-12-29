#ifndef PANGRUPA_MANIFOLD_H
#define PANGRUPA_MANIFOLD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum PangrupaManifoldOp {
    PANGRUPA_MANIFOLD_OP_UNION = 0,
    PANGRUPA_MANIFOLD_OP_SUBTRACT = 1,
    PANGRUPA_MANIFOLD_OP_INTERSECT = 2
} PangrupaManifoldOp;

typedef struct PangrupaManifoldResult {
    int32_t status;
    double *vertices;
    size_t vertex_count;
    uint64_t *indices;
    size_t triangle_count;
} PangrupaManifoldResult;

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
);

void pangrupa_manifold_free(PangrupaManifoldResult result);

#ifdef __cplusplus
}
#endif

#endif
