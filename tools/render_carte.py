#!/usr/bin/env python3
"""Vue de dessus d'une région du monde de dev, en PNG, sans client ni dépendance (tools/render_carte.py).

Entrée : <monde>/amebots_carte.json, écrit par le mod de dev amebots_dev (ligne « carte<TAB>rayon » de la boîte
d'entrée) : sol de chaque colonne (hauteur et nœud du dessus), zones areas et blocs de protection, repères, bots
(couleur de la fiche, position, trajet). Sortie : PNG, nord en haut (+z), 6 pixels par bloc.
Dessin : couleur du nœud du dessus (palette par mots-clés), éclairée selon la hauteur et le relief ; zones des humains
en rouge avec le nom du propriétaire, zones des bots en bleu ; repères en blanc ; trajet de chaque bot dans sa
couleur, départ en carré, arrivée en disque, surnom à côté ; légende en bas. Colonnes non chargées : gris foncé.
Une ville (champ « ville » : le plan de plans/ville.lua, en coordonnées du monde) : rues, place, parcelles à la couleur de
leur fonction, un trait épais du côté de la rue, le numéro au milieu ; pleine : finie, rayée : en chantier, claire :
encore libre. tools/ville.lua écrit la même carte, hors du moteur.

Usage : python3 -I tools/render_carte.py <amebots_carte.json> <sortie.png> [--titre "…"]
Appelé automatiquement par tools/scenario.py à la fin de chaque scénario.
"""
import json
import struct
import sys
import unicodedata
import zlib

PX = 6  # pixels par bloc

# Nœud du dessus -> couleur, par mots-clés (premier qui correspond).
PALETTE = [
    ("lava", (230, 90, 20)), ("river_water", (60, 120, 200)), ("water", (40, 90, 180)), ("ice", (180, 220, 240)),
    ("snow", (240, 245, 250)), ("dry_grass", (190, 170, 90)), ("coniferous_litter", (95, 110, 55)),
    ("rainforest_litter", (90, 100, 40)), ("dirt_with_grass", (90, 150, 60)), ("grass", (100, 160, 70)),
    ("permafrost", (120, 110, 100)), ("dirt", (130, 95, 60)), ("desert_sand", (215, 180, 120)),
    ("silver_sand", (205, 200, 185)), ("sand", (225, 210, 150)), ("gravel", (140, 130, 120)),
    ("desert_stone", (190, 120, 80)), ("sandstone", (210, 190, 140)), ("obsidian", (30, 25, 40)),
    ("cobble", (120, 120, 120)), ("stone", (135, 135, 135)), ("needles", (40, 80, 50)), ("leaves", (50, 110, 40)),
    ("cactus", (70, 140, 60)), ("tree", (100, 70, 40)), ("wood", (170, 130, 80)), ("protector", (200, 30, 30)),
    ("brick", (170, 80, 60)), ("glass", (190, 220, 230)), ("rail", (90, 90, 100)), ("flower", (200, 80, 160)),
    ("mese", (220, 210, 40)), ("ore", (150, 140, 120)),
]
INCONNU = (180, 120, 180)
VIDE = (45, 45, 50)
HUMAIN, BOT, BLANC, NOIR = (230, 40, 40), (70, 140, 240), (255, 255, 255), (0, 0, 0)

# Police 3 × 5 (majuscules sans accent, chiffres) : 5 lignes de 3 bits.
POLICE = {
    "A": "010101111101101", "B": "110101110101110", "C": "011100100100011", "D": "110101101101110",
    "E": "111100110100111", "F": "111100110100100", "G": "011100101101011", "H": "101101111101101",
    "I": "111010010010111", "J": "001001001101010", "K": "101101110101101", "L": "100100100100111",
    "M": "101111111101101", "N": "110101101101101", "O": "010101101101010", "P": "110101110100100",
    "Q": "010101101110011", "R": "110101110101101", "S": "011100010001110", "T": "111010010010010",
    "U": "101101101101111", "V": "101101101101010", "W": "101101111111101", "X": "101101010101101",
    "Y": "101101010010010", "Z": "111001010100111", "0": "111101101101111", "1": "010110010010111",
    "2": "110001010100111", "3": "110001010001110", "4": "101101111001001", "5": "111100110001110",
    "6": "011100111101111", "7": "111001010010010", "8": "111101111101111", "9": "111101111001110",
    " ": "000000000000000", "-": "000000111000000", "^": "010101000000000", "_": "000000000000111", ":": "000010000010000", ".": "000000000000010",
    "'": "010010000000000", "(": "010100100100010", ")": "010001001001010", ",": "000000000010100",
}


def sans_accent(s):
    s = unicodedata.normalize("NFD", s or "")
    return "".join(c for c in s if unicodedata.category(c) != "Mn").upper()


class Image:
    def __init__(self, w, h, fond=VIDE):
        self.w, self.h = w, h
        self.px = [bytearray(bytes(fond) * w) for _ in range(h)]

    def pose(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][3 * x:3 * x + 3] = bytes(c)

    def rect(self, x1, y1, x2, y2, c, plein=True):
        for y in range(max(0, y1), min(self.h, y2 + 1)):
            if plein or y in (y1, y2):
                for x in range(max(0, x1), min(self.w, x2 + 1)):
                    self.pose(x, y, c)
            else:
                self.pose(x1, y, c)
                self.pose(x2, y, c)

    def ligne(self, x1, y1, x2, y2, c, epais=1):
        dx, dy = abs(x2 - x1), -abs(y2 - y1)
        sx, sy = (1 if x1 < x2 else -1), (1 if y1 < y2 else -1)
        err = dx + dy
        while True:
            self.rect(x1 - epais // 2, y1 - epais // 2, x1 + epais // 2, y1 + epais // 2, c)
            if x1 == x2 and y1 == y2:
                return
            e2 = 2 * err
            if e2 >= dy:
                err, x1 = err + dy, x1 + sx
            if e2 <= dx:
                err, y1 = err + dx, y1 + sy

    def disque(self, cx, cy, r, c):
        for y in range(-r, r + 1):
            for x in range(-r, r + 1):
                if x * x + y * y <= r * r:
                    self.pose(cx + x, cy + y, c)

    def texte(self, x, y, s, c, echelle=2, contour=NOIR):
        s = sans_accent(s)
        for passe in (contour, c) if contour else (c,):
            d = 1 if passe is contour and contour else 0
            for i, ch in enumerate(s):
                g = POLICE.get(ch, POLICE[" "])
                for k, bit in enumerate(g):
                    if bit == "1":
                        gx, gy = x + i * 4 * echelle + (k % 3) * echelle, y + (k // 3) * echelle
                        self.rect(gx - d, gy - d, gx + echelle - 1 + d, gy + echelle - 1 + d, passe)

    def png(self, chemin):
        brut = zlib.compress(b"".join(b"\x00" + bytes(l) for l in self.px), 9)

        def bloc(typ, data):
            return struct.pack(">I", len(data)) + typ + data + struct.pack(">I", zlib.crc32(typ + data) & 0xFFFFFFFF)
        with open(chemin, "wb") as f:
            f.write(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0))
                    + bloc(b"IDAT", brut) + bloc(b"IEND", b""))


def couleur_noeud(nom):
    for mot, c in PALETTE:
        if mot in nom:
            return c
    return INCONNU


def rgb(hexa, defaut=(255, 200, 0)):
    try:
        h = hexa.strip().strip('"').lstrip("#")
        return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
    except (AttributeError, ValueError):
        return defaut


def eclaircir(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c)


def entiers(x):
    """Le moteur écrit les nombres en flottants (8192.0) et une table vide en null : on remet des entiers."""
    if isinstance(x, dict):
        return {k: entiers(v) for k, v in x.items()}
    if isinstance(x, list):
        return [entiers(v) for v in x]
    return int(x) if isinstance(x, float) and x.is_integer() else x


# Fonction d'une parcelle -> nom, couleur (ville).
FONCTIONS = {
    "maison": ("maison", (205, 120, 85)), "halle": ("halle", (150, 90, 150)), "tour": ("tour", (110, 80, 170)),
    "marche": ("marche", (230, 170, 60)), "entrepot": ("entrepot", (150, 120, 90)), "jardin": ("jardin", (90, 190, 90)),
    "atelier": ("atelier", (120, 130, 150)), "gare": ("gare", (60, 90, 170)), "entree_mine": ("mine", (70, 60, 60)),
    "ferme": ("ferme", (215, 205, 90)), "station_telesiege": ("telesiege", (90, 180, 200)),
}
CHAUSSEE, TROTTOIR = (95, 90, 88), (165, 160, 150)


def dessiner_ville(img, ville, ecran):
    """Rues, place et parcelles, par-dessus le terrain."""
    def coins(p, r=0):
        a, b = ecran(p["x0"] + r, p["z1"] - r), ecran(p["x1"] - r, p["z0"] + r)
        return a[0] - PX // 2, a[1] - PX // 2, b[0] + PX // 2 - 1, b[1] + PX // 2 - 1
    voirie = [p for p in ville["parcelles"] if p["fonction"] in ("rue", "place")]
    for passe, couleur in ((0, TROTTOIR), (1, CHAUSSEE)):  # tous les trottoirs d'abord : les carrefours restent ouverts
        for p in voirie:
            x0, y0, x1, y1 = coins(p)
            if p["fonction"] == "rue" and passe:
                if p["x1"] - p["x0"] >= p["z1"] - p["z0"]:
                    y0, y1 = y0 + PX, y1 - PX
                else:
                    x0, x1 = x0 + PX, x1 - PX
            if p["fonction"] == "place" and passe:
                x0, y0, x1, y1 = x0 + PX, y0 + PX, x1 - PX, y1 - PX
            libre = p.get("etat", "finie") != "finie"
            for y in range(y0, y1 + 1):
                for x in range(x0, x1 + 1):
                    if not libre or (x + y) % 6 < 3:
                        img.pose(x, y, couleur)
    for p in ville["parcelles"]:
        x0, y0, x1, y1 = coins(p)
        if p["fonction"] == "place":
            cx, cy, r = (x0 + x1) // 2, (y0 + y1) // 2, (x1 - x0) // 5
            img.disque(cx, cy, r, TROTTOIR)
            img.disque(cx, cy, r * 2 // 3, (70, 130, 210))
        elif p["fonction"] != "rue":
            nom, c = FONCTIONS.get(p["fonction"], ("?", INCONNU))
            etat = p.get("etat", "finie")
            for y in range(y0, y1 + 1):
                for x in range(x0, x1 + 1):
                    if etat == "finie" or (etat == "prise" and (x + y) % 8 < 5) or (x + y) % 8 < 1:
                        img.pose(x, y, c)
            img.rect(x0, y0, x1, y1, eclaircir(c, 0.55), plein=False)
            e = 3
            bande = {"sud": (x0, y1 - e, x1, y1), "nord": (x0, y0, x1, y0 + e), "ouest": (x0, y0, x0 + e, y1),
                     "est": (x1 - e, y0, x1, y1)}.get(p.get("facade"))
            if bande:
                img.rect(*bande, eclaircir(c, 0.45))
        if p["fonction"] != "rue":
            s = str(p["id"])
            img.texte((x0 + x1) // 2 - 4 * len(s), (y0 + y1) // 2 - 5, s, BLANC)


def rendre(carte, sortie, titre=""):
    carte = {k: (v if v is not None else []) for k, v in entiers(carte).items()}
    x1, z1, x2, z2 = carte["x1"], carte["z1"], carte["x2"], carte["z2"]
    larg, prof = x2 - x1 + 1, z2 - z1 + 1
    noeuds, sol = carte["noeuds"], carte["sol"]
    ville = carte.get("ville") or None
    presentes = [f for f in FONCTIONS if ville and any(p["fonction"] == f for p in ville["parcelles"])]
    legende_h = 30 + 14 * ((len(carte.get("bots", [])) + 2) // 3 + 1)  # bots, zones, puis coordonnées
    legende_h += 14 * ((len(presentes) + 3) // 4)
    img = Image(larg * PX, prof * PX + 20 + legende_h)
    haut = 20  # bandeau du titre

    def h(i, k):  # hauteur de la colonne (i : x - x1, k : z - z1), ou None
        if 0 <= i < larg and 0 <= k < prof:
            c = sol[k * larg + i]
            return c[0] if c else None
        return None

    hauteurs = [c[0] for c in sol if c]
    hmin, hmax = (min(hauteurs), max(hauteurs)) if hauteurs else (0, 1)
    for k in range(prof):
        for i in range(larg):
            c = sol[k * larg + i]
            if not c:
                continue
            y, n = c
            base = couleur_noeud(noeuds[n])
            f = 0.8 + 0.4 * (y - hmin) / max(1, hmax - hmin)
            ho, he = h(i - 1, k), h(i + 1, k)
            if ho is not None and he is not None:
                f += 0.05 * max(-3, min(3, ho - he))
            if "water" not in noeuds[n] and h(i, k + 1) is not None:
                f += 0.04 * max(-3, min(3, y - h(i, k + 1)))
            px, py = i * PX, haut + (prof - 1 - k) * PX
            img.rect(px, py, px + PX - 1, py + PX - 1, eclaircir(base, f))

    def ecran(x, z):
        return int((x - x1) * PX + PX // 2), int(haut + (z2 - z) * PX + PX // 2)

    if ville:
        dessiner_ville(img, ville, ecran)
    for zone in carte.get("zones", []):
        p1, p2 = zone["p1"], zone["p2"]
        a = ecran(min(p1["x"], p2["x"]), max(p1["z"], p2["z"]))
        b = ecran(max(p1["x"], p2["x"]), min(p1["z"], p2["z"]))
        c = HUMAIN if zone.get("humain") else BOT
        img.rect(a[0] - PX // 2, a[1] - PX // 2, b[0] + PX // 2, b[1] + PX // 2, c, plein=False)
        img.rect(a[0] - PX // 2 + 1, a[1] - PX // 2 + 1, b[0] + PX // 2 - 1, b[1] + PX // 2 - 1, c, plein=False)
        if zone.get("humain"):
            img.texte(a[0], a[1], zone.get("owner", ""), HUMAIN)
    for p in carte.get("protecteurs", []):
        x, y = ecran(p["x"], p["z"])
        img.rect(x - 3, y - 3, x + 3, y + 3, HUMAIN)
    for nom, p in sorted(carte.get("reperes", {}).items()):
        x, y = ecran(p["x"], p["z"])
        img.ligne(x - 6, y, x + 6, y, BLANC, 2)
        img.ligne(x, y - 6, x, y + 6, BLANC, 2)
        img.texte(x + 8, y + 4, nom, BLANC)  # sous le repère : le nom d'un bot posé là s'écrit au-dessus
    for j, b in enumerate(carte.get("bots", [])):
        c = rgb(b.get("couleur"))
        trajet = [ecran(p[0], p[1]) for p in b.get("trajet", [])]
        for (ax, ay), (bx, by) in zip(trajet, trajet[1:]):
            img.ligne(ax, ay, bx, by, NOIR, 4)
        for (ax, ay), (bx, by) in zip(trajet, trajet[1:]):
            img.ligne(ax, ay, bx, by, c, 2)
        if trajet:
            sx, sy = trajet[0]
            img.rect(sx - 4, sy - 4, sx + 4, sy + 4, NOIR)
            img.rect(sx - 3, sy - 3, sx + 3, sy + 3, c)
        if b.get("pos"):
            x, y = ecran(b["pos"]["x"], b["pos"]["z"])
            img.disque(x, y, 6, NOIR)
            img.disque(x, y, 5, c)
            img.texte(x + 8, y - 12 if j % 2 == 0 else y + 4, b.get("surnom", ""), c)  # voisins : dessus, dessous

    img.rect(0, 0, img.w - 1, haut - 1, (25, 25, 30))
    img.texte(4, 5, titre or "vue de dessus", BLANC, contour=None)
    img.texte(img.w - 4 - 8 * 7, 5, "NORD ^", BLANC, contour=None)
    y0 = haut + prof * PX + 6
    img.rect(0, y0 - 6, img.w - 1, img.h - 1, (25, 25, 30))
    for j, b in enumerate(carte.get("bots", [])):
        x, y = 6 + (j % 3) * (img.w // 3), y0 + 14 * (j // 3)
        img.rect(x, y, x + 9, y + 9, rgb(b.get("couleur")))
        img.texte(x + 14, y, b.get("surnom", ""), BLANC, contour=None)
    j = len(carte.get("bots", []))
    x, y = 6, y0 + 14 * ((j + 2) // 3)
    img.rect(x, y, x + 9, y + 9, HUMAIN, plein=False)
    img.texte(x + 14, y, "zone d'un humain", BLANC, contour=None)
    x += img.w // 3
    img.rect(x, y, x + 9, y + 9, BOT, plein=False)
    img.texte(x + 14, y, "zone des bots", BLANC, contour=None)
    for j, f in enumerate(presentes):
        x, y2 = 6 + (j % 4) * (img.w // 4), y + 14 + 14 * (j // 4)
        img.rect(x, y2, x + 9, y2 + 9, FONCTIONS[f][1])
        img.texte(x + 14, y2, FONCTIONS[f][0], BLANC, contour=None)
    y += 14 * ((len(presentes) + 3) // 4)
    img.texte(6, y + 14, f"x {x1} a {x2}, z {z1} a {z2} ; 1 bloc = {PX} px", (170, 170, 170), echelle=1, contour=None)
    img.png(sortie)


def main():
    args = [a for a in sys.argv[1:]]
    titre = ""
    if "--titre" in args:
        i = args.index("--titre")
        titre = args[i + 1] if i + 1 < len(args) else ""
        del args[i:i + 2]
    if len(args) != 2:
        sys.exit(__doc__)
    with open(args[0], encoding="utf-8") as f:
        rendre(json.load(f), args[1], titre)


if __name__ == "__main__":
    main()
