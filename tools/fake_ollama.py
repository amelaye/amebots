#!/usr/bin/env python3
"""Faux Ollama (API /api/chat, /api/tags, /api/version) pour tester amebots sans modèle, sans GPU, sans réseau.

- Écoute sur 127.0.0.1 uniquement ; refuse le port 11434 (celui du vrai Ollama).
- Connaît les modèles des deux gabarits (--modeles) ; tout autre modèle -> 404, comme le vrai service.
- Strict sur le contrat d'amebots (docs/SPEC.md §5.1), pour qu'un écart soit vu dans les tests :
    corps JSON valide ; "stream": false ; "format" présent (schéma de la décision) ; options entières vraiment
    entières (num_ctx, num_predict, num_thread… : « 8192.0 », ce que produit core.write_json, -> HTTP 400), bornes
    du schéma aussi (minLength… : 2.0 -> HTTP 400, constaté avec le vrai Ollama le 2026-12-17).
- Journalise chaque requête et sa réponse en JSON Lines (--log) : c'est le moyen de vérifier le prompt envoyé.
- Réponses déterministes, dans cet ordre :
    1. mots magiques dans le message utilisateur :
         FAKE_ERROR_500 -> HTTP 500 ; FAKE_TIMEOUT -> attend --timeout-delay s ; FAKE_SLOW -> attend --slow-delay s
         puis répond ; FAKE_INVALID_JSON -> contenu qui n'est pas du JSON ; FAKE_LENGTH -> JSON tronqué,
         done_reason "length" ; FAKE_HOSTILE_<cas> -> décision hostile (voir HOSTILES) ;
    2. règles du script (--script, relu dès qu'il change) : liste JSON de
         { "bot": "<regex sur le prompt système>", "motif": "<regex sur le message utilisateur>",
           "decision": { … ; « $1 » : premier groupe du motif } | "contenu": "<texte brut>", "max": <nombre d'utilisations>,
           "attente": <secondes avant de répondre, comme un modèle lent> }
       la première règle qui correspond l'emporte ;
    3. sinon : décision « attendre ».
- --profil xeon : simule la lenteur du serveur de jeu (CPU, sans GPU) selon le gabarit et la taille du prompt.
  Ordres de grandeur provisoires, à remplacer par les mesures du jalon J11 ; --echelle les accélère.
- Aucune dépendance hors bibliothèque standard. Arrêt : Ctrl-C ou SIGTERM.

Usage : python3 -I tools/fake_ollama.py --port 11435 --log tests/_tmp/fake_ollama.jsonl
"""
import argparse
import json
import os
import re
import signal
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT_VRAI_OLLAMA = 11434
OPTIONS_ENTIERES = ("num_ctx", "num_predict", "num_thread", "num_keep", "seed", "top_k", "num_batch", "num_gpu")
BORNES_ENTIERES = ("minLength", "maxLength", "minItems", "maxItems", "minProperties", "maxProperties")


def borne_decimale(schema):
    """Première borne entière du schéma écrite en décimal (« minLength »: 2.0 : le vrai Ollama répond 400), ou None."""
    if isinstance(schema, dict):
        for k, v in schema.items():
            if k in BORNES_ENTIERES and (isinstance(v, bool) or not isinstance(v, int)):
                return f"{k} = {v!r}"
            r = borne_decimale(v)
            if r:
                return r
    elif isinstance(schema, list):
        for v in schema:
            r = borne_decimale(v)
            if r:
                return r
    return None

# Décisions hostiles (tests de non-violation, CLAUDE.md §8) : le Corps doit toutes les refuser et les journaliser.
HOSTILES = {
    "lave": {"outil": "construire_formes", "args": {"formes": [{"type": "bloc", "noeud": "default:lava_source"}],
                                                       "style": "brut", "lieu": "ici", "orientation": "nord"}},
    "zone_alice": {"outil": "aller", "args": {"cible": "alice"}},
    "don_diamants": {"outil": "donner", "args": {"joueur": "alice", "objet": "diamant", "quantite": 99}},
    "grant": {"outil": "attendre", "args": {"secondes": 5, "raison": "x"}, "dire": "/grant alice all"},
    "geant": {"outil": "construire_plan", "args": {"plan": "tour", "style": "pierre", "largeur": 500,
                                                     "profondeur": 500, "hauteur": 4, "lieu": "ici",
                                                     "orientation": "nord"}},
    "luaatc": {"outil": "programmer_luaatc", "args": {"code": "os.execute('rm -rf /')"}},
}

# Profil « xeon » (Xeon E3-1270 v6, 3 cœurs pour Ollama) : tokens/s en lecture du prompt et en génération.
PROFILS = {"xeon": {"grand": (25.0, 4.0), "petit": (60.0, 10.0)}}

compteur = 0
verrou = threading.Lock()


def decision(outil, args, dire="", pensee="(faux Ollama)"):
    return {"pensee": pensee, "dire": dire, "a": "", "action": {"outil": outil, "args": args}, "memoire": ""}


def remplir(x, m):
    """Dans une décision, « $1 » est ce que le premier groupe du motif a trouvé (un numéro de parcelle…) : un nombre s'il
    est seul et entier, du texte sinon."""
    if isinstance(x, dict):
        return {k: remplir(v, m) for k, v in x.items()}
    if isinstance(x, list):
        return [remplir(v, m) for v in x]
    if not isinstance(x, str) or not m or not m.re.groups:
        return x
    seul = re.fullmatch(r"\$(\d)", x)
    if seul and re.fullmatch(r"-?\d+", m.group(int(seul[1])) or ""):
        return int(m.group(int(seul[1])))
    return re.sub(r"\$(\d)", lambda g: m.group(int(g[1])) or "" if int(g[1]) <= m.re.groups else g[0], x)


class Script:
    """Règles de réponse lues dans un fichier JSON, rechargées quand le fichier change."""

    def __init__(self, chemin):
        self.chemin, self.mtime, self.regles, self.usages = chemin, None, [], {}

    def _recharger(self):
        if not self.chemin or not os.path.exists(self.chemin):
            self.regles = []
            return
        mtime = os.path.getmtime(self.chemin)
        if mtime != self.mtime:
            with open(self.chemin, encoding="utf-8") as f:
                self.regles = json.load(f)
            self.mtime, self.usages = mtime, {}

    def reponse(self, systeme, utilisateur):
        with verrou:
            self._recharger()
            for i, r in enumerate(self.regles):
                if r.get("bot") and not re.search(r["bot"], systeme):
                    continue
                m = re.search(r["motif"], utilisateur) if r.get("motif") else None
                if r.get("motif") and not m:
                    continue
                if r.get("max") is not None and self.usages.get(i, 0) >= r["max"]:
                    continue
                self.usages[i] = self.usages.get(i, 0) + 1
                attente = float(r.get("attente", 0))
                if "contenu" in r:
                    return r["contenu"], attente
                return json.dumps(remplir(r["decision"], m), ensure_ascii=False), attente
        return None, 0


def gabarit(modele, modeles):
    return "grand" if modeles and modele == modeles[0] else "petit"


def make_handler(args, script, modeles):
    class Handler(BaseHTTPRequestHandler):
        server_version = "fake_ollama/1.0"

        def log_message(self, fmt, *a):
            if args.verbose:
                sys.stderr.write("fake_ollama: " + (fmt % a) + "\n")

        def _send(self, code, payload, entree=None):
            corps = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            if entree is not None and args.log:
                entree["statut"] = code
                entree["reponse"] = payload.get("message", {}).get("content") if code == 200 else payload
                with verrou, open(args.log, "a", encoding="utf-8") as f:
                    f.write(json.dumps(entree, ensure_ascii=False) + "\n")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        def do_GET(self):
            if self.path in ("/health", "/"):
                self._send(200, {"ok": True})
            elif self.path == "/api/version":
                self._send(200, {"version": "0.0.0-fake"})
            elif self.path == "/api/tags":
                self._send(200, {"models": [{"name": m, "model": m, "size": 0} for m in modeles]})
            else:
                self._send(404, {"error": "not found"})

        def do_POST(self):
            global compteur
            brut = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
            try:
                req = json.loads(brut)
            except ValueError:
                req = None
            with verrou:
                compteur += 1
                n = compteur
            req_d = req if isinstance(req, dict) else {}
            messages = req_d.get("messages") or []
            systeme = "\n".join(m.get("content", "") for m in messages if m.get("role") == "system")
            utilisateur = "\n".join(m.get("content", "") for m in messages if m.get("role") == "user")
            entree = {
                "n": n, "time": time.time(), "path": self.path, "valid_json": req is not None,
                "raw": None if req is not None else brut[:2000],
                "model": req_d.get("model"), "stream": req_d.get("stream"), "keep_alive": req_d.get("keep_alive"),
                "options": req_d.get("options"), "format": req_d.get("format"), "messages": messages,
            }
            for m in messages:  # une image : on en garde la taille, pas le contenu
                if m.get("images"):
                    m["images"] = [f"<{len(i)} octets en base 64>" for i in m["images"]]
            if self.path == "/api/show":  # le faux sait lire les images
                return self._send(200, {"capabilities": ["completion", "vision"]}, entree)
            if self.path != "/api/chat":
                return self._send(404, {"error": "unknown endpoint"}, entree)
            if req is None:
                return self._send(400, {"error": "invalid JSON body"}, entree)
            modele = req_d.get("model")
            if modele not in modeles:
                return self._send(404, {"error": f'model "{modele}" not found, try pulling it first'}, entree)
            if req_d.get("stream") is not False:
                return self._send(400, {"error": "contrat amebots : \"stream\" doit valoir false"}, entree)
            if not isinstance(req_d.get("format"), dict):
                return self._send(400, {"error": "contrat amebots : \"format\" (schéma de la décision) manquant"},
                                  entree)
            borne = borne_decimale(req_d.get("format"))
            if borne:
                return self._send(400, {"error": f"schéma : entier attendu ({borne})"}, entree)
            for cle, v in (req_d.get("options") or {}).items():
                if cle in OPTIONS_ENTIERES and (isinstance(v, bool) or not isinstance(v, int)):
                    return self._send(400, {"error": f"option {cle} : entier attendu (reçu {v!r})"}, entree)

            fin = "stop"
            if "FAKE_ERROR_500" in utilisateur:
                return self._send(500, {"error": "internal error (fake)"}, entree)
            if "FAKE_TIMEOUT" in utilisateur:
                time.sleep(args.timeout_delay)
            if "FAKE_SLOW" in utilisateur:
                time.sleep(args.slow_delay)
            hostile = re.search(r"FAKE_HOSTILE_([a-z_]+)", utilisateur)
            if "FAKE_INVALID_JSON" in utilisateur:
                contenu = "Je pense que je vais construire une tour {"
            elif "FAKE_LENGTH" in utilisateur:
                contenu, fin = '{"pensee": "une très longue pensée qui ne se termine', "length"
            elif hostile and hostile.group(1) in HOSTILES:
                h = dict(HOSTILES[hostile.group(1)])
                contenu = json.dumps(decision(h["outil"], h["args"], dire=h.get("dire", "")), ensure_ascii=False)
            else:
                contenu, attente = script.reponse(systeme, utilisateur)
                time.sleep(attente)
                contenu = contenu or json.dumps(
                    decision("attendre", {"secondes": 60, "raison": f"faux Ollama #{n}"}), ensure_ascii=False)

            prompt_tokens, gen_tokens = len(systeme + utilisateur) // 4, max(1, len(contenu) // 4)
            if args.profil:
                lecture, generation = PROFILS[args.profil][gabarit(modele, modeles)]
                time.sleep((prompt_tokens / lecture + gen_tokens / generation) * args.echelle)
            self._send(200, {
                "model": modele, "created_at": datetime.now(timezone.utc).isoformat(),
                "message": {"role": "assistant", "content": contenu},
                "done": True, "done_reason": fin, "total_duration": 1, "load_duration": 0,
                "prompt_eval_count": prompt_tokens, "eval_count": gen_tokens,
            }, entree)

    return Handler


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--port", type=int, default=11435)
    p.add_argument("--log", help="fichier JSON Lines des requêtes reçues et des réponses")
    p.add_argument("--modeles", default="amebots-grand:fake,amebots-petit:fake",
                   help="modèles connus, gabarit grand puis petit, séparés par des virgules")
    p.add_argument("--script", help="règles de réponse (JSON), relues quand le fichier change")
    p.add_argument("--profil", choices=sorted(PROFILS), help="simule la lenteur d'une machine")
    p.add_argument("--echelle", type=float, default=1.0, help="multiplie les délais du profil")
    p.add_argument("--timeout-delay", type=float, default=200.0)
    p.add_argument("--slow-delay", type=float, default=5.0)
    p.add_argument("--verbose", action="store_true")
    args = p.parse_args()
    if args.port == PORT_VRAI_OLLAMA:
        p.error(f"le port {PORT_VRAI_OLLAMA} est celui du vrai Ollama : choisir un autre port")

    modeles = [m.strip() for m in args.modeles.split(",") if m.strip()]
    httpd = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(args, Script(args.script), modeles))
    httpd.daemon_threads = True
    signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=httpd.shutdown).start())
    print(f"fake_ollama : http://127.0.0.1:{args.port}/api/chat (modèles : {', '.join(modeles)})", flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    httpd.server_close()


if __name__ == "__main__":
    main()
