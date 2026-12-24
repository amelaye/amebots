#!/bin/sh
# Registre complet pour les rendus hors du jeu : un serveur headless jetable (tests/_tmp/registre/) charge les mods de
# décor (tools/mods_deco.sh) et ceux d'Inge (tools/mods_inge.sh), le mod de dev exporte les nœuds, puis on l'arrête.
# Usage : tools/registre.sh  -> tests/_tmp/registre/monde/registered_{items.txt,aliases.txt,nodes.json} (30 s environ)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK="$ROOT/tests/_tmp/registre"
SRV=$("$ROOT/tools/luanti_bin.sh") || exit 1
[ -d "$WORK" ] && rm -r "$WORK"
W="$WORK/monde"
mkdir -p "$WORK/user/games" "$W/worldmods"
ln -s "$ROOT/.deps/games/minetest" "$WORK/user/games/minetest"
ln -s "$ROOT" "$W/worldmods/amebots"
ln -s "$ROOT/tools/amebots_dev" "$W/worldmods/amebots_dev"
for m in "$ROOT"/.deps/mods/*; do [ -d "$m" ] && ln -s "$m" "$W/worldmods/$(basename "$m")"; done
"$ROOT/tools/mods_deco.sh" "$W/worldmods"
AMEBOTS_TECHAGE=1 "$ROOT/tools/mods_inge.sh" "$W/worldmods"
printf 'gameid = minetest\nbackend = dummy\nplayer_backend = dummy\nauth_backend = sqlite3\nmod_storage_backend = dummy\n' \
	> "$W/world.mt"
cat > "$WORK/luanti.conf" <<CONF
port = 30970
bind_address = 127.0.0.1
server_announce = false
mg_name = singlenode
name = dev
amebots_dev.enabled = true
CONF
MINETEST_USER_PATH="$WORK/user" LUANTI_USER_PATH="$WORK/user" $SRV --world "$W" --config "$WORK/luanti.conf" \
	--logfile "$WORK/server.log" >"$WORK/server.out" 2>&1 &
PID=$!
i=0
until grep -q "listening on\|ServerError\|ModError" "$WORK/server.log" 2>/dev/null; do
	i=$((i + 1)); [ $i -gt 240 ] && break
	kill -0 $PID 2>/dev/null || break
	sleep 0.25
done
kill $PID 2>/dev/null; wait $PID 2>/dev/null
[ -s "$W/registered_nodes.json" ] || { echo "registre non exporté : voir $WORK/server.log"; tail -5 "$WORK/server.log"; exit 1; }
echo "$W/registered_nodes.json : $(wc -l < "$W/registered_items.txt" | tr -d ' ') objets"
