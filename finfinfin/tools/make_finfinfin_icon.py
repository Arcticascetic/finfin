#!/usr/bin/env python3
"""Renders a crisp 1024x1024 vector-style FinFinFin master icon at 4x supersampling."""

import math
import os
from PIL import Image, ImageDraw

OUT_PATH = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "assets",
    "icon",
    "app_icon.png",
)


def lerp(a: float, b: float, t: float) -> int:
    return int(round(a + (b - a) * t))


def make_gradient(size: int) -> Image.Image:
    # Deep ocean / Bahama blue diagonal gradient (#0077B6 -> #003A5C)
    # Build at 256x256 and smoothly upscale for speed.
    small = 256
    grad = Image.new("RGB", (small, small))
    px = grad.load()
    c1 = (0x00, 0x77, 0xB6)  # #0077B6 top-left
    c2 = (0x00, 0x3A, 0x5C)  # #003A5C bottom-right
    glow_c = (0x48, 0xCA, 0xE4)
    for y in range(small):
        ny = y / (small - 1)
        for x in range(small):
            nx = x / (small - 1)
            t = max(0.0, min(1.0, 0.55 * nx + 0.45 * ny))
            r = lerp(c1[0], c2[0], t)
            g = lerp(c1[1], c2[1], t)
            b = lerp(c1[2], c2[2], t)
            # Subtle radial highlight behind the emblem
            dist = math.hypot(nx - 0.36, ny - 0.30)
            if dist < 0.55:
                gt = ((0.55 - dist) / 0.55) ** 2 * 0.22
                r = lerp(r, glow_c[0], gt)
                g = lerp(g, glow_c[1], gt)
                b = lerp(b, glow_c[2], gt)
            px[x, y] = (r, g, b)
    return grad.resize((size, size), Image.Resampling.BICUBIC).convert("RGBA")


def main() -> None:
    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
    S = 2048  # 2x supersample for 1024x1024
    img = make_gradient(S)
    overlay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)

    # Inner ~56% safe zone: centered box from 0.22*S to 0.78*S
    # Three crisp ascending vertical ledger bars
    bar_w = int(0.115 * S)
    gap = int(0.055 * S)
    total_w = 3 * bar_w + 2 * gap
    start_x = (S - total_w) // 2
    base_y = int(0.755 * S)
    radius = bar_w // 2

    heights = [0.21 * S, 0.34 * S, 0.47 * S]
    colors = [
        (136, 225, 242, 230),  # icy cyan (#88E1F2)
        (205, 244, 252, 242),  # soft white-cyan
        (255, 255, 255, 255),  # crisp white
    ]
    for i, (h, col) in enumerate(zip(heights, colors)):
        x0 = start_x + i * (bar_w + gap)
        x1 = x0 + bar_w
        y0 = int(base_y - h)
        d.rounded_rectangle([x0, y0, x1, base_y], radius=radius, fill=col)

    # Sleek sweeping geometric wave/fin swoosh soaring diagonally across the bars
    # Built as a smooth cubic Bezier ribbon polygon.
    def cubic_bezier(p0, p1, p2, p3, steps=80):
        pts = []
        for i in range(steps + 1):
            t = i / steps
            mt = 1.0 - t
            x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
            y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
            pts.append((x * S, y * S))
        return pts

    top_curve = cubic_bezier((0.20, 0.56), (0.38, 0.50), (0.58, 0.39), (0.79, 0.21))
    bot_curve = cubic_bezier((0.79, 0.21), (0.64, 0.44), (0.43, 0.57), (0.20, 0.61))
    fin_poly = top_curve + bot_curve[1:]
    d.polygon(fin_poly, fill=(136, 225, 242, 255))

    # Inner crisp white highlight ridge along the upper fin arc
    ridge_top = cubic_bezier((0.27, 0.555), (0.44, 0.49), (0.61, 0.38), (0.78, 0.22))
    ridge_bot = cubic_bezier((0.78, 0.22), (0.63, 0.395), (0.45, 0.515), (0.27, 0.575))
    d.polygon(ridge_top + ridge_bot[1:], fill=(255, 255, 255, 255))

    composed = Image.alpha_composite(img, overlay).convert("RGB")
    final = composed.resize((1024, 1024), Image.Resampling.LANCZOS)
    final.save(OUT_PATH, format="PNG", optimize=True)
    print(f"Rendered master icon: {OUT_PATH}")


if __name__ == "__main__":
    main()
