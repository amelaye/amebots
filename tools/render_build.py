#!/usr/bin/env python3
"""Rendu PNG d'une construction, sans client (skill build-design) : tools/render_build.py <bâtiment.json> <sortie.png>.

Entrée : JSON { noeuds: [[x, y, z, nom, param2, rôle?] …] } (tools/plan.lua, ou export d'une région du monde).
Chaque nœud est découpé en 4 × 4 × 4 sous-cubes selon sa forme : bloc, escalier (moitié basse + quart haut du côté
qui monte, d'après le facedir), dalle (basse ou haute), vitre plate (plaque), poteau (clôture, muret, lampadaire),
porte (plaque de deux blocs de haut), plante ou torche (petite touffe). Couleurs : moyenne des pixels opaques des
vraies textures (dessus et côté), trouvées dans .deps/ ; les textures de chaque nœud viennent de
<monde>/registered_nodes.json (mod de dev), sinon du nom du nœud. Image : vue isométrique depuis le sud-est (façade
avant et côté est), vue depuis le nord-ouest (arrière et côté ouest), élévation de la façade avant ; légende des
matériaux. Pas de dépendance (lecteur PNG intégré). Usage : python3 -I tools/render_build.py b.json sortie.png [--titre t]
"""
import json
import os
import re
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
N = 4  # sous-cubes par côté de nœud
NODES_JSON = os.path.join(ROOT, ".run", "user", "worlds", "dev", "registered_nodes.json")
FOND, LEGENDE = (191, 217, 242), (25, 25, 30)

# --- PNG -----------------------------------------------------------------------------------------------------------


def lire_png(chemin):
    """Pixels RGBA d'un PNG 8 bits (types 0, 2, 3, 4, 6) ou palette 1/2/4 bits. Renvoie (l, h, [rgba…])."""
    data = open(chemin, "rb").read()
    pos, idat, pal, trns = 8, b"", None, None
    w = h = prof = coul = 0
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        c = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if typ == b"IHDR":
            w, h, prof, coul, _, _, entrelace = struct.unpack(">IIBBBBB", c)
            if entrelace:
                return None
        elif typ == b"PLTE":
            pal = [tuple(c[i:i + 3]) for i in range(0, len(c), 3)]
        elif typ == b"tRNS":
            trns = c
        elif typ == b"IDAT":
            idat += c
    canaux = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[coul]
    bpp = max(1, canaux * prof // 8)
    ligne = (w * canaux * prof + 7) // 8
    brut, out, prec, i = zlib.decompress(idat), [], bytearray(ligne), 0
    for _ in range(h):
        f, cur = brut[i], bytearray(brut[i + 1:i + 1 + ligne])
        i += 1 + ligne
        for x in range(ligne):
            a = cur[x - bpp] if x >= bpp else 0
            b, cc = prec[x], (prec[x - bpp] if x >= bpp else 0)
            if f == 1:
                cur[x] = (cur[x] + a) & 255
            elif f == 2:
                cur[x] = (cur[x] + b) & 255
            elif f == 3:
                cur[x] = (cur[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - cc
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - cc)
                cur[x] = (cur[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else cc)) & 255
        prec = cur
        for x in range(w):
            if prof == 8:
                v = cur[x * canaux:(x + 1) * canaux]
            else:
                bit = x * prof
                v = [(cur[bit // 8] >> (8 - prof - bit % 8)) & ((1 << prof) - 1)]
            if coul == 6:
                out.append(tuple(v))
            elif coul == 2:
                out.append(tuple(v) + (255,))
            elif coul == 0:
                out.append((v[0], v[0], v[0], 255))
            elif coul == 4:
                out.append((v[0], v[0], v[0], v[1]))
            else:
                r, g, b = pal[v[0]]
                out.append((r, g, b, trns[v[0]] if trns and v[0] < len(trns) else 255))
    return w, h, out


def ecrire_png(chemin, w, h, px):
    brut = b"".join(b"\x00" + bytes(c for p in px[y * w:(y + 1) * w] for c in p) for y in range(h))

    def bloc(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(chemin, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + bloc(b"IDAT", zlib.compress(brut, 9)) + bloc(b"IEND", b""))


# --- couleurs des nœuds ----------------------------------------------------------------------------------------------
TEXTURES = {}


def indexer_textures():
    audit = os.path.join(ROOT, "..", "Awards", ".audit_src")  # mods de métier d'Inge (J9), lus sur place
    for base in [os.path.join(ROOT, ".deps", "games"), os.path.join(ROOT, ".deps", "mods")] + [
            os.path.join(audit, m) for m in ("celevator", "technic", "mesecons", "digilines", "pipeworks",
                                             os.path.join("techage_modpack", "techage"))]:
        for dossier, _, fichiers in os.walk(base):
            for f in fichiers:
                if f.endswith(".png"):
                    TEXTURES.setdefault(f, os.path.join(dossier, f))


MOYENNES = {}


def moyenne(fichier):
    if fichier not in MOYENNES:
        MOYENNES[fichier] = None
        chemin = TEXTURES.get(fichier)
        if chemin:
            lu = lire_png(chemin)
            if lu:
                opaques = [p for p in lu[2] if p[3] > 128]
                if opaques:
                    MOYENNES[fichier] = tuple(sum(p[i] for p in opaques) // len(opaques) for i in range(3))
    return MOYENNES[fichier]


def fichier_de(tile):
    m = re.search(r"([A-Za-z0-9_\-]+\.png)", tile or "")
    return m.group(1) if m else None


EXCEPTIONS = {"stonebrick": "stone_brick", "desert_stonebrick": "desert_stone_brick", "straw": "farming_straw",
              "sandstonebrick": "sandstone_brick"}


def tuiles_devinees(nom):
    mod, item = nom.split(":", 1)
    m = re.match(r"(stair|slab)_(?:inner_|outer_)?(.+)$", item) if mod == "stairs" else None
    if m:
        mat = m.group(2)
        e = EXCEPTIONS.get(mat, mat)
        return [e + ".png" if e.startswith("farming_") else "default_" + e + ".png"]
    if mod == "default" and item.endswith("tree"):
        return ["default_" + item + "_top.png", "default_" + item + "_top.png", "default_" + item + ".png"]
    return [mod + "_" + item + ".png"]


def couleurs(nom, noeuds_def):
    """(dessus, côté) d'un nœud, en RGB."""
    d = noeuds_def.get(nom)
    tiles = (d or {}).get("tiles") or tuiles_devinees(nom)
    fichiers = [fichier_de(t) for t in tiles]
    dessus = moyenne(fichiers[0]) if fichiers and fichiers[0] else None
    cote = moyenne(fichiers[min(2, len(fichiers) - 1)]) if fichiers and fichiers[-1] else None
    gris = (150, 150, 150)
    return dessus or cote or gris, cote or dessus or gris


# --- formes en sous-cubes ----------------------------------------------------------------------------------------------
def repere0(i, k, f):
    """(i, k) d'un sous-cube ramené dans le repère du facedir 0 (rotation inverse de f quarts de tour)."""
    a, b = i - (N - 1) / 2, k - (N - 1) / 2
    for _ in range(f):
        a, b = -b, a
    return a + (N - 1) / 2, b + (N - 1) / 2


# Formes découpées, dans le repère du facedir 0 (lues dans les boîtes de stairs et de moreblocks) : un escalier et une
# pente montent vers +Z ; un angle saillant (outer) a sa pointe en (−X, +Z) ; un angle rentrant (inner) est haut le long
# de +Z et de −X.
FORMES = {
    "escalier": lambda i, j, k: j < N // 2 or k >= N / 2,
    "escalier_outer": lambda i, j, k: j < N // 2 or (i < N / 2 and k >= N / 2),
    "escalier_inner": lambda i, j, k: j < N // 2 or k >= N / 2 or i < N / 2,
    "pente": lambda i, j, k: j <= k,
    "pente_outer": lambda i, j, k: j <= min(k, N - 1 - i),
    "pente_inner": lambda i, j, k: j <= max(k, N - 1 - i),
    "pente_half": lambda i, j, k: j <= k // 2,
    "dalle": lambda i, j, k: j < N // 2,
}


def decoupe(nom):
    """Forme découpée d'un nœud de stairs ou de moreblocks (clé de FORMES), ou None."""
    mod, item = nom.split(":", 1)
    if mod not in ("stairs", "moreblocks"):
        return None
    for famille, nom_forme in (("stair_", "escalier"), ("slope_", "pente"), ("slab_", "dalle")):
        if item.startswith(famille):
            if nom_forme == "dalle":
                return "dalle"
            if item.startswith(famille + "outer_") or "_outer" in item:
                return nom_forme + "_outer"
            if item.startswith(famille + "inner_") or "_inner" in item:
                return nom_forme + "_inner"
            if nom_forme == "pente" and "_half" in item:
                return "pente_half"
            return nom_forme
    return None


def tourner(x, y, z, param2):
    """Un point de la boîte d'un nœud (facedir 0) dans le monde : la rotation du moteur (mapnode.cpp)."""
    def tour(a, b, q):  # q quarts de tour
        for _ in range(q % 4):
            a, b = -b, a
        return a, b
    axe, q = divmod(param2 % 32 % 24, 4)  # au-delà de 32 : les bouts reliés (tubelib2)
    if axe == 0:
        x, z = tour(x, z, -q)
    elif axe in (1, 2):
        y, z = tour(y, z, 1 if axe == 1 else -1)
        x, y = tour(x, y, q if axe == 1 else -q)
    elif axe in (3, 4):
        x, y = tour(x, y, -1 if axe == 3 else 1)
        y, z = tour(y, z, q if axe == 3 else -q)
    else:
        x, y = tour(x, y, 2)
        x, z = tour(x, z, q)
    return x, y, z


def forme_boite(boites, param2):
    """Sous-cubes touchés par les boîtes d'un nœud (tuyau, axe, câble)."""
    pris = set()
    for b in boites:
        p, q = tourner(b[0], b[1], b[2], param2), tourner(b[3], b[4], b[5], param2)
        bornes = []
        for u, v in zip(p, q):
            u, v = min(u, v) + 0.5, max(u, v) + 0.5
            milieu = max(0, min(N - 1, int((u + v) / 2 * N)))
            dedans = [i for i in range(N) if u * N <= i + 0.5 <= v * N]
            bornes.append(dedans or [milieu])
        pris.update((i, j, k) for i in bornes[0] for j in bornes[1] for k in bornes[2])
    return sorted(pris)


def forme(nom, param2, d):
    """Sous-cubes (i, j, k) d'un nœud (i : x, j : y, k : z ; 0..N−1)."""
    tout = [(i, j, k) for i in range(N) for j in range(N) for k in range(N)]
    dt = (d or {}).get("drawtype", "normal")
    cle = decoupe(nom)
    if cle:
        f, renverse = param2 % 4, param2 >= 20
        test = FORMES[cle]
        res = []
        for i, j, k in tout:
            i0, k0 = repere0(i, k, f)
            if test(i0, N - 1 - j if renverse else j, k0):
                res.append((i, j, k))
        return res
    if (d or {}).get("boite") and nom.startswith(("techage:", "chair_lift:", "power_generators:")):
        return forme_boite(d["boite"], param2 if "facedir" in d.get("paramtype2", "") else 0)
    if nom.startswith("xpanes:") or dt == "glasslike_framed_optional" and "pane" in nom:
        le_long_de_x = param2 % 2 == 0
        return [(i, j, k) for i, j, k in tout if (k == N // 2 if le_long_de_x else i == N // 2)]
    if nom.startswith("doors:door_"):
        return [(i, j, k) for i in range(N) for j in range(2 * N) for k in (0,)]
    if ":wire_" in nom or nom.startswith(("technic:lv_cable", "pipeworks:tube")):  # fil au sol, câble, tube
        bas = 0 if ":wire_" in nom else 1
        return [(i, j, k) for i, j, k in tout if j == bas and (1 <= i <= 2 or 1 <= k <= 2)]
    if nom.startswith(("celevator:guide_rail", "celevator:tape")):
        return [(i, j, k) for i, j, k in tout if 1 <= i <= 2 and 1 <= k <= 2]
    if nom.startswith("celevator:callbutton"):  # une plaque contre son mur (façade au sud)
        return [(i, j, k) for i, j, k in tout if k == N - 1 and 1 <= i <= 2 and j <= 2]
    if nom.startswith(("mesecons_lamp:", "mesecons_solarpanel:", "mesecons_gates:")):
        return [(i, j, k) for i, j, k in tout if j == 0]
    if "ladder" in nom:  # échelle : une plaque contre le mur qui la porte (wallmounted)
        cote = {2: lambda i, k: i == N - 1, 3: lambda i, k: i == 0, 4: lambda i, k: k == N - 1,
                5: lambda i, k: k == 0}.get(param2, lambda i, k: k == N - 1)
        return [(i, j, k) for i, j, k in tout if cote(i, k)]
    if "fence" in nom or nom.startswith("walls:") or "post_light" in nom:
        return [(i, j, k) for i, j, k in tout if 1 <= i <= 2 and 1 <= k <= 2]
    if dt in ("plantlike", "torchlike") or "torch" in nom or nom.startswith("flowers:"):
        return [(i, j, k) for i, j, k in tout if 1 <= i <= 2 and 1 <= k <= 2 and j <= 2]
    return tout


def est_verre(nom, d):
    return "glass" in nom or nom.startswith("xpanes:") or (d or {}).get("drawtype", "").startswith("glasslike")


# --- rendu -------------------------------------------------------------------------------------------------------
class Toile:
    def __init__(self, w, h, fond):
        self.w, self.h = w, h
        self.px = [fond] * (w * h)

    def quad(self, pts, c):
        """Remplit un quadrilatère convexe (sommets dans l'ordre)."""
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        for y in range(max(0, int(min(ys))), min(self.h, int(max(ys)) + 1)):
            for x in range(max(0, int(min(xs))), min(self.w, int(max(xs)) + 1)):
                cx, cy, dedans = x + 0.5, y + 0.5, True
                signe = 0
                for a in range(4):
                    (x1, y1), (x2, y2) = pts[a], pts[(a + 1) % 4]
                    v = (x2 - x1) * (cy - y1) - (y2 - y1) * (cx - x1)
                    if v != 0:
                        if signe == 0:
                            signe = 1 if v > 0 else -1
                        elif (v > 0) != (signe > 0):
                            dedans = False
                            break
                if dedans:
                    self.px[y * self.w + x] = c


def ombrer(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c)


def sous_cubes(noeuds, noeuds_def):
    """{(X, Y, Z): (couleur_dessus, couleur_cote, verre)} en coordonnées de sous-cubes."""
    cubes = {}
    for n in noeuds:
        x, y, z, nom, p2 = n[0], n[1], n[2], n[3], n[4] if len(n) > 4 else 0
        d = noeuds_def.get(nom)
        dessus, cote = couleurs(nom, noeuds_def)
        verre = est_verre(nom, d)
        if verre:
            dessus = cote = (176, 206, 222)
        for i, j, k in forme(nom, p2 or 0, d):
            cubes[(x * N + i, y * N + j, z * N + k)] = (dessus, cote, verre)
    return cubes


def vue_iso(cubes, s, retourner):
    """Isométrique : caméra au sud-est (façade avant, côté est) ; retourner : nord-ouest. s : pixels par sous-cube."""
    pts = {}
    for (X, Y, Z), v in cubes.items():
        u, w = (X, -Z) if not retourner else (-X, Z)
        pts[(u, Y, w)] = v
    us, ws, ys = [p[0] for p in pts], [p[2] for p in pts], [p[1] for p in pts]
    umin, wmin, ymax = min(us), min(ws), max(ys)
    lx = (max(us) - umin + max(ws) - wmin + 2) * s
    ly = int((max(us) - umin + max(ws) - wmin + 2) * s / 2 + (ymax - min(ys) + 2) * s) + 2
    t = Toile(lx + 2 * s, ly + 2 * s, FOND)
    ox, oy = (max(ws) - wmin + 1) * s + s, (ymax + 1) * s + s

    def proj(u, y, w):
        return ox + (u - umin - (w - wmin)) * s, oy + ((u - umin) + (w - wmin)) * s / 2 - y * s
    for (u, y, w) in sorted(pts, key=lambda p: (p[0] + p[2], p[1])):
        dessus, cote, _ = pts[(u, y, w)]
        if (u, y + 1, w) not in pts:
            t.quad([proj(u, y + 1, w), proj(u + 1, y + 1, w), proj(u + 1, y + 1, w + 1), proj(u, y + 1, w + 1)], dessus)
        if (u, y, w + 1) not in pts:
            t.quad([proj(u, y + 1, w + 1), proj(u + 1, y + 1, w + 1), proj(u + 1, y, w + 1), proj(u, y, w + 1)],
                   ombrer(cote, 0.86))
        if (u + 1, y, w) not in pts:
            t.quad([proj(u + 1, y + 1, w), proj(u + 1, y + 1, w + 1), proj(u + 1, y, w + 1), proj(u + 1, y, w)],
                   ombrer(cote, 0.7))
    return t


def elevation(cubes, s):
    """Façade avant (vue du sud, sans perspective) : le sous-cube le plus proche (z le plus petit) de chaque colonne."""
    proche = {}
    for (X, Y, Z), v in cubes.items():
        if (X, Y) not in proche or Z < proche[(X, Y)][0]:
            proche[(X, Y)] = (Z, v)
    xs, ys = [p[0] for p in proche], [p[1] for p in proche]
    t = Toile((max(xs) - min(xs) + 3) * s, (max(ys) - min(ys) + 3) * s, FOND)
    zs = [z for z, _ in proche.values()]
    zmin, zmax = min(zs), max(zs)
    for (X, Y), (Z, v) in proche.items():
        f = 1.0 - 0.35 * (Z - zmin) / max(1, zmax - zmin)  # le plus loin, le plus sombre : on lit le relief
        x0, y0 = (X - min(xs) + 1) * s, (max(ys) - Y + 1) * s
        t.quad([(x0, y0), (x0 + s, y0), (x0 + s, y0 + s), (x0, y0 + s)], ombrer(v[1], f))
    return t


def assembler(toiles, legende, titre):
    w = sum(t.w for t in toiles) + 10 * (len(toiles) + 1)
    hl = 14 * ((len(legende) + 2) // 3) + 26
    h = max(t.h for t in toiles) + hl
    out = Toile(w, h, FOND)
    x0 = 10
    for t in toiles:
        for y in range(t.h):
            out.px[y * w + x0:y * w + x0 + t.w] = t.px[y * t.w:(y + 1) * t.w]
        x0 += t.w + 10
    y0 = h - hl
    for y in range(y0, h):
        out.px[y * w:(y + 1) * w] = [LEGENDE] * w
    for i, (nom, c, n) in enumerate(legende):  # carrés de couleur ; les noms sont dans le rapport texte
        x, y = 10 + (i % 3) * (w // 3), y0 + 8 + 14 * (i // 3)
        out.quad([(x, y), (x + 10, y), (x + 10, y + 10), (x, y + 10)], c)
    return out


def main():
    args, titre, brut = [], "", sys.argv[1:]
    while brut:
        a = brut.pop(0)
        if a == "--titre" and brut:
            titre = brut.pop(0)
        elif not a.startswith("--"):
            args.append(a)
    if len(args) != 2:
        sys.exit(__doc__)
    bat = json.load(open(args[0], encoding="utf-8"))
    # un export du moteur (core.write_json) écrit les nombres en flottants : -16.0
    bat["noeuds"] = [[int(round(n[0])), int(round(n[1])), int(round(n[2])), n[3], int(n[4] if len(n) > 4 else 0)]
                     + list(n[5:]) for n in bat["noeuds"]]
    noeuds_def = json.load(open(NODES_JSON, encoding="utf-8")) if os.path.exists(NODES_JSON) else {}
    noeuds_def.update(bat.get("defs") or {})  # ce que l'export sait de ses nœuds (tests d'intégration)
    indexer_textures()
    cubes = sous_cubes(bat["noeuds"], noeuds_def)
    comptes = {}
    for n in bat["noeuds"]:
        comptes[n[3]] = comptes.get(n[3], 0) + 1
    legende = [(nom, couleurs(nom, noeuds_def)[1], c) for nom, c in sorted(comptes.items(), key=lambda x: -x[1])]
    toiles = [vue_iso(cubes, 3, False), vue_iso(cubes, 3, True), elevation(cubes, 3)]
    img = assembler(toiles, legende, titre)
    ecrire_png(args[1], img.w, img.h, img.px)
    print(f"{args[1]} : {len(bat['noeuds'])} nœuds, {len(comptes)} matériaux")
    for nom, _, c in legende:
        print(f"  {c:4} {nom}")


if __name__ == "__main__":
    main()
