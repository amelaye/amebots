#!/bin/sh
# Mod des rues (streets, et ts_workshop dont il dépend) : tools/mods_rues.sh <dossier worldmods> y met un lien vers chacun.
# Sources réelles, en lecture seule : ../Awards/.audit_src. Appelé par tests/integration/run.sh (partie 13) et
# tools/server.sh (AMEBOTS_RUES=1, champ « rues » d'un scénario).
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "${1:-}" ] || { echo "usage : tools/mods_rues.sh <dossier worldmods>"; exit 1; }
for m in ts_workshop streets; do
	[ -d "$ROOT/../Awards/.audit_src/$m" ] && [ ! -e "$1/$m" ] && ln -s "$ROOT/../Awards/.audit_src/$m" "$1/$m"
done
exit 0
