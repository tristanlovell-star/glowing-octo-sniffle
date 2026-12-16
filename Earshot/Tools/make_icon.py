#!/usr/bin/env python3
"""Draws Earshot's 1024x1024 app icon: a white voice waveform on a teal gradient.

    python3 Tools/make_icon.py          # run from the Earshot folder
"""
from pathlib import Path
from PIL import Image, ImageDraw

S = 1024
TOP = (38, 150, 170)
BOTTOM = (16, 78, 110)
WHITE = (255, 255, 255)
# Bar heights, as a fraction of the icon: quiet, then someone speaks, then quiet again.
BARS = [0.10, 0.22, 0.46, 0.68, 0.38, 0.56, 0.26, 0.12]


def main():
    img = Image.new("RGB", (S, S), TOP)  # App Store icons must not have transparency.
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / S
        d.line([(0, y), (S, y)], fill=tuple(int(TOP[i] * (1 - t) + BOTTOM[i] * t) for i in range(3)))
    width, gap = 58, 40
    total = len(BARS) * width + (len(BARS) - 1) * gap
    x = (S - total) // 2
    for h in BARS:
        half = int(S * h / 2)
        d.rounded_rectangle([x, S // 2 - half, x + width, S // 2 + half], radius=width // 2, fill=WHITE)
        x += width + gap
    root = Path(__file__).resolve().parent.parent
    for folder in ("App", "Watch"):
        out = root / folder / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
        img.save(out)
        print("wrote", out)


if __name__ == "__main__":
    main()
