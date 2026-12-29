#!/usr/bin/env python3
"""Relais local vers Mammouth, Groq et AI Horde, pour les essais (tools/server.sh).

Luanti fait partir ses requêtes de l'adresse où il écoute (bind_address) : le serveur de dev écoute sur 127.0.0.1, il ne
peut donc joindre que cette machine. Ce relais écoute là, et transmet à ces services, rien d'autre. Il ne garde
ni n'affiche ni la clé ni les messages. Usage : relais.py --port 11499
"""
import argparse
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# chemin demandé ici -> adresse réelle, délai
VERS = {
    "/mammouth/v1/chat/completions": ("https://api.mammouth.ai/v1/chat/completions", 120),
    "/openai/v1/chat/completions": ("https://api.groq.com/openai/v1/chat/completions", 60),
    "/horde/v1/chat/completions": ("https://oai.aihorde.net/v1/chat/completions", 600),
}


class Relais(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        if self.path not in VERS:
            self.send_error(404)
            return
        adresse, delai = VERS[self.path]
        corps = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        req = urllib.request.Request(adresse, corps, {
            "Authorization": self.headers.get("Authorization") or "", "Content-Type": "application/json",
            "User-Agent": "relais/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=delai) as r:
                code, reponse = r.status, r.read()
        except urllib.error.HTTPError as e:
            code, reponse = e.code, e.read()
        except OSError:
            code, reponse = 502, b"{}"
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(reponse)))
        self.end_headers()
        self.wfile.write(reponse)


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("--port", type=int, default=11499)
    ThreadingHTTPServer(("127.0.0.1", a.parse_args().port), Relais).serve_forever()
