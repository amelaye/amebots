-- amebots_dev : pilotage d'amebots dans un serveur headless, SANS client (outil de développement uniquement).
--
-- Boîte d'entrée  <monde>/amebots_inbox.txt, une ligne par ordre :
--   say<TAB>joueur<TAB>texte      un joueur parle dans le chat (ou tape une commande « /… »)
--   admin<TAB>commande            l'administratrice fictive « dev » tape « /amebots <commande> »
--   objet<TAB>bot<TAB>nom n        garnir le sac d'un bot (« Pioche », « default:pick_stone 1 »)
--   entree<TAB>bot<TAB>x,z rayon repère   repère au sol le plus proche de cette colonne où le bot peut aller à pied
--   poser<TAB>bot<TAB>x,y,z nœud [repère]   un nœud posé par la nature du test (lave, minerai…), à cette distance des
--                                 pieds du bot : ce n'est jamais une action du bot
--   remplir<TAB>bot<TAB>x,y,z x,y,z nœud   la nature encore : une boîte (4 000 blocs au plus) remplie d'un seul nœud,
--                                 pour une roche connue là où la carte a des grottes, de l'eau ou de la lave
--   bete<TAB>bot<TAB>x,y,z entité [maître]   une bête, sauvage ou à quelqu'un, à cette distance des pieds du bot
--   repos<TAB>bot                les bêtes autour du bot ont eu leurs 5 minutes de repos (entre deux petits)
--   sante<TAB>bot<TAB>n          points de vie du bot (blessé par la nature du test)
--   jour<TAB>bot                 il fait grand jour (les cultures poussent à la lumière) ; nuit<TAB>bot : minuit
--   compter<TAB>bot<TAB>nœud repère   écrit au journal combien de ces nœuds sont à moins de 16 blocs du repère ; les
--                                 blocs de carte y sont d'abord réveillés six secondes (comme si un joueur était là)
-- Tout passe par les VRAIS callbacks de chat, y compris celui du moteur qui exécute les commandes et vérifie les
-- privilèges : un test ne contourne jamais un contrôle d'autorité.
-- Boîte de sortie <monde>/amebots_outbox.txt : chaque message de chat émis, « horodatage<TAB>destinataire<TAB>texte »
-- (destinataire « * » = tout le monde, « <nom » = message tapé par ce joueur ; séquences de couleur retirées).
-- Au démarrage : comptes des joueurs fictifs, liste des objets enregistrés (<monde>/registered_items.txt).
--
-- Écrit par tools/server.sh (say, admin, as). Actif seulement si amebots_dev.enabled = true (posé par
-- tools/server.sh). Ce mod vit dans tools/ : il n'est jamais livré (make dist).

if not core.settings:get_bool("amebots_dev.enabled", false) then
	core.log("warning", "[amebots_dev] présent mais désactivé (amebots_dev.enabled = false)")
	return
end

local world = core.get_worldpath()
local INBOX = world .. "/amebots_inbox.txt"
local OUTBOX = world .. "/amebots_outbox.txt"

-- Joueurs fictifs du monde de test (skill headless-server) : « dev » est l'administratrice (réglage name = dev),
-- Luffy0805 et Eolink des joueurs de confiance (Eolink écrit en anglais dans les scénarios), alice et bob des
-- joueurs ordinaires.
local JOUEURS = { "dev", "Luffy0805", "Eolink", "alice", "bob" }

local function strip(text)
	return (tostring(text or ""):gsub("\27%([^)]*%)", ""):gsub("\27.", ""))
end

local function out(to, text)
	local f = io.open(OUTBOX, "a")
	if f then
		f:write(("%d\t%s\t%s\n"):format(os.time(), to, (strip(text):gsub("\n", "\\n"))))
		f:close()
	end
end

-- Capture de tout ce qui part dans le chat.
local real_send_all, real_send_player = core.chat_send_all, core.chat_send_player
core.chat_send_all = function(text, ...)
	out("*", text)
	return real_send_all(text, ...)
end
core.chat_send_player = function(name, text, ...)
	out(name, text)
	return real_send_player(name, text, ...)
end

-- Un message de chat comme le moteur le traite : callbacks dans l'ordre jusqu'au premier qui le consomme (le
-- premier est celui du moteur pour les commandes « / ») ; sinon diffusion publique.
local function chat(name, message)
	core.log("action", ("[amebots_dev] %s> %s"):format(name, message))
	out("<" .. name, message)
	for _, f in ipairs(core.registered_on_chat_messages) do
		local ok, consumed = pcall(f, name, message)
		if not ok then
			core.log("error", "[amebots_dev] erreur dans un callback de chat : " .. tostring(consumed))
			out(name, "ERREUR Lua : " .. tostring(consumed))
			return
		end
		if consumed then return end
	end
	core.chat_send_all("<" .. name .. "> " .. message)
end

-- Trajets des bots pour la vue de dessus (tools/render_carte.py) : une position par seconde quand le bot a changé de
-- colonne, 2 000 au plus par bot.
local trajets = {}
local function noter_trajets()
	for _, f in ipairs(amebots.fiches.liste) do
		local o = amebots.presence.entite.objet(f.nom)
		if o then
			local p = amebots.presence.entite.noeud(o:get_pos())
			local t = trajets[f.nom] or {}
			trajets[f.nom] = t
			local d = t[#t]
			if not d or d[1] ~= p.x or d[2] ~= p.z then
				t[#t + 1] = { p.x, p.z }
				if #t > 2000 then table.remove(t, 1) end
			end
		end
	end
end

-- « carte<TAB>rayon » : vue de dessus autour de la base (ou de la ville, s'il y en a une : J10b) ->
-- <monde>/amebots_carte.json (sol de chaque colonne, zones, blocs de protection, repères, bots et trajets). La région
-- est d'abord générée (emerge), puis lue d'un bloc.
local function exporter_carte(rayon)
	rayon = math.max(8, math.min(tonumber(rayon) or 40, 96))
	local c = amebots.cfg.base or amebots.presence.centre()
	local v = amebots.ville.toutes()[#amebots.ville.toutes()]
	if v then -- la ville entière, plutôt que la base
		rayon = math.floor(v.cote / 2) + 6
		c = { x = v.x0 + math.floor(v.cote / 2), y = v.bas, z = v.z0 + math.floor(v.cote / 2) }
	end
	local x1, x2, z1, z2, y1, y2 = c.x - rayon, c.x + rayon, c.z - rayon, c.z + rayon, c.y - 32, c.y + 48
	local p1, p2 = { x = x1, y = y1, z = z1 }, { x = x2, y = y2, z = z2 }
	core.emerge_area(p1, p2, function(_, _, restant)
		if restant > 0 then return end
		local vm = core.get_voxel_manip()
		local e1, e2 = vm:read_from_map(p1, p2)
		local zone = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 })
		local data = vm:get_data()
		local air, ignore = core.get_content_id("air"), core.get_content_id("ignore")
		local noeuds, index, sol = {}, {}, {}
		for z = z1, z2 do
			for x = x1, x2 do
				local col = false -- colonne vide ou non chargée
				for y = y2, y1, -1 do
					local id = data[zone:index(x, y, z)]
					if id ~= air and id ~= ignore then
						local nom = core.get_name_from_content_id(id)
						if not index[nom] then noeuds[#noeuds + 1] = nom; index[nom] = #noeuds - 1 end
						col = { y, index[nom] }
						break
					end
				end
				sol[#sol + 1] = col
			end
		end
		local zones = {}
		if areas then
			local ids = {}
			for id in pairs(areas.areas) do ids[#ids + 1] = id end
			table.sort(ids)
			for _, id in ipairs(ids) do
				local a = areas.areas[id]
				local humain = not amebots.fiches.par_nom[a.owner]
				if humain and amebots.zones.chevauche(a.pos1, a.pos2, p1, p2) then
					zones[#zones + 1] = { owner = a.owner, nom = a.name, p1 = a.pos1, p2 = a.pos2, humain = true }
				end
			end
		end
		local ids = {}
		for id in pairs(amebots.zones.zones()) do ids[#ids + 1] = tonumber(id) end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local z = amebots.zones.zones()[tostring(id)]
			if amebots.zones.chevauche(z.p1, z.p2, p1, p2) then
				zones[#zones + 1] = { owner = z.bot, nom = z.type, p1 = z.p1, p2 = z.p2, humain = false }
			end
		end
		local protecteurs = {}
		for _, p in ipairs(core.find_nodes_in_area(p1, p2, amebots.zones.PROTECTEURS)) do
			protecteurs[#protecteurs + 1] = { x = p.x, z = p.z, owner = core.get_meta(p):get_string("owner") }
		end
		local bots = {}
		for _, f in ipairs(amebots.fiches.liste) do
			local o = amebots.presence.entite.objet(f.nom)
			if o or trajets[f.nom] then
				bots[#bots + 1] = { nom = f.nom, surnom = f.surnom, couleur = f.couleur,
					pos = o and amebots.presence.entite.noeud(o:get_pos()) or nil, trajet = trajets[f.nom] or {} }
			end
		end
		local fh = io.open(world .. "/amebots_carte.json", "w")
		if fh then
			fh:write(core.write_json({ x1 = x1, z1 = z1, x2 = x2, z2 = z2, noeuds = noeuds, sol = sol, zones = zones,
				protecteurs = protecteurs, reperes = amebots.zones.reperes(), bots = bots, ville = v }))
			fh:close()
		end
		core.log("action", ("[amebots_dev] carte écrite (%d × %d colonnes)"):format(x2 - x1 + 1, z2 - z1 + 1))
	end)
end

-- Vues des bots « comme si on les voyait jouer » (tools/client.sh) : le joueur « photo » est un client du jeu sans
-- privilège. Il se tient à plus de 16 blocs du sujet, hors de portée de l'outil observer (les bots ne le voient pas,
-- leur comportement ne change pas), et cadre au téléobjectif ; interface masquée, chat visible.
local PHOTO = "photo"

core.register_on_joinplayer(function(joueur)
	if joueur:get_player_name() ~= PHOTO then return end
	joueur:hud_set_flags({ hotbar = false, healthbar = false, crosshair = false, wielditem = false, breathbar = false,
		minimap = false, minimap_radar = false })
	joueur:set_physics_override({ speed = 0, jump = 0, gravity = 0 })
	joueur:set_properties({ pointable = false, is_visible = false, makes_footstep_sound = false })
	joueur:set_armor_groups({ immortal = 1 })
	core.log("action", "[amebots_dev] photo prêt")
end)

local function libre(p)
	local n = core.get_node(p).name
	return n == "air"
end

-- Point de vue dégagé sur la cible : 16 directions, quelques hauteurs ; position des yeux, ou nil.
local function point_de_vue(cible, large)
	local dist = large and 34 or 18
	local tete = { x = cible.x, y = cible.y + 1.2, z = cible.z }
	for _, h in ipairs(large and { 14, 20, 26 } or { 3, 6, 9, 12 }) do
		for i = 0, 15 do
			local a = i * math.pi / 8
			local oeil = { x = cible.x + dist * math.cos(a), y = cible.y + h, z = cible.z + dist * math.sin(a) }
			if libre(vector.round(oeil)) and libre(vector.round({ x = oeil.x, y = oeil.y - 1, z = oeil.z }))
					and core.line_of_sight(oeil, tete) then
				return oeil, tete
			end
		end
	end
end

-- « photo<TAB>sujet<TAB>cadrage » : sujet = surnom d'un bot, « A+B » (entre deux bots), « base », ou
-- « journal:<surnom> » (sa page du soir). Réponse dans
-- <monde>/amebots_photo.txt : « ok … » ou la raison.
local function photo(sujet, cadrage)
	local function repondre(s)
		local f = io.open(world .. "/amebots_photo.txt", "w")
		if f then f:write(s, "\n"); f:close() end
	end
	local joueur = core.get_player_by_name(PHOTO)
	if not joueur then return repondre("joueur photo absent") end
	local lu = (sujet or ""):match("^journal:(.+)$")
	if lu then -- la page « Journaux du soir » d'unified_inventory, comme l'administratrice la voit
		local ui, rang = rawget(_G, "unified_inventory"), nil
		for i, f in ipairs(amebots.fiches.liste) do if f == amebots.trouver(lu) then rang = i end end
		if not ui or not rang then return repondre("pas de journal : " .. lu) end
		table.insert(amebots.cfg.admins, PHOTO)
		local function montrer()
			core.show_formspec(PHOTO, "amebots_dev:page", ui.get_formspec(joueur, "amebots_soir"))
		end
		amebots.page_soir.clic(PHOTO, { ["amebots_soir_" .. rang] = "x" })
		montrer()
		return core.after(1.5, function() -- l'image est arrivée
			montrer()
			table.remove(amebots.cfg.admins)
			repondre("ok " .. lu)
		end)
	end
	local points = {}
	for nom in (sujet or ""):gmatch("[^+]+") do
		local f = amebots.trouver(nom)
		local o = f and amebots.presence.entite.objet(f.nom)
		if o then
			points[#points + 1] = o:get_pos()
		elseif amebots.normaliser(nom) == "base" then
			points[#points + 1] = amebots.cfg.base or amebots.presence.centre()
		end
	end
	if #points == 0 then return repondre("sujet introuvable : " .. tostring(sujet)) end
	local c = { x = 0, y = 0, z = 0 }
	for _, p in ipairs(points) do c = vector.add(c, vector.divide(p, #points)) end
	local large = cadrage == "large"
	local oeil, tete = point_de_vue(c, large)
	if not oeil then return repondre("pas de point de vue dégagé") end
	local d = vector.subtract(tete, oeil)
	joueur:set_pos({ x = oeil.x, y = oeil.y - joueur:get_properties().eye_height, z = oeil.z })
	joueur:set_look_horizontal(math.atan2(-d.x, d.z))
	joueur:set_look_vertical(-math.atan2(d.y, math.sqrt(d.x * d.x + d.z * d.z)))
	joueur:set_fov(large and 60 or (#points > 1 and 30 or 22), false)
	repondre(("ok %s %s"):format(core.pos_to_string(vector.round(oeil)), large and "large" or "proche"))
end

-- « ville » : ce que les bots ont changé dans la ville depuis qu'elle est fondée ; tout doit être dans une parcelle à
-- eux, ou sous la ville pour les mineurs (scénario `ville`). Bilan au journal du serveur.
local function controler_ville()
	local v = amebots.ville.toutes()[#amebots.ville.toutes()]
	if not v then return core.log("action", "[amebots_dev] ville : aucune") end
	local n, dehors, metiers = 0, 0, {}
	for bot, j in pairs(amebots.annulation.entrees) do
		for i = j.debut, j.fin do
			local e = j[i]
			local p = e and not e.annulee and e.t >= v.t and e.pos
			if p and p.x >= v.x0 and p.x < v.x0 + v.cote and p.z >= v.z0 and p.z < v.z0 + v.cote then
				n = n + 1
				local bon = p.y <= (amebots.ville.plans.dessous(v, p.x - v.x0, p.z - v.z0) or -31000)
				for _, q in ipairs(v.parcelles) do
					bon = bon or q.bot == bot and p.x >= q.x0 and p.x <= q.x1 and p.z >= q.z0 and p.z <= q.z1
				end
				if not bon then dehors = dehors + 1 end
			end
		end
	end
	local finies, k = 0, 0
	for _, p in ipairs(v.parcelles) do
		if p.etat == "finie" then finies = finies + 1; metiers[p.bot] = true end
	end
	for _ in pairs(metiers) do k = k + 1 end
	core.log("action", ("[amebots_dev] ville « %s » : %d blocs changés, %d hors des parcelles ; %d finies par %d métiers")
		:format(v.nom, n, dehors, finies, k))
end

-- « vue » : la ville bâtie, pour tools/render_build.py -> <monde>/amebots_ville.json. Seulement ce qui se voit :
-- un bloc enfoui ne ferait que ralentir le dessin.
local function exporter_ville()
	local v = amebots.ville.toutes()[#amebots.ville.toutes()]
	if not v then return core.log("action", "[amebots_dev] vue : aucune ville") end
	local p1 = { x = v.x0, y = v.bas - 1, z = v.z0 }
	local p2 = { x = v.x0 + v.cote - 1, y = v.haut + 26, z = v.z0 + v.cote - 1 }
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(vector.subtract(p1, 1), vector.add(p2, 1))
	local za, data, p2data = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data(), vm:get_param2_data()
	local jour, noms, noeuds = {}, {}, {}
	local function clair(id) -- voit-on au travers ?
		if jour[id] == nil then
			noms[id] = core.get_name_from_content_id(id)
			local d = core.registered_nodes[noms[id]] or {}
			jour[id] = not (d.drawtype == nil or d.drawtype == "normal")
		end
		return jour[id]
	end
	local pas = { 1, -1, za.ystride, -za.ystride, za.zstride, -za.zstride }
	for x = p1.x, p2.x do for y = p1.y, p2.y do for z = p1.z, p2.z do
		local i = za:index(x, y, z)
		clair(data[i])
		local nom, vu = noms[data[i]], false
		if nom ~= "air" and nom ~= "ignore" then
			for _, d in ipairs(pas) do vu = vu or clair(data[i + d]) end
		end
		if vu then noeuds[#noeuds + 1] = { x, y, z, nom, p2data[i] } end
	end end end
	local fh = io.open(world .. "/amebots_ville.json", "w")
	if fh then
		fh:write(core.write_json({ noeuds = noeuds }))
		fh:close()
	end
	core.log("action", ("[amebots_dev] vue de la ville écrite : %d blocs"):format(#noeuds))
end

-- Mise en place d'un scénario (tools/scenario.py, étape « monde »). Chaque ordre répond dans le journal du serveur.
local function pieds_de(nom)
	local f = amebots.trouver(nom)
	local o = f and amebots.presence.entite.objet(f.nom)
	return o and amebots.presence.entite.noeud(o:get_pos()), f
end

local function garnir(nom, pile)
	local _, f = pieds_de(nom)
	if not f or not core.registered_items[ItemStack(pile):get_name()] then
		return core.log("warning", "[amebots_dev] objet : bot ou objet inconnu : " .. nom .. " " .. pile)
	end
	amebots.actions.inventaire.get(f.nom):add_item("main", pile)
	amebots.actions.inventaire.sauver(f.nom)
	core.log("action", ("[amebots_dev] %s reçoit %s"):format(f.nom, pile))
end

-- Sol sec d'une colonne déjà chargée (on passe sous les feuillages ; jamais un tronc, jamais l'eau), ou nil.
local function sol_sec(x, z)
	local air = 0
	for y = 40, -20, -1 do
		local nom = core.get_node({ x = x, y = y, z = z }).name
		local d = core.registered_nodes[nom] or {}
		if nom == "ignore" or (d.liquidtype or "none") ~= "none" then return nil end
		if d.walkable == false then
			air = air + 1
		elseif (d.groups or {}).leaves or (d.groups or {}).tree then
			air = 0
		else
			return air >= 2 and y + 1 or nil
		end
	end
end

-- Entrée de mine : la colonne la plus proche de (x, z), à `rayon` blocs au plus, au sec, à 8 blocs près de
-- la hauteur de la base, où ce bot peut aller à pied. Le relief de la carte de dev décide ; le scénario ne
-- connaît que les repères : l'entrée, et « <repère>_centre », 20 blocs à l'est (milieu d'une mine qui part vers l'est).
local function chercher_entree(nom, reste)
	local x, z, rayon, repere = reste:match("^(-?%d+),(-?%d+) (%d+) (%S+)$")
	local p, f = pieds_de(nom)
	if not x or not p then
		return core.log("warning", "[amebots_dev] entree : ordre invalide : " .. nom .. " " .. reste)
	end
	x, z, rayon = tonumber(x), tonumber(z), math.min(tonumber(rayon), 24)
	local r = rayon + 2
	local p1, p2 = { x = x - r, y = -24, z = z - r }, { x = x + r, y = 44, z = z + r }
	core.emerge_area(p1, p2, function(_, _, restant)
		if restant > 0 then return end
		core.after(0, function()
			local base = amebots.cfg.base or p
			local places = {}
			for dx = -rayon, rayon do
				for dz = -rayon, rayon do
					local y = sol_sec(x + dx, z + dz)
					if y and math.abs(y - base.y) <= 8 then
						places[#places + 1] = { x = x + dx, y = y, z = z + dz, d = dx * dx + dz * dz }
					end
				end
			end
			table.sort(places, function(a, b)
				if a.d ~= b.d then return a.d < b.d end
				if a.x ~= b.x then return a.x < b.x end
				return a.z < b.z
			end)
			for i = 1, #places, math.max(1, math.floor(#places / 24)) do -- 24 chemins calculés au plus
				local q = { x = places[i].x, y = places[i].y, z = places[i].z }
				if amebots.deplacement.chemin(f.nom, p, q, "marche") then
					amebots.zones.repere(repere, q)
					amebots.zones.repere(repere .. "_centre", { x = q.x + 20, y = q.y, z = q.z })
					return core.log("action", ("[amebots_dev] repère %s : %s"):format(repere, core.pos_to_string(q)))
				end
			end
			local ici = core.get_node({ x = x, y = base.y, z = z }).name
			core.log("warning", ("[amebots_dev] entree : aucune place à pied (%d colonnes au sec ; %s à la hauteur de la base)")
				:format(#places, ici))
			for dz = rayon, -rayon, -4 do -- le relief, du nord au sud : hauteur du sol, « . » sans place au sec
				local ligne = {}
				for dx = -rayon, rayon, 4 do ligne[#ligne + 1] = ("%4s"):format(sol_sec(x + dx, z + dz) or ".") end
				core.log("action", ("[amebots_dev] relief z %4d, x de %d : %s"):format(z + dz, x - rayon, table.concat(ligne)))
			end
		end)
	end)
end

local function poser_nature(nom, reste)
	local dx, dy, dz, noeud, repere = reste:match("^(-?%d+),(-?%d+),(-?%d+) (%S+) ?(%S*)$")
	local p = pieds_de(nom)
	if not p or not noeud or not core.registered_nodes[noeud] then
		return core.log("warning", "[amebots_dev] poser : ordre invalide : " .. nom .. " " .. reste)
	end
	local q = { x = p.x + tonumber(dx), y = p.y + tonumber(dy), z = p.z + tonumber(dz) }
	core.set_node(q, { name = noeud })
	if repere ~= "" then amebots.zones.repere(repere, q) end
	core.log("action", ("[amebots_dev] nature : %s en %s"):format(noeud, core.pos_to_string(q)))
end

local function remplir_nature(nom, reste)
	local x1, y1, z1, x2, y2, z2, noeud = reste:match("^(-?%d+),(-?%d+),(-?%d+) (-?%d+),(-?%d+),(-?%d+) (%S+)$")
	local p = pieds_de(nom)
	if not p or not noeud or not core.registered_nodes[noeud] then
		return core.log("warning", "[amebots_dev] remplir : ordre invalide : " .. nom .. " " .. reste)
	end
	local a = { x = p.x + tonumber(x1), y = p.y + tonumber(y1), z = p.z + tonumber(z1) }
	local b = { x = p.x + tonumber(x2), y = p.y + tonumber(y2), z = p.z + tonumber(z2) }
	a, b = vector.sort(a, b)
	if (b.x - a.x + 1) * (b.y - a.y + 1) * (b.z - a.z + 1) > 4000 then
		return core.log("warning", "[amebots_dev] remplir : boîte trop grande")
	end
	core.emerge_area(a, b, function(_, _, restant) -- au-delà de la carte déjà générée, rien ne se pose
		if restant > 0 then return end
		core.after(0, function()
			for x = a.x, b.x do
				for y = a.y, b.y do
					for z = a.z, b.z do core.set_node({ x = x, y = y, z = z }, { name = noeud }) end
				end
			end
			core.log("action", ("[amebots_dev] roche : %s de %s à %s"):format(noeud, core.pos_to_string(a),
				core.pos_to_string(b)))
		end)
	end)
end

local function amener_bete(nom, reste)
	local dx, dy, dz, entite, maitre = reste:match("^(-?%d+),(-?%d+),(-?%d+) (%S+) ?(%S*)$")
	local p = pieds_de(nom)
	if not p or not entite or not core.registered_entities[entite] then
		return core.log("warning", "[amebots_dev] bete : ordre invalide : " .. nom .. " " .. reste)
	end
	local o = core.add_entity({ x = p.x + tonumber(dx), y = p.y + tonumber(dy) + 1, z = p.z + tonumber(dz) }, entite)
	local e = o and o:get_luaentity()
	if e and maitre ~= "" then e.tamed, e.owner = true, maitre end
	core.log("action", ("[amebots_dev] bête : %s %s"):format(entite, maitre ~= "" and ("à " .. maitre) or "sauvage"))
end

-- Les blocs de carte voisins sont d'abord réveillés, trois secondes : une bête d'un bloc inactif n'existe pas pour le
-- moteur, et gardait sa fatigue quand Sillon restait au bord de l'enclos (constaté au J8).
local function reposer(nom)
	local p = pieds_de(nom)
	if not p then return core.log("warning", "[amebots_dev] repos : bot absent : " .. tostring(nom)) end
	local blocs = {}
	for dx = -16, 16, 16 do
		for dz = -16, 16, 16 do
			local q = { x = p.x + dx, y = p.y, z = p.z + dz }
			if core.forceload_block(q, true, 64) then blocs[#blocs + 1] = q end
		end
	end
	core.after(3, function()
		local n = 0
		for _, o in ipairs(core.get_objects_inside_radius(p, 24)) do
			local e = o:get_luaentity()
			if e and e.hornytimer and not e.child then e.horny, e.hornytimer, n = false, 0, n + 1 end
		end
		for _, q in ipairs(blocs) do core.forceload_free_block(q, true) end
		core.log("action", ("[amebots_dev] bêtes reposées : %d"):format(n))
	end)
end

local function compter(nom, reste)
	local noeud, repere = reste:match("^(%S+) (.+)$")
	local p = repere and amebots.zones.reperes()[repere]
	if not p then return core.log("warning", "[amebots_dev] compter : ordre invalide : " .. nom .. " " .. reste) end
	local blocs = {}
	for dx = -8, 8, 16 do for dz = -8, 8, 16 do
		local q = { x = p.x + dx, y = p.y, z = p.z + dz }
		if core.forceload_block(q, true, 64) then blocs[#blocs + 1] = q end
	end end
	core.after(6, function()
		local l = core.find_nodes_in_area(vector.subtract(p, 16), vector.add(p, 16), { noeud })
		for _, q in ipairs(blocs) do core.forceload_free_block(q, true) end
		core.log("action", ("[amebots_dev] compte %s : %d (heure %.2f)"):format(noeud, #l, core.get_timeofday()))
	end)
end

local function regler_sante(nom, n)
	local _, f = pieds_de(nom)
	if f and tonumber(n) then amebots.etat.bot(amebots.e, f.nom).pv = math.max(1, math.min(20, tonumber(n))) end
	core.log("action", ("[amebots_dev] santé de %s : %s"):format(nom, n))
end

local function run_line(line)
	local kind, a, b = line:match("^(%w+)\t([^\t]*)\t?(.*)$")
	if kind == "say" and a ~= "" and b ~= "" then
		chat(a, b)
	elseif kind == "admin" and a ~= "" then
		chat("dev", "/amebots " .. a)
	elseif kind == "carte" then
		exporter_carte(a)
	elseif kind == "ville" then
		controler_ville()
	elseif kind == "vue" then
		exporter_ville()
	elseif kind == "photo" and a ~= "" then
		photo(a, b)
	elseif kind == "objet" and a ~= "" and b ~= "" then
		garnir(a, b)
	elseif kind == "entree" and a ~= "" then
		chercher_entree(a, b)
	elseif kind == "poser" and a ~= "" then
		poser_nature(a, b)
	elseif kind == "remplir" and a ~= "" then
		remplir_nature(a, b)
	elseif kind == "bete" and a ~= "" then
		amener_bete(a, b)
	elseif kind == "repos" and a ~= "" then
		reposer(a)
	elseif kind == "sante" and a ~= "" then
		regler_sante(a, b)
	elseif kind == "jour" then
		core.set_timeofday(0.4)
	elseif kind == "nuit" then
		core.set_timeofday(0)
	elseif kind == "compter" and a ~= "" then
		compter(a, b)
	else
		core.log("warning", "[amebots_dev] ligne ignorée : " .. line)
	end
end

-- État des bots pour tools/server.sh bots : <monde>/amebots_state.json, réécrit toutes les 5 s.
local function ecrire_etat()
	local bots = {}
	for _, f in ipairs(amebots.fiches.liste) do
		local b = amebots.e.bots[f.nom] or {}
		bots[#bots + 1] = { nom = f.nom, surnom = f.surnom, present = b.present == true,
			actif = amebots.etat.actif(amebots.e, f.nom), pause = b.pause, pos = b.pos,
			corps = amebots.presence.entite.objet(f.nom) ~= nil, bloc_tenu = amebots.presence.carte.tenus[f.nom] ~= nil,
			privileges = core.privs_to_string(core.get_player_privs(f.nom), ",") }
	end
	local f = io.open(world .. "/amebots_state.json", "w")
	if f then
		f:write(core.write_json({ t = os.time(), urgence = amebots.e.urgence, bots = bots }, true))
		f:close()
	end
end

-- Journal de décisions pour tools/server.sh journal : <monde>/amebots_journal.json (20 dernières par bot), réécrit
-- seulement quand une décision a été ajoutée ou complétée.
local derniere_copie = ""
local function ecrire_journal()
	if not amebots.journal then return end
	local t = {}
	for _, f in ipairs(amebots.fiches.liste) do t[f.surnom] = amebots.journal.derniers(f.nom, 20) end
	local texte = core.write_json(t)
	if texte == derniere_copie then return end
	derniere_copie = texte
	local fh = io.open(world .. "/amebots_journal.json", "w")
	if fh then fh:write(texte); fh:close() end
end

local acc, depuis_etat = 0, 0
core.register_globalstep(function(dtime)
	acc = acc + dtime
	if acc < 0.5 then return end
	depuis_etat = depuis_etat + acc
	acc = 0
	noter_trajets()
	if depuis_etat >= 5 then depuis_etat = 0; ecrire_etat(); ecrire_journal() end
	local f = io.open(INBOX, "r")
	if not f then return end
	local data = f:read("*a")
	f:close()
	if data == "" then return end
	local w = io.open(INBOX, "w")
	if w then w:close() end
	for line in data:gmatch("[^\n]+") do run_line(line) end
end)

-- Comptes des joueurs fictifs : sans compte, core.check_player_privs échoue pour tout le monde (même « dev »).
-- Au premier pas du serveur : la base d'authentification est interdite pendant le chargement des mods.
core.after(0, function()
	local auth = core.get_auth_handler()
	for _, name in ipairs(JOUEURS) do
		if not auth.get_auth(name) then
			auth.create_auth(name, core.get_password_hash(name, tostring(math.random()) .. os.time()))
			core.log("action", "[amebots_dev] compte fictif créé : " .. name)
		end
	end
end)

-- Monde de test (skill headless-server), créé une seule fois : zones d'humains fictifs (maison d'alice DANS le
-- territoire, bloc de protection de bob au bord, zone de Luffy0805), base commune des bots et repère « base ».
local function monde_de_test()
	local marque = world .. "/amebots_dev_monde.txt"
	local f = io.open(marque, "r")
	if f then f:close(); return end
	local function sol(x, z) return { x = x, y = (core.get_spawn_level(x, z) or 9), z = z } end
	if areas then
		local a = sol(40, 30)
		areas:add("alice", "maison d'alice", { x = 35, y = a.y - 5, z = 25 }, { x = 45, y = a.y + 15, z = 35 }, nil)
		local l = sol(-60, -60)
		areas:add("Luffy0805", "zone de Luffy0805", { x = -65, y = l.y - 5, z = -65 }, { x = -55, y = l.y + 15, z = -55 },
			nil)
		areas:save()
	end
	if core.get_modpath("protector") then
		local b = sol(94, 0)
		core.set_node(b, { name = "protector:protect" })
		core.get_meta(b):set_string("owner", "bob")
	end
	local base = amebots.cfg.base or { x = 0, y = 9, z = 0 }
	local p1, p2 = { x = base.x - 8, y = base.y - 8, z = base.z - 8 }, { x = base.x + 8, y = base.y + 15, z = base.z + 8 }
	local premier = amebots.fiches.liste[1]
	local refus = amebots.zones.refus_ouverture(premier, "base", p1, p2, true)
	if refus then
		core.log("warning", "[amebots_dev] base commune non ouverte : " .. refus)
	else
		local invites = {}
		for i = 2, #amebots.fiches.liste do invites[#invites + 1] = amebots.fiches.liste[i].nom end
		amebots.zones.ouvrir(premier, "base", p1, p2, invites, "amebots_dev")
	end
	amebots.zones.repere("base", base)
	local m = io.open(marque, "w")
	if m then m:write(os.date()); m:close() end
	core.log("action", "[amebots_dev] monde de test créé (alice, bob, Luffy0805, base commune)")
end

core.after(2, monde_de_test)

core.register_on_mods_loaded(function()
	-- Objets réellement enregistrés (« nom<TAB>description ») : palettes, catalogues, vérification des fiches.
	local names = {}
	for name in pairs(core.registered_items) do
		if name ~= "" and name ~= "air" and name ~= "ignore" and name ~= "unknown" then names[#names + 1] = name end
	end
	table.sort(names)
	local f = io.open(world .. "/registered_items.txt", "w")
	if not f then return end
	for _, name in ipairs(names) do
		f:write(name, "\t", (strip(core.registered_items[name].description or ""):gsub("\n.*", "")), "\n")
	end
	f:close()
	core.log("action", ("[amebots_dev] %d objets listés dans registered_items.txt"):format(#names))
	-- Alias (« alias<TAB>nom réel ») : moreblocks fait des escaliers de minetest_game des alias des siens.
	local alias = {}
	for a in pairs(core.registered_aliases) do alias[#alias + 1] = a end
	table.sort(alias)
	local fa = io.open(world .. "/registered_aliases.txt", "w")
	if fa then
		for _, a in ipairs(alias) do fa:write(a, "\t", core.registered_aliases[a], "\n") end
		fa:close()
	end
	-- Boîtes d'un nœud (dessin d'un nodebox ; à défaut, ce qu'on en sélectionne : pour un modèle qu'on ne sait pas lire)
	local function boites_de(def)
		local b = def.drawtype == "nodebox" and def.node_box or def.selection_box or def.collision_box
		if type(b) ~= "table" or b.type == "regular" then return nil end
		local t = {}
		for _, cle in ipairs({ "fixed", "wall_side" }) do
			local v = b[cle]
			if type(v) == "table" then
				for _, x in ipairs(type(v[1]) == "table" and v or { v }) do if #x == 6 then t[#t + 1] = x end end
			end
		end
		return #t > 0 and t or nil
	end
	-- Textures, forme et orientation de chaque nœud : rendus des constructions sans client (tools/render_build.py).
	local nodes = {}
	for _, name in ipairs(names) do
		local def = core.registered_nodes[name]
		if def then
			local tiles = {}
			for i, tile in ipairs(def.tiles or {}) do
				tiles[i] = type(tile) == "table" and (tile.name or tile.image or "") or tostring(tile)
			end
			-- et de quoi construire le catalogue des conceptions hors du moteur (plans/catalogue.lua)
			nodes[name] = { tiles = tiles, drawtype = def.drawtype or "normal", paramtype2 = def.paramtype2 or "none",
				groups = def.groups, light_source = def.light_source, walkable = def.walkable,
				is_ground_content = def.is_ground_content, liquidtype = def.liquidtype,
				interactif = def.on_construct ~= nil or def.on_rightclick ~= nil,
				boites = boites_de(def), mesh = def.mesh, echelle = def.visual_scale,
				scie = (rawget(_G, "circular_saw") or { known_nodes = {} }).known_nodes[name],
				description = strip(def.description or ""):gsub("\n.*", "") }
		end
	end
	local fn = io.open(world .. "/registered_nodes.json", "w")
	if fn then
		fn:write(core.write_json(nodes))
		fn:close()
	end
end)

-- « /dev_terre » : première colonne de terre ferme en spirale autour de l'origine (core.get_spawn_level, sans
-- charger la carte), pour choisir amebots_base sur une carte réelle.
core.register_chatcommand("dev_terre", {
	description = "dev : terre ferme la plus proche de l'origine",
	func = function()
		for r = 0, 400, 8 do
			for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r }, { r, r }, { -r, -r }, { r, -r }, { -r, r } }) do
				local y = core.get_spawn_level(d[1], d[2])
				if y then return true, ("terre ferme : %d,%d,%d"):format(d[1], y, d[2]) end
			end
		end
		return false, "pas de terre ferme à moins de 400 blocs"
	end,
})

-- « /dev_colonne <x> <z> [y] » : nœuds d'une colonne autour de y (défaut : hauteur d'amebots_base), pour comprendre un
-- refus de déplacement sur la carte de dev.
core.register_chatcommand("dev_colonne", {
	params = "<x> <z> [y]",
	description = "dev : nœuds d'une colonne",
	privs = { server = true },
	func = function(_, param)
		local x, z, y = param:match("^(%-?%d+)%s+(%-?%d+)%s*(%-?%d*)$")
		if not x then return false, "usage : /dev_colonne <x> <z> [y]" end
		y = tonumber(y) or (amebots.cfg.base or { y = 8 }).y
		local t = {}
		for yy = y + 6, y - 10, -1 do
			t[#t + 1] = yy .. " " .. core.get_node({ x = tonumber(x), y = yy, z = tonumber(z) }).name
		end
		return true, table.concat(t, ", ")
	end,
})

-- « /dev_ville <cote> » : où une ville tiendrait-elle sur cette carte ? Le vrai compilateur, à blanc, tous les 16 blocs
-- du territoire, avec le programme d'essai ville_essai.json de ce dossier ; les meilleurs lieux au journal du serveur.
core.register_chatcommand("dev_ville", {
	params = "<cote>",
	description = "dev : lieux où fonder une ville",
	privs = { server = true },
	func = function(_, param)
		local cote = tonumber(param)
		local f = io.open(core.get_modpath("amebots_dev") .. "/ville_essai.json")
		local prog = f and core.parse_json(f:read("*a"))
		if f then f:close() end
		if not prog or not cote or cote < 48 or cote > 128 then return false, "usage : /dev_ville <cote 48 à 128>" end
		local t, base = amebots.cfg.territoire, amebots.cfg.base or amebots.presence.centre()
		local lieux, trouves = {}, {}
		for x = t.x1 + 1, t.x2 - cote, 16 do for z = t.z1 + 1, t.z2 - cote, 16 do lieux[#lieux + 1] = { x, z } end end
		local function suivant(i)
			local l = lieux[i]
			if not l then
				table.sort(trouves, function(a, b) return a.n > b.n end)
				for k = 1, math.min(8, #trouves) do core.log("action", "[amebots_dev] ville : " .. trouves[k].dit) end
				return core.log("action", ("[amebots_dev] ville : %d lieux essayés, %d possibles"):format(#lieux, #trouves))
			end
			amebots.esprit.ville.relever(l[1], l[2], cote, base.y, function(r)
				local plan = amebots.ville.plans.compiler(table.copy(prog), { cote = cote,
					sol = function(x, z) return r.y[z * cote + x] end, eau = function(x, z) return r.eau[z * cote + x] end,
					pris = amebots.esprit.ville.deja_pris(l[1], l[2]) })
				local c = { x = l[1] + math.floor(cote / 2), y = base.y, z = l[2] + math.floor(cote / 2) }
				local non = amebots.zones.refus_ouverture(amebots.fiches.liste[1], "ville", amebots.ville.boite(l[1], l[2], cote,
					base.y - 20, base.y + 20))
				if plan and not non then
					local quoi = {}
					for k, p in ipairs(plan.parcelles) do quoi[k] = p.fonction end
					trouves[#trouves + 1] = { n = #plan.parcelles, dit = ("%s : %d parcelles, %d retirées, relief %d : %s"):format(
						core.pos_to_string(c), #plan.parcelles, #plan.retirees, plan.haut - plan.bas, table.concat(quoi, ", ")) }
				end
				core.after(0, suivant, i + 1)
			end)
		end
		core.emerge_area({ x = t.x1, y = base.y - 40, z = t.z1 }, { x = t.x2, y = base.y + 40, z = t.z2 },
			function(_, _, reste) if reste == 0 then suivant(1) end end)
		return true, ("%d lieux à essayer : réponse au journal"):format(#lieux)
	end,
})

core.log("action", "[amebots_dev] actif : " .. INBOX .. " -> " .. OUTBOX)
