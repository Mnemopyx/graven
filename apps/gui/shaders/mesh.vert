#version 450
// The 3D views' meshes (apps/gui/gpu.zig): each vertex placed by the
// view's matrix and shaded by its surface normal under three lights fixed
// to the camera (key, fill, headlight) with a small highlight from the
// key, as the CPU path shades it (`shade` in main.zig). `shade.x` 0
// leaves the colour as it is (edge lines).
layout(location = 0) in vec3 a_pos;
layout(location = 1) in vec3 a_normal;
layout(location = 2) in vec4 a_colour;
layout(location = 0) out vec4 v_colour;
layout(set = 1, binding = 0) uniform View {
    mat4 clip;
    vec4 key;
    vec4 fill;
    vec4 head;
    vec4 shade;
};
void main() {
    gl_Position = clip * vec4(a_pos, 1.0);
    if (shade.x > 0.5) {
        vec3 n = normalize(a_normal);
        float d = 0.30 + 0.50 * max(0.0, dot(n, key.xyz)) + 0.15 * max(0.0, dot(n, fill.xyz)) + 0.20 * max(0.0, dot(n, head.xyz));
        vec3 h = normalize(key.xyz + head.xyz);
        float sp = 0.18 * pow(max(0.0, dot(n, h)), 40.0);
        v_colour = vec4(min(a_colour.rgb * d + vec3(sp), vec3(1.0)), a_colour.a);
    } else {
        v_colour = a_colour;
    }
}
