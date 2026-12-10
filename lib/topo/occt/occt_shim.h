/* Minimal C interface over OCCT for the panel legend tool.
   No C++ types or exceptions cross this boundary. */
#ifndef OCCT_SHIM_H
#define OCCT_SHIM_H
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct os_doc os_doc;     /* opaque XDE document */
typedef struct os_solid os_solid; /* opaque solid (or compound of solids) */

enum { OS_OK = 0, OS_ERR = 1 };

enum os_seg_kind { OS_LINE = 1, OS_QUAD = 2, OS_CUBIC = 3, OS_CONIC = 4, OS_ARC = 5 };

/* One segment in the z = 0 plane. Uses 2, 3 or 4 points (x, y) by kind.
   OS_CONIC is a rational quadratic: 3 points, the middle one weighted w
   (the ends weigh 1); an arc of a circle stays exact. w is ignored for the
   other kinds. OS_ARC is an arc of an ellipse kept whole: its ends in
   pts[0..3], and in arc[] the centre (0, 1), conjugate semi-diameters u
   (2, 3) and v (4, 5), the start angle (6) and the sweep (7): the points
   c + u cos t + v sin t for t from arc[6] through arc[7] (a circle when u
   and v are equal and square; built as an OCCT circle or ellipse, and read
   back so). Consecutive segments share end and start points. */
typedef struct {
    int kind;
    double pts[8];
    double w;
    double arc[8];
} os_segment;

typedef struct {
    const os_segment *segs;
    size_t count;
} os_contour;

/* Last error message for this thread, or "" if none. */
const char *os_last_error(void);

int os_doc_new(os_doc **out);
void os_doc_free(os_doc *doc);

/* Adds one planar face: contours[0] is the outer boundary, the rest are holes.
   Orientation is fixed inside, so contour direction does not matter.
   Returns the face area in *area_out (may be NULL). */
int os_doc_add_face(os_doc *doc, const char *name, const double rgb[3],
                    const os_contour *contours, size_t n_contours, double *area_out);

int os_doc_write_step(os_doc *doc, const char *path);

/* Solids. Each call that makes one returns a new os_solid in *out, to be
   freed with os_solid_free. */

/* The region the contours fill under the even-odd rule (counting outlines
   inward, what lies between an odd one and the even one inside it), swept
   from z0 up to z1. Contours must not cross; their direction does not
   matter. Several outer contours make a compound of solids. */
int os_solid_extrude(const os_contour *contours, size_t n_contours, double z0, double z1, os_solid **out);

/* One face swept from z0 up to z1: contours[0] its outer boundary,
   counter-clockwise, the rest its holes, clockwise, none crossing, all
   already sorted (no containment tests or repairs are made: the fast
   path, for faces from exact 2D booleans). */
int os_solid_extrude_face(const os_contour *contours, size_t n_contours, double z0, double z1, os_solid **out);

/* A new os_solid holding a copy of `shape`, a TopoDS_Shape made through the
   direct bindings (lib/topo/occt/direct.zig): the bridge while the shim's
   callers move onto them. */
int os_solid_from_shape(const void *shape, os_solid **out);

/* a with b cut out of it; the overlap of a and b. */
int os_solid_cut(const os_solid *a, const os_solid *b, os_solid **out);
int os_solid_common(const os_solid *a, const os_solid *b, os_solid **out);

/* All of them gathered into one compound, unjoined (they must not overlap). */
int os_solid_compound(const os_solid *const *solids, size_t n, os_solid **out);

/* All of them joined into one (they may overlap). */
int os_solid_fuse(const os_solid *const *solids, size_t n, os_solid **out);

/* Its volume, and whether OCCT's checker finds it valid (1) or not (0).
   Either pointer may be NULL. */
int os_solid_props(const os_solid *s, double *volume, int *valid);

void os_solid_free(os_solid *s);

/* A solid's surface as triangles, for drawing: OCCT's mesher
   (BRepMesh) within `deflection` (mm) and `angle` (radians) of the exact
   surface. Each face's triangles wound with its outward side
   counter-clockwise. `xyz` holds 3 floats a vertex, `idx` 3 a triangle.
   `edges` holds the solid's feature edges as line segments, 2 vertex
   indices each (into `xyz`): every edge of the solid where its faces meet
   at a crease (not tangent within 20 degrees), each once, seams left out.
   Free with os_mesh_free. */
typedef struct {
    float *xyz;
    size_t n_verts;
    unsigned *idx;
    size_t n_tris;
    unsigned *edges;
    size_t n_edges;
} os_mesh;

int os_solid_mesh(const os_solid *s, double deflection, double angle, os_mesh *out);
void os_mesh_free(os_mesh *m);

/* The shape a STEP file holds (every root, as one compound), read
   for reference: viewing, picking faces, projecting. Its length unit is
   converted to mm. */
int os_read_step(const char *path, os_solid **out);

/* A shape's faces, for picking and projecting: each face's surface kind,
   area, centroid and normal (at the middle of its parameter range,
   outward), and its boundary edges as polylines within `deflection` mm
   of the exact curves (3 doubles a point). Free with os_faces_free. */
enum os_surface { OS_SURF_PLANE = 1, OS_SURF_CYLINDER, OS_SURF_CONE, OS_SURF_SPHERE, OS_SURF_TORUS, OS_SURF_BSPLINE, OS_SURF_OTHER };
typedef struct {
    int surface;
    double area;
    double centroid[3];
    double normal[3];
    size_t first_poly, n_polys; /* into os_faces.polys */
} os_face_info;
typedef struct {
    size_t first_pt, n_pts; /* into os_faces.pts, points */
} os_poly;
typedef struct {
    os_face_info *faces;
    size_t n_faces;
    os_poly *polys;
    size_t n_polys;
    double *pts;
    size_t n_pts;
} os_faces;
int os_shape_faces(const os_solid *s, double deflection, os_faces *out);
void os_faces_free(os_faces *f);

/* Adds a solid to the document as one named, coloured part (a copy: the
   solid can be freed afterwards). */
int os_doc_add_solid(os_doc *doc, const char *name, const double rgb[3], const os_solid *s);

/* 2D faces on the z = 0 plane and the set operations on them, with each
   result edge traced to the input edge it is a piece of (lib/topo's OCCT
   backend). A face: wires[0] its outer boundary, counter-clockwise, the
   rest its holes, clockwise. Input edges are counted through x then y,
   face by face, wire by wire, segment by segment. */
typedef struct {
    const os_contour *wires;
    size_t n_wires;
} os_face2d;

enum { OS_FUSE = 1, OS_CUT = 2, OS_COMMON = 3 };

typedef struct {
    os_segment *segs; /* every result edge, wire by wire, as it runs */
    long *src;        /* per edge: the input edge it came from, or -1 */
    size_t n_segs;
    size_t *wire_first; /* first edge of each wire */
    size_t n_wires;
    size_t *face_first; /* first wire of each face (its outer) */
    size_t n_faces;
} os_faces2d;

/* x fused with y, x with y cut out of it, or what they share; coplanar
   faces merged after (ShapeUpgrade_UnifySameDomain, edges kept), the
   history of both steps merged to trace each edge. Free with
   os_faces2d_free. */
int os_faces2d_boolean(int op, const os_face2d *x, size_t nx, const os_face2d *y, size_t ny, os_faces2d *out);
void os_faces2d_free(os_faces2d *r);

/* A profile face swept along a spine in the z = 0 plane (a sweep, as a
   Gridfinity bin's wall or a frame's moulding is made): the profile drawn
   in its own plane, u across the spine (positive to the right of the way
   the spine runs: outward round a counter-clockwise spine), v up (z);
   placed at the spine's start, square to it, and carried along it, kept
   upright. The spine's segments are lines and circular arcs (conics whose
   control triangle is isosceles), joined tangentially for a clean solid;
   each line sweeps a prism and each arc a revolution about its centre,
   fused and their coplanar faces merged. Profile: wires[0] outer, the rest
   holes. Any other spine (Beziers, elliptical arcs) goes through OCCT's
   general pipe (TKOffset), the profile kept upright by a fixed binormal
   (z); the spine may be open or closed. */
int os_solid_sweep(const os_face2d *profile, const os_contour *spine, os_solid **out);

/* A copy of a solid moved by (dx, dy, dz). */
int os_solid_translate(const os_solid *s, double dx, double dy, double dz, os_solid **out);

/* A plane in space: its origin, its x direction (u in it) and its normal;
   v = normal x u. 2D geometry on it is drawn in (u, v), as in z = 0. */
typedef struct {
    double o[3], x[3], n[3];
} os_plane;

/* The exact section of a solid by a plane: the faces where the plane
   cuts it, in the plane's own coordinates (u, v), as os_faces2d (src all
   -1). Lines, circles and ellipses come through whole; other curves (a
   fillet's) as Beziers within 1e-4 mm. No faces when the plane misses it.
   Free with os_faces2d_free. */
int os_solid_section(const os_solid *s, const os_plane *plane, os_faces2d *out);

/* 2D faces drawn on a plane, swept along its normal from distance d0 to
   d1 (d1 > d0; either may be infinite: through all, as far as the solid
   reaches) and cut out of the solid: a pocket, a window or an engraving
   projected along the plane's normal. */
int os_solid_cut_faces(const os_solid *s, const os_plane *plane, const os_face2d *faces, size_t n, double d0, double d1, os_solid **out);

/* Projection of 2D faces into several solids (decided 2026-12-08): each
   face, drawn on the plane, travels against the plane's normal (as light
   through the sketch from its front) until it meets a solid's shell; then
   by mode:
   OS_PROJECT_FIRST_HIT: a pocket from where it first meets a shell,
     `depth` deep along its travel (infinite: through that first piece);
   OS_PROJECT_THROUGH: on through every chosen solid (chosen[i] != 0),
     cut out, until it meets one not chosen;
   OS_PROJECT_SINGLE_WALL: through the first two shells it crosses only
     (one wall);
   OS_PROJECT_FOLLOW: at the first shell it turns to the surface's normal:
     the contact patch thickened `depth` along it, pocketed (or built out,
     `raise`).
   Each face is cast on its own. out[i]: solid i after; kept[i] (when kept
   is not null): what was cut out of it (or built onto it), null where
   nothing was. Free each with os_solid_free. */
enum { OS_PROJECT_FIRST_HIT = 0, OS_PROJECT_THROUGH = 1, OS_PROJECT_SINGLE_WALL = 2, OS_PROJECT_FOLLOW = 3 };
typedef struct {
    int mode;
    double depth;
    int raise;
} os_project;
int os_solids_project(os_solid *const *solids, const int *chosen, size_t n, const os_plane *plane, const os_face2d *faces, size_t nf, const os_project *how, os_solid **out, os_solid **kept);

/* A solid's edges, numbered from 0 as os_solid_fillet and os_solid_chamfer
   take them: each its ends and middle point (along its parameter), for
   picking. Degenerate edges (a sphere's pole) are flagged and hold no
   points. Free *out with os_mem_free. */
typedef struct {
    double a[3], b[3], mid[3];
    int degenerate;
} os_edge_info;
int os_solid_edges(const os_solid *s, os_edge_info **out, size_t *n);
void os_mem_free(void *p);

/* A copy of the solid with these edges (os_solid_edges' numbers) rounded
   to `radius` mm, or bevelled `dist` mm back along both faces. */
int os_solid_fillet(const os_solid *s, const unsigned *edges, size_t n, double radius, os_solid **out);
int os_solid_chamfer(const os_solid *s, const unsigned *edges, size_t n, double dist, os_solid **out);

/* A copy of the solid (its pieces joined into one first, if several)
   with every edge lying in the plane at height z filleted (radius `size`
   mm) or, `chamfer` nonzero, chamfered (`size` mm): Part Design's rounding
   of a face's edges. Where they will not all round (a recess or hole in
   the face shallower than the size), only the face's outline (its outer
   wire) is. *n_rounded (may be NULL): how many edges; none lie there: the
   solid unchanged. */
int os_solid_round_plane(const os_solid *s, double z, int chamfer, double size, os_solid **out, size_t *n_rounded);

/* The document's parts meshed within `deflection` mm and written for other
   programs, each part named and coloured as added: glTF 2.0 (metres, y up,
   as glTF has it; binary: one .glb, else .gltf with a .bin beside it) or
   Wavefront OBJ (mm, z up, with a .mtl beside it for the colours). */
int os_doc_write_gltf(os_doc *doc, const char *path, double deflection, int binary);
int os_doc_write_obj(os_doc *doc, const char *path, double deflection);

#ifdef __cplusplus
}
#endif
#endif
