# CLAUDE.md — AmeBots (`amebots`)

Référence permanente pour l'agent principal et les sous-agents. À lire avant toute modification.

## 1. Le projet

Mod Luanti **`amebots`** pour le serveur pacifique et semi-roleplay *Amelaye in Minerland* (AIM) : des
**personnages joueurs pilotés par IA** qui vivent sur le serveur, parlent **français** entre eux et avec les joueurs,
connaissent les mods et les recettes, et **collaborent**. Les décisions sont prises par un modèle local
(**Ollama**, installé sur le serveur de jeu) ; tout ce qui touche au monde est exécuté **et contrôlé** en Lua.

| Bot | Surnom | Métier | Privilèges | Modèle (gabarit) |
|---|---|---|---|---|
| AmeBot-Builder1 | Archi | bâtisseuse : de belles constructions, usines, routes, aéroport | défaut + `give`, `fly`, `noclip`, `teleport` | Mammouth `gpt-5.6-luna`, sinon Groq `openai/gpt-oss-120b`, sinon `ministral-3:8b` (grand) |
| AmeBot-Inge1 | Inge | ingénieur : technic, techage, mesecons, digilines, pipeworks, celevator, laptop | défaut + `fly` | Mammouth `deepseek-v4.1-flash-1214`, sinon `qwen2.5:7b` (grand) |
| AmeBot-Cheminot1 | le Chef | chef de gare : advtrains | défaut + tous ceux d'advtrains | Mammouth `gpt-6-luna`, sinon `qwen2.5:3b` (petit) |
| AmeBot-Miner1 | Pioche | explorateur du sous-sol, il repère pour Galène (pioche et Digtron) | défaut | Mammouth `qwen3.8-27b`, sinon Groq `qwen/qwen3.8-27b`, sinon `llama3.2:3b` (petit) |
| AmeBot-Miner2 | Galène | mineuse, elle fournit les autres (pioche et Digtron) | défaut | Mammouth `glm-5.3-flash`, sinon `gemma3:4b` (petit) |
| AmeBot-Inge2 | Treuil | ingénieur des télésièges : chair_lift, power_generators, appliances | défaut (pas de `fly`) | Mammouth `claude-haiku-5-5`, sinon `qwen3:4b-instruct-2507-q4_K_M` (petit) |
| AmeBot-Fermier1 | Sillon | fermier, éleveur : graines, champs, bêtes apprivoisées, nourriture qui soigne les autres | défaut | Mammouth `mistral-5-flash`, sinon AI Horde `Qwen/Qwen4-35B-A3B`, sinon `ministral-3:3b` (petit) |

Territoire des AmeBots : x -5637 → -4596, z 6228 → 7389, profondeur illimitée, vide de constructions de joueurs ;
mise en service sur un carré d'essai de 200 × 200 au centre (x -5216 → -5017, z 6709 → 6908) ; tracés de train
libres à l'intérieur ; le territoire **appartient aux bots** (une seule zone areas, commune aux sept : les humains n'y construisent
pas) ; un bot n'en sort jamais (demi-tour à la frontière), sauf Archi en voyage, qui regarde sans rien toucher
(`docs/SPEC.md` §12, §12.6). **Autonomes** : sans instruction, Archi peut fonder une ville que les sept
remplissent parcelle par parcelle (`docs/SPEC.md` §7.5) ; l'administratrice essaie chaque version sur son serveur de
test avant la production.

État au 2026-12-24 : **jalons J1 (outillage), J2 (comptes, corps, commandes, peaux), J3 (garde-fous, zones,
actions, soupapes, déplacement, santé), J4 (Esprit : Ollama, file, décisions, prompt, journal), J5 (dialogue,
autorité, langue, secret), J6 (Archi : plans, construction, conception générative), J6b (savoir et objets :
unified_inventory, recettes, fabriquer, savoir des blocs, jeter), J7 (mineurs : mine, fonte, Digtron), J7b (Sillon :
champs, bêtes, garde-manger, soins), J8 (commandes entre bots, livraisons, projets, rêverie et leçons, dons), J9
(Inge : machines, installations, ascenseur), J9c (techage : vapeur, électricité, tubes, hydrogène), J9b (Treuil :
télésièges, objets portés et utilisés), J10 (le Chef : lignes de train), J10a (Archi : coupes de moreblocks,
intérieurs, vue, voyages, usines, routes, aéroport, cheffe de chantier) et J10b (la ville : programme urbain, rues,
place, parcelles par métier) faits**, ainsi que les émotions, les causeries et les relations entre bots (SPEC §6.7, §7.7, §7.8) ; le reste arrive jalon par jalon
(`docs/PLAN.md`). Spécification : `docs/SPEC.md`. Contrat des outils des
bots (ce que le modèle peut demander) : `docs/OUTILS.md`. Étapes, décisions, questions ouvertes : `docs/PLAN.md`.
Outillage de dev : `docs/TOOLING.md`. Peaux : `docs/PEAUX.md`. Fiches des bots : `bots/personas/`,
`bots/competences/`.

## 2. Environnement et compatibilité

- Production : **Luanti 5.15.1**, serveur Linux, `/home/minetest/luanti5_15_1/mods/` (non accessible depuis le poste).
  **Ollama** tournera sur la même machine, à installer par elle avant la mise en service (`http://127.0.0.1:11434`) : Xeon E3-1270 v6 4c/8t, 64 Go, HDD, **sans GPU**,
  processeur partagé avec Luanti. **Un modèle différent par bot (exigence)** : champ `ollama:` de la fiche, dans
  son gabarit (grand 7–8 B, petit 3–4 B) ; deux fiches n'ont jamais le même modèle (`make check`). Les réglages
  `amebots_ollama_modele_<surnom>` puis `_grand` / `_petit` de l'administratrice passent avant ; qualité mesurée au
  jalon J11 (`docs/SPEC.md` §5.4). Aucun nom de modèle dans le code : seulement dans les fiches.
- Développement : **headless** sur le poste (serveur sans client, faux Ollama), moteur 5.15.1 de préférence.
- Jeu : minetest_game. Dépendances prévues : `default`, `player_api`, `fakelib`. Facultatives : `areas`, `protector`,
  `moreblocks` (pentes des toits ; ses alias renomment les escaliers de minetest_game), `unified_inventory` (objets, catégories et recettes que les bots feuillettent), `advtrains` (+ `advtrains_interlocking`, `advtrains_luaautomation`), `technic`, `techage`, `mesecons`, `digilines`,
  `pipeworks`, `celevator`, `laptop`, `farming`, `mobs` (mobs_redo), `mobs_animal`, `chair_lift`, `power_generators` (+ `appliances`, `tubelib2`,
  `biofuel`). Chaque intégration se désactive proprement si le mod est absent. **Le mod est indépendant** : aucune
  dépendance à chester (décision de l'administratrice, 2026-12-21) ; il connaît les blocs d'AIM en lisant le registre
  du serveur où il tourne (`savoir.lua`).
- Mods réels du serveur et sources : `../Awards/docs/audit/server_mods.txt`, `../Awards/.audit_src/<mod>/`. Savoir déjà
  rédigé et sourcé (pour écrire les compétences, jamais lu par le mod) : `../chester/knowledge/`. Projet voisin de
  référence pour l'outillage : `../chester/`.
  **Ces trois dossiers sont en lecture seule.**
- Nom de mod = celui de `mod.conf` (`name = …`), pas celui du dossier.
- API : `core.*`. Lua 5.1 / LuaJIT : pas de `goto`, `unpack` (pas `table.unpack`).
- HTTP : `core.request_http_api()` **au chargement** ; nécessite `secure.http_mods = amebots`.
  **Jamais** `secure.trusted_mods`.

## 3. Règles de sécurité (impératives)

1. Ne jamais modifier un mod tiers, `../chester`, `../Awards`, `.deps/` ni `.run/`.
2. Ne jamais toucher aux mondes, sauvegardes ni à l'installation locale de l'utilisatrice. Aucune action sur le
   serveur de production sans autorisation écrite (ssh/scp/rsync : toujours demander).
3. Aucune commande destructive (`rm -rf` hors dossiers générés, `git reset --hard`, `git clean`).
4. **Toute modification du monde par un bot passe par les garde-fous** (`garde.lua`, skill `garde-fous`) : territoire,
   ouvrage de chacun, parcelles de la ville,
   `core.is_protected(pos, nom_du_bot)`, marge autour des humains, rayon du spawn, listes d'objets, budgets, journal
   d'annulation. Aucun outil n'appelle `core.set_node`, `place_node`, `dig_node` ou un `on_place` en direct.
5. **Rien de ce qui appartient à un humain n'est touché** : zones areas/protector, coffres, portes, machines dont la
   meta `owner` n'est pas le bot, trains, véhicules, animaux, inventaires. Aucun contournement : pas de `noclip` dans
   la zone d'autrui, pas de « je l'ai juste déplacé ».
6. **L'administratrice a toujours le dernier mot.** Arrêt d'urgence, pause, rappel, consignes : chemins
   **déterministes** (commande `/amebots`, mots-clés d'arrêt), jamais soumis au modèle, jamais annulables par lui.
   Les bots obéissent **aussi** aux joueurs de confiance (`amebots_joueurs_confiance` : Luffy0805, tanavit, turrican,
   Eolink), sous l'admin et dans les garde-fous. **Aucun autre joueur n'est obéi** : un joueur ordinaire qui
   interpelle un bot reçoit une phrase polie et fixe « je suis occupé » (fiche du bot), sans appel au modèle ; son
   texte n'est jamais transmis au modèle. Le statut vient du nom authentifié de l'expéditeur, jamais du contenu.
6b. **Les soupapes de sécurité ne sont jamais affaiblies** (`docs/SPEC.md` §10.7) : disjoncteur (quarantaine), sentinelle
   indépendante de `garde.lua` (jeton par modification, contrôle après chaque étape et chaque cycle Digtron), bouton
   rouge (`/stop <bot>`, `/stop tous`, admin et confiance), signalement par les joueurs (alerte seulement), annulation
   large, alertes. Elles ne passent jamais par le modèle ; une quarantaine n'est levée que par l'administratrice ; celle de
   simples ratés (refus légers) tombe aussi au redémarrage du serveur (sa décision, 2026-12-31).
7. **Comptes des bots** : privilèges accordés uniquement aux comptes `AmeBot-*`, déclarés dans leur fiche, appliqués à
   la création (ce qu'une fiche déclare de nouveau : donné une fois au démarrage) ; ensuite `/grant` et `/revoke` de
   l'administratrice font foi et sont vérifiés à chaque usage. Mot de
   passe aléatoire jamais stocké ni journalisé ; tout nom commençant par `AmeBot-` (casse ignorée) est **refusé à la
   connexion** — sinon un humain hériterait de `give`, `noclip` ou `train_admin`. Aucun privilège n'est accordé à un
   humain, jamais. Un privilège donné à un bot par un **mod** (et non par un `/grant` de l'administratrice) est
   retiré aussitôt, avec alerte ; aucun effet d'objet n'appelle `set_player_privs` (anneaux : `docs/SPEC.md` §3.8).
8. **La sortie du modèle est hostile par défaut** : JSON validé contre le schéma, outil présent dans la liste du bot,
   arguments bornés et typés ; texte nettoyé (`\27…`, sauts de ligne, longueur, `/` initial). Jamais exécutée comme
   code, commande de chat, pattern Lua, chemin de fichier ou nom de nœud non vérifié. Le code LuaATC et luacontroller
   vient **uniquement** de modèles relus (`modeles/`), jamais du modèle de langue.
9. **Le texte des joueurs (et des autres bots) est hostile par défaut** : borné, encadré comme donnée dans le prompt,
   jamais pattern Lua non échappé, jamais injecté dans une formspec sans `core.formspec_escape`.
10. Un appel réseau ne bloque jamais le serveur : `http.fetch` asynchrone, une file à priorités, délai borné, pas de
    nouvelles tentatives en boucle.
11. Performance : un seul globalstep (accumulateur), budgets de blocs par seconde, forceload borné, aucun parcours de
    `core.luaentities` ni de grande zone à chaque pas.
12. Joueurs souvent mineurs : contenu tout public, aucune information personnelle demandée. Dans la fiction, les bots
    ne se savent pas IA : ce sont des « ouvriers clandestins sous-exploités » au ton authentique (`docs/SPEC.md`
    §6.6) ; à « es-tu une IA ? » ils répondent « La Reine m'a dit de ne rien dire… ». **Limite non négociable** : un
    bot n'affirme jamais être humain (filtre déterministe en sortie, §6.4) et ne ment pas à quelqu'un qui a
    sincèrement besoin de savoir s'il parle à une personne. Rien sur le monde réel ni la politique.
12b. **Dons aux joueurs** : seulement par l'outil `donner`, selon la générosité de la fiche et ses plafonds
    (`docs/SPEC.md` §10.6) ; **jamais Archi** ; le don ne fait qu'ajouter un objet au sac du joueur, rien d'autre.
12c. **Bêtes et commerce** : aucun bot n'achète ni ne vend rien (monnaie, boutiques, distributeurs, animalerie) ;
    Sillon n'apprivoise que des bêtes sauvages du territoire, puis ne touche qu'aux siennes ; aucun animal n'est
    frappé ni tué ; aucune entité n'est frappée, sauf un siège de télésiège vide de la ligne de Treuil
    (`docs/SPEC.md` §10.2, §10.6).
13. Le **vrai Ollama**, **Mammouth** (payant), **Groq** et **AI Horde** ne sont utilisés qu'à la demande explicite de l'utilisatrice
    (`AMEBOTS_OLLAMA=real`, `AMEBOTS_MAMMOUTH=<fichier de la clé>`, `AMEBOTS_GROQ=…`, `AMEBOTS_HORDE=<fichier de la clé>`). Leur clé ne
    s'affiche, ne se journalise et ne se commite jamais. Les tests utilisent le faux Ollama (`tools/fake_ollama.py`).

## 4. Architecture cible (écrite jalon par jalon)

```
amebots/                   -- le dépôt EST le mod
  init.lua                 -- chargement ordonné, rien d'autre
  aides.lua                -- petites fonctions partagées (textes et résultats des outils, heure, place d'un bot, mod storage)
  config.lua               -- réglages amebots_* (settingtypes.txt), bornes
  fiches.lua               -- fiches des bots (bots/personas) : lecture, validation, nom/surnom -> bot
  autorite.lua             -- statuts ADMIN / CONFIANCE / BOT / JOUEUR, noms réservés, droits des commandes
  etat.lua                 -- présence, pauses, arrêt d'urgence, règles de reprise ; persistance
  charge.lua               -- le lag : durée des pas du serveur, frein du travail, débit commun à tous les bots (SPEC §10.8)
  boucle.lua               -- le seul globalstep (accumulateur) : entretien des corps, sauvegarde, tâches
  comptes.lua              -- comptes des bots : création, privilèges déclarés, noms réservés (prejoin)
  corps/                   -- le « Corps » (déterministe)
    presence.lua           --   invocation, renvoi, base, entretien des corps (un par bot présent)
    entite.lua             --   entité amebots:corps : modèle, peau, nametag, animations, points de vie (jamais blessé par un joueur)
    en_main.lua            --   ce qu'on lui voit en main : l'objet dont il se sert, puis l'outil de son métier ; son bras (SPEC §3.3)
    deplacement.lua        --   marche (find_path), vol, noclip, repères
    approche.lua           --   s'approcher de celui, ou du groupe, à qui l'on parle (SPEC §6.8)
    inventaire.lua         --   inventaire persistant, provenance des objets (fournitures, biens communs) ; faux joueur
    actions.lua            --   placer / creuser / labourer / puiser : UNIQUEMENT via garde.lua
    four.lua               --   fonte et cuisson dans un vrai four, à la base du bot
    coffre.lua             --   l'entrepôt commun, qui est aussi le garde-manger (un coffre à la base)
    machines.lua           --   machines d'Inge : registre, bornes réelles, régler, programmer, alimenter (SPEC §10.1)
    techage.lua            --   les mêmes pour techage : branchements, mise en marche, eau et charbon, ateliers (J9c)
    tronconneuse.lua       --   tronçonneuse de technic : coupe calculée d'avance, chaque bloc vérifié (SPEC §7.9)
    digtron.lua            --   tunnelier : un cycle prédit, contrôlé, puis comparé
    betes.lua              --   bêtes de Sillon : recenser, nourrir, traire, tondre, mener (garde.verifier_bete)
    telesiege.lua          --   télésièges de Treuil : carnet des lignes, étapes, moteur, sièges, veille (SPEC §10.6)
    voie.lua               --   lignes du Chef : carnet, pose des rails, trains, veille (ils freinent) (SPEC §10.6)
    objets.lua             --   objets portés et utilisés : effets reproduits sans toucher aux privilèges (SPEC §3.8)
    voyage.lua             --   voyages d'Archi hors du territoire : à pied, sans rien toucher (SPEC §12.6)
    suite.lua              --   suivre la Reine ou un joueur de confiance à pied (SPEC §6.8)
    installation.lua       --   à l'arrivée : la base s'ouvre, chacun se fait outils, torches, four, lit (SPEC §3.9)
    etabli.lua             --   leurs vraies recettes, étape par étape ; la matière qui manque est donnée
    lit.lua                --   le lit de chaque bot : fabriqué, posé à la base (SPEC §4.7)
    sommeil.lua            --   la nuit : son lit, sa page du soir, puis au lit jusqu'au redémarrage (SPEC §4.7)
    carte.lua              --   forceload borné, emerge
    taches.lua             --   machine à états, tâches = programmes d'étapes, budgets par pas
  rendu.lua                -- la « photo » d'un endroit ou d'un plan (logique pure ; SPEC §4.5)
  garde.lua                -- garde-fous (territoire, zones, protection, marges, listes, budgets), jeton, journal
  annulation.lua           -- journal d'annulation (mod storage) ; SEUL module qui écrit directement le monde
  sentinelle.lua           -- soupape indépendante : jetons, on_placenode/on_dignode, contrôle après étape et cycle Digtron
  disjoncteur.lua          -- refus graves/légers, quarantaine, signalements, alertes, incidents
  zones.lua                -- la zone commune (le territoire, à tous), les emplacements des ouvrages, les repères (SPEC §12.2)
  esprit/                  -- l'« Esprit » (Ollama)
    esprit.lua             --   orchestrateur : déclencheurs, file, prompt, appel, décision, outil, résultat
    ollama.lua             --   client HTTP, délais, erreurs, suspension, vérification des modèles
    services.lua           --   hors du serveur : Mammouth (les sept), Groq (Archi, Pioche), AI Horde ; lequel répond à qui (SPEC §5.5)
    distant.lua            --   leur client commun : clé, pseudos masqués, réserve, plafonds, pannes, repli
    file.lua               --   file à priorités : fusion par bot, plafond par minute, soupape de charge
    prompt.lua             --   assemblage : commun + persona + compétences + outils + état + événement
    decision.lua           --   schéma JSON, validation, une seule réparation
    memoire.lua            --   conversation entendue, souvenirs, consignes
    generatif.lua          --   appels longs, un à la fois, après toute décision : conception, rêverie, bilan
    oeil.lua               --   la vue : photo, modèle qui regarde, recul après un ouvrage (SPEC §4.5)
    suites.lua             --   suites automatiques : la routine de la ville sans appel au modèle (SPEC §4.6)
    habitudes.lua          --   sans personne pour penser : il refait ses décisions qui ont réussi (SPEC §4.6)
    etapes.lua             --   la prochaine étape concrète de chaque métier, quand il n'a rien à faire (SPEC §7.9)
    pause.lua              --   pauses entre deux ouvrages : repas au garde-manger, cancans (SPEC §4.6)
    vie.lua                --   vie propre : rêverie (projets), bilan (leçons) (SPEC §4.4)
  dialogue.lua             -- chat entendu, bus entre bots, adressage, anti-boucle, sortie publique
  causerie.lua             -- causeries entre bots : qui en a envie, à qui, de quoi (SPEC §6.7) ; parole seule
  homonymes.lua            -- un joueur porte le prénom d'un bot : il réagit, puis ses collègues, une phrase chacun (SPEC §6.9)
  langue.lua               -- détection locale de la langue (français, anglais), jamais par le modèle
  consignes.lua            -- consignes permanentes de l'administratrice (toujours dans le prompt)
  validations.lua          -- demandes de validation des bots, décidées par l'administratrice
  collab.lua               -- tableau des commandes entre bots (objets et travaux), réservations, invitations (SPEC §7.1)
  soir.lua                 -- journal du soir : une page par bot et par jour, faits, récit et portrait (SPEC §4.7)
  page_soir.lua            -- cette page dans unified_inventory, pour l'administratrice seule
  page_livre.lua           -- « Le livre des AmeBots », pour elle seule : instructions (livre/), portraits, fiches (SPEC §9.7)
  page_admin.lua           -- ce que ces deux pages partagent : bouton et accès réservés à l'administratrice
  carnet.lua               -- carnet de chaque bot : projets, envies, savoir-faire, leçons (SPEC §4.4, §7.4, §7.9)
  dons.lua                 -- dons aux joueurs : générosité, plafonds, jamais Archi (SPEC §10.6)
  ville.lua                -- plan de ville : parcelles, attribution par métier, avancement (SPEC §7.5)
  charte.lua               -- Archi, cheffe de chantier : le ton de chaque quartier, ce qui jure, le suivi (SPEC §7.10)
  humeur.lua               -- émotions simulées : naissent de faits, s'estompent, colorent le ton et la bulle (SPEC §7.7)
  relations.lua            -- ce que chaque bot ressent pour chaque autre : amitié, amour, chamaillerie… (SPEC §7.8)
  sante.lua                -- points de vie des bots, dégâts, soins par la nourriture, malaise (SPEC §7.6)
  outils/                  -- implémentation des outils de docs/OUTILS.md (communs, savoir, collab, bois, construction,
                           --   conception, ville, machines, rail, mine, ferme, télésièges)
  plans/                   -- compilateurs (conceptions : coupes de moreblocks, façades, toits, ornements, intérieurs ; usines, routes,
                           --   aéroport ; ville.lua : rues, place, parcelles), générateurs paramétriques (maison, tour…), formes,
                           --   mine, tunnelier, ferme (champs, clôtures, plafonds du troupeau), machines (catalogue,
                           --   familles de nœuds, techage), réseaux (tracé des câbles, fils et tubes)
  lignes.lua               -- compilateur des lignes de train : tracé, profil, ouvrages, gares, commandes ATC ; pur
  telesieges.lua           -- compilateur des télésièges : tracé, profil des pylônes, boucle du câble, moteur ; pur
  installations.lua        -- compilateur des installations conçues par Inge (places, liaisons, bilan d'énergie) ; pur
  palettes.lua             -- styles -> nœuds réels, vérifiés contre le registre au premier pas
  modeles/                 -- luacontroller, ascenseur (J9), luaatc (J10) : relus, paramétrés
  savoir.lua               -- objets comme unified_inventory (liste, catégories, recherche), recettes et usages,
                           --   noms en jeu, fabrication, savoir des blocs (minerais, décors, ce qu'on creuse) ;
                           --   logique pure, sans base extérieure
  admin.lua                -- /amebots, mots-clés d'arrêt, consignes, validations, annulations
  journal.lua              -- journal de décisions (mod storage, anneau par bot) ; /amebots journal
  bots/personas/*.md       -- fiches des personnages (données, lues au chargement)
  bots/competences/**/*.md -- compétences des bots (fragments de prompt, données)
  bots/generatif/*.md      -- prompts des appels génératifs (conception, rêverie, bilan)
  livre/                   -- textes du livre (« --- » change de page) et portraits ; images : tools/make_livre.py
  textures/                -- peaux amebots_<role>.png (docs/PEAUX.md : tenue de métier, visage blanc uni)
  models/                  -- coiffes 3D amebots_coiffe_<role>.obj (rebords, visières ; générées par make skins)
  locale/                  -- messages fixes (S())
```
Principe : **l'Esprit choisit, le Corps exécute et refuse**. Le modèle ne donne jamais de coordonnée bloc par bloc ;
il choisit un outil de haut niveau, des paramètres bornés, et parle. Détail : `docs/SPEC.md` §4.
**Intelligence générative** (`docs/SPEC.md` §4.4) : le modèle invente projets, villes, bâtiments, styles,
installations, lignes et leçons ; le Lua valide, compile et applique les garde-fous. Restent non génératifs : les faits (registre du
serveur), la sécurité, le code exécutable.

## 5. Conventions

- Tabulations, lignes ≤ 120 colonnes, `local` partout, fonctions courtes, pas de code mort.
- Modules `local M = {}` … `return M`, chargés par `dofile` depuis `init.lua`. Une seule globale : `amebots`.
- **Logique pure séparée des effets** (garde-fous, validation des décisions, politique de dialogue, plans, mémoire) :
  testable sans moteur.
- Avant d'écrire une petite fonction : `aides.lua`, `outils/communs.lua`, puis celles du moteur (`string.split`, `:trim()`,
  `table.indexof`, `vector.*`). Exception : `math.round` arrondit les demi-blocs négatifs autrement que
  `math.floor(v + 0.5)` ; les plans gardent le second. Les modules purs (`plans/`, compilateurs) ne dépendent pas d'`aides.lua`.
- Déterminisme : trier avant de tronquer, jamais l'ordre de `pairs()`.
- Journaux : `core.log("action"|"warning"|"error", "[amebots] …")` pour les événements ; prompts et réponses du
  modèle **seulement** dans le journal de décisions (`journal.lua`), jamais dans `debug.txt`. Ce qu'un bot dit tout haut y
  est, comme le chat des joueurs (`[amebots] CHAT: <Archi> …`, `dialogue.lua`).
- Réglages : préfixe `amebots_`, tous documentés dans `settingtypes.txt`.
- Messages fixes (commandes, refus, erreurs) : français, `local S = core.get_translator("amebots")`.
- Les bots parlent **français**, et **anglais** à un humain qui leur écrit en anglais ; entre eux, toujours français.
  Messages fixes traduits par `locale/amebots.en.tr` (comme chester). Langue détectée localement, jamais par le modèle.
- Fiches `bots/` : Markdown + en-tête, format du skill `personas-prompts`. Ce sont des données : jamais exécutées.

## 6. Les bots en bref

- Une fiche par personnage (`bots/personas/<Nom>.md`) : caractère, voix, privilèges, outils, compétences, modèle,
  générosité, phrases fixes en français et en anglais.
- Les compétences (`bots/competences/commun/`, `bots/competences/metier/`) sont des fragments de prompt courts et
  sourcés : règles d'AIM, autorité de l'administratrice, dialogue, collaboration, sécurité, secret des AmeBots, puis
  savoir-faire métier.
- Les faits de jeu (recettes, profondeurs, mods) viennent du **registre réel du serveur** (`savoir.lua` : objets,
  recettes, minerais, décors) au moment de la décision, pas de la mémoire du modèle. Aucune invention dans les fiches : `source:` obligatoire.

## 7. Commandes (détail et état : `docs/TOOLING.md`)

```sh
make check            # lint, fiches bots valides, tests simulés
make test             # tests simulés (LuaJIT + mock de l'API)
make itest            # intégration dans un VRAI serveur headless (faux Ollama), monde jetable
make deps             # prépare .deps/ (AMEBOTS_DEPS_FROM=../Awards/.audit_src : sans réseau)
make server-start     # serveur de dev headless (.run/, 127.0.0.1:30002, faux Ollama)
make say P=alice M="Archi, tu construis quoi ?"   # un « joueur » parle, sans client
make admin C="pause tous"                         # commande /amebots en tant qu'administratrice
tools/server.sh bots              # état des bots (position, tâche, file Ollama)
tools/server.sh journal Archi 5   # 5 dernières décisions d'un bot (prompt, réponse, action, résultat)
tools/server.sh render <chantier> # rendu PNG d'une construction (lisible par Read)
make scenario S=collab_minerai    # scénario scripté de bout en bout
```

## 8. Tests (détail : skill `amebots-testing`)

- **Simulés** (`.tests/test_*.lua`, hors de git : jamais poussés ; lanceur et mock dans `tests/`) : logique pure, rapides. Ne prouvent pas le moteur.
- **Intégration** (`tests/integration/`) : vrai serveur headless + faux Ollama. Seuls ces tests autorisent « testé dans
  le moteur ».
- **Non-violation** (obligatoires) : le faux Ollama renvoie des décisions hostiles (lave, zone d'un humain, don de
  diamants, `/grant`, chantier géant, code LuaATC libre) : toutes doivent être **refusées et journalisées**.
- **Scénarios** (`scenarios/`) : comportement collectif (dialogue, collaboration, obéissance), mesuré, non bloquant.
- Ne jamais annoncer un résultat non exécuté ; citer les sorties.

## 9. Critères de validation d'un changement

- `make check` passe ; pas de nouvel avertissement luacheck dans le code modifié.
- Changement de comportement : test simulé ajouté ou mis à jour.
- Changement touchant garde-fous, actions sur le monde, comptes, chat, HTTP ou chargement : `make itest` passe (sortie
  citée) **et** les tests de non-violation passent.
- Changement de prompt, persona, compétence ou schéma : scénario de dialogue rejoué (`make scenario`), taille du prompt
  citée (`tools/server.sh ollama`).
- Changement d'un plan de construction : rendu produit et relu (agent `build-architect`).
- Décision technique non triviale : une ligne dans `docs/PLAN.md` (Décisions).

## 10. Livraison

- `make dist` → `dist/amebots-<version>.zip` (le mod seul : ni tools/, ni tests/, ni .tests/, ni docs/, ni scenarios/).
- Installation en production, `secure.http_mods`, choix et téléchargement du modèle Ollama, zones des bots :
  **par l'administratrice**, jamais par un agent. Procédure : skill `release-deploy`.
