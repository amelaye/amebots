#!/bin/sh
# Mods de décor et de construction du serveur, pour Archi : tools/mods_deco.sh <dossier worldmods> y met un lien vers
# chacun. Sources réelles, en lecture seule : ../Awards/.audit_src, sinon ce que chester a téléchargé. Appelé par
# tools/registre.sh (registre complet pour juger ses bâtiments hors du jeu) et tests/integration/run.sh (partie 12).
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "${1:-}" ] || { echo "usage : tools/mods_deco.sh <dossier worldmods>"; exit 1; }
AWARDS="$ROOT/../Awards/.audit_src"
CHESTER="$ROOT/../chester/.cache/mods_src"
lier() { [ -d "$1" ] && [ ! -e "$2/$(basename "$1")" ] && ln -s "$1" "$2/$(basename "$1")"; }
for m in xcompat unifieddyes basic_materials signs_lib factory_bridges darkage cottages facade homedecor_modpack \
	scaffolding ts_workshop streets digistuff ltc4000e airutils xdecor moretrees moreores pipeworks technic/technic_worldgen technic/technic \
	technic/technic_cnc technic/concrete technic/extranodes; do
	lier "$AWARDS/$m" "$1"
done
for m in scifi_nodes/scifi_nodes pkarcs/pkarcs artdeco/artdeco morelights/morelights bakedclay/bakedclay \
	colored_concrete/colored_concrete abriglass/abriglass abripanes/abripanes glass_stained/glass_stained \
	gloopblocks/gloopblocks ilights/ilights illumination/illumination home_workshop_modpack/home_workshop_modpack \
	ma_pops_furniture/ma_pops_furniture windmill/windmill church/church; do
	lier "$CHESTER/$m" "$1"
done
exit 0
