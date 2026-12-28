#!/bin/sh
# The GUI's own GPU shaders (apps/gui/shaders): GLSL compiled to SPIR-V
# (Vulkan) and translated to MSL (Metal), both committed beside their
# source and embedded by apps/gui/gpu.zig. Needs glslangValidator and
# spirv-cross (Debian/Ubuntu: glslang-tools, spirv-cross).
#
# Direct3D 12 (DXIL or DXBC) is not made yet: no compiler for it runs on
# Linux here. Until it is, where SDL GPU runs on Direct3D 12 (Windows'
# usual choice) the 3D views draw on the CPU, as without SDL GPU.
set -e
cd "$(dirname "$0")/../apps/gui/shaders"
for s in mesh.vert mesh.frag edge.vert bead.vert; do
    glslangValidator -V -o "$s.spv" "$s"
    spirv-cross --msl --msl-version 20000 --output "$s.msl" "$s.spv"
done
