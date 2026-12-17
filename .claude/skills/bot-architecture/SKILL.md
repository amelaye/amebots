---
name: bot-architecture
description: Architecture interne des AmeBots — séparation Esprit (Ollama) / Corps (Lua), machine à états, tâches en étapes et budgets par pas, déclencheurs, assemblage du prompt, mémoire (conversation, souvenirs, consignes), dialogue (bus, adressage, statuts ADMIN/CONFIANCE/JOUEUR/BOT, anti-boucle), collaboration (commandes, livraisons, projets), persistance. À utiliser pour concevoir ou modifier un module du mod, ou pour comprendre où placer une responsabilité.
---

# Architecture des AmeBots

Référence fonctionnelle : `docs/SPEC.md`. Arborescence cible : `CLAUDE.md` §4.

## Le principe
**L'Esprit choisit, le Corps exécute et refuse.** Le modèle ne produit que : une pensée, une phrase, une action de
haut niveau, un souvenir. Tout ce qui touche au monde est du Lua déterministe et testable.

| Question | Réponse |
|---|---|
| Où vit une règle de sécurité ? | `garde.lua` (jamais dans un prompt seulement) |
| Où vit un savoir-faire (« torches tous les 8 blocs ») ? | dans le programme de tâche de l'outil (Lua) **et** dans la compétence (pour que le modèle le comprenne) |
| Où vit un fait de jeu (recette, profondeur) ? | registre réel / chester, fourni au moment de la décision |
| Où vit le caractère ? | fiche `bots/personas/` |
| Où vit une décision d'autorité (stop, pause, occupé) ? | `admin.lua` / `dialogue.lua`, déterministe, **avant** la file |
| Où vit la détection d'un comportement anormal ? | `disjoncteur.lua` (refus répétés → quarantaine) et `sentinelle.lua` (modification sans jeton) — jamais dans `garde.lua` ni dans le modèle |
| Où vit le choix du modèle d'un bot ? | champ `ollama:` de sa fiche (un modèle différent par bot, exigence) ; avant lui, les réglages `amebots_ollama_modele_<surnom>` puis `_grand` / `_petit` (selon `modele:`) ; calculé une fois au chargement (`config.modeles` → `amebots.cfg.modeles`) |

## Flux d'un événement
1. **Source** : chat (`dialogue.lua`), bus des bots, fin/échec de tâche (`corps/taches.lua`), commande reçue
   (`collab.lua`), minuterie, commande `/amebots`.
2. **Filtres déterministes** : statut de l'expéditeur (ADMIN / CONFIANCE / JOUEUR / BOT) ; mots-clés d'arrêt ;
   joueur ordinaire → phrase « occupé » fixe et **fin** ; budgets de parole ; fil entre bots clos ?
3. **File** (`esprit/ollama.lua`) : priorité, fusion par bot, plafonds.
4. **Prompt** (`esprit/prompt.lua`) : blocs dans l'ordre fixe de SPEC §4.3 (commun → persona → outils → compétences
   métier → variable), chacun borné, tri avant troncature ; requête envoyée au modèle du bot (le sien, SPEC §5.4).
5. **Décision** (`esprit/decision.lua`) : décodage, schéma, outil permis, arguments → une réparation au plus.
6. **Effets** : `dire` → `dialogue.lua` (nettoyage, budgets, chat + bus) ; `action` → outil (`outils/*`) → tâche ;
   `memoire` → `esprit/memoire.lua`.
7. **Résultat** → actions récentes + journal de décisions ; tâche longue → événement à la fin.

## Appels génératifs (SPEC §4.4) — `esprit/generatif.lua`
En plus des **décisions**, quatre sortes d'appels longs, chacun avec son schéma JSON, son budget de sortie et la
priorité 4 (jamais pendant un échange avec l'admin ou un joueur de confiance) :
| Appel | Déclenché par | Sortie | Stockage |
|---|---|---|---|
| conception de bâtiment | outil `concevoir_batiment` (Archi) | programme architectural (OUTILS §5.3) | carnet d'Archi |
| conception d'installation | outil `concevoir_installation` (Inge) | graphe d'installation (OUTILS §6) | carnet d'Inge |
| conception de ville | outil `concevoir_ville` (Archi, souvent après une rêverie) | programme urbain (OUTILS §5.4) | plan de ville (`ville.lua`) |
| rêverie | invocation, puis une fois par jour de jeu | 1–3 projets personnels | carnet de projets |
| bilan | fin d'une tâche longue | 0–1 leçon (≤ 160 car.) | carnet de leçons (30 max) |
Le résultat d'un appel génératif n'agit jamais seul : il est validé, compilé, puis exécuté par des outils qui passent
par les garde-fous. Les carnets sont des données (jamais exécutées), bornées, effaçables par l'admin.

## Corps : machine à états
`veille` ↔ `inactif` → `deplacement` → `tache` → `inactif` ; `attente` (livraison, validation) ; `pause` (admin ou
confiance : `/stop`, `/amebots pause`, mots-clés) ; `quarantaine` (disjoncteur ou sentinelle : retour à la base, aucun appel, seule l'admin
en sort) ; `arret` (stop global, seule l'admin en sort). Toute transition est journalisée (niveau action, résumé).
- Une **tâche** = `{ outil, etapes = { … }, index, budget, chantier_id, debut }`. Une étape = une action atomique
  (aller à, placer, creuser, poser une torche…) qui passe par `garde.verifier`. Le programme est calculé **à
  l'avance** quand c'est possible (plan compilé) pour être testable sans moteur.
- Globalstep unique : accumulateur ; chaque bot avance toutes les 0,25 s, dans la limite de son budget de blocs.
- Reprise après redémarrage : la tâche en cours et son index sont sauvegardés ; à la reprise, les étapes déjà faites
  sont revérifiées (le monde a pu changer).

## Mémoire et persistance
| Clé mod storage | Contenu |
|---|---|
| `bot:<nom>:etat` | position, état, tâche (sérialisée), base |
| `bot:<nom>:inv` | inventaire |
| `bot:<nom>:souvenirs` | ≤ 60 souvenirs |
| `consignes` | par bot et pour tous |
| `zones`, `reperes` | zones allouées, repères |
| `commandes`, `projets`, `validations` | collaboration et autorité |
| `chantiers` | emprise, style, bot, journal d'annulation (ou fichier dans le monde s'il est gros) |
Écritures groupées (fin de tâche, toutes les 60 s, à l'arrêt du serveur `register_on_shutdown`).

## Dialogue
- Statut de l'expéditeur : `admin.statut(nom)` → `ADMIN` (privilège `server` ou `amebots_admins`), `CONFIANCE`
  (`amebots_joueurs_confiance`, comparaison exacte), `BOT` (comptes `AmeBot-*` gérés par le mod), sinon `JOUEUR`.
- Joueur ordinaire : seul le **fait** d'interpeller est utilisé (phrase `## Occupé` ou `## Occupé (en)` de la fiche
  selon la langue détectée, limite par joueur) ; son texte n'est ni stocké ni transmis.
- Langue (`langue.lua`, ou le module de chester via son API) : détection locale sur le texte, puis langue du client,
  puis français ; l'événement d'une décision porte « LANGUE : anglais » quand il le faut. Entre bots : français.
- Joueurs proches : le bloc « état » donne les **noms** des joueurs connectés à proximité (jamais leur texte) ; c'est
  ce qui permet un don spontané selon le caractère.
- Anti-boucle entre bots : fil = paire de bots + sujet ; compteur d'échanges ; clos après
  `amebots_max_echanges_entre_bots`. Un bot ne répond jamais à une phrase de bot qui ne l'interpelle pas.
- « Les bots » : un seul répondant (score métier, puis tour de rôle).

## Collaboration
Le tableau des commandes est la **coordination** ; le chat est la **mise en scène**. Une commande acceptée crée un
souvenir chez les deux bots et un rappel dans leurs prompts jusqu'à livraison. Les commandes de travaux exigent que
le lieu soit dans une zone du destinataire (sinon refus déterministe avec la raison).

**Santé** (`sante.lua`, SPEC §7.6) : pas de faim. Points de vie (compteur du mod), dégâts de l'environnement et
des bêtes, jamais des joueurs ; soin **automatique** sous le seuil (ce qu'il porte, sinon le garde-manger en
passant à la base), jamais d'appel au modèle ; ligne d'état quand il est blessé ; malaise à 0 (réveil à la base,
inventaire gardé) ; aucun effet sur les soupapes, l'autorité ni les garde-fous.

**Ville** (`ville.lua`, SPEC §7.5) : le plan de ville est la mémoire longue commune. Il entre dans chaque prompt par
une seule ligne d'état (nom, avancement, parcelle proposée au bot pour son métier) ; le bot reste libre de choisir.
Prendre une parcelle en fait une zone de travail du bot pour `garde.lua` ; terminer est vérifié par le Corps.

## Ajouter un bot
Une fiche `bots/personas/<Nom>.md`, une peau `textures/amebots_<role>.png`, un éventuel métier (compétences +
outils) : aucun code propre à un bot hors de `outils/` et des listes de la fiche.
