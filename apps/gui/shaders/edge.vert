#version 450
// The 3D views' feature edges (apps/gui/gpu.zig): each segment drawn as a
// quad `view.z` pixels either side of it, square ends, pulled towards the
// viewer by `view.w` in depth so it wins over the faces it lies on but
// stays hidden behind nearer ones.
layout(location = 0) in vec3 a_p0;
layout(location = 1) in vec3 a_p1;
layout(location = 2) in vec2 a_corner;
layout(location = 3) in vec4 a_colour;
layout(location = 0) out vec4 v_colour;
layout(set = 1, binding = 0) uniform View {
    mat4 clip;
    vec4 view;
};
void main() {
    vec4 c0 = clip * vec4(a_p0, 1.0);
    vec4 c1 = clip * vec4(a_p1, 1.0);
    vec2 px = view.xy * 0.5;
    vec2 d = (c1.xy - c0.xy) * px;
    float len = length(d);
    vec2 dir = len > 1e-6 ? d / len : vec2(1.0, 0.0);
    vec2 n = vec2(-dir.y, dir.x);
    vec4 p = mix(c0, c1, a_corner.x);
    p.xy += (n * a_corner.y + dir * (a_corner.x * 2.0 - 1.0)) * view.z / px;
    p.z -= view.w;
    gl_Position = p;
    v_colour = a_colour;
}
