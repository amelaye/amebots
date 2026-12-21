#!/bin/sh
# Prépare .deps/ (ignoré par git) : tout ce qu'il faut pour faire tourner amebots dans un serveur headless.
#   .deps/games/minetest/   jeu minetest_game (amebots dépend de default et player_api)
#   .deps/mods/<mod>/       socle : fakelib (dépendance), areas et protector (zones des humains, garde-fous),
#                           moreblocks (sur le serveur : pentes et coins des toits, et il renomme les escaliers de
#                           minetest_game en moreblocks:stair_* par alias), unified_inventory (J6b : les bots
#                           feuillettent ses objets et ses recettes comme un joueur) + mods des jalons suivants via
#                           AMEBOTS_EXTRA_MODS
#   .deps/luanti/           moteur (de préférence la version de production, 5.15.1)
#
# Variables :
#   AMEBOTS_DEPS_FROM=<dossier>  COPIER les mods depuis ce dossier (défaut : ../Awards/.audit_src s'il existe, les
#                                sources des mods du serveur) — sinon clonage git (--depth 1) des dépôts publics
#   AMEBOTS_EXTRA_MODS="a b c"   mods à copier en plus depuis AMEBOTS_DEPS_FROM (ex. "digtron" au jalon J7) ;
#                                leurs dépendances doivent suivre, sinon le serveur refuse de démarrer
#   LUANTI_APP=<chemin>          COPIER un moteur existant dans .deps/luanti (dossier contenant luanti.app ou bin/) ;
#                                défaut : ../chester/.deps/luanti s'il existe (copie, jamais modifié)
#   AMEBOTS_DEPS_LINK=1          lier (lien symbolique) au lieu de copier : plus léger, mais .deps/ dépend alors du
#                                dossier source (qui reste en lecture seule : aucun lien n'y écrit)
# Les éléments déjà présents sont conservés (relancer le script est sans danger). Rien n'est écrit hors de .deps/.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .deps/games .deps/mods

FROM=${AMEBOTS_DEPS_FROM:-}
[ -z "$FROM" ] && [ -d ../Awards/.audit_src ] && FROM=../Awards/.audit_src
APP=${LUANTI_APP:-}
[ -z "$APP" ] && [ -d ../chester/.deps/luanti ] && APP=../chester/.deps/luanti

import() { # <source> <destination>
	src=$(cd "$1" && pwd -P)
	if [ "${AMEBOTS_DEPS_LINK:-0}" = 1 ]; then
		ln -s "$src" "$2"; echo "lien     $2 -> $src"
	elif command -v ditto >/dev/null 2>&1; then
		ditto "$src" "$2"; echo "copié    $2 <- $src"     # macOS : préserve la signature des .app
	else
		cp -R "$src" "$2"; echo "copié    $2 <- $src"
	fi
}

get() { # <destination> <nom dans AMEBOTS_DEPS_FROM> <url git>
	dest=$1; name=$2; url=$3
	if [ -e "$dest" ] || [ -L "$dest" ]; then
		if [ -L "$dest" ] && [ ! -e "$dest" ]; then echo "CASSÉ    $dest (lien vers un dossier disparu : le supprimer)"; return; fi
		echo "présent  $dest"; return
	fi
	if [ -n "$FROM" ] && [ -d "$FROM/$name" ]; then
		import "$FROM/$name" "$dest"
	else
		git clone -q --depth 1 "$url" "$dest"
		echo "cloné    $dest ($url)"
	fi
}

get .deps/games/minetest minetest_game https://github.com/luanti-org/minetest_game.git
get .deps/mods/fakelib fakelib https://github.com/OgelGames/fakelib.git
get .deps/mods/areas areas https://github.com/minetest-mods/areas.git
get .deps/mods/protector protector https://codeberg.org/tenplus1/protector.git
get .deps/mods/moreblocks moreblocks https://github.com/minetest-mods/moreblocks.git
get .deps/mods/unified_inventory unified_inventory https://github.com/minetest-mods/unified_inventory.git

for m in ${AMEBOTS_EXTRA_MODS:-}; do
	if [ -z "$FROM" ] || [ ! -d "$FROM/$m" ]; then
		echo "ignoré   $m (introuvable dans AMEBOTS_DEPS_FROM)"; continue
	fi
	[ -e ".deps/mods/$m" ] && { echo "présent  .deps/mods/$m"; continue; }
	import "$FROM/$m" ".deps/mods/$m"
done

if [ -n "$APP" ]; then
	if [ -e .deps/luanti ]; then echo "présent  .deps/luanti"
	else import "$APP" .deps/luanti; fi
fi

echo "moteur   $(./tools/luanti_bin.sh 2>&1)"
