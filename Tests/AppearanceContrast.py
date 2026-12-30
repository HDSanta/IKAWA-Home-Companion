"""Offline contrast check of the actual semantic sRGB palette (WCAG ratio)."""
from pathlib import Path
import re

source = (Path(__file__).resolve().parents[1] / "Appearance.swift").read_text()
palette = {
    key: (int(light, 16), int(dark, 16))
    for key, light, dark in re.findall(
        r"static let (\w+)=adaptive\(0x([0-9A-F]+),0x([0-9A-F]+)\)", source
    )
}

def rgb(value):
    return tuple(((value >> shift) & 255) / 255 for shift in (16, 8, 0))

def luminance(color):
    return sum(
        weight * (v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4)
        for v, weight in zip(color, (0.2126, 0.7152, 0.0722))
    )

def contrast(first, second):
    a, b = sorted((luminance(first), luminance(second)))
    return (b + 0.05) / (a + 0.05)

count = 0
for mode, theme in enumerate(("light", "dark")):
    colors = {key: rgb(pair[mode]) for key, pair in palette.items()}
    pairs = [
        (fg, surface, 4.5)
        for fg in ("ink", "accent", "secondary", "tertiary", "muted", "chartComparison", "danger")
        for surface in ("background", "surface", "inset", "chrome")
    ] + [("ink", "chip", 4.5), ("onAccent", "accent", 4.5), ("outline", "surface", 3.0), ("outline", "inset", 3.0), ("accent", "accentTonal", 4.5), ("secondary", "secondaryTonal", 4.5), ("tertiary", "tertiaryTonal", 4.5)]
    pairs += [
        (fg, surface, 4.5)
        for fg in ("cardInk", "cardMuted", "cardAccent", "cardSecondary", "cardChartTemperature", "cardChartAirflow", "cardChartComparison", "cardChartRule")
        for surface in ("cardSurface", "cardInset", "cardSelected")
    ] + [("cardOutline", "cardSurface", 3.0), ("cardOutline", "cardInset", 3.0)]
    for fg, bg, threshold in pairs:
        ratio = contrast(colors[fg], colors[bg])
        assert ratio >= threshold, (theme, fg, bg, ratio)
        print(f"{theme} {fg}/{bg}: {ratio:.2f}:1")
        count += 1
    for fg in ("accent", "tertiary", "muted"):
        tint = tuple(0.13*a + 0.87*b for a, b in zip(colors[fg], colors["surface"]))
        ratio = contrast(colors[fg], tint)
        assert ratio >= 4.5, (theme, fg, ratio)
        print(f"{theme} {fg}/13%-tint: {ratio:.2f}:1")
        count += 1
print(f"PASS {count} semantic color contrast pairs (not a full app accessibility audit).")
