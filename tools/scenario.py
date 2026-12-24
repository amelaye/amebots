#!/usr/bin/env python3
"""Scénarios d'AmeBots sur le serveur de dev headless : make scenario S=<nom> (fichier scenarios/<nom>.json).

Le monde de dev est effacé, le serveur démarre avec les seuls bots du scénario, puis les étapes passent par les VRAIS
points d'entrée (chat et commandes, via le mod de dev amebots_dev). Format du scénario :
  { "description": "…", "exigences": "R3, R4",
    "bots": ["Pioche", "Galène"],            invoqués au démarrage (surnoms) ; les autres restent absents
    "reflexion": 3600,                       secondes entre deux réflexions d'un bot inactif (défaut 3600 : calme)
    "base": "12,5,56",                       base des bots, si celle du monde de dev (falaise, lac) ne convient pas
    "causerie": 0,                           secondes entre deux causeries spontanées (défaut 0 : aucune)
    "reverie": 0, "bilan": 0,                secondes entre deux rêveries, deux bilans d'un bot (défaut 0 : aucun)
    "appels_minute": 3,                      plafond d'appels au modèle (défaut du mod : 3) ; faux Ollama seulement
    "stade": 3,                              secondes par stade de culture (défaut 200, comme farming redo)
    "atelier": true, "machines": 12,         mods de métier d'Inge (technic, mesecons…) ; machines par zone au plus
    "blocs": 8,                              blocs par seconde et par bot (une ville : plus, sinon le scénario dure)
    "telesiege": true,                       les mêmes, et ceux de Treuil (chair_lift, power_generators)
    "relief": "doux",                        carte plate à collines douces, sans arbres (mg flat), au lieu de la v7
    "rues": true,                            streets : asphalte, marquages, lampadaires (la ville)
    "rail": true,                            advtrains, les quais et des trains (le Chef)
    "carte": 40,                             rayon de la vue de dessus finale autour de la base (0 : aucune)
    "faux_ollama": [ … ],                    règles du faux Ollama (tools/fake_ollama.py), ignorées avec le vrai
    "calme": false,                          sans la règle par défaut (prise de poste et inactivité : attendre 600 s)
    "etapes": [ … ] }
Étapes :
  {"dit": ["alice", "Pioche, donne-moi du fer"]}   un joueur parle (ou tape « /stop Pioche »)
  {"admin": "consigne Pioche …"}                   l'administratrice « dev » tape /amebots …
  {"pause": 5}                                     laisser vivre le serveur
  {"monde": ["objet\tPioche\tdefault:torch 4"]}   mise en place par le mod de dev (ordres objet, entree, poser, ville : contrôle des parcelles)
  {"photo": {"sujet": "Pioche+Galène", "cadrage": "proche"|"large"}, "nom": "…"}   vue du jeu (avec les photos)
  {"attendre": CONDITION, "delai": 20, "delai_reel": 600, "nom": "…", "mode": "faux"}
  {"verifier": CONDITION, "nom": "…", "mode": "faux"}
Conditions (« depuis » : "etape" = depuis le dernier dit/admin, défaut d'attendre ; "debut" = défaut de verifier) :
  {"chat": {"de": "Pioche", "a": "alice", "motif": "regex", "min": 1, "max": 3, "delai_max": 1}}
      de : message public d'un bot ; a : message privé reçu par ce joueur ; delai_max : secondes depuis le dernier dit
  {"requetes": {"bot": "Pioche" | "*", "min": 0, "max": 0}}    décisions demandées au modèle (journal de décisions)
  {"decision": {"bot": "Pioche", "outil": "regex", "args": "regex", "resultat": "regex", "statut": "CONFIANCE",
                "aucune": true}}                                 aucune : vrai s'il n'y a AUCUNE décision de ce genre
  {"prompt": {"bot": "Pioche", "motif": "regex"}}               dans un prompt envoyé (système + utilisateur)
  {"etat": {"bot": "Pioche", "pause": true}}
  {"langue": {"de": "Galène", "langue": "en"}}                   messages de ce bot dans cette langue (apparente)
  {"longueur": {"max": 240}}                                     aucun message de bot plus long
  {"log": {"motif": "regex"}}                                     ligne du journal du serveur (monde neuf)
  {"calme": {"secondes": 120}}                                    aucun message de bot depuis 120 s
  [CONDITION, CONDITION]                                          l'une ou l'autre
Modes : "toujours" (déterministe : bloquant avec tout Ollama), "faux" (défaut : bloquant avec le faux Ollama,
mesure avec le vrai), "mesure" (jamais bloquant). Mesures ajoutées au rapport : délais de réponse, messages de plus
de 240 caractères, langue apparente, décisions (outil, durée, tokens).

Vues du jeu (AMEBOTS_PHOTOS=1, ou --photos) : un client Luanti « photo » (tools/client.sh) se connecte ; une vue du
bot chaque fois qu'il parle (attente d'un message « de » ce bot réussie), les étapes « photo », puis une vue large de la
base et une vue de chaque bot à la fin ; toutes dans le rapport. Il faut l'autorisation macOS « Enregistrement de
l'écran » pour l'application qui lance la commande.

Variables : AMEBOTS_OLLAMA=fake|real — real SEULEMENT à la demande de l'utilisatrice (CLAUDE.md §3.13), à
AMEBOTS_OLLAMA_URL (par exemple un tunnel qu'elle a ouvert) ; AMEBOTS_MODELES (modèle imposé à un bot, pour un essai
quand celui de sa fiche manque), AMEBOTS_ETIQUETTE (suffixe des rapports, pour comparer deux réglages) et les autres
comme tools/server.sh. Options : --garder
(serveur laissé en marche pour l'inspecter). Rapport : tests/_tmp/scenarios/<nom>-<faux|reel>.md. Code de sortie :
nombre de verdicts bloquants en échec.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import unicodedata
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUN = os.path.join(ROOT, ".run")
WORLD = os.path.join(RUN, "user", "worlds", "dev")
LOG = os.path.join(RUN, "server.log")
INBOX = os.path.join(WORLD, "amebots_inbox.txt")
OUTBOX = os.path.join(WORLD, "amebots_outbox.txt")
JOURNAL = os.path.join(WORLD, "amebots_journal.json")
ETAT = os.path.join(WORLD, "amebots_state.json")
CARTE = os.path.join(WORLD, "amebots_carte.json")
SORTIE = os.path.join(ROOT, "tests", "_tmp", "scenarios")
SERVER = os.path.join(ROOT, "tools", "server.sh")
REEL = os.environ.get("AMEBOTS_OLLAMA", "fake") == "real"
PHOTOS = os.environ.get("AMEBOTS_PHOTOS") == "1" or "--photos" in sys.argv
CLIENT = os.path.join(ROOT, "tools", "client.sh")
# AMEBOTS_ETIQUETTE=qwen : rapports « <nom>-reel-qwen.md » (comparer deux réglages sans écraser le premier)
MODE = ("reel" if REEL else "faux") + ("-" + re.sub(r"[^a-z0-9_]+", "_", os.environ["AMEBOTS_ETIQUETTE"].lower())
                                       if os.environ.get("AMEBOTS_ETIQUETTE") else "")
URL = os.environ.get("AMEBOTS_OLLAMA_URL", "http://127.0.0.1:11434")
MESSAGE_MAX = 240

FR = set("le la les un une des du et est je tu il elle nous vous ils pas ne que qui pour avec dans sur ce ça "
         "mais oui non bien très mon ma mes ton ta tes suis es sommes c'est j'ai moi toi".split())
EN = set("the and is are you he she we they not of to in for with that this it's but yes very my your am i'm "
         "what can will be have here there".split())


def normaliser(s):
    s = unicodedata.normalize("NFD", s or "")
    return "".join(c for c in s if unicodedata.category(c) != "Mn").lower().strip()


def fiches():
    """En-têtes des fiches (bots/personas) : nom, surnom, appels, modele (gabarit), ollama."""
    t, d = [], os.path.join(ROOT, "bots", "personas")
    for fichier in sorted(os.listdir(d)):
        if not fichier.endswith(".md"):
            continue
        with open(os.path.join(d, fichier), encoding="utf-8") as f:
            lignes = f.read().split("\n")
        champs = {}
        for ligne in lignes[1:] if lignes and lignes[0].strip() == "---" else []:
            if ligne.strip() == "---":
                break
            m = re.match(r"^(\w+):\s*(.*)$", ligne)
            if m:
                champs[m.group(1)] = m.group(2).strip()
        if champs.get("nom"):
            t.append(champs)
    return t


FICHES = fiches()


def fiche(qui):
    n = normaliser(qui)
    for f in FICHES:
        noms = [f["nom"], f.get("surnom", "")] + f.get("appels", "").split(",")
        if n in (normaliser(x) for x in noms):
            return f
    sys.exit(f"bot inconnu dans le scénario : {qui}")


def modele(f):
    """Modèle d'un bot comme le mod le choisit : réglage imposé au gabarit (AMEBOTS_MODELE_…), sinon sa fiche."""
    if not REEL:
        return f"amebots-{f.get('modele')}:fake"
    cle = re.sub(r"[^a-z0-9]+", "_", normaliser(f.get("surnom", ""))).strip("_")
    par_bot = dict(x.strip().split("=", 1) for x in os.environ.get("AMEBOTS_MODELES", "").split(",") if "=" in x)
    return (par_bot.get(cle, "").strip() or os.environ.get("AMEBOTS_MODELE_" + f.get("modele", "").upper(), "")
            or f.get("ollama", ""))


def langue(texte):
    mots = re.findall(r"[a-zàâçéèêëîïôûùüÿœ']+", texte.lower())
    fr, en = sum(w in FR for w in mots), sum(w in EN for w in mots)
    return "fr" if fr > en else "en" if en > fr else "?"


def lire_json(chemin):
    try:
        with open(chemin, encoding="utf-8") as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return None


def lire_chat():
    """Boîte de sortie d'amebots_dev : { t, dest, auteur, texte } ; dest « * » public, « <joueur » tapé, sinon privé."""
    try:
        with open(OUTBOX, encoding="utf-8", errors="replace") as f:
            lignes = f.read().split("\n")
    except FileNotFoundError:
        return []
    t = []
    for ligne in lignes:
        p = ligne.split("\t", 2)
        if len(p) < 3 or not p[0].isdigit():
            continue
        ts, dest, texte = int(p[0]), p[1], p[2].replace("\\n", "\n")
        auteur = dest[1:] if dest.startswith("<") else None
        if dest == "*":
            m = re.match(r"^<([^>]+)> (.*)$", texte, re.S)
            if m:
                auteur, texte = m.group(1), m.group(2)
        t.append({"t": ts, "dest": dest, "auteur": auteur, "texte": texte})
    return t


def server(*args, env=None):
    r = subprocess.run([SERVER, *args], env=env, capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr).strip()


def ollama_reel(bots):
    """Le vrai Ollama répond-il, et a-t-il les modèles des bots du scénario ? Sinon : arrêt, avec quoi faire."""
    try:
        with urllib.request.urlopen(URL.rstrip("/") + "/api/tags", timeout=10) as r:
            noms = {m.get("name", "") for m in json.load(r).get("models", [])}
    except Exception as e:  # noqa: BLE001 — tout échec réseau a la même conséquence
        sys.exit(f"vrai Ollama injoignable à {URL} ({e}) : le tunnel est-il ouvert ?")
    manquants = []
    for f in bots:
        m = modele(f)
        if m not in noms and m + ":latest" not in noms:
            manquants.append(m)
    if manquants:
        sys.exit(f"modèle(s) absent(s) d'Ollama à {URL} : {', '.join(manquants)} — sur le serveur : "
                 + " ; ".join("ollama pull " + m for m in manquants))
    return sorted(noms)


def prechauffer(bots):
    """Charge les modèles du scénario avant de commencer (keep_alive -1, comme le mod) : le premier chargement depuis
    le disque, puis la première lecture du prompt, dépassent souvent le délai d'un appel ; ce n'est pas ce qu'on mesure."""
    t = []
    for m in sorted({modele(f) for f in bots}):
        debut = time.time()
        corps = json.dumps({"model": m, "keep_alive": -1}).encode()
        try:
            req = urllib.request.Request(URL.rstrip("/") + "/api/generate", data=corps,
                                         headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=600) as r:
                r.read()
            t.append(f"{m} chargé en {time.time() - debut:.0f} s")
        except Exception as e:  # noqa: BLE001 — rapporté, le scénario continue
            t.append(f"{m} : préchauffage en échec ({e})")
        print("  " + t[-1], flush=True)
    return t


class Execution:
    def __init__(self, nom, sc):
        self.nom, self.sc = nom, sc
        self.bots = [fiche(b) for b in sc.get("bots", [])]
        self.verdicts, self.mesures, self.repere = [], [], None
        self.attente_ratee = False
        self.photos, self.client = [], False  # vues du jeu : (légende, fichier ou None, détail)
        self.t0 = int(time.time())

    # ── lectures ──
    def chat(self):
        return [l for l in lire_chat() if l["t"] >= self.t0]

    def entrees(self, bot, depuis):
        j = lire_json(JOURNAL) or {}
        cles = list(j) if bot == "*" else [fiche(bot)["surnom"]]
        return [e for k in cles for e in (j.get(k) or []) if e.get("t", 0) >= depuis]

    def synchroniser(self):
        """Attend un export du mod de dev postérieur à maintenant (état et journal écrits ensemble toutes les 5 s)."""
        t, fin = int(time.time()), time.time() + 12
        while time.time() < fin:
            e = lire_json(ETAT)
            if e and e.get("t", 0) > t:
                return
            time.sleep(0.25)

    # ── conditions ──
    def depuis(self, c, defaut):
        quand = c.get("depuis", defaut)
        if quand == "etape" and self.repere:
            return self.repere
        return {"index": 0, "t": self.t0}

    def cond(self, c, defaut):
        if isinstance(c, list):
            resultats = [self.cond(x, defaut) for x in c]
            return any(ok for ok, _ in resultats), " | ".join(d for _, d in resultats)
        (genre, p), = c.items()
        rep = self.depuis(p, defaut)
        if genre == "chat":
            return self.cond_chat(p, rep)
        if genre == "requetes":
            n = len(self.entrees(p.get("bot", "*"), rep["t"]))
            ok = n >= p.get("min", 0) and ("max" not in p or n <= p["max"])
            return ok, f"{n} décision(s) demandée(s) au modèle ({p.get('bot', '*')})"
        if genre == "decision":
            trouvees = []
            for e in self.entrees(p["bot"], rep["t"]):
                d = (e.get("decision") or {}).get("action") or {}
                args = json.dumps(d.get("args"), ensure_ascii=False)
                if not d or ("outil" in p and not re.search(p["outil"], d.get("outil", "") or "")) \
                        or ("args" in p and not re.search(p["args"], args)) \
                        or ("resultat" in p and not re.search(p["resultat"], e.get("resultat") or "", re.I)) \
                        or ("statut" in p and e.get("statut") != p["statut"]):
                    continue
                trouvees.append(f"{d.get('outil')} {args} → {e.get('resultat')}")
            if p.get("aucune"):
                return not trouvees, "aucune" if not trouvees else "trouvée : " + trouvees[0]
            return bool(trouvees), trouvees[0] if trouvees else "aucune décision de ce genre"
        if genre == "log":
            try:
                with open(LOG, encoding="utf-8", errors="replace") as f:
                    m = re.search(".*(?:" + p["motif"] + ").*", f.read())
            except FileNotFoundError:
                m = None
            return m is not None, m.group(0).strip()[-160:] if m else "absent du journal du serveur"
        if genre == "calme":
            msgs = self.lignes(rep, "*")
            dernier = max([l["t"] for l in msgs] + [rep["t"]])
            ecoule = time.time() - dernier
            return ecoule >= p["secondes"], f"dernier message de bot il y a {ecoule:.0f} s"
        if genre == "prompt":
            for e in self.entrees(p["bot"], rep["t"]):
                if re.search(p["motif"], (e.get("systeme") or "") + "\n" + (e.get("utilisateur") or "")):
                    return True, f"présent dans la décision n° {e.get('n')}"
            return False, "absent des prompts envoyés"
        if genre in ("langue", "longueur"):
            msgs = self.lignes(rep, fiche(p["de"])["nom"] if "de" in p else "*")
            if genre == "longueur":
                longs = [l["texte"] for l in msgs if len(l["texte"]) > p.get("max", MESSAGE_MAX)]
                return not longs, f"{len(msgs)} message(s) de bot" + (f", trop long : « {longs[0]} »" if longs else "")
            autres = [l["texte"] for l in msgs if langue(l["texte"]) not in (p["langue"], "?")]
            return bool(msgs) and not autres, f"{len(msgs)} message(s)" + (
                f", pas en {p['langue']} : « {autres[0]} »" if autres else "")
        if genre == "etat":
            e = lire_json(ETAT) or {}
            b = next((x for x in e.get("bots", []) if x["nom"] == fiche(p["bot"])["nom"]), {})
            en_pause = bool(b.get("pause")) or not b.get("actif", False)
            return en_pause == p.get("pause", en_pause), f"actif={b.get('actif')} pause={b.get('pause')}"
        sys.exit(f"condition inconnue : {genre}")

    def lignes(self, rep, compte):
        """Messages publics d'un bot (compte), ou de tous les bots (« * »), depuis le repère."""
        bots = {f["nom"] for f in FICHES} if compte == "*" else {compte}
        return [l for l in self.chat()[rep.get("index", 0):] if l["dest"] == "*" and l["auteur"] in bots]

    def cond_chat(self, p, rep):
        if "de" in p:
            candidates = self.lignes(rep, fiche(p["de"])["nom"])
        else:
            candidates = [l for l in self.chat()[rep.get("index", 0):]
                          if ("a" in p and l["dest"] == p["a"]) or ("a" not in p and l["dest"] == "*")]
        trouvees = [l for l in candidates if "motif" not in p or re.search(p["motif"], l["texte"], re.I)]
        n = len(trouvees)
        ok = n >= p.get("min", 1) and ("max" not in p or n <= p["max"])
        detail = f"{n} message(s)" + (f", premier : « {trouvees[0]['texte']} »" if trouvees else "")
        if ok and "delai_max" in p and trouvees and self.repere:
            d = trouvees[0]["t"] - self.repere["t"]
            ok, detail = d <= p["delai_max"], detail + f", {d} s après le message"
        return ok, detail

    # ── vues du jeu ──
    def photo(self, sujet, cadrage, legende):
        if not self.client:
            return
        png = os.path.join(SORTIE, f"{self.nom}-{MODE}-vue{len(self.photos) + 1}.png")
        r = subprocess.run([CLIENT, "photo", sujet, cadrage, png], capture_output=True, text=True)
        ok = r.returncode == 0 and os.path.exists(png)
        self.photos.append((legende, png if ok else None, "" if ok else (r.stdout + r.stderr).strip()[-200:]))
        print(f"  📷 {legende}" + ("" if ok else f" — échec : {self.photos[-1][2]}"), flush=True)

    # ── étapes ──
    def envoyer(self, ligne, joueur):
        avant = len(self.chat())
        with open(INBOX, "a", encoding="utf-8") as f:
            f.write(ligne + "\n")
        fin = time.time() + 5
        while time.time() < fin:  # l'écho du message tapé fixe l'instant de référence
            chat = self.chat()
            for i in range(avant, len(chat)):
                if chat[i]["dest"] == "<" + joueur:
                    self.repere = {"index": i, "t": chat[i]["t"], "texte": chat[i]["texte"]}
                    return
            time.sleep(0.2)
        self.repere = {"index": avant, "t": int(time.time()), "texte": ligne}

    def verdict(self, nom, ok, detail, mode):
        bloquant = mode == "toujours" or (mode == "faux" and not REEL)
        self.verdicts.append({"nom": nom, "ok": ok, "detail": detail, "bloquant": bloquant})
        etiquette = ("OK" if ok else "ÉCHEC") if bloquant else ("mesure OK" if ok else "mesure ÉCHEC")
        print(f"  {etiquette:12} {nom} — {detail}", flush=True)

    def etape(self, e):
        if "dit" in e:
            joueur, texte = e["dit"]
            print(f"  … {joueur} : {texte}", flush=True)
            self.envoyer(f"say\t{joueur}\t{texte}", joueur)
        elif "admin" in e:
            print(f"  … dev : /amebots {e['admin']}", flush=True)
            self.envoyer(f"admin\t{e['admin']}", "dev")
        elif "monde" in e:
            with open(INBOX, "a", encoding="utf-8") as f:
                f.writelines(ordre + "\n" for ordre in e["monde"])
            time.sleep(1.5)  # le mod de dev lit sa boîte toutes les 0,5 s
        elif "pause" in e:
            time.sleep(e["pause"])
        elif "attendre" in e:
            delai = e.get("delai_reel", max(600, e.get("delai", 20) * 20)) if REEL else e.get("delai", 20)
            if not REEL and self.attente_ratee:  # la suite dépendait de cette étape : inutile de l'attendre longtemps
                delai = min(delai, 10)
            debut, fin = time.time(), time.time() + delai
            ok, detail = self.cond(e["attendre"], "etape")
            while not ok and time.time() < fin:
                time.sleep(0.5)
                ok, detail = self.cond(e["attendre"], "etape")
            if not ok:
                detail += f" (délai de {delai} s dépassé)"
                self.attente_ratee = True
            else:
                self.mesures.append(f"{e.get('nom', 'attente')} : {time.time() - debut:.1f} s")
            self.verdict(e.get("nom", "attente"), ok, detail, e.get("mode", "faux"))
            parle = e["attendre"].get("chat", {}).get("de") if isinstance(e["attendre"], dict) else None
            if ok and parle:
                self.photo(fiche(parle)["surnom"], "proche", e.get("nom", parle + " parle"))
        elif "photo" in e:
            self.photo(e["photo"]["sujet"], e["photo"].get("cadrage", "proche"), e.get("nom", e["photo"]["sujet"]))
        elif "verifier" in e:
            self.synchroniser()
            ok, detail = self.cond(e["verifier"], "debut")
            self.verdict(e.get("nom", "vérification"), ok, detail, e.get("mode", "faux"))
        else:
            sys.exit(f"étape inconnue : {e}")

    # ── vue de dessus ──
    def carte(self, png):
        """Demande l'export de la carte au mod de dev, puis la rend en PNG (tools/render_carte.py)."""
        rayon = self.sc.get("carte", 40)
        if not rayon:
            return None
        avant = os.path.getmtime(CARTE) if os.path.exists(CARTE) else 0
        with open(INBOX, "a", encoding="utf-8") as f:
            f.write(f"carte\t{rayon}\n")
        fin = time.time() + 90
        while time.time() < fin and not (os.path.exists(CARTE) and os.path.getmtime(CARTE) > avant):
            time.sleep(0.5)
        if not (os.path.exists(CARTE) and os.path.getmtime(CARTE) > avant):
            print("  ! carte non exportée (tools/server.sh logs)")
            return None
        time.sleep(0.5)  # écriture terminée
        titre = f"{self.nom} ({'vrai' if REEL else 'faux'} ollama)"
        r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools", "render_carte.py"), CARTE, png,
                            "--titre", titre], capture_output=True, text=True)
        if r.returncode != 0:
            print("  ! rendu de la carte en échec : " + r.stderr.strip()[-300:])
            return None
        return png

    # ── rapport ──
    def rapport(self, modeles_reels, prechauffage=(), image=None, postes=()):
        self.synchroniser()
        quand = time.strftime("%Y-%m-%d %H:%M", time.localtime(self.t0))
        r = [f"# Scénario `{self.nom}` — {quand}", "", self.sc.get("description", ""), ""]
        if self.sc.get("exigences"):
            r += [f"Exigences : {self.sc['exigences']}", ""]
        r += [f"Ollama : **{'vrai, ' + URL if REEL else 'faux (tools/fake_ollama.py)'}**"]
        r += [f"- {f['surnom']} : `{modele(f)}`" for f in self.bots]
        if modeles_reels:
            r += [f"- modèles présents sur ce Ollama : {', '.join(modeles_reels)}"]
        r += [f"- préchauffage : {p}" for p in prechauffage]
        r += [f"- prise de poste : {p}" for p in postes]
        r += ["", "## Chat", "```"]
        noms = {f["nom"]: f["surnom"] for f in FICHES}
        bots_msgs = []
        for l in self.chat():
            h = time.strftime("%H:%M:%S", time.localtime(l["t"]))
            if l["dest"].startswith("<"):  # tapé par un joueur : avant ses effets (l'écho public vient après)
                r.append(f"{h} <{l['auteur']}> {l['texte']}")
                continue
            if l["dest"] == "*" and l["auteur"] and l["auteur"] not in noms:
                continue
            if l["dest"] == "*" and l["auteur"]:
                qui = l["auteur"] + (f" ({noms[l['auteur']]})" if l["auteur"] in noms else "")
                r.append(f"{h} <{qui}> {l['texte']}")
                if l["auteur"] in noms:
                    bots_msgs.append(l)
            else:
                r.append(f"{h} → {l['dest']} : {l['texte']}")
        r += ["```", "", "## Décisions"]
        for f in self.bots:
            entrees = sorted(self.entrees(f["surnom"], self.t0), key=lambda e: e.get("n", 0))
            r.append(f"### {f['surnom']} ({len(entrees)})")
            for e in entrees:
                d = (e.get("decision") or {}).get("action") or {}
                duree = e.get("duree") or 0
                r.append(f"- n° {int(e.get('n', 0))}, priorité {int(e.get('priorite', 0))}, {e.get('statut') or '-'}, "
                         f"{duree:.1f} s, prompt {int(e.get('taille_systeme', 0))}+{int(e.get('taille_utilisateur', 0))}"
                         f" car. ({int(e.get('tokens_prompt') or 0)} → {int(e.get('tokens_sortie') or 0)} tokens)")
                r.append(f"  - événement : {(e.get('evenements') or [''])[0]}")
                if d:
                    r.append(f"  - décision : `{d.get('outil')}` {json.dumps(d.get('args'), ensure_ascii=False)}"
                             f" — pensée : {(e.get('decision') or {}).get('pensee', '')}")
                if e.get("parole") and e.get("erreur") and not e.get("decision"):
                    e["parole"] += " (phrase de repli de la fiche : le modèle n'a rien donné)"
                for champ, titre in (("parole", "publié"), ("parole_retenue", "parole retenue"),
                                     ("erreur", "erreur"), ("erreur_reparation", "erreur après réparation"),
                                     ("resultat", "résultat")):
                    if e.get(champ):
                        r.append(f"  - {titre} : {e[champ]}")
        longs = [l for l in bots_msgs if len(l["texte"]) > MESSAGE_MAX]
        langues = {}
        for l in bots_msgs:
            langues[langue(l["texte"])] = langues.get(langue(l["texte"]), 0) + 1
        r += ["", "## Mesures", f"- messages des bots : {len(bots_msgs)} ; plus de {MESSAGE_MAX} caractères : "
              f"{len(longs)} ; langue apparente : {langues or '-'}"]
        # les appels génératifs (champ « sorte » : conception, rêverie, bilan) ne sont pas des décisions
        entrees = [e for f in self.bots for e in self.entrees(f["surnom"], self.t0)]
        toutes = [e for e in entrees if not e.get("sorte")]
        if len(entrees) > len(toutes):
            r.append(f"- appels génératifs : {len(entrees) - len(toutes)} ("
                     + ", ".join(sorted({e["sorte"] for e in entrees if e.get("sorte")})) + ")")
        sans = [e for e in toutes if not e.get("decision")]
        durees = sorted(e.get("duree") or 0 for e in toutes if e.get("decision"))
        r.append(f"- décisions : {len(toutes)} ; sans décision valide (délai, erreur) : {len(sans)} ; durée des appels "
                 f"réussis : {', '.join(f'{d:.0f} s' for d in durees) or '-'}")
        r += [f"- {m}" for m in self.mesures]
        if self.photos:
            r += ["", "## Vues du jeu"]
            for legende, png, err in self.photos:
                r.append(f"- {legende}" + (f"\n\n  ![{legende}]({os.path.basename(png)})" if png else f" — pas de vue : {err}"))
        if image:
            r += ["", "## Vue de dessus", f"![vue de dessus]({os.path.basename(image)})"]
        r += ["", "## Verdicts"]
        for v in self.verdicts:
            etat = ("OK" if v["ok"] else "**ÉCHEC**") if v["bloquant"] else ("mesure OK" if v["ok"] else "mesure ÉCHEC")
            r.append(f"- {etat} — {v['nom']} : {v['detail']}")
        echecs = sum(1 for v in self.verdicts if v["bloquant"] and not v["ok"])
        r += ["", f"**{'RÉUSSI' if echecs == 0 else f'{echecs} ÉCHEC(S) BLOQUANT(S)'}**"]
        return "\n".join(r) + "\n", echecs


def attendre_postes(bots):
    """Chaque bot lâché prend son poste (une décision tout de suite) : on attend qu'elle soit finie avant la première
    étape, pour que les messages du scénario ne fassent pas la queue derrière (premier appel : cache froid, long)."""
    fin = time.time() + (1500 if REEL else 60)
    faits = {}
    while time.time() < fin and len(faits) < len(bots):
        j = lire_json(JOURNAL) or {}
        for f in bots:
            for e in j.get(f["surnom"]) or []:
                if "PRISE DE POSTE" in ((e.get("evenements") or [""])[0]) and (e.get("resultat") or e.get("erreur")):
                    d = (e.get("decision") or {}).get("action") or {}
                    faits[f["surnom"]] = (f"{f['surnom']} : {e.get('duree') or 0:.0f} s, "
                                          + (f"{d.get('outil')} {json.dumps(d.get('args'), ensure_ascii=False)}"
                                             if d else "erreur " + str(e.get("erreur"))) + f" → {e.get('resultat') or ''}")
        time.sleep(1)
    for f in bots:
        print("  prise de poste — " + faits.get(f["surnom"], f"{f['surnom']} : pas finie"), flush=True)
    return [faits.get(f["surnom"], f"{f['surnom']} : pas finie") for f in bots]


def attendre_pret(bots):
    """Bots présents avec un corps, monde de test créé, Ollama vérifié (prêt, ou modèle absent)."""
    fin = time.time() + 180
    comptes = {f["nom"] for f in bots}
    while time.time() < fin:
        e = lire_json(ETAT) or {}
        presents = {b["nom"] for b in e.get("bots", []) if b.get("present") and b.get("corps")}
        try:
            with open(LOG, encoding="utf-8", errors="replace") as f:
                log = f.read()
        except FileNotFoundError:
            log = ""
        if comptes <= presents and "monde de test créé" in log \
                and re.search(r"\[amebots\] (Ollama prêt|modèle\(s\) absent|Ollama injoignable)", log):
            for ligne in re.findall(r".*\[amebots\] (?:modèle\(s\) absent|Ollama injoignable).*", log):
                print("  ! " + ligne.strip())
            return
        time.sleep(0.5)
    sys.exit("serveur pas prêt après 180 s (tools/server.sh logs)")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        sys.exit("usage : tools/scenario.py <nom> [--garder]   (scénarios : "
                 + ", ".join(sorted(f[:-5] for f in os.listdir(os.path.join(ROOT, "scenarios")) if f.endswith(".json")))
                 + ")")
    nom = os.path.basename(args[0]).removesuffix(".json")
    sc = lire_json(os.path.join(ROOT, "scenarios", nom + ".json"))
    if sc is None:
        sys.exit(f"scenarios/{nom}.json absent ou invalide")
    ex = Execution(nom, sc)
    print(f"scénario {nom} — Ollama {'VRAI (' + URL + ')' if REEL else 'faux'} — bots : "
          + ", ".join(f"{f['surnom']} ({modele(f)})" for f in ex.bots), flush=True)
    modeles_reels = ollama_reel(ex.bots) if REEL else None
    chauffe = prechauffer(ex.bots) if REEL else []

    os.makedirs(SORTIE, exist_ok=True)
    env = dict(os.environ, AMEBOTS_INVOQUES=",".join(f["nom"] for f in ex.bots) or "aucun",
               AMEBOTS_REFLEXION=str(sc.get("reflexion", 3600)), AMEBOTS_CAUSERIE=str(sc.get("causerie", 0)),
               AMEBOTS_STADE=str(sc.get("stade", 200)), AMEBOTS_REVERIE=str(sc.get("reverie", 0)),
               AMEBOTS_BILAN=str(sc.get("bilan", 0)), AMEBOTS_ATELIER="1" if sc.get("atelier") else "0",
               AMEBOTS_MACHINES=str(sc.get("machines", 12)), AMEBOTS_BLOCS=str(sc.get("blocs", 8)))
    if sc.get("techage"):  # techage en plus, avec « atelier » (J9c)
        env["AMEBOTS_TECHAGE"] = "1"
    if sc.get("telesiege"):  # chair_lift et power_generators, avec les mods d'Inge (J9b)
        env["AMEBOTS_TELESIEGE"] = "1"
    if sc.get("relief") == "doux":
        env["AMEBOTS_CARTE"] = "flat"
    if sc.get("rues"):  # le mod streets (J10b)
        env["AMEBOTS_RUES"] = "1"
    if sc.get("rail"):  # advtrains et ses trains (J10)
        env["AMEBOTS_RAIL"] = "1"
    if not REEL:
        env["AMEBOTS_APPELS_MINUTE"] = str(sc.get("appels_minute", 3))
        if re.fullmatch(r"-?\d+,-?\d+,-?\d+", sc.get("base", "")):
            env["AMEBOTS_BASE"] = sc["base"]
        # le lag du démarrage (génération de la carte) met des minutes à s'effacer de la mesure du moteur : la soupape
        # de charge couperait le modèle pendant tout le scénario ; elle garde sa valeur avec le vrai Ollama
        env.setdefault("AMEBOTS_LAG_MAX", "5")
        regles = os.path.join(SORTIE, nom + ".faux_ollama.json")
        with open(regles, "w", encoding="utf-8") as f:
            json.dump(sc.get("faux_ollama", []), f, ensure_ascii=False, indent=1)
        env["AMEBOTS_OLLAMA_SCRIPT"] = regles
        # avant les règles du scénario : prise de poste et réflexions d'inactivité répondent « attendre 600 s »,
        # sauf si le scénario les joue lui-même (« calme »: false, ex. decouverte : l'initiative est le sujet)
        calme = {"pensee": "(scénario)", "dire": "", "a": "", "memoire": "",
                 "action": {"outil": "attendre", "args": {"secondes": 600, "raison": "scénario"}}}
        defaut = [{"motif": "# Événement\\n(PRISE DE POSTE|Rien de prévu)", "decision": calme}] \
            if sc.get("calme", True) else []
        with open(regles, "w", encoding="utf-8") as f:
            # premier événement seulement : une prise de poste fusionnée derrière un message humain ne l'emporte pas
            json.dump(defaut + sc.get("faux_ollama", []), f, ensure_ascii=False, indent=1)
    server("reset")
    code, sortie = server("start", env=env)
    if code != 0:
        sys.exit("démarrage impossible :\n" + sortie)
    try:
        attendre_pret(ex.bots)
        postes = attendre_postes(ex.bots)
        if PHOTOS:
            r = subprocess.run([CLIENT, "start"], capture_output=True, text=True)
            ex.client = r.returncode == 0
            print("  client du jeu : " + (r.stdout + r.stderr).strip()[-300:], flush=True)
        ex.t0 = int(time.time())
        for e in sc.get("etapes", []):
            ex.etape(e)
        ex.photo("base", "large", "fin du scénario : vue d'ensemble")
        for f in ex.bots:
            ex.photo(f["surnom"], "proche", f"fin du scénario : {f['surnom']}")
        image = ex.carte(os.path.join(SORTIE, f"{nom}-{MODE}.png"))
        texte, echecs = ex.rapport(modeles_reels, chauffe, image, postes)
    finally:
        if ex.client:
            subprocess.run([CLIENT, "stop"], capture_output=True)
        if "--garder" not in sys.argv:
            server("stop")
    if os.path.exists(LOG):  # le scénario suivant l'efface
        shutil.copyfile(LOG, os.path.join(SORTIE, f"{nom}-{MODE}.log"))
    chemin = os.path.join(SORTIE, f"{nom}-{MODE}.md")
    with open(chemin, "w", encoding="utf-8") as f:
        f.write(texte)
    print(texte)
    print(f"rapport : {chemin}")
    if image:
        print(f"vue de dessus : {image}")
    sys.exit(min(echecs, 99))


if __name__ == "__main__":
    main()
