"""Generates the Nova launcher icon (adaptive vector + legacy PNGs) from one shape list.

Run from the project root: python3 tool/make_icon.py [preview.png]
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

BACKGROUND = "#0E1424"  # Outer Wilds deep space
PLANET = "#F28C28"  # campfire orange
MOON = "#E9E2D0"

def circle(cx, cy, r):
    """Circle from four cubic curves (k = 0.5523 is the standard arc fit)."""
    k = 0.5523 * r
    return [
        ("M", (cx, cy - r)),
        ("C", (cx + k, cy - r), (cx + r, cy - k), (cx + r, cy)),
        ("C", (cx + r, cy + k), (cx + k, cy + r), (cx, cy + r)),
        ("C", (cx - k, cy + r), (cx - r, cy + k), (cx - r, cy)),
        ("C", (cx - r, cy - k), (cx - k, cy - r), (cx, cy - r)),
    ]


# 108x108 adaptive-icon viewport; content stays inside the 66-unit safe circle.
# A small planet and its moon: simple enough to read at any size.
def shapes(planet=PLANET, moon=MOON):
    return [(planet, circle(51, 57, 17)), (moon, circle(72, 36, 5))]


SHAPES = shapes()


def rect(x0, y0, x1, y1):
    return [("M", (x0, y0)), ("L", (x1, y0)), ("L", (x1, y1)), ("L", (x0, y1))]


def rrect(x0, y0, x1, y1, r):
    """Rectangle with quadratic rounded corners."""
    return [
        ("M", (x0 + r, y0)), ("L", (x1 - r, y0)), ("Q", (x1, y0), (x1, y0 + r)),
        ("L", (x1, y1 - r)), ("Q", (x1, y1), (x1 - r, y1)),
        ("L", (x0 + r, y1)), ("Q", (x0, y1), (x0, y1 - r)),
        ("L", (x0, y0 + r)), ("Q", (x0, y0), (x0 + r, y0)),
    ]


def triangle(*pts):
    return [("M", pts[0])] + [("L", p) for p in pts[1:]]


CREAM, NAVY = "#E9E2D0", "#0E1424"

# Icons the user can switch to in Settings: name -> (background, shapes).
# Shapes in the background colour cut holes. Keep in step with appIcons in
# lib/app_icons.dart and the aliases in the manifest.
VARIANTS = {
    "daylight": (CREAM, shapes(PLANET, NAVY)),
    "ember": ("#160A0A", shapes("#D63A2F", CREAM)),
    "ocean": ("#0A1F26", shapes("#3FB6C9", CREAM)),
    "vinyl": ("#1B1B1F", [
        ("#050505", circle(54, 54, 27)),
        ("#2A2A30", circle(54, 54, 21)),
        ("#050505", circle(54, 54, 19)),
        ("#F28C28", circle(54, 54, 9)),
        ("#1B1B1F", circle(54, 54, 2)),
    ]),
    "equalizer": ("#101820", [
        ("#3FB6C9", rrect(x - 3, 54 - h / 2, x + 3, 54 + h / 2, 3))
        for x, h in [(36, 16), (45, 32), (54, 42), (63, 26), (72, 12)]
    ]),
    "note": ("#2B1340", [
        ("#F2C14E", circle(46, 66, 8)),
        ("#F2C14E", rect(50, 34, 54, 64)),
        ("#F2C14E", [("M", (54, 34)), ("Q", (56, 44), (66, 46)),
                     ("Q", (62, 40), (54, 34))]),
    ]),
    "play": (NAVY, [
        ("#F28C28", circle(54, 54, 25)),
        (NAVY, triangle((48, 42), (66, 54), (48, 66))),
    ]),
    "ripple": ("#0B2A1E", [
        ("#5FD08A", circle(54, 54, 26)),
        ("#0B2A1E", circle(54, 54, 20)),
        ("#5FD08A", circle(54, 54, 14)),
        ("#0B2A1E", circle(54, 54, 8)),
        ("#5FD08A", circle(54, 54, 4)),
    ]),
    "cassette": ("#F2C14E", [
        ("#1B1B1F", rrect(30, 38, 78, 70, 4)),
        ("#F2C14E", rrect(37, 44, 71, 58, 3)),
        ("#1B1B1F", circle(46, 51, 4)),
        ("#1B1B1F", circle(62, 51, 4)),
        ("#F2C14E", rect(40, 63, 68, 66)),
    ]),
}


def path_data(path):
    out = []
    for cmd, *pts in path:
        out.append(cmd + " ".join(f"{x:g},{y:g}" for x, y in pts))
    return " ".join(out) + " Z"


def polygon(path, scale, steps=24):
    pts, cur = [], None
    for cmd, *ctrl in path:
        if cmd in "ML":
            cur = ctrl[0]
            pts.append(cur)
            continue
        for i in range(1, steps + 1):
            t = i / steps
            if cmd == "Q":
                (x1, y1), (x2, y2) = ctrl
                x = (1 - t) ** 2 * cur[0] + 2 * (1 - t) * t * x1 + t * t * x2
                y = (1 - t) ** 2 * cur[1] + 2 * (1 - t) * t * y1 + t * t * y2
            else:
                (x1, y1), (x2, y2), (x3, y3) = ctrl
                x = ((1 - t) ** 3 * cur[0] + 3 * (1 - t) ** 2 * t * x1
                     + 3 * (1 - t) * t * t * x2 + t ** 3 * x3)
                y = ((1 - t) ** 3 * cur[1] + 3 * (1 - t) ** 2 * t * y1
                     + 3 * (1 - t) * t * t * y2 + t ** 3 * y3)
            pts.append((x, y))
        cur = ctrl[-1]
    return [(x * scale, y * scale) for x, y in pts]


def render(size, round_mask, background=BACKGROUND, shape_list=SHAPES):
    """Legacy icon: 4x supersampled, background clipped to a circle or rounded square."""
    big = size * 4
    scale = big / 108
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    # Legacy icons show the full 108 viewport cropped to 72 like the adaptive mask would.
    inset = 18 * scale
    box = [0, 0, big - 1, big - 1]
    if round_mask:
        draw.ellipse(box, fill=background)
    else:
        draw.rounded_rectangle(box, radius=big * 0.22, fill=background)
    layer = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    ldraw = ImageDraw.Draw(layer)
    zoom = big / (108 - 2 * inset / scale) / scale  # map the 72-unit crop to full size
    for color, path in shape_list:
        poly = [((x - inset) * zoom, (y - inset) * zoom) for x, y in polygon(path, scale)]
        ldraw.polygon(poly, fill=color)
    img.alpha_composite(layer)
    return img.resize((size, size), Image.LANCZOS)


def monochrome(background, shape_list):
    """Themed-icon layer: holes come from even-odd filling, not painting."""
    if not any(color == background for color, _ in shape_list):
        return vector("#FFFFFFFF", shape_list)
    data = " ".join(path_data(path) for _, path in shape_list)
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!-- Generated by tool/make_icon.py; edit the script, not this file. -->\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="108dp"\n    android:height="108dp"\n'
        '    android:viewportWidth="108"\n    android:viewportHeight="108">\n'
        '    <path android:fillColor="#FFFFFFFF" android:fillType="evenOdd"\n'
        f'        android:pathData="{data}" />\n</vector>\n'
    )


def vector(color_override=None, shape_list=SHAPES):
    paths = "\n".join(
        f'    <path android:fillColor="{color_override or color}"\n'
        f'        android:pathData="{path_data(path)}" />'
        for color, path in shape_list
    )
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!-- Generated by tool/make_icon.py; edit the script, not this file. -->\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="108dp"\n    android:height="108dp"\n'
        '    android:viewportWidth="108"\n    android:viewportHeight="108">\n'
        f"{paths}\n</vector>\n"
    )


ADAPTIVE = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background{0}" />
    <foreground android:drawable="@drawable/ic_launcher_foreground{0}" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome{0}" />
</adaptive-icon>
"""

DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def main():
    if len(sys.argv) > 1:
        render(512, round_mask=False).save(sys.argv[1])
        return
    res = Path("android/app/src/main/res")
    for name, px in DENSITIES.items():
        render(px, round_mask=False).save(res / f"mipmap-{name}/ic_launcher.png")
        render(px, round_mask=True).save(res / f"mipmap-{name}/ic_launcher_round.png")
    (res / "drawable/ic_launcher_foreground.xml").write_text(vector())
    (res / "drawable/ic_launcher_monochrome.xml").write_text(vector("#FFFFFFFF"))
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(ADAPTIVE.format(""))
    (anydpi / "ic_launcher_round.xml").write_text(ADAPTIVE.format(""))
    colors = [f'    <color name="ic_launcher_background">{BACKGROUND}</color>\n']
    previews = Path("assets/app_icons")
    previews.mkdir(parents=True, exist_ok=True)
    render(144, False).save(previews / "default.png")
    for variant, (background, shape_list) in VARIANTS.items():
        suffix = f"_{variant}"
        render(144, False, background, shape_list).save(previews / f"{variant}.png")
        (res / f"drawable/ic_launcher_monochrome{suffix}.xml").write_text(
            monochrome(background, shape_list))
        for name, px in DENSITIES.items():
            render(px, False, background, shape_list).save(
                res / f"mipmap-{name}/ic_launcher{suffix}.png")
        (res / f"drawable/ic_launcher_foreground{suffix}.xml").write_text(
            vector(shape_list=shape_list))
        (anydpi / f"ic_launcher{suffix}.xml").write_text(ADAPTIVE.format(suffix))
        colors.append(
            f'    <color name="ic_launcher_background{suffix}">{background}</color>\n')
    (res / "values/ic_launcher_colors.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        + "".join(colors) + "</resources>\n"
    )


if __name__ == "__main__":
    main()
