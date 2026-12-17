---
name: release-deploy
description: Préparer une livraison d'amebots (vérifications, archive, notes de version) et rédiger la procédure que l'administratrice applique en production (service Ollama sur le Xeon sans GPU, un modèle Ollama par bot, réglages minetest.conf, territoire, forceload, invocation progressive, soupapes, retour arrière). À utiliser avant de livrer une version ou pour rédiger les instructions d'installation.
---

# Livraison

## Avant de livrer (agent)
1. `make check` et `make itest` passent (sorties dans le compte rendu) ; **tous** les tests de non-violation et de
   soupapes (disjoncteur, sentinelle, Digtron) passent.
2. Scénarios bloquants passés : `joueur_occupe`, `arret_urgence`, `recadrage`, `injection_joueur`, `boucle_bots`,
   `quarantaine`, `digtron_tunnel`.
3. Revue `security-reviewer` faite (aucun point critique ouvert) ; `docs/PLAN.md` à jour (bugs, décisions).
4. `mod.conf` : `version` incrémentée, `depends` (`default`, `player_api`, `fakelib`) et `optional_depends` exacts
   (dont `digtron`), `min_minetest_version = 5.15`.
5. `settingtypes.txt` : tous les réglages `amebots_*` documentés, valeurs de production prudentes
   (`amebots_invoques_au_demarrage` vide ; `amebots_actif_sans_joueur = true`, décision Q9) ; `locale/amebots.en.tr`
   complet (réponses aux anglophones).
6. Fiches `bots/` valides (`tools/check_bots.py`), mods cachés absents des textes.
7. `make dist` → `dist/amebots-<version>.zip` ; `unzip -l` : pas de `tools/`, `tests/`, `docs/`, `scenarios/`,
   `.deps/`, `.run/`, ni le mod de dev `amebots_dev`.
8. Notes de version (CHANGELOG.md) : comportements visibles, réglages nouveaux ou renommés.

## Serveur de test d'abord (Q20)
Chaque version passe d'abord sur le **serveur de test de l'administratrice**, avec la même procédure qu'en
production (ci-dessous) : c'est là qu'on regarde la première ville naître sans instruction (`/amebots ville voir`,
rendu vu de dessus), la ferme de Sillon (des vaches, moutons, poules ou lapins **sauvages** apparaissent-ils dans
le territoire ? `mobs_spawn`, réglages `mobs_animal.*` — Q23), le premier télésiège de Treuil (le correctif local `minerland_fix_powerg` change-t-il la motorisation ?), la charge
d'Ollama et les incidents, plusieurs jours si possible. L'agent rédige la liste de
ce qu'il faut observer ; l'administratrice installe et juge.

## Installation en production (administratrice uniquement — jamais un agent)
Machine : Xeon E3-1270 v6 (4c/8t), 64 Go, HDD, sans GPU ; Ollama partage le processeur avec Luanti.

1. **Ollama** (service systemd, surcharge `systemctl edit ollama`) :
   ```
   [Service]
   Environment="OLLAMA_HOST=127.0.0.1:11434"
   Environment="OLLAMA_NUM_PARALLEL=1"        # un modèle par bot : un emplacement de cache par modèle suffit
   Environment="OLLAMA_MAX_LOADED_MODELS=7"   # les sept modèles (un par bot) restent chargés, ~30 Go
   Environment="OLLAMA_KEEP_ALIVE=-1"         # jamais déchargés (rechargement lent depuis le HDD)
   Nice=10                                    # Luanti reste prioritaire
   IOSchedulingClass=idle
   ```
   Télécharger le modèle de chaque bot (champ `ollama:` des fiches, un différent par bot ; Ollama ≥ 0.13.1 pour
   `ministral-3`) :
   ```
   ollama pull ministral-3:8b                  # Archi
   ollama pull granite3.3:8b                   # Inge
   ollama pull phi4-mini:3.8b                  # le Chef
   ollama pull llama3.2:3b                     # Pioche
   ollama pull gemma3:4b                       # Galène
   ollama pull ministral-3:3b                  # Sillon
   ollama pull qwen3:4b-instruct-2507-q4_K_M   # Treuil
   ```
   `ollama list` les affiche ; `curl http://127.0.0.1:11434/api/tags` répond.
2. Copier l'archive dans `/home/minetest/luanti5_15_1/mods/amebots/` ; activer `amebots` (et `fakelib` s'il ne l'est
   pas) dans `world.mt`.
3. `minetest.conf` :
   ```
   secure.http_mods = amebots          # ajouter à la liste existante (chester y est déjà)
   max_forceloaded_blocks = 32         # les bots maintiennent leur bloc et leur chantier chargés
   # modèles : ceux des fiches (un par bot). Ne PAS régler amebots_ollama_modele_grand / _petit (ils imposeraient
   # un même modèle à tout un gabarit). Facultatif, remplacer le modèle d'un bot : amebots_ollama_modele_treuil = …
   # (archi, inge, treuil, le_chef, pioche, galene, sillon) ; ce modèle doit aussi être téléchargé (ollama pull) ;
   # /amebots status montre le modèle de chacun
   amebots_admins = amelaye
   amebots_joueurs_confiance = Luffy0805,tanavit,turrican,Eolink   # casse exacte
   amebots_territoire = -5216,6709,-5017,6908                     # carré d'essai (étape 5), puis -5637,6228,-4596,7389
   ```
   Ne **pas** mettre amebots dans `secure.trusted_mods`.
   Au premier démarrage, amebots crée la zone areas « Territoire des AmeBots » (une par bot, `/list_areas`) : les
   joueurs n'y construisent plus. Une zone de joueur déjà présente dedans déclenche une alerte (à régler avant de
   continuer). Pour l'éviter : `amebots_territoire_areas = false`.
4. Redémarrer ; journal : `[amebots] … chargé`, territoire, modèles trouvés, aucune erreur `[amebots]`.
5. **Mise en service prudente** (Q16 : oui) : pour les premiers jours, carré d'essai de 200 × 200 au centre du
   territoire, `amebots_territoire = -5216,6709,-5017,6908` ; puis territoire complet
   `amebots_territoire = -5637,6228,-4596,7389` et redémarrage. Aucune construction de joueur dans le territoire au
   2026-12-15 (Q15).
6. En jeu : `/amebots status` ; créer la base commune (`/amebots zone …` ou repère `base`).
7. **Invocation progressive** : un bot d'abord (Pioche, dans sa mine), observer une soirée (`/amebots incidents`,
   lag du serveur pendant ses décisions), puis les autres. `/stop <bot>` (ou `/stop tous`) à portée de main ;
   Luffy0805, tanavit, turrican et Eolink savent aussi l'utiliser ; les autres joueurs peuvent `/amebots signaler`
   (simple alerte).

## Retour arrière
`/amebots stop`, puis `amebots_actif = false` et redémarrage (le mod se charge sans rien faire), ou retrait de
`amebots` de `world.mt`. Les chantiers restent en place ; avant de retirer le mod, `/amebots annuler <bot> <minutes>`
ou `/amebots annuler_chantier` défait ce qu'il faut. Les comptes `AmeBot-*` restent dans la base d'authentification
(sans mot de passe connu) ; l'administratrice peut révoquer leurs privilèges (`/revoke AmeBot-Builder1 all`).
