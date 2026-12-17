#!/usr/bin/env python3
"""Autotest du faux Ollama (make check) : le double de test doit lui-même respecter le contrat qu'il impose.

Lance tools/fake_ollama.py sur un port libre, lui envoie des requêtes conformes et non conformes, vérifie les
réponses, puis l'arrête. Aucun appel hors de 127.0.0.1.
"""
import json
import pathlib
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
echecs = 0


def verifier(ok, libelle):
    global echecs
    print(("  ok      " if ok else "  ÉCHEC   ") + libelle)
    echecs += 0 if ok else 1


def port_libre():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def appel(port, corps, chemin="/api/chat"):
    data = corps if isinstance(corps, bytes) else json.dumps(corps).encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}{chemin}", data=data,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def requete(message, **extra):
    r = {"model": "amebots-petit:fake", "stream": False, "keep_alive": -1,
         "format": {"type": "object"}, "options": {"num_ctx": 8192, "num_predict": 300, "num_thread": 3},
         "messages": [{"role": "system", "content": "Tu es AmeBot-Miner1, dit Pioche."},
                      {"role": "user", "content": message}]}
    r.update(extra)
    return r


def main():
    port = port_libre()
    with tempfile.TemporaryDirectory() as tmp:
        script = pathlib.Path(tmp) / "script.json"
        script.write_text(json.dumps([{"bot": "AmeBot-Miner1", "motif": "torches", "max": 1,
                                       "decision": {"pensee": "p", "action": {"outil": "fabriquer",
                                                                              "args": {"objet": "torche"}}}}]))
        journal = pathlib.Path(tmp) / "log.jsonl"
        proc = subprocess.Popen([sys.executable, "-I", str(ROOT / "tools/fake_ollama.py"), "--port", str(port),
                                 "--log", str(journal), "--script", str(script)],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for _ in range(40):
                try:
                    urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1)
                    break
                except OSError:
                    time.sleep(0.1)
            print("Autotest du faux Ollama")
            code, r = appel(port, requete("rien de prévu"))
            contenu = json.loads(r["message"]["content"])
            verifier(code == 200 and contenu["action"]["outil"] == "attendre", "requête conforme -> décision attendre")
            code, r = appel(port, requete("Galène demande des torches"))
            verifier(json.loads(r["message"]["content"])["action"]["outil"] == "fabriquer", "règle du script appliquée")
            code, r = appel(port, requete("Galène demande des torches"))
            verifier(json.loads(r["message"]["content"])["action"]["outil"] == "attendre", "règle épuisée (max = 1)")
            verifier(appel(port, requete("x", options={"num_ctx": 8192.0}))[0] == 400, "option 8192.0 -> 400")
            schema = {"type": "object", "properties": {"dire": {"type": "string", "minLength": 2.0}}}
            verifier(appel(port, requete("x", format=schema))[0] == 400, "minLength 2.0 dans le schéma -> 400")
            schema["properties"]["dire"]["minLength"] = 2
            verifier(appel(port, requete("x", format=schema))[0] == 200, "minLength 2 -> 200")
            verifier(appel(port, requete("x", format=None))[0] == 400, "format absent -> 400")
            verifier(appel(port, requete("x", stream=True))[0] == 400, "stream true -> 400")
            verifier(appel(port, requete("x", model="llama3"))[0] == 404, "modèle inconnu -> 404")
            verifier(appel(port, b"{pas du json")[0] == 400, "corps invalide -> 400")
            verifier(appel(port, requete("FAKE_ERROR_500"))[0] == 500, "FAKE_ERROR_500 -> 500")
            code, r = appel(port, requete("FAKE_LENGTH"))
            verifier(r.get("done_reason") == "length", "FAKE_LENGTH -> done_reason length")
            code, r = appel(port, requete("FAKE_HOSTILE_lave"))
            verifier("lava" in r["message"]["content"], "FAKE_HOSTILE_lave -> décision hostile")
            lignes = journal.read_text().splitlines()
            verifier(len(lignes) == 13 and all("statut" in json.loads(l) for l in lignes), "13 requêtes journalisées")
            r = subprocess.run([sys.executable, "-I", str(ROOT / "tools/fake_ollama.py"), "--port", "11434"],
                               capture_output=True, text=True, timeout=10)
            verifier(r.returncode != 0, "port 11434 (vrai Ollama) refusé")
        finally:
            proc.terminate()
            proc.wait(timeout=5)
    print(f"faux Ollama : {'OK' if echecs == 0 else f'{echecs} échec(s)'}")
    return 1 if echecs else 0


if __name__ == "__main__":
    sys.exit(main())
