#!/usr/bin/env python3
"""Hook PostToolUse (Edit|Write) d'amebots : contrôle rapide et non destructif du fichier modifié.

Adapté de ../chester/.claude/hooks/check_edit.py.
- .lua  : compilation LuaJIT (`luajit -bl`, syntaxe seulement) ; luacheck en plus s'il est installé (erreurs seulement).
- .py   : compilation Python (py_compile).
- .json : JSON valide.
- .sh   : `sh -n` (syntaxe).
- bots/personas/*.md     : en-tête complet (modele, ollama, generosite valides), nom = nom du fichier, sections ## Voix,
                           ## Exemples, ## Occupé et ## Occupé (en) (>= 3 phrases fixes chacune), texte injecté
                           (Voix + Exemples) <= 1400 caractères (skill personas-prompts).
- bots/competences/**.md : en-tête complet, corps <= 1600 caractères, aucun identifiant mod:objet dans le corps.
- .claude/agents/*.md, .claude/skills/*/SKILL.md : frontmatter avec name et description.
- Écriture dans .deps/ ou .run/ signalée (dépendances tierces et serveur de dev : jamais modifiés à la main).
Code de sortie 2 = message renvoyé à Claude (le fichier est déjà écrit : il doit le corriger). Ne modifie rien.
"""
import json
import os
import re
import shutil
import subprocess
import sys

PERSONA_FIELDS = ("nom", "surnom", "genre", "metier", "privileges", "deplacement", "outils", "competences",
                  "modele", "ollama", "generosite", "couleur", "repli", "repli_en")
MODELES = ("grand", "petit")  # gabarits de modèle Ollama (docs/SPEC.md §5.4)
# Modèle d'Ollama propre au bot, avec son étiquette (fiches.lua, modele_valide).
OLLAMA = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]*:[A-Za-z0-9][A-Za-z0-9._-]*$")
GENEROSITES = ("aucune", "rare", "moderee", "genereuse")  # dons aux joueurs (docs/SPEC.md §10.6)
COMPETENCE_FIELDS = ("titre", "pour", "quand", "mots", "source")
MAX_PERSONA = 1400
MAX_COMPETENCE = 1600
ITEM_ID = re.compile(r"(?<![\w/.])[a-z_][a-z0-9_]*:[a-z_][a-z0-9_]*\b")


def fail(msg):
    print(msg, file=sys.stderr)
    sys.exit(2)


def front(path, rel):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    m = re.match(r"^---\n(.*?)\n---\n(.*)$", text, re.S)
    if not m:
        fail(f"{rel} : le fichier doit commencer par un en-tête '---' … '---'.")
    return m.group(1), m.group(2)


def require(head, fields, rel):
    for field in fields:
        if not re.search(rf"^{field}:\s*\S", head, re.M):
            fail(f"{rel} : champ « {field} » manquant ou vide dans l'en-tête.")


def section(body, title):
    m = re.search(rf"^## {re.escape(title)}\s*\n(.*?)(?=^## |\Z)", body, re.S | re.M)
    return m.group(1).strip() if m else None


def phrases_fixes(rel, body, title):
    text = section(body, title)
    if text is None:
        fail(f"{rel} : section « ## {title} » obligatoire (skill personas-prompts).")
    phrases = [ln for ln in text.splitlines() if ln.startswith("- ")]
    if len(phrases) < 3 or any(len(p) > 2 + 200 for p in phrases):
        fail(f"{rel} : « ## {title} » : au moins 3 phrases « - … » de 200 caractères au plus (réponse fixe aux joueurs).")


try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
path = (data.get("tool_input") or {}).get("file_path") or ""
if not path or not os.path.isfile(path):
    sys.exit(0)
root = os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
rel = os.path.relpath(os.path.realpath(path), os.path.realpath(root))

for protected in (".deps", ".run"):
    if rel == protected or rel.startswith(protected + os.sep):
        fail(f"{rel} : {protected}/ n'est jamais modifié à la main (CLAUDE.md, règles de sécurité). Annule cette "
             f"modification ; .deps/ se prépare avec tools/fetch_deps.sh, .run/ avec tools/server.sh.")

if path.endswith(".lua"):
    luajit = shutil.which("luajit")
    if luajit:
        r = subprocess.run([luajit, "-bl", path, os.devnull], capture_output=True, text=True)
        if r.returncode != 0:
            fail(f"Erreur de syntaxe Lua dans {rel} :\n{(r.stderr or r.stdout).strip()}")
    luacheck = shutil.which("luacheck")
    if luacheck:
        r = subprocess.run([luacheck, "--no-color", "-q", path], capture_output=True, text=True, cwd=root)
        if r.returncode not in (0, 1):  # 1 = avertissements seulement
            fail(f"luacheck signale des erreurs dans {rel} :\n{r.stdout.strip()}")
elif path.endswith(".py"):
    r = subprocess.run([sys.executable, "-m", "py_compile", path], capture_output=True, text=True)
    if r.returncode != 0:
        fail(f"Erreur de syntaxe Python dans {rel} :\n{r.stderr.strip()}")
elif path.endswith(".json"):
    try:
        with open(path, encoding="utf-8") as f:
            json.load(f)
    except Exception as e:
        fail(f"JSON invalide dans {rel} : {e}")
elif path.endswith(".sh"):
    r = subprocess.run(["sh", "-n", path], capture_output=True, text=True)
    if r.returncode != 0:
        fail(f"Erreur de syntaxe shell dans {rel} :\n{r.stderr.strip()}")
elif re.match(r"bots/personas/[^/]+\.md$", rel.replace(os.sep, "/")):
    head, body = front(path, rel)
    require(head, PERSONA_FIELDS, rel)
    nom = re.search(r"^nom:\s*(\S+)", head, re.M).group(1)
    if nom != os.path.splitext(os.path.basename(path))[0]:
        fail(f"{rel} : « nom: {nom} » doit être identique au nom du fichier.")
    modele = re.search(r"^modele:\s*(\S+)", head, re.M).group(1)
    if modele not in MODELES:
        fail(f"{rel} : « modele: {modele} » doit valoir {' ou '.join(MODELES)} (gabarit Ollama, SPEC §5.4).")
    ollama = re.search(r"^ollama:\s*(\S+)", head, re.M).group(1)
    if len(ollama) > 100 or not OLLAMA.match(ollama):
        fail(f"{rel} : « ollama: {ollama} » : modèle d'Ollama avec son étiquette attendu (ex. gemma3:4b, SPEC §5.4).")
    generosite = re.search(r"^generosite:\s*(\S+)", head, re.M).group(1)
    if generosite not in GENEROSITES:
        fail(f"{rel} : « generosite: {generosite} » doit valoir {', '.join(GENEROSITES)} (dons, SPEC §10.6).")
    outils = re.search(r"^outils:\s*(.*)$", head, re.M).group(1)
    if generosite == "aucune" and re.search(r"\bdonner\b", outils):
        fail(f"{rel} : « generosite: aucune » mais l'outil donner figure dans « outils: ».")
    voix, exemples = section(body, "Voix"), section(body, "Exemples")
    if voix is None or exemples is None:
        fail(f"{rel} : sections « ## Voix » et « ## Exemples » obligatoires (skill personas-prompts).")
    phrases_fixes(rel, body, "Occupé")
    phrases_fixes(rel, body, "Occupé (en)")
    size = len(voix) + len(exemples)
    if size > MAX_PERSONA:
        fail(f"{rel} : Voix + Exemples = {size} caractères, maximum {MAX_PERSONA} (texte injecté dans chaque prompt).")
    if ITEM_ID.search(voix + "\n" + exemples):
        fail(f"{rel} : identifiant « mod:objet » dans un texte injecté ({ITEM_ID.search(voix + exemples).group(0)}).")
elif re.match(r"bots/competences/.+\.md$", rel.replace(os.sep, "/")):
    head, body = front(path, rel)
    require(head, COMPETENCE_FIELDS, rel)
    size = len(body.strip())
    if size > MAX_COMPETENCE:
        fail(f"{rel} : corps de {size} caractères, maximum {MAX_COMPETENCE} (fragment injecté dans le prompt).")
    m = ITEM_ID.search(body)
    if m:
        fail(f"{rel} : identifiant « {m.group(0)} » dans le corps : noms en clair seulement (ids dans l'en-tête).")
elif re.search(r"\.claude/(agents/[^/]+\.md|skills/[^/]+/SKILL\.md)$", path):
    head, _ = front(path, rel)
    require(head, ("name", "description"), rel)
sys.exit(0)
