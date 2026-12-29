#!/bin/sh
# Serveur Luanti de DÉVELOPPEMENT, headless, pour amebots. Tout vit dans .run/ (ignoré par git).
#
#   tools/server.sh start                 démarre le faux Ollama puis le serveur (carte v7, port 30002)
#   tools/server.sh stop                  arrêt propre (SIGTERM, le moteur sauvegarde)
#   tools/server.sh restart               recharge le code du mod (Luanti ne recharge pas les mods à chaud)
#   tools/server.sh status                état du serveur et du faux Ollama
#   tools/server.sh logs [-f]             journal du serveur (50 dernières lignes, ou suivi continu)
#   tools/server.sh say <joueur> "texte"  un joueur parle (ou tape « /commande ») ; affiche le chat qui suit
#   tools/server.sh admin "commande"      l'administratrice « dev » tape « /amebots <commande> »
#   tools/server.sh as <joueur> "/cmd …"  synonyme de say, pour une commande tapée par un joueur
#   tools/server.sh bots                  état des bots (présence, pause, position, corps, bloc tenu, privilèges)
#   tools/server.sh ollama [N] [--full]   dernières requêtes reçues par le faux Ollama (prompt, réponse)
#   tools/server.sh journal <bot> [N] [--full]  N dernières décisions d'un bot (événement, décision, résultat ;
#                                         --full : prompts et sorties brutes)
#   tools/server.sh items [motif]         objets réellement enregistrés (nom, description), filtrés par motif
#   tools/server.sh reset                 arrête le serveur et efface le monde de dev (.run/user/worlds/dev)
#
# Variables :
#   AMEBOTS_OLLAMA=fake|real   fake (défaut) : faux Ollama local ; real : vrai Ollama, SEULEMENT à la demande de
#                              l'utilisatrice (CLAUDE.md §3.13), à AMEBOTS_OLLAMA_URL (défaut 127.0.0.1:11434)
#   AMEBOTS_MODELE_GRAND, AMEBOTS_MODELE_PETIT   mode real seulement : modèle imposé à tout un gabarit ; vides,
#                              chaque bot prend le modèle de sa fiche (champ ollama:)
#   AMEBOTS_MODELES=pioche=qwen2.5:3b,archi=mistral:7b-instruct   mode real seulement : modèle imposé à un bot
#                              (clé = surnom sans accent ni espace : archi, inge, treuil, le_chef, pioche, galene, sillon)
#   AMEBOTS_MAMMOUTH=fichier   mode real seulement : fichier qui contient la clé Mammouth (les sept bots, SPEC §5.5)
#   AMEBOTS_GROQ=fichier       mode real seulement : fichier qui contient la clé Groq (Archi et Pioche, SPEC §5.5)
#   AMEBOTS_OLLAMA_SCRIPT=…    règles de réponse du faux Ollama (JSON, voir tools/fake_ollama.py)
#   AMEBOTS_BASE=8,7,0         base des bots (scénarios : champ « base »)
#   AMEBOTS_TERRITOIRE=-96,-96,96,96   leur territoire (x1,z1,x2,z2) ; herbe et légumes sauvages vers 88,16,92
#   AMEBOTS_GROQ_INTERVALLE=10 minutes entre deux décisions chez Groq (0 : aucune attente) ; AMEBOTS_GROQ_APPELS=40 par jour et par bot
#   AMEBOTS_REFLEXION=300      secondes entre deux réflexions d'un bot inactif
#   AMEBOTS_INVOQUES=tous      bots invoqués au démarrage (surnoms ou comptes, séparés par des virgules)
#   AMEBOTS_ATELIER=1          mods de métier d'Inge en plus (tools/mods_inge.sh), sur un monde neuf (reset)
#   AMEBOTS_TECHAGE=1          avec AMEBOTS_ATELIER=1 : techage en plus
#   AMEBOTS_TELESIEGE=1        mods de métier de Treuil et d'Inge (tools/mods_treuil.sh), sur un monde neuf (reset)
#   AMEBOTS_RAIL=1             mods de métier du Chef : advtrains, basic_trains (tools/mods_rail.sh), monde neuf aussi
#   AMEBOTS_MACHINES=12        machines par zone au plus
#   AMEBOTS_PORT=30002         port UDP du serveur (chester utilise 30001)
#   AMEBOTS_OLLAMA_PORT=11435  port du faux Ollama (jamais 11434)
#   AMEBOTS_LAN=1              écoute sur toutes les interfaces (sinon 127.0.0.1)
#   AMEBOTS_ATTENTE=5          secondes d'affichage du chat après say / admin
#   LUANTI_BIN=…               moteur à utiliser (voir tools/luanti_bin.sh)
# Joueurs du monde de dev : dev (administratrice), Luffy0805 et Eolink (confiance), alice et bob (ordinaires).
# Carte réelle (v7, graine fixe) : les mineurs ont besoin de roche, de minerais et de grottes.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
RUN="$ROOT/.run"
USERDIR="$RUN/user"
WORLD="$USERDIR/worlds/dev"
CONF="$RUN/luanti.conf"
LOG="$RUN/server.log"
OLLAMA_LOG="$RUN/fake_ollama.jsonl"
PORT=${AMEBOTS_PORT:-30002}
OLLAMA_PORT=${AMEBOTS_OLLAMA_PORT:-11435}
MODE=${AMEBOTS_OLLAMA:-fake}
RELAIS_PORT=11499 # tools/relais.py

is_running() { # <fichier pid>
	[ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null
}

prepare() {
	[ -d "$ROOT/.deps/games/minetest" ] || { echo "dépendances absentes : make deps"; exit 1; }
	mkdir -p "$USERDIR/games" "$WORLD/worldmods"
	[ -e "$USERDIR/games/minetest" ] || ln -s "$ROOT/.deps/games/minetest" "$USERDIR/games/minetest"
	# mods du monde : amebots (le dépôt lui-même), l'outil amebots_dev, et tout .deps/mods/*
	for link in "$WORLD"/worldmods/*; do [ -L "$link" ] && rm "$link"; done
	ln -s "$ROOT" "$WORLD/worldmods/amebots"
	ln -s "$ROOT/tools/amebots_dev" "$WORLD/worldmods/amebots_dev"
	for m in "$ROOT"/.deps/mods/*; do
		[ -d "$m" ] && ln -s "$m" "$WORLD/worldmods/$(basename "$m")"
	done
	# Digtron (J7), farming redo et bêtes (J7b) : lus dans ../Awards/.audit_src s'ils ne sont pas dans .deps (comme
	# tests/integration/run.sh)
	for m in digtron farming mobs mobs_animal; do
		if [ ! -d "$ROOT/.deps/mods/$m" ] && [ -d "$ROOT/../Awards/.audit_src/$m" ]; then
			ln -s "$ROOT/../Awards/.audit_src/$m" "$WORLD/worldmods/$m"
		fi
	done
	# mods de métier d'Inge (technic, mesecons, digilines, pipeworks, celevator, laptop) : seulement à la demande, leurs
	# minerais changeraient la carte des autres scénarios
	[ "${AMEBOTS_ATELIER:-0}" = 1 ] && "$ROOT/tools/mods_inge.sh" "$WORLD/worldmods"
	[ "${AMEBOTS_TELESIEGE:-0}" = 1 ] && "$ROOT/tools/mods_treuil.sh" "$WORLD/worldmods"
	[ "${AMEBOTS_RAIL:-0}" = 1 ] && "$ROOT/tools/mods_rail.sh" "$WORLD/worldmods"
	[ "${AMEBOTS_RUES:-0}" = 1 ] && "$ROOT/tools/mods_rues.sh" "$WORLD/worldmods"
	[ -f "$WORLD/world.mt" ] || cat > "$WORLD/world.mt" <<EOF
gameid = minetest
backend = sqlite3
player_backend = sqlite3
auth_backend = sqlite3
mod_storage_backend = sqlite3
EOF
	if [ "$MODE" = real ]; then
		ollama_url=${AMEBOTS_OLLAMA_URL:-http://127.0.0.1:11434}
		grand=${AMEBOTS_MODELE_GRAND:-}; petit=${AMEBOTS_MODELE_PETIT:-}
		[ -n "$grand$petit" ] || echo "AMEBOTS_MODELE_GRAND et _PETIT non réglés : chaque bot prend le modèle de sa fiche"
		par_bot=$(printf '%s' "${AMEBOTS_MODELES:-}" | tr ',' '\n' |
			sed -n 's/^ *\([a-z_]*\) *= *\([A-Za-z0-9._:\/-]*\) *$/amebots_ollama_modele_\1 = \2/p')
	else
		ollama_url="http://127.0.0.1:$OLLAMA_PORT"
		grand=amebots-grand:fake; petit=amebots-petit:fake; par_bot=""
	fi
	bind="127.0.0.1"; [ "${AMEBOTS_LAN:-0}" = 1 ] && bind="0.0.0.0"
	cat > "$CONF" <<EOF
# Généré par tools/server.sh — serveur de DÉVELOPPEMENT (ne pas copier en production)
port = $PORT
bind_address = $bind
server_announce = false
server_name = AmeBots (dev)
name = dev
mg_name = ${AMEBOTS_CARTE:-v7}
$([ "${AMEBOTS_CARTE:-v7}" = flat ] && echo "mg_flags = light, biomes, nodecorations")
mgflat_spflags = hills, nolakes, nocaverns
mgflat_hill_steepness = 8
fixed_map_seed = 20261215
creative_mode = false
enable_damage = true
default_privs = interact, shout
secure.http_mods = amebots
amebots_ollama_url = $ollama_url
amebots_ollama_modele_grand = $grand
amebots_ollama_modele_petit = $petit
$par_bot
amebots_groq_intervalle = ${AMEBOTS_GROQ_INTERVALLE:-10}
amebots_groq_appels_bot = ${AMEBOTS_GROQ_APPELS:-40}
amebots_horde_intervalle = ${AMEBOTS_HORDE_INTERVALLE:-3}
amebots_reflexion_inactif = ${AMEBOTS_REFLEXION:-300}
amebots_causerie = ${AMEBOTS_CAUSERIE:-900}
amebots_reverie = ${AMEBOTS_REVERIE:-1200}
amebots_bilan = ${AMEBOTS_BILAN:-1800}
# journal du soir : à la demande (/amebots soir), quelle que soit l'heure du poste ; AMEBOTS_SOIR=1 comme en jeu
amebots_soir_heure = ${AMEBOTS_SOIR:--1}
# base et équipement d'office (SPEC §3.9) : AMEBOTS_INSTALLATION=true comme en jeu
amebots_installation = ${AMEBOTS_INSTALLATION:-false}
amebots_max_appels_minute = ${AMEBOTS_APPELS_MINUTE:-3}
# secondes par stade de culture (farming redo : 200) ; 32 blocs gardés chargés, comme conseillé en production
farming_stage_length = ${AMEBOTS_STADE:-200}
max_forceloaded_blocks = 32
amebots_max_machines_zone = ${AMEBOTS_MACHINES:-12}
amebots_lag_max = ${AMEBOTS_LAG_MAX:-0.5}
amebots_blocs_par_seconde = ${AMEBOTS_BLOCS:-8}
amebots_blocs_total = ${AMEBOTS_BLOCS_TOTAL:-4}
amebots_blocs_total_joueurs = ${AMEBOTS_BLOCS_JOUEURS:-2}
amebots_lag_frein = ${AMEBOTS_LAG_FREIN:-0.2}
amebots_ollama_part = ${AMEBOTS_OLLAMA_PART:-25}
amebots_territoire = ${AMEBOTS_TERRITOIRE:--96,-96,96,96}
# terre ferme la plus proche de l'origine sur cette carte (/dev_terre)
amebots_base = ${AMEBOTS_BASE:-8,7,0}
amebots_invoques_au_demarrage = ${AMEBOTS_INVOQUES:-tous}
amebots_dev.enabled = true
EOF
	# un faux AI Horde, sur ce poste (essais du moteur)
	if [ -n "${AMEBOTS_HORDE_URL:-}" ]; then
		printf 'amebots_horde_cle = 0000000000\namebots_horde_url = %s\n' "$AMEBOTS_HORDE_URL" >> "$CONF"
	fi
	# Groq, AI Horde : la clé va dans .run/ (ignoré par git), lisible par ce seul compte. AMEBOTS_HORDE=anonyme : sans compte.
	if [ "$MODE" = real ] && [ -n "${AMEBOTS_MAMMOUTH:-}${AMEBOTS_GROQ:-}${AMEBOTS_HORDE:-}" ]; then
		chmod 600 "$CONF"
		if [ -n "${AMEBOTS_MAMMOUTH:-}" ]; then
			printf 'amebots_mammouth_cle = %s\namebots_mammouth_url = http://127.0.0.1:%s/mammouth/v1\n' \
				"$(tr -d '\n' < "$AMEBOTS_MAMMOUTH")" "$RELAIS_PORT" >> "$CONF"
		fi
		if [ -n "${AMEBOTS_GROQ:-}" ]; then
			printf 'amebots_groq_cle = %s\namebots_groq_url = http://127.0.0.1:%s/openai/v1\n' \
				"$(tr -d '\n' < "$AMEBOTS_GROQ")" "$RELAIS_PORT" >> "$CONF"
		fi
		if [ -n "${AMEBOTS_HORDE:-}" ]; then
			if [ "$AMEBOTS_HORDE" = anonyme ]; then cle=0000000000; else cle=$(tr -d '\n' < "$AMEBOTS_HORDE"); fi
			printf 'amebots_horde_cle = %s\namebots_horde_url = http://127.0.0.1:%s/horde/v1\n' "$cle" "$RELAIS_PORT" >> "$CONF"
		fi
		is_running "$RUN/relais.pid" || {
			nohup python3 -I "$ROOT/tools/relais.py" --port "$RELAIS_PORT" > /dev/null 2>&1 &
			echo $! > "$RUN/relais.pid"
		}
	fi
}

start_ollama() {
	[ "$MODE" = real ] && return 0
	is_running "$RUN/fake_ollama.pid" && return 0
	nohup python3 -I "$ROOT/tools/fake_ollama.py" --port "$OLLAMA_PORT" --log "$OLLAMA_LOG" \
		${AMEBOTS_OLLAMA_SCRIPT:+--script "$AMEBOTS_OLLAMA_SCRIPT"} > "$RUN/fake_ollama.out" 2>&1 &
	echo $! > "$RUN/fake_ollama.pid"
	i=0
	until curl -s -m 1 "http://127.0.0.1:$OLLAMA_PORT/health" >/dev/null 2>&1; do
		i=$((i + 1)); [ $i -gt 20 ] && { echo "le faux Ollama ne démarre pas (voir $RUN/fake_ollama.out)"; exit 1; }
		sleep 0.25
	done
	echo "faux Ollama : http://127.0.0.1:$OLLAMA_PORT (journal $OLLAMA_LOG)"
}

cmd_start() {
	if is_running "$RUN/server.pid"; then echo "déjà démarré (pid $(cat "$RUN/server.pid"))"; return 0; fi
	SRV=$("$ROOT/tools/luanti_bin.sh") || exit 1
	mkdir -p "$RUN"
	prepare
	start_ollama
	: > "$LOG"
	# shellcheck disable=SC2086
	MINETEST_USER_PATH="$USERDIR" LUANTI_USER_PATH="$USERDIR" nohup $SRV --world "$WORLD" --config "$CONF" \
		--logfile "$LOG" > "$RUN/server.out" 2>&1 &
	echo $! > "$RUN/server.pid"
	i=0
	until grep -aq "listening on" "$LOG" 2>/dev/null; do
		if ! is_running "$RUN/server.pid"; then
			echo "le serveur s'est arrêté au démarrage :"; grep -a "ERROR" "$LOG" | tail -20; tail -5 "$RUN/server.out"
			exit 1
		fi
		i=$((i + 1)); [ $i -gt 120 ] && { echo "pas prêt après 60 s (voir $LOG)"; exit 1; }
		sleep 0.5
	done
	echo "serveur : $($SRV --version 2>/dev/null | head -1) — 127.0.0.1:$PORT (pid $(cat "$RUN/server.pid"), ollama=$MODE)"
	grep -a "\[amebots\]\|\[amebots_dev\]" "$LOG" | sed 's/^/  /'
	grep -a "ERROR\|WARNING.*amebots" "$LOG" | sed 's/^/  ! /' | head -20
}

cmd_stop() {
	if is_running "$RUN/server.pid"; then
		pid=$(cat "$RUN/server.pid")
		kill -TERM "$pid"
		i=0
		while kill -0 "$pid" 2>/dev/null; do
			i=$((i + 1)); [ $i -gt 60 ] && { echo "arrêt forcé"; kill -KILL "$pid"; break; }
			sleep 0.25
		done
		echo "serveur arrêté"
	else
		echo "serveur non démarré"
	fi
	rm -f "$RUN/server.pid"
	if is_running "$RUN/fake_ollama.pid"; then kill -TERM "$(cat "$RUN/fake_ollama.pid")"; echo "faux Ollama arrêté"; fi
	rm -f "$RUN/fake_ollama.pid"
	if is_running "$RUN/relais.pid"; then kill -TERM "$(cat "$RUN/relais.pid")"; fi
	rm -f "$RUN/relais.pid"
}

cmd_status() {
	if is_running "$RUN/server.pid"; then echo "serveur : en marche (pid $(cat "$RUN/server.pid"), port $PORT)"
	else echo "serveur : arrêté"; fi
	if is_running "$RUN/fake_ollama.pid"; then echo "faux Ollama : en marche (port $OLLAMA_PORT)"
	else echo "faux Ollama : arrêté"; fi
}

cmd_logs() {
	[ -f "$LOG" ] || { echo "aucun journal"; exit 1; }
	if [ "${1:-}" = "-f" ]; then tail -f "$LOG"; else tail -n 50 "$LOG"; fi
}

# Envoie une ligne à amebots_dev puis affiche le chat produit pendant AMEBOTS_ATTENTE secondes.
send() { # <ligne>
	is_running "$RUN/server.pid" || { echo "serveur non démarré (make server-start)"; exit 1; }
	outbox="$WORLD/amebots_outbox.txt"
	touch "$outbox"
	shown=$(wc -l < "$outbox")
	printf '%s\n' "$1" >> "$WORLD/amebots_inbox.txt"
	ticks=$(( ${AMEBOTS_ATTENTE:-5} * 4 ))
	t=0
	while [ "$t" -lt "$ticks" ]; do
		now=$(wc -l < "$outbox")
		if [ "$now" -gt "$shown" ]; then
			tail -n +"$((shown + 1))" "$outbox" | head -n "$((now - shown))" | cut -f2- | sed 's/\t/ : /' | sed 's/\\n/\n    /g'
			shown=$now
		fi
		sleep 0.25; t=$((t + 1))
	done
}

cmd_say() {
	[ -n "${1:-}" ] && [ -n "${2:-}" ] || { echo 'usage : tools/server.sh say <joueur> "texte"'; exit 1; }
	send "$(printf 'say\t%s\t%s' "$1" "$2")"
}

cmd_admin() {
	[ -n "${1:-}" ] || { echo 'usage : tools/server.sh admin "pause tous"'; exit 1; }
	send "$(printf 'admin\t%s' "$1")"
}

cmd_reset() {
	cmd_stop
	if [ -d "$WORLD" ]; then rm -r "$WORLD"; echo "monde de dev effacé"; fi
	rm -f "$OLLAMA_LOG"
}

case "${1:-}" in
	start) cmd_start ;;
	stop) cmd_stop ;;
	restart) cmd_stop; cmd_start ;;
	status) cmd_status ;;
	logs) cmd_logs "${2:-}" ;;
	say|as) cmd_say "${2:-}" "${3:-}" ;;
	admin) cmd_admin "${2:-}" ;;
	bots)
		f="$WORLD/amebots_state.json"
		[ -f "$f" ] || { echo "état absent : démarrer le serveur (make server-start) et attendre 5 s"; exit 1; }
		python3 -I - "$f" <<'EOF'
import json, sys, time
e = json.load(open(sys.argv[1], encoding="utf-8"))
print(f"état d'il y a {int(time.time() - e['t'])} s — arrêt d'urgence : {e['urgence']['qui'] if e.get('urgence') else 'non'}")
for b in e["bots"]:
    p = b.get("pos") or {}
    pos = f"{p['x']:.0f},{p['y']:.0f},{p['z']:.0f}" if p else "-"
    etat = "absent" if not b["present"] else ("actif" if b["actif"] else "pause (" + (b.get("pause") or {}).get("qui", "urgence") + ")")
    print(f"{b['surnom']:8} {b['nom']:17} {etat:22} pos {pos:12} corps {'oui' if b['corps'] else 'non':3} "
          f"bloc {'oui' if b['bloc_tenu'] else 'non':3} privs {b['privileges']}")
EOF
		;;
	ollama) shift; python3 -I "$ROOT/tools/ollama_log.py" "$OLLAMA_LOG" "$@" ;;
	journal) shift; python3 -I "$ROOT/tools/journal.py" "$WORLD/amebots_journal.json" "$@" ;;
	items)
		f="$WORLD/registered_items.txt"
		[ -f "$f" ] || { echo "liste absente : démarrer le serveur (make server-start)"; exit 1; }
		if [ -n "${2:-}" ]; then grep -i -- "$2" "$f"; else cat "$f"; fi ;;
	reset) cmd_reset ;;
	*) sed -n '2,35p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
