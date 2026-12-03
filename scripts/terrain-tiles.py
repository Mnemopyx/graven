#!/usr/bin/env python3
"""Placeholder terrain art for the hex-tiles sample (original, procedural):
six square PNGs in examples/hex-tiles/images/, made from a fixed seed so they come
out the same every time. Generic names: Forest, Field, Hills, Pasture,
Mountains, Desert.

    python3 scripts/terrain-tiles.py [size]
"""
import math, os, random, sys
from PIL import Image, ImageDraw, ImageFilter

N = int(sys.argv[1]) if len(sys.argv) > 1 else 512
OUT = os.path.join(os.path.dirname(__file__), "..", "examples", "hex-tiles", "images")


def ground(rgb, jitter, seed):
    rnd = random.Random(seed)
    im = Image.new("RGB", (N, N), rgb)
    px = im.load()
    for y in range(N):
        for x in range(N):
            d = rnd.randint(-jitter, jitter)
            r, g, b = rgb
            px[x, y] = (max(0, min(255, r + d)), max(0, min(255, g + d)), max(0, min(255, b + d)))
    return im.filter(ImageFilter.GaussianBlur(1.2))


def forest():
    im = ground((70, 112, 58), 14, 1)
    d = ImageDraw.Draw(im)
    rnd = random.Random(11)
    trees = [(rnd.uniform(0, N), rnd.uniform(0, N), rnd.uniform(0.05, 0.09) * N) for _ in range(70)]
    for x, y, s in sorted(trees, key=lambda t: t[1]):
        d.rectangle([x - s * 0.08, y, x + s * 0.08, y + s * 0.35], fill=(84, 58, 36))
        for k, shade in enumerate([(30, 78, 40), (38, 92, 46), (48, 108, 52)]):
            top = y - s * (1.1 - 0.3 * k)
            d.polygon([(x, top), (x - s * 0.55, y - s * 0.25 * k + s * 0.1), (x + s * 0.55, y - s * 0.25 * k + s * 0.1)], fill=shade)
    return im


def field():
    im = ground((214, 178, 76), 10, 2)
    d = ImageDraw.Draw(im)
    for k in range(-N, 2 * N, 22):
        d.line([(k, 0), (k + N * 0.6, N)], fill=(188, 148, 52), width=7)
        d.line([(k + 9, 0), (k + 9 + N * 0.6, N)], fill=(232, 204, 110), width=3)
    return im


def hills():
    im = ground((168, 104, 66), 12, 3)
    d = ImageDraw.Draw(im)
    rnd = random.Random(33)
    for row in range(9):
        y = row * N / 8
        c = (150 - row * 3, 88 + row * 2, 54)
        pts = [(0, N)]
        for x in range(0, N + 16, 16):
            pts.append((x, y + 18 * math.sin(x / N * math.tau * 1.5 + row * 1.7) + rnd.uniform(-3, 3)))
        pts.append((N, N))
        d.polygon(pts, fill=c)
        d.line(pts[1:-1], fill=(196, 130, 86), width=3)
    return im


def pasture():
    im = ground((132, 186, 92), 12, 4)
    d = ImageDraw.Draw(im)
    rnd = random.Random(44)
    for _ in range(40):
        x, y = rnd.uniform(0, N), rnd.uniform(0, N)
        d.ellipse([x - 9, y - 6, x + 9, y + 6], fill=(246, 244, 236))
        d.ellipse([x + 6, y - 7, x + 12, y - 1], fill=(60, 60, 60))
    for _ in range(300):
        x, y = rnd.uniform(0, N), rnd.uniform(0, N)
        d.line([(x, y), (x + rnd.uniform(-2, 2), y - 6)], fill=(96, 150, 66), width=2)
    return im


def mountains():
    im = ground((122, 126, 134), 14, 5)
    d = ImageDraw.Draw(im)
    rnd = random.Random(55)
    peaks = [(rnd.uniform(-0.1, 1.1) * N, rnd.uniform(0.2, 0.9) * N, rnd.uniform(0.18, 0.32) * N) for _ in range(14)]
    for x, y, s in sorted(peaks, key=lambda t: t[1]):
        d.polygon([(x, y - s), (x - s * 0.8, y + s * 0.4), (x + s * 0.8, y + s * 0.4)], fill=(96, 98, 108))
        d.polygon([(x, y - s), (x + s * 0.8, y + s * 0.4), (x + s * 0.1, y + s * 0.4)], fill=(78, 80, 90))
        d.polygon([(x, y - s), (x - s * 0.24, y - s * 0.62), (x + s * 0.24, y - s * 0.62)], fill=(236, 238, 242))
    return im


def desert():
    im = ground((226, 196, 140), 8, 6)
    d = ImageDraw.Draw(im)
    for row in range(14):
        y = row * N / 12
        pts = [(x, y + 10 * math.sin(x / N * math.tau * 2 + row)) for x in range(0, N + 8, 8)]
        d.line(pts, fill=(204, 168, 112), width=4)
        d.line([(x, y + 4) for x, y in pts], fill=(240, 216, 168), width=2)
    return im


os.makedirs(OUT, exist_ok=True)
for name, f in [("Forest", forest), ("Field", field), ("Hills", hills), ("Pasture", pasture), ("Mountains", mountains), ("Desert", desert)]:
    path = os.path.join(OUT, name + ".png")
    f().save(path, optimize=True)
    print(path, os.path.getsize(path))
