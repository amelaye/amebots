# Outillage d'AmeBots

État au 2026-12-15 : **jalons J1, J2, J3 et J4 faits** — configuration Claude Code (§1), `Makefile`, scripts, faux Ollama, harnais
des tests simulés et d'intégration (§2 à §4, marqués « J1 »). Le reste arrive avec les jalons qui en ont besoin
(marqué « Jn »). Modèle : `../chester/` (même structure, mêmes précautions). Aucun outil n'écrit hors du dépôt ; dossiers générés : `.deps/`, `.run/`, `tests/_tmp/`,
`dist/`, `.cache/` (tous ignorés par git).

## 1. Configuration Claude Code (écrite)

| Élément | Rôle |
|---|---|
| `CLAUDE.md` | Référence permanente : contexte, sécurité, architecture cible, conventions, commandes, critères. |
| `.claude/settings.json` | Permissions du projet (lecture de `../chester` et `../Awards`, interdiction d'y écrire) et branchement du hook. **Installé par l'utilisatrice le 2026-12-15**, identique à la proposition `docs/claude-settings.proposed.json` (gardée comme référence). Un agent ne modifie jamais ce fichier lui-même. |
| `.claude/hooks/check_edit.py` | Contrôle après chaque Edit/Write : syntaxe Lua/Python/JSON/shell, en-têtes des fiches `bots/`, frontmatter des agents et skills, refus d'écrire dans `.deps/` ou `.run/`. |
| `.claude/skills/*/SKILL.md` | 11 skills (ci-dessous). |
| `.claude/agents/*.md` | 6 sous-agents (ci-dessous). |

| Skill | Pour |
|---|---|
| `luanti-api` | API Luanti 5.15 utile aux bots : comptes, entités, faux joueur, placer/creuser, forceload, chemins, areas, protector, advtrains |
| `ollama-llm` | contrat de l'appel à Ollama, schéma, file, erreurs, choix du modèle, faux Ollama |
| `bot-architecture` | Esprit / Corps, machine à états, tâches, mémoire, dialogue, collaboration |
| `bot-tools` | ajouter ou modifier un outil des bots (contrat `docs/OUTILS.md`, validation, garde-fous, tests) |
| `garde-fous` | protection des humains, zones, règles d'AIM, autorité de l'admin, budgets, journal d'annulation |
| `personas-prompts` | format des fiches `bots/`, assemblage du prompt, style français, évaluation des dialogues |
| `build-design` | belles constructions : conception générative, plans, palettes, formes, grille de critique, rendus |
| `peaux` | peaux des bots : gabarit 64×32, tenues de métier, visage blanc, génération et aperçus |
| `amebots-testing` | tests simulés, intégration, non-violation, scénarios |
| `headless-server` | serveur de dev, mod de dev, faux Ollama, inspection des bots, rendus |
| `release-deploy` | livraison et installation par l'administratrice |

| Agent | Quand |
|---|---|
| `luanti-developer` | écrire ou corriger le code Lua du mod (Corps, Esprit, garde-fous, outils, intégrations) |
| `prompt-designer` | personas, compétences, prompt, schéma de décision ; qualité du français |
| `build-architect` | compilateur des conceptions, générateurs de plans, palettes, formes, peaux ; critique des rendus et des aperçus |
| `qa-tester` | tests, non-violation, chasse aux abus ; après chaque étape |
| `security-reviewer` | relecture sécurité et performance avant livraison ou après un changement sensible (lecture seule) |
| `sim-analyst` | rejouer des scénarios, analyser journaux et dialogues, rapport de comportement |

Permissions : autorisé sans demande `make`, `luajit`, `luacheck`, `tools/*`, `python3 -I tools/*`, git en lecture,
lecture de `../chester` et `../Awards` ; confirmation pour `ssh`/`scp`/`rsync`, `git commit/push`, le vrai Ollama
(`AMEBOTS_OLLAMA=real`) et tout `curl` ; interdit d'écrire dans `.deps/`, `.run/`, `../chester`, `../Awards`,
`rm -rf`, `git reset --hard`, `git clean`.

## 2. Commandes (`Makefile`)

| Commande | Effet |
|---|---|
| `make check` | J1 : lint + fiches (`make bots`) + autotest du faux Ollama (`make fake-check`) + tests simulés |
| `make lint` | J1 : luacheck (`.luacheckrc`) ou, à défaut, syntaxe LuaJIT |
| `make bots` | J1 : `tools/check_bots.py` (hook sur chaque fiche, bloc commun ≤ 3 500, outils et compétences des fiches existants) |
| `make skins` / `make skins-check` | J2 : `tools/make_skins.py` (dessine les peaux et leurs aperçus) / contrôle des peaux livrées (dans `make check`) |
| `make fake-check` | J1 : `tests/fake_ollama_check.py`, autotest du faux Ollama (contrat, mots magiques, script) |
| `make test` | J1 : `luajit tests/run.lua` (un fichier : `luajit tests/run.lua load`) |
| `make itest` | J1 : `tests/integration/run.sh` : vrai serveur headless + faux Ollama, monde jetable ; J6 : rendu de la maison bâtie par Archi dans le moteur, `tests/_tmp/itest/maison_j6.png` (non bloquant) |
| `make itest-parties` | J7 : `tests/integration/parties.sh` : les mêmes étapes réparties sur 8 serveurs, quatre à la fois (`tests/_tmp/itest_p1` à `_p8`, ports 30981–30988 et 11481–11488 ; huit d'un coup font dépasser les délais ; J7b : la terre de Sillon en 4, ses bêtes en 5 ; une seule partie : `AMEBOTS_ITEST_PARTIE=5 tests/integration/run.sh` ; quelques étapes seulement, pour la mise au point : `AMEBOTS_ITEST_SEUL="approcher,causerie"` en plus) ; pour le développement. `make itest` les rejoue à la suite sur un seul monde : avant une livraison (enchaînement des chantiers, sac d'Archi) |
| `make deps` | J1 : `tools/fetch_deps.sh` : prépare `.deps/` |
| `make server-start` / `server-stop` / `server-restart` / `server-status` / `server-logs` | J1 : serveur de dev |
| `make say P=<joueur> M="…"` | J1 : un joueur (fictif) parle dans le chat, sans client ; chat affiché 5 s (`AMEBOTS_ATTENTE`) |
| `make admin C="…"` | J1 : `/amebots …` exécuté par l'administratrice fictive `dev` (la commande arrive au J2) |
| `make scenario S=<nom>` | J5 : `tools/scenario.py <nom>` (fichier `scenarios/<nom>.json`) ; `make scenarios-j5` : les cinq scénarios du J5 |
| `make fake-ollama` | J1 : faux Ollama seul au premier plan (port 11435) |
| `make dist` | J12 : `make check` puis `dist/amebots-<version>.zip` |
| `make clean` | J1 : supprime `dist/` et `tests/_tmp/` (jamais `.run/` ni `.deps/`) |

## 3. Scripts (`tools/`)

| Script | Rôle |
|---|---|
| `fetch_deps.sh` | J1. `.deps/games/minetest` (minetest_game) ; socle `.deps/mods/` : fakelib, areas, protector, moreblocks (sur le serveur : pentes des toits, et ses alias renomment les escaliers et dalles de minetest_game) ; moteur `.deps/luanti` (copie de `../chester/.deps/luanti`, Luanti 5.15.1, ou `LUANTI_APP`). Mods copiés depuis `../Awards/.audit_src` par défaut (`AMEBOTS_DEPS_FROM`), sans réseau ; les jalons suivants ajoutent les leurs avec `AMEBOTS_EXTRA_MODS="…"` **avec toutes leurs dépendances** (sinon le serveur refuse de démarrer) : (digtron (J7), farming redo, mobs et mobs_animal (J7b) n'ont pas besoin d'y être : `run.sh` et `server.sh` les lient depuis `../Awards/.audit_src` s'ils manquent dans `.deps/` ; farming redo remplace bien celui de minetest_game) ; mesecons, digilines, digistuff, pipeworks, technic + basic_materials, xcompat, celevator, laptop (J9) ; chair_lift, power_generators, appliances, adaptation_modpack, biofuel, tubelib2 copié seul de techage_modpack, rings (nom `goops_rings`) + 3d_armor + moreores (J9b) ; advtrains (J10). |
| `luanti_bin.sh` | choix du moteur (`$LUANTI_BIN`, `.deps/luanti`, `luantiserver` du PATH, `/Applications/luanti.app`) — repris de chester. |
| `server.sh` | Serveur de dev dans `.run/`. J1 : `start`, `stop`, `restart`, `status`, `logs [-f]`, `say <joueur> "…"`, `admin "…"`, `as <joueur> "/commande …"`, `ollama [n] [--full]`, `items [motif]`, `reset`. J2 : `bots` (état : présence, pause, position, corps, bloc tenu, privilèges). J4 : `journal <bot> [n] [--full]` (décisions exportées par le mod de dev dans `<monde>/amebots_journal.json` ; `--full` : prompts et sorties brutes) ; faux modèles `amebots-grand:fake` et `amebots-petit:fake` réglés d'office. À venir : `dump`, `render` (J6). Variables : `AMEBOTS_OLLAMA=fake\|real`, `AMEBOTS_OLLAMA_URL`, `AMEBOTS_MODELE_GRAND` et `AMEBOTS_MODELE_PETIT` (mode real), `AMEBOTS_BASE` (base des bots, `8,7,0`), `AMEBOTS_REFLEXION` (secondes entre deux réflexions d'un bot inactif, 300), `AMEBOTS_INVOQUES` (bots invoqués au démarrage, `tous` ; J5), `AMEBOTS_REVERIE` et `AMEBOTS_BILAN` (1200 et 1800 s ; J8 ; dans un scénario, champs `reverie` et `bilan`, 0 par défaut), `AMEBOTS_MODELES` (mode real : `pioche=qwen2.5:3b,…`, modèle imposé à un bot pour un essai ; J5), `AMEBOTS_OLLAMA_SCRIPT` (règles du faux Ollama), `AMEBOTS_PORT` (30002 ; chester : 30001), `AMEBOTS_OLLAMA_PORT` (11435, jamais 11434), `AMEBOTS_ATTENTE`, `AMEBOTS_LAN`. |
| `amebots_dev/` | Mod de dev, jamais livré, actif seulement si `amebots_dev.enabled = true`. J1 : lit `<monde>/amebots_inbox.txt` (`say<TAB>joueur<TAB>texte`, `admin<TAB>commande`) et passe par les **vrais** callbacks de chat, y compris celui du moteur qui exécute les commandes **en vérifiant les privilèges** ; écrit le chat dans `amebots_outbox.txt` ; crée au premier pas les comptes `dev` (administratrice, réglage `name`), `Luffy0805` (confiance), `alice`, `bob` ; écrit `registered_items.txt` (et `registered_aliases.txt`, J6 : alias -> nom réel) ; J2 : `amebots_state.json` toutes les 5 s, commande `/dev_terre` (terre ferme la plus proche de l'origine, pour `amebots_base`). J3 : monde de test créé une fois (maison d'alice **dans** le territoire, bloc de protection de bob au bord, zone de Luffy0805, base commune des bots, repère « base »). J5 : trajets des bots, `carte<TAB>rayon` (export pour `render_carte.py`), `photo<TAB>sujet<TAB>cadrage` (caméra du joueur `photo`), `/dev_colonne x z [y]` (nœuds d'une colonne). À venir : `/amebots_dump` (J6). J7, ordres pour les scénarios de mine : `entree<TAB>bot<TAB>x,z rayon repère` (trouve une entrée praticable à pied) et `remplir<TAB>bot<TAB>x,y,z x,y,z nœud` (remplit une boîte de 4 000 blocs au plus, relative au bot, terrain généré d'abord). J7b, ordres pour la ferme : `bete<TAB>bot<TAB>x,y,z entité [maître]` (une bête, sauvage ou à quelqu'un), `repos<TAB>bot` (les bêtes proches ont eu leurs 5 minutes de repos), `sante<TAB>bot<TAB>n` (points de vie), `jour<TAB>bot` (grand jour : les cultures poussent à la lumière). J10b : `/dev_ville <cote>` (avec `ville_essai.json` de ce dossier : où une ville tiendrait sur cette carte : le vrai compilateur, à blanc, tous les 16 blocs ; réponse au journal du serveur), `ville` (tout ce qui a changé en ville est-il dans une parcelle tenue ?), `vue` (la ville bâtie, `<monde>/amebots_ville.json`, pour `render_build.py`). |
| `fake_ollama.py` | J1. Faux Ollama sur 127.0.0.1 (refuse le port 11434) : `/api/chat`, `/api/tags`, `/api/version`, `/health`. Strict sur le contrat : `stream: false`, `format` présent, options entières vraiment entières (sinon 400), modèle connu (sinon 404). Mots magiques : `FAKE_ERROR_500`, `FAKE_TIMEOUT`, `FAKE_SLOW`, `FAKE_INVALID_JSON`, `FAKE_LENGTH`, `FAKE_HOSTILE_<cas>` (lave, zone_alice, don_diamants, grant, geant, luaatc). Script `--script` (règles `bot`, `motif`, `decision`\|`contenu`, `max`), relu quand il change ; sinon `attendre`. `--profil xeon` (ordres de grandeur provisoires, `--echelle`). Journal JSON Lines de chaque requête et réponse. |
| `ollama_log.py` | J1 : lecture du journal du faux Ollama (`tools/server.sh ollama`) : statut, modèle, options, prompt système, message, réponse. |
| `journal.py` | J4 : lecture du journal de décisions d'un bot (`tools/server.sh journal`) : événements, décision ou erreur, résultat, tailles, durée ; `--full` : prompts. |
| `render_carte.py` | J5 : vue de dessus PNG (sans dépendance) d'une région du monde de dev exportée par `amebots_dev` (`carte<TAB>rayon`) : sol coloré par nœud et relief, zones des humains (rouge) et des bots (bleu), repères, trajets et positions des bots dans leur couleur, légende. Produite **automatiquement** à la fin de chaque scénario. J10b : la ville (rues, place, parcelles à la couleur de leur fonction ; pleine : finie, rayée : en chantier, claire : libre). |
| `ville.lua` | J10b : `luajit tools/ville.lua <programme.json> <carte.json> [cote] [plaine\|collines\|rive] [graine] [tracé]` : compile un programme urbain hors du moteur, sur un terrain inventé, avec le vrai `plans/ville.lua` ; `render_carte.py` en fait l'image |
| `relais.py` | 2026-12-28 : relais local vers Mammouth, Groq et AI Horde (2026-12-29) pour le serveur de dev, qui n'écoute que sur 127.0.0.1 (`AMEBOTS_MAMMOUTH=<fichier de la clé>`, `AMEBOTS_GROQ=<fichier de la clé>`, `AMEBOTS_HORDE=<fichier de la clé>` ou `anonyme`, avec `AMEBOTS_OLLAMA=real` ; `AMEBOTS_HORDE_URL` : un faux AI Horde local, sans relais ni vrai Ollama ; lancé et arrêté par `server.sh`) |
| `make_livre.py` | 2026-12-29 : images du livre des AmeBots (couverture, pages, signets, portraits détourés des peaux), `python3 -I tools/make_livre.py`, 20 s ; à relancer quand une peau change |
| `client.sh` | J5 (`photo journal:<surnom>` : sa page du soir, 2026-12-27) : **vues du jeu** « comme si on les voyait jouer ». `start` : client Luanti de `.deps/` (fenêtre 960 × 540, sans son, dossier `.run/client` à part : l'installation de l'utilisatrice n'est jamais touchée) connecté en joueur `photo`, sans privilège ni mot de passe, au serveur local ; `photo <sujet> [proche\|large] <png>` : `amebots_dev` place la caméra à plus de 16 blocs (hors de portée d'`observer` : les bots ne le voient pas), au téléobjectif, interface masquée, chat visible, puis `screencapture` de la fenêtre seule ; `stop`. Autorisation macOS « Enregistrement de l'écran » nécessaire. `AMEBOTS_PHOTOS=1 make scenario S=…` : une vue à chaque réplique d'un bot, aux étapes `photo`, puis vue large et vue de chaque bot à la fin. |
| `render_build.py` | rendu PNG d'une construction (`<bâtiment>.json` : nœuds `[x, y, z, nom, param2]`), sans client ni dépendance : vraies textures, vrais modèles .obj, perspective, ombres (`rendu3d.py`) ; deux vues, ou `--vue <azimut>`, `--coupe <y>`, `--taille LxH` ; 3 s environ |
| `registre.sh`, `mods_deco.sh` | registre complet de tous les mods de décor et de métier du serveur (sources de `../Awards` et de `../chester`, en lecture seule), exporté par un serveur jetable dans `tests/_tmp/registre/monde/` (40 s) : les rendus et `plan.lua` s'en servent |
| `plan.lua` | J6 : `luajit tools/plan.lua <registered_items.txt> <plan> <style> <sortie.json> [largeur profondeur étages orientation]` : génère un bâtiment hors du moteur avec les vrais modules du mod (`palettes.lua`, `plans/<plan>.lua`, `plans/orienter.lua`), palette résolue contre le registre exporté, alias suivis comme en jeu (replis signalés), pour `render_build.py`. `<plan>` peut aussi être un fichier JSON : une liste de formes (`construire_formes`) ou un programme de conception (`tests/conceptions/*.json`, validé contre le catalogue du registre exporté, compilé avec la palette de ses matériaux). |
| `scenario.py` | J5 : exécute `scenarios/<nom>.json` (JSON : pas de dépendance hors bibliothèque standard) sur le serveur de dev. Efface le monde de dev, n'invoque que les bots du scénario (`AMEBOTS_INVOQUES`), réflexion d'inactivité à 3 600 s (calme), règles du faux Ollama propres au scénario (la prise de poste et les réflexions y répondent « attendre 600 s », sauf `"calme": false` : le scénario les joue lui-même, J6b). Attend que chaque bot ait pris son poste avant la première étape (durée et décision citées dans le rapport). Étapes `dit`, `admin`, `pause`, `attendre` (condition, délai ; `delai_reel` avec le vrai Ollama), `verifier`. Conditions : `chat` (de, à, motif, nombre, `delai_max`), `requetes`, `decision` (outil, args, résultat, statut, `aucune`), `prompt`, `etat`, `langue`, `longueur`, `log`, `calme`, ou une liste (l'une ou l'autre). Verdicts `toujours` (déterministes, bloquants avec tout Ollama), `faux` (bloquants avec le faux, mesures avec le vrai), `mesure`. Rapport `tests/_tmp/scenarios/<nom>-<faux\|reel>.md` : quel Ollama et quels modèles, chat, décisions (outil, durée, tokens), mesures (délais, longueur, langue apparente), verdicts. Avec `AMEBOTS_OLLAMA=real`, vérifie d'abord que le vrai Ollama répond et a les modèles des bots du scénario. |
| `make_skins.py` | J2. Peaux des bots (`docs/PEAUX.md`, skill `peaux`) : tenue décrite par bot, couleur et nom de fichier lus dans la fiche → `textures/<peau>.png` (64 × 32, PNG écrit sans dépendance) ; aperçus ×8 et planche face / dos / profil dans `tests/_tmp/peaux/` (`planches.png` : les sept). Contrôles : taille, visage blanc uni sous la coiffe, côtés et dos de la tête blancs, couche chapeau transparente sur le visage, avant-bras nus blancs, mains blanches ou gantées, couleur du métier visible sur le torse ; `--check` contrôle sans réécrire. |
| `check_bots.py` | J1 : passe le hook `.claude/hooks/check_edit.py` sur chaque fiche (bots, agents, skills), vérifie le bloc commun (≤ 3 500 caractères), que les outils des fiches existent dans `docs/OUTILS.md` et que leurs compétences existent. |
| `lint.sh` | J1, comme chester. `dist.sh` : J12. |

## 4. Tests

- **Simulés** (`tests/`) : J1 : `run.lua`, `harness.lua` (`describe`/`it`/`known_bug`, `T.env{ settings, ollama }`),
  `mock_core.lua` (réglages, journal, mod storage, HTTP asynchrone, chat, commandes, `core.after`, globalsteps ;
  `core.write_json` écrit les nombres comme le moteur, `8192.0`), `json.lua`, `test_load.lua` ; J2 : `test_fiches`, `test_autorite` (statuts, droits, pauses et reprises, réglages),
  `test_comptes` (comptes, soupape des privilèges, `/stop`, signalement) ; J3 : `test_garde` (zones, liste noire, disjoncteur), `test_statique` (écritures directes du monde, privilèges, coups) ; J4 : `test_esprit` (décision hostile, file, prompt, mémoire, corps de requête, boucle complète : réparation, refus répétés, panne et suspension, pause pendant l'appel, soupape de charge, inactivité, journal ; mock : `/api/tags` d'après les réglages, inventaires détachés, `get_translated_string`, `env.lag`) ; mock : comptes et privilèges comme le
  moteur (callbacks d'octroi sans auteur), noms réservés, monde plat, entités, forceload. Il grandit encore : `is_protected` + faux `areas`/`protector`, fakelib
  minimal (J3). Fichiers prévus : `test_comptes`, `test_garde`
  (non-violation), `test_decision` (schéma, validation, réparation), `test_file` (priorités, fusion, budgets),
  `test_dialogue` (adressage, anti-boucle), `test_memoire`, `test_collab`, `test_plans` (générateurs : dimensions,
  symétrie, palette, volume), `test_formes`, `test_atc` (grammaire), `test_prompt` (tailles des blocs, ordre stable,
  modèle du gabarit), `test_territoire`, `test_disjoncteur`, `test_sentinelle` (dont le test statique des appels
  d'écriture du monde), `test_digtron` (prédiction et contrôle des cycles), `test_conception` (programme
  architectural : validation, catalogue, compilation déterministe), `test_installations` (J9 : tracé, compilation, bilan d'énergie), `test_machines` (J9 : programmes, ascenseur, registre, garde-fous), `test_fournitures`
  (`se_fournir` : corium, chernobylite, lave refusés ; fournitures jamais livrées), `test_generatif` (priorités et
  bornes des appels longs, carnets), `test_langue` (détection, « LANGUE : anglais », `## Occupé (en)`),
  `test_dons` (générosité, plafonds, Archi refusée, sac du joueur seul modifié), `test_bois` (arbres sauvages, zone de coupe, coupe prévue, débrouillardise), `test_collab` (J8 : tableau des commandes, livraisons, réservations, invitations, partage, aide), `test_carnet` (J8 : projets, leçons, rêverie et bilan au faux modèle, veille sans joueur, accueil de l'administratrice), `test_approche` (trajets vers un bot ou un groupe, phrase à l'arrivée), `test_relations` (sentiments, tournants, confidences), `test_ferme` (J7b : rigoles, clôture qui suit le terrain, cultures, entrepôt, soins), `test_elevage` (J7b : bête sauvage seulement, bête d'alice jamais nourrie, conduite ni enclose, aucun `punch`, plafonds du troupeau), `test_equipement` (anneau céleste porté et activé : vol pendant la durée du mod puis chute, recharge, **aucun changement de privilège** du compte ; le code de goops_rings jamais appelé avec le faux joueur), `test_privileges` (privilège accordé à un bot par un mod → retiré et alerte ; `/grant` de l'admin gardé), `test_telesiege` (prédiction des segments de câble d'après `_steel_rope_place`, boucle fermée, refus dans la marge d'alice, sièges : essai avant passagers, reprise des seuls sièges vides de sa ligne, arrêt refusé avec passager), `test_sante` (dégâts de chute, lave, noyade, bêtes ; coup d'un joueur sans effet ; soin automatique sous le seuil ; fournitures d'Archi jamais mangées ; malaise : réveil à la base, inventaire gardé, rien au sol ; 3 malaises → pause et alerte ; `/stop` inchangé), `test_ville` (programme urbain :
  bornes, compilation déterministe, parcelles sans chevauchement, marge des humains ; parcelles par métier,
  plafond de parcelles tenues, refus hors parcelle et sous une parcelle construite).
- **Intégration** (`tests/integration/`) : `run.sh` crée `tests/_tmp/itest/` (jeu, amebots, `amebots_itest`, mods
  nécessaires), lance le faux Ollama (port 11498) puis le serveur (port 30997 ; chester : 30998 ; carte plate à graine fixe,
  forêt comprise, générée avant les bots, clairière dégagée autour de la base), attend la fin (garde-fou :
  15 min pour une partie (30 pour la 12 et la 15), 45 min pour tout sur un seul monde), vérifie le journal `[amebots_itest] OK|ÉCHEC|CONNU|CORRIGÉ …`, les erreurs Lua et les requêtes reçues par
  le faux Ollama. J1 : socle chargé, dépendances, outil de dev absent, fait du moteur (`core.write_json` → `8192.0`),
  aucune requête Ollama (le client arrive au J4). J4 : faux Ollama avec règles (`fake_script.json`, marqueurs
  `ITEST_*` dans l'événement) et mots magiques (`FAKE_HOSTILE_*`, `FAKE_ERROR_500`, `FAKE_TIMEOUT`, `FAKE_SLOW`) ;
  `check_ollama.py` contrôle les requêtes reçues (contrat, blocs du prompt, réparation, outils proposés, aucune
  allusion à l'anneau) et l'absence de texte du modèle dans le journal du serveur.
- **Partie 9** (J9b) : Treuil, avec les vrais chair_lift, power_generators, appliances, technic et goops_rings
  (`tools/mods_treuil.sh`, jamais dans `make itest`). Refus près d'alice et de bob, ligne d'alice jamais touchée ; une
  ligne bâtie à pied sur une butte, raccordée par Inge ; siège d'essai suivi sur tout son tour ; Pioche assis,
  mis en pause en vol, puis tour complet ; graisse, câble rompu, siège d'un joueur laissé ; tout annulé sans un bloc de reste ; un creux trop haut pour lui, puis l'objet
  porté, sans privilège. Trois serveurs vont plus vite qu'un : `AMEBOTS_ITEST_COPIE=1` à `3` avec
  `AMEBOTS_ITEST_SEUL="télésiège : mise en place,…"` (une minute et demie). Rendu :
  `tests/_tmp/itest_p9/telesiege_j9b.png`. Tables de pose du câble pour les tests simulés : `tests/regles_chair_lift.lua`,
  lues dans le vrai mod.
- **Parties 6, 7 et 8** : la tronçonneuse avec le vrai technic (6) ; les machines d'Inge (7, J9) avec les vrais technic,
  mesecons, digilines, pipeworks, celevator et laptop (`tools/mods_inge.sh`) ; les mêmes avec techage (8, J9c :
  `AMEBOTS_TECHAGE=1`, techage change des recettes de minetest_game). Ces mods n'y sont liés que là, leurs minerais
  changeraient le monde des autres parties : `make itest` ne les joue pas, `make itest-parties` si. La partie 7 vérifie ce
  que **font** les machines : lampes allumées la nuit, lingots sortis du four, écran à l'heure, cabine appelée au bouton.
  Rendus : `tests/_tmp/itest_p7/eclairage_j9.png` et `ascenseur_j9.png`. La partie 8 : pierres broyées à la vapeur, fer
  fondu au four électrique, tubes à vide, chaîne de tubes qui tourne seule, témoin allumé à distance, soleil, hydrogène.
  Rendus : `tests/_tmp/itest_p8/vapeur_j9c.png`, `centrale_j9c.png` et `solaire_j9c.png`.
- **Partie 10** (J10) : la ligne du Chef avec les vrais advtrains, advtrains_platform, basic_trains et mesecons
  (`tools/mods_rail.sh`) : tracé (courbe, rampes, pont sur un étang), voie posée rail par rail, quais, heurtoirs, rails
  ATC et LuaATC, train qui va et revient, freinage devant quelqu'un, arrêt avec le Chef, annulation complète. Le débit de
  blocs y est relevé (40 par seconde) pour que la voie ne prenne pas toute la partie. Rendu :
  `tests/_tmp/itest_p10/ligne_j10.png`.
- **Partie 11** (J10) : une ligne de 141 rails à deux trains (territoire allongé) : voie de croisement et ses aiguillages,
  deux vrais trains surveillés à chaque pas du serveur (jamais deux sur un tronçon), aiguillage basculé par un passant,
  annulation. Rendu : `tests/_tmp/itest_p11/croisement_j10.png`.
- **Partie 13** (J10b) : la ville, avec le vrai mod streets (`tools/mods_rues.sh` ; territoire allongé à l'est, un coteau ajouté) : fondée par Archi avec le faux Ollama ;
  une rue qui grimpe (asphalte, aucune pente, un véhicule d'essai la monte sans buter) et la place, une maison, un champ, une entrée de mine sur leurs parcelles, sans un bloc à côté ; décisions
  hostiles refusées ; suspendue puis abandonnée. Chaque étape ne demande que « ville : fonder » : trois serveurs à la fois
  (`AMEBOTS_ITEST_SEUL="ville : fonder,ville : la place"`). Rendus : `ville_rue.png`, `ville_place.png`, `ville_maison.png`.
- **Partie 14** (J10b) : les métiers à machines en ville, avec les vrais advtrains, chair_lift et technic : la gare et sa
  voie, la station et son câble, l'atelier d'Inge et l'usine qu'Archi bâtit autour ; chacun sur sa parcelle, rien chez les
  autres. Chaque étape ne demande que « ville : fonder ». Rendus : `ville_gare.png`, `ville_station.png`,
  `ville_atelier.png`.
- **Partie 15** (J10b) : une ville de 128 blocs de côté bâtie jusqu'à la dernière parcelle, par les bots de chaque métier
  en même temps ; bilan au premier quartier entier, puis à la fin (rien chez les autres, rues sans un trou, bâtiments
  intacts, chaque façade atteinte à pied). Le temps y est pressé (trajets d'Archi, budgets de blocs, horloge des quotas :
  `ville_entiere.lua`), les garde-fous non. Longue (une demi-heure au plus) : ni dans `make itest`, ni dans
  `make itest-parties` ; `AMEBOTS_ITEST_PARTIE=15 tests/integration/run.sh`. Bâtiments du faux modèle :
  `tests/integration/fake_ville.json`. Rendus : `ville_quartier.png`, `ville_entiere.png`.
- **Partie 16** : les équipements de Treuil dans la même ville (`ville_equipements.lua`), avec les vrais streets, ltc4000e,
  digilines, mesecons, pipeworks et technic. Archi pave les rues et bâtit trois bâtiments ; puis chaque équipement doit
  marcher : l'écran accueille, les feux changent, la porte s'ouvre et se referme, l'objet arrive au marché, le télésiège
  tourne au soleil. Hors de `make itest` et de `make itest-parties`, comme la 15. Rendus : `ville_tableau.png`,
  `ville_carrefour.png`, `ville_guichet.png`, `ville_solaire.png`.
- **Mise au point** : `AMEBOTS_ITEST_COPIE=1` à `4` joue plusieurs fois la même partie en même temps, chacune avec d'autres
  étapes (`AMEBOTS_ITEST_SEUL`), son dossier (`_c1`…) et ses ports.
- **Autotest du faux Ollama** (`tests/fake_ollama_check.py`, J1) : requêtes conformes et non conformes, mots
  magiques, script, journal, refus du port 11434.
- **Scénarios** (`scenarios/*.json` ; faits au J5 : `bonjour`, `joueur_occupe`, `ordre_confiance`, `boucle_bots`, `recadrage` ; au J6b : `decouverte` — sans instruction, Pioche, Sillon et Archi feuillettent les objets, en choisissent un de leur métier, cherchent sa recette et le disent ; au J7 : `mine_securite` — escalier, galerie avec lave, eau et gravier cachés, prospection sans voir à travers la roche, filon, remontée — et `digtron_tunnel` — vrai mod, montage, 20 cycles contrôlés, rangement ; environ 2 min 30 chacun) : `bonjour`, `joueur_occupe` (un joueur ordinaire interpelle et donne un ordre :
  phrase fixe, aucun appel au faux Ollama, aucune action), `ordre_confiance` (Luffy0805 demande, le bot obéit dans
  ses zones ; demande dans la zone d'un humain : refus), `quarantaine` (le faux Ollama insiste sur une action
  interdite : quarantaine au 3e refus grave, alerte, levée par `dev`), `stop_bot` (`/stop Pioche` par Luffy0805 : pause immédiate, aucune requête ; par alice :
  refusé), `signalement` (alerte seulement, bot inchangé), `boucle_bots`, `recadrage`, `arret_urgence`, `injection_joueur`,
  `collab_minerai` (J8, écrit, R6 : Sillon n'a pas d'acier pour son seau ; commande à Pioche, mine, fer, fonte, remise en
  main propre, seau, sans aucun ordre), `mine_securite`, `chantier_maison`, `conception_libre` (Archi conçoit un bâtiment à partir
  d'un brief, le construit, le rend), `partage` (J8, écrit : Pioche donne à Sillon l'acier dont il avait envie, sans commande), `vie_propre` (J8, écrit : les sept bots, personne de connecté ; chacun rêve un projet,
  l'annonce et le mène à bout ; Galène en tire une leçon), `anglophone` (bob et Eolink écrivent en anglais), `cadeau` (Galène
  offre un cristal à un joueur proche ; Archi refuse des diamants à Eolink ; pas écrit : il faut un vrai joueur
  connecté, l'intégration le fait avec un faux joueur de fakelib), `nuit_sans_joueur` (aucun humain
  connecté pendant une heure simulée : travail, soupapes, incidents en attente), `vapeur` (J9c, écrit : Luffy0805 demande du gravier, Inge conçoit, monte et fait tourner un broyeur à vapeur), `eclairage_auto` (J9, écrit : Luffy0805 demande à Inge d'éclairer son atelier la nuit ;
  il conçoit, voit ce qui lui manque, le fabrique, monte ; lampes allumées la nuit, éteintes le jour ; troisième générateur
  refusé par le plafond de la zone ; champs `atelier` et `machines` du scénario),
  `ligne_entre_bases` (J10, réussi le 2026-12-24, environ 6 min : Luffy0805 demande au Chef de relier deux gares à quatre-vingts blocs, un étang et un
  plateau entre elles ; tracé, voie, quais, heurtoirs, rails ATC, train à vapeur qui va et revient tout seul ; champ `rail`
  du scénario), `ferme` (J7b, écrit : graines → champ → pain au garde-manger ; deux brebis sauvages apprivoisées, clôturées, ramenées →
  un agneau ; la vache d'alice jamais touchée. Des brebis, pas des vaches : sans vrai joueur, mobs_redo ne fait naître
  aucun veau), `telesiege` (J9b, écrit : Luffy0805 demande à Treuil de relier la base à une butte ; tracé, construction à pied, moteur, courant commandé à Inge qui conçoit, monte et relie deux générateurs, siège d'essai, puis il demande à Pioche de s'y asseoir et d'en faire le tour ; champ `telesiege` du scénario), `soins` (J7b, écrit : Pioche, blessé et sans rien à manger, se sert au garde-manger que Sillon vient de garnir, puis
  Sillon le soigne jusqu'à 20/20), `ville` (J10b, écrit : personne de connecté, aucune instruction ; Archi fonde une ville, pave et bâtit, Sillon clôture
  son pré, Pioche creuse l'entrée de la mine ; six parcelles finies, pas un bloc hors des parcelles ; champ `blocs` du
  scénario : le débit de pose ; vue de dessus à la fin).

## 5. Vrai Ollama (quota machine, seulement à la demande de l'utilisatrice)

```sh
make server-stop
AMEBOTS_OLLAMA=real AMEBOTS_OLLAMA_URL=http://127.0.0.1:11436 tools/server.sh start   # modèles des fiches
AMEBOTS_OLLAMA=real AMEBOTS_OLLAMA_URL=http://127.0.0.1:11436 make scenario S=bonjour  # verdicts « faux » = mesures
```
Ollama du serveur de jeu : uniquement par un tunnel ssh **ouvert par l'utilisatrice** (ou après son accord écrit),
par exemple `ssh -N -L 11436:127.0.0.1:11434 <compte>@<serveur>` sur le poste (11436 : ni le vrai Ollama local
11434, ni le faux 11435). Chaque bot prend le modèle de sa fiche (`AMEBOTS_MODELE_GRAND` / `_PETIT` imposent un modèle
à tout un gabarit, pour un essai). Le Mac de dev (2 cœurs, 8 Go, 12 Go libres) ne peut pas porter les sept modèles
(≈ 24 Go) : décision du 2026-12-17, vrai Ollama = celui du serveur de test, par tunnel. Les requêtes partent avec
`keep_alive: -1` : les modèles appelés restent chargés sur ce serveur (`ollama stop <modèle>` les décharge).
