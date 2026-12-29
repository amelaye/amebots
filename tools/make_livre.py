#!/usr/bin/env python3
"""Dessine le livre des AmeBots (page_livre.lua) : textures/amebots_livre_*.png, sans dépendance.

Livre ouvert, page seule (interface allégée), couverture de cuir, bouton, signet, coins à tourner, filet d'ornement, et le
portrait de chacun (le rendu de make_skins.py, détouré). Usage : python3 -I tools/make_livre.py
"""
import importlib.util
import math
import pathlib

ICI = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("make_skins", ICI / "make_skins.py")
skins = importlib.util.module_from_spec(spec)
spec.loader.exec_module(skins)
Image, TEX = skins.Image, ICI.parent / "textures"
ENCRE, OR, OR_CLAIR, OR_SOMBRE = (74, 46, 24), (201, 160, 72), (244, 214, 134), (128, 92, 34)


def hasard(x, y, g=0):
    n = (x * 374761393 + y * 668265263 + g * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535


def nuage(x, y, pas, g):
    """Bruit doux : interpolation d'un quadrillage au hasard."""
    i, j, u, v = int(x // pas), int(y // pas), (x % pas) / pas, (y % pas) / pas
    u, v = u * u * (3 - 2 * u), v * v * (3 - 2 * v)
    a = hasard(i, j, g) * (1 - u) + hasard(i + 1, j, g) * u
    b = hasard(i, j + 1, g) * (1 - u) + hasard(i + 1, j + 1, g) * u
    return a * (1 - v) + b * v


def mele(a, b, t):
    t = max(0, min(1, t))
    return tuple(int(p + (q - p) * t) for p, q in zip(a, b))


def met(img, x, y, c, alpha=255):
    if 0 <= x < img.w and 0 <= y < img.h:
        fond = img.px[y][x]
        if alpha >= 255 or fond[3] == 0:
            img.px[y][x] = tuple(int(v) for v in c) + (int(alpha),)
        else:
            img.px[y][x] = mele(fond[:3], c, alpha / 255) + (fond[3],)


def cuir(x, y, base, sombre):
    grain = nuage(x, y, 5, 3) * 0.5 + nuage(x, y, 28, 4) * 0.5
    return mele(sombre, base, 0.25 + grain * 0.9)


def cadre(img, x0, y0, x1, y1, c, alpha, coin=16):
    """Double filet, avec une volute à chaque coin."""
    for d, a in ((0, alpha), (3, alpha * 0.55)):
        for x in range(x0 + d + coin, x1 - d - coin + 1):
            met(img, x, y0 + d, c, a), met(img, x, y1 - d, c, a)
        for y in range(y0 + d + coin, y1 - d - coin + 1):
            met(img, x0 + d, y, c, a), met(img, x1 - d, y, c, a)
    for cx, cy, sx, sy in ((x0, y0, 1, 1), (x1, y0, -1, 1), (x0, y1, 1, -1), (x1, y1, -1, -1)):
        for k in range(260):  # une spirale qui sort du coin
            t = k / 260 * 2.6 * math.pi
            r = coin * 0.62 * (1 - k / 330)
            px, py = coin * 0.62 + r * math.cos(t + math.pi), coin * 0.62 + r * math.sin(t + math.pi / 2 * 0)
            met(img, round(cx + sx * px), round(cy + sy * py), c, alpha)
        for k in range(coin + 1):
            met(img, cx + sx * k, cy, c, alpha * k / coin), met(img, cx, cy + sy * k, c, alpha * k / coin)


def page(img, x0, y0, x1, y1, dos):
    """Une page de parchemin ; dos : le côté de la reliure (-1 à gauche, 1 à droite)."""
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            t = nuage(x, y, 60, 1) * 0.55 + nuage(x, y, 17, 2) * 0.3 + hasard(x // 2, y // 2, 5) * 0.15
            c = mele((222, 199, 152), (247, 233, 200), t * 1.25)
            bord = min(x - x0, x1 - x, y - y0, y1 - y)
            c = mele((176, 138, 86), c, 0.45 + bord / 26)  # bords roussis
            reliure = (x1 - x) if dos == 1 else (x - x0)
            c = mele((112, 80, 48), c, 0.25 + (reliure / 46) ** 0.6)  # l'ombre du pli
            img.px[y][x] = c + (255,)
    cadre(img, x0 + 17, y0 + 15, x1 - 17, y1 - 15, (140, 96, 48), 150)


def tranche(img, x0, y0, x1, y1):
    """L'épaisseur des autres pages, sous la page ouverte."""
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            img.px[y][x] = mele((168, 140, 98), (232, 214, 176), 0.5 + 0.5 * math.sin((x + y) * 1.9)) + (255,)


def ouvert(w, h, deux):
    img = Image(w, h)
    for y in range(h):
        for x in range(w):
            r = 9
            dx, dy = max(r - x, x - (w - 1 - r), 0), max(r - y, y - (h - 1 - r), 0)
            if dx * dx + dy * dy <= r * r:
                bord = min(x, w - 1 - x, y, h - 1 - y)
                img.px[y][x] = mele((40, 14, 12), cuir(x, y, (128, 42, 34), (78, 22, 20)), bord / 5) + (255,)
    tranche(img, 11, 10, w - 12, h - 9)
    if deux:
        page(img, 14, 9, w // 2 - 1, h - 13, 1)
        page(img, w // 2, 9, w - 15, h - 13, -1)
        for y in range(9, h - 12):
            met(img, w // 2 - 1, y, (60, 38, 20), 190), met(img, w // 2, y, (60, 38, 20), 190)
    else:
        page(img, 14, 9, w - 15, h - 13, -1)
    return img


def engrenage(img, cx, cy, r, dents, c, creux):
    for y in range(int(cy - r - 6), int(cy + r + 7)):
        for x in range(int(cx - r - 6), int(cx + r + 7)):
            d, a = math.hypot(x - cx, y - cy), math.atan2(y - cy, x - cx)
            if creux < d < r + (5 if math.sin(a * dents) > 0 else 0):
                met(img, x, y, mele(OR_SOMBRE, c, 0.6 + 0.5 * math.sin(a + 2.4)))


def trait(img, x0, y0, x1, y1, e, c):
    n = int(max(abs(x1 - x0), abs(y1 - y0)) * 2)
    for k in range(n + 1):
        x, y = x0 + (x1 - x0) * k / n, y0 + (y1 - y0) * k / n
        for i in range(-e, e + 1):
            for j in range(-e, e + 1):
                if i * i + j * j <= e * e:
                    met(img, round(x + i), round(y + j), mele(OR_SOMBRE, c, 0.75 - (i + j) / (3 * e)))


def couverture(w=300, h=400):
    img = Image(w, h)
    for y in range(h):
        for x in range(w):
            c = cuir(x, y, (136, 44, 36), (74, 20, 20))
            bord = min(x, w - 1 - x, y, h - 1 - y)
            c = mele((34, 10, 10), c, bord / 7)
            if x < 30:  # le dos du livre
                c = mele((30, 8, 8), c, 0.35 + 0.65 * math.sin(x / 30 * math.pi))
            if x > w - 7 and 6 < y < h - 7:
                c = mele((150, 122, 84), (228, 208, 168), 0.5 + 0.5 * math.sin(y * 2.1))
            img.px[y][x] = c + (255,)
    for y0 in (52, 128, 262, 338):  # nerfs dorés
        for y in range(y0, y0 + 7):
            for x in range(2, 29):
                met(img, x, y, mele(OR_SOMBRE, OR_CLAIR, math.sin((y - y0) / 7 * math.pi) * (0.4 + 0.6 * math.sin(x / 30 * math.pi))))
    for d in (0, 1, 6):
        cadre(img, 46 + d, 22 + d, w - 24 - d, h - 23 - d, OR, 235, 26)
    cx, cy = (46 + w - 24) // 2, 232
    engrenage(img, cx, cy, 44, 12, OR_CLAIR, 34)
    trait(img, cx - 24, cy + 26, cx + 20, cy - 20, 2, OR_CLAIR)  # une pioche, une équerre
    for k in range(-26, 27):
        a = math.radians(-45 + k * 1.6)
        for e in range(4 - abs(k) // 9):
            met(img, round(cx - 4 + (34 + e) * math.cos(a)), round(cy + 4 + (34 + e) * math.sin(a)), OR_CLAIR)
    trait(img, cx - 20, cy - 20, cx - 20, cy + 6, 1, OR)
    trait(img, cx - 20, cy - 20, cx + 2, cy - 20, 1, OR)
    return img


def bouton():
    img = Image(48, 48)
    for y in range(5, 44):
        for x in range(8, 41):
            c = mele((74, 20, 20), (152, 50, 40), 0.35 + nuage(x, y, 7, 1) * 0.8)
            if x < 13:
                c = mele((40, 12, 12), c, 0.5)
            if x > 37 or y > 40:
                c = (236, 218, 178) if (x + y) % 2 else (206, 182, 138)
            img.px[y][x] = c + (255,)
    for x in range(16, 35):
        met(img, x, 8, OR_CLAIR), met(img, x, 37, OR_CLAIR)
    for y in range(8, 38):
        met(img, 16, y, OR_CLAIR), met(img, 34, y, OR_CLAIR)
    engrenage(img, 25, 22, 6, 8, OR_CLAIR, 3)
    for y in range(36, 48):  # le ruban
        for x in (28, 29, 30):
            if y < 46 or x != 29:
                met(img, x, y, (232, 163, 61))
    return img


def signet(w=96, h=40):
    """Ruban blanc : page_livre.lua le teint à la couleur de chacun."""
    img = Image(w, h)
    for y in range(h):
        for x in range(w):
            if x > w - 1 - 14 * (1 - abs(y - (h - 1) / 2) / ((h - 1) / 2)):
                continue
            v = 214 + 34 * math.sin(y / h * math.pi) - (46 if x < 8 else 0) - (34 if y in (3, h - 4) else 0)
            v = max(0, min(255, int(v - hasard(x // 3, y, 8) * 9)))
            img.px[y][x] = (v, v, v, 255)
    return img


def coin(sens):
    """Une flèche à la plume, pour tourner la page."""
    img = Image(72, 40)
    for k in range(400):
        t = k / 400
        x, y = 10 + t * 48, 20 + math.sin(t * math.pi * 1.0) * -8 + 4
        e = 1 + (1 if 0.3 < t < 0.9 else 0)
        for i in range(-e, e + 1):
            met(img, round(x if sens > 0 else 71 - x), round(y + i), ENCRE, 230)
    for k in range(60):
        for s in (-1, 1):
            t = k / 60
            x, y = 60 - t * 14, 24 + s * t * 10
            for i in (0, 1):
                met(img, round(x if sens > 0 else 71 - x), round(y + i), ENCRE, 230)
    return img


def filet(w=240, h=16):
    img = Image(w, h)
    m = w / 2
    for x in range(w):
        d = abs(x - m) / m
        if d > 0.13:
            met(img, x, 8, (140, 96, 48), 235 * (1 - d) ** 0.5)
            if d < 0.55:
                met(img, x, round(8 + 4 * math.sin((d - 0.13) * 22) * (0.55 - d) * 2), (140, 96, 48), 200)
    for y in range(h):
        for x in range(int(m) - 12, int(m) + 13):
            d = abs(x - m) * 0.62 + abs(y - 7.5)
            if d < 7:
                met(img, x, y, (176, 58, 40) if d < 4.6 else (120, 78, 34))
    return img


def portraits():
    fond, sol = skins.rgb("#BFD9F2"), skins.rgb("#9DB8D2")
    for nom, peau, couleur in skins.fiches():
        img = skins.lire_png(TEX / peau)
        boites = skins.accessoire(skins.tenue(nom, couleur))
        tex, rects = skins.atlas(boites) if boites else (None, None)
        r = skins.rendu_3d(img, boites, tex, rects)
        for y in range(r.h):
            r.px[y] = [(0, 0, 0, 0) if p[:3] == fond else (70, 44, 20, 80) if p[:3] == sol else p for p in r.px[y]]
        r.png(TEX / peau.replace("amebots_", "amebots_livre_", 1))


if __name__ == "__main__":
    for nom, img in (("ouvert", ouvert(640, 400, True)), ("page", ouvert(330, 400, False)), ("couverture", couverture()),
                     ("bouton", bouton()), ("signet", signet()), ("avant", coin(-1)), ("apres", coin(1)), ("filet", filet())):
        img.png(TEX / f"amebots_livre_{nom}.png")
    portraits()
    print("livre :", ", ".join(f"{p.name[14:-4]} {p.stat().st_size // 1024} ko" for p in sorted(TEX.glob("amebots_livre_*.png"))))
