#version 450
// The 3D views' meshes (apps/gui/gpu.zig): each vertex placed by the
// view's matrix and shaded by how its face meets the light, as the CPU
// path shades it (0.45 + 0.55 × the light's cosine). `shade.x` 0 leaves
// the colour as it is (edge lines).
layout(location = 0) in vec3 a_pos;
layout(location = 1) in vec3 a_normal;
layout(location = 2) in vec4 a_colour;
layout(location = 0) out vec4 v_colour;
layout(set = 1, binding = 0) uniform View {
    mat4 clip;
    vec4 light;
    vec4 shade;
};
void main() {
    gl_Position = clip * vec4(a_pos, 1.0);
    float k = shade.x > 0.5 ? 0.45 + 0.55 * max(0.0, dot(normalize(a_normal), light.xyz)) : 1.0;
    v_colour = vec4(a_colour.rgb * k, a_colour.a);
}
