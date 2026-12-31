#!/bin/sh
# Test d'intégration RÉEL : amebots dans un serveur Luanti headless, monde jetable, faux Ollama local.
# Usage : tests/integration/run.sh  (tout, sur un seul monde) ; AMEBOTS_ITEST_PARTIE=1 à 17 : une partie seulement, avec
# son dossier et ses ports (lancées ensemble par parties.sh).  (moteur : tools/luanti_bin.sh ; dépendances : .deps/, cf. make deps)
# Tout se passe dans tests/_tmp/itest/ : aucun monde ni réglage existant n'est touché, aucun appel réseau sortant.
# Ports propres à amebots (chester utilise 30998 et 8098) : serveur 30997, faux Ollama 11498.
# Code de sortie : nombre de contrôles en échec (0 = OK).
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PARTIE=${AMEBOTS_ITEST_PARTIE:-}
case "$PARTIE" in
	"") WORK="$ROOT/tests/_tmp/itest"; PORT=30997; OLLAMA_PORT=${AMEBOTS_ITEST_OLLAMA_PORT:-11498} ;;
	1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16|17) WORK="$ROOT/tests/_tmp/itest_p$PARTIE"; PORT=$((30980 + PARTIE)); OLLAMA_PORT=$((11480 + PARTIE)) ;;
	*) echo "AMEBOTS_ITEST_PARTIE : 1 à 17"; exit 1 ;;
esac
# Mise au point : plusieurs essais de la même partie en même temps (étapes différentes, AMEBOTS_ITEST_SEUL), chacun avec
# son dossier et ses ports : AMEBOTS_ITEST_COPIE=1 à 4.
COPIE=${AMEBOTS_ITEST_COPIE:-}
case "$COPIE" in
	"") ;;
	1|2|3|4) WORK="${WORK}_c$COPIE"; PORT=$((PORT + 10 * COPIE + 100)); OLLAMA_PORT=$((OLLAMA_PORT + 10 * COPIE + 100)) ;;
	*) echo "AMEBOTS_ITEST_COPIE : 1 à 4"; exit 1 ;;
esac
SRV=$("$ROOT/tools/luanti_bin.sh") || exit 1
[ -d "$ROOT/.deps/games/minetest" ] || { echo "dépendances absentes : make deps"; exit 1; }

[ -d "$WORK" ] && rm -r "$WORK"
W="$WORK/user/worlds/itest"
mkdir -p "$WORK/user/games" "$W/worldmods"
ln -s "$ROOT/.deps/games/minetest" "$WORK/user/games/minetest"
ln -s "$ROOT" "$W/worldmods/amebots"
ln -s "$ROOT/tests/integration/amebots_itest" "$W/worldmods/amebots_itest"
for m in "$ROOT"/.deps/mods/*; do
	[ -d "$m" ] && ln -s "$m" "$W/worldmods/$(basename "$m")"
done
# Vrais mods lus dans ../Awards/.audit_src s'ils ne sont pas dans .deps (AMEBOTS_EXTRA_MODS="…" make deps) : Digtron
# (J7) ; farming redo (il remplace celui de minetest_game), mobs_redo et mobs_animal (J7b)
for m in digtron farming mobs mobs_animal; do
	if [ ! -d "$ROOT/.deps/mods/$m" ] && [ -d "$ROOT/../Awards/.audit_src/$m" ]; then
		ln -s "$ROOT/../Awards/.audit_src/$m" "$W/worldmods/$m"
	fi
done
# Partie 6 seulement : le vrai technic, pour la tronçonneuse (J8). Pas ailleurs avant le J9 : ses minerais et ses objets
# changeraient le monde des autres parties. « make itest » (un seul monde) saute donc cette partie : la jouer à part.
if [ "$PARTIE" = 6 ]; then
	for m in xcompat basic_materials pipeworks technic/technic_worldgen technic/technic; do
		[ -d "$ROOT/../Awards/.audit_src/$m" ] && ln -s "$ROOT/../Awards/.audit_src/$m" "$W/worldmods/$(basename "$m")"
	done
fi
# Partie 7 seulement : les mods de métier d'Inge (J9)
[ "$PARTIE" = 7 ] && "$ROOT/tools/mods_inge.sh" "$W/worldmods"
# Partie 8 seulement : les mêmes, avec techage (J9c), comme sur le serveur
[ "$PARTIE" = 8 ] && AMEBOTS_TECHAGE=1 "$ROOT/tools/mods_inge.sh" "$W/worldmods"
# Partie 9 seulement : ceux de Treuil (J9b), avec le courant d'Inge
[ "$PARTIE" = 9 ] && "$ROOT/tools/mods_treuil.sh" "$W/worldmods"
# Parties 10 et 11 seulement : ceux du Chef (J10)
case "$PARTIE" in 10|11) "$ROOT/tools/mods_rail.sh" "$W/worldmods" ;; esac
# Partie 12 seulement : les mods de décor d'Archi, et les machines d'Inge
[ "$PARTIE" = 12 ] && "$ROOT/tools/mods_deco.sh" "$W/worldmods" && "$ROOT/tools/mods_inge.sh" "$W/worldmods"
# Partie 13 seulement : les rues de la ville, avec le vrai mod streets
[ "$PARTIE" = 13 ] && "$ROOT/tools/mods_rues.sh" "$W/worldmods"
# Parties 14 à 16 seulement : la même ville, avec les mods du Chef, de Treuil et d'Inge
case "$PARTIE" in 14|15|16) "$ROOT/tools/mods_rues.sh" "$W/worldmods" && "$ROOT/tools/mods_rail.sh" "$W/worldmods" \
	&& "$ROOT/tools/mods_treuil.sh" "$W/worldmods" ;; esac
# Partie 16 : le contrôleur des feux
[ "$PARTIE" = 16 ] && for m in digistuff ltc4000e; do
	[ -d "$ROOT/../Awards/.audit_src/$m" ] && ln -s "$ROOT/../Awards/.audit_src/$m" "$W/worldmods/$m"
done
cat > "$W/world.mt" <<EOF
gameid = minetest
backend = sqlite3
player_backend = sqlite3
auth_backend = sqlite3
mod_storage_backend = sqlite3
EOF
cat > "$WORK/luanti.conf" <<EOF
port = $PORT
bind_address = 127.0.0.1
server_announce = false
mg_name = flat
# carte identique à chaque passe (graine fixe), avec ses arbres, sans grottes ni donjons ; générée avant les bots
fixed_map_seed = 20261215
mg_flags = light, nocaves, nodungeons
name = itest_admin
enable_damage = true
default_privs = interact, shout
secure.http_mods = amebots
amebots_ollama_url = http://127.0.0.1:$OLLAMA_PORT
amebots_territoire = -48,-48,48,48
amebots_admins = itest_admin
amebots_joueurs_confiance = itest_confiance
amebots_ollama_modele_grand = amebots-grand:fake
amebots_ollama_modele_petit = amebots-petit:fake
# modèle propre à un bot (passe avant son gabarit)
amebots_ollama_modele_treuil = amebots-treuil:fake
# délai court (faux Ollama muet 6 s) ; pas de réflexion d'inactivité pendant le test ; pas de plafond gênant
amebots_ollama_timeout = 3
amebots_reflexion_inactif = 3600
# causeries : seulement celle que le test lance
amebots_causerie = 0
# rêverie et bilan (J8) : lancés par le test, jamais d'eux-mêmes
amebots_reverie = 0
amebots_bilan = 0
# journal du soir : à la demande du test, quelle que soit l'heure
amebots_soir_heure = -1
# base et équipement d'office : l'étape « installation » de la partie 17 les allume
amebots_installation = false
amebots_max_appels_minute = 60
# un mod présent caché, hors liste noire (J6b) : ses objets (les sacs d'unified_inventory) ne doivent jamais
# apparaître dans ce que les bots feuillettent
amebots_mods_caches = friandises,paleocave,unified_inventory
# ferme (J7b) : cultures rapides (un stade toutes les 3 s environ) ; aucune bête que celles du test
farming_stage_length = 3
mobs_spawn = false
# débit commun : pas de frein, les parties se suivent sans attendre (le frein a son étape : partie 1)
amebots_blocs_total = 350
amebots_blocs_total_joueurs = 350
amebots_suites = 0
amebots_habitudes = false
amebots_ollama_part = 100
# conseillé en production : 32 (SPEC §3.6) ; le test de la ferme en garde 6 de plus
max_forceloaded_blocks = 40
EOF

# Par parties, trois serveurs démarrent ensemble : le lag de leur démarrage met des minutes à s'effacer de la mesure du
# moteur, et la soupape de charge (amebots_lag_max, 0,5 s) coupait le modèle pendant toute la partie 3.
[ -n "$PARTIE" ] && printf 'amebots_itest_partie = %s\namebots_lag_max = 5\namebots_lag_frein = 5\n' "$PARTIE" >> "$WORK/luanti.conf"

# Partie 10 : une voie de 84 rails, son ballast, son pont ; le débit de blocs monte pour ne pas y passer la partie.
case "$PARTIE" in 10|11) printf 'amebots_blocs_par_seconde = 40\n' >> "$WORK/luanti.conf" ;; esac
# Partie 11 : une ligne à deux trains veut plus de cent rails ; le territoire s'allonge d'est en ouest.
[ "$PARTIE" = 11 ] && printf 'amebots_territoire = -80,-48,80,48\n' >> "$WORK/luanti.conf"

# Partie 12 : des bâtiments de deux mille blocs ; une ville à visiter ; des regards sans attendre
[ "$PARTIE" = 12 ] && printf 'amebots_blocs_par_seconde = 50\namebots_territoire = -48,-120,48,48\namebots_voyages = Ville ITEST:200,0,60\namebots_vue_heure = 30\n' \
	>> "$WORK/luanti.conf"

# Partie 13 : une ville de 96 blocs de côté, à l'est, loin d'alice et de bob ; pavée vite
[ "$PARTIE" = 13 ] && printf 'amebots_blocs_par_seconde = 50\namebots_territoire = -48,-60,170,60\namebots_vue = false\n' \
	>> "$WORK/luanti.conf"

# Partie 17 : de la place à l'est pour sept chantiers
[ "$PARTIE" = 17 ] && printf 'amebots_territoire = -48,-60,170,60\n' >> "$WORK/luanti.conf"

[ -n "${AMEBOTS_ITEST_SAUVAGE:-}" ] && printf 'amebots_itest_sauvage = true\n' >> "$WORK/luanti.conf"

# Partie 14 : de la place autour de la ville, pour la voie et le câble qui en sortent
[ "$PARTIE" = 14 ] && printf 'amebots_blocs_par_seconde = 50\namebots_territoire = -48,-150,235,60\namebots_base = 0,9,0\namebots_vue = false\n' \
	>> "$WORK/luanti.conf"

# Parties 15 et 16 : une ville de 128 blocs de côté, bâtie jusqu'à la dernière parcelle ; le temps du serveur est serré, et le
# test presse les bots (ville_entiere.lua) : au rythme réel, il y faudrait des heures
SCRIPT="$ROOT/tests/integration/fake_script.json"
if [ "$PARTIE" = 15 ] || [ "$PARTIE" = 16 ]; then
	printf 'amebots_blocs_par_seconde = 50\namebots_territoire = -48,-230,330,110\namebots_base = 0,9,0\namebots_vue = false\ndedicated_server_step = 0.02\nactive_block_mgmt_interval = 0.1\n' \
		>> "$WORK/luanti.conf"
	SCRIPT="$WORK/script.json" # les bâtiments de la ville d'abord, puis les réponses de toutes les parties
	python3 -I -c 'import json, sys
json.dump(json.load(open(sys.argv[1])) + json.load(open(sys.argv[2])), open(sys.argv[3], "w"))' \
		"$ROOT/tests/integration/fake_ville.json" "$ROOT/tests/integration/fake_script.json" "$SCRIPT"
fi

# Mise au point : AMEBOTS_ITEST_SEUL="approcher,causerie" ne joue que les étapes de la partie dont le nom contient un de
# ces mots (et la mise en place). Jamais une preuve de livraison : `make itest` joue tout.
SEUL=${AMEBOTS_ITEST_SEUL:-}
[ -n "$SEUL" ] && printf 'amebots_itest_seul = %s\n' "$SEUL" >> "$WORK/luanti.conf"

python3 -I "$ROOT/tools/fake_ollama.py" --port "$OLLAMA_PORT" --log "$WORK/fake_ollama.jsonl" --timeout-delay 6 \
	--modeles amebots-grand:fake,amebots-petit:fake,amebots-treuil:fake \
	--slow-delay 2 --script "$SCRIPT" \
	> "$WORK/fake_ollama.out" 2>&1 &
OLLAMA_PID=$!
trap 'kill $OLLAMA_PID 2>/dev/null' EXIT INT TERM
i=0
until curl -s -m 1 "http://127.0.0.1:$OLLAMA_PORT/health" >/dev/null 2>&1; do
	i=$((i + 1)); [ $i -gt 20 ] && { echo "faux Ollama indisponible"; exit 1; }
	sleep 0.25
done

echo "== moteur : $($SRV --version 2>/dev/null | head -1)"
# garde-fou : le mod de test arrête le serveur lui-même ; au-delà de 15 min pour une partie, de 45 min pour tout sur un
# seul monde (plus de 15 min depuis la ferme, J7b), on l'arrête
LIMITE=2700
[ -n "$PARTIE" ] && LIMITE=900
case "$PARTIE" in 12|15|16) LIMITE=1800 ;; esac # de grands bâtiments, posés bloc à bloc ; une ville entière
# shellcheck disable=SC2086
MINETEST_USER_PATH="$WORK/user" LUANTI_USER_PATH="$WORK/user" $SRV --world "$W" --config "$WORK/luanti.conf" \
	--logfile "$WORK/server.log" >"$WORK/server.out" 2>&1 &
SRV_PID=$!
# (sortie détournée : sinon le `sleep` orphelin garde ouvert un éventuel pipe, ex. `make itest | tail`)
( sleep "$LIMITE"; kill -TERM $SRV_PID 2>/dev/null ) >/dev/null 2>&1 &
GUARD=$!
wait $SRV_PID
pkill -P $GUARD 2>/dev/null
kill $GUARD 2>/dev/null

LOG="$WORK/server.log"
fails=0
grep -a "\[amebots_itest\]" "$LOG" | sed 's/^.*\[amebots_itest\] /  /'
grep -aq "\[amebots_itest\] FIN : 0 échec" "$LOG" || fails=$((fails + 1))
grep -aq "\[amebots_itest\] CORRIGÉ" "$LOG" && { echo "  → un bug connu est corrigé : mettre le test à jour"; fails=$((fails + 1)); }

# Erreurs Lua ou erreurs journalisées par amebots. Exclues : le mod de test (déjà compté) et ERROR[CurlFetch], que le
# moteur journalise lui-même pour chaque échec HTTP (les erreurs provoquées exprès sont vérifiées par amebots_itest).
errors=$(grep -a "ERROR\[" "$LOG" | grep -v "amebots_itest\|ERROR\[CurlFetch\]" \
	| grep "amebots\|attempt to\|stack traceback")
if [ -n "$errors" ]; then
	echo "  ÉCHEC erreur journalisée par amebots ou le moteur :"
	echo "$errors" | head -10 | sed 's/^/    /'
	fails=$((fails + 1))
fi

# Contrôles côté faux Ollama (jalon J4) : contrat de la requête, blocs du prompt, réparation, aucune allusion à
# l'anneau de vol (Treuil le découvre seul), rien du modèle dans le journal du serveur.
# Par parties : dans la partie 3, qui joue toutes les étapes du modèle.
if [ -z "$SEUL" ] && { [ -z "$PARTIE" ] || [ "$PARTIE" = 3 ]; }; then
	python3 -I "$ROOT/tests/integration/check_ollama.py" "$WORK/fake_ollama.jsonl" "$LOG" || fails=$((fails + 1))
fi

# Rendus de ce qui a été bâti dans le moteur (maison d'Archi, J6 ; installations d'Inge, J9), à relire : non bloquant.
for b in maison_j6 eclairage_j9 ascenseur_j9 vapeur_j9c centrale_j9c solaire_j9c \
	fourneau_j9c maison_archi usine_archi routes_archi telesiege_j9b telesiege_equerre_j9b ligne_j10 croisement_j10 \
	ville_rue ville_place ville_maison ville_gare ville_station ville_atelier \
	ville_quartier ville_entiere ville_tableau ville_carrefour ville_solaire ville_guichet; do
	[ -f "$W/$b.json" ] && python3 -I "$ROOT/tools/render_build.py" "$W/$b.json" "$WORK/$b.png" >/dev/null 2>&1 \
		&& echo "  rendu : $WORK/$b.png"
done

if [ "$fails" -eq 0 ]; then echo "INTÉGRATION : OK (journaux dans $WORK)"; else echo "INTÉGRATION : ÉCHEC (journaux dans $WORK)"; fi
exit "$fails"
