#!/usr/bin/env python3
"""Moves top-level declarations out of a Zig file into other files, fixing
references both ways (for splitting apps/gui/main.zig).

    python3 scripts/move-decls.py apps/gui/main.zig plan.txt

plan.txt: lines `dest/path.zig: name name name ...` (paths relative to the
repository root; `#` comments). Each named top-level declaration (with the
comment block directly above it) moves, in its original order, to the end
of its destination file (made when missing).

Then every file involved is rewritten: an identifier naming a top-level
declaration that now lives in another file is qualified with that file's
alias (`app` for main.zig as the source, the file's stem otherwise), its import
added at the top, and the declaration made `pub`. Zig forbids shadowing a
top-level name, so a bare identifier that matches one is that one, except
after `.` (a field or enum literal) or before `:` (a field, a label).
Imports and plain aliases of the source (`const geom = layout.geom;`) are
copied into a destination that uses them instead of qualified.

It is a mechanical move: build afterwards; the few things it cannot see (an
enum field named like a top-level declaration) show up as compile errors.
"""
import os
import re
import sys

DECL = re.compile(r'^(pub )?((?:inline |threadlocal |extern |export |noinline )*)(fn|const|var) ([A-Za-z_]\w*)')
ALIAS = re.compile(r'^(?:pub )?const ([A-Za-z_]\w*)(?:: [^=]+)? = (@import\("([^"]+)"\)|[A-Za-z_][\w.]*)(\.[\w.]+)?;\s*$')


def tokens(src):
    """(kind, start, end) over `src`: kind 'id' for identifiers, 'other'
    for the rest; comments, strings and char literals skipped as 'skip'."""
    i, n = 0, len(src)
    out = []
    while i < n:
        c = src[i]
        if src.startswith('//', i):
            j = src.find('\n', i)
            j = n if j < 0 else j
            out.append(('skip', i, j)); i = j
        elif src.startswith('\\\\', i):
            j = src.find('\n', i)
            j = n if j < 0 else j
            out.append(('skip', i, j)); i = j
        elif c == '"':
            j = i + 1
            while j < n and src[j] != '"':
                j += 2 if src[j] == '\\' else 1
            out.append(('skip', i, j + 1)); i = j + 1
        elif c == "'":
            j = i + 1
            while j < n and src[j] != "'":
                j += 2 if src[j] == '\\' else 1
            out.append(('skip', i, j + 1)); i = j + 1
        elif c == '@' and i + 1 < n and src[i + 1] == '"':
            j = i + 2
            while j < n and src[j] != '"':
                j += 2 if src[j] == '\\' else 1
            out.append(('skip', i, j + 1)); i = j + 1
        elif c == '@':
            j = i + 1
            while j < n and (src[j].isalnum() or src[j] == '_'):
                j += 1
            out.append(('skip', i, j)); i = j
        elif c.isalpha() or c == '_':
            j = i + 1
            while j < n and (src[j].isalnum() or src[j] == '_'):
                j += 1
            out.append(('id', i, j)); i = j
        elif c.isdigit():
            j = i + 1
            while j < n and (src[j].isalnum() or src[j] in '_.' and not src.startswith('..', j)):
                j += 1
            out.append(('other', i, j)); i = j
        else:
            out.append(('other', i, i + 1)); i += 1
    return out


def refs(src):
    """The identifiers that could name a top-level declaration: (name,
    start, end)."""
    toks = tokens(src)
    res = []
    for k, (kind, a, b) in enumerate(toks):
        if kind != 'id':
            continue
        # After a dot (skipping spaces): a field or an enum literal.
        p = a - 1
        while p >= 0 and src[p] in ' \t':
            p -= 1
        if p >= 0 and src[p] == '.' and not (p >= 1 and src[p - 1] == '.'):
            continue
        # Declared here (a nested container's own `fn start`, `const x`).
        if k >= 1 and toks[k - 1][0] == 'other' and src[toks[k - 1][1]] in ' \t':
            w = k - 1
            while w >= 0 and toks[w][0] == 'other' and src[toks[w][1]] in ' \t':
                w -= 1
            kw = src[toks[w][1]:toks[w][2]] if w >= 0 and toks[w][0] == 'id' else ''
            q = b
            while q < len(src) and src[q] in ' \t':
                q += 1
            nxt = src[q] if q < len(src) else ''
            # A statement's keyword, not a pointer's `[]const T`.
            p0 = toks[w][1] - 1 if w >= 0 else -1
            while p0 >= 0 and src[p0] in ' \t':
                p0 -= 1
            starts = p0 < 0 or src[p0] in '\n{;}' or src[max(0, p0 - 2):p0 + 1] == 'pub'
            if starts and ((kw == 'fn' and nxt == '(') or (kw in ('const', 'var') and nxt in '=:')):
                continue
        # Before a colon: a field's name, a label.
        q = b
        while q < len(src) and src[q] in ' \t':
            q += 1
        if q < len(src) and src[q] == ':':
            continue
        res.append((src[a:b], a, b))
    return res


def decls(lines):
    """Top-level declarations: name -> (first line, last line + 1, decl
    line), each with its comment block above."""
    heads = []
    for i, l in enumerate(lines):
        m = DECL.match(l)
        if m or l.startswith('test ') or l.startswith('comptime {'):
            heads.append((i, m.group(4) if m else None))
    out = {}
    order = []
    for k, (i, name) in enumerate(heads):
        start = i
        while start > 0 and lines[start - 1].lstrip().startswith('//') and not lines[start - 1].startswith('//!'):
            start -= 1
        order.append((start, i, name))
    for k, (start, i, name) in enumerate(order):
        end = order[k + 1][0] if k + 1 < len(order) else len(lines)
        # Trailing blank lines stay with it.
        if name:
            out[name] = (start, end, i)
    return out


def make_pub(text, name):
    lines = text.split('\n')
    for i, l in enumerate(lines):
        m = DECL.match(l)
        if m and m.group(4) == name:
            if not m.group(1):
                lines[i] = 'pub ' + l
            return '\n'.join(lines)
    return text


def alias_of(path):
    return os.path.splitext(os.path.basename(path))[0]


def rel_import(from_file, to_file):
    r = os.path.relpath(to_file, os.path.dirname(from_file))
    return r.replace(os.sep, '/')


def main():
    src_path, plan_path = sys.argv[1], sys.argv[2]
    # `app` for main.zig (what the moved files call it), else the stem.
    src_alias = 'app' if os.path.basename(src_path) == 'main.zig' else alias_of(src_path)
    plan = []
    for line in open(plan_path):
        line = line.split('#')[0].strip()
        if not line:
            continue
        dest, names = line.split(':', 1)
        plan.append((dest.strip(), names.split()))

    src = open(src_path).read()
    lines = src.split('\n')
    table = decls(lines)
    owner = {}  # name -> file
    for n in table:
        owner[n] = src_path
    moved_text = {}
    remove = set()
    for dest, names in plan:
        chunks = []
        for n in sorted(names, key=lambda n: table[n][0] if n in table else -1):
            if n not in table:
                sys.exit(f'no top-level declaration {n} in {src_path}')
            a, b, _ = table[n]
            chunks.append('\n'.join(lines[a:b]).rstrip('\n') + '\n')
            remove.update(range(a, b))
            owner[n] = dest
        moved_text[dest] = '\n'.join(chunks)
    rest = '\n'.join(l for i, l in enumerate(lines) if i not in remove)

    # Imports and plain aliases of the source, copied where used.
    # (An alias only when it is an import, or a path from one.)
    aliases = {}
    cand = {}
    for l in rest.split('\n'):
        m = ALIAS.match(l)
        if m and m.group(1) in owner and owner[m.group(1)] == src_path:
            cand[m.group(1)] = (l, m)
    grew = True
    while grew:
        grew = False
        for name, (l, m) in cand.items():
            if name in aliases:
                continue
            root = None if m.group(3) else m.group(2).split('.')[0]
            if root is None or root in aliases or root == 'std':
                aliases[name] = l
                grew = True

    files = {src_path: rest}
    for dest, _ in plan:
        existing = open(dest).read() if os.path.exists(dest) else ''
        files[dest] = existing.rstrip('\n') + ('\n\n' if existing else '') + moved_text[dest]
    # The existing destination's own declarations count as its own.
    for dest, _ in plan:
        if os.path.exists(dest):
            for n in decls(open(dest).read().split('\n')):
                owner.setdefault(n, dest)

    pubs = {f: set() for f in files}
    imports = {f: set() for f in files}
    copies = {f: set() for f in files}
    for f, text in files.items():
        out = []
        last = 0
        for name, a, b in refs(text):
            o = owner.get(name)
            if o is None or o == f:
                continue
            if o == src_path and name in aliases and f != src_path:
                # Copied, with what it names.
                stack = [name]
                while stack:
                    x = stack.pop()
                    if x in copies[f]:
                        continue
                    copies[f].add(x)
                    for y, _, _ in refs(aliases[x].split('=', 1)[1]):
                        if y in aliases:
                            stack.append(y)
                continue
            out.append(text[last:a])
            out.append(f'{src_alias if o == src_path else alias_of(o)}.{name}')
            last = b
            pubs[o].add(name)
            imports[f].add(o)
        out.append(text[last:])
        files[f] = ''.join(out)

    for f in files:
        for n in pubs[f]:
            files[f] = make_pub(files[f], n)
    # Heads: imports for each file.
    for f in files:
        head = []
        if f != src_path:
            for x in sorted(copies[f], key=lambda x: list(aliases).index(x)):
                l = aliases[x]
                m = ALIAS.match(l)
                if m.group(3) and m.group(3).endswith('.zig'):
                    target = os.path.join(os.path.dirname(src_path), m.group(3))
                    l = l.replace(f'"{m.group(3)}"', f'"{rel_import(f, target)}"')
                head.append(l.replace('pub const', 'const'))
        for o in sorted(imports[f]):
            name = src_alias if o == src_path else alias_of(o)
            line = f'const {name} = @import("{rel_import(f, o)}");'
            if line not in files[f]:
                head.append(line)
        if not head:
            continue
        text = files[f]
        if f == src_path:
            # After the source's last import line near the top.
            tl = text.split('\n')
            at = 0
            for i, l in enumerate(tl[:200]):
                if '@import(' in l and l.startswith('const '):
                    at = i + 1
            tl[at:at] = head
            files[f] = '\n'.join(tl)
        elif not os.path.exists(f):
            files[f] = '\n'.join(head) + '\n\n' + text
        else:
            tl = text.split('\n')
            at = 0
            for i, l in enumerate(tl[:200]):
                if '@import(' in l and l.startswith('const '):
                    at = i + 1
            tl[at:at] = head
            files[f] = '\n'.join(tl)

    for f, text in files.items():
        text = tidy_header(f, text)
        os.makedirs(os.path.dirname(f) or '.', exist_ok=True)
        with open(f, 'w') as fh:
            fh.write(text.rstrip('\n') + '\n')
        print(f'{f}: {text.count(chr(10))} lines')


def tidy_header(f, text):
    """Drops a file's import of itself (its own names are unqualified) and
    repeated single-line top-level consts (an existing destination's
    imports added again)."""
    stem = os.path.splitext(os.path.basename(f))[0]
    text = re.sub(r'(?<![\w.])' + re.escape(stem) + r'\.(?=[A-Za-z_])', '', text) if stem != 'main' else text
    seen = set()
    out = []
    for l in text.split('\n'):
        m = re.match(r'(?:pub )?const (\w+) = [^\n]*;$', l)
        if m and ('@import(' in l or re.match(r'(?:pub )?const \w+ = [\w.]+;$', l)):
            if m.group(1) == stem and '@import(' in l:
                continue
            if m.group(1) in seen:
                continue
            seen.add(m.group(1))
        out.append(l)
    return '\n'.join(out)


if __name__ == '__main__':
    main()
