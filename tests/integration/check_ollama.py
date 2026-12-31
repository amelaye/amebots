#!/usr/bin/env python3
"""Contrôles d'intégration côté faux Ollama (jalon J4) : contrat de la requête, blocs du prompt, réparation, outils
proposés, aucune allusion à l'anneau de vol (Treuil le découvre seul), rien du modèle dans le journal du serveur.

Usage : check_ollama.py <fake_ollama.jsonl> <server.log> ; code de sortie 1 si un contrôle échoue.
"""
import json
import re
import sys

echecs = 0


def check(ok, label):
    global echecs
    print(("  OK " if ok else "  ÉCHEC ") + label)
    echecs += 0 if ok else 1


def main():
    try:
        with open(sys.argv[1], encoding="utf-8") as f:
            reqs = [json.loads(ligne) for ligne in f]
    except FileNotFoundError:
        reqs = []
    with open(sys.argv[2], encoding="utf-8", errors="replace") as f:
        journal = f.read()
    chat = [r for r in reqs if r.get("path") == "/api/chat"]
    # décisions (schéma avec « action ») et appels génératifs (conception : schéma du programme architectural)
    decisions = [r for r in chat if "action" in ((r.get("format") or {}).get("properties") or {})]
    generatifs = [r for r in chat if r not in decisions]
    check(len(chat) >= 15, f"faux Ollama : {len(chat)} requêtes /api/chat reçues")
    check(all(r.get("statut") in (200, 500) for r in chat), "aucune requête refusée pour rupture du contrat (400, 404)")
    check(all(r["stream"] is False and r["keep_alive"] == -1 and isinstance(r["format"], dict) for r in chat),
          "stream false, keep_alive -1, schéma de décision")
    check(all(type((r.get("options") or {}).get(k)) is int
              for r in chat for k in ("num_ctx", "num_predict", "num_thread")),
          "options entières écrites en entiers")
    check(all(r["model"] in ("amebots-grand:fake", "amebots-petit:fake", "amebots-treuil:fake") for r in chat),
          "modèles des gabarits et modèle propre à Treuil")
    def systeme(r):
        return "".join(m["content"] for m in r["messages"] if m["role"] == "system")
    treuil = [r for r in chat if r["model"] == "amebots-treuil:fake"]
    check(len(treuil) > 0 and all("Tu es Treuil (AmeBot-Inge2)" in systeme(r) for r in treuil)
          and not any("Tu es Treuil" in systeme(r) for r in chat if r["model"] != "amebots-treuil:fake"),
          f"modèle propre à Treuil : ses {len(treuil)} requête(s), et seulement les siennes")
    sysm = [m["content"] for r in chat for m in r["messages"] if m["role"] == "system"]
    usrm = [m["content"] for r in chat for m in r["messages"] if m["role"] == "user"]
    sysd = [m["content"] for r in decisions for m in r["messages"] if m["role"] == "system"]
    usrd = [m["content"] for r in decisions for m in r["messages"] if m["role"] == "user"]
    check(all(s.startswith("# Règles communes") and "\n# Toi\n" in s and "\n# Tes outils" in s for s in sysd),
          "prompt système : règles communes, personnage, outils")
    check(all("# État" in u and "# Événement" in u for u in usrd), "message utilisateur : état, événement")
    taille = max((len(s) for s in sysd), default=0)
    check(0 < taille < 12000, f"prompt système le plus long : {taille} caractères (< 12000)")
    check(any("ERREUR dans ta réponse précédente" in u for u in usrd), "réparation envoyée après une décision invalide")
    # J6 : conception générative — prompt dédié, catalogue de matériaux réels, schéma du programme, réponse longue
    check(any("On te demande d'en\nCONCEVOIR un" in systeme(r) and "# Catalogue" in systeme(r)
              and "volumes" in r["format"].get("properties", {})
              and (r.get("options") or {}).get("num_predict") == 1500 for r in generatifs),
          f"appel de conception : prompt, catalogue, schéma du programme, réponse longue ({len(generatifs)} appel(s))")
    # J8 : rêverie (projets, lieux connus en liste fermée) et bilan (une leçon)
    def champs(r):
        return r["format"].get("properties", {})
    check(any("projets" in champs(r) and champs(r)["projets"]["items"]["properties"]["lieu"]["anyOf"][0]["enum"]
              for r in generatifs) and any("lecon" in champs(r) for r in generatifs),
          "appels de rêverie et de bilan : schémas acceptés")
    # J5 : une variante par outil (anyOf), arguments typés, lieux du bot en liste fermée
    enums = {tuple(v["properties"]["outil"]["enum"][0] for v in r["format"]["properties"]["action"]["anyOf"])
             for r in decisions}
    communs = ("attendre", "aller", "rentrer", "inventaire", "jeter", "coffre", "observer", "regarder", "ouvrir_zone", "fermer_zone", "equiper", "utiliser",
               "noter_consigne", "demander_validation",
               "parcourir_objets", "chercher_recette", "chercher_savoir", "fabriquer", "cuire",  # J6b : savoir et objets ; J7 : fonte
               "commander", "repondre_commande", "livrer", "voir_commandes", "partager", "envie", "projet",
               "abattre",  # J8 : collaboration
               "faire_lit")  # SPEC §4.7 : personne n'a encore de lit dans cette partie
    archi = ("etudier_terrain", "se_fournir", "terrasser", "construire_plan", "construire_formes", "inspecter_chantier",
             "reprendre_chantier",
             "concevoir_batiment", "construire_conception", "creer_style", "retenir_avis", "batir_enceinte", "voyager",
             "se_promener", "donner_le_ton", "tour_de_chantier", "diriger", "concevoir_ville")  # J10a, J10b
    mine = ("descendre", "creuser_galerie", "prospecter", "extraire_filon", "eclairer", "securiser", "remonter",
            "assembler_digtron", "forer_digtron", "ranger_digtron")  # J7
    ferme = ("cueillir", "amenager_champ", "semer", "recolter", "soigner", "inspecter_ferme", "construire_enclos",
             "apprivoiser", "conduire", "nourrir_betes", "recolter_betes")  # J7b
    dons = ("donner",)  # J8 : selon la fiche, jamais Archi
    n = len(communs)
    enums.discard(("attendre",))  # causerie (SPEC §6.7) : parole seule, une seule action permise
    check(all(t[:n] == communs and set(t[n:]) <= set(archi + mine + ferme + dons) for t in enums) and communs + archi in enums,
          f"outils proposés : les communs, ceux de construction (Archi, J6) de mine (J7) et de ferme (J7b) : {sorted(enums)}")
    causeries = [r for r in decisions if "CAUSERIE : " in "".join(m["content"] for m in r["messages"])]
    check(causeries and all([v["properties"]["outil"]["enum"] for v in r["format"]["properties"]["action"]["anyOf"]]
                            == [["attendre"]] for r in causeries),
          f"causerie : {len(causeries)} requête(s), aucune autre action qu'attendre")
    check(all("emotion" in r["format"]["required"] and r["format"]["properties"]["emotion"]["enum"][0] == "neutre"
              for r in decisions) and any("# Ton humeur\nTu es " in u for u in usrd),
          "émotion montrée : liste fermée dans chaque schéma ; humeur dans le prompt")
    def lieux(r):
        for v in r["format"]["properties"]["action"]["anyOf"]:
            if v["properties"]["outil"]["enum"] == ["aller"]:
                return v["properties"]["args"]["properties"]["cible"]["anyOf"][0]["enum"]
        return []
    check(all(lieux(r)[:2] == ["base", "ici"] for r in decisions if r not in causeries),
          "lieux imposés au modèle : liste fermée (base, ici, …)")
    postes = sorted({m.group(1) for r in chat if "PRISE DE POSTE" in "".join(
        x["content"] for x in r["messages"] if x["role"] == "user") for m in [re.search(r"Tu es (.+?) \(", systeme(r))] if m})
    premier = "".join(x["content"] for x in chat[0]["messages"] if x["role"] == "user") if chat else ""
    check("# Événement\nPRISE DE POSTE" in premier and postes,
          f"prise de poste dès l'invocation (réflexion d'inactivité à 3600 s) : première requête ; "
          f"{len(postes)} bot(s) avant leurs pauses de test ({', '.join(postes)})")
    check(not any(re.search(r"\banneaux?\b|\bring\b|goops|c[ée]leste", x, re.I) for x in sysm + usrm),
          "aucune allusion à l'anneau de vol")
    check(not any(x in u for u in usrm for x in ("donne-moi du fer", "where is the iron", "chez alice")),
          "le texte d'un joueur ordinaire n'est jamais envoyé au modèle")
    check(any("[CONFIANCE] itest_confiance te parle" in u for u in usrm), "message du joueur de confiance transmis")
    check(any("# Consignes de la Reine" in u and "ITEST_CONSIGNE" in u for u in usrm),
          "consigne de l'administratrice dans le prompt")
    check("ITEST souvenir" not in journal and "je regarde autour" not in journal,
          "rien du modèle dans le journal du serveur")
    sys.exit(1 if echecs else 0)


if __name__ == "__main__":
    main()
