#!/usr/bin/env python3
"""Rendu PNG d'une construction, sans client (skill build-design) : tools/render_build.py <bâtiment.json> <sortie.png>.

Entrée : JSON { noeuds: [[x, y, z, nom, param2, rôle?] …], defs? } (tools/plan.lua, ou export d'une région du monde).
Vraies textures et vraies formes (tools/rendu3d.py). Les nœuds sont décrits par le registre exporté par le mod de dev :
tests/_tmp/registre/monde/ (tools/registre.sh, tous les mods de décor), sinon celui du serveur de dev, plus ce que
l'export sait des siens (defs). Image : vue depuis le sud-est (façade avant, côté est), puis depuis le nord-ouest.
Options : --vue <azimut> une seule vue (0 : du sud, 90 : de l'est) ; --hauteur <degrés> ; --taille <l>x<h> ;
--coupe <y> : seulement ce qui est à cette hauteur ou plus bas (l'intérieur) ; --sans-sol ; --titre (ignoré).
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rendu3d  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MONDES = [os.path.join(ROOT, "tests", "_tmp", "registre", "monde"), os.path.join(ROOT, ".run", "user", "worlds", "dev")]


def lire_options(brut):
    o, fichiers = {"taille": "820x620", "hauteur": "24"}, []
    while brut:
        a = brut.pop(0)
        if a == "--sans-sol":
            o["sans-sol"] = True
        elif a.startswith("--") and brut:
            o[a[2:]] = brut.pop(0)
        elif not a.startswith("--"):
            fichiers.append(a)
    if len(fichiers) != 2:
        sys.exit(__doc__)
    return fichiers, o


def main():
    (entree, sortie), o = lire_options(sys.argv[1:])
    bat = json.load(open(entree, encoding="utf-8"))
    monde = next((m for m in MONDES if os.path.exists(os.path.join(m, "registered_nodes.json"))), None)
    defs = json.load(open(os.path.join(monde, "registered_nodes.json"), encoding="utf-8")) if monde else {}
    for nom, d in (bat.get("defs") or {}).items():
        if nom not in defs:
            defs[nom] = dict(d, boites=d.get("boites") or d.get("boite"))
    # un export du moteur (core.write_json) écrit les nombres en flottants : -16.0
    noeuds = [[int(round(n[0])), int(round(n[1])), int(round(n[2])), n[3], int(n[4] if len(n) > 4 else 0)]
              for n in bat["noeuds"]]
    if "coupe" in o:
        noeuds = [n for n in noeuds if n[1] <= int(o["coupe"])]
    dossiers = [os.path.join(ROOT, ".deps", "games", "minetest", "mods")]
    dossiers.append(os.path.join(monde, "worldmods") if monde else os.path.join(ROOT, ".deps", "mods"))
    scene = rendu3d.Scene(noeuds, defs, rendu3d.Textures(dossiers), None if o.get("sans-sol") or
                          min(n[1] for n in noeuds) < -8 else 4)
    w, h = (int(v) for v in o["taille"].split("x"))
    vues = [float(o["vue"])] if "vue" in o else [38, 218]
    images = [(w, h, scene.image(w, h, v, float(o["hauteur"]))) for v in vues]
    rendu3d.ecrire_png(sortie, *rendu3d.assembler(images))
    comptes = {}
    for n in noeuds:
        comptes[n[3]] = comptes.get(n[3], 0) + 1
    print(f"{sortie} : {len(noeuds)} nœuds, {len(comptes)} matériaux")
    for nom, c in sorted(comptes.items(), key=lambda x: (-x[1], x[0])):
        print(f"  {c:4} {nom}{'' if nom in defs or nom + '_a' in defs else '  (inconnu du registre)'}")


if __name__ == "__main__":
    main()
