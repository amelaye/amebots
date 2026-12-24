#!/bin/sh
# Mods de métier du Chef (J10) pour un monde de test : tools/mods_rail.sh <dossier worldmods> y met un lien vers
# chacun : le modpack advtrains entier (aiguillages, signaux, ATC, LuaATC), les quais, des trains (basic_trains), et les
# mesecons dont la recette du rail ATC a besoin.
# Sources réelles du serveur dans ../Awards/.audit_src (lecture seule). Appelé par tests/integration/run.sh (partie 10)
# et tools/server.sh (AMEBOTS_RAIL=1).
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "${1:-}" ] || { echo "usage : tools/mods_rail.sh <dossier worldmods>"; exit 1; }
for m in mesecons digilines advtrains advtrains_platform basic_trains; do
	d="$ROOT/../Awards/.audit_src/$m"
	[ -d "$d" ] && [ ! -e "$1/$m" ] && ln -s "$d" "$1/$m"
done
exit 0
