#!/usr/bin/env python3
"""Graven's mark for the start screen (the owner, 2026-12-01): the halftone
grotesque on black in a white border, DejaVu Sans's capital G outlined
over it in white, the image seen through the G dimmed (a translucent wash
inside the outline).

    python3 scripts/logo.py    # apps/gui/logo/graven-mark.png
"""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
LOGO = os.path.join(HERE, "..", "apps", "gui", "logo")
FONT = os.path.join(HERE, "..", "apps", "gui", "uifont", "DejaVuSans.ttf")  # the interface's face

SIZE = 600            # pixels; drawn at 150 logical px, so 2x at 200 % and room above
BORDER = 16           # the border's width
RADIUS = 64           # its corners
INSET = 34            # border to image
INK = (255, 255, 255, 255)   # the border and the G's outline: white
PAPER = (251, 250, 247)      # the wash inside the G
GROUND = (0, 0, 0)           # the image's transparent ground: black
WASH = 0.62           # how much of the paper lies over the image inside the G
G_STROKE = 9          # the G's outline
HALO = 5              # a dark ring outside it, so it reads over the dots


def main():
    out = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    # The ground inside the border: black, as the image's own transparent
    # ground is shown (the owner, 2026-12-01).
    frame = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(frame).rounded_rectangle((0, 0, SIZE - 1, SIZE - 1), RADIUS, fill=255)
    out.paste(Image.new("RGBA", (SIZE, SIZE), GROUND + (255,)), (0, 0), frame)
    # The image, fitted inside the border.
    src = Image.open(os.path.join(LOGO, "grotesque-halftone.png")).convert("RGBA")
    src = src.crop(src.getchannel("A").getbbox())
    room = SIZE - 2 * (BORDER + INSET)
    k = min(room / src.width, room / src.height)
    img = src.resize((round(src.width * k), round(src.height * k)), Image.LANCZOS)
    at = ((SIZE - img.width) // 2, (SIZE - img.height) // 2)
    out.alpha_composite(img, at)
    # The G: its area, as a mask, centred on the frame.
    font = ImageFont.truetype(FONT, int(SIZE * 0.78))
    g = Image.new("L", (SIZE, SIZE), 0)
    d = ImageDraw.Draw(g)
    l, t, r, b = d.textbbox((0, 0), "G", font=font)
    d.text(((SIZE - (r - l)) / 2 - l, (SIZE - (b - t)) / 2 - t), "G", font=font, fill=255)
    # Inside it: the paper laid over the image, translucent.
    wash = Image.new("RGBA", (SIZE, SIZE), PAPER + (0,))
    wash.putalpha(g.point(lambda v: round(v * WASH)))
    out.alpha_composite(wash)
    # Its outline: a white ring on the edge, a dark ring outside that.
    grow = lambda m, n: m.filter(ImageFilter.MaxFilter(2 * n + 1))
    shrink = lambda m, n: m.filter(ImageFilter.MinFilter(2 * n + 1))
    h = G_STROKE // 2
    ink_ring = ImageChops.subtract(grow(g, h), shrink(g, h))
    halo_ring = ImageChops.subtract(grow(g, h + HALO), grow(g, h))
    halo = Image.new("RGBA", (SIZE, SIZE), GROUND + (0,))
    halo.putalpha(halo_ring.point(lambda v: round(v * 0.85)))
    out.alpha_composite(halo)
    ring = Image.new("RGBA", (SIZE, SIZE), INK[:3] + (0,))
    ring.putalpha(ink_ring)
    out.alpha_composite(ring)
    # The border.
    bd = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(bd).rounded_rectangle((0, 0, SIZE - 1, SIZE - 1), RADIUS, outline=255, width=BORDER)
    border = Image.new("RGBA", (SIZE, SIZE), INK[:3] + (0,))
    border.putalpha(bd)
    out.alpha_composite(border)
    # Nothing outside the frame.
    out.putalpha(ImageChops.multiply(out.getchannel("A"), frame))
    path = os.path.join(LOGO, "graven-mark.png")
    out.save(path, optimize=True)
    print(path)


if __name__ == "__main__":
    main()
