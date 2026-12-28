#!/bin/sh
# Client du jeu pour les VUES DES BOTS « comme si on les voyait jouer » : le joueur « photo » (sans privilège) se
# connecte au serveur de dev, le mod de dev amebots_dev le place face aux bots, macOS capture la fenêtre du jeu.
#
#   tools/client.sh start            lance le client (fenêtre 960 × 540, sans son) et attend qu'il soit en jeu
#   tools/client.sh photo <sujet> [proche|large] <fichier.png>
#                                    cadre le sujet (surnom d'un bot, « Pioche+Galène », « base », ou
#                                    « journal:Pioche » : sa page du soir dans l'inventaire) puis capture
#   tools/client.sh stop             ferme le client
#
# Le client vit dans .run/client (dossier utilisateur à part : l'installation de Luanti de l'utilisatrice n'est jamais
# touchée). Capture : screencapture de macOS, fenêtre du client seule ; il faut l'autorisation « Enregistrement de
# l'écran » pour l'application qui lance cette commande (Réglages Système → Confidentialité et sécurité), sinon
# l'image est vide. Serveur local (127.0.0.1) seulement ; compte « photo » sans mot de passe, comme un joueur neuf.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
RUN="$ROOT/.run"
DIR="$RUN/client"
WORLD="$RUN/user/worlds/dev"
PORT=${AMEBOTS_PORT:-30002}
APP="$ROOT/.deps/luanti/luanti.app/Contents/MacOS/luanti"

en_marche() { [ -f "$DIR/client.pid" ] && kill -0 "$(cat "$DIR/client.pid")" 2>/dev/null; }

# Numéro de la fenêtre du client (pour screencapture -l), d'après le pid du processus.
fenetre() {
	osascript -l JavaScript - "$(cat "$DIR/client.pid")" <<'EOF'
ObjC.import("CoreGraphics");
function run(argv) {
	var pid = parseInt(argv[0], 10);
	var liste = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(0, 0));
	for (var i = 0; i < liste.count; i++) {
		var w = liste.objectAtIndex(i);
		if (w.objectForKey("kCGWindowOwnerPID").js === pid && w.objectForKey("kCGWindowLayer").js === 0) {
			return String(w.objectForKey("kCGWindowNumber").js);
		}
	}
	return "";
}
EOF
}

cmd_start() {
	[ -x "$APP" ] || { echo "client Luanti absent ($APP) : make deps"; exit 1; }
	[ -f "$RUN/server.pid" ] && kill -0 "$(cat "$RUN/server.pid")" 2>/dev/null || { echo "serveur de dev arrêté"; exit 1; }
	en_marche && { echo "client déjà lancé"; return 0; }
	mkdir -p "$DIR"
	cat > "$DIR/client.conf" <<EOF
# Généré par tools/client.sh — client de DÉVELOPPEMENT pour les vues des bots (ne pas réutiliser)
screen_w = 960
screen_h = 540
autosave_screensize = false
fullscreen = false
enable_sound = false
mute_sound = true
sound_volume = 0
viewing_range = 70
fps_max = 10
fps_max_unfocused = 5
enable_clouds = false
enable_particles = false
enable_minimap = false
show_nametag_backgrounds = true
camera_smoothing = 0
EOF
	MINETEST_USER_PATH="$DIR" LUANTI_USER_PATH="$DIR" nohup "$APP" --go --address 127.0.0.1 --port "$PORT" \
		--name photo --config "$DIR/client.conf" --logfile "$DIR/client.log" > "$DIR/client.out" 2>&1 &
	echo $! > "$DIR/client.pid"
	i=0
	until grep -aq "\[amebots_dev\] photo prêt" "$RUN/server.log" 2>/dev/null; do
		en_marche || { echo "le client s'est fermé (voir $DIR/client.log)"; tail -5 "$DIR/client.log"; exit 1; }
		i=$((i + 1)); [ $i -gt 120 ] && { echo "client pas en jeu après 60 s"; exit 1; }
		sleep 0.5
	done
	echo "client en jeu (pid $(cat "$DIR/client.pid"))"
}

cmd_photo() {
	sujet=$1; cadrage=$2; png=$3
	en_marche || { echo "client non lancé (tools/client.sh start)"; exit 1; }
	ack="$WORLD/amebots_photo.txt"
	rm -f "$ack"
	printf 'photo\t%s\t%s\n' "$sujet" "$cadrage" >> "$WORLD/amebots_inbox.txt"
	i=0
	until [ -s "$ack" ]; do
		i=$((i + 1)); [ $i -gt 20 ] && { echo "pas de réponse du mod de dev"; exit 1; }
		sleep 0.25
	done
	case "$(cat "$ack")" in ok*) ;; *) echo "cadrage impossible : $(cat "$ack")"; exit 1 ;; esac
	sleep "${AMEBOTS_PHOTO_ATTENTE:-3}" # le temps que le client reçoive la carte autour et la dessine
	id=$(fenetre)
	[ -n "$id" ] || { echo "fenêtre du client introuvable"; exit 1; }
	mkdir -p "$(dirname "$png")"
	err=$(screencapture -x -o -l "$id" "$png" 2>&1) || { echo "capture refusée (fenêtre $id : $err)"; exit 1; }
	[ -s "$png" ] || { echo "capture vide (fenêtre $id : autorisation Enregistrement de l'écran ?)"; exit 1; }
	echo "$png"
}

cmd_stop() {
	if en_marche; then kill -TERM "$(cat "$DIR/client.pid")"; echo "client fermé"; fi
	rm -f "$DIR/client.pid"
}

case "${1:-}" in
	start) cmd_start ;;
	photo) [ $# -ge 3 ] || { echo "usage : tools/client.sh photo <sujet> [proche|large] <fichier.png>"; exit 1; }
		if [ $# -ge 4 ]; then cmd_photo "$2" "$3" "$4"; else cmd_photo "$2" proche "$3"; fi ;;
	stop) cmd_stop ;;
	*) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
