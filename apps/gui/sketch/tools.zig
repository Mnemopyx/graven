//! The sketch editor's drawing tools, by name: shared by the editor
//! (main.zig) and its keys (keymap.zig), whose bindings name a tool as the
//! argument of `sketch.tool.*`.

pub const SkTool = enum { none, point, segment, polyline, bezier, arc_centre, arc_3pt, arc_tangent, ellipse_arc, circle, circle_2pt, circle_3pt, circle_tangent, ellipse_centre, ellipse_axis, line, ray, polar_grid, rect_array, polygon, tessellate, dial, rect_corners, rect_centre, round_rect_centre, round_rect_corners, slot, arc_slot, arc_slot_flat, fillet, chamfer };
