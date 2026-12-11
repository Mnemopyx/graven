//! `zig build schema`: writes the saved model's format to
//! lib/format/native/schema.txt (see `native.schema`).

const std = @import("std");
const layout = @import("graven_layout");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try layout.native.schema(gpa, &out.writer, layout.model.Model);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = "lib/format/native/" ++ layout.native.schema_file, .data = out.written() });
}
