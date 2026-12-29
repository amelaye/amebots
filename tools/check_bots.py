#!/usr/bin/env python3
"""Contrôle des données des bots et de la configuration Claude Code (make check).

- Chaque fiche (bots/personas, bots/competences, .claude/agents, .claude/skills) passe le contrôle du hook
  .claude/hooks/check_edit.py (champs, tailles, phrases « occupé », aucun identifiant mod:objet injecté…).
- Bloc commun du prompt (compétences « quand: toujours ») ≤ 3 500 caractères (docs/SPEC.md §4.3).
- Outils des fiches présents dans docs/OUTILS.md ; compétences des fiches existantes.
- Chaque bot a son propre modèle d'Ollama (champ ollama:), différent de celui des autres (docs/SPEC.md §5.4).

Usage : python3 -I tools/check_bots.py
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
HOOK = ROOT / ".claude/hooks/check_edit.py"
BLOC_COMMUN_MAX = 3500
# Découvertes laissées aux bots (SPEC §3.8) : aucun texte injecté ne doit souffler la solution.
DECOUVERTES = re.compile(r"\b(anneaux?|rings?|celestial|c[ée]leste|goops)\b", re.I)


def corps(texte):
    return texte.split("---", 2)[2].strip()


def champ(texte, nom):
    m = re.search(rf"^{nom}:\s*(.*)$", texte, re.M)
    return m.group(1).strip() if m else ""


def injecte(texte):
    """Texte réellement injecté dans le prompt : corps d'une compétence, Voix + Exemples d'une fiche."""
    c = corps(texte)
    if "## Voix" not in c:
        return c
    return "\n".join(re.findall(r"^## (?:Voix|Exemples)\n(.*?)(?=^## |\Z)", c, re.S | re.M))


def main():
    erreurs = []
    fichiers = sorted(
        list((ROOT / "bots").rglob("*.md"))
        + list((ROOT / ".claude/agents").glob("*.md"))
        + list((ROOT / ".claude/skills").glob("*/SKILL.md"))
    )
    for f in fichiers:
        r = subprocess.run([sys.executable, "-I", str(HOOK)], input=json.dumps({"tool_input": {"file_path": str(f)}}),
                           capture_output=True, text=True)
        if r.returncode != 0:
            erreurs.append((r.stderr or r.stdout).strip())

    for f in sorted((ROOT / "bots").rglob("*.md")):
        m = DECOUVERTES.search(injecte(f.read_text(encoding="utf-8")))
        if m:
            erreurs.append(f"{f.relative_to(ROOT)} : « {m.group(0)} » souffle une découverte laissée aux bots "
                           "(SPEC §3.8)")

    communs = sorted((ROOT / "bots/competences/commun").glob("*.md"))
    bloc = sum(len(corps(f.read_text(encoding="utf-8"))) for f in communs)
    if bloc > BLOC_COMMUN_MAX:
        erreurs.append(f"bloc commun : {bloc} caractères, maximum {BLOC_COMMUN_MAX}")

    outils_doc = (ROOT / "docs/OUTILS.md").read_text(encoding="utf-8")
    fiches = sorted((ROOT / "bots/personas").glob("*.md"))
    for f in fiches:
        t = f.read_text(encoding="utf-8")
        for outil in [o.strip() for o in champ(t, "outils").split(",")]:
            if outil and outil != "communs" and f"| `{outil}` |" not in outils_doc:
                erreurs.append(f"{f.name} : outil « {outil} » absent de docs/OUTILS.md")
        for comp in [c.strip() for c in champ(t, "competences").split(",")]:
            if comp.endswith("/*"):
                ok = (ROOT / "bots/competences" / comp[:-2]).is_dir()
            else:
                ok = (ROOT / "bots/competences" / (comp + ".md")).is_file()
            if comp and not ok:
                erreurs.append(f"{f.name} : compétence « {comp} » introuvable dans bots/competences/")

    modeles = {}
    for f in fiches:
        fiche = f.read_text(encoding="utf-8")
        for service in ("mammouth", "groq"):
            m = (champ(fiche, service) or "").split(" ")[0]
            if m and m in modeles and modeles[m] != f.name:
                erreurs.append(f"{f.name} : modèle de {service} « {m} » déjà pris par {modeles[m]}")
            if m:
                modeles[m] = f.name
        modele = champ(fiche, "ollama")
        if modele in modeles:
            erreurs.append(f"{f.name} : modèle d'Ollama « {modele} » déjà pris par {modeles[modele]} (un modèle "
                           "différent par bot, SPEC §5.4)")
        modeles.setdefault(modele, f.name)

    for e in erreurs:
        print("ÉCHEC", e)
    if erreurs:
        return 1
    print(f"fiches : OK ({len(fiches)} bots, {len(fichiers)} fichiers contrôlés, bloc commun "
          f"{bloc}/{BLOC_COMMUN_MAX})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
