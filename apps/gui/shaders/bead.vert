#version 450
// What a machine program lays, drawn solid (apps/gui/gpu.zig): each move an
// instance, a flattened tube `a_size.x` wide and `a_size.y` high whose top
// runs from `a_p0` to `a_p1`, round at its sides and ends, shaded as the
// meshes are (mesh.vert). `bead.x`, `bead.y`: the move under the playhead
// and how far along it the head is; `bead.z`: the least width drawn (mm), so
// a thin one is still seen from afar. A colour of no opacity: not drawn.
//
// The corners, 15 an end (`gpu.bead_near` says how they join): the tube's
// ring (upper left, upper right, right, lower right, lower left, left), then
// round the end, at -45, 0 and 45 degrees, upper, middle and lower.
layout(location = 0) in vec3 a_p0;
layout(location = 1) in vec3 a_p1;
layout(location = 2) in vec2 a_size;
layout(location = 3) in vec4 a_colour;
layout(location = 0) out vec4 v_colour;
layout(set = 1, binding = 0) uniform View {
    mat4 clip;
    vec4 key;
    vec4 fill;
    vec4 head;
    vec4 at;
    vec4 bead;
};
void main() {
    if (a_colour.a == 0.0) {
        // Outside the clip volume.
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        v_colour = a_colour;
        return;
    }
    vec3 p1 = float(gl_InstanceIndex) == bead.x ? mix(a_p0, a_p1, bead.y) : a_p1;
    vec3 run = a_p1 - a_p0;
    float len = length(run);
    vec3 dir = len > 1e-6 ? run / len : vec3(1.0, 0.0, 0.0);
    vec3 side = vec3(-dir.y, dir.x, 0.0);
    float sl = length(side);
    side = sl > 1e-3 ? side / sl : vec3(0.0, 1.0, 0.0);
    vec3 up = cross(dir, side);
    float hw = 0.5 * max(a_size.x, bead.z);
    float hh = 0.5 * a_size.y;
    // The flat top's half width: what the round sides leave.
    float flat_w = max(0.4 * hw, hw - hh);

    int end = gl_VertexIndex / 15;
    int k = gl_VertexIndex % 15;
    // Across, along (outward) and up, each -1 to 1; `level` 1 upper, 0
    // middle, -1 lower.
    float across;
    float along = 0.0;
    float level;
    if (k < 6) {
        across = (k == 0 || k == 4 || k == 5) ? 1.0 : -1.0;
        level = (k < 2) ? 1.0 : (k == 2 || k == 5) ? 0.0 : -1.0;
    } else {
        int j = (k - 6) / 3;
        across = j == 0 ? 0.70710678 : j == 1 ? 0.0 : -0.70710678;
        along = j == 1 ? 1.0 : 0.70710678;
        level = float(1 - (k - 6) % 3);
    }
    vec3 outward = side * across + dir * along * (end == 0 ? -1.0 : 1.0);
    float r = level == 0.0 ? hw : flat_w;
    vec3 p = (end == 0 ? a_p0 : p1) + at.xyz + outward * r + up * (level * hh) - vec3(0.0, 0.0, hh);
    vec3 n = normalize(level == 0.0 ? outward : outward * 0.45 + up * level);
    gl_Position = clip * vec4(p, 1.0);
    float d = 0.30 + 0.50 * max(0.0, dot(n, key.xyz)) + 0.15 * max(0.0, dot(n, fill.xyz)) + 0.20 * max(0.0, dot(n, head.xyz));
    float sp = 0.10 * pow(max(0.0, dot(n, normalize(key.xyz + head.xyz))), 24.0);
    v_colour = vec4(clamp(a_colour.rgb * d + sp, vec3(0.0), vec3(1.0)), a_colour.a);
}
