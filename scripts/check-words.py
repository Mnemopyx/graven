#!/usr/bin/env python3
"""Check that the interface's words and text styles go through apps/gui/words.zig.

Lists, in apps/gui: labels, buttons and checkboxes drawn by dvui with words
in them (they would stay US English); messages set on the status line, or
formatted, without the interface's language; fonts sized and text faded
where they are drawn. Exit status 1 if there are any. Run from anywhere.
"""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

# Files that may, and why.
skip = {
    "words.zig": "the way itself",
    "inspector.zig": "a developer's tool: names from the code",
}
# Lines that may, by a piece of them, and why.
allowed = {
    r"G\u{2009}R\u{2009}A\u{2009}V\u{2009}E\u{2009}N": "the product's name",
    '"Graven"': "the product's name",
    '"fx"': "a sign",
    "ribbonScale()": "sized by the ribbon's own scale",
    "withSize(if (held) 10 else 8.5)": "a key's lettering",
    ".withSize(7)": "a ruler's numbers",
}

STR = re.compile(r'"((?:[^"\\\n]|\\.)*)"')


def argument(s, i):
    """The call's arguments, from just after its opening parenthesis."""
    out, depth, start = [], 0, i
    while i < len(s):
        c = s[i]
        if c == '"':
            i = STR.match(s, i).end() if STR.match(s, i) else i + 1
            continue
        if c == "'":
            i += 4 if s[i + 1] == "\\" else 2
            while s[i - 1] != "'":
                i += 1
            continue
        if s.startswith("//", i):
            i = s.index("\n", i)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                out.append((start, i))
                return out, i
            depth -= 1
        elif c == "," and depth == 0:
            out.append((start, i))
            start = i + 1
        i += 1
    return out, i


def words(text):
    """Whether an argument holds words written there, not looked up."""
    # What is asked for in the interface's language, or by name, aside.
    while True:
        m = re.search(r"\b(?:i18n\.\w+|\w*labels\.\w+|words\.\w+|asElement|dataGet|tagGet)\(", text)
        if not m:
            break
        _, end = argument(text, m.end())
        text = text[: m.start()] + text[end + 1 :]
    # Compared with, or taken by, code.
    text = re.sub(r"(?:eql|startsWith|endsWith)\([^)]*\)", "", text)
    for m in STR.finditer(text):
        t = re.sub(r"\{[^}]*\}|\\u\{[0-9a-fA-F]+\}|\\.", "", m.group(1))
        if re.search(r"[A-Za-z]{2}", t):
            return True
    return False


def main():
    found = []
    base = os.path.join(root, "apps/gui")
    for p in sorted(glob.glob(base + "/**/*.zig", recursive=True)):
        name = os.path.relpath(p, base)
        if name in skip or name.endswith("_test.zig"):
            continue
        s = open(p, encoding="utf-8").read()

        def say(at, what):
            line = s[s.rfind("\n", 0, at) + 1 : s.find("\n", at)]
            if line.lstrip().startswith("//") or any(a in line for a in allowed):
                return
            found.append(f"apps/gui/{name}:{s.count(chr(10), 0, at) + 1}: {what}")

        for m in re.finditer(r"dvui\.(label|labelNoFmt|labelClick|button|checkbox|radio)\(", s):
            a, _ = argument(s, m.end())
            k = 2 if m.group(1) in ("checkbox", "radio") else 1
            if len(a) > k and words(s[a[k][0] : a[k][1]]):
                say(m.start(), f"dvui.{m.group(1)} with words in it: words.text, words.label, words.button or words.checkbox")
        for m in re.finditer(r"\.addText\(", s):
            a, _ = argument(s, m.end())
            if a and words(s[a[0][0] : a[0][1]]):
                say(m.start(), "text laid out with words in it: i18n.text, words.fmt")
        for m in re.finditer(r"\b(?:app\.)?tell\(", s):
            a, _ = argument(s, m.end())
            if a and re.search(r"std\.fmt\.\w+Print", s[a[0][0] : a[0][1]]):
                say(m.start(), "a message with values in it: tellFmt")
        for m in re.finditer(r"doc\.state\.status = ", s):
            end = s.index(";", m.end())
            depth_end = argument(s, m.end())[0]
            if words(s[m.end() : max(end, depth_end[0][1] if s[m.end() :].startswith("switch") else end)]):
                say(m.start(), "a message put on the status line by hand: tell or tellFmt")
        for m in re.finditer(r"Font\.theme\(\.\w+\)\.(?:larger|with\w+)\(", s):
            say(m.start(), "a text style made in place: words.font")
        for m in re.finditer(r"color\(\.window, \.text\)\.opacity\(0\.[4-9]", s):
            # (Fainter is a wash or an edge, not text.)
            say(m.start(), "text faded in place: words.ink")
    for f in found:
        print(f)
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
