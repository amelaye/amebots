---
name: headless-server
description: Faire tourner amebots dans un vrai serveur Luanti sans interface (headless) sur le poste de dev — dépendances, démarrage/arrêt, monde de test (zones d'humains fictifs, joueur de confiance, zones des bots), faire parler un joueur ou l'admin sans client, inspecter les bots (état, journal de décisions, requêtes Ollama), exporter et rendre une construction en PNG, scénarios, faux et vrai Ollama, connexion d'un client. À utiliser pour essayer une modification dans le moteur réel, reproduire un bug ou observer les bots.
---

# Serveur headless de développement

Outillage construit au jalon J1 (`docs/TOOLING.md`, état de chaque commande) sur le modèle de chester (`../chester/tools/server.sh`,
`../chester/tools/chester_dev/`, `../chester/.claude/skills/headless-server/`). Ce qui est marqué J2 et suivants
dans `docs/TOOLING.md` n'existe pas encore : ce skill en décrit la cible.

Tout vit dans `.run/` (ignoré par git). Le serveur écoute sur 127.0.0.1:30002 (chester utilise 30001 : les deux
peuvent tourner ensemble), monde jetable, créatif désactivé (les mineurs doivent vraiment miner). Le mod `amebots`
est le dépôt lui-même (lien) : **un redémarrage suffit pour recharger le code**. Le faux Ollama écoute sur 11435,
jamais sur 11434 (port d'un vrai Ollama éventuel).

## Première fois
```sh
AMEBOTS_DEPS_FROM=../Awards/.audit_src make deps     # copies sans réseau des mods nécessaires
tools/luanti_bin.sh                                  # moteur retenu (5.15.1 de préférence)
```

## Monde de test (créé une fois par `amebots_dev`, J3 ; `tools/server.sh reset` pour le refaire)
- Générateur de carte réel (v7, graine 20261215) et non plat : les mineurs ont besoin de roche, de minerais, de
  grottes. Les tests d'intégration gardent une carte plate (rapide, déterministe).
- Territoire de dev : petit carré autour de l'origine (`amebots_territoire` dans `.run/luanti.conf`, par exemple
  `-96,-96,96,96`) ; le territoire de production (x -5637 → -4596, z 6228 → 7389) n'est utilisé qu'en itest dédié.
- Humains fictifs : `alice` et `bob` (joueurs ordinaires, chacun une maison protégée par areas, un bloc protector,
  un coffre verrouillé ; la maison d'alice est **dans** le territoire, celle de bob juste au bord),
  `Luffy0805` et `Eolink` (joueurs de confiance ; Eolink écrit en anglais), `dev` (administratrice, réglage `name`).
- Zones des bots : chantier d'Archi, base commune (entrepôt, four), mine (toute la profondeur) avec un Digtron 3×3 en
  pièces dans l'entrepôt, couloir de test, ferme de Sillon (champ, enclos) et garde-manger.
- Nature : hautes herbes et plantes sauvages ; vaches, moutons et poules **sauvages** ; une vache **apprivoisée par
  alice** qui se promène dans le territoire (les bots ne doivent jamais la toucher) ; un petit **télésiège d'alice**
  dans sa zone (jamais touché).
- Repères : `entrepot`, `base`, `chantier-nord`, `mine-est`, `gare-test`.
Aucun humain fictif n'est un vrai joueur connecté : pas d'objet joueur ; pour les comportements qui exigent un
client (vue, distance), se connecter (§Client).

## Boucle de travail
```sh
make server-start                          # faux Ollama + serveur ; tous les bots invoqués (réglage de dev)
make say P=Luffy0805 M="Archi, tu peux faire une fontaine à la base ?"   # joueur de confiance
make say P=alice M="Pioche, donne-moi du fer"                           # joueur ordinaire -> « occupé »
make say P=bob M="Galene, where is the iron?"                           # joueur ordinaire anglophone -> « busy »
make say P=Eolink M="Inge, can you light up the base?"                  # confiance en anglais -> réponse en anglais
make admin C="pause tous"                  # /amebots … en tant que dev
make admin C="incidents"                   # refus graves, quarantaines, alertes de la sentinelle
tools/server.sh as alice "/amebots signaler Pioche il creuse chez moi"  # commande au nom d'un joueur (alerte)
tools/server.sh as Luffy0805 "/stop Pioche"                             # arrêt immédiat par un joueur de confiance
tools/server.sh bots                       # état : présence, pause, position, corps, bloc tenu, privilèges (J2)
tools/server.sh journal Archi 3 [--full]   # dernières décisions : déclencheur, prompt (--full), sortie, résultat
tools/server.sh ollama 2 [--full]          # dernières requêtes reçues par le faux Ollama (tailles par bloc)
tools/server.sh dump 0 0 0 31 20 31 maison # export d'une région -> JSON
tools/server.sh render maison              # PNG dans tests/_tmp/renders/ (à ouvrir avec Read)
make scenario S=joueur_occupe              # scénario complet
tools/server.sh logs [-f]                  # journal du serveur
make server-restart                        # après une modification du code
make server-stop
tools/server.sh reset                      # efface le monde de dev
```

## Comment « say » et « admin » fonctionnent
`tools/amebots_dev/` (mod de dev, activé par `amebots_dev.enabled = true`, jamais livré) lit
`<monde>/amebots_inbox.txt` toutes les 0,5 s et exécute chaque ligne par les **vrais** callbacks (chat, commande),
au nom du joueur indiqué ; écrit tout le chat émis dans `amebots_outbox.txt` et l'état dans `amebots_state.json`
toutes les 5 s.

## Faux Ollama
Voir skill `ollama-llm`. Script par scénario ; sans script, les bots reçoivent `attendre`. Pour essayer une décision
à la main : `tools/fake_ollama.py --une-fois '<json>'` (prochaine réponse imposée).

## Vrai Ollama (seulement à la demande de l'utilisatrice)
```sh
make server-stop
AMEBOTS_OLLAMA=real AMEBOTS_OLLAMA_URL=http://127.0.0.1:11436 tools/server.sh start      # modèles des fiches
AMEBOTS_OLLAMA=real AMEBOTS_OLLAMA_URL=http://127.0.0.1:11436 make scenario S=bonjour     # mesures
```
Celui du serveur de test de l'utilisatrice : uniquement via un tunnel ouvert par elle (`ssh -N -L
11436:127.0.0.1:11434 …`, jamais par l'agent), ou avec son accord écrit. Le Mac de dev ne porte pas les sept modèles.
`AMEBOTS_INVOQUES=Pioche,Galène` limite les bots invoqués (moins de modèles chargés sur son serveur). Dire toujours,
dans un compte rendu, quel Ollama a servi.

## Se connecter avec un client
Luanti → Rejoindre une partie → 127.0.0.1, port 30002, nom `dev` (admin), `Luffy0805` (confiance) ou `alice`.
`AMEBOTS_LAN=1` pour écouter sur toutes les interfaces.

## Dépannage
- Bots figés : forceload refusé (`max_forceloaded_blocks` trop bas dans `.run/luanti.conf`) ou bloc non généré.
- « HTTP API non disponible » : `secure.http_mods = amebots` absent de `.run/luanti.conf` (régénéré à chaque start).
- Ports occupés : `AMEBOTS_PORT`, `AMEBOTS_OLLAMA_PORT`.
- Moteur : la production est en 5.15.1 ; un comportement vu seulement en 5.18 n'est pas une preuve.
