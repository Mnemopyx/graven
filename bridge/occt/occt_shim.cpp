#include "occt_shim.h"

#include <BRepAdaptor_Curve.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRep_Tool.hxx>
#include <Poly_Triangulation.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <BRepLib.hxx>
#include <NCollection_Map.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopTools_IndexedDataMapOfShapeListOfShape.hxx>
#include <TopExp.hxx>
#include <TopLoc_Location.hxx>
#include <cstdlib>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <TopTools_ListOfShape.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRep_Builder.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>
#include <vector>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepGProp.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BezierCurve.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <Message.hxx>
#include <Message_Messenger.hxx>
#include <Precision.hxx>
#include <Quantity_Color.hxx>
#include <STEPCAFControl_Writer.hxx>
#include <STEPControl_Reader.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepLProp_SLProps.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <BRepTools.hxx>
#include <Interface_Static.hxx>
#include <STEPControl_StepModelType.hxx>
#include <ShapeFix_Face.hxx>
#include <Standard_Failure.hxx>
#include <NCollection_Array1.hxx>
#include <gp_Pnt.hxx>
#include <TDataStd_Name.hxx>
#include <TDocStd_Document.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Wire.hxx>
#include <XCAFApp_Application.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <gp_Pln.hxx>

#include <exception>
#include <string>

struct os_doc {
    Handle(TDocStd_Document) doc;
};

struct os_solid {
    TopoDS_Shape shape;
};

static thread_local std::string g_err;

static int fail(const std::string &msg) {
    g_err = msg;
    return OS_ERR;
}

// Every entry point runs its body through this, so no exception reaches Zig.
template <class F> static int guarded(F &&body) {
    g_err.clear();
    try {
        return body();
    } catch (const Standard_Failure &e) {
        return fail(std::string("OCCT: ") + e.what());
    } catch (const std::exception &e) {
        return fail(std::string("C++: ") + e.what());
    } catch (...) {
        return fail("unknown C++ exception");
    }
}

extern "C" const char *os_last_error(void) { return g_err.c_str(); }

// Libraries never write to the console, so drop OCCT's default stdout printer once.
static void silence_occt() {
    static const bool done = [] {
        Message::DefaultMessenger()->ChangePrinters().Clear();
        return true;
    }();
    (void)done;
}

extern "C" int os_doc_new(os_doc **out) {
    return guarded([&]() -> int {
        silence_occt();
        Handle(XCAFApp_Application) app = XCAFApp_Application::GetApplication();
        auto *d = new os_doc;
        app->NewDocument("MDTV-XCAF", d->doc);
        *out = d;
        return OS_OK;
    });
}

extern "C" void os_doc_free(os_doc *doc) {
    if (!doc) return;
    try {
        XCAFApp_Application::GetApplication()->Close(doc->doc);
    } catch (...) {
    }
    delete doc;
}

static bool make_wire(const os_contour &c, TopoDS_Wire &wire, std::string &why) {
    BRepBuilderAPI_MakeWire mw;
    for (size_t i = 0; i < c.count; ++i) {
        const os_segment &s = c.segs[i];
        int npts = s.kind == OS_LINE ? 2 : (s.kind == OS_QUAD || s.kind == OS_CONIC) ? 3 : s.kind == OS_CUBIC ? 4 : 0;
        if (npts == 0) {
            why = "segment " + std::to_string(i) + ": bad kind";
            return false;
        }
        NCollection_Array1<gp_Pnt> poles(1, npts);
        for (int k = 0; k < npts; ++k) poles.SetValue(k + 1, gp_Pnt(s.pts[2 * k], s.pts[2 * k + 1], 0.0));
        // OCCT accepts a curve whose control points all coincide, so check here.
        bool degenerate = true;
        for (int k = 2; k <= npts; ++k)
            if (poles(k).Distance(poles(1)) > Precision::Confusion()) degenerate = false;
        if (degenerate) {
            why = "segment " + std::to_string(i) + ": degenerate (zero length)";
            return false;
        }
        if (s.kind == OS_LINE) {
            // A straight edge as a line, not a degree-1 B-spline.
            BRepBuilderAPI_MakeEdge me(poles(1), poles(2));
            if (!me.IsDone()) {
                why = "segment " + std::to_string(i) + ": degenerate edge";
                return false;
            }
            mw.Add(me.Edge());
            if (!mw.IsDone()) {
                why = "segment " + std::to_string(i) + ": does not connect";
                return false;
            }
            continue;
        }
        Handle(Geom_BezierCurve) curve;
        if (s.kind == OS_CONIC) {
            if (!(s.w > 0)) {
                why = "segment " + std::to_string(i) + ": conic weight must be positive";
                return false;
            }
            NCollection_Array1<double> weights(1, 3);
            weights.SetValue(1, 1.0);
            weights.SetValue(2, s.w);
            weights.SetValue(3, 1.0);
            curve = new Geom_BezierCurve(poles, weights);
        } else {
            curve = new Geom_BezierCurve(poles);
        }
        BRepBuilderAPI_MakeEdge me(curve);
        if (!me.IsDone()) {
            why = "segment " + std::to_string(i) + ": degenerate edge";
            return false;
        }
        mw.Add(me.Edge());
        if (!mw.IsDone()) {
            why = "segment " + std::to_string(i) + ": does not connect";
            return false;
        }
    }
    if (!mw.Wire().Closed()) {
        why = "contour is not closed";
        return false;
    }
    wire = mw.Wire();
    return true;
}

extern "C" int os_doc_add_face(os_doc *doc, const char *name, const double rgb[3],
                               const os_contour *contours, size_t n_contours, double *area_out) {
    return guarded([&]() -> int {
        if (n_contours == 0) return fail("no contours");
        std::string why;
        TopoDS_Wire outer;
        if (!make_wire(contours[0], outer, why)) return fail("contour 0: " + why);
        BRepBuilderAPI_MakeFace mf(gp_Pln(gp::XOY()), outer, true);
        for (size_t i = 1; i < n_contours; ++i) {
            TopoDS_Wire hole;
            if (!make_wire(contours[i], hole, why)) return fail("contour " + std::to_string(i) + ": " + why);
            mf.Add(hole);
        }
        if (!mf.IsDone()) return fail("face construction failed");

        // Orient outer and hole wires from containment, not input direction.
        ShapeFix_Face fix(mf.Face());
        fix.FixOrientation();
        fix.Perform();
        TopoDS_Face face = fix.Face();

        GProp_GProps props;
        BRepGProp::SurfaceProperties(face, props);
        if (area_out) *area_out = props.Mass();

        Handle(XCAFDoc_ShapeTool) shapes = XCAFDoc_DocumentTool::ShapeTool(doc->doc->Main());
        Handle(XCAFDoc_ColorTool) colors = XCAFDoc_DocumentTool::ColorTool(doc->doc->Main());
        TDF_Label label = shapes->AddShape(face, false);
        TDataStd_Name::Set(label, TCollection_ExtendedString(name, true));
        colors->SetColor(label, Quantity_Color(rgb[0], rgb[1], rgb[2], Quantity_TOC_sRGB), XCAFDoc_ColorSurf);
        return OS_OK;
    });
}

extern "C" int os_doc_write_step(os_doc *doc, const char *path) {
    return guarded([&]() -> int {
        STEPCAFControl_Writer w;
        w.SetColorMode(true);
        w.SetNameMode(true);
        if (!w.Transfer(doc->doc, STEPControl_AsIs)) return fail("STEP transfer failed");
        if (w.Write(path) != IFSelect_RetDone) return fail("STEP write failed");
        return OS_OK;
    });
}

// Solids ---------------------------------------------------------------------

// A planar face bounded by one wire, oriented from its geometry.
static TopoDS_Face plain_face(const TopoDS_Wire &w) {
    BRepBuilderAPI_MakeFace mf(gp_Pln(gp::XOY()), w, true);
    ShapeFix_Face fix(mf.Face());
    fix.FixOrientation();
    fix.Perform();
    return fix.Face();
}

// A point on the wire (the middle of its first edge).
static gp_Pnt point_on(const TopoDS_Wire &w) {
    TopExp_Explorer ex(w, TopAbs_EDGE);
    BRepAdaptor_Curve c(TopoDS::Edge(ex.Current()));
    return c.Value((c.FirstParameter() + c.LastParameter()) / 2);
}

extern "C" int os_solid_extrude(const os_contour *contours, size_t n, double z0, double z1, os_solid **out) {
    return guarded([&]() -> int {
        if (n == 0) return fail("no contours");
        if (!(z1 > z0)) return fail("z1 must be above z0");
        std::vector<TopoDS_Wire> wires(n);
        std::vector<TopoDS_Face> faces(n);
        for (size_t i = 0; i < n; ++i) {
            std::string why;
            if (!make_wire(contours[i], wires[i], why)) return fail("contour " + std::to_string(i) + ": " + why);
            faces[i] = plain_face(wires[i]);
        }
        // How deep each contour lies (how many others enclose it), and its
        // parent: the deepest of those.
        std::vector<int> depth(n, 0);
        std::vector<long> parent(n, -1);
        for (size_t i = 0; i < n; ++i) {
            gp_Pnt p = point_on(wires[i]);
            for (size_t j = 0; j < n; ++j) {
                if (i == j) continue;
                BRepClass_FaceClassifier cls(faces[j], p, Precision::Confusion());
                if (cls.State() == TopAbs_IN) depth[i]++;
            }
        }
        for (size_t i = 0; i < n; ++i) {
            if (depth[i] == 0) continue;
            gp_Pnt p = point_on(wires[i]);
            for (size_t j = 0; j < n; ++j) {
                if (i == j || depth[j] != depth[i] - 1) continue;
                BRepClass_FaceClassifier cls(faces[j], p, Precision::Confusion());
                if (cls.State() == TopAbs_IN) parent[i] = (long)j;
            }
        }
        // Each outer contour (even depth) with its holes (its children),
        // swept up.
        gp_Trsf lift;
        lift.SetTranslation(gp_Vec(0, 0, z0));
        BRep_Builder bb;
        TopoDS_Compound all;
        bb.MakeCompound(all);
        int solids = 0;
        for (size_t i = 0; i < n; ++i) {
            if (depth[i] % 2 != 0) continue;
            TopoDS_Face base = faces[i];
            bool holes = false;
            BRepBuilderAPI_MakeFace mf(faces[i]);
            for (size_t k = 0; k < n; ++k)
                if (parent[k] == (long)i) {
                    mf.Add(wires[k]);
                    holes = true;
                }
            if (holes) {
                if (!mf.IsDone()) return fail("contour " + std::to_string(i) + ": face with holes failed");
                ShapeFix_Face fix(mf.Face());
                fix.FixOrientation();
                fix.Perform();
                base = fix.Face();
            }
            TopoDS_Shape face = BRepBuilderAPI_Transform(base, lift, true).Shape();
            BRepPrimAPI_MakePrism prism(face, gp_Vec(0, 0, z1 - z0));
            if (!prism.IsDone()) return fail("contour " + std::to_string(i) + ": sweep failed");
            bb.Add(all, prism.Shape());
            solids++;
        }
        if (solids == 0) return fail("no outer contour");
        *out = new os_solid{all};
        return OS_OK;
    });
}

extern "C" int os_solid_extrude_face(const os_contour *contours, size_t n, double z0, double z1, os_solid **out) {
    return guarded([&]() -> int {
        if (n == 0) return fail("no contours");
        if (!(z1 > z0)) return fail("z1 must be above z0");
        // On the plane at z0, normal up: the outer wire counter-clockwise,
        // the holes clockwise, as given.
        gp_Pln plane(gp_Pnt(0, 0, z0), gp::DZ());
        gp_Trsf lift;
        lift.SetTranslation(gp_Vec(0, 0, z0));
        std::vector<TopoDS_Wire> wires(n);
        for (size_t i = 0; i < n; ++i) {
            std::string why;
            if (!make_wire(contours[i], wires[i], why)) return fail("contour " + std::to_string(i) + ": " + why);
            wires[i] = TopoDS::Wire(BRepBuilderAPI_Transform(wires[i], lift, true).Shape());
        }
        BRepBuilderAPI_MakeFace mf(plane, wires[0], true);
        for (size_t i = 1; i < n; ++i) mf.Add(wires[i]);
        if (!mf.IsDone()) return fail("face construction failed");
        BRepPrimAPI_MakePrism prism(mf.Face(), gp_Vec(0, 0, z1 - z0));
        if (!prism.IsDone()) return fail("sweep failed");
        *out = new os_solid{prism.Shape()};
        return OS_OK;
    });
}

template <class Op> static int boolean(const os_solid *a, const os_solid *b, os_solid **out, const char *what) {
    return guarded([&]() -> int {
        Op op(a->shape, b->shape);
        if (!op.IsDone() || op.HasErrors()) return fail(std::string(what) + " failed");
        *out = new os_solid{op.Shape()};
        return OS_OK;
    });
}

extern "C" int os_solid_cut(const os_solid *a, const os_solid *b, os_solid **out) {
    return boolean<BRepAlgoAPI_Cut>(a, b, out, "cut");
}

extern "C" int os_solid_common(const os_solid *a, const os_solid *b, os_solid **out) {
    return boolean<BRepAlgoAPI_Common>(a, b, out, "common");
}

extern "C" int os_solid_compound(const os_solid *const *solids, size_t n, os_solid **out) {
    return guarded([&]() -> int {
        BRep_Builder bb;
        TopoDS_Compound all;
        bb.MakeCompound(all);
        for (size_t i = 0; i < n; ++i) bb.Add(all, solids[i]->shape);
        *out = new os_solid{all};
        return OS_OK;
    });
}

extern "C" int os_solid_fuse(const os_solid *const *solids, size_t n, os_solid **out) {
    return guarded([&]() -> int {
        if (n == 0) return fail("nothing to fuse");
        if (n == 1) {
            *out = new os_solid{solids[0]->shape};
            return OS_OK;
        }
        // One general fuse: the first as argument, the rest as tools.
        TopTools_ListOfShape args, tools;
        args.Append(solids[0]->shape);
        for (size_t i = 1; i < n; ++i) tools.Append(solids[i]->shape);
        BRepAlgoAPI_Fuse op;
        op.SetArguments(args);
        op.SetTools(tools);
        op.Build();
        if (!op.IsDone() || op.HasErrors()) return fail("fuse failed");
        *out = new os_solid{op.Shape()};
        return OS_OK;
    });
}

extern "C" int os_solid_props(const os_solid *s, double *volume, int *valid) {
    return guarded([&]() -> int {
        if (volume) {
            GProp_GProps props;
            BRepGProp::VolumeProperties(s->shape, props);
            *volume = props.Mass();
        }
        if (valid) *valid = BRepCheck_Analyzer(s->shape).IsValid() ? 1 : 0;
        return OS_OK;
    });
}

extern "C" void os_solid_free(os_solid *s) { delete s; }

extern "C" int os_doc_add_solid(os_doc *doc, const char *name, const double rgb[3], const os_solid *s) {
    return guarded([&]() -> int {
        Handle(XCAFDoc_ShapeTool) shapes = XCAFDoc_DocumentTool::ShapeTool(doc->doc->Main());
        Handle(XCAFDoc_ColorTool) colors = XCAFDoc_DocumentTool::ColorTool(doc->doc->Main());
        TDF_Label label = shapes->AddShape(s->shape, false);
        TDataStd_Name::Set(label, TCollection_ExtendedString(name, true));
        Quantity_Color c(rgb[0], rgb[1], rgb[2], Quantity_TOC_sRGB);
        colors->SetColor(label, c, XCAFDoc_ColorGen);
        colors->SetColor(label, c, XCAFDoc_ColorSurf);
        return OS_OK;
    });
}

extern "C" int os_solid_mesh(const os_solid *s, double deflection, double angle, os_mesh *out) {
    out->xyz = nullptr;
    out->idx = nullptr;
    out->n_verts = 0;
    out->n_tris = 0;
    out->edges = nullptr;
    out->n_edges = 0;
    return guarded([&]() -> int {
        silence_occt();
        TopoDS_Shape shape = s->shape;
        BRepMesh_IncrementalMesh mesher(shape, deflection, Standard_False, angle, Standard_True);
        if (!mesher.IsDone()) return fail("meshing failed");
        // Edges where faces meet tangentially (a curve's facets) marked
        // as smooth, so only creases are drawn as lines.
        BRepLib::EncodeRegularity(shape, 0.3490658503988659 /* 20 degrees */);
        TopTools_IndexedDataMapOfShapeListOfShape edge_faces;
        TopExp::MapShapesAndAncestors(shape, TopAbs_EDGE, TopAbs_FACE, edge_faces);
        NCollection_Map<TopoDS_Shape, TopTools_ShapeMapHasher> edges_done;
        std::vector<unsigned> edges;
        std::vector<float> xyz;
        std::vector<unsigned> idx;
        for (TopExp_Explorer ex(shape, TopAbs_FACE); ex.More(); ex.Next()) {
            const TopoDS_Face &face = TopoDS::Face(ex.Current());
            TopLoc_Location loc;
            Handle(Poly_Triangulation) tri = BRep_Tool::Triangulation(face, loc);
            if (tri.IsNull()) continue;
            const gp_Trsf tr = loc.Transformation();
            const unsigned base = (unsigned)(xyz.size() / 3);
            for (int i = 1; i <= tri->NbNodes(); ++i) {
                gp_Pnt p = tri->Node(i).Transformed(tr);
                xyz.push_back((float)p.X());
                xyz.push_back((float)p.Y());
                xyz.push_back((float)p.Z());
            }
            const bool reversed = face.Orientation() == TopAbs_REVERSED;
            for (int i = 1; i <= tri->NbTriangles(); ++i) {
                int a, b, c;
                tri->Triangle(i).Get(a, b, c);
                if (reversed) std::swap(b, c);
                idx.push_back(base + (unsigned)(a - 1));
                idx.push_back(base + (unsigned)(b - 1));
                idx.push_back(base + (unsigned)(c - 1));
            }
            for (TopExp_Explorer ee(face, TopAbs_EDGE); ee.More(); ee.Next()) {
                const TopoDS_Edge &edge = TopoDS::Edge(ee.Current());
                if (BRep_Tool::Degenerated(edge) || BRep_Tool::IsClosed(edge, face)) continue;
                const int k = edge_faces.FindIndex(edge);
                if (k > 0) {
                    const TopTools_ListOfShape &fs = edge_faces.FindFromIndex(k);
                    if (fs.Extent() == 2) {
                        const TopoDS_Face &f1 = TopoDS::Face(fs.First());
                        const TopoDS_Face &f2 = TopoDS::Face(fs.Last());
                        if (BRep_Tool::HasContinuity(edge, f1, f2) && BRep_Tool::Continuity(edge, f1, f2) != GeomAbs_C0) continue;
                    }
                }
                if (!edges_done.Add(edge)) continue;
                TopLoc_Location eloc;
                Handle(Poly_PolygonOnTriangulation) pol = BRep_Tool::PolygonOnTriangulation(edge, tri, eloc);
                if (pol.IsNull()) continue;
                const auto &nodes = pol->Nodes();
                for (int i = nodes.Lower(); i < nodes.Upper(); ++i) {
                    edges.push_back(base + (unsigned)(nodes(i) - 1));
                    edges.push_back(base + (unsigned)(nodes(i + 1) - 1));
                }
            }
        }
        out->n_edges = edges.size() / 2;
        out->edges = (unsigned *)std::malloc(sizeof(unsigned) * (edges.empty() ? 1 : edges.size()));
        if (!out->edges) return fail("out of memory");
        std::copy(edges.begin(), edges.end(), out->edges);
        out->n_verts = xyz.size() / 3;
        out->n_tris = idx.size() / 3;
        out->xyz = (float *)std::malloc(sizeof(float) * (xyz.empty() ? 1 : xyz.size()));
        out->idx = (unsigned *)std::malloc(sizeof(unsigned) * (idx.empty() ? 1 : idx.size()));
        if (!out->xyz || !out->idx) {
            std::free(out->xyz);
            std::free(out->idx);
            out->xyz = nullptr;
            out->idx = nullptr;
            return fail("out of memory");
        }
        std::copy(xyz.begin(), xyz.end(), out->xyz);
        std::copy(idx.begin(), idx.end(), out->idx);
        return OS_OK;
    });
}

extern "C" void os_mesh_free(os_mesh *m) {
    if (!m) return;
    std::free(m->xyz);
    std::free(m->idx);
    std::free(m->edges);
    m->xyz = nullptr;
    m->idx = nullptr;
    m->edges = nullptr;
}

extern "C" int os_read_step(const char *path, os_solid **out) {
    *out = nullptr;
    return guarded([&]() -> int {
        silence_occt();
        STEPControl_Reader reader;
        Interface_Static::SetCVal("xstep.cascade.unit", "MM");
        if (reader.ReadFile(path) != IFSelect_RetDone) return fail(std::string("could not read STEP file ") + path);
        if (reader.TransferRoots() == 0) return fail("the STEP file holds no shape");
        TopoDS_Shape shape = reader.OneShape();
        if (shape.IsNull()) return fail("the STEP file holds no shape");
        *out = new os_solid{shape};
        return OS_OK;
    });
}

extern "C" int os_shape_faces(const os_solid *s, double deflection, os_faces *out) {
    *out = os_faces{};
    return guarded([&]() -> int {
        silence_occt();
        std::vector<os_face_info> faces;
        std::vector<os_poly> polys;
        std::vector<double> pts;
        for (TopExp_Explorer ex(s->shape, TopAbs_FACE); ex.More(); ex.Next()) {
            const TopoDS_Face &face = TopoDS::Face(ex.Current());
            os_face_info fi{};
            BRepAdaptor_Surface surf(face);
            switch (surf.GetType()) {
            case GeomAbs_Plane: fi.surface = OS_SURF_PLANE; break;
            case GeomAbs_Cylinder: fi.surface = OS_SURF_CYLINDER; break;
            case GeomAbs_Cone: fi.surface = OS_SURF_CONE; break;
            case GeomAbs_Sphere: fi.surface = OS_SURF_SPHERE; break;
            case GeomAbs_Torus: fi.surface = OS_SURF_TORUS; break;
            case GeomAbs_BSplineSurface: case GeomAbs_BezierSurface: fi.surface = OS_SURF_BSPLINE; break;
            default: fi.surface = OS_SURF_OTHER; break;
            }
            GProp_GProps props;
            BRepGProp::SurfaceProperties(face, props);
            fi.area = props.Mass();
            const gp_Pnt c = props.CentreOfMass();
            fi.centroid[0] = c.X(); fi.centroid[1] = c.Y(); fi.centroid[2] = c.Z();
            double u0, u1, v0, v1;
            BRepTools::UVBounds(face, u0, u1, v0, v1);
            BRepLProp_SLProps sl(surf, (u0 + u1) / 2, (v0 + v1) / 2, 1, 1e-7);
            if (sl.IsNormalDefined()) {
                gp_Dir n = sl.Normal();
                if (face.Orientation() == TopAbs_REVERSED) n.Reverse();
                fi.normal[0] = n.X(); fi.normal[1] = n.Y(); fi.normal[2] = n.Z();
            }
            fi.first_poly = polys.size();
            for (TopExp_Explorer ee(face, TopAbs_EDGE); ee.More(); ee.Next()) {
                const TopoDS_Edge &edge = TopoDS::Edge(ee.Current());
                if (BRep_Tool::Degenerated(edge)) continue;
                BRepAdaptor_Curve curve(edge);
                os_poly pl{pts.size() / 3, 0};
                if (curve.GetType() == GeomAbs_Line) {
                    for (double t : {curve.FirstParameter(), curve.LastParameter()}) {
                        gp_Pnt p = curve.Value(t);
                        pts.push_back(p.X()); pts.push_back(p.Y()); pts.push_back(p.Z());
                    }
                    pl.n_pts = 2;
                } else {
                    GCPnts_QuasiUniformDeflection d(curve, deflection);
                    if (!d.IsDone()) continue;
                    for (int i = 1; i <= d.NbPoints(); ++i) {
                        gp_Pnt p = d.Value(i);
                        pts.push_back(p.X()); pts.push_back(p.Y()); pts.push_back(p.Z());
                    }
                    pl.n_pts = (size_t)d.NbPoints();
                }
                if (pl.n_pts >= 2) polys.push_back(pl);
                else pts.resize(pl.first_pt * 3);
            }
            fi.n_polys = polys.size() - fi.first_poly;
            faces.push_back(fi);
        }
        out->faces = (os_face_info *)std::malloc(sizeof(os_face_info) * (faces.size() + 1));
        out->polys = (os_poly *)std::malloc(sizeof(os_poly) * (polys.size() + 1));
        out->pts = (double *)std::malloc(sizeof(double) * (pts.size() + 1));
        if (!out->faces || !out->polys || !out->pts) {
            os_faces_free(out);
            return fail("out of memory");
        }
        std::copy(faces.begin(), faces.end(), out->faces);
        std::copy(polys.begin(), polys.end(), out->polys);
        std::copy(pts.begin(), pts.end(), out->pts);
        out->n_faces = faces.size();
        out->n_polys = polys.size();
        out->n_pts = pts.size() / 3;
        return OS_OK;
    });
}

extern "C" void os_faces_free(os_faces *f) {
    std::free(f->faces);
    std::free(f->polys);
    std::free(f->pts);
    *f = os_faces{};
}
