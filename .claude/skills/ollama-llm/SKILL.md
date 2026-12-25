---
name: ollama-llm
description: Contrat de l'appel à Ollama dans amebots — requête /api/chat avec sortie structurée (schéma de décision), options, file à priorités et fusion par bot, budgets, erreurs et mode dégradé, cache de préfixe, choix et mesure du modèle, faux Ollama pour les tests. À utiliser pour écrire ou modifier le client Ollama, la file, le schéma de décision, ou pour évaluer un modèle.
---

# Appel à Ollama

Référence : `docs/SPEC.md` §4–5 et `docs/OUTILS.md` §1–2. Ce skill dit **comment** les mettre en œuvre.

## Requête
`POST {amebots_ollama_url}/api/chat`, `stream: false`, en-tête `Content-Type: application/json`.
```json
{ "model": "<modèle du bot (sa fiche)>", "stream": false, "keep_alive": -1,
  "format": { "type": "object", "required": ["pensee", "action"], "properties": { "…": "…" } },
  "options": { "temperature": 0.6, "num_ctx": 8192, "num_predict": 300, "num_thread": 3 },
  "messages": [ { "role": "system", "content": "…" }, { "role": "user", "content": "…" } ] }
```
- **Entiers écrits à la main** : `core.write_json` écrit tout nombre Lua en décimal (`8192.0`) ; Ollama (Go) refuse un
  décimal dans un champ entier. Construire le corps comme chester construit celui de Groq (`llm.body()`) : nombres à
  la main, textes par `core.write_json`, jamais de `gsub` sur le JSON.
- `format` = schéma JSON (sortie contrainte par grammaire). L'`enum` de `action.outil` est **propre au bot**.
- **Ordre du schéma** = ordre d'écriture du modèle : `core.write_json` trie les clés, donc le schéma est écrit par
  `schema_json` (champs de `required` d'abord, dans leur ordre).
  Ollama retrie parfois malgré tout (qwen3) : détecté à la première réponse, champs numérotés (`M.trieurs`).
- Modèles à réflexion : `think: false` seulement s'il est pris en charge par la version d'Ollama et le modèle
  (sinon erreur 400) — à détecter au démarrage, pas à deviner.
- Pas d'historique côté Ollama : chaque appel porte tout son contexte (SPEC §4.3).
- Pas de clé : Ollama local. L'URL vient du réglage ; on ne l'envoie nulle part ailleurs.

## Réponse
`{ "message": { "role": "assistant", "content": "<JSON de la décision>" }, "done": true, "done_reason": "stop",
"prompt_eval_count": …, "eval_count": …, "total_duration": … }`
- `content` est une **chaîne** à décoder (`core.parse_json` dans un `pcall`), puis valider (schéma + outil + bornes).
- `done_reason == "length"` : décision tronquée → invalide.
- Journaliser tailles et durées (`prompt_eval_count`, `eval_count`, `total_duration` en ns) dans le journal de décisions.

## Types d'appels
| Type | Schéma | `num_predict` | Priorité |
|---|---|---|---|
| décision | décision (OUTILS §1) | 300 | 0 à 4 selon l'événement |
| conception de bâtiment (Archi) | programme architectural (OUTILS §5.3) | 1 000 | 4 |
| conception d'installation (Inge) | installation (OUTILS §6) | 700 | 4 |
| rêverie | 1–3 projets | 400 | 4 |
| bilan | 0–1 leçon | 120 | 4 |
Les appels longs ne passent jamais devant une décision de priorité 0 à 2 ; s'ils sont en vol quand l'admin parle, la
réponse à l'admin attend la fin (une seule requête à la fois) : garder `amebots_ollama_timeout` en tête et ne pas
lancer de conception quand un échange avec l'admin ou un joueur de confiance est ouvert (fil actif < 2 min).

## File
- Une file globale, `amebots_ollama_paralleles` en vol (défaut 1). Priorités : 0 admin, 1 joueur de confiance,
  2 bot, 3 tâche, 4 inactivité. Les joueurs ordinaires n'entrent **jamais** dans la file (réponse « occupé » fixe).
- **Une demande en attente par bot** : un nouvel événement remplace l'ancien en fusionnant (l'événement le plus
  prioritaire gagne, les autres deviennent du contexte).
- Plafond `amebots_max_appels_minute` ; au-delà, priorités 0 et 1 seulement. Inactivités de plus de 2 min jetées.
- `stop` / pause : la file du ou des bots est vidée ; une réponse arrivée après un `stop` est **ignorée** (vérifier
  l'état au retour du callback, comme chester revérifie que le joueur est connecté).

## Erreurs
| Cas | Conduite |
|---|---|
| 200 + décision valide | exécuter |
| 200 + JSON invalide / hors schéma / outil interdit | **une** réparation (même prompt + « ERREUR : … ; réponds à nouveau ») ; second échec → `attendre` |
| 404 / modèle absent | journal `error`, Esprit désactivé, admin prévenue au `status` |
| 5xx, délai (`amebots_ollama_timeout`, 360 s), connexion refusée | pas de nouvelle tentative immédiate ; attente croissante 30 s → 5 min ; tâches en cours continuent |
| Ollama lent (> délai) | même chose ; mesurer et ajuster `num_ctx`, taille des blocs, plafonds |

## Performance (modèle local)
- **Cache de préfixe** : Ollama réutilise le calcul d'un préfixe identique. Ordre fixe du prompt : bloc commun
  identique pour tous les bots en tête, puis la partie stable du bot, puis le variable. Aucune date, aucun compteur
  dans les blocs stables.
- Budget total visé ≤ ~4 000 tokens d'entrée (estimation des fiches actuelles : ~2 300 stables + ~1 400 variables) ;
  sortie ≤ 400. Tout ajout au bloc commun se paie 5 fois.
- `keep_alive` long pour éviter de recharger le modèle ; chaque bot garde toujours le même modèle (le sien).

## La machine, les gabarits et un modèle par bot (SPEC §5.4)
Xeon E3-1270 v6 4c/8t, 64 Go DDR4-2400, HDD, **sans GPU**, processeur partagé avec Luanti.
- Génération limitée par la bande passante mémoire : ~4–6 tokens/s (7–8 B Q4), ~10–14 (3–4 B) ; lecture du prompt
  quelques dizaines (7–8 B) à une centaine (3–4 B) de tokens/s. **Ordres de grandeur à mesurer**, jamais à promettre.
- **Un modèle différent par bot (exigence)** : champ `ollama:` de la fiche (nom avec étiquette), dans la classe de
  taille du gabarit (`modele:` grand 7–8 B : Archi, Inge ; petit 3–4 B : les autres) ; deux fiches n'ont jamais le
  même modèle (`tools/check_bots.py`, `test_fiches`). Ordre (`config.modeles` → `amebots.cfg.modeles[nom]`) :
  `amebots_ollama_modele_<surnom>` (archi, inge, treuil, le_chef, pioche, galene, sillon), puis
  `amebots_ollama_modele_grand` / `_petit` (imposent un modèle à tout un gabarit : essais, faux Ollama), puis la
  fiche. Vérification par bot : un modèle absent ne fait taire que les bots qui l'utilisent ; `x:latest` dans
  `/api/tags` vaut aussi pour un réglage `x`.
- `num_thread` = `amebots_ollama_threads` (3) dans `options` : un cœur reste à Luanti.
- `keep_alive: -1` : les sept modèles restent chargés (le HDD rend un rechargement très lent).
- Cache : un modèle par bot, donc `OLLAMA_NUM_PARALLEL=1` suffit (un emplacement par modèle = par bot) ; côté mod,
  une requête à la fois et un préfixe stable par bot (commun → persona → outils), compétences métier après. Vérifier au J11 que le préfixe est
  bien réutilisé (`prompt_eval_count` faible au deuxième appel d'un même bot).
- Modèles à réflexion (familles qui « pensent ») : réflexion **désactivée** (`think: false` si la version d'Ollama
  le prend en charge) ; sur ce processeur, des centaines de tokens de réflexion coûteraient des minutes.
- Soupape de charge : pas de nouvel appel si `core.get_server_max_lag()` > `amebots_lag_max`.

## Choisir les modèles (jalon J11, avec l'utilisatrice)
Choix actuel, un par bot (SPEC §5.4, fiches) — Archi `ministral-3:8b`, Inge `granite3.3:8b`, le Chef
`phi4-mini:3.8b`, Pioche `llama3.2:3b`, Galène `gemma3:4b`, Sillon `ministral-3:3b`, Treuil
`qwen3:4b-instruct-2507-q4_K_M`. Modèles **sans réflexion** seulement (le mod n'envoie pas `think`). Remplacer un
modèle qui déçoit dans la fiche, par un modèle de la même classe de taille qu'aucun autre bot n'a ; nom vérifié dans
la bibliothèque Ollama, avec son étiquette.
Mesurer sur les mêmes scénarios : % de décisions valides du premier coup, qualité du français (accords selon le
genre du bot, ton), voix des personnages, faits inventés, latence médiane et p95, lag de Luanti pendant l'inférence,
mémoire. Rapport `sim-analyst`. Aucun nom de modèle n'est écrit dans le code.

## Faux Ollama (`tools/fake_ollama.py`)
Répond sur `/api/chat`, `/api/tags`, `/api/version`. Déterministe : script de scénario (`bot` + motif de l'événement
→ décision), sinon `attendre`. Mots magiques : `FAKE_ERROR_500`, `FAKE_TIMEOUT`, `FAKE_INVALID_JSON`, `FAKE_LENGTH`,
`FAKE_SLOW`, `FAKE_HOSTILE_<cas>`. Il **refuse** comme le vrai : nombre non entier dans `options`, `format` absent,
`stream` absent, modèle inconnu. Option `--profil xeon` : latence simulée selon le gabarit et la taille du prompt
(ordres de grandeur ci-dessus) pour tester la file, la fusion et le ressenti des délais sans vrai modèle.
Journal JSON Lines de chaque requête (bot, gabarit, priorité, tailles par bloc).
