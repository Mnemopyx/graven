//! Vectors in space, for all of Graven (Mnemopyx, 2026-12-26: they were
//! written out in four places): `[3]f64`s, or `[3]f32`s as meshes hold them.

const std = @import("std");

pub fn Vec3(comptime T: type) type {
    return struct {
        pub const V = [3]T;

        pub fn add(a: V, b: V) V {
            return .{ a[0] + b[0], a[1] + b[1], a[2] + b[2] };
        }
        pub fn sub(a: V, b: V) V {
            return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
        }
        pub fn dot(a: V, b: V) T {
            return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
        }
        pub fn cross(a: V, b: V) V {
            return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
        }
        pub fn len(a: V) T {
            return @sqrt(dot(a, a));
        }
        /// Of length 1; nothing stays nothing.
        pub fn unit(a: V) V {
            const l = len(a);
            return if (l > 0) .{ a[0] / l, a[1] / l, a[2] / l } else a;
        }
        /// A mesh's vertex.
        pub fn from32(p: [3]f32) V {
            return .{ p[0], p[1], p[2] };
        }
    };
}

test "a cross product is square to both, right-handed" {
    const v = Vec3(f64);
    try std.testing.expectEqual([3]f64{ 0, 0, 1 }, v.cross(.{ 1, 0, 0 }, .{ 0, 1, 0 }));
    try std.testing.expectEqual(@as(f64, 5), v.len(v.sub(.{ 4, 5, 1 }, .{ 1, 1, 1 })));
    try std.testing.expectEqual([3]f64{ 0, 0, 0 }, v.unit(.{ 0, 0, 0 }));
}
