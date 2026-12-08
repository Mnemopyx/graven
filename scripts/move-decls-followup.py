#!/usr/bin/env python3
"""After scripts/move-decls.py: files split off earlier still say
`app.name` for a name that has now moved on from main.zig. Rewrites those
to the new file's alias and adds its import.

    python3 scripts/move-decls-followup.py plan.txt apps/gui/view3d/*.zig apps/gui/samples.zig
"""
import os
import re
import sys

plan = {}
for line in open(sys.argv[1]):
    line = line.split('#')[0].strip()
    if line:
        dest, names = line.split(':', 1)
        for n in names.split():
            plan[n] = dest.strip()
for f in sys.argv[2:]:
    if f in plan.values():
        continue
    s = open(f).read()
    need = set()

    def sub(m):
        n = m.group(1)
        if n in plan:
            need.add(plan[n])
            return os.path.splitext(os.path.basename(plan[n]))[0] + '.' + n
        return m.group(0)
    t = re.sub(r'\bapp\.(\w+)\b', sub, s)
    if t == s:
        continue
    lines = t.split('\n')
    at = max(i for i, l in enumerate(lines[:200]) if l.startswith('const ') and '@import(' in l) + 1
    for d in sorted(need):
        alias = os.path.splitext(os.path.basename(d))[0]
        rel = os.path.relpath(d, os.path.dirname(f)).replace(os.sep, '/')
        imp = f'const {alias} = @import("{rel}");'
        if imp not in t:
            lines.insert(at, imp)
    open(f, 'w').write('\n'.join(lines))
    print(f, sorted(need))
