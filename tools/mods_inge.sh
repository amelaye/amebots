#!/bin/sh
# Mods de métier d'Inge (J9) pour un monde de test : tools/mods_inge.sh <dossier worldmods> y met un lien vers chacun.
# Sources réelles du serveur dans ../Awards/.audit_src (lecture seule) ; laptop n'y est pas : celle que chester a
# téléchargée. Appelé par tests/integration/run.sh (parties 7 et 8) et tools/server.sh (AMEBOTS_ATELIER=1).
# techage (J9c) : seulement avec AMEBOTS_TECHAGE=1. Il change des recettes de minetest_game (l'acier au four) : la
# partie 7 garde le monde du J9.
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "${1:-}" ] || { echo "usage : tools/mods_inge.sh <dossier worldmods>"; exit 1; }
TA=
[ -n "${AMEBOTS_TECHAGE:-}" ] && TA="tubelib2 networks safer_lua lcdlib doclib minecart techage"
for m in $TA; do
	[ -d "$ROOT/../Awards/.audit_src/techage_modpack/$m" ] && [ ! -e "$1/$m" ] \
		&& ln -s "$ROOT/../Awards/.audit_src/techage_modpack/$m" "$1/$m"
done
for m in "$ROOT/../Awards/.audit_src/xcompat" "$ROOT/../Awards/.audit_src/basic_materials" \
	"$ROOT/../Awards/.audit_src/pipeworks" "$ROOT/../Awards/.audit_src/technic/technic_worldgen" \
	"$ROOT/../Awards/.audit_src/technic/technic" "$ROOT/../Awards/.audit_src/mesecons" \
	"$ROOT/../Awards/.audit_src/digilines" "$ROOT/../Awards/.audit_src/celevator" \
	"$ROOT/../chester/.cache/mods_src/laptop/laptop"; do
	[ -d "$m" ] && [ ! -e "$1/$(basename "$m")" ] && ln -s "$m" "$1/$(basename "$m")"
done
exit 0
