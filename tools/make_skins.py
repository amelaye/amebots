#!/usr/bin/env python3
"""Peaux des AmeBots (docs/PEAUX.md, skill peaux) : textures 64 × 32 du modèle character.b3d de player_api.

Pour chaque fiche de bots/personas/ (nom du fichier de peau et couleur du métier lus dans la fiche) :
  textures/<peau>.png                    texture 64 × 32 RGBA
  tests/_tmp/peaux/<peau>_x8.png         texture agrandie × 8
  tests/_tmp/peaux/<peau>_planche.png    face / dos / profil reconstitués, × 8
  tests/_tmp/peaux/planches.png          toutes les planches côte à côte (à relire avec Read)
Contrôles automatiques : 64 × 32 ; face de la tête blanche unie (#F4F4F4) sous la coiffe (2 rangées au plus) ;
côtés et dos de la tête blancs sous la coiffe ; aucune zone de « peau » colorée (avant-bras nus blancs, mains
blanches ou gantées) ; couleur du métier visible sur la face du torse. Code de sortie 1 si un contrôle échoue.

Dessins originaux (CC BY-SA 4.0). Bibliothèque standard seulement (zlib, struct) : pas de Pillow.
Usage : python3 -I tools/make_skins.py [--check]   (--check : contrôle les textures existantes sans les réécrire)
"""
import pathlib
import re
import struct
import sys
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
BLANC = "#F4F4F4"
W, H = 64, 32

# Gabarit classique 64 × 32 (docs/PEAUX.md §2) : (x, y) du coin de chaque face ; tailles (largeur, hauteur).
PARTIES = {
    "tete": {"taille": (8, 8, 8), "faces": {"dessus": (8, 0), "dessous": (16, 0), "droite": (0, 8), "face": (8, 8),
                                            "gauche": (16, 8), "dos": (24, 8)}},
    "chapeau": {"taille": (8, 8, 8), "faces": {"dessus": (40, 0), "dessous": (48, 0), "droite": (32, 8),
                                               "face": (40, 8), "gauche": (48, 8), "dos": (56, 8)}},
    "corps": {"taille": (8, 12, 4), "faces": {"dessus": (20, 16), "dessous": (28, 16), "droite": (16, 20),
                                              "face": (20, 20), "gauche": (28, 20), "dos": (32, 20)}},
    "bras": {"taille": (4, 12, 4), "faces": {"dessus": (44, 16), "dessous": (48, 16), "droite": (40, 20),
                                             "face": (44, 20), "gauche": (48, 20), "dos": (52, 20)}},
    "jambe": {"taille": (4, 12, 4), "faces": {"dessus": (4, 16), "dessous": (8, 16), "droite": (0, 20),
                                              "face": (4, 20), "gauche": (8, 20), "dos": (12, 20)}},
}


def taille_face(partie, face):
    l, h, p = PARTIES[partie]["taille"]
    if face in ("dessus", "dessous"):
        return l, p
    if face in ("droite", "gauche"):
        return p, h
    return l, h


# --- couleurs ---------------------------------------------------------------------------------------------------
def rgb(hexa):
    hexa = hexa.lstrip("#")
    return tuple(int(hexa[i:i + 2], 16) for i in (0, 2, 4))


def nuance(hexa, f):
    """f < 1 : ombre ; f > 1 : clair (docs/PEAUX.md : −25 % / +20 %)."""
    r, g, b = rgb(hexa)
    if f < 1:
        return "#%02X%02X%02X" % tuple(int(c * f) for c in (r, g, b))
    return "#%02X%02X%02X" % tuple(min(255, int(c + (255 - c) * (f - 1))) for c in (r, g, b))


def ombre(c):
    return nuance(c, 0.75)


def clair(c):
    return nuance(c, 1.2)


# --- image ------------------------------------------------------------------------------------------------------
class Image:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[(0, 0, 0, 0)] * w for _ in range(h)]

    def pose(self, x, y, couleur):
        if 0 <= x < self.w and 0 <= y < self.h and couleur:
            self.px[y][x] = rgb(couleur) + (255,)

    def get(self, x, y):
        return self.px[y][x]

    def png(self, chemin, echelle=1):
        lignes = []
        for y in range(self.h * echelle):
            ligne = bytearray([0])
            for x in range(self.w * echelle):
                ligne += bytes(self.px[y // echelle][x // echelle])
            lignes.append(bytes(ligne))
        brut = zlib.compress(b"".join(lignes), 9)

        def bloc(typ, data):
            return struct.pack(">I", len(data)) + typ + data + struct.pack(">I", zlib.crc32(typ + data) & 0xFFFFFFFF)
        entete = struct.pack(">IIBBBBB", self.w * echelle, self.h * echelle, 8, 6, 0, 0, 0)
        pathlib.Path(chemin).parent.mkdir(parents=True, exist_ok=True)
        pathlib.Path(chemin).write_bytes(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", entete) + bloc(b"IDAT", brut)
                                         + bloc(b"IEND", b""))


def lire_png(chemin):
    data = pathlib.Path(chemin).read_bytes()
    pos, idat = 8, b""
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        corps = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if typ == b"IHDR":
            w, h, prof, coul = struct.unpack(">IIBB", corps[:10])
            assert prof == 8 and coul == 6, "RGBA 8 bits attendu"
        elif typ == b"IDAT":
            idat += corps
    brut, img, prec, i = zlib.decompress(idat), Image(w, h), bytearray(w * 4), 0
    for y in range(h):
        f, cur = brut[i], bytearray(brut[i + 1:i + 1 + w * 4])
        i += 1 + w * 4
        for x in range(w * 4):
            a = cur[x - 4] if x >= 4 else 0
            b, c = prec[x], (prec[x - 4] if x >= 4 else 0)
            if f == 1:
                cur[x] = (cur[x] + a) & 255
            elif f == 2:
                cur[x] = (cur[x] + b) & 255
            elif f == 3:
                cur[x] = (cur[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                cur[x] = (cur[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        img.px[y] = [tuple(cur[x * 4:x * 4 + 4]) for x in range(w)]
        prec = cur
    return img


# --- peinture par face ------------------------------------------------------------------------------------------
def peindre(img, partie, face, fonction):
    """fonction(x, y, largeur, hauteur) -> couleur ou None, en coordonnées locales de la face."""
    ox, oy = PARTIES[partie]["faces"][face]
    l, h = taille_face(partie, face)
    for y in range(h):
        for x in range(l):
            img.pose(ox + x, oy + y, fonction(x, y, l, h))


def toutes(img, partie, fonction, faces=("dessus", "dessous", "droite", "face", "gauche", "dos")):
    for face in faces:
        peindre(img, partie, face, lambda x, y, l, h, face=face: fonction(face, x, y, l, h))


def teinte(face, c):
    """Volume simple : côtés et dessous dans l'ombre, dessus clair, face et dos dans la couleur de base."""
    if face in ("droite", "gauche", "dessous"):
        return ombre(c)
    if face == "dessus":
        return clair(c)
    return c


# --- tenues -----------------------------------------------------------------------------------------------------
def tete_et_coiffe(img, t):
    """Tête blanche, coiffe sur le dessus, les 3 rangées hautes des côtés et du dos, 2 rangées de la face au plus."""
    c, bord = t["coiffe"], t.get("bord", ombre(t["coiffe"]))
    rangs_cotes = t.get("rangs_coiffe", 3)
    toutes(img, "tete", lambda f, x, y, l, h: BLANC)
    for partie in ("tete", "chapeau"):
        def coiffe(face, x, y, l, h):
            if face == "dessus":
                return clair(c) if t.get("cimier") and x in (3, 4) else c
            if face == "dessous":
                return BLANC if partie == "tete" else None
            if face == "face":
                if y == 0:
                    return c
                if y == 1:
                    return t.get("visiere_detail", {}).get(x, bord)
                return BLANC if partie == "tete" else None
            if y < rangs_cotes - 1:
                return teinte(face, c)
            if y == rangs_cotes - 1:
                return bord
            return BLANC if partie == "tete" else None
        toutes(img, partie, coiffe)


def corps_bras_jambes(img, t):
    haut, bas = t["haut"], t["bas"]

    def corps(face, x, y, l, h):
        if face == "dessus":
            return clair(haut)
        if face == "dessous":
            return ombre(bas)
        if t.get("salopette") and face in ("face", "dos"):
            # bavette et bretelles de salopette (bretelles d'un pixel aux colonnes 1 et 6)
            if (x in (1, 6) and y <= 4) or (2 <= x <= 5 and y >= 4) or y >= 9:
                return ombre(bas) if (x in (1, 6) and y <= 4) else bas
        if t.get("gilet") and face == "face" and (x <= 1 or x >= 6) and y <= 9:
            return t["gilet"]
        if t.get("gilet") and face == "dos" and y <= 9:
            return t["gilet"]
        if y == 11 and not t.get("salopette"):
            return t.get("ceinture", ombre(bas))
        return teinte(face, haut)

    toutes(img, "corps", corps)

    manches = t.get("manches", 4)
    mains = t.get("mains", BLANC)

    def bras(face, x, y, l, h):
        if face == "dessus":
            return t.get("epaule", clair(haut))
        if face == "dessous":
            return mains
        if y < manches:
            return teinte(face, haut)
        if y >= 9:
            return mains if face == "face" or mains == BLANC else teinte(face, mains)
        return BLANC
    toutes(img, "bras", bras)

    pieds = t["pieds"]

    def jambe(face, x, y, l, h):
        if face == "dessus":
            return bas
        if face == "dessous":
            return ombre(pieds)
        if y >= 10:
            return pieds if face in ("face", "dos") else ombre(pieds)
        if y == 9 and t.get("bande_cheville"):
            return t["bande_cheville"]
        return teinte(face, bas)
    toutes(img, "jambe", jambe)


def details(img, liste):
    """Détails d'un pixel : (partie, face, x, y, couleur)."""
    for partie, face, x, y, couleur in liste:
        ox, oy = PARTIES[partie]["faces"][face]
        img.pose(ox + x, oy + y, couleur)


def tenue(nom, couleur):
    """Tenues de docs/PEAUX.md §4 ; couleur = couleur du métier (nametag de la fiche)."""
    j = "#FFE27A"
    if nom == "AmeBot-Builder1":  # Archi : casque de chantier ocre, t-shirt ocre, gilet beige
        return {"coiffe": couleur, "cimier": True, "haut": couleur, "gilet": "#D8C8A8", "bas": "#8A8070",
                "pieds": "#5A3E2B", "details": [("corps", "face", 3, 3, "#F2C230"), ("corps", "face", 4, 3, "#F2C230"),
                                                ("corps", "face", 4, 2, "#3A3A3A")]}
    if nom == "AmeBot-Inge1":  # Inge : casquette bleue, éclair blanc, salopette anthracite, gants jaunes
        return {"coiffe": couleur, "rangs_coiffe": 2, "visiere_detail": {3: "#FFFFFF", 4: "#FFFFFF"},
                "haut": couleur, "salopette": True, "bas": "#3A3F47", "mains": "#F2C230", "pieds": "#111111",
                "bande_cheville": "#9A9A9A", "details": [("corps", "face", 3, 6, "#E07B39"),
                                                          ("corps", "face", 4, 6, "#C9C9C9")]}
    if nom == "AmeBot-Cheminot1":  # le Chef : casquette rouge à galon doré, veste bordeaux, gants blancs
        or_ = "#D4AF37"
        return {"coiffe": couleur, "rangs_coiffe": 2, "bord": "#111111",
                "visiere_detail": {x: or_ for x in range(1, 7)}, "haut": "#A93226", "bas": "#1F2A44",
                "manches": 9, "pieds": "#111111", "epaule": or_, "ceinture": "#111111",
                "details": [("corps", "face", 2, y, or_) for y in (2, 5, 8)] + [("corps", "face", 5, y, or_)
                                                                                for y in (2, 5, 8)]
                + [("corps", "face", 3, 0, "#111111"), ("corps", "face", 4, 0, "#111111"),
                   ("corps", "face", 3, 4, or_)]}
    if nom == "AmeBot-Miner1":  # Pioche : casque gris-brun à lampe, t-shirt gris, salopette brune élimée
        return {"coiffe": couleur, "visiere_detail": {3: j, 4: j}, "haut": "#7A7A7A", "salopette": True,
                "bas": "#5C4A3A", "mains": "#6B4F3A", "pieds": "#111111",
                "details": [("corps", "face", 2, 7, "#8C8C8C"), ("corps", "face", 5, 10, "#8C8C8C"),
                            ("jambe", "face", 1, 5, "#7A6A5A"), ("jambe", "face", 2, 6, "#7A6A5A")]}
    if nom == "AmeBot-Miner2":  # Galène : casque améthyste à lampe et cristal, salopette en jean
        return {"coiffe": couleur, "visiere_detail": {3: j, 4: j}, "haut": couleur, "salopette": True,
                "bas": "#3B5B92", "mains": "#B8B8B8", "pieds": "#111111",
                "details": [("tete", "droite", 2, 0, "#D7BDE2"), ("chapeau", "droite", 2, 0, "#D7BDE2"),
                            ("corps", "face", 3, 6, "#C39BD3"), ("corps", "face", 1, 4, "#C0C0C0"),
                            ("corps", "face", 6, 4, "#C0C0C0")]}
    if nom == "AmeBot-Fermier1":  # Sillon : chapeau de paille à ruban vert, chemise à carreaux, bottes vertes
        fonce = "#4E7F3A"
        return {"coiffe": "#E3C16F", "bord": couleur, "haut": couleur, "bas": "#B8A47A", "pieds": "#2E4D2E",
                "salopette": True, "manches": 6,
                "details": [("corps", "face", x, y, fonce) for x in range(8) for y in range(4) if (x + y) % 2]
                + [("corps", "dos", x, y, fonce) for x in range(8) for y in range(4) if (x + y) % 2]
                + [("corps", "face", 6, 2, "#E3C16F"), ("corps", "face", 6, 1, "#E3C16F"),
                   ("jambe", "face", 1, 11, "#6B4F3A")]}
    if nom == "AmeBot-Inge2":  # Treuil : casque d'escalade sarcelle, harnais jaune, combinaison grise
        jaune = "#F1C40F"
        # lampe d'un blanc chaud : un blanc pur se confondrait avec le visage et ferait un trou dans le casque
        return {"coiffe": couleur, "cimier": True, "visiere_detail": {3: "#FFF3B0", 4: "#FFF3B0"},
                "haut": couleur, "bas": "#5D6D7E", "mains": "#111111", "pieds": "#6E4B2A", "ceinture": jaune,
                "details": [("corps", "face", 1, y, jaune) for y in range(0, 11)]
                + [("corps", "face", 6, y, jaune) for y in range(0, 11)]
                + [("corps", "face", x, 6, jaune) for x in range(1, 7)]
                + [("corps", "face", 3, 11, "#C0C0C0"), ("corps", "face", 4, 11, "#C0C0C0"),
                   ("corps", "dos", 2, 2, "#8C8C8C"), ("corps", "dos", 3, 3, "#8C8C8C"), ("corps", "dos", 4, 4, "#8C8C8C"),
                   ("corps", "dos", 5, 5, "#8C8C8C")]}
    raise SystemExit(f"tenue inconnue pour {nom} : la décrire dans tools/make_skins.py (docs/PEAUX.md §4)")


def dessiner(nom, couleur):
    img = Image(W, H)
    t = tenue(nom, couleur)
    tete_et_coiffe(img, t)
    corps_bras_jambes(img, t)
    details(img, t.get("details", []))
    return img


# --- contrôles --------------------------------------------------------------------------------------------------
def controler(nom, couleur, img):
    erreurs = []
    if (img.w, img.h) != (W, H):
        erreurs.append(f"taille {img.w} × {img.h}")
    blanc = rgb(BLANC) + (255,)
    ox, oy = PARTIES["tete"]["faces"]["face"]
    for y in range(2, 8):
        for x in range(8):
            if img.get(ox + x, oy + y) != blanc:
                erreurs.append(f"visage non blanc en ({ox + x}, {oy + y})")
    for face in ("droite", "gauche", "dos"):
        fx, fy = PARTIES["tete"]["faces"][face]
        for y in range(3, 8):
            for x in range(8):
                if img.get(fx + x, fy + y) != blanc:
                    erreurs.append(f"tête ({face}) non blanche sous la coiffe en ({fx + x}, {fy + y})")
    cx, cy = PARTIES["chapeau"]["faces"]["face"]
    for y in range(2, 8):
        for x in range(8):
            if img.get(cx + x, cy + y)[3] != 0:
                erreurs.append(f"couche chapeau opaque sur le visage en ({cx + x}, {cy + y})")
    # Zones qui seraient de la peau chez un humain : avant-bras nus blancs, mains blanches ou gantées.
    t = tenue(nom, couleur)
    mains = {rgb(t.get("mains", BLANC)) + (255,), rgb(ombre(t.get("mains", BLANC))) + (255,)}
    for face in ("droite", "face", "gauche", "dos"):
        bx, by = PARTIES["bras"]["faces"][face]
        for y in range(t.get("manches", 4), 12):
            for x in range(4):
                p = img.get(bx + x, by + y)
                if y < 9 and p != blanc:
                    erreurs.append(f"avant-bras non blanc ({face}) en ({bx + x}, {by + y})")
                if y >= 9 and p not in mains:
                    erreurs.append(f"main ni blanche ni gantée ({face}) en ({bx + x}, {by + y})")
    fx, fy = PARTIES["corps"]["faces"]["face"]
    famille = {rgb(couleur), rgb(ombre(couleur)), rgb(clair(couleur))}
    torse = [img.get(fx + x, fy + y)[:3] for y in range(12) for x in range(8)]
    part = sum(1 for p in torse if p in famille) / len(torse)
    if t["haut"] == couleur and part < 0.25:
        erreurs.append(f"couleur du métier peu visible sur le torse ({part:.0%})")
    return erreurs


# --- aperçus ----------------------------------------------------------------------------------------------------
def planche(img):
    """Face, dos et profil reconstitués (tête 8, corps 12, jambes 12 : 32 de haut ; largeur 16 + 16 + 8 + marges)."""
    p = Image(56, 34)

    def copie(partie, face, dx, dy, miroir=False, couche=False):
        ox, oy = PARTIES[partie]["faces"][face]
        l, h = taille_face(partie, face)
        for y in range(h):
            for x in range(l):
                c = img.get(ox + (l - 1 - x if miroir else x), oy + y)
                if c[3] > 0 and (not couche or c[3] > 0):
                    p.px[dy + y][dx + x] = c

    for vue, x0 in (("face", 1), ("dos", 19)):
        copie("tete", vue, x0 + 4, 1)
        copie("chapeau", vue, x0 + 4, 1, couche=True)
        copie("corps", vue, x0 + 4, 9)
        copie("bras", vue, x0, 9)
        copie("bras", vue, x0 + 12, 9, miroir=True)
        copie("jambe", vue, x0 + 4, 21)
        copie("jambe", vue, x0 + 8, 21, miroir=True)
    copie("tete", "droite", 39, 1)
    copie("chapeau", "droite", 39, 1, couche=True)
    copie("corps", "droite", 41, 9)
    copie("bras", "droite", 41, 9)
    copie("jambe", "droite", 41, 21)
    fond = rgb("#BFD9F2") + (255,)
    for y in range(p.h):
        for x in range(p.w):
            if p.px[y][x][3] == 0:
                p.px[y][x] = fond
    return p


def fiches():
    for f in sorted((ROOT / "bots/personas").glob("AmeBot-*.md")):
        t = f.read_text(encoding="utf-8")
        nom = re.search(r"^nom:\s*(\S+)", t, re.M).group(1)
        peau = re.search(r"^peau:\s*(\S+)", t, re.M).group(1)
        couleur = re.search(r'^couleur:\s*"?(#[0-9A-Fa-f]{6})', t, re.M).group(1).upper()
        yield nom, peau, couleur


def main():
    seulement_controle = "--check" in sys.argv
    apercus = ROOT / "tests/_tmp/peaux"
    erreurs_total, planches = 0, []
    for nom, peau, couleur in fiches():
        chemin = ROOT / "textures" / peau
        img = lire_png(chemin) if seulement_controle else dessiner(nom, couleur)
        erreurs = controler(nom, couleur, img)
        if not seulement_controle:
            img.png(chemin)
            img.png(apercus / (chemin.stem + "_x8.png"), 8)
            pl = planche(img)
            pl.png(apercus / (chemin.stem + "_planche.png"), 8)
            planches.append(pl)
        print(("OK     " if not erreurs else "ÉCHEC  ") + f"{nom:17} {peau}")
        for e in erreurs[:8]:
            print("         " + e)
        erreurs_total += len(erreurs)
    if planches:
        tout = Image(sum(p.w for p in planches), planches[0].h)
        x0 = 0
        for p in planches:
            for y in range(p.h):
                tout.px[y][x0:x0 + p.w] = p.px[y]
            x0 += p.w
        tout.png(apercus / "planches.png", 4)
        print(f"aperçus : {apercus}/planches.png")
    return 1 if erreurs_total else 0


if __name__ == "__main__":
    sys.exit(main())
