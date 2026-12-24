"""Moteur de rendu des constructions (tools/render_build.py) : vraies textures, vraies formes, sans client ni dépendance.

Chaque nœud devient des polygones texturés : cube, boîtes (nodebox), modèle .obj de son mod (pentes de moreblocks,
meubles), croix d'une plante, plaque d'un panneau. Rotation du facedir : celle du moteur (mapnode.cpp). Un modèle
illisible (.b3d) est remplacé par ses boîtes de sélection. Perspective, tampon de profondeur, soleil et ombres portées
(un rayon par face), sol d'herbe autour : on juge le bâtiment à peu près comme un joueur le verra.
"""
import math
import os
import re
import struct
import zlib

# --- PNG -----------------------------------------------------------------------------------------------------------


def lire_png(chemin):
    """Pixels RGBA d'un PNG (1 à 8 bits, tous types). Renvoie (l, h, [rgba…]) ou None (entrelacé, 16 bits)."""
    data = open(chemin, "rb").read()
    pos, idat, pal, trns = 8, b"", None, None
    w = h = prof = coul = 0
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        c = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if typ == b"IHDR":
            w, h, prof, coul, _, _, entrelace = struct.unpack(">IIBBBBB", c)
            if entrelace or prof > 8:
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
        for x in range(ligne if f else 0):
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
                out.append(tuple(v) + (0 if trns and tuple(v) == tuple(trns[1::2]) else 255,))
            elif coul == 0:
                g = v[0] * 255 // ((1 << prof) - 1)
                out.append((g, g, g, 255))
            elif coul == 4:
                out.append((v[0], v[0], v[0], v[1]))
            else:
                r, g, b = pal[v[0]]
                out.append((r, g, b, trns[v[0]] if trns and v[0] < len(trns) else 255))
    return w, h, out


def ecrire_png(chemin, w, h, px):
    """px : bytearray RVB."""
    brut = b"".join(b"\x00" + bytes(px[y * w * 3:(y + 1) * w * 3]) for y in range(h))

    def bloc(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(chemin, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + bloc(b"IDAT", zlib.compress(brut, 6)) + bloc(b"IEND", b""))


# --- textures ------------------------------------------------------------------------------------------------------
class Textures:
    def __init__(self, dossiers):
        self.fichiers, self.lues, self.brutes = {}, {}, {}
        for base in dossiers:
            for dossier, sous, noms in os.walk(base, followlinks=True):
                sous[:] = [s for s in sous if s not in (".git", "locale", "sounds", "docs", "screenshots", "amebots")]
                if os.path.basename(dossier) in ("textures", "models", "media") or "textures" in dossier:
                    for n in noms:
                        if n.endswith((".png", ".obj")):
                            self.fichiers.setdefault(n, os.path.join(dossier, n))

    def brute(self, nom):
        if nom not in self.brutes:
            lu = self.fichiers.get(nom) and lire_png(self.fichiers[nom])
            if lu and lu[1] > lu[0]:  # animée : la première image
                lu = (lu[0], lu[0], lu[2][:lu[0] * lu[0]])
            self.brutes[nom] = lu or None
        return self.brutes[nom]

    def lire(self, tuile):
        """Texture d'une tuile (superpositions, transformations et teintes simples de Luanti), ou None."""
        if tuile not in self.lues:
            self.lues[tuile] = self._composer(tuile or "")
        return self.lues[tuile]

    def _composer(self, tuile):
        tex, parts, niveau, debut = None, [], 0, 0
        for i, c in enumerate(tuile):  # découpe aux « ^ » hors parenthèses
            niveau += (c == "(") - (c == ")")
            if c == "^" and niveau == 0:
                parts.append(tuile[debut:i])
                debut = i + 1
        parts.append(tuile[debut:])
        for part in parts:
            part = part.strip()
            if part.startswith("(") and part.endswith(")"):
                t = self.lire(part[1:-1])
                tex = self._poser(tex, t) if tex and t else tex or t
                continue
            if part.startswith("[combine") or part.startswith("[lowpart"):
                part = (re.findall(r"([A-Za-z0-9_\-.]+\.png)", part) or [""])[0]
            if part.startswith("[transform") and tex:
                tex = self._tourner(tex, part[10:])
            elif part.startswith(("[colorize:", "[multiply:")) and tex:
                m = re.match(r"\[(\w+):#([0-9a-fA-F]{6})\w*(?::(\d+))?", part)
                if m:
                    c = [int(m.group(2)[i:i + 2], 16) for i in (0, 2, 4)]
                    k = int(m.group(3) or 255) / 255
                    if m.group(1) == "multiply":
                        px = [(p[0] * c[0] // 255, p[1] * c[1] // 255, p[2] * c[2] // 255, p[3]) for p in tex[2]]
                    else:
                        px = [tuple(int(p[i] * (1 - k) + c[i] * k) for i in range(3)) + (p[3],) for p in tex[2]]
                    tex = (tex[0], tex[1], px)
            elif part.endswith(".png"):
                t = self.brute(part)
                if t and tex:
                    tex = self._poser(tex, t)
                elif t:
                    tex = t
        return tex

    @staticmethod
    def _poser(a, b):
        w, h = max(a[0], b[0]), max(a[1], b[1])
        px = []
        for y in range(h):
            for x in range(w):
                p = a[2][(y * a[1] // h) * a[0] + x * a[0] // w]
                q = b[2][(y * b[1] // h) * b[0] + x * b[0] // w]
                k = q[3] / 255
                px.append(tuple(int(p[i] * (1 - k) + q[i] * k) for i in range(3)) + (max(p[3], q[3]),))
        return w, h, px

    @staticmethod
    def _tourner(t, sens):
        w, h, px = t
        for op in re.findall(r"FX|FY|R90|R180|R270|[1-7]", sens):
            op = {"1": "R90", "2": "R180", "3": "R270", "4": "FX", "6": "FY"}.get(op, op)
            if op == "FX":
                px = [px[y * w + w - 1 - x] for y in range(h) for x in range(w)]
            elif op == "FY":
                px = [px[(h - 1 - y) * w + x] for y in range(h) for x in range(w)]
            else:
                for _ in range({"R90": 1, "R180": 2, "R270": 3}.get(op, 0)):
                    px = [px[x * w + w - 1 - y] for y in range(w) for x in range(h)]
                    w, h = h, w
        return w, h, px


# --- formes --------------------------------------------------------------------------------------------------------
def tourner(x, y, z, param2):
    """Un point du nœud (facedir 0) dans le monde : la rotation du moteur (mapnode.cpp)."""
    def tour(a, b, q):
        for _ in range(q % 4):
            a, b = -b, a
        return a, b
    axe, q = divmod(param2 % 32 % 24, 4)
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


MURAL = {0: (0, 1, 0), 1: (0, -1, 0), 2: (1, 0, 0), 3: (-1, 0, 0), 4: (0, 0, 1), 5: (0, 0, -1)}


def mural(x, y, z, p2):
    """Un point d'un nœud wallmounted (dessiné pour le sol, y = −0,5) contre la face qui le porte."""
    if p2 == 0:
        return x, -y, -z
    if p2 == 2:
        return -y, x, z
    if p2 == 3:
        return y, -x, z
    if p2 == 4:
        return x, z, -y
    if p2 == 5:
        return x, -z, y
    return x, y, z


def boite(b):
    """Les six faces d'une boîte : (sommets, uv, tuile) ; tuiles : dessus, dessous, +X, −X, +Z, −Z."""
    x0, y0, z0, x1, y1, z1 = b
    u = lambda v: v + 0.5  # noqa: E731
    return [
        ([(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)],
         [(u(x0), 1 - u(z1)), (u(x1), 1 - u(z1)), (u(x1), 1 - u(z0)), (u(x0), 1 - u(z0))], 0),
        ([(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)],
         [(u(x0), 1 - u(z0)), (u(x1), 1 - u(z0)), (u(x1), 1 - u(z1)), (u(x0), 1 - u(z1))], 1),
        ([(x1, y1, z0), (x1, y1, z1), (x1, y0, z1), (x1, y0, z0)],
         [(u(z0), 1 - u(y1)), (u(z1), 1 - u(y1)), (u(z1), 1 - u(y0)), (u(z0), 1 - u(y0))], 2),
        ([(x0, y1, z1), (x0, y1, z0), (x0, y0, z0), (x0, y0, z1)],
         [(1 - u(z1), 1 - u(y1)), (1 - u(z0), 1 - u(y1)), (1 - u(z0), 1 - u(y0)), (1 - u(z1), 1 - u(y0))], 3),
        ([(x1, y1, z1), (x0, y1, z1), (x0, y0, z1), (x1, y0, z1)],
         [(1 - u(x1), 1 - u(y1)), (1 - u(x0), 1 - u(y1)), (1 - u(x0), 1 - u(y0)), (1 - u(x1), 1 - u(y0))], 4),
        ([(x0, y1, z0), (x1, y1, z0), (x1, y0, z0), (x0, y0, z0)],
         [(u(x0), 1 - u(y1)), (u(x1), 1 - u(y1)), (u(x1), 1 - u(y0)), (u(x0), 1 - u(y0))], 5),
    ]


CUBE = boite((-0.5, -0.5, -0.5, 0.5, 0.5, 0.5))
OBJ = {}


def lire_obj(chemin, echelle):
    """Polygones d'un modèle Wavefront : X inversé et V retourné, comme le lit le moteur ; une tuile par matière."""
    cle = (chemin, echelle)
    if cle in OBJ:
        return OBJ[cle]
    v, vt, faces, tuiles, groupe, matiere = [], [], [], {}, "", ""
    for ligne in open(chemin, encoding="utf-8", errors="replace"):
        m = ligne.split()
        if not m:
            continue
        if m[0] == "v":
            v.append((-float(m[1]) * echelle, float(m[2]) * echelle, float(m[3]) * echelle))
        elif m[0] == "vt":
            vt.append((float(m[1]), 1 - float(m[2])))
        elif m[0] == "g":
            groupe = " ".join(m[1:])
        elif m[0] == "usemtl":
            matiere = m[1] if len(m) > 1 else ""
        elif m[0] == "f":
            pts, uv = [], []
            for s in m[1:]:
                idx = s.split("/")
                pts.append(v[int(idx[0]) - 1 if int(idx[0]) > 0 else int(idx[0])])
                t = idx[1] if len(idx) > 1 else ""
                uv.append(vt[int(t) - 1 if int(t) > 0 else int(t)] if t else (0.5, 0.5))
            faces.append((pts[::-1], uv[::-1], tuiles.setdefault((groupe, matiere), len(tuiles))))
    OBJ[cle] = faces
    return faces


CROIX = [([(-0.4, 0.4, -0.4), (0.4, 0.4, 0.4), (0.4, -0.5, 0.4), (-0.4, -0.5, -0.4)], [(0, 0), (1, 0), (1, 1), (0, 1)], 0),
         ([(-0.4, 0.4, 0.4), (0.4, 0.4, -0.4), (0.4, -0.5, -0.4), (-0.4, -0.5, 0.4)], [(0, 0), (1, 0), (1, 1), (0, 1)], 0)]
PLAQUE = [([(-0.5, -0.45, 0.5), (0.5, -0.45, 0.5), (0.5, -0.45, -0.5), (-0.5, -0.45, -0.5)],
           [(0, 0), (1, 0), (1, 1), (0, 1)], 0)]


def polygones(d, param2, textures):
    """(polygones dans le repère du nœud, deux faces visibles ?) d'un nœud."""
    dt, p2t = d.get("drawtype") or "normal", d.get("paramtype2") or "none"
    oriente = "dir" in p2t
    if dt in ("airlike", "liquid", "flowingliquid") and dt == "airlike":
        return [], False
    if dt in ("plantlike", "firelike", "plantlike_rooted"):
        return CROIX, True
    if dt == "signlike":
        return [([mural(*p, param2 % 8) for p in f], uv, t) for f, uv, t in PLAQUE], True
    if dt == "torchlike":
        return CROIX, True
    faces, double = None, False
    if dt == "mesh":
        chemin = textures.fichiers.get(d.get("mesh") or "")
        if chemin and chemin.endswith(".obj"):
            faces, double = lire_obj(chemin, d.get("echelle") or 1), True
    if faces is None and d.get("boites"):
        faces = [f for b in d["boites"] for f in boite(b)]
    if faces is None:
        faces = CUBE
    if oriente and param2 % 32 % 24 > 0:
        faces = [([tourner(*p, param2) for p in f], uv, t) for f, uv, t in faces]
    elif "wallmounted" in p2t and (dt == "mesh" or dt == "nodebox"):
        faces = [([mural(*p, param2 % 8) for p in f], uv, t) for f, uv, t in faces]
    return faces, double


# --- scène -----------------------------------------------------------------------------------------------------------
SOLEIL = (0.42, 0.78, -0.46)  # du sud-est, haut
CIEL_HAUT, CIEL_BAS = (128, 176, 226), (206, 226, 242)


def _norme(v):
    n = math.sqrt(sum(c * c for c in v)) or 1
    return tuple(c / n for c in v)


def _croix(a, b):
    return a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


class Scene:
    """noeuds : [[x, y, z, nom, param2]…] ; defs : registre exporté ; sol : herbe autour (marge en blocs), ou None."""

    def __init__(self, noeuds, defs, textures, sol=4):
        self.t, self.defs, self.faces = textures, defs, []
        cases, pleins = {}, set()
        for n in noeuds:
            nom = n[3]
            if nom not in defs and nom + "_a" in defs:  # une porte : l'objet pose <porte>_a
                nom += "_a"
            cases[(n[0], n[1], n[2])] = (nom, n[4] if len(n) > 4 else 0)
        xs, ys, zs = zip(*cases)
        self.min, self.max = (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))
        if sol is not None:
            for x in range(self.min[0] - sol, self.max[0] + sol + 1):
                for z in range(self.min[2] - sol, self.max[2] + sol + 1):
                    cases.setdefault((x, -1, z), ("default:dirt_with_grass", 0))
        for p, (nom, _) in cases.items():
            if (defs.get(nom, {}).get("drawtype") or "normal") == "normal":
                pleins.add(p)
        soleil = _norme(SOLEIL)
        ombre_de = {p for p, (nom, _) in cases.items() if (defs.get(nom, {}).get("drawtype") or "normal") in
                    ("normal", "nodebox", "mesh", "allfaces_optional")
                    and "slab" not in nom and "panel" not in nom and "pane" not in nom and "fence" not in nom}
        for (x, y, z), (nom, p2) in sorted(cases.items()):
            d = defs.get(nom) or {"tiles": [], "drawtype": "normal"}
            tiles = d.get("tiles") or [""]
            if nom.startswith("doors:door_"):  # modèle .b3d : un panneau de deux blocs
                d = {"drawtype": "nodebox", "paramtype2": "facedir", "boites": [[-0.5, -0.5, -0.5, 0.5, 1.5, -0.38]]}
            faces, double = polygones(d, int(p2 or 0), textures)
            verre = (d.get("drawtype") or "").startswith("glasslike")
            lum = (d.get("light_source") or 0) >= 8
            for pts, uv, t in faces:
                a, b, c = pts[0], pts[1], pts[2]
                nrm = _norme(_croix(tuple(b[i] - a[i] for i in range(3)), tuple(c[i] - a[i] for i in range(3))))
                # face contre un voisin plein (ou même verre) : cachée
                for axe in range(3):
                    if abs(nrm[axe]) > 0.99 and all(abs(abs(p[axe]) - 0.5) < 0.001 for p in pts):
                        s = 1 if pts[0][axe] > 0 else -1
                        v = (x + s * (axe == 0), y + s * (axe == 1), z + s * (axe == 2))
                        if v in pleins or (verre and cases.get(v, ("",))[0] == nom):
                            pts = None
                        break
                if not pts:
                    continue
                tex = textures.lire(tiles[min(t, len(tiles) - 1)])
                monde = [(p[0] + x, p[1] + y, p[2] + z) for p in pts]
                self.faces.append((monde, uv, nrm, tex, double, lum, 
                                   self._ombre(monde, nrm, soleil, ombre_de, pleins)))

    @staticmethod
    def _ombre(pts, nrm, soleil, ombre_de, pleins):
        """Lumière du soleil reçue par une face : 1 en plein jour, 0 à l'ombre (un rayon depuis son milieu)."""
        n = len(pts)
        o = [sum(p[i] for p in pts) / n + 0.05 * nrm[i] + 0.02 * soleil[i] for i in range(3)]
        depart = tuple(int(math.floor(o[i] - 0.3 * nrm[i] + 0.5)) for i in range(3))
        for k in range(1, 44):
            q = tuple(int(math.floor(o[i] + soleil[i] * k * 0.5 + 0.5)) for i in range(3))
            if q != depart and q in ombre_de and (k > 3 or q in pleins):  # une pente voisine ne cache pas le soleil
                return 0.0
        return 1.0

    def image(self, w, h, azimut, hauteur=24, champ=32, cadre=1.0):
        """Vue en perspective, bâtiment centré. azimut : d'où l'on regarde (0 : du sud, 90 : de l'est)."""
        c = [(self.min[i] + self.max[i]) / 2 for i in range(3)]
        c[1] = max(0, self.min[1]) * 0.5 + self.max[1] * 0.46
        a, e = math.radians(azimut), math.radians(hauteur)
        vers = (math.sin(a) * math.cos(e), math.sin(e), -math.cos(a) * math.cos(e))
        droite = _norme(_croix((0, 1, 0), tuple(-v for v in vers)))
        haut = _croix(tuple(-v for v in vers), droite)
        f = 1 / math.tan(math.radians(champ) / 2)
        dist = 1.0
        for i in range(8):  # la distance où tout tient dans l'image
            x = [self.min[0] - 0.5, self.max[0] + 0.5][i & 1] - c[0]
            y = [max(-1, self.min[1]), self.max[1] + 0.5][i >> 1 & 1] - c[1]
            z = [self.min[2] - 0.5, self.max[2] + 0.5][i >> 2 & 1] - c[2]
            p = (x, y, z)
            dist = max(dist, _dot(p, vers) + abs(_dot(p, haut)) * f, _dot(p, vers) + abs(_dot(p, droite)) * f * h / w)
        dist *= 1.03 * cadre
        oeil = tuple(c[i] + vers[i] * dist for i in range(3))
        ech = f * h / 2
        px, zb = bytearray(w * h * 3), [1e9] * (w * h)
        for y in range(h):
            k = y / h
            px[y * w * 3:(y + 1) * w * 3] = bytes(int(CIEL_HAUT[i] * (1 - k) + CIEL_BAS[i] * k) for i in range(3)) * w
        soleil = _norme(SOLEIL)
        cx, cy = w / 2, h / 2
        for pts, uv, nrm, tex, double, lum, jour in self.faces:
            rel = (pts[0][0] - oeil[0], pts[0][1] - oeil[1], pts[0][2] - oeil[2])
            face = _dot(rel, nrm)
            if face >= 0:
                if not double:
                    continue
                nrm = (-nrm[0], -nrm[1], -nrm[2])
            proj = []
            for p in pts:
                r = (p[0] - oeil[0], p[1] - oeil[1], p[2] - oeil[2])
                prof = -_dot(r, vers)
                if prof < 0.1:
                    break
                proj.append((cx + _dot(r, droite) * ech / prof, cy - _dot(r, haut) * ech / prof, prof))
            if len(proj) < len(pts):
                continue
            direct = max(0.0, _dot(nrm, soleil)) * jour
            k = 1.0 if lum else 0.50 + 0.10 * nrm[1] + 0.06 * abs(nrm[0]) + 0.52 * direct
            for i in range(1, len(proj) - 1):
                self._triangle(px, zb, w, h, (proj[0], proj[i], proj[i + 1]), (uv[0], uv[i], uv[i + 1]), tex, k)
        return px

    @staticmethod
    def _triangle(px, zb, w, h, p, uv, tex, k):
        (x0, y0, z0), (x1, y1, z1), (x2, y2, z2) = p
        det = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if abs(det) < 1e-6:
            return
        haut, bas = max(0, math.ceil(min(y0, y1, y2) - 0.5)), min(h - 1, math.floor(max(y0, y1, y2) - 0.5))
        if tex:
            tw, th, tp = tex
        else:
            tw, th, tp = 1, 1, [(150, 150, 150, 255)]
        (u0, v0), (u1, v1), (u2, v2) = uv
        # plans affines : z, u, v en fonction de (x, y)

        def plan(a, b, c):
            gx = ((b - a) * (y2 - y0) - (c - a) * (y1 - y0)) / det
            gy = ((c - a) * (x1 - x0) - (b - a) * (x2 - x0)) / det
            return gx, gy, a - gx * x0 - gy * y0
        zx, zy, zc = plan(z0, z1, z2)
        ux, uy, uc = plan(u0 * tw, u1 * tw, u2 * tw)
        vx, vy, vc = plan(v0 * th, v1 * th, v2 * th)
        umin, umax = min(u0, u1, u2) * tw, max(u0, u1, u2) * tw - 0.01
        vmin, vmax = min(v0, v1, v2) * th, max(v0, v1, v2) * th - 0.01
        cotes = ((x0, y0, x1, y1), (x1, y1, x2, y2), (x2, y2, x0, y0))
        for y in range(haut, bas + 1):
            yc, gauche, droit = y + 0.5, 1e9, -1e9
            for xa, ya, xb, yb in cotes:
                if (ya <= yc) != (yb <= yc):
                    x = xa + (yc - ya) * (xb - xa) / (yb - ya)
                    if x < gauche:
                        gauche = x
                    if x > droit:
                        droit = x
            debut, fin = max(0, math.ceil(gauche - 0.5)), min(w - 1, math.ceil(droit - 0.5) - 1)
            if debut > fin:
                continue
            xc, i = debut + 0.5, y * w + debut
            z, u, v = zx * xc + zy * yc + zc, ux * xc + uy * yc + uc, vx * xc + vy * yc + vc
            for i in range(i, i + fin - debut + 1):
                if z < zb[i]:
                    uu = umin if u < umin else umax if u > umax else u
                    vv = vmin if v < vmin else vmax if v > vmax else v
                    c = tp[(int(vv) % th) * tw + int(uu) % tw]
                    if c[3] > 100:
                        zb[i] = z
                        r, g, b = c[0] * k, c[1] * k, c[2] * k
                        j = i * 3
                        px[j] = 255 if r > 255 else int(r)
                        px[j + 1] = 255 if g > 255 else int(g)
                        px[j + 2] = 255 if b > 255 else int(b)
                z += zx
                u += ux
                v += vx


def assembler(images, fond=(25, 25, 30)):
    """Images côte à côte : [(largeur, hauteur, pixels)…] -> (l, h, pixels)."""
    l, h = sum(i[0] for i in images) + 4 * (len(images) - 1), max(i[1] for i in images)
    px, x0 = bytearray(bytes(fond) * (l * h)), 0
    for w, hh, p in images:
        for y in range(hh):
            j = (y * l + x0) * 3
            px[j:j + w * 3] = p[y * w * 3:(y + 1) * w * 3]
        x0 += w + 4
    return l, h, px
