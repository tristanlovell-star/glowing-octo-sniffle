#!/usr/bin/env python3
"""Draws the 1024x1024 Spend Pace app icon: a month bar with a pace tick.

    python3 Tools/make_icon.py
"""
from pathlib import Path
from PIL import Image, ImageDraw

S = 1024
TOP = (22, 48, 43)
BOTTOM = (10, 24, 22)
GREEN = (62, 207, 142)
SPENT = (232, 238, 236)
BILLS = (120, 140, 135)


def draw_icon():
    img = Image.new("RGB", (S, S), TOP)  # App Store icons must not have transparency.
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / S
        d.line([(0, y), (S, y)], fill=tuple(int(TOP[i] * (1 - t) + BOTTOM[i] * t) for i in range(3)))

    # The month as one bar: spent, held for bills, left to spend.
    x0, x1, y0, y1 = 150, 874, 560, 680
    bar = Image.new("RGB", (S, S), GREEN)
    bd = ImageDraw.Draw(bar)
    bd.rectangle([x0, y0, x0 + 300, y1], fill=SPENT)
    bd.rectangle([x0 + 300, y0, x0 + 440, y1], fill=BILLS)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([x0, y0, x1, y1], radius=60, fill=255)
    img.paste(bar, (0, 0), mask)

    # Today's pace tick.
    d.rounded_rectangle([x0 + 500, y0 - 46, x0 + 524, y1 + 46], radius=12, fill=(255, 255, 255))

    # A big percent sign above the bar.
    d.ellipse([330, 230, 450, 350], outline=GREEN, width=34)
    d.ellipse([574, 370, 694, 490], outline=GREEN, width=34)
    d.line([(640, 240), (384, 480)], fill=GREEN, width=38)
    for cx, cy in ((640, 240), (384, 480)):
        d.ellipse([cx - 19, cy - 19, cx + 19, cy + 19], fill=GREEN)
    return img


def main():
    folder = Path(__file__).resolve().parent.parent / "App/Assets.xcassets/AppIcon.appiconset"
    folder.mkdir(parents=True, exist_ok=True)
    draw_icon().save(folder / "AppIcon.png")
    print(f"Wrote {folder / 'AppIcon.png'}")


if __name__ == "__main__":
    main()
