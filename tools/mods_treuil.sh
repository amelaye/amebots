#!/bin/sh
# Mods de métier de Treuil (J9b) pour un monde de test : tools/mods_treuil.sh <dossier worldmods> y met un lien vers
# chacun, en plus de ceux d'Inge (tools/mods_inge.sh), qui amène le courant. goops_rings, 3d_armor et moreores : l'objet
# que Treuil pourrait trouver (docs/SPEC.md §3.8).
# Sources réelles du serveur dans ../Awards/.audit_src (lecture seule). Appelé par tests/integration/run.sh (partie 9) et
# tools/server.sh (AMEBOTS_TELESIEGE=1).
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "${1:-}" ] || { echo "usage : tools/mods_treuil.sh <dossier worldmods>"; exit 1; }
"$ROOT/tools/mods_inge.sh" "$1"
for m in adaptation_modpack appliances biofuel power_generators chair_lift moreores 3d_armor/3d_armor \
	techage_modpack/tubelib2; do
	d="$ROOT/../Awards/.audit_src/$m"
	[ -d "$d" ] && [ ! -e "$1/$(basename "$m")" ] && ln -s "$d" "$1/$(basename "$m")"
done
[ -d "$ROOT/../Awards/.audit_src/rings" ] && [ ! -e "$1/goops_rings" ] \
	&& ln -s "$ROOT/../Awards/.audit_src/rings" "$1/goops_rings"
exit 0
