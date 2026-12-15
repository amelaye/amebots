#!/usr/bin/env python3
"""Affiche les dernières requêtes reçues par le faux Ollama (journal JSON Lines de tools/fake_ollama.py).

Usage : python3 -I tools/ollama_log.py <journal.jsonl> [N] [--full]
  N       nombre de requêtes à afficher (défaut 3)
  --full  prompt système complet (sinon : sa taille et ses 600 derniers caractères)
"""
import json
import sys


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    full = "--full" in sys.argv
    if not args:
        print(__doc__)
        return 2
    path = args[0]
    n = int(args[1]) if len(args) > 1 else 3
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except FileNotFoundError:
        print(f"aucun journal : {path}")
        return 1
    if not lines:
        print("aucune requête reçue")
        return 0
    for line in lines[-n:]:
        e = json.loads(line)
        msgs = e.get("messages") or []
        system = "\n".join(m.get("content", "") for m in msgs if m.get("role") == "system")
        user = "\n".join(m.get("content", "") for m in msgs if m.get("role") == "user")
        print(f"=== requête #{e['n']}  statut={e.get('statut')}  modèle={e.get('model')}  "
              f"options={json.dumps(e.get('options'), ensure_ascii=False)}  format={'oui' if e.get('format') else 'NON'}")
        print(f"--- prompt système : {len(system)} caractères (~{len(system) // 4} tokens)")
        print(system if full else system[-600:])
        print(f"--- message : {user}")
        print(f"--- réponse : {e.get('reponse')}")
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
