#!/usr/bin/env python3
"""Audit the interface for contrast people can see (docs/contrast-review.md).

    python3 scripts/contrast-audit.py                  # every scene, light and dark
    python3 scripts/contrast-audit.py --scheme dark --scene sheet
    python3 scripts/contrast-audit.py --out /tmp/audit

Runs the built GUI (zig-out/bin/graven-gui, or --gui) over a set of scenes
with GRAVEN_CONTRAST_AUDIT, which measures every element it draws against
the pixels under it. Each scene has an X server and settings of its own.
Prints what fails, once per element and pair of colours, worst first, and
marks each on a picture of the scene in --out. Exits 1 when something fails.

What fails: text under Lc 60, an icon under 45, a small mark under 30
(faint on purpose, as an unavailable command is: 30, 30, 15); an icon a
fifth of which cannot be told from its ground; an icon more than 45 %
drawn over by something else. Borders and hairlines under Lc 15 are
counted, not failed: they separate things that are told apart anyway.
Needs Xvfb, xdotool and Pillow.
"""
import argparse, concurrent.futures, json, os, queue, re, shutil, subprocess, sys, tempfile, time

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
W, H = 2880, 1920  # at 200 %, as Mnemopyx's laptop

# Name: what it opens (CLAUDE.md, "Environment switches"). Every pane is
# pinned open in all of them.
SCENES = {
    "start": {},
    "canvas": {"GRAVEN_SAMPLE": "hp15c"},
    "canvas-chosen": {"GRAVEN_SAMPLE": "array"},
    "text": {"GRAVEN_SAMPLE": "typography"},
    "sketch": {"GRAVEN_SAMPLE": "objects"},
    "constraints": {"GRAVEN_SAMPLE": "sketch"},
    "sheet": {"GRAVEN_SAMPLE": "hp15c", "GRAVEN_SHEET": "1"},
    "flow": {"GRAVEN_SAMPLE": "rulebook", "GRAVEN_FLOW": "1"},
    "plan": {"GRAVEN_SAMPLE": "hex-tiles", "GRAVEN_PLAN_VIEW": "1"},
    "depth": {"GRAVEN_SAMPLE": "eurorack", "GRAVEN_DEPTH": "1"},
    "problems": {"GRAVEN_SAMPLE": "faults"},
    "settings": {"GRAVEN_SAMPLE": "shapes", "GRAVEN_PRESS": "app.settings"},
    "fonts": {"GRAVEN_SAMPLE": "text", "GRAVEN_FONTS_WINDOW": "1"},
}
CONFIG = "".join(f'[panes.layouts.standard.{p}]\nmode = "pinned"\n\n' for p in ("browser", "properties", "expression-bar", "log"))
LOST, COVERED = 0.2, 0.45
# Looked at and accepted, with why: (kind, tag's start, text's start).
ACCEPTED = [
    ("icon", "sketch.palette.fillet", "", "its pale fill is meant to be subtle; the drawing is its ink"),
    ("text", "command-search.field", "Search commands", "a placeholder: DVUI draws it at 65 % of the ink (Lc 49; APCA asks 30)"),
    ("text", "tree.filter", "Filter", "a placeholder"),
]


def accepted(e):
    return any(e["kind"] == k and e["tag"].startswith(t) and e["text"].startswith(x) for k, t, x, _ in ACCEPTED)


def run(gui, scene, scheme, out, display):
    folder = os.path.join(out, f"{scene}-{scheme}")
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    home = tempfile.mkdtemp(prefix="graven-audit-")
    os.makedirs(os.path.join(home, "config", "graven"))
    with open(os.path.join(home, "config", "graven", "shared.toml"), "w") as f:
        f.write(CONFIG)
    env = dict(os.environ, DISPLAY=f":{display}", SDL_VIDEO_X11_SCALING_FACTOR="2", GRAVEN_SCHEME=scheme, GRAVEN_CONTRAST_AUDIT=folder, GRAVEN_PROJECTS=os.path.join(home, "projects"), **SCENES[scene])
    env.update({f"XDG_{k}_HOME": os.path.join(home, k.lower()) for k in ("CONFIG", "DATA", "STATE", "CACHE")})
    x = subprocess.Popen(["Xvfb", f":{display}", "-screen", "0", f"{W}x{H}x24", "-dpi", "192"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(1)
        with open(os.path.join(folder, "log"), "w") as log:
            p = subprocess.Popen([gui], cwd=ROOT, env=env, stdout=log, stderr=log)
            for _ in range(100):
                w = subprocess.run(["xdotool", "search", "--name", "Graven"], env=env, capture_output=True, text=True).stdout.split()
                if w or p.poll() is not None:
                    break
                time.sleep(0.2)
            if w:
                subprocess.run(["xdotool", "windowmove", w[0], "0", "0", "windowsize", w[0], str(W), str(H)], env=env, capture_output=True)
            try:
                p.wait(120)
            except subprocess.TimeoutExpired:
                p.kill()
    finally:
        x.terminate()
        x.wait()
        shutil.rmtree(home, ignore_errors=True)
    path = os.path.join(folder, "audit.json")
    return json.load(open(path)) if os.path.exists(path) else None


def reasons(e):
    if e["kind"] == "line":
        return []
    why = []
    if e["lc"] < e["needed"]:
        why.append(f"Lc {e['lc']:.0f} of {e['needed']}")
    if e["kind"] == "icon" and not e["faint"] and e["lost"] >= LOST:
        why.append(f"{e['lost']:.0%} lost in the ground")
    # (All of it: under a pane, or scrolled beneath one.)
    if e["kind"] == "icon" and COVERED <= e["covered"] < 0.85:
        why.append(f"{e['covered']:.0%} covered")
    return why


def mark(folder, fails):
    from PIL import Image, ImageDraw

    im = Image.open(os.path.join(folder, "audit.png")).convert("RGB")
    d = ImageDraw.Draw(im)
    for e in fails:
        x, y, w, h = e["rect"]
        d.rectangle([x - 3, y - 3, x + w + 2, y + h + 2], outline=(255, 0, 140), width=3)
    im.save(os.path.join(folder, "marked.png"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gui", default=os.path.join(ROOT, "zig-out", "bin", "graven-gui"))
    ap.add_argument("--out", default="/tmp/graven-contrast")
    ap.add_argument("--scene", action="append", choices=list(SCENES))
    ap.add_argument("--scheme", choices=["light", "dark"])
    ap.add_argument("--views", action="store_true", help="drawings too (a canvas, a sketch, a plan: the document's own colours)")
    ap.add_argument("--jobs", type=int, default=max(1, min(4, (os.cpu_count() or 2))))
    o = ap.parse_args()
    displays = queue.Queue()
    for k in range(o.jobs):
        displays.put(140 + k)

    def one(job):
        n = displays.get()
        try:
            return job, run(o.gui, *job, o.out, n)
        finally:
            displays.put(n)

    jobs = [(sc, sch) for sc in (o.scene or SCENES) for sch in ([o.scheme] if o.scheme else ["light", "dark"])]
    found, broken, judged, lines = {}, [], 0, 0
    with concurrent.futures.ThreadPoolExecutor(o.jobs) as pool:
        for (scene, scheme), r in pool.map(one, jobs):
            if r is None:
                broken.append(f"{scene}-{scheme}")
                continue
            fails = []
            for e in r["drawn"]:
                if e["in_view"] and not o.views:
                    continue
                judged += 1
                lines += e["kind"] == "line" and e["lc"] < e["needed"]
                why = reasons(e)
                if not why or accepted(e):
                    continue
                fails.append(e)
                # A repeated element's own number is not another failure.
                tag = re.sub(r"\d+", "#", e["tag"])
                text = "" if e["tag"] and e["kind"] != "text" else e["text"][:36]
                key = (scheme, e["kind"], tag, e["ink"], e["ground"], "" if tag else text)
                f = found.setdefault(key, {"e": e, "why": why, "scenes": set(), "n": 0, "text": text})
                f["scenes"].add(scene)
                f["n"] += 1
            mark(os.path.join(o.out, f"{scene}-{scheme}"), fails)
    for (scheme, kind, tag, ink, ground, _), f in sorted(found.items(), key=lambda kv: (kv[0][0], kv[1]["e"]["lc"] / kv[1]["e"]["needed"])):
        e = f["e"]
        print(f"{scheme:5} {kind:4} {ink} on {ground} {'faint ' if e['faint'] else ''}{', '.join(f['why'])}: {tag or '(no element)'} {f['text']!r} x{f['n']} in {','.join(sorted(f['scenes']))}")
    for b in broken:
        print(f"{b}: no audit written; see {os.path.join(o.out, b, 'log')}")
    print(f"{judged} elements in {len(jobs)} scenes: {len(found)} kinds of failure ({sum(f['n'] for f in found.values())} drawn); {lines} hairlines under Lc 15. Pictures in {o.out}")
    return 1 if found or broken else 0


if __name__ == "__main__":
    sys.exit(main())
