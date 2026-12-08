#!/usr/bin/env python3
"""After scripts/move-decls.py: builds `zig build <step>` (default
gui-build) and, while it fails only with "'x' is not marked 'pub'", marks
the nested declarations named x pub in the given files (a struct's method
called from the file it moved to), then builds again.

    python3 scripts/zig-fix-pub.py apps/gui/main.zig apps/gui/view3d/*.zig
"""
import re
import subprocess
import sys

files = [a for a in sys.argv[1:] if a.endswith('.zig')]
step = next((a[len('--step='):] for a in sys.argv[1:] if a.startswith('--step=')), 'gui-build')
for _ in range(40):
    out = subprocess.run(['zig', 'build', step], capture_output=True, text=True).stderr
    names = set(re.findall(r"error: '(\w+)' is not marked 'pub'", out))
    if not names:
        errs = [l for l in out.split('\n') if 'error:' in l]
        print('\n'.join(errs[:30]) if errs else 'builds')
        break
    for name in names:
        for f in files:
            s = open(f).read()
            # Methods only: a nested `const` may be a local in a body.
            t, n = re.subn(r'(\n[ \t]+)((?:inline )?fn ' + name + r'\b)', r'\1pub \2', s)
            if n:
                open(f, 'w').write(t)
                print(f'{f}: {name} pub ({n})')
