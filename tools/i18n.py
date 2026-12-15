#!/usr/bin/env python3
"""Traductions des messages fixes d'amebots (core.get_translator("amebots") -> S("…")), comme chester.

  python3 -I tools/i18n.py           extrait les S("…") des fichiers Lua du mod (init.lua et ses sous-dossiers, sans
                                     tests/ ni tools/), met à jour locale/template.txt et ajoute les entrées
                                     manquantes (vides) à chaque locale/amebots.<lang>.tr
  python3 -I tools/i18n.py --check   n'écrit rien ; code 1 si le modèle n'est pas à jour, s'il manque une
                                     traduction, ou si une traduction a des paramètres @1…@9 différents

Les concaténations de littéraux (S("a" .. "b")) sont prises en compte. Le texte source est le français.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALE = os.path.join(ROOT, "locale")
EXCLUS = {"tests", "tools", "docs", "scenarios", "bots", "textures", "locale", "dist"}
CALL = re.compile(r'\bS\(\s*((?:"(?:[^"\\]|\\.)*"\s*(?:\.\.\s*)?)+)')
LIT = re.compile(r'"((?:[^"\\]|\\.)*)"')


def fichiers_lua():
    for dossier, sous, noms in os.walk(ROOT):
        rel = os.path.relpath(dossier, ROOT)
        if rel != "." and (rel.split(os.sep)[0] in EXCLUS or rel.split(os.sep)[0].startswith(".")):
            sous[:] = []
            continue
        sous.sort()
        for nom in sorted(noms):
            if nom.endswith(".lua"):
                yield os.path.join(dossier, nom)


def unescape(s):
    return re.sub(r'\\(.)', lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s)


def tr_escape(s):
    return s.replace("=", "@=").replace("\n", "@n")


def extract():
    found = []
    for path in fichiers_lua():
        with open(path, encoding="utf-8") as f:
            src = f.read()
        for m in CALL.finditer(src):
            s = "".join(unescape(x) for x in LIT.findall(m.group(1)))
            if s not in found:
                found.append(s)
    return found


def read_tr(path):
    entries = {}
    if not os.path.exists(path):
        return entries
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            m = re.match(r"^((?:[^=@]|@.)*)=(.*)$", line)
            if m:
                entries[m.group(1)] = m.group(2)
    return entries


def params(s):
    return sorted(set(re.findall(r"@(\d)", s)))


def main():
    check = "--check" in sys.argv
    keys = [tr_escape(s) for s in extract()]
    template = "# textdomain: amebots\n" + "".join(k + "=\n" for k in keys)
    problems = []
    tpath = os.path.join(LOCALE, "template.txt")
    old = open(tpath, encoding="utf-8").read() if os.path.exists(tpath) else ""
    if old != template:
        problems.append("locale/template.txt n'est pas à jour (lancer python3 -I tools/i18n.py)")
        if not check:
            os.makedirs(LOCALE, exist_ok=True)
            with open(tpath, "w", encoding="utf-8") as f:
                f.write(template)
    langues = [n for n in sorted(os.listdir(LOCALE)) if re.match(r"^amebots\.\w+\.tr$", n)] \
        if os.path.isdir(LOCALE) else []
    if not langues and not check:
        langues = ["amebots.en.tr"]
    for name in langues:
        path = os.path.join(LOCALE, name)
        entries = read_tr(path)
        for k in keys:
            if not entries.get(k):
                problems.append(f"{name} : traduction manquante : {k}")
            elif params(k) != params(entries[k]):
                problems.append(f"{name} : paramètres différents : {k}")
        stale = [k for k in entries if k not in keys]
        for k in stale:
            problems.append(f"{name} : entrée obsolète : {k}")
        if not check:
            out = ["# textdomain: amebots"]
            out += [f"{k}={entries.get(k, '')}" for k in keys]
            out += [f"# obsolète : {k}={entries[k]}" for k in stale]
            with open(path, "w", encoding="utf-8") as f:
                f.write("\n".join(out) + "\n")
    print(f"i18n : {len(keys)} message(s)" + (f", {len(problems)} problème(s)" if problems else " — OK"))
    for p in problems[:40]:
        print("  " + p)
    if len(problems) > 40:
        print(f"  … et {len(problems) - 40} autre(s)")
    if check and problems:
        sys.exit(1)


if __name__ == "__main__":
    main()
