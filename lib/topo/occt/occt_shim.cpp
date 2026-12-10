#include "occt_shim.h"
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepGProp_Face.hxx>
#include <Bnd_Box.hxx>
#include <BRepBndLib.hxx>
#include <GeomConvert_ApproxCurve.hxx>

#include <BRepAdaptor_Curve.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <Message_ProgressRange.hxx>
#include <RWGltf_CafWriter.hxx>
#include <RWMesh_CoordinateSystem.hxx>
#include <RWObj_CafWriter.hxx>
#include <TColStd_IndexedDataMapOfStringString.hxx>
#include <TDF_LabelSequence.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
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
#include <cstring>
#include <cmath>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <TopTools_ListOfShape.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <gp_Ax3.hxx>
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
#include <Geom_BSplineCurve.hxx>
#include <Geom_Line.hxx>
#include <Geom_Circle.hxx>
#include <Geom_Conic.hxx>
#include <Geom_Ellipse.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <GeomConvert.hxx>
#include <GeomConvert_BSplineCurveToBezierCurve.hxx>
#include <BRepTools_History.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TopTools_DataMapOfShapeInteger.hxx>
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
#include <gp_Pnt2d.hxx>
#include <gp_Vec2d.hxx>
#include <gp_Ax2.hxx>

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

// An arc of an ellipse given by conjugate semi-diameters, as OCCT's circle
// or ellipse (principal axes found) and the parameters of its ends on it.
struct arc_curve {
    Handle(Geom_Curve) curve;
    double t0, t1; // t0 < t1 on the curve
    bool reversed; // the segment runs from t1 to t0
};

static bool make_arc_curve(const os_segment &s, arc_curve &out, std::string &why) {
    const double cx = s.arc[0], cy = s.arc[1];
    double ux = s.arc[2], uy = s.arc[3], vx = s.arc[4], vy = s.arc[5];
    double from = s.arc[6];
    const double sweep = s.arc[7];
    const double cross = ux * vy - uy * vx;
    if (!(std::abs(sweep) > 0) || std::abs(cross) < 1e-300) {
        why = "degenerate arc";
        return false;
    }
    // Principal axes: c + a cos(t - t0) + b sin(t - t0), a and b square.
    const double uu = ux * ux + uy * uy, vv = vx * vx + vy * vy, uv = ux * vx + uy * vy;
    double t0 = 0.5 * std::atan2(2 * uv, uu - vv);
    double ax = ux * std::cos(t0) + vx * std::sin(t0), ay = uy * std::cos(t0) + vy * std::sin(t0);
    double bx = -ux * std::sin(t0) + vx * std::cos(t0), by = -uy * std::sin(t0) + vy * std::cos(t0);
    double la = std::hypot(ax, ay), lb = std::hypot(bx, by);
    if (lb > la) {
        // The major axis is b: start a quarter turn on.
        t0 += M_PI / 2;
        const double nax = bx, nay = by;
        bx = -ax; by = -ay;
        ax = nax; ay = nay;
        std::swap(la, lb);
    }
    const double z = cross > 0 ? 1.0 : -1.0;
    // Z × a points along b when Z is the side v turns from u.
    const gp_Ax2 axes(gp_Pnt(cx, cy, 0), gp_Dir(0, 0, z), gp_Dir(ax, ay, 0));
    if (std::abs(la - lb) <= 1e-12 * std::max(1.0, la))
        out.curve = new Geom_Circle(axes, la);
    else
        out.curve = new Geom_Ellipse(axes, la, lb);
    from -= t0;
    double a = from, b = from + sweep;
    out.reversed = sweep < 0;
    if (out.reversed) std::swap(a, b);
    // Within the curve's period, a first.
    const double tau = 2 * M_PI;
    const double k = std::floor(a / tau);
    a -= k * tau;
    b -= k * tau;
    out.t0 = a;
    out.t1 = b;
    return true;
}

static bool make_wire(const os_contour &c, TopoDS_Wire &wire, std::string &why, std::vector<TopoDS_Edge> *edges_out = nullptr, bool open_ok = false) {
    BRepBuilderAPI_MakeWire mw;
    for (size_t i = 0; i < c.count; ++i) {
        const os_segment &s = c.segs[i];
        if (s.kind == OS_ARC) {
            arc_curve ac;
            if (!make_arc_curve(s, ac, why)) {
                why = "segment " + std::to_string(i) + ": " + why;
                return false;
            }
            const gp_Pnt p0(s.pts[0], s.pts[1], 0), p1(s.pts[2], s.pts[3], 0);
            const TopoDS_Vertex v0 = BRepBuilderAPI_MakeVertex(p0);
            const TopoDS_Vertex v1 = p0.Distance(p1) <= Precision::Confusion() ? v0 : TopoDS_Vertex(BRepBuilderAPI_MakeVertex(p1));
            BRepBuilderAPI_MakeEdge me(ac.curve, ac.reversed ? v1 : v0, ac.reversed ? v0 : v1, ac.t0, ac.t1);
            if (!me.IsDone()) {
                why = "segment " + std::to_string(i) + ": arc edge failed";
                return false;
            }
            TopoDS_Edge e = me.Edge();
            if (ac.reversed) e.Reverse();
            mw.Add(e);
            if (!mw.IsDone()) {
                why = "segment " + std::to_string(i) + ": does not connect";
                return false;
            }
            if (edges_out) edges_out->push_back(mw.Edge());
            continue;
        }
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
            if (edges_out) edges_out->push_back(mw.Edge());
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
        if (edges_out) edges_out->push_back(mw.Edge());
    }
    if (!open_ok && !mw.Wire().Closed()) {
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

extern "C" int os_solid_from_shape(const void *shape, os_solid **out) {
    return guarded([&]() -> int {
        *out = new os_solid{*static_cast<const TopoDS_Shape *>(shape)};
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

// 2D faces and their set operations, traced --------------------------------

// The face of these wires on z = 0, as given (outer counter-clockwise,
// holes clockwise: no repairs, so its edges stay those made).
static bool make_face2d(const os_face2d &f, std::vector<TopoDS_Edge> &edges, TopoDS_Face &face, std::string &why) {
    if (f.n_wires == 0) {
        why = "no wires";
        return false;
    }
    TopoDS_Wire outer;
    if (!make_wire(f.wires[0], outer, why, &edges)) return false;
    BRepBuilderAPI_MakeFace mf(gp_Pln(gp::XOY()), outer, true);
    for (size_t i = 1; i < f.n_wires; ++i) {
        TopoDS_Wire hole;
        if (!make_wire(f.wires[i], hole, why, &edges)) return false;
        mf.Add(hole);
    }
    if (!mf.IsDone()) {
        why = "face construction failed";
        return false;
    }
    face = mf.Face();
    return true;
}

// An edge's curve between its ends as segments (lines, Béziers, conics),
// in the direction it runs; false when it is a curve of another kind.
static bool edge_segments(const TopoDS_Edge &e, std::vector<os_segment> &out) {
    double f = 0, l = 0;
    Handle(Geom_Curve) c = BRep_Tool::Curve(e, f, l);
    if (c.IsNull()) return false;
    while (c->IsKind(STANDARD_TYPE(Geom_TrimmedCurve))) c = Handle(Geom_TrimmedCurve)::DownCast(c)->BasisCurve();
    const bool rev = e.Orientation() == TopAbs_REVERSED;
    std::vector<os_segment> mine;
    if (c->IsKind(STANDARD_TYPE(Geom_Circle)) || c->IsKind(STANDARD_TYPE(Geom_Ellipse))) {
        const Handle(Geom_Conic) cn = Handle(Geom_Conic)::DownCast(c);
        double ra, rb;
        if (c->IsKind(STANDARD_TYPE(Geom_Circle))) {
            ra = rb = Handle(Geom_Circle)::DownCast(c)->Radius();
        } else {
            const Handle(Geom_Ellipse) el = Handle(Geom_Ellipse)::DownCast(c);
            ra = el->MajorRadius();
            rb = el->MinorRadius();
        }
        const gp_Ax2 ax = cn->Position();
        const gp_Dir xd = ax.XDirection(), yd = ax.YDirection();
        os_segment s{};
        s.kind = OS_ARC;
        s.arc[0] = ax.Location().X();
        s.arc[1] = ax.Location().Y();
        s.arc[2] = xd.X() * ra; s.arc[3] = xd.Y() * ra;
        s.arc[4] = yd.X() * rb; s.arc[5] = yd.Y() * rb;
        const gp_Pnt a = c->Value(f), b = c->Value(l);
        if (rev) {
            s.arc[6] = l; s.arc[7] = f - l;
            s.pts[0] = b.X(); s.pts[1] = b.Y(); s.pts[2] = a.X(); s.pts[3] = a.Y();
        } else {
            s.arc[6] = f; s.arc[7] = l - f;
            s.pts[0] = a.X(); s.pts[1] = a.Y(); s.pts[2] = b.X(); s.pts[3] = b.Y();
        }
        out.push_back(s);
        return true;
    }
    if (c->IsKind(STANDARD_TYPE(Geom_Line))) {
        gp_Pnt a = c->Value(f), b = c->Value(l);
        os_segment s{};
        s.kind = OS_LINE;
        s.pts[0] = a.X(); s.pts[1] = a.Y(); s.pts[2] = b.X(); s.pts[3] = b.Y();
        mine.push_back(s);
    } else {
        Handle(Geom_BSplineCurve) bs;
        if (c->IsKind(STANDARD_TYPE(Geom_BezierCurve))) {
            Handle(Geom_BezierCurve) bz = Handle(Geom_BezierCurve)::DownCast(c->Copy());
            bz->Segment(f, l);
            bs = GeomConvert::CurveToBSplineCurve(bz);
        } else if (c->IsKind(STANDARD_TYPE(Geom_BSplineCurve))) {
            bs = Handle(Geom_BSplineCurve)::DownCast(c->Copy());
            bs->Segment(f, l);
        } else {
            return false;
        }
        GeomConvert_BSplineCurveToBezierCurve conv(bs);
        for (int i = 1; i <= conv.NbArcs(); ++i) {
            Handle(Geom_BezierCurve) arc = conv.Arc(i);
            const int n = arc->NbPoles();
            os_segment s{};
            if (n == 2) s.kind = OS_LINE;
            else if (n == 3) s.kind = arc->IsRational() ? OS_CONIC : OS_QUAD;
            else if (n == 4 && !arc->IsRational()) s.kind = OS_CUBIC;
            else return false;
            for (int k = 1; k <= n; ++k) {
                s.pts[2 * (k - 1)] = arc->Pole(k).X();
                s.pts[2 * (k - 1) + 1] = arc->Pole(k).Y();
            }
            if (s.kind == OS_CONIC) s.w = arc->Weight(2) / std::sqrt(arc->Weight(1) * arc->Weight(3));
            mine.push_back(s);
        }
    }
    if (rev) {
        for (size_t i = mine.size(); i-- > 0;) {
            os_segment s = mine[i];
            const int n = s.kind == OS_LINE ? 2 : s.kind == OS_CUBIC ? 4 : 3;
            os_segment r = s;
            for (int k = 0; k < n; ++k) {
                r.pts[2 * k] = s.pts[2 * (n - 1 - k)];
                r.pts[2 * k + 1] = s.pts[2 * (n - 1 - k) + 1];
            }
            out.push_back(r);
        }
    } else {
        out.insert(out.end(), mine.begin(), mine.end());
    }
    return true;
}

template <class T> static T *copy_out(const std::vector<T> &v) {
    T *p = static_cast<T *>(std::malloc(sizeof(T) * (v.empty() ? 1 : v.size())));
    if (!v.empty()) std::memcpy(p, v.data(), sizeof(T) * v.size());
    return p;
}

// An edge as segments, any curve: those edge_segments does not take (a
// B-spline of high degree, an offset curve) approximated by cubics first.
static bool edge_segments_any(const TopoDS_Edge &e, std::vector<os_segment> &out) {
    if (edge_segments(e, out)) return true;
    double f = 0, l = 0;
    Handle(Geom_Curve) c = BRep_Tool::Curve(e, f, l);
    if (c.IsNull()) return false;
    Handle(Geom_TrimmedCurve) tc = new Geom_TrimmedCurve(c, f, l);
    GeomConvert_ApproxCurve ap(tc, 1e-4, GeomAbs_C1, 200, 3);
    if (!ap.HasResult()) return false;
    TopoDS_Edge ae = BRepBuilderAPI_MakeEdge(ap.Curve());
    ae.Orientation(e.Orientation());
    return edge_segments(ae, out);
}

// A shape's faces (in the z = 0 plane) as os_faces2d: outer wire first,
// then holes, each edge's source from `src` (by its forward edge) or -1.
static bool faces_out(const TopoDS_Shape &shape, const TopTools_DataMapOfShapeInteger *src, os_faces2d *out, std::string &why) {
        std::vector<os_segment> segs;
        std::vector<long> srcs;
        std::vector<size_t> wire_first, face_first;
        for (TopExp_Explorer fx(shape, TopAbs_FACE); fx.More(); fx.Next()) {
            const TopoDS_Face face = TopoDS::Face(fx.Current());
            face_first.push_back(wire_first.size());
            const TopoDS_Wire outer = BRepTools::OuterWire(face);
            std::vector<TopoDS_Wire> wires{outer};
            for (TopExp_Explorer wx(face, TopAbs_WIRE); wx.More(); wx.Next())
                if (!wx.Current().IsSame(outer)) wires.push_back(TopoDS::Wire(wx.Current()));
            for (const TopoDS_Wire &w : wires) {
                wire_first.push_back(segs.size());
                for (BRepTools_WireExplorer ex(w, face); ex.More(); ex.Next()) {
                    TopoDS_Edge e = ex.Current();
                    if (BRep_Tool::Degenerated(e)) continue;
                    const size_t before = segs.size();
                    if (!edge_segments_any(e, segs)) { why = "a result edge is a curve of a kind 2D faces do not hold"; return false; }
                    const TopoDS_Shape key = e.Oriented(TopAbs_FORWARD);
                    const long s = (src && src->IsBound(key)) ? (long)src->Find(key) : -1L;
                    for (size_t k = before; k < segs.size(); ++k) srcs.push_back(s);
                }
            }
        }
        out->segs = copy_out(segs);
        out->src = copy_out(srcs);
        out->n_segs = segs.size();
        out->wire_first = copy_out(wire_first);
        out->n_wires = wire_first.size();
        out->face_first = copy_out(face_first);
        out->n_faces = face_first.size();
    return true;
}

static gp_Ax3 plane_axes(const os_plane &p) {
    return gp_Ax3(gp_Pnt(p.o[0], p.o[1], p.o[2]), gp_Dir(p.n[0], p.n[1], p.n[2]), gp_Dir(p.x[0], p.x[1], p.x[2]));
}

extern "C" int os_solid_section(const os_solid *s, const os_plane *plane, os_faces2d *out) {
    return guarded([&]() -> int {
        silence_occt();
        *out = os_faces2d{};
        const gp_Ax3 ax = plane_axes(*plane);
        // A face on the plane wider than the solid, its common with it.
        Bnd_Box bb;
        BRepBndLib::Add(s->shape, bb);
        if (bb.IsVoid()) return fail("the solid is empty");
        const double r = std::sqrt(bb.SquareExtent()) + 1;
        const gp_Pln pln(ax);
        const TopoDS_Face big = BRepBuilderAPI_MakeFace(pln, -r * 2, r * 2, -r * 2, r * 2).Face();
        // Centred on the solid's projection: the face's own origin is the
        // plane's, which may lie far off.
        double x0, y0, z0, x1, y1, z1;
        bb.Get(x0, y0, z0, x1, y1, z1);
        gp_Pnt mid((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2);
        gp_Trsf toLocal;
        toLocal.SetTransformation(ax);
        const gp_Pnt ml = mid.Transformed(toLocal);
        gp_Trsf shift;
        shift.SetTranslation(gp_Vec(ax.XDirection()) * ml.X() + gp_Vec(ax.YDirection()) * ml.Y());
        const TopoDS_Shape face = BRepBuilderAPI_Transform(big, shift, true).Shape();
        BRepAlgoAPI_Common common(s->shape, face);
        if (!common.IsDone() || common.HasErrors()) return fail("section failed");
        TopoDS_Shape cut = common.Shape();
        ShapeUpgrade_UnifySameDomain usd(cut, true, true, false);
        usd.Build();
        cut = usd.Shape();
        // Into the plane's own coordinates: z = 0.
        const TopoDS_Shape local = BRepBuilderAPI_Transform(cut, toLocal, true).Shape();
        std::string why;
        if (!faces_out(local, nullptr, out, why)) return fail(why);
        return OS_OK;
    });
}

extern "C" int os_solid_cut_faces(const os_solid *s, const os_plane *plane, const os_face2d *faces, size_t n, double d0, double d1, os_solid **out) {
    return guarded([&]() -> int {
        silence_occt();
        if (n == 0) return fail("no faces");
        if (!(d1 > d0)) return fail("d1 must be beyond d0");
        const gp_Ax3 ax = plane_axes(*plane);
        // Through all: as far as the solid reaches either way.
        Bnd_Box bb;
        BRepBndLib::Add(s->shape, bb);
        const double reach = bb.IsVoid() ? 1 : std::sqrt(bb.SquareExtent()) + std::sqrt(plane->o[0] * plane->o[0] + plane->o[1] * plane->o[1] + plane->o[2] * plane->o[2]) + 1;
        const double a = std::isfinite(d0) ? d0 : -reach;
        const double b = std::isfinite(d1) ? d1 : reach;
        // From the plane's own coordinates into space.
        gp_Trsf place;
        place.SetTransformation(ax);
        place.Invert();
        const gp_Vec nrm(ax.Direction());
        BRep_Builder bld;
        TopoDS_Compound tools;
        bld.MakeCompound(tools);
        std::vector<TopoDS_Edge> edges;
        for (size_t i = 0; i < n; ++i) {
            std::string why;
            TopoDS_Face f;
            if (!make_face2d(faces[i], edges, f, why)) return fail("face " + std::to_string(i) + ": " + why);
            gp_Trsf t = place;
            gp_Trsf off;
            off.SetTranslation(nrm * a);
            t = off * t;
            const TopoDS_Shape fp = BRepBuilderAPI_Transform(f, t, true).Shape();
            BRepPrimAPI_MakePrism prism(fp, nrm * (b - a));
            if (!prism.IsDone()) return fail("sweeping face " + std::to_string(i) + " failed");
            bld.Add(tools, prism.Shape());
        }
        BRepAlgoAPI_Cut op(s->shape, tools);
        if (!op.IsDone() || op.HasErrors()) return fail("cut failed");
        *out = new os_solid{op.Shape()};
        return OS_OK;
    });
}

namespace {
struct Piece {
    size_t solid;
    TopoDS_Shape shape;
    double dist;
};

TopoDS_Shape boolean_or(int op, const TopoDS_Shape &a, const TopoDS_Shape &b, bool &ok) {
    ok = false;
    if (op == 0) {
        BRepAlgoAPI_Cut c(a, b);
        if (!c.IsDone() || c.HasErrors()) return a;
        ok = true;
        return c.Shape();
    } else if (op == 1) {
        BRepAlgoAPI_Common c(a, b);
        if (!c.IsDone() || c.HasErrors()) return TopoDS_Shape();
        ok = true;
        return c.Shape();
    }
    BRepAlgoAPI_Fuse c(a, b);
    if (!c.IsDone() || c.HasErrors()) return a;
    ok = true;
    return c.Shape();
}

bool has_solid(const TopoDS_Shape &s) {
    if (s.IsNull()) return false;
    TopExp_Explorer x(s, TopAbs_SOLID);
    return x.More();
}

void add_kept(TopoDS_Shape &into, const TopoDS_Shape &s) {
    if (!has_solid(s)) return;
    BRep_Builder b;
    if (into.IsNull()) {
        TopoDS_Compound c;
        b.MakeCompound(c);
        into = c;
    }
    for (TopExp_Explorer x(s, TopAbs_SOLID); x.More(); x.Next()) b.Add(into, x.Current());
}
} // namespace

extern "C" int os_solids_project(os_solid *const *solids, const int *chosen, size_t n, const os_plane *plane, const os_face2d *faces, size_t nf, const os_project *how, os_solid **out, os_solid **kept) {
    return guarded([&]() -> int {
        silence_occt();
        if (n == 0 || nf == 0) return fail("nothing to project");
        const gp_Ax3 ax = plane_axes(*plane);
        Bnd_Box bb;
        for (size_t i = 0; i < n; ++i) BRepBndLib::Add(solids[i]->shape, bb);
        if (bb.IsVoid()) return fail("the solids are empty");
        const double reach = std::sqrt(bb.SquareExtent()) + std::sqrt(plane->o[0] * plane->o[0] + plane->o[1] * plane->o[1] + plane->o[2] * plane->o[2]) + 1;
        gp_Trsf place;
        place.SetTransformation(ax);
        place.Invert();
        const gp_Vec nrm(ax.Direction());
        const gp_Vec travel = -nrm;
        std::vector<TopoDS_Shape> cur(n), keep(n);
        for (size_t i = 0; i < n; ++i) cur[i] = solids[i]->shape;
        std::vector<TopoDS_Edge> edges;
        for (size_t fi = 0; fi < nf; ++fi) {
            std::string why;
            TopoDS_Face f2;
            if (!make_face2d(faces[fi], edges, f2, why)) return fail("face " + std::to_string(fi) + ": " + why);
            const TopoDS_Shape face = BRepBuilderAPI_Transform(f2, place, true).Shape();
            BRepPrimAPI_MakePrism mk(face, travel * reach);
            if (!mk.IsDone()) return fail("sweeping face " + std::to_string(fi) + " failed");
            const TopoDS_Shape prism = mk.Shape();
            // Where it meets each solid: the common's connected pieces,
            // each with its distance from the face.
            std::vector<Piece> pieces;
            for (size_t i = 0; i < n; ++i) {
                bool ok;
                const TopoDS_Shape c = boolean_or(1, cur[i], prism, ok);
                if (!ok) continue;
                for (TopExp_Explorer x(c, TopAbs_SOLID); x.More(); x.Next()) {
                    BRepExtrema_DistShapeShape d(face, x.Current());
                    if (!d.IsDone()) continue;
                    pieces.push_back({i, x.Current(), d.Value()});
                }
            }
            if (pieces.empty()) continue;
            size_t first = 0;
            for (size_t k = 1; k < pieces.size(); ++k)
                if (pieces[k].dist < pieces[first].dist) first = k;
            const Piece &p0 = pieces[first];
            bool ok;
            switch (how->mode) {
            case OS_PROJECT_SINGLE_WALL: {
                cur[p0.solid] = boolean_or(0, cur[p0.solid], p0.shape, ok);
                add_kept(keep[p0.solid], p0.shape);
                break;
            }
            case OS_PROJECT_FIRST_HIT: {
                if (!std::isfinite(how->depth)) {
                    cur[p0.solid] = boolean_or(0, cur[p0.solid], p0.shape, ok);
                    add_kept(keep[p0.solid], p0.shape);
                    break;
                }
                if (!(how->depth > 0)) return fail("a pocket needs a depth");
                // The face moved to the contact, swept `depth` on.
                gp_Trsf off;
                off.SetTranslation(travel * p0.dist);
                const TopoDS_Shape at = BRepBuilderAPI_Transform(face, off, true).Shape();
                BRepPrimAPI_MakePrism slab(at, travel * how->depth);
                if (!slab.IsDone()) return fail("sweeping the pocket failed");
                for (size_t i = 0; i < n; ++i) {
                    const TopoDS_Shape gone = boolean_or(1, cur[i], slab.Shape(), ok);
                    if (!ok || !has_solid(gone)) continue;
                    add_kept(keep[i], gone);
                    cur[i] = boolean_or(0, cur[i], slab.Shape(), ok);
                }
                break;
            }
            case OS_PROJECT_THROUGH: {
                // On until a solid not chosen stops it.
                double stop = reach;
                for (const Piece &p : pieces)
                    if (chosen && !chosen[p.solid] && p.dist < stop) stop = p.dist;
                if (!(stop > 1e-9)) break;
                BRepPrimAPI_MakePrism tool(face, travel * stop);
                if (!tool.IsDone()) return fail("sweeping the cut failed");
                for (size_t i = 0; i < n; ++i) {
                    if (chosen && !chosen[i]) continue;
                    const TopoDS_Shape gone = boolean_or(1, cur[i], tool.Shape(), ok);
                    if (!ok || !has_solid(gone)) continue;
                    add_kept(keep[i], gone);
                    cur[i] = boolean_or(0, cur[i], tool.Shape(), ok);
                }
                break;
            }
            case OS_PROJECT_FOLLOW: {
                if (!(how->depth > 0) || !std::isfinite(how->depth)) return fail("following the surface needs a depth");
                // The contact patch: the first piece's faces on the solid's
                // own surface (not on the sweep's sides) that face the sketch.
                BRepClass3d_SolidClassifier onPrism(prism);
                BRep_Builder b;
                TopoDS_Compound patch;
                b.MakeCompound(patch);
                int nfaces = 0;
                for (TopExp_Explorer x(p0.shape, TopAbs_FACE); x.More(); x.Next()) {
                    const TopoDS_Face pf = TopoDS::Face(x.Current());
                    BRepGProp_Face gf(pf);
                    double u0, u1, v0, v1;
                    gf.Bounds(u0, u1, v0, v1);
                    gp_Pnt pt;
                    gp_Vec nv;
                    gf.Normal((u0 + u1) / 2, (v0 + v1) / 2, pt, nv);
                    // A point inside the face (the middle of its parameter
                    // range may fall in a hole): its area's centre, onto it.
                    GProp_GProps gp;
                    BRepGProp::SurfaceProperties(pf, gp);
                    onPrism.Perform(gp.CentreOfMass(), 1e-6);
                    if (onPrism.State() == TopAbs_ON) {
                        // On the sweep's side walls unless it faces along it.
                        if (nv.Magnitude() > 0 && std::abs(nv.Normalized().Dot(nrm)) < 1e-6) continue;
                    }
                    if (nv.Magnitude() == 0 || nv.Normalized().Dot(nrm) <= 1e-6) continue;
                    b.Add(patch, pf);
                    ++nfaces;
                }
                if (nfaces == 0) break;
                BRepBuilderAPI_Sewing sew(1e-6);
                sew.Add(patch);
                sew.Perform();
                const TopoDS_Shape shell = sew.SewedShape();
                BRepOffsetAPI_MakeThickSolid thick;
                thick.MakeThickSolidBySimple(shell, how->raise ? how->depth : -how->depth);
                if (!thick.IsDone()) return fail("thickening the contact patch failed");
                TopoDS_Shape tool = thick.Shape();
                // Thickened outward it comes inside out: turned right.
                GProp_GProps vp;
                BRepGProp::VolumeProperties(tool, vp);
                if (vp.Mass() < 0) tool.Reverse();
                add_kept(keep[p0.solid], tool);
                cur[p0.solid] = boolean_or(how->raise ? 2 : 0, cur[p0.solid], tool, ok);
                if (!ok) return fail("applying the patch failed");
                break;
            }
            default:
                return fail("no such projection mode");
            }
        }
        for (size_t i = 0; i < n; ++i) {
            out[i] = new os_solid{cur[i]};
            if (kept) kept[i] = keep[i].IsNull() ? nullptr : new os_solid{keep[i]};
        }
        return OS_OK;
    });
}

extern "C" int os_faces2d_boolean(int op, const os_face2d *x, size_t nx, const os_face2d *y, size_t ny, os_faces2d *out) {
    return guarded([&]() -> int {
        silence_occt();
        *out = os_faces2d{};
        std::vector<TopoDS_Edge> inputs;
        BRep_Builder bb;
        TopoDS_Compound cx, cy;
        bb.MakeCompound(cx);
        bb.MakeCompound(cy);
        for (int side = 0; side < 2; ++side) {
            const os_face2d *fs = side == 0 ? x : y;
            const size_t n = side == 0 ? nx : ny;
            for (size_t i = 0; i < n; ++i) {
                std::string why;
                TopoDS_Face face;
                if (!make_face2d(fs[i], inputs, face, why)) return fail(std::string(side == 0 ? "x" : "y") + " face " + std::to_string(i) + ": " + why);
                bb.Add(side == 0 ? cx : cy, face);
            }
        }
        Handle(BRepTools_History) hist;
        TopoDS_Shape shape;
        auto runOp = [&](auto &&alg) -> bool {
            if (!alg.IsDone()) return false;
            shape = alg.Shape();
            hist = new BRepTools_History(*alg.History());
            return true;
        };
        bool ok = false;
        if (op == OS_FUSE) ok = runOp(BRepAlgoAPI_Fuse(cx, cy));
        else if (op == OS_CUT) ok = runOp(BRepAlgoAPI_Cut(cx, cy));
        else if (op == OS_COMMON) ok = runOp(BRepAlgoAPI_Common(cx, cy));
        else return fail("unknown operation");
        if (!ok) return fail("boolean operation failed");
        // Faces split by the operation merged again; edges left as they are.
        ShapeUpgrade_UnifySameDomain usd(shape, false, true, false);
        usd.Build();
        shape = usd.Shape();
        hist->Merge(usd.History());

        // Each result edge's source: an input edge it was modified from, or
        // the input edge itself where it came through untouched.
        TopTools_DataMapOfShapeInteger src;
        for (size_t i = 0; i < inputs.size(); ++i) {
            const TopoDS_Edge &e = inputs[i];
            if (hist->IsRemoved(e)) continue;
            const TopTools_ListOfShape &mods = hist->Modified(e);
            if (mods.IsEmpty()) {
                src.Bind(e.Oriented(TopAbs_FORWARD), (int)i);
                continue;
            }
            for (TopTools_ListOfShape::Iterator it(mods); it.More(); it.Next()) src.Bind(it.Value().Oriented(TopAbs_FORWARD), (int)i);
        }

        std::string why;
        if (!faces_out(shape, &src, out, why)) return fail(why);
        return OS_OK;
    });
}

extern "C" void os_faces2d_free(os_faces2d *r) {
    if (!r) return;
    std::free(r->segs);
    std::free(r->src);
    std::free(r->wire_first);
    std::free(r->face_first);
    *r = os_faces2d{};
}

// Sweeps --------------------------------------------------------------------

// The profile (mirrored, in the XY plane, u along x) swept along any spine
// by OCCT's general pipe (BRepOffsetAPI_MakePipeShell, TKOffset): set square
// to the spine at its start, and carried with a fixed binormal (z), so it
// stays upright. Each of the face's wires is swept as a solid of its own,
// the holes' cut from the outer's.
// The way segment s runs at its start.
static gp_Vec start_dir(const os_segment &s) {
    if (s.kind == OS_ARC) {
        const double t = s.arc[6], k = s.arc[7] > 0 ? 1.0 : -1.0;
        return gp_Vec(k * (-s.arc[2] * std::sin(t) + s.arc[4] * std::cos(t)), k * (-s.arc[3] * std::sin(t) + s.arc[5] * std::cos(t)), 0);
    }
    const int npts = s.kind == OS_LINE ? 2 : s.kind == OS_CUBIC ? 4 : 3;
    gp_Vec t;
    for (int k = 1; k < npts; ++k) {
        t = gp_Vec(s.pts[2 * k] - s.pts[0], s.pts[2 * k + 1] - s.pts[1], 0);
        if (t.Magnitude() > Precision::Confusion()) break;
    }
    return t;
}

static bool arc_is_circle(const os_segment &s) {
    const double lu = std::hypot(s.arc[2], s.arc[3]), lv = std::hypot(s.arc[4], s.arc[5]);
    const double dot = s.arc[2] * s.arc[4] + s.arc[3] * s.arc[5];
    return std::abs(lu - lv) <= 1e-12 * std::max(1.0, lu) && std::abs(dot) <= 1e-12 * std::max(1.0, lu * lv);
}

static int sweep_pipe(const TopoDS_Shape &mirrored, const os_contour &spine, os_solid **out) {
    TopoDS_Wire path;
    std::string why;
    if (!make_wire(spine, path, why, nullptr, true)) return fail("spine: " + why);
    // Its start and the way it runs there: its first control point that
    // differs from the start.
    const os_segment &s0 = spine.segs[0];
    const gp_Pnt p0(s0.pts[0], s0.pts[1], 0);
    const gp_Vec t = start_dir(s0);
    if (t.Magnitude() < Precision::Confusion()) return fail("spine segment 0: zero length");
    const gp_Dir td(t);
    const gp_Dir left(-td.Y(), td.X(), 0);
    gp_Trsf place;
    place.SetTransformation(gp_Ax3(p0, td, left), gp_Ax3(gp::XOY()));
    const TopoDS_Face prof = TopoDS::Face(BRepBuilderAPI_Transform(mirrored, place, true).Shape());
    const TopoDS_Wire outer = BRepTools::OuterWire(prof);

    auto pipe = [&](const TopoDS_Wire &w, TopoDS_Shape &solid) -> bool {
        BRepOffsetAPI_MakePipeShell ps(path);
        ps.SetMode(gp_Dir(0, 0, 1));
        ps.Add(w, false, false);
        ps.Build();
        if (!ps.IsDone()) return false;
        if (!ps.MakeSolid()) return false;
        solid = ps.Shape();
        return true;
    };
    TopoDS_Shape shape;
    if (!pipe(outer, shape)) return fail("the general pipe failed along this spine");
    for (TopExp_Explorer wx(prof, TopAbs_WIRE); wx.More(); wx.Next()) {
        if (wx.Current().IsSame(outer)) continue;
        TopoDS_Shape hole;
        if (!pipe(TopoDS::Wire(wx.Current()), hole)) return fail("the general pipe failed for a hole");
        BRepAlgoAPI_Cut cut(shape, hole);
        if (!cut.IsDone()) return fail("cutting a hole's sweep failed");
        shape = cut.Shape();
    }
    *out = new os_solid{shape};
    return OS_OK;
}

extern "C" int os_solid_sweep(const os_face2d *profile, const os_contour *spine, os_solid **out) {
    return guarded([&]() -> int {
        silence_occt();
        if (spine->count == 0) return fail("empty spine");
        std::vector<TopoDS_Edge> unused;
        TopoDS_Face face;
        std::string why;
        if (!make_face2d(*profile, unused, face, why)) return fail("profile: " + why);
        // u to the right of travel: the profile mirrored across its v axis,
        // then set in the plane through the start, x along the left normal.
        gp_Trsf mirror;
        mirror.SetMirror(gp_Ax2(gp::Origin(), gp::DX()));
        const TopoDS_Shape mirrored = BRepBuilderAPI_Transform(face, mirror, true).Shape();

        // Lines and circular arcs: prisms and revolutions, exact. Any other
        // spine (Beziers, elliptical arcs): OCCT's general pipe.
        bool exact = true;
        for (size_t i = 0; i < spine->count && exact; ++i) {
            const os_segment &sg = spine->segs[i];
            if (sg.kind == OS_LINE) continue;
            if (sg.kind == OS_ARC) { if (!arc_is_circle(sg)) exact = false; continue; }
            if (sg.kind != OS_CONIC || !(sg.w > 0 && sg.w < 1)) { exact = false; continue; }
            const double la = std::hypot(sg.pts[2] - sg.pts[0], sg.pts[3] - sg.pts[1]);
            const double lb = std::hypot(sg.pts[4] - sg.pts[2], sg.pts[5] - sg.pts[3]);
            if (std::abs(la - lb) > 1e-9 * std::max(1.0, la)) exact = false;
        }
        if (!exact) return sweep_pipe(mirrored, *spine, out);

        TopTools_ListOfShape pieces;
        for (size_t i = 0; i < spine->count; ++i) {
            const os_segment &sg = spine->segs[i];
            const gp_Pnt p0(sg.pts[0], sg.pts[1], 0);
            // Its direction at the start: to its end, or an arc's control point
            // (a whole arc's tangent).
            const gp_Vec t = start_dir(sg);
            if (t.Magnitude() < Precision::Confusion()) return fail("spine segment " + std::to_string(i) + ": zero length");
            const gp_Dir td(t);
            const gp_Dir left(-td.Y(), td.X(), 0);
            gp_Trsf place;
            place.SetTransformation(gp_Ax3(p0, td, left), gp_Ax3(gp::XOY()));
            const TopoDS_Shape prof = BRepBuilderAPI_Transform(mirrored, place, true).Shape();
            if (sg.kind == OS_LINE) {
                BRepPrimAPI_MakePrism prism(prof, gp_Vec(sg.pts[2] - sg.pts[0], sg.pts[3] - sg.pts[1], 0));
                if (!prism.IsDone()) return fail("spine segment " + std::to_string(i) + ": prism failed");
                pieces.Append(prism.Shape());
                continue;
            }
            if (sg.kind == OS_ARC) {
                // A whole circular arc: about its centre, through its sweep, the
                // way it turns (its sweep's sign, against u × v's).
                const double cross = sg.arc[2] * sg.arc[5] - sg.arc[3] * sg.arc[4];
                const double side = (cross > 0) == (sg.arc[7] > 0) ? 1.0 : -1.0;
                BRepPrimAPI_MakeRevol rev(prof, gp_Ax1(gp_Pnt(sg.arc[0], sg.arc[1], 0), gp_Dir(0, 0, side)), std::abs(sg.arc[7]));
                if (!rev.IsDone()) return fail("spine segment " + std::to_string(i) + ": revolution failed");
                pieces.Append(rev.Shape());
                continue;
            }
            // A circular arc: its centre where the normals at its ends meet,
            // its turn twice the angle whose cosine is its weight.
            const gp_Pnt2d a(sg.pts[0], sg.pts[1]), k(sg.pts[2], sg.pts[3]), b(sg.pts[4], sg.pts[5]);
            const double la = a.Distance(k), lb = b.Distance(k);
            if (!(sg.w > 0 && sg.w < 1) || std::abs(la - lb) > 1e-9 * std::max(1.0, la)) return fail("spine segment " + std::to_string(i) + ": not a circular arc");
            const double half = std::acos(sg.w);
            const double r = la / std::tan(half);
            const gp_Vec2d ta(a, k);
            const double cross = gp_Vec2d(a, k).Crossed(gp_Vec2d(k, b));
            const double side = cross > 0 ? 1.0 : -1.0; // left turn: centre on the left
            const gp_Vec2d n = gp_Vec2d(-ta.Y(), ta.X()).Normalized() * (side * r);
            const gp_Pnt centre(a.X() + n.X(), a.Y() + n.Y(), 0);
            BRepPrimAPI_MakeRevol rev(prof, gp_Ax1(centre, gp_Dir(0, 0, side)), 2 * half);
            if (!rev.IsDone()) return fail("spine segment " + std::to_string(i) + ": revolution failed");
            pieces.Append(rev.Shape());
        }
        TopoDS_Shape shape;
        if (pieces.Extent() == 1) {
            shape = pieces.First();
        } else {
            TopTools_ListOfShape args, tools;
            args.Append(pieces.First());
            bool first = true;
            for (TopTools_ListOfShape::Iterator it(pieces); it.More(); it.Next()) {
                if (first) { first = false; continue; }
                tools.Append(it.Value());
            }
            BRepAlgoAPI_Fuse fuse;
            fuse.SetArguments(args);
            fuse.SetTools(tools);
            fuse.Build();
            if (!fuse.IsDone()) return fail("joining the swept pieces failed");
            shape = fuse.Shape();
        }
        ShapeUpgrade_UnifySameDomain usd(shape, true, true, false);
        usd.Build();
        *out = new os_solid{usd.Shape()};
        return OS_OK;
    });
}

extern "C" int os_solid_translate(const os_solid *s, double dx, double dy, double dz, os_solid **out) {
    return guarded([&]() -> int {
        gp_Trsf t;
        t.SetTranslation(gp_Vec(dx, dy, dz));
        *out = new os_solid{BRepBuilderAPI_Transform(s->shape, t, true).Shape()};
        return OS_OK;
    });
}

// Fillets and chamfers ------------------------------------------------------

static void put3(double *d, const gp_Pnt &p) {
    d[0] = p.X();
    d[1] = p.Y();
    d[2] = p.Z();
}

extern "C" int os_solid_edges(const os_solid *s, os_edge_info **out, size_t *n) {
    return guarded([&]() -> int {
        TopTools_IndexedMapOfShape edges;
        TopExp::MapShapes(s->shape, TopAbs_EDGE, edges);
        std::vector<os_edge_info> v;
        for (int i = 1; i <= edges.Extent(); ++i) {
            const TopoDS_Edge e = TopoDS::Edge(edges(i));
            os_edge_info info{};
            if (BRep_Tool::Degenerated(e)) {
                info.degenerate = 1;
            } else {
                BRepAdaptor_Curve cv(e);
                const double u0 = cv.FirstParameter(), u1 = cv.LastParameter();
                put3(info.a, cv.Value(u0));
                put3(info.b, cv.Value(u1));
                put3(info.mid, cv.Value(0.5 * (u0 + u1)));
            }
            v.push_back(info);
        }
        *out = copy_out(v);
        *n = v.size();
        return OS_OK;
    });
}

extern "C" void os_mem_free(void *p) { std::free(p); }

template <class Maker> static int round_edges(const os_solid *s, const unsigned *ids, size_t n, Maker &&add, const char *what, os_solid **out) {
    TopTools_IndexedMapOfShape edges;
    TopExp::MapShapes(s->shape, TopAbs_EDGE, edges);
    if (n == 0) return fail(std::string(what) + ": no edges");
    for (size_t i = 0; i < n; ++i) {
        if (ids[i] >= (unsigned)edges.Extent()) return fail(std::string(what) + ": edge " + std::to_string(ids[i]) + " is not one of the solid's");
    }
    return add(edges);
}

extern "C" int os_solid_fillet(const os_solid *s, const unsigned *ids, size_t n, double radius, os_solid **out) {
    return guarded([&]() -> int {
        if (!(radius > 0)) return fail("fillet: the radius must be positive");
        return round_edges(s, ids, n, [&](const TopTools_IndexedMapOfShape &edges) -> int {
            BRepFilletAPI_MakeFillet mk(s->shape);
            for (size_t i = 0; i < n; ++i) mk.Add(radius, TopoDS::Edge(edges((int)ids[i] + 1)));
            mk.Build();
            if (!mk.IsDone()) return fail("fillet failed (too large a radius for its faces?)");
            *out = new os_solid{mk.Shape()};
            return OS_OK;
        }, "fillet", out);
    });
}

extern "C" int os_solid_chamfer(const os_solid *s, const unsigned *ids, size_t n, double dist, os_solid **out) {
    return guarded([&]() -> int {
        if (!(dist > 0)) return fail("chamfer: the distance must be positive");
        return round_edges(s, ids, n, [&](const TopTools_IndexedMapOfShape &edges) -> int {
            BRepFilletAPI_MakeChamfer mk(s->shape);
            for (size_t i = 0; i < n; ++i) mk.Add(dist, TopoDS::Edge(edges((int)ids[i] + 1)));
            mk.Build();
            if (!mk.IsDone()) return fail("chamfer failed (too large for its faces?)");
            *out = new os_solid{mk.Shape()};
            return OS_OK;
        }, "chamfer", out);
    });
}

// Meshes for other programs -------------------------------------------------

// Every shape in the document meshed within `deflection` mm, for a writer
// that takes triangulations.
static void mesh_doc(os_doc *doc, double deflection) {
    Handle(XCAFDoc_ShapeTool) shapes = XCAFDoc_DocumentTool::ShapeTool(doc->doc->Main());
    TDF_LabelSequence labels;
    shapes->GetFreeShapes(labels);
    for (int i = 1; i <= labels.Length(); ++i) {
        const TopoDS_Shape sh = XCAFDoc_ShapeTool::GetShape(labels(i));
        BRepMesh_IncrementalMesh mesh(sh, deflection, false, 0.5, true);
    }
}

extern "C" int os_doc_write_gltf(os_doc *doc, const char *path, double deflection, int binary) {
    return guarded([&]() -> int {
        silence_occt();
        mesh_doc(doc, deflection);
        RWGltf_CafWriter w(TCollection_AsciiString(path), binary != 0);
        // Graven: mm, z up; glTF: metres, y up.
        w.ChangeCoordinateSystemConverter().SetInputLengthUnit(0.001);
        w.ChangeCoordinateSystemConverter().SetInputCoordinateSystem(RWMesh_CoordinateSystem_Zup);
        w.SetTransformationFormat(RWGltf_WriterTrsfFormat_Compact);
        TColStd_IndexedDataMapOfStringString meta;
        meta.Add("generator", "Graven");
        if (!w.Perform(doc->doc, meta, Message_ProgressRange())) return fail("glTF write failed");
        return OS_OK;
    });
}

extern "C" int os_doc_write_obj(os_doc *doc, const char *path, double deflection) {
    return guarded([&]() -> int {
        silence_occt();
        mesh_doc(doc, deflection);
        RWObj_CafWriter w{TCollection_AsciiString(path)};
        // Kept in mm, z up, as Graven and the slicers that read OBJ have it.
        w.ChangeCoordinateSystemConverter().SetInputLengthUnit(0.001);
        w.ChangeCoordinateSystemConverter().SetOutputLengthUnit(0.001);
        TColStd_IndexedDataMapOfStringString meta;
        if (!w.Perform(doc->doc, meta, Message_ProgressRange())) return fail("OBJ write failed");
        return OS_OK;
    });
}

extern "C" int os_solid_round_plane(const os_solid *s, double z, int chamfer, double size, os_solid **out, size_t *n_rounded) {
    return guarded([&]() -> int {
        if (n_rounded) *n_rounded = 0;
        if (!(size > 0)) return fail("the size must be positive");
        // Several solids (a part's swept faces): joined, their shared
        // faces merged, so the face's edges run whole.
        TopoDS_Shape shape = s->shape;
        TopTools_ListOfShape parts;
        for (TopExp_Explorer x(shape, TopAbs_SOLID); x.More(); x.Next()) parts.Append(x.Current());
        if (parts.Extent() > 1) {
            TopTools_ListOfShape args, tools;
            bool first = true;
            for (TopTools_ListOfShape::Iterator it(parts); it.More(); it.Next()) (first ? args : tools).Append(it.Value()), first = false;
            BRepAlgoAPI_Fuse fuse;
            fuse.SetArguments(args);
            fuse.SetTools(tools);
            fuse.Build();
            if (!fuse.IsDone()) return fail("joining the part's pieces failed");
            shape = fuse.Shape();
        }
        ShapeUpgrade_UnifySameDomain usd(shape, true, true, false);
        usd.Build();
        shape = usd.Shape();
        TopTools_IndexedMapOfShape edges;
        TopExp::MapShapes(shape, TopAbs_EDGE, edges);
        std::vector<TopoDS_Edge> picked;
        const double tol = 1e-6;
        for (int i = 1; i <= edges.Extent(); ++i) {
            const TopoDS_Edge e = TopoDS::Edge(edges(i));
            if (BRep_Tool::Degenerated(e)) continue;
            BRepAdaptor_Curve cv(e);
            const double u0 = cv.FirstParameter(), u1 = cv.LastParameter();
            if (std::abs(cv.Value(u0).Z() - z) < tol && std::abs(cv.Value(u1).Z() - z) < tol && std::abs(cv.Value(0.5 * (u0 + u1)).Z() - z) < tol)
                picked.push_back(e);
        }
        if (picked.empty()) {
            *out = new os_solid{s->shape};
            return OS_OK;
        }
        auto round = [&](const std::vector<TopoDS_Edge> &es, TopoDS_Shape &made) -> bool {
            if (chamfer) {
                BRepFilletAPI_MakeChamfer mk(shape);
                for (const TopoDS_Edge &e : es) mk.Add(size, e);
                mk.Build();
                if (!mk.IsDone()) return false;
                made = mk.Shape();
            } else {
                BRepFilletAPI_MakeFillet mk(shape);
                for (const TopoDS_Edge &e : es) mk.Add(size, e);
                mk.Build();
                if (!mk.IsDone()) return false;
                made = mk.Shape();
            }
            return true;
        };
        TopoDS_Shape made;
        bool ok = false;
        try {
            ok = round(picked, made);
        } catch (const Standard_Failure &) {
        }
        if (!ok) {
            // Every edge there would not round (a recess or a hole in the
            // face shallower than the size): only the face's outline, its
            // outer wire's edges.
            std::vector<TopoDS_Edge> outer;
            for (TopExp_Explorer fx(shape, TopAbs_FACE); fx.More(); fx.Next()) {
                const TopoDS_Face f = TopoDS::Face(fx.Current());
                BRepAdaptor_Surface sf(f);
                if (sf.GetType() != GeomAbs_Plane) continue;
                const gp_Pln pl = sf.Plane();
                if (std::abs(std::abs(pl.Axis().Direction().Z()) - 1) > 1e-9 || std::abs(pl.Location().Z() - z) > tol) continue;
                for (TopExp_Explorer ex(BRepTools::OuterWire(f), TopAbs_EDGE); ex.More(); ex.Next()) outer.push_back(TopoDS::Edge(ex.Current()));
            }
            if (!outer.empty() && outer.size() < picked.size()) {
                try {
                    ok = round(outer, made);
                } catch (const Standard_Failure &) {
                }
                if (ok) picked = outer;
            }
        }
        if (!ok) return fail(chamfer ? "the chamfer failed (too large for the faces beside it?)" : "the fillet failed (too large a radius for the faces beside it?)");
        if (n_rounded) *n_rounded = picked.size();
        *out = new os_solid{made};
        return OS_OK;
    });
}
