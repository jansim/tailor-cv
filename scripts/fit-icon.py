#!/usr/bin/env python3
"""Fits artwork to the macOS app icon shape and writes Resources/AppIcon.png.

usage: python3 scripts/fit-icon.py <artwork.png> [Resources/AppIcon.png]   (needs Pillow and numpy)

macOS 26 masks every app icon to its rounded square (824 px with continuous corners, 100 px from
the edges of a 1024 px canvas) and puts an icon that doesn't fill that shape on a grey plate. So the
artwork (its opaque part; a faint drop shadow is left out) is squeezed to a square, so its edge is
cut by as much on every side, scaled until it covers the whole shape, centred, and cut to it: opaque
inside, transparent outside. Older macOS versions show it as it is.
"""
import sys

import numpy as np
from PIL import Image, ImageDraw

SIZE, INSET, RADIUS = 1024, 100, 185.4


def _bezier(p0, p1, p2, p3, n=32):
    return [tuple((1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * d
                  for a, b, c, d in zip(p0, p1, p2, p3))
            for t in (i / n for i in range(1, n + 1))]


def shape(supersample=4):
    """The icon shape as an 8-bit mask: Apple's continuous-corner rounded rectangle."""
    s, a, b, r = SIZE * supersample, INSET * supersample, (SIZE - INSET) * supersample, RADIUS * supersample
    P = lambda x, y: (b - x * r, a + y * r)  # in units of the radius from the top-right corner
    top_right = [P(1.52866471, 0)]
    top_right += _bezier(P(1.52866471, 0), P(1.08849323, 0), P(0.86840689, 0), P(0.63149399, 0.07491100))
    top_right += _bezier(P(0.63149399, 0.07491100), P(0.37282392, 0.16905899),
                         P(0.16905899, 0.37282392), P(0.07491100, 0.63149399))
    top_right += _bezier(P(0.07491100, 0.63149399), P(0, 0.86840689), P(0, 1.08849323), P(0, 1.52866471))
    # The other corners mirrored from it, clockwise.
    bottom_right = [(x, a + b - y) for x, y in top_right][::-1]
    bottom_left = [(a + b - x, y) for x, y in bottom_right][::-1]
    top_left = [(a + b - x, y) for x, y in top_right][::-1]
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).polygon(top_right + bottom_right + bottom_left + top_left, fill=255)
    return mask.resize((SIZE, SIZE), Image.BOX)


def fit(artwork):
    art = artwork.convert("RGBA")
    art = art.crop(art.getchannel("A").point(lambda v: 255 if v > 10 else 0).getbbox())
    side = max(art.size)
    art = art.resize((side, side), Image.LANCZOS)
    mask = shape()
    inside = np.array(mask) > 0

    def placed(width):
        out = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        out.alpha_composite(art.resize((width, width), Image.LANCZOS), ((SIZE - width) // 2, (SIZE - width) // 2))
        return out

    for width in range(SIZE - 2 * INSET, 2 * SIZE, 2):
        out = placed(width)
        if (np.array(out.getchannel("A"))[inside] >= 250).all():
            out.putalpha(mask)
            return out
    sys.exit("The artwork's opaque part never covers the icon shape: it needs fewer transparent holes.")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    fit(Image.open(sys.argv[1])).save(sys.argv[2] if len(sys.argv) > 2 else "Resources/AppIcon.png", optimize=True)
