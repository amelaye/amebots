#!/usr/bin/env python3
"""Journal de décisions d'un bot sur le serveur de dev (tools/server.sh journal <bot> [N] [--full]).

Lit <monde>/amebots_journal.json, exporté toutes les 5 s par le mod de dev amebots_dev (20 dernières décisions par
bot) ; le journal complet vit dans le stockage du mod amebots. Par décision : déclencheur, priorité, modèle, tailles du
prompt, durée, décision validée (ou erreur), résultat ; --full ajoute les prompts et les sorties brutes.
"""
import json
import sys
import time
import unicodedata


def normaliser(s):
    s = unicodedata.normalize("NFD", s or "")
    return "".join(c for c in s if unicodedata.category(c) != "Mn").lower().strip()


def ent(v):
    """Le moteur écrit les nombres en flottants (8192.0) : affichage entier."""
    return int(v) if isinstance(v, float) and v.is_integer() else v


def nombres(x):
    if isinstance(x, dict):
        return {k: nombres(v) for k, v in x.items()}
    return ent(x)


def main():
    args = [a for a in sys.argv[1:] if a != "--full"]
    full = "--full" in sys.argv
    if len(args) < 2:
        sys.exit("usage : journal.py <amebots_journal.json> <bot> [N] [--full]")
    chemin, bot = args[0], normaliser(args[1])
    n = int(args[2]) if len(args) > 2 else 5
    try:
        with open(chemin, encoding="utf-8") as f:
            journal = json.load(f)
    except FileNotFoundError:
        sys.exit("journal absent : démarrer le serveur (make server-start) et attendre une décision")
    cle = next((k for k in journal if normaliser(k) == bot
                or any(normaliser(e.get("bot", "")) == bot for e in journal[k] or [])), None)
    if cle is None:
        sys.exit("bot inconnu : " + args[1] + " (connus : " + ", ".join(sorted(journal)) + ")")
    entrees = journal[cle] or []
    if not entrees:
        print(f"{cle} : aucune décision")
        return
    for e in reversed(entrees[:n]):
        quand = time.strftime("%H:%M:%S", time.localtime(e.get("t", 0)))
        print(f"── {cle} #{ent(e.get('n'))} {quand} priorité {ent(e.get('priorite'))} modèle {e.get('modele')} "
              f"prompt {ent(e.get('taille_systeme'))}+{ent(e.get('taille_utilisateur'))} car. "
              f"({ent(e.get('tokens_prompt'))} tokens) durée {e.get('duree') or 0:.1f} s")
        for i, ev in enumerate(e.get("evenements") or []):
            print(("   événement : " if i == 0 else "   (avant)   : ") + ev)
        if full:
            print("   ── système ──\n" + (e.get("systeme") or ""))
            print("   ── utilisateur ──\n" + (e.get("utilisateur") or ""))
            for champ in ("sortie", "sortie_reparee"):
                if e.get(champ):
                    print(f"   ── {champ} ──\n{e[champ]}")
        for champ in ("erreur", "erreur_reparation"):
            if e.get(champ):
                print(f"   {champ} : {e[champ]}")
        d = e.get("decision")
        if d:
            args = json.dumps(nombres(d["action"].get("args") or {}), ensure_ascii=False)
            print(f"   décision : {d['action']['outil']} {args} — pensée : {d.get('pensee', '')}")
            if d.get("dire"):
                print(f"   voulait dire : {d['dire']}")
            if d.get("memoire"):
                print(f"   retient : {d['memoire']}")
        if e.get("parole"):
            print(f"   publié : {e['parole']}" + (" (filtre « jamais humain »)" if e.get("filtre") else ""))
        if e.get("parole_retenue"):
            print(f"   parole retenue : {e['parole_retenue']}")
        if e.get("resultat"):
            print(f"   résultat : {e['resultat']}")


if __name__ == "__main__":
    main()
