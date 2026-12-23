# AmeBots — commandes de développement (détail : docs/TOOLING.md).
.PHONY: help check lint bots i18n skins skins-check fake-check test itest itest-parties deps server-start server-stop server-restart server-status \
	server-logs say admin scenario scenarios-j5 fake-ollama clean

help:            ## liste des commandes
	@grep -E '^[a-z-]+:.*##' Makefile | sed 's/:.*## /	/'

check: lint bots i18n skins-check fake-check test ## sans moteur : lint, fiches, traductions, peaux, faux Ollama, tests simulés

lint:            ## luacheck (ou syntaxe LuaJIT si absent)
	@./tools/lint.sh

bots:            ## fiches des bots et configuration Claude Code (hook, bloc commun, outils, compétences)
	@python3 -I tools/check_bots.py

i18n:            ## messages fixes traduits (locale/amebots.en.tr à jour) ; sans --check : met à jour le modèle
	@python3 -I tools/i18n.py --check

skins:           ## (re)dessine les peaux et les coiffes 3D (textures/, models/) ; aperçus dans tests/_tmp/peaux/
	@python3 -I tools/make_skins.py

skins-check:     ## contrôle peaux et coiffes 3D livrées (visage blanc uni, zones de peau, couleurs, = générées)
	@python3 -I tools/make_skins.py --check

fake-check:      ## autotest du faux Ollama (contrat de l'API, mots magiques, script)
	@python3 -I tests/fake_ollama_check.py

test:            ## tests simulés (LuaJIT + mock de l'API) ; un seul fichier : luajit tests/run.lua load
	@luajit tests/run.lua

itest:           ## test d'intégration dans un VRAI serveur Luanti headless (faux Ollama, monde jetable)
	@./tests/integration/run.sh

itest-parties:   ## les mêmes étapes d'intégration en 5 serveurs lancés en même temps (deux fois plus court)
	@./tests/integration/parties.sh

deps:            ## prépare .deps/ (jeu, socle de mods, moteur) — voir tools/fetch_deps.sh
	@./tools/fetch_deps.sh

server-start:    ## démarre le serveur de dev headless (.run/, 127.0.0.1:30002, faux Ollama)
	@./tools/server.sh start

server-stop:     ## arrête le serveur de dev
	@./tools/server.sh stop

server-restart:  ## redémarre le serveur de dev (recharge le code du mod)
	@./tools/server.sh restart

server-status:   ## état du serveur de dev et du faux Ollama
	@./tools/server.sh status

server-logs:     ## dernières lignes du journal du serveur de dev
	@./tools/server.sh logs

say:             ## un joueur parle : make say P=alice M="Archi, tu construis quoi ?"
	@./tools/server.sh say "$(P)" "$(M)"

admin:           ## commande /amebots en tant qu'administratrice : make admin C="pause tous"
	@./tools/server.sh admin "$(C)"

scenario:        ## scénario sur le serveur de dev (efface le monde de dev) : make scenario S=joueur_occupe
	@python3 -I tools/scenario.py "$(S)"

scenarios-j5:    ## les scénarios du jalon J5, l'un après l'autre (rapports dans tests/_tmp/scenarios/)
	@for s in bonjour joueur_occupe ordre_confiance boucle_bots recadrage; do \
		python3 -I tools/scenario.py $$s > /dev/null 2>&1; c=$$?; \
		if [ $$c -eq 0 ]; then echo "$$s : réussi"; else echo "$$s : $$c échec(s)"; fi; done

fake-ollama:     ## lance le faux Ollama seul au premier plan (port 11435)
	@mkdir -p tests/_tmp
	@python3 -I tools/fake_ollama.py --port 11435 --log tests/_tmp/fake_ollama.jsonl

clean:           ## supprime les fichiers temporaires de test (jamais .run/ ni .deps/)
	@rm -r dist tests/_tmp 2>/dev/null || true
