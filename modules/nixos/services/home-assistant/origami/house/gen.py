"""daf's house for the Origami Weather card: street view, facade facing south-west.

Writes next to itself: house.svg (day), house-night.svg, snow.svg, snow-night.svg
and one lit-<room>.svg overlay per room, all on the same canvas so they stack
exactly. Regenerate with `python3 -I gen.py`; the Nix module installs the SVGs
into /var/lib/hass/www/home (served as /local/home/), and the Maison weather
card stacks them as image containers.

Model axes: x = depth (street facade at x = DP, garden facade at x = 0),
y = width (y = 0 the party wall, y = FW the open garden side), z = height
(street level 0). The view shows the facade on the left face and the party wall
side, with the veranda at the back, on the right face.
Facade coords: u from the left of the facade (as seen from the street), d inwards.
"""

import math
import os
import re

# camera: yaw turns the facade towards the viewer (45 = isometric), pitch tilts it down
YAW, PITCH = math.radians(31), math.radians(33)
FW, DP = 70, 46
PL, EAVE, RIDGE, OV = 9, 45, 74, 3
K = (RIDGE - EAVE) / (DP / 2 + OV)

WALL, WALL_S, TRIM = "#ebe2cf", "#d6cbb4", "#f6f3ec"
ROOF, ROOF_S, ROOF_R, TILE = "#b0654f", "#94513f", "#c9785f", "#9d5844"
RED, GLASS, SHUT = "#7c2228", "#5f6d7a", "#eeebe4"
BRICK, GRAVEL, DARK, BLIND = "#9c5845", "#dcd0b7", "#3d3431", "#c9c7c1"
LAWN = "#bec697"
LIT, LIT2, GLOW = "#ffc56f", "#f2a650", "#ffb867"

out, BB = [], [1e9, 1e9, -1e9, -1e9]
LITS = {}  # room -> list of lit polygons (screen points) and glow spots
SNOW = []  # roof polygons that turn white with snow
MARK = []  # out[] slice holding the roof and the dormers


def P(x, y, z):
    a, b = DP - x, y  # back from the facade, along it from the party wall
    X = a * math.sin(YAW) - b * math.cos(YAW)
    Y = -(a * math.cos(YAW) + b * math.sin(YAW)) * math.sin(PITCH) - z * math.cos(PITCH)
    BB[:] = [min(BB[0], X), min(BB[1], Y), max(BB[2], X), max(BB[3], Y)]
    return X, Y


def L(u, z, d=0.0):
    return (DP - d, FW - u, z)


def pts(ps):
    return " ".join(f"{X:.2f},{Y:.2f}" for X, Y in (P(*p) for p in ps))


def poly(ps, fill, room=None, snow=False):
    s = pts(ps)
    out.append(f'<polygon points="{s}" fill="{fill}"/>')
    if room:
        LITS.setdefault(room, []).append(("poly", s))
    if snow:
        SNOW.append(s)


def glow(p, r, room):
    X, Y = P(*p)
    LITS.setdefault(room, []).append(("glow", f"{X:.2f}", f"{Y:.2f}", r))


def frect(u1, z1, u2, z2, fill, off=0.15, room=None):
    poly(
        [L(u1, z1, -off), L(u2, z1, -off), L(u2, z2, -off), L(u1, z2, -off)], fill, room
    )


def lbox(u1, u2, d1, d2, z1, z2, top, front, side, snow=False):
    """Box in facade coords, d1 < d2; front face at d1, visible end at u2."""
    poly([L(u1, z2, d1), L(u2, z2, d1), L(u2, z2, d2), L(u1, z2, d2)], top, snow=snow)
    poly([L(u1, z1, d1), L(u2, z1, d1), L(u2, z2, d1), L(u1, z2, d1)], front)
    poly([L(u2, z1, d1), L(u2, z1, d2), L(u2, z2, d2), L(u2, z2, d1)], side)


def blob(p, r, fill):
    X, Y = P(*p)
    out.append(
        f'<ellipse cx="{X:.2f}" cy="{Y:.2f}" rx="{r:.2f}" ry="{r * 0.82:.2f}" fill="{fill}"/>'
    )


def line(a, b, stroke, w):
    (X1, Y1), (X2, Y2) = P(*a), P(*b)
    out.append(
        f'<line x1="{X1:.2f}" y1="{Y1:.2f}" x2="{X2:.2f}" y2="{Y2:.2f}" stroke="{stroke}" stroke-width="{w}" stroke-linecap="round"/>'
    )


def window(u1, u2, z1, z2, shutter=0.25, room=None, surround=True):
    if surround:
        frect(u1 - 1, z1 - 1, u2 + 1, z2 + 1, TRIM)
    frect(u1, z1, u2, z2, RED)
    zs = z2 - (z2 - z1) * shutter
    frect(u1 + 1, z1 + 1, u2 - 1, zs - 1, GLASS, room=room)
    if shutter:
        frect(u1, zs, u2, z2, SHUT)
    if room:
        glow(L((u1 + u2) / 2, z1 - 3, -5), 7, room)


def roof_d(z):
    return (z - EAVE) / K - OV


def chimney(u, d, top):
    base = EAVE + (d + OV) * K - 2
    lbox(u, u + 4, d, d + 4, base, top, "#cfc6b6", "#e2dacb", "#c4bba9", snow=True)
    lbox(u + 1, u + 3, d + 1, d + 3, top, top + 2.5, "#8b8580", "#9e9892", "#86807b")


def dormer(u1, u2, room):
    uc, top, apex = (u1 + u2) / 2, 57, 66
    poly([L(u2, EAVE + OV * K, 0), L(u2, top, 0), L(u2, top, roof_d(top))], WALL_S)
    poly([L(u1, 41), L(u2, 41), L(u2, top), L(uc, apex), L(u1, top)], WALL)
    poly(
        [
            L(u1 - 1, top - 0.5, -0.3),
            L(uc, apex + 1, -0.3),
            L(u2 + 1, top - 0.5, -0.3),
            L(u2 + 1, top + 0.5, -0.3),
            L(uc, apex + 2, -0.3),
            L(u1 - 1, top + 0.5, -0.3),
        ],
        ROOF_R,
    )
    poly(
        [
            L(u2 + 1, top - 0.5, -1.5),
            L(uc, apex + 1, -1.5),
            L(uc, apex + 1, roof_d(apex + 1)),
            L(u2 + 1, top - 0.5, roof_d(top - 0.5)),
        ],
        ROOF_S,
        snow=True,
    )
    line(L(uc, apex + 1.4, -1.5), L(uc, apex + 1.4, roof_d(apex + 1)), ROOF_R, 1)
    m = (u2 - u1) * 0.18
    window(u1 + m, u2 - m, 44.5, 55.5, 0.25, room)


def draw():
    # a soft-edged lawn hugging the house, like the stock house; the gravel drive on it
    out.append(
        '<defs><filter id="soft" x="-.2" y="-.2" width="1.4" height="1.4"><feGaussianBlur stdDeviation="1.6"/></filter>'
        '<filter id="shade" x="-.3" y="-.3" width="1.6" height="1.6"><feGaussianBlur stdDeviation="3"/></filter></defs>'
    )
    uc, dc, ru, rd = FW / 2 - 3, (DP - 2) / 2, FW / 2 + 9, DP / 2 + 23
    rim = []
    for k in range(72):
        t = 2 * math.pi * k / 72
        w = 1 + 0.05 * math.sin(3 * t + 1) + 0.03 * math.sin(7 * t)
        cu, cd = math.cos(t), math.sin(t)
        rim.append(
            L(
                uc + ru * w * math.copysign(abs(cu) ** 0.35, cu),
                0,
                dc + rd * w * math.copysign(abs(cd) ** 0.35, cd),
            )
        )
    out.append(f'<clipPath id="lawn"><polygon points="{pts(rim)}"/></clipPath>')
    out.append(f'<polygon points="{pts(rim)}" fill="{LAWN}" filter="url(#soft)"/>')
    out.append(
        f'<polygon points="{pts([L(-2, 0, -3), L(FW + 2, 0, -3), L(FW + 2, 0, DP + 20), L(-2, 0, DP + 20)])}" fill="#5b4c3c" opacity=".28" filter="url(#shade)"/>'
    )
    out.append('<g clip-path="url(#lawn)" opacity=".9">')
    poly([L(26, 0.02, -9), L(26, 0.02, -40), L(44, 0.02, -40), L(44, 0.02, -9)], GRAVEL)
    for u in (24, 44):
        poly(
            [
                L(u, 0.03, -9),
                L(u + 2.5, 0.03, -9),
                L(u + 2.5, 0.03, -40),
                L(u, 0.03, -40),
            ],
            "#a8604c",
        )
    out.append("</g>")

    # veranda at the back, against the party wall: brick base, glass, flat roof
    VB = DP + 18
    lbox(19, FW, DP, VB, 0, 18, "#a5664f", BRICK, "#8c4f3e")
    lbox(19, FW, DP, VB, 18, 34.5, "#4a403c", DARK, "#2f2826")
    for d1, d2 in ((DP + 1, DP + 8), (DP + 9, DP + 17)):
        poly(
            [
                L(FW + 0.2, 19.5, d1),
                L(FW + 0.2, 19.5, d2),
                L(FW + 0.2, 33, d2),
                L(FW + 0.2, 33, d1),
            ],
            "#7d8891",
            "veranda",
        )
        poly(
            [
                L(FW + 0.3, 26, d1),
                L(FW + 0.3, 26, d2),
                L(FW + 0.3, 33, d2),
                L(FW + 0.3, 33, d1),
            ],
            BLIND,
        )
    glow(L(FW + 6, 14, DP + 9), 9, "veranda")
    lbox(
        18.5,
        FW + 0.5,
        DP,
        VB + 0.5,
        34.5,
        36.5,
        "#5a4f4a",
        "#463c38",
        "#3a312e",
        snow=True,
    )

    # party wall side, then the facade with its frieze
    poly([(0, 0, 0), (DP, 0, 0), (DP, 0, EAVE), (0, 0, EAVE)], WALL_S)
    frect(0, 0, FW, EAVE, WALL, 0)
    frect(0, 0, FW, PL, "#d9d1c0")
    frect(0, 39, FW, 42.5, TRIM)
    for u in range(1, FW, 3):
        frect(u, 38.2, u + 1.6, 39.2, TRIM)
    window(11, 19, 13, 31, 0.22, None)  # 3: Bureau RdC, no light
    frect(29, 9, 42, 35, TRIM)  # 5: entry door with its transom
    frect(31.5, 9, 39.5, 31, RED)
    frect(33, 20, 38, 29.5, "#4d3a3a", room="entry")
    frect(31.5, 29.5, 39.5, 31, "#5a4646", room="entry")
    frect(47, 9.5, 63, 35.5, TRIM)  # 4: kitchen, white quoins
    for z in range(10, 35, 3):
        frect(45.8, z, 47, z + 1.6, TRIM)
        frect(63, z + 1.5, 64.2, z + 3.1, TRIM)
    window(50, 60, 12, 31, 0.21, "kitchen", surround=False)
    frect(43.2, 0, 44.2, 45, "#efe9dd", 0.4)
    frect(68.6, 0, 69.6, 45, "#efe9dd", 0.4)

    # hipped roof: front slope and the party wall hip
    MARK.append(len(out))
    E0, E1 = L(-OV, EAVE, -OV), L(FW + OV, EAVE, -OV)
    R0, R1 = L(12, RIDGE, DP / 2), L(FW - 12, RIDGE, DP / 2)
    poly([E1, (-OV, -OV, EAVE), R1], ROOF_S, snow=True)
    poly([E0, E1, R1, R0], ROOF, snow=True)
    for k in range(1, 6):
        t = k / 6
        a = tuple(E0[i] + (R0[i] - E0[i]) * t for i in range(3))
        b = tuple(E1[i] + (R1[i] - E1[i]) * t for i in range(3))
        line(a, b, TILE, 0.35)
    line(R0, R1, ROOF_R, 1.2)
    line(E1, R1, ROOF_R, 0.8)
    frect(-OV, EAVE - 1.2, FW + OV, EAVE, "#efe9dd", OV + 1)
    chimney(12, 17, RIDGE + 4)
    dormer(10, 25, "desk")  # 1: Bureau (étage)
    dormer(47, 62, "bedroom")  # 2: Chambre
    MARK.append(len(out))

    # awning over the door, its lamp, the steps
    line(L(26, 30), L(26, 36, -5), "#3e2f2c", 0.8)
    line(L(45, 30), L(45, 36, -5), "#3e2f2c", 0.8)
    poly([L(24, 37.5), L(47, 37.5), L(47, 35, -8), L(24, 35, -8)], "#6e3a30", snow=True)
    poly([L(24, 35, -8), L(47, 35, -8), L(47, 34, -8), L(24, 34, -8)], "#4f2a24")
    # the landing light under the awning: drawn only lit, in its own overlay
    X, Y = P(*L(35.5, 34.2, -6))
    LITS.setdefault("landing", []).append(("lamp", f"{X:.2f}", f"{Y:.2f}"))
    glow(L(35.5, 6, -10), 9, "landing")
    # four stone steps, one tread each, drawn from the door outwards so a
    # lower step is never painted over by the one behind it
    n, run = 4, 3.2
    for k in range(n):
        h = PL * (n - k) / n
        d1, d2 = -run * (k + 1), -run * k
        lbox(29, 42, d1, d2, 0, h, "#ece6da", "#c9c1b2", "#d8d0c1")
        line(L(29, h, d1), L(42, h, d1), "#b8ae9c", 0.35)  # nosing

    # ivy by the door, wisteria on the right, the bare tree on the left
    for du, dz, dd, r in (
        (23, 6, -3, 5),
        (25, 14, -2, 4.5),
        (22, 21, -2.5, 4),
        (24.5, 25, -3, 3.2),
        (21, 4, -4, 4),
    ):
        blob(L(du, dz, dd), r, "#2f4a31")
        blob(L(du + 0.8, dz + 0.9, dd - 0.6), r * 0.55, "#3f6340")
    line(L(67, 0, -5), L(67, 22, -5), "#6f5a45", 1.1)
    for du, dz, dd, r in (
        (65, 26, -4, 6.5),
        (68, 33, -6, 7),
        (66, 40, -3, 5.5),
        (63, 18, -7, 5),
    ):
        blob(L(du, dz, dd), r, "#8fa04a")
        blob(L(du + 1, dz + 2, dd - 1), r * 0.6, "#bccb6a")
    T = L(4, 0, -15)
    line(T, (T[0], T[1], 30), "#6b5444", 1.6)
    for a, b, c in ((3, 6, 50), (-4, -7, 52), (6, -3, 44), (-2, 9, 42), (0, 0, 56)):
        q = (T[0] + a, T[1] + b, c)
        line((T[0], T[1], 28), q, "#6b5444", 0.9)
        line(q, (q[0] + 2, q[1] + 1, c + 6), "#7c6555", 0.5)
        for k in range(3):
            blob((q[0] + k - 1, q[1] + 2 - k, c + 2 * k), 0.9, "#a5483a")


draw()
x0, y0, x1, y1 = BB[0] - 4, BB[1] - 3, BB[2] + 4, BB[3] + 2
HEAD = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x0:.1f} {y0:.1f} {x1 - x0:.1f} {y1 - y0:.1f}">'
DEFS = '<defs><filter id="g" x="-1" y="-1" width="3" height="3"><feGaussianBlur stdDeviation="3"/></filter></defs>'
day = "".join(out)


def night(svg):
    def f(m):
        r, g, b = (int(m.group(1)[i : i + 2], 16) for i in (0, 2, 4))
        return (
            f"#{int(r * 0.34 + 10):02x}{int(g * 0.37 + 12):02x}{int(b * 0.45 + 24):02x}"
        )

    return re.sub(r"#([0-9a-f]{6})", f, shadow_lawn(svg))


def shadow_lawn(svg):
    # on a dark card the lawn is only a faint shadow, as on the stock house
    return svg.replace(f'fill="{LAWN}"', 'fill="#000000" fill-opacity=".25"')


def overlay(room):
    parts = [DEFS]
    for e in LITS[room]:
        if e[0] == "glow":
            parts.append(
                f'<ellipse cx="{e[1]}" cy="{e[2]}" rx="{e[3]}" ry="{e[3] * 0.55:.2f}" fill="{GLOW}" opacity=".45" filter="url(#g)"/>'
            )
    for e in LITS[room]:
        if e[0] == "poly":
            parts.append(f'<polygon points="{e[1]}" fill="{LIT}"/>')
            parts.append(
                f'<polygon points="{e[1]}" fill="{GLOW}" opacity=".6" filter="url(#g)"/>'
            )
        elif e[0] == "lamp":
            parts.append(
                f'<circle cx="{e[1]}" cy="{e[2]}" r="3" fill="{GLOW}" opacity=".8" filter="url(#g)"/><circle cx="{e[1]}" cy="{e[2]}" r="1" fill="#fff3d6"/>'
            )
    return HEAD + "".join(parts) + "</svg>"


d = os.path.dirname(os.path.abspath(__file__))
files = {
    "house.svg": HEAD + day + "</svg>",
    "house-dark.svg": HEAD + shadow_lawn(day) + "</svg>",  # the card's image_dark
    "house-night.svg": HEAD + night(day) + "</svg>",
}
# snow: the roof and dormers again, every snow-covered face white, so the
# dormer fronts keep covering the roof behind them
roof = out[MARK[0] : MARK[1]]
snowed = "".join(
    re.sub(r'fill="#[0-9a-f]{6}"', 'fill="#f4f6f8"', e)
    if any(p in e for p in SNOW)
    else re.sub(rf'(stroke|fill)="({ROOF_R}|{TILE})"', r'\1="#e6eaee"', e)
    for e in roof
)
files["snow.svg"] = HEAD + snowed + "</svg>"
files["snow-night.svg"] = HEAD + night(snowed) + "</svg>"
for room in LITS:
    files[f"lit-{room}.svg"] = overlay(room)
for name, svg in files.items():
    with open(os.path.join(d, name), "w") as fh:
        fh.write(svg)
print(sorted(files), HEAD)
