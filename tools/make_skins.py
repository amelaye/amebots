#!/usr/bin/env python3
"""Peaux des AmeBots (docs/PEAUX.md, skill peaux) : textures 64 × 32 du modèle character.b3d de player_api.

Pour chaque fiche de bots/personas/ (nom du fichier de peau et couleur personnelle lus dans la fiche) :
  textures/<peau>.png                    texture 64 × 32 RGBA
  tests/_tmp/peaux/<peau>_x8.png         texture agrandie × 8
  tests/_tmp/peaux/<peau>_planche.png    face / dos / profil reconstitués, × 8
  tests/_tmp/peaux/<peau>_3d.png         rendu en trois quarts (face, côté, dessus ombrés), proche du jeu
  tests/_tmp/peaux/planches.png, equipe.png   toutes les planches, tous les rendus (à relire avec Read)
et les bulles d'émotion : textures/amebots_humeur_<clé>.png (aperçu : tests/_tmp/peaux/bulles.png).
Contrôles automatiques : 64 × 32 ; face de la tête blanche unie (#F4F4F4) sous la coiffe (2 rangées au plus) ;
côtés et dos de la tête blancs sous la coiffe ; aucune zone de « peau » colorée (avant-bras nus blancs, mains
blanches ou gantées) ; couleur personnelle visible sur la coiffe ou les manches ; vêtement de métier (gilet,
salopette) dominant sur le torse. Code de sortie 1 si un contrôle échoue.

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


# --- peinture -------------------------------------------------------------------------------------------------
FACES = ("dessus", "dessous", "droite", "face", "gauche", "dos")
TOUR = ("droite", "face", "gauche", "dos")
BLANC_OMBRE = "#E2E2E2"  # côtés intérieurs et dos des bras nus : un peu de volume, jamais une teinte de peau
BOITIER, CABLE = "#3A3A3A", "#262626"  # lampes frontales
LAMPE, LENTILLE = "#FFE27A", "#FFF6C8"
BANDE, BANDE_REFLET = "#AEB5BC", "#DDE2E6"  # bandes réfléchissantes : gris argent, reflets rares
METAL, METAL_CLAIR = "#A8A8A8", "#E0E0E0"
OR, OR_CLAIR, LAITON = "#D4AF37", "#F0D77A", "#C9A227"
SURPIQURE = "#D08A3A"  # coutures orangées des salopettes et du jean
JAUNE_FLUO, ORANGE_FLUO, VIOLET, BLEU_TRAVAIL = "#F2E530", "#FF7B1C", "#7B3FA6", "#2E4D86"

# Tons d'une matière (facteurs de luminosité) : ombre profonde, ombre, demi-teinte, grain foncé, base, grain clair,
# clair, reflet. Tout pixel d'une matière en est un ; les contrôles reconnaissent ainsi une couleur et ses tons.
FACTEURS = (0.6, 0.75, 0.88, 0.94, 1.0, 1.06, 1.2, 1.4)


def ton(c, f):
    return c if f == 1.0 else nuance(c, f)


def nuances(c):
    return {ton(c, f) for f in FACTEURS}


def bruit(x, y, graine):
    """Valeur pseudo-aléatoire stable dans [0, 1) : le même dessin à chaque génération."""
    h = (x * 374761393 + y * 668265263 + graine * 982451653) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 65536.0


def graine(partie, face):
    return sum(ord(ch) * (i + 1) for i, ch in enumerate(partie + face))


# --- matières : grain discret et régulier, toujours dans les tons de la couleur de base ------------------------------
def coton(c, x, y, g):
    r = bruit(x, y, g)
    return ton(c, 0.94) if r < 0.14 else (ton(c, 1.06) if r > 0.9 else c)


def laine(c, x, y, g):
    r = bruit(x, y, g)
    return ton(c, 0.88) if r < 0.12 else (ton(c, 0.94) if r < 0.3 else (ton(c, 1.06) if r > 0.88 else c))


def serge(c, x, y, g):  # toile sergée (salopette, jean) : fines diagonales, usure claire
    if bruit(x, y, g) < 0.07:
        return ton(c, 1.06)
    return ton(c, 0.88) if (x + y) % 3 == 0 else c


def toile(c, x, y, g):  # toile de travail : points de trame réguliers
    if bruit(x, y, g) < 0.08:
        return ton(c, 0.88)
    return ton(c, 0.94) if (x % 2 == 0 and y % 2 == 1) else c


def maille(c, x, y, g):  # filet des gilets de sécurité
    return ton(c, 0.94) if (x + y) % 2 else c


def cuir(c, x, y, g):
    r = bruit(x, y, g)
    return ton(c, 0.88) if r < 0.18 else (ton(c, 1.06) if r > 0.9 else c)


def plastique(c, x, y, g):
    r = bruit(x, y, g)
    return ton(c, 0.94) if r < 0.12 else (ton(c, 1.06) if r > 0.92 else c)


def tartan(c, x, y, g):  # chemise à carreaux : bandes sombres croisées, fins filets clairs
    v, h = x % 4 == 1, y % 4 == 1
    if v and h:
        return ton(c, 0.6)
    if v or h:
        return ton(c, 0.75)
    if x % 4 == 3 and y % 2 == 0:
        return ton(c, 1.2)
    return c


MATIERES = {"coton": coton, "laine": laine, "serge": serge, "jean": serge, "toile": toile, "maille": maille,
            "cuir": cuir, "plastique": plastique, "carreaux": tartan}


def reflechissant(x, y):
    return BANDE_REFLET if (x + 2 * y) % 5 == 0 else BANDE


class Peintre:
    """Peinture en coordonnées locales d'une face (x vers la droite de l'image, y vers le bas)."""

    def __init__(self, img):
        self.img = img

    def px(self, partie, face, x, y, couleur):
        l, h = taille_face(partie, face)
        if couleur and 0 <= x < l and 0 <= y < h:
            ox, oy = PARTIES[partie]["faces"][face]
            self.img.pose(ox + x, oy + y, couleur)

    def face(self, partie, face, fonction):
        """fonction(x, y) -> couleur ou None (None : rien n'est peint)."""
        l, h = taille_face(partie, face)
        for y in range(h):
            for x in range(l):
                self.px(partie, face, x, y, fonction(x, y))


# --- coiffes ------------------------------------------------------------------------------------------------------
# Sur la face : 2 rangées au plus ; côtés et dos : 3 (casques, paille) ou 2 (casquettes). Peintes sur la tête ET sur
# la couche chapeau (affichée ou non par le modèle). None : tête blanche, couche chapeau vide.
def casque_mine(co, face, x, y, g):
    c = co["couleur"]
    sale = co.get("sale") and bruit(x, y, g + 7) < 0.1
    if face == "dessus":
        if y >= 6 and x in (3, 4):
            return BOITIER if y == 7 else ton(BOITIER, 1.2)  # support de la lampe
        if y == 0 and x == 3:
            return CABLE
        if x in (0, 7) or y in (0, 7):
            return ton(c, 0.75)  # rebord tout autour
        if co.get("bosse") == (x, y):
            return ton(c, 0.6)
        if x == 3 and 1 <= y <= 5:
            return ton(c, 1.2)  # nervure moulée
        if x == 4 and 1 <= y <= 5:
            return ton(c, 0.88)
        if (x, y) in ((1, 1), (2, 1), (1, 2)):
            return ton(c, 1.4)  # reflet
        if (x, y) in ((5, 2), (6, 3), (2, 5)):
            return ton(c, 1.2)  # rayures
        return ton(c, 0.75) if sale else plastique(c, x, y, g)
    if face == "face":
        if y == 0:
            if x in (2, 5):
                return BOITIER
            if x in (3, 4):
                return LENTILLE if x == 3 else co["lampe"]
            return plastique(c, x, y, g)
        return ton(BOITIER, 0.75) if x in (3, 4) else ton(c, 0.75)
    if face == "dos" and x == 3:
        return CABLE  # câble de la lampe vers la batterie
    if co.get("cristal") and face == "droite" and x == 2 and y <= 1:
        return "#E8D5F0" if y == 0 else "#C39BD3"  # autocollant en forme de cristal
    if co.get("bosse") and face == "gauche" and x == 5 and y <= 1:
        return ton(c, 0.6)
    if y == 2:
        return ton(c, 0.75) if x % 3 else ton(c, 0.88)  # rebord
    if (face, x, y) in (("droite", 5, 0), ("gauche", 2, 1), ("dos", 6, 0)):
        return ton(c, 1.2)  # rayures
    return ton(c, 0.75) if sale else plastique(c, x, y, g)


def casque_chantier(co, face, x, y, g):
    c = co["couleur"]
    if face == "dessus":
        if x in (0, 7) or y in (0, 7):
            return ton(c, 0.75) if y != 7 else ton(c, 0.88)  # rebord, visière avant
        if x in (3, 4) and 1 <= y <= 6:
            return ton(c, 1.2) if x == 3 else ton(c, 1.06)  # crête
        if x in (1, 6) and 2 <= y <= 5:
            return ton(c, 0.88)  # nervures latérales
        if (x, y) in ((2, 1), (2, 2)):
            return ton(c, 1.4)
        return plastique(c, x, y, g)
    if face == "face":
        return plastique(c, x, y, g) if y == 0 else (ton(c, 0.88) if x in (0, 7) else ton(c, 0.75))
    if face == "dos" and y == 1 and 2 <= x <= 5:
        return reflechissant(x, y)  # bande réfléchissante à l'arrière
    return ton(c, 0.75) if y == 2 else plastique(c, x, y, g)


def casquette(co, face, x, y, g):
    c, v = co["couleur"], co["visiere"]
    if face == "dessus":
        if y >= 6:  # visière, vue de dessus : bord arrondi éclairé, coutures
            if y == 7:
                return ton(v, 0.88) if x in (0, 7) else ton(v, 1.2)
            return ton(v, 1.06) if x in (1, 3, 5) else v
        if (x, y) in ((3, 2), (4, 2)):
            return ton(c, 1.4) if x == 3 else ton(c, 1.2)  # bouton du sommet
        if (x, y) in ((1, 0), (2, 1), (6, 0), (5, 1), (0, 4), (1, 4), (2, 3), (7, 4), (6, 4), (5, 3)):
            return ton(c, 0.88)  # coutures des six panneaux, jusqu'au bouton
        if y == 5:
            return ton(c, 1.06) if 1 <= x <= 6 else c  # panneau avant, plus raide
        return coton(c, x, y, g)
    if face == "face":
        if y == 0:
            return co.get("logo", {}).get(x) or coton(c, x, y, g)
        return ton(v, 0.88) if x in (0, 7) else v  # tranche de la visière
    if y == 1:
        if face == "dos" and x == 3:
            return METAL_CLAIR  # boucle de réglage
        if face == "dos" and 2 <= x <= 5:
            return ton(c, 0.6)  # patte de réglage
        return co.get("galon") or ton(c, 0.75)
    if face in ("droite", "gauche") and x == 4:
        return ton(c, 0.6)  # œillet d'aération
    return coton(c, x, y, g)


def tresse(c, x, y):
    """Vannerie de paille en damier de 2 × 2 : brins horizontaux, puis verticaux."""
    if ((x // 2) + (y // 2)) % 2 == 0:
        return ton(c, 1.2) if y % 2 == 0 else c
    return ton(c, 1.06) if x % 2 == 0 else ton(c, 0.88)


def paille(co, face, x, y, g):
    c, r = co["couleur"], co["ruban"]

    def bord(x):  # rebord effiloché
        return ton(c, 0.75) if x % 3 == 0 else (ton(c, 1.2) if x % 3 == 1 else ton(c, 1.06))

    def ruban(x):
        return ton(r, 1.2) if x % 4 == 0 else r
    if face == "dessus":
        if x in (0, 7) or y in (0, 7):
            return bord(x + y)
        if x in (1, 6) or y in (1, 6):
            return ton(c, 0.88)  # pli entre la calotte et le bord
        if (x, y) in ((3, 3), (4, 3)):
            return ton(c, 0.6)  # calotte pincée
        return tresse(c, x, y)
    if face == "face":
        return ruban(x) if y == 0 else bord(x)
    if y == 1:
        if face == "droite" and x in (1, 2):
            return ton(r, 0.75) if x == 1 else ton(r, 0.6)  # nœud du ruban
        if co.get("epi") and face == "gauche" and x == 5:
            return OR  # épi de blé glissé dans le ruban
        return ruban(x)
    if y == 2:
        if face == "droite" and x == 1:
            return ton(r, 0.75)  # pan du ruban
        return bord(x)
    if co.get("epi") and face == "gauche" and x == 5:
        return OR_CLAIR
    return tresse(c, x, y)


COIFFES = {"mine": casque_mine, "chantier": casque_chantier, "casquette": casquette,
           "paille": paille}


def coiffe_px(co, face, x, y):
    if face == "dessous":
        return None
    rangs = 2 if co["genre"] == "casquette" else 3
    if (face == "face" and y >= 2) or (face in ("droite", "gauche", "dos") and y >= rangs):
        return None
    return COIFFES[co["genre"]](co, face, x, y, graine("tete", face))


def dessiner_tete(P, t):
    for face in FACES:
        P.face("tete", face, lambda x, y: BLANC)
    for couche in ("tete", "chapeau"):
        for face in FACES:
            P.face(couche, face, lambda x, y, face=face: coiffe_px(t["coiffe"], face, x, y))


# --- torse ----------------------------------------------------------------------------------------------------------
def tissu(haut, face, x, y):
    c = haut["couleur"] if face != "dessus" else ton(haut["couleur"], 1.06)
    return MATIERES[haut.get("matiere", "coton")](c, x, y, graine("haut", face))


def dessiner_torse(P, t):
    haut, bas = t["haut"], t["bas"]
    ch, b = haut["couleur"], bas["couleur"]
    for face in TOUR + ("dessus",):
        P.face("corps", face, lambda x, y, face=face: tissu(haut, face, x, y))
    for cote in ("droite", "gauche"):  # plis sous les bras
        P.px("corps", cote, 1, 1, ton(ch, 0.88))
        P.px("corps", cote, 2, 2, ton(ch, 0.88))
    P.face("corps", "dessous", lambda x, y: ton(b, 0.75))
    col = haut.get("col", "rond")
    if col == "rond":
        for x, f in ((2, 0.88), (3, 0.75), (4, 0.75), (5, 0.88)):
            P.px("corps", "face", x, 0, ton(ch, f))
    elif col == "chemise":
        for x, f in ((2, 1.2), (3, 0.6), (4, 0.6), (5, 1.2)):
            P.px("corps", "face", x, 0, ton(ch, f))
        for y in range(1, 9):
            P.px("corps", "face", 4, y, "#F0E6D2" if y % 3 == 2 else ton(ch, 0.88))  # patte et boutons
    elif col == "uniforme":  # col noir à insignes dorés, double rangée de boutons (sous un éventuel gilet)
        for x in range(2, 6):
            P.px("corps", "face", x, 0, OR if x in (2, 5) else "#111111")
        for y in (2, 5, 8):
            P.px("corps", "face", 2, y, OR)
            P.px("corps", "face", 5, y, OR)
    if haut.get("poche"):  # poche de poitrine à rabat
        for x in (5, 6):
            P.px("corps", "face", x, 2, ton(ch, 0.6))
            P.px("corps", "face", x, 3, ton(ch, 0.88))
    # taille : ourlet du haut (9), ceinture ou pantalon (10), pantalon (11)
    ceinture = t.get("ceinture")
    for face in TOUR:
        for x in range(taille_face("corps", face)[0]):
            P.px("corps", face, x, 9, ton(tissu(haut, face, x, 9), 0.75))
            P.px("corps", face, x, 11, MATIERES[bas.get("matiere", "toile")](b, x, 11, graine("bas", face)))
            if ceinture:
                passant = face in ("face", "dos") and x in (1, 6)
                P.px("corps", face, x, 10, ton(b, 0.88) if passant else cuir(ceinture["couleur"], x, 10, 31))
            else:
                P.px("corps", face, x, 10, MATIERES[bas.get("matiere", "toile")](b, x, 10, graine("bas", face)))
    if ceinture:
        P.px("corps", "face", 3, 10, METAL_CLAIR)
        P.px("corps", "face", 4, 10, METAL)
    if t.get("salopette"):
        salopette(P, t["salopette"])
    if t.get("bretelles"):
        bretelles(P, t["bretelles"])
    if t.get("gilet"):
        gilet(P, t["gilet"])
    if t.get("harnais"):
        harnais(P, t["harnais"])
    if t.get("batterie"):  # câble de la lampe dans le dos, batterie à la ceinture
        for y in range(9):
            P.px("corps", "dos", 3, y, CABLE)
        for x in (2, 3, 4):
            P.px("corps", "dos", x, 9, ton(BOITIER, 1.2) if x == 2 else BOITIER)
            P.px("corps", "dos", x, 10, ton(BOITIER, 0.75))


def salopette(P, s):
    c = s["couleur"]
    sp = s.get("surpiqure", SURPIQURE)

    def mat(x, y, g):
        return serge(c, x, y, g)

    def face(x, y):
        g = graine("salopette", "face")
        if y <= 3:
            return mat(x, y, g) if x in (1, 6) else None  # bretelles
        if y <= 9:
            if x in (1, 6):
                return sp if y % 2 == 0 else ton(c, 0.75)  # coutures surpiquées de la bavette
            if not 2 <= x <= 5:
                return None
            if y == 4:
                return ton(c, 1.2) if x % 2 else sp  # ourlet du haut de la bavette
            if y == 6:
                return ton(c, 0.6)  # ouverture de la poche
            if y in (7, 8) and x in (2, 5):
                return ton(c, 0.75)  # côtés de la poche
            return mat(x, y, g)
        return mat(x, y, g)

    def dos(x, y):
        g = graine("salopette", "dos")
        if y <= 5:  # bretelles croisées
            return mat(x, y, g) if x in (1 + y, 6 - y) else None
        return ton(c, 1.2) if y == 6 else mat(x, y, g)
    P.face("corps", "face", face)
    P.face("corps", "dos", dos)
    for cote in ("droite", "gauche"):
        P.face("corps", cote, lambda x, y, cote=cote: (LAITON if (x, y) == (1, 9) else
                                                       serge(c, x, y, graine("salopette", cote))) if y >= 9 else None)
    P.face("corps", "dessus", lambda x, y: serge(c, x, y, 5) if x in (1, 6) else None)
    P.face("corps", "dessous", lambda x, y: ton(c, 0.75))
    for x in (1, 6):
        P.px("corps", "face", x, 4, s["boutons"])
        P.px("corps", "face", x, 3, ton(c, 0.75))  # boucle de la bretelle


def bretelles(P, br):
    for face in ("face", "dos"):
        for y in range(10):
            for x in (1, 6):
                P.px("corps", face, x, y, cuir(br, x, y, 13))
    for y in range(4):
        P.px("corps", "dessus", 1, y, br)
        P.px("corps", "dessus", 6, y, br)
    for x in (1, 6):
        P.px("corps", "face", x, 0, METAL_CLAIR)  # pinces
        P.px("corps", "face", x, 9, LAITON)  # boutons


def gilet(P, g):
    v, genre = g["couleur"], g.get("genre", "securite")
    securite = genre == "securite"
    mat = maille if securite else toile
    bandes_h = (5, 7) if securite else (7,)

    def devant(x, y):
        gr = graine("gilet", "face")
        if y > 9 or (y == 0 and 2 <= x <= 5) or (y == 1 and x in (3, 4)):
            return None  # encolure en V
        if y == 9:
            return ton(v, 0.75)  # ourlet
        if y in bandes_h:
            return reflechissant(x, y)  # devant : deux bandes seulement, le jaune doit dominer
        if securite and x == 3 and y >= 2:
            return ton(v, 0.75) if y % 2 else ton(v, 0.6)  # fermeture éclair, dans les tons du gilet
        if x == 4 and y >= 2:
            return ton(v, 0.88)  # bande de fermeture
        if not securite and 2 <= y <= 4 and (x <= 2 or x >= 5):
            if y == 2:
                return METAL if x in (1, 6) else ton(v, 0.75)  # rabats boutonnés
            return ton(v, 0.88) if x in (2, 5) else mat(v, x, y, gr)  # poches
        return mat(v, x, y, gr)

    def dos(x, y):
        if y > 9:
            return None
        if y == 9:
            return ton(v, 0.75)
        if y in bandes_h or (securite and x in (1, 6) and y <= 4):
            return reflechissant(x, y)
        return mat(v, x, y, graine("gilet", "dos"))

    def cote(x, y):
        if y < 2 or y > 9:
            return None  # emmanchure
        if y == 2:
            return ton(v, 0.75)
        return ton(v, 0.75) if y == 9 else (reflechissant(x, y) if y in bandes_h else mat(v, x, y, 3))
    P.face("corps", "face", devant)
    P.face("corps", "dos", dos)
    P.face("corps", "droite", cote)
    P.face("corps", "gauche", cote)
    P.face("corps", "dessus", lambda x, y: mat(v, x, y, 9) if x in (0, 1, 6, 7) else None)
    if g.get("badge"):
        P.px("corps", "face", 5, 2, "#3A6FB0")
        P.px("corps", "face", 5, 3, "#EDEDED")


def harnais(P, h):
    for face in TOUR:
        for x in range(taille_face("corps", face)[0]):
            P.px("corps", face, x, 9, ton(h, 0.88) if x % 2 else h)
    P.px("corps", "face", 3, 10, METAL_CLAIR)  # mousqueton
    P.px("corps", "face", 4, 10, METAL)


# --- bras -----------------------------------------------------------------------------------------------------------
def dessiner_bras(P, t):
    haut = t["haut"]
    ch, m = haut["couleur"], haut.get("manches", 4)
    mains = t.get("mains", BLANC)
    gants = mains != BLANC

    for face in TOUR:
        dans_ombre = face in ("gauche", "dos")

        def bras(x, y, face=face, dans_ombre=dans_ombre):
            if y < m - 1:
                if haut.get("galon_poignet") and y == m - 2:
                    return haut["galon_poignet"] if x % 2 == 0 else ton(haut["galon_poignet"], 0.75)
                if face in ("droite", "gauche") and (x, y) in ((1, 1), (2, 2)):
                    return ton(ch, 0.88)  # pli
                return tissu(haut, face, x, y)
            if y == m - 1:  # ourlet, revers ou poignet
                if haut.get("matiere") == "carreaux":
                    return ton(ch, 1.2) if x % 2 else ton(ch, 1.06)  # manche retroussée : l'envers clair
                return ton(ch, 0.75) if x % 2 or m >= 9 else ton(ch, 0.88)
            if y <= 8:
                return BLANC_OMBRE if dans_ombre else BLANC
            if gants:
                if y == 9:
                    return ton(mains, 0.75)  # manchette du gant
                if y == 10 and face == "face":
                    return ton(mains, 1.2) if x in (1, 2) else ton(mains, 1.06)  # jointures
                if dans_ombre:  # tons du gant seulement : le contrôle reconnaît une main gantée
                    return ton(mains, 0.75) if bruit(x, y, graine("gant", face)) < 0.2 else ton(mains, 0.88)
                return cuir(mains, x, y, graine("gant", face))
            return BLANC_OMBRE if dans_ombre else BLANC
        P.face("bras", face, bras)
    ep = t.get("epaulettes")
    P.face("bras", "dessus", lambda x, y: (ep if x % 2 == 0 else ton(ep, 0.75)) if ep else tissu(haut, "dessus", x, y))
    P.face("bras", "dessous", lambda x, y: mains if gants else BLANC)


# --- jambes ---------------------------------------------------------------------------------------------------------
def chaussure(p, face, x, y, debut, g):
    pc = p["couleur"]
    sem = p.get("semelle", ton(pc, 0.6))
    if y == 11:
        return ton(sem, 1.2) if x % 2 else sem  # semelle crantée
    if p.get("caoutchouc"):
        if x == 1 and face in ("face", "droite"):
            return ton(pc, 1.2)  # reflet du caoutchouc
        return ton(pc, 0.88) if y == debut else pc
    if face == "face" and x in (1, 2) and debut <= y <= 9:
        return ton(pc, 1.2) if (x + y) % 2 else ton(pc, 0.6)  # lacets des bottes
    if y == debut and debut < 10:
        return ton(pc, 0.75)  # col rembourré de la botte
    if face == "face" and y == 10:
        if p.get("verni"):
            return ton(pc, 1.4) if x == 1 else ton(pc, 1.06)  # cuir verni
        return ton(pc, 1.06) if x in (1, 2) else pc  # bout renforcé
    return cuir(pc, x, y, g)


def dessiner_jambes(P, t):
    bas, pieds = t["bas"], t["pieds"]
    b = bas["couleur"]
    mat = MATIERES[bas.get("matiere", "toile")]
    debut = 12 - pieds.get("hauteur", 2)

    for face in TOUR:
        g = graine("jambe", face)

        def jambe(x, y, face=face, g=g):
            if y >= debut:
                return chaussure(pieds, face, x, y, debut, g)
            if y == debut - 1:
                return bas.get("bande_cheville") or (ton(b, 0.75) if x % 2 else ton(b, 0.88))  # ourlet
            if t.get("harnais") and y == 1:
                return t["harnais"] if x % 2 == 0 else ton(t["harnais"], 0.88)  # cuissardes
            gen = bas.get("genouilleres")
            if gen and y in (5, 6) and face != "dos":
                if face in ("droite", "gauche") and x in (1, 2):
                    return ton(gen, 0.6)  # sangle
                return ton(gen, 1.2) if y == 5 else gen
            if bas.get("piece") and face == "face" and y in (5, 6) and x in (1, 2):
                return ton(bas["piece"], 1.2) if (x, y) == (1, 5) else bas["piece"]  # pièce cousue au genou
            if bas.get("double_genou") and face == "face" and y in (5, 6):
                return ton(b, 0.88) if y == 5 else ton(b, 0.94)
            if bas.get("lisere") and face == "droite" and x == 2:
                return bas["lisere"]
            if bas.get("poche_cargo") and face == "droite" and 2 <= y <= 4:
                if y == 2:
                    return METAL if x == 2 else ton(b, 0.75)  # rabat et bouton
                return ton(b, 0.88) if x in (0, 3) else mat(b, x, y, g)
            if bas.get("surpiqure") and face == "droite" and x == 0:
                return bas["surpiqure"] if y % 2 == 0 else ton(b, 0.88)  # couture latérale du jean
            if bas.get("surpiqure") and face == "dos" and y == 1 and x in (1, 2):
                return bas["surpiqure"]  # poche arrière
            if bas.get("pli") and face == "face" and x == 2:
                return ton(b, 1.06)  # pli du pantalon
            return mat(b, x, y, g)
        P.face("jambe", face, jambe)
    P.face("jambe", "dessus", lambda x, y: mat(b, x, y, 11))
    P.face("jambe", "dessous", lambda x, y: pieds.get("semelle", ton(pieds["couleur"], 0.6)))


def details(img, liste):
    """Détails d'un pixel : (partie, face, x, y, couleur)."""
    for partie, face, x, y, couleur in liste:
        ox, oy = PARTIES[partie]["faces"][face]
        img.pose(ox + x, oy + y, couleur)


# --- tenues (docs/PEAUX.md §4) ------------------------------------------------------------------------------------
def tenue(nom, couleur):
    """Couleur personnelle (nametag de la fiche) sur la coiffe et les manches ; vêtement de métier sur le torse :
    gilet jaune (mineurs), salopette bleu de travail (ingénieurs), gilet orange (cheminot), gilet violet (bâtisseuse)."""
    if nom == "AmeBot-Builder1":  # Archi : casque de chantier ocre, gilet de chantier violet à poches
        return {"coiffe": {"genre": "chantier", "couleur": couleur},
                "haut": {"couleur": couleur, "manches": 4},
                "gilet": {"couleur": VIOLET, "genre": "chantier"},
                "bas": {"couleur": "#8A8070", "genouilleres": "#4A4540", "poche_cargo": True},
                "ceinture": {"couleur": "#6B4A2F"}, "mains": BLANC,
                "pieds": {"couleur": "#5A3E2B", "semelle": "#2B1F16"},
                "details": [("corps", "face", 6, 1, "#F2C230"), ("corps", "face", 6, 0, "#3A3A3A"),  # crayon
                            ("corps", "face", 0, 10, "#E0B020"), ("corps", "face", 1, 10, "#F2C230")]}  # mètre ruban
    if nom == "AmeBot-Inge1":  # Inge : casquette bleue à éclair, salopette bleu de travail, gants isolants
        return {"coiffe": {"genre": "casquette", "couleur": couleur, "visiere": ton(couleur, 0.6),
                           "logo": {3: "#FFFFFF", 4: "#F2C230"}},
                "haut": {"couleur": couleur, "manches": 4},
                "salopette": {"couleur": BLEU_TRAVAIL, "boutons": LAITON},
                "bas": {"couleur": BLEU_TRAVAIL, "matiere": "serge", "bande_cheville": "#A8AEB4", "double_genou": True},
                "mains": "#F2C230", "pieds": {"couleur": "#1C1C1C", "semelle": "#0A0A0A"},
                "details": [("corps", "face", 3, 5, "#E07B39"), ("corps", "face", 4, 5, "#C87533"),  # tournevis, cuivre
                            ("corps", "face", 5, 5, "#9A9A9A")]}  # crayon de testeur
    if nom == "AmeBot-Inge2":  # Treuil : casquette sarcelle à visière, salopette bleu de travail, harnais, corde
        corde = [("corps", "dos", 1 + i, 2 + i, "#B5A88F" if i % 2 else "#8F8370") for i in range(7)]
        return {"coiffe": {"genre": "casquette", "couleur": couleur, "visiere": ton(couleur, 0.6),
                           "logo": {3: "#F1C40F", 4: "#F1C40F"}},  # insigne jaune comme son harnais
                "haut": {"couleur": couleur, "manches": 9},
                "salopette": {"couleur": BLEU_TRAVAIL, "boutons": METAL_CLAIR}, "harnais": "#F1C40F",
                "bas": {"couleur": BLEU_TRAVAIL, "matiere": "serge"}, "mains": "#1E1E1E",
                "pieds": {"couleur": "#6E4B2A", "semelle": "#3B2716", "hauteur": 3},
                "details": corde + [("corps", "face", 6, 10, "#AEB6BF")]}  # clé à molette
    if nom == "AmeBot-Cheminot1":  # le Chef : casquette rouge à galon doré, gilet orange sur la veste d'uniforme
        return {"coiffe": {"genre": "casquette", "couleur": couleur, "visiere": "#151515", "galon": OR,
                           "logo": {3: OR_CLAIR, 4: OR}},
                "haut": {"couleur": "#A93226", "manches": 9, "col": "uniforme", "matiere": "laine",
                         "galon_poignet": OR},
                "gilet": {"couleur": ORANGE_FLUO, "genre": "securite"},
                "bas": {"couleur": "#1F2A44", "matiere": "laine", "lisere": couleur, "pli": True},
                "mains": BLANC, "epaulettes": OR,
                "pieds": {"couleur": "#111111", "semelle": "#000000", "verni": True},
                "details": [("corps", "face", 5, 2, OR_CLAIR), ("corps", "face", 5, 3, OR),  # sifflet
                            ("bras", "face", 1, 8, OR)]}  # bouton de manchette
    if nom == "AmeBot-Miner1":  # Pioche : casque cabossé, sale, à lampe ; gilet jaune ; pantalon brun poussiéreux
        return {"coiffe": {"genre": "mine", "couleur": couleur, "lampe": LAMPE, "bosse": (5, 2), "sale": True},
                "haut": {"couleur": couleur, "manches": 4},
                "gilet": {"couleur": JAUNE_FLUO, "genre": "securite", "badge": True}, "batterie": True,
                "bas": {"couleur": "#4E3F32", "genouilleres": "#2E2E2E", "poche_cargo": True},
                "ceinture": {"couleur": "#2B2B2B"}, "mains": "#6B4F3A",
                "pieds": {"couleur": "#1A1A1A", "semelle": "#0A0A0A", "hauteur": 3},
                "details": [("corps", "face", 6, 8, ton(JAUNE_FLUO, 0.75)), ("corps", "face", 2, 3, ton(JAUNE_FLUO, 0.75)),
                            ("jambe", "face", 1, 3, "#6E5E50"), ("jambe", "face", 2, 8, "#6E5E50")]}  # poussière
    if nom == "AmeBot-Miner2":  # Galène : casque améthyste à lampe et cristal, gilet jaune, jean
        return {"coiffe": {"genre": "mine", "couleur": couleur, "lampe": LAMPE, "cristal": True},
                "haut": {"couleur": couleur, "manches": 4},
                "gilet": {"couleur": JAUNE_FLUO, "genre": "securite", "badge": True}, "batterie": True,
                "bas": {"couleur": "#3B5B92", "matiere": "jean", "genouilleres": "#2E2E2E", "surpiqure": SURPIQURE},
                "ceinture": {"couleur": "#2B2B2B"}, "mains": "#B8B8B8",
                "pieds": {"couleur": "#1A1A1A", "semelle": "#0A0A0A", "hauteur": 3},
                "details": [("corps", "face", 2, 3, "#C39BD3")]}  # éclat d'améthyste
    if nom == "AmeBot-Fermier1":  # Sillon : chapeau de paille tressé, chemise à carreaux, bretelles, bottes
        return {"coiffe": {"genre": "paille", "couleur": "#E3C16F", "ruban": couleur, "epi": True},
                "haut": {"couleur": couleur, "manches": 6, "col": "chemise", "matiere": "carreaux", "poche": True},
                "bretelles": "#7A5A3A", "bas": {"couleur": "#B8A47A", "piece": "#9C8A62"}, "mains": BLANC,
                "pieds": {"couleur": "#2E4D2E", "semelle": "#1B2E1B", "hauteur": 4, "caoutchouc": True},
                "details": [("corps", "face", 5, 1, OR_CLAIR), ("corps", "face", 6, 1, OR),  # épi dans la poche
                            ("jambe", "face", 2, 9, "#6B4F3A"), ("jambe", "face", 0, 10, "#6B4F3A"),
                            ("jambe", "droite", 2, 8, "#6B4F3A")]}  # terre sur les bottes
    raise SystemExit(f"tenue inconnue pour {nom} : la décrire dans tools/make_skins.py (docs/PEAUX.md §4)")


def dessiner(nom, couleur):
    img = Image(W, H)
    P, t = Peintre(img), tenue(nom, couleur)
    dessiner_tete(P, t)
    dessiner_torse(P, t)
    dessiner_bras(P, t)
    dessiner_jambes(P, t)
    details(img, t.get("details", []))
    return img


# --- contrôles --------------------------------------------------------------------------------------------------
def controler(nom, couleur, img):
    erreurs = []
    if (img.w, img.h) != (W, H):
        return [f"taille {img.w} × {img.h}"]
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
    m = t["haut"].get("manches", 4)
    blancs = {rgb(BLANC) + (255,), rgb(BLANC_OMBRE) + (255,)}
    mains = t.get("mains", BLANC)
    permises = blancs if mains == BLANC else {rgb(c) + (255,) for c in nuances(mains)}
    for face in TOUR:
        bx, by = PARTIES["bras"]["faces"][face]
        for y in range(m, 12):
            for x in range(4):
                p = img.get(bx + x, by + y)
                if y < 9 and p not in blancs:
                    erreurs.append(f"avant-bras non blanc ({face}) en ({bx + x}, {by + y})")
                if y >= 9 and p not in permises:
                    erreurs.append(f"main ni blanche ni gantée ({face}) en ({bx + x}, {by + y})")
    # Couleur personnelle (nametag) sur la coiffe ou les manches : on reconnaît le bot de loin.
    famille = {rgb(c) for c in nuances(couleur)}
    tx, ty = PARTIES["tete"]["faces"]["dessus"]
    dessus = sum(1 for y in range(8) for x in range(8) if img.get(tx + x, ty + y)[:3] in famille) / 64
    manches = [img.get(PARTIES["bras"]["faces"][f][0] + x, PARTIES["bras"]["faces"][f][1] + y)[:3]
               for f in TOUR for y in range(m) for x in range(4)]
    part = sum(1 for p in manches if p in famille) / len(manches)
    if dessus < 0.5 and part < 0.5:
        erreurs.append(f"couleur personnelle peu visible (coiffe {dessus:.0%}, manches {part:.0%})")
    # Vêtement de métier dominant sur le torse (gilet, salopette).
    metier = (t.get("gilet") or t.get("salopette") or {}).get("couleur")
    if metier:
        fx, fy = PARTIES["corps"]["faces"]["face"]
        fam = {rgb(c) for c in nuances(metier)}
        torse = sum(1 for y in range(12) for x in range(8) if img.get(fx + x, fy + y)[:3] in fam) / 96
        if torse < 0.35:
            erreurs.append(f"vêtement de métier peu visible sur le torse ({torse:.0%})")
    return erreurs


# --- coiffes en 3D : rebords, visières, bord de chapeau, lampe, crête (docs/PEAUX.md §6) ---------------------------
# La tête du modèle est un cube : une texture ne peut pas faire dépasser une visière ni un bord. Ces pièces sont un
# maillage (models/amebots_coiffe_<rôle>.obj) accroché à la racine du corps par corps/entite.lua. Mesures relevées dans
# character.b3d (unités du modèle = 1/10 de bloc) : tête ±2,10, de 12,6 à 16,8 ; couche chapeau ±2,30, jusqu'à 17,0 ;
# visage vers +Z. Une pièce est symétrique gauche-droite (le chargeur OBJ du moteur inverse l'axe X).
U = 0.525          # unités du modèle par pixel de peau
TETE_HAUT = 16.8


class Boite:
    """Pavé en unités du modèle ; peint(face, x, y, l, h) -> couleur du pixel (x, y) de la face (l × h pixels).
    Faces : dessus et dessous (rangée 0 à l'arrière, dernière rangée à l'avant), devant (+Z), derriere, gauche (+X),
    droite (−X) ; sur les côtés, x = 0 à l'avant."""

    def __init__(self, x0, x1, y0, y1, z0, z1, peint):
        self.x0, self.x1, self.y0, self.y1, self.z0, self.z1, self.peint = x0, x1, y0, y1, z0, z1, peint

    def tailles(self):
        def px(v):
            return max(1, round(v / U))
        dx, dy, dz = px(self.x1 - self.x0), px(self.y1 - self.y0), px(self.z1 - self.z0)
        return {"dessus": (dx, dz), "dessous": (dx, dz), "devant": (dx, dy), "derriere": (dx, dy),
                "gauche": (dz, dy), "droite": (dz, dy)}


def accessoire(t):
    """Coiffe en 3D du bot : liste de Boite ([] pour une coiffe sans pièce en 3D)."""
    co = t["coiffe"]
    g, c = co["genre"], co["couleur"]
    if g == "casquette":
        v = co["visiere"]

        def visiere(face, x, y, l, h):
            if face == "dessus":
                if y == h - 1:
                    return ton(v, 1.2) if 0 < x < l - 1 else ton(v, 0.88)  # bord avant arrondi, éclairé
                if x in (0, l - 1):
                    return ton(v, 0.88)
                return ton(v, 1.06) if y % 2 == 0 and x % 2 == 1 else v  # surpiqûres
            return ton(v, 0.6) if face == "dessous" else ton(v, 0.75)
        return [Boite(-2.15, 2.15, 15.72, 15.90, 2.30, 4.40, visiere)]
    if g == "paille":
        r = co["ruban"]

        def bord(face, x, y, l, h):
            if face == "dessus":
                e = min(x, y, l - 1 - x, h - 1 - y)
                if e == 0:
                    return ton(c, 0.75) if (x + y) % 3 == 0 else ton(c, 1.06)  # bord effiloché
                if e == 1:
                    return ton(c, 0.88) if (x + y) % 2 else c
                return tresse(c, x, y)
            if face == "dessous":
                return ton(c, 0.6) if (x + y) % 2 else ton(c, 0.75)
            return ton(c, 0.75) if x % 2 else ton(c, 1.06)

        def calotte(face, x, y, l, h):
            if face == "dessus":
                return ton(c, 0.6) if x == l // 2 and 1 <= y <= h - 2 else tresse(c, x, y)  # calotte pincée
            if face == "dessous":
                return ton(c, 0.6)
            if y >= h - 2:  # ruban
                return (ton(r, 1.2) if x % 4 == 0 else r) if y == h - 2 else ton(r, 0.75)
            if co.get("epi") and face == "gauche" and x == 1:
                return OR if y % 2 else OR_CLAIR  # épi de blé glissé dans le ruban
            return tresse(c, x, y)
        return [Boite(-4.5, 4.5, 15.65, 15.90, -4.5, 4.5, bord),
                Boite(-2.45, 2.45, 15.90, 18.0, -2.45, 2.45, calotte)]
    if g in ("mine", "chantier"):
        avant = 3.25 if g == "mine" else 3.6  # le casque de chantier a une visière plus longue
        cote = 2.85 if g == "mine" else 2.75

        def rebord(face, x, y, l, h):
            if face == "dessus":
                if min(x, l - 1 - x, y, h - 1 - y) == 0:
                    return ton(c, 0.75)
                if co.get("sale") and bruit(x, y, 41) < 0.12:
                    return ton(c, 0.75)
                return plastique(c, x, y, 19)
            return ton(c, 0.6) if face == "dessous" else ton(c, 0.75)
        pieces = [Boite(-cote, cote, 15.70, 15.90, -cote, avant, rebord)]
        if g == "mine":
            def lampe(face, x, y, l, h):
                if face == "devant":
                    if x in (0, l - 1):
                        return BOITIER
                    return LENTILLE if y == 0 else co["lampe"]
                return ton(BOITIER, 1.2) if face == "dessus" else BOITIER
            pieces.append(Boite(-0.8, 0.8, 16.0, 17.05, 2.30, 3.10, lampe))
        else:
            pieces.append(Boite(-0.3, 0.3, 17.0, 17.35, -2.0, 2.0,
                                lambda face, x, y, l, h: ton(c, 1.2) if face == "dessus" else ton(c, 1.06)))
        return pieces
    return []


def atlas(boites):
    """Texture de la coiffe : chaque face a son rectangle (rangées de 32 pixels de large). Renvoie l'image et
    {(i, face): (x, y, l, h)}."""
    largeur, rects, x, y, haut_rangee = 32, {}, 0, 0, 0
    for i, b in enumerate(boites):
        for face, (l, h) in b.tailles().items():
            if x + l > largeur:
                x, y, haut_rangee = 0, y + haut_rangee, 0
            rects[(i, face)] = (x, y, l, h)
            x, haut_rangee = x + l, max(haut_rangee, h)
    hauteur = max(16, ((y + haut_rangee + 15) // 16) * 16)
    img = Image(largeur, hauteur)
    for (i, face), (rx, ry, l, h) in rects.items():
        for py in range(h):
            for px in range(l):
                img.pose(rx + px, ry + py, boites[i].peint(face, px, py, l, h))
    return img, rects


def obj_coiffe(boites, rects, l_img, h_img):
    """Maillage OBJ des pièces (quadrilatères, coordonnées de texture de l'atlas)."""
    v, vt, f = [], [], []
    for i, b in enumerate(boites):
        x0, x1, y0, y1, z0, z1 = b.x0, b.x1, b.y0, b.y1, b.z0, b.z1
        coins = {  # haut-gauche, haut-droite, bas-droite, bas-gauche de chaque face, vus de l'extérieur
            "dessus": [(x0, y1, z0), (x1, y1, z0), (x1, y1, z1), (x0, y1, z1)],
            "dessous": [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)],
            "devant": [(x0, y1, z1), (x1, y1, z1), (x1, y0, z1), (x0, y0, z1)],
            "derriere": [(x1, y1, z0), (x0, y1, z0), (x0, y0, z0), (x1, y0, z0)],
            "gauche": [(x1, y1, z1), (x1, y1, z0), (x1, y0, z0), (x1, y0, z1)],
            "droite": [(x0, y1, z0), (x0, y1, z1), (x0, y0, z1), (x0, y0, z0)],
        }
        for face, pts in coins.items():
            rx, ry, l, h = rects[(i, face)]
            uv = [(rx, ry), (rx + l, ry), (rx + l, ry + h), (rx, ry + h)]
            idx = []
            for (px, py, pz), (u, w) in zip(pts, uv):
                v.append(f"v {px:.3f} {py:.3f} {pz:.3f}")
                vt.append(f"vt {u / l_img:.5f} {1 - w / h_img:.5f}")
                idx.append(len(v))
            f.append("f " + " ".join(f"{n}/{n}" for n in idx))
    return ("# Coiffe d'un AmeBot — générée par tools/make_skins.py (docs/PEAUX.md §6), ne pas modifier à la main\n"
            + "\n".join(v + vt) + "\n" + "\n".join(f) + "\n")


# --- rendu en trois quarts (aperçu proche du jeu) -------------------------------------------------------------------
def rendu_3d(img, boites=(), tex=None, rects=None, s=8):
    """Projection oblique avec tampon de profondeur : face avant, côté gauche du personnage (à droite de l'image),
    dessus ; membres gauches = texture des droits en miroir (modèle 64 × 32) ; couche chapeau à sa vraie taille ;
    coiffe en 3D. Ombrage : côté 80 %, dessus 112 %."""
    k, ox, marge = 0.5, 2.0, 8.0
    out = Image(int(26 * s), int((32 + marge + 2) * s))
    fond, sol = rgb("#BFD9F2") + (255,), rgb("#9DB8D2") + (255,)
    prof = [[float("inf")] * out.w for _ in range(out.h)]
    for y in range(out.h):
        out.px[y] = [fond] * out.w
        for x in range(out.w):
            dx, dy = (x / s - (9.5 + ox)) / 9, (y / s - (32 + marge + 0.2)) / 1.4
            if dx * dx + dy * dy <= 1:
                out.px[y][x] = sol

    def peindre(o, a, b, nu, nv, lire, f, z0, dz):
        """Parallélogramme o + i·a + j·b (0 ≤ i < nu, 0 ≤ j < nv) ; profondeur z0 + i·dz[0] + j·dz[1]."""
        det = a[0] * b[1] - a[1] * b[0]
        xs = [o[0], o[0] + nu * a[0], o[0] + nv * b[0], o[0] + nu * a[0] + nv * b[0]]
        ys = [o[1], o[1] + nu * a[1], o[1] + nv * b[1], o[1] + nu * a[1] + nv * b[1]]
        for py in range(max(0, int(min(ys) * s)), min(out.h, int(max(ys) * s) + 1)):
            for px in range(max(0, int(min(xs) * s)), min(out.w, int(max(xs) * s) + 1)):
                qx, qy = (px + 0.5) / s - o[0], (py + 0.5) / s - o[1]
                i, j = (qx * b[1] - qy * b[0]) / det, (a[0] * qy - a[1] * qx) / det
                if 0 <= i < nu and 0 <= j < nv:
                    d = z0 + i * dz[0] + j * dz[1]
                    if d <= prof[py][px] + 1e-6:
                        c = lire(i, j)
                        if c and c[3]:
                            out.px[py][px] = tuple(min(255, int(x * f)) for x in c[:3]) + (255,)
                            prof[py][px] = d

    def pave(X, Y, Z, w, h, d, dessus, cote, face):
        """Pavé en texels (X vers la droite, Y vers le bas, Z en profondeur) ; dessus(i, j : j = 0 à l'avant)."""
        X, Y = X + ox, Y + marge
        p = (X + Z * k, Y - Z * k)
        peindre(p, (1, 0), (k, -k), w, d, dessus, 1.12, Z, (0, 1))
        peindre((X + w + Z * k, Y - Z * k), (k, -k), (0, 1), d, h, cote, 0.8, Z, (1, 0))
        peindre(p, (1, 0), (0, 1), w, h, face, 1.0, Z, (0, 0))

    def skin(partie, face, miroir, nu, nv, inverse_j=False):
        l, h = taille_face(partie, face)
        fx, fy = PARTIES[partie]["faces"][face]

        def lire(i, j):
            u, v = min(l - 1, int(i / nu * l)), min(h - 1, int(j / nv * h))
            if inverse_j:
                v = h - 1 - v
            return img.get(fx + (l - 1 - u if miroir else u), fy + v)
        return lire

    # parties du corps : X, Y, Z (coin avant-haut-gauche, en texels), largeur, hauteur, profondeur, miroir
    for partie, X, Y, Z, w, h, d, miroir in (("jambe", 4, 20, 2, 4, 12, 4, False), ("jambe", 8, 20, 2, 4, 12, 4, True),
                                             ("bras", 0, 8, 2, 4, 12, 4, False), ("corps", 4, 8, 2, 8, 12, 4, False),
                                             ("bras", 12, 8, 2, 4, 12, 4, True), ("tete", 4, 0, 0, 8, 8, 8, False)):
        cote = "droite" if miroir else "gauche"
        pave(X, Y, Z, w, h, d, skin(partie, "dessus", miroir, w, d, True), skin(partie, cote, miroir, d, h),
             skin(partie, "face", miroir, w, h))
    m = 0.2 / U  # couche chapeau : 0,2 unité de plus de chaque côté
    pave(4 - m, -m, -m, 8 + 2 * m, 8 + 2 * m, 8 + 2 * m, skin("chapeau", "dessus", False, 8 + 2 * m, 8 + 2 * m, True),
         skin("chapeau", "gauche", False, 8 + 2 * m, 8 + 2 * m), skin("chapeau", "face", False, 8 + 2 * m, 8 + 2 * m))
    for n, b in enumerate(boites):
        w, h, d = (b.x1 - b.x0) / U, (b.y1 - b.y0) / U, (b.z1 - b.z0) / U

        def atl(face, nu, nv, inverse_j=False, n=n):
            rx, ry, l, hh = rects[(n, face)]

            def lire(i, j):
                u, v = min(l - 1, int(i / nu * l)), min(hh - 1, int(j / nv * hh))
                return tex.get(rx + u, ry + (hh - 1 - v if inverse_j else v))
            return lire
        pave(8 + b.x0 / U, (TETE_HAUT - b.y1) / U, 4 - b.z1 / U, w, h, d, atl("dessus", w, d, True),
             atl("gauche", d, h), atl("devant", w, h))
    return out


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


# --- bulles d'émotion (docs/SPEC.md §7.7, docs/PEAUX.md §7) ----------------------------------------------------
# Une bulle 16 × 16 et un symbole de 10 × 8, jamais un visage : le leur reste blanc et sans traits.
BULLE = ("..############..", ".#oooooooooooo#.", "#oooooooooooooo#", "#oooooooooooooo#", "#oooooooooooooo#",
         "#oooooooooooooo#", "#oooooooooooooo#", "#oooooooooooooo#", "#oooooooooooooo#", "#oooooooooooooo#",
         "#oooooooooooooo#", ".#oooooooooooo#.", "..#####oo#####..", "......#oo#......", ".......##.......",
         "................")
SYMBOLES = {  # clé de humeur.lua : (couleur, dessin)
    "joie": ("#E0A100", ("...XXXXXX.", "...XXXXXX.", "...X....X.", "...X....X.", "...X....X.", ".XXX..XXX.",
                         "XXXX.XXXX.", ".XX...XX..")),  # notes de musique
    "fierte": ("#7B3FA6", ("....XX....", "....XX....", "XXXXXXXXXX", ".XXXXXXXX.", "..XXXXXX..", "..XXXXXX..",
                           ".XXX..XXX.", ".XX....XX.")),  # étoile
    "colere": ("#C0392B", ("..XX..XX..", "..XX..XX..", "XXX....XXX", "..........", "..........", "XXX....XXX",
                           "..XX..XX..", "..XX..XX..")),  # veine qui palpite
    "peur": ("#D35400", ("..XX..XX..", "..XX..XX..", "..XX..XX..", "..XX..XX..", "..XX..XX..", "..........",
                         "..XX..XX..", "..XX..XX..")),  # deux points d'exclamation
    "tristesse": ("#2E6DA4", ("....XX....", "....XX....", "...XXXX...", "..XXXXXX..", "..XXXXXX..", "..XXXXXX..",
                              "...XXXX...", "....XX....")),  # goutte
    "ennui": ("#6B6B6B", ("..........", "..........", "..........", "XX..XX..XX", "XX..XX..XX", "..........",
                          "..........", "..........")),  # points de suspension
    "coeur": ("#D6336C", ("..........", ".XXX..XXX.", "XXXXXXXXXX", "XXXXXXXXXX", ".XXXXXXXX.", "..XXXXXX..",
                          "...XXXX...", "....XX....")),  # cœur : un penchant (relations.lua)
}
HORS_HUMEUR = {"coeur"}  # bulles des tournants de relations.lua, sans émotion du même nom


def bulle(cle):
    couleur, dessin = SYMBOLES[cle]
    img = Image(16, 16)
    for y, ligne in enumerate(BULLE):
        for x, c in enumerate(ligne):
            img.pose(x, y, {"#": "#3A3A3A", "o": "#FFFFFF"}.get(c))
    for y, ligne in enumerate(dessin):
        for x, c in enumerate(ligne):
            img.pose(3 + x, 2 + y, couleur if c == "X" else None)
    return img


def bulles(seulement_controle, apercus):
    """Écrit (ou contrôle) textures/amebots_humeur_<clé>.png ; renvoie le nombre d'erreurs."""
    lua = (ROOT / "humeur.lua").read_text(encoding="utf-8")
    cles = re.findall(r'^\t\{ cle = "(\w+)"', lua, re.M)
    erreurs = 0 if set(cles) == set(SYMBOLES) - HORS_HUMEUR else 1
    planche_bulles = Image(18 * len(SYMBOLES), 16)
    for i, cle in enumerate(SYMBOLES):
        img, chemin = bulle(cle), ROOT / f"textures/amebots_humeur_{cle}.png"
        if not seulement_controle:
            img.png(chemin)
        elif not (chemin.exists() and lire_png(chemin).px == img.px):
            print(f"ÉCHEC  {chemin.name} : absente ou différente de celle générée (make skins)")
            erreurs += 1
        for y in range(16):
            planche_bulles.px[y][18 * i:18 * i + 16] = img.px[y]
    if not seulement_controle:
        planche_bulles.png(apercus / "bulles.png", 8)
    print(("OK     " if not erreurs else "ÉCHEC  ") + f"bulles d'émotion : {', '.join(SYMBOLES)}")
    return erreurs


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
    erreurs_total, planches, rendus = 0, [], []
    for nom, peau, couleur in fiches():
        chemin = ROOT / "textures" / peau
        img = lire_png(chemin) if seulement_controle else dessiner(nom, couleur)
        erreurs = controler(nom, couleur, img)
        # coiffe 3D : models/amebots_coiffe_<rôle>.obj et textures/amebots_coiffe_<rôle>.png (lus par corps/entite.lua)
        base = chemin.stem.replace("amebots_", "amebots_coiffe_", 1)
        obj, tex_png = ROOT / "models" / (base + ".obj"), ROOT / "textures" / (base + ".png")
        boites = accessoire(tenue(nom, couleur))
        tex, rects = atlas(boites) if boites else (None, None)
        texte_obj = obj_coiffe(boites, rects, tex.w, tex.h) if boites else None
        if seulement_controle:
            if boites and not (obj.exists() and obj.read_text(encoding="utf-8") == texte_obj and tex_png.exists()
                               and lire_png(tex_png).px == tex.px):
                erreurs.append(f"coiffe 3D absente ou différente de celle générée : {obj.name} (make skins)")
            if not boites and (obj.exists() or tex_png.exists()):
                erreurs.append(f"coiffe 3D en trop : {obj.name}")
        else:
            img.png(chemin)
            if boites:
                obj.parent.mkdir(exist_ok=True)
                obj.write_text(texte_obj, encoding="utf-8")
                tex.png(tex_png)
            else:
                for f in (obj, tex_png):
                    if f.exists():
                        f.unlink()
            img.png(apercus / (chemin.stem + "_x8.png"), 8)
            pl = planche(img)
            pl.png(apercus / (chemin.stem + "_planche.png"), 8)
            planches.append(pl)
            r3 = rendu_3d(img, boites, tex, rects)
            r3.png(apercus / (chemin.stem + "_3d.png"))
            rendus.append(r3)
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
        equipe = Image(sum(r.w for r in rendus), rendus[0].h)
        x0 = 0
        for r in rendus:
            for y in range(r.h):
                equipe.px[y][x0:x0 + r.w] = r.px[y]
            x0 += r.w
        equipe.png(apercus / "equipe.png")
        print(f"aperçus : {apercus}/planches.png, {apercus}/equipe.png")
    erreurs_total += bulles(seulement_controle, apercus)
    return 1 if erreurs_total else 0


if __name__ == "__main__":
    sys.exit(main())
