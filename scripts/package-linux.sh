#!/bin/sh
# Builds Graven for 64-bit Linux (glibc, baseline x86-64 CPU) and packages it:
# the editor and CLI tools, fonts/, the examples with their fonts, and notes
# (packaging/linux). Needs fonts/ (scripts/fetch-fonts.py).
#   scripts/package-linux.sh [out-dir]   -> <out-dir>/Graven-<version>-linux-x86_64-<commit>.tar.gz
set -eu
cd "$(dirname "$0")/.."
Z=${ZIG:-zig}
out=${1:-zig-out/package}
ver=$(sed -n 's/^ *\.version *= *"\([^"]*\)".*/\1/p' build.zig.zon | head -1)
rev=$(git rev-parse --short HEAD)
name="Graven-$ver-linux-x86_64-$rev"
pre=$(mktemp -d)
trap 'rm -rf "$pre"' EXIT
# An explicit target (not native) keeps the binaries to the baseline CPU. The OCCT
# archive was built against glibc 2.39 (Ubuntu 24.04), which sets the floor.
T=x86_64-linux-gnu.2.39
"$Z" build -Dtarget=$T -Doptimize=ReleaseSafe --prefix "$pre/inst"
"$Z" build gui-build fab -Dtarget=$T -Doptimize=ReleaseSafe --prefix "$pre/inst"
ls fonts/*.otf fonts/*.ttf >/dev/null 2>&1 || { echo "no fonts in fonts/: run scripts/fetch-fonts.py" >&2; exit 1; }
d="$pre/$name"
mkdir -p "$d/examples"
for f in "$pre"/inst/bin/*; do case $f in *-test) ;; *) cp "$f" "$d/" ;; esac; done
cp -r fonts "$d/fonts"
# Each example is a project folder: its project file, part and files.
for x in hp15c pc-keyboard eurorack hex-tiles; do cp -r "examples/$x" "$d/examples/"; done
cp -r examples/figures "$d/examples/"
cp packaging/linux/README.md "$d/"
mkdir -p "$out"
rm -f "$out/$name.tar.gz"
tar -C "$pre" -czf "$out/$name.tar.gz" "$name"
echo "$out/$name.tar.gz"
