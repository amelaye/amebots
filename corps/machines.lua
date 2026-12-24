-- Machines d'Inge dans le monde (docs/OUTILS.md §6, docs/SPEC.md §10.6 ; jalon J9) : ce que le serveur en sait (bornes
-- réelles, réseaux), le registre de celles que les bots ont posées, et ce qu'on y fait : régler, programmer,
-- afficher, alimenter. Tout passe par garde.verifier(bot, "inventaire" ou "regler", pos), et seulement pour une
-- machine de ce bot.
-- technic, mesecons et digilines ne notent pas de propriétaire : c'est ce registre qui le dit (mod storage
-- « machines », { ["x,y,z"] = { bot, role, t } }), et le nœud doit être encore de la même famille.
-- Avec corps/four.lua, corps/coffre.lua et corps/digtron.lua, seul module qui écrit dans l'inventaire d'un nœud.
local mp = amebots.modpath
local catalogue = dofile(mp .. "/plans/machines.lua")
local modeles = dofile(mp .. "/modeles/luacontroller.lua")

local techage_ = dofile(mp .. "/corps/techage.lua")

local M = { catalogue = catalogue, modeles = modeles, techage = techage_ }
local S = core.get_translator("amebots")

local SIX = catalogue.LIAISONS.cable_lv.voisins
local DOUZE = catalogue.LIAISONS.fil_mesecons.voisins
local SANS_COURANT = 15 -- secondes sans courant avant d'abandonner
local MARGE = 30        -- secondes de plus que prévu avant d'abandonner

local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
local function maintenant() return core.get_us_time() / 1e6 end
local function texte(s) return core.get_translated_string("fr", s or "") end

-- Registre -----------------------------------------------------------------------------------------------------------
local stockage, registre
function M.init(st)
	stockage = st
	local lu = stockage:get_string("machines")
	registre = lu ~= "" and core.parse_json(lu) or {}
	-- quelqu'un d'autre reprend la machine, ou en pose une au même endroit : elle n'est plus à ce bot
	local function autrui(pos, qui)
		local nom = qui and qui.get_player_name and qui:get_player_name() or ""
		local f = registre[cle(pos)]
		if f and nom ~= f.bot then M.oublier(pos) end
	end
	core.register_on_dignode(function(pos, _, qui) autrui(pos, qui) end)
	core.register_on_placenode(function(pos, _, qui) autrui(pos, qui) end)
end

local function sauver() stockage:set_string("machines", core.write_json(registre)) end

-- Une machine posée par un bot (corps/actions.lua, après la pose) ; un coffre seulement s'il fait partie d'une
-- installation (outils/machines.lua) : l'entrepôt, par exemple, n'est pas une machine.
function M.noter(bot, pos, objet, coffre)
	local role, def = catalogue.role(objet)
	if not role or ((def.contenant or def.explicite) and not coffre) then return end
	registre[cle(pos)] = { bot = bot, role = role, t = os.time() }
	sauver()
end

-- Le poste de commutation de technic verrouille ses deux blocs de carte une fois PAR SECONDE, et n'en rend qu'un verrou
-- quand on le retire : ils resteraient chargés pour toujours, et le quota du serveur se remplirait (relecture du
-- 2026-12-23, vérifié dans builtin/game/forceloading.lua). On rend autant de verrous qu'il a pu en prendre, par
-- paquets.
local PAQUET = 20000
local function rendre_carte(pos, reste)
	for _ = 1, math.min(PAQUET, reste) do
		core.forceload_free_block(pos)
		core.forceload_free_block({ x = pos.x, y = pos.y - 1, z = pos.z })
	end
	if reste > PAQUET then core.after(0.1, rendre_carte, pos, reste - PAQUET) end
end

function M.oublier(pos)
	local f = registre[cle(pos)]
	if f then
		registre[cle(pos)] = nil
		sauver()
		if f.role == "poste_commutation" then
			core.after(0, rendre_carte, vector.copy(pos), os.time() - (f.t or 0) + 10)
		end
	end
end

-- La fiche d'une machine encore en place, ou nil. Un bloc de carte endormi se relit ; jamais généré : on garde.
function M.fiche(pos)
	local f = registre[cle(pos)]
	if not f then return nil end
	local n = core.get_node_or_nil(pos)
	if not n then
		core.load_area(pos)
		n = core.get_node_or_nil(pos)
	end
	if n and n.name ~= "ignore" and catalogue.role(n.name) ~= f.role
			and n.name ~= catalogue.CATALOGUE[f.role].devient then
		M.oublier(pos)
		return nil
	end
	return f
end

function M.a_lui(bot, pos)
	local f = M.fiche(pos)
	if f then return f.bot == bot end
	-- les pièces d'un ascenseur (treuil, boutons), d'un télésiège, d'une voie, d'une machine à vapeur, les feux d'un
	-- carrefour et leur contrôleur : le registre n'a que la 1re
	local nom = core.get_node(pos).name
	return (nom:find("^celevator:") ~= nil or nom:find("^chair_lift:") ~= nil or nom:find("^power_generators:") ~= nil
		or nom:find("^advtrains[%l_]*:") ~= nil or nom:find("^streets:trafficlight_") ~= nil
		or nom:find("^ltc4000e:") ~= nil or catalogue.est_piece(nom)) and amebots.annulation.pose_par(bot, pos) ~= nil
end

local function position(k)
	local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
	return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end

-- Machines des bots dans cette boîte : { { pos, bot, role } }, triées.
function M.dans(p1, p2, bot)
	local cles, t = {}, {}
	for k, f in pairs(registre) do
		if (not bot or f.bot == bot) and amebots.zones.dedans(position(k), p1, p2) then cles[#cles + 1] = k end
	end
	table.sort(cles)
	for _, k in ipairs(cles) do
		local pos = position(k)
		local f = M.fiche(pos)
		if f then t[#t + 1] = { pos = pos, bot = f.bot, role = f.role } end
	end
	return t
end

-- Combien de vraies machines dans cette zone (le plafond « nombre raisonnable de machines » : garde.lua, contrôle 9).
function M.compter(zone)
	local n = 0
	for _, m in ipairs(M.dans(zone.p1, zone.p2)) do
		if catalogue.CATALOGUE[m.role].lourd then n = n + 1 end
	end
	return n
end

function M.est_lourde(objet)
	local _, def = catalogue.role(objet)
	return def ~= nil and def.lourd == true
end

-- Ce que le serveur sait ---------------------------------------------------------------------------------------------
function M.noeud(role)
	local d = catalogue.CATALOGUE[role]
	if not d or not rawget(core.registered_nodes, d.noeud) then return nil end
	for _, x in ipairs(d.pieces or {}) do
		if not x[1]:find("^group:") and not rawget(core.registered_nodes, x[1]) then return nil end
	end
	if d.allume and not rawget(core.registered_items, "fire:flint_and_steel") then return nil end
	local cache = (amebots.cfg.mods_caches or {})[d.noeud:match("^([^:]+):")]
	if cache or amebots.garde.en_liste_noire(d.noeud) then return nil end
	return d.noeud
end

-- Rôles et types de liaison présents sur ce serveur (d'une filière, ou de toutes) ; proposer des machines sans aucun
-- fil n'aurait pas de sens.
function M.roles(filiere)
	local t = {}
	for _, r in ipairs(catalogue.roles(filiere)) do if M.noeud(r) then t[#t + 1] = r end end
	return t
end

function M.liaisons(filiere)
	local t = {}
	for type, l in pairs(catalogue.LIAISONS) do
		if (not filiere or catalogue.dans_filiere(l, filiere))
				and (l.objet and rawget(core.registered_nodes, l.objet) or l.radio and techage_.present()) then
			t[#t + 1] = type
		end
	end
	table.sort(t)
	return t
end

-- Filières présentes : technic (avec mesecons, digilines, pipeworks), techage.
function M.filieres()
	local t = {}
	for _, f in ipairs(catalogue.FILIERES) do if #M.liaisons(f) > 0 then t[#t + 1] = f end end
	return t
end

function M.disponible() return #M.liaisons() > 0 end

local BORNES_CONTROLEUR = { { nom = "a", voisins = { { -1, 0, 0 } } }, { nom = "b", voisins = { { 0, 0, 1 } } },
	{ nom = "c", voisins = { { 1, 0, 0 } } }, { nom = "d", voisins = { { 0, 0, -1 } } } }

-- Des règles de mesecons, seulement celles qu'un fil peut suivre (il ne passe jamais à la verticale).
local function regles(liste)
	local t = {}
	for _, r in ipairs(mesecon.flattenrules(liste or {})) do
		for _, v in ipairs(DOUZE) do
			if v[1] == r.x and v[2] == r.y and v[3] == r.z then t[#t + 1] = v end
		end
	end
	return t
end

local function bornes_mesecons(def, noeud, role)
	local m, t = def.mesecons, {}
	if not m or m.conductor then return t end
	if catalogue.CATALOGUE[role or ""] and catalogue.CATALOGUE[role].programme then return BORNES_CONTROLEUR end
	if m.receptor then t[1] = { sens = "sortie", voisins = regles(mesecon.receptor_get_rules(noeud)) } end
	if m.effector then
		local e = regles(mesecon.effector_get_rules(noeud))
		if role and catalogue.CATALOGUE[role].porte and #e > 1 then -- porte à deux entrées : chacune la sienne
			for i, v in ipairs(e) do t[#t + 1] = { sens = "entree", nom = "entree" .. i, voisins = { v } } end
		else
			t[#t + 1] = { sens = "entree", voisins = e }
		end
	end
	return t
end

-- Côtés d'un appareil à tubes, d'après son orientation (pipeworks/autoplace_tubes.lua, nodeside).
local function bornes_tube(def, param2, role)
	local d = catalogue.CATALOGUE[role or ""]
	local avant = core.facedir_to_dir((param2 or 0) % 4)
	local droite = { avant.z, 0, -avant.x }
	if d and d.injecte then return { { sens = "sortie", voisins = { droite } } } end
	local cotes = def.tube and def.tube.connect_sides
	if not cotes or (def.groups or {}).tube then return {} end
	local v = {}
	local function cote(nom, x) if cotes[nom] then v[#v + 1] = x end end
	cote("right", droite)
	cote("left", { -droite[1], 0, -droite[3] })
	cote("back", { avant.x, 0, avant.z })
	cote("front", { -avant.x, 0, -avant.z })
	cote("top", { 0, 1, 0 })
	cote("bottom", { 0, -1, 0 })
	return { { voisins = v } }
end

-- Bornes d'un nœud pour un type de liaison (installations.lua) : { { sens, nom, voisins } }.
function M.bornes(type, nom, param2, role)
	local def = core.registered_nodes[nom]
	if not def or catalogue.LIAISONS[type].radio then return {} end
	if catalogue.LIAISONS[type].ligne then return techage_.bornes(type, nom, param2) end
	if type == "fil_mesecons" then
		return rawget(_G, "mesecon") and bornes_mesecons(def, { name = nom, param2 = param2 or 0 }, role) or {}
	elseif type == "fil_digiline" then
		local d = def.digilines or def.digiline
		return d and not d.wire and { { voisins = DOUZE } } or {}
	elseif type == "cable_lv" then
		if role == "poste_commutation" then return { { voisins = { { 0, -1, 0 } } } } end
		local lv = rawget(_G, "technic") and technic.machines and technic.machines.LV
		return lv and lv[nom] and { { voisins = SIX } } or {}
	end
	return bornes_tube(def, param2, role)
end

-- Ce nœud se brancherait-il tout seul à un tronçon de ce type posé à côté ?
function M.touche(type, nom)
	if catalogue.liaison_de(nom) == type then return true end
	if catalogue.LIAISONS[type].ligne then return techage_.touche(type, nom) end
	local def = core.registered_nodes[nom] or {}
	if type == "fil_mesecons" then return def.mesecons ~= nil end
	if type == "fil_digiline" then return (def.digilines or def.digiline) ~= nil end
	if type == "tube" then return def.tube ~= nil end
	local t = rawget(_G, "technic")
	return t ~= nil and (t.get_cable_tier(nom) == "LV" or (t.machines.LV or {})[nom] ~= nil)
		and nom ~= "technic:switching_station"
end

-- Agir sur une machine -----------------------------------------------------------------------------------------------
local function autorise(bot, op, pos)
	core.load_area(pos)
	local ok, raison = amebots.garde.verifier(bot, op, pos)
	if not ok then return nil, raison end
	local node = core.get_node(pos)
	return node, core.registered_nodes[node.name] or {}
end

M.autorise = autorise

local function joueur(bot, pos) return amebots.actions.inventaire.faux_joueur(bot, pos, nil, 1) end
M.joueur = joueur

-- Le menu d'une machine, comme si le bot l'avait rempli ; les champs viennent d'ici, jamais du modèle.
local function remplir(bot, pos, champs)
	local node, def = autorise(bot, "regler", pos)
	if not node then return false, def end
	if not def.on_receive_fields then return false, S("rien à régler sur cette machine") end
	def.on_receive_fields(pos, "", champs, joueur(bot, pos))
	return true
end

function M.regler_canal(bot, pos, canal)
	canal = modeles.canal(canal)
	if canal == "" then return false, S("un canal : des lettres et des chiffres") end
	local _, def = catalogue.role(core.get_node(pos).name)
	if not def or not def.canal then return false, S("rien à régler sur cette machine") end
	return remplir(bot, pos, { channel = canal })
end

-- Charge un programme de modeles/ dans un contrôleur ; relu pour vérifier qu'il y est.
function M.programmer(bot, pos, nom, args)
	local _, def = catalogue.role(core.get_node(pos).name)
	if not def or not def.programme then return false, S("ce n'est pas un contrôleur") end
	local code, raison = modeles.programme(nom, args)
	if not code then return false, raison end
	local ok, r = remplir(bot, pos, { program = "1", code = code })
	if not ok then return false, r end
	if core.get_meta(pos):get_string("code") ~= code then return false, S("le contrôleur n'a pas pris le programme") end
	core.log("action", ("[amebots] %s : programme « %s » en %s"):format(bot, nom, core.pos_to_string(pos)))
	return true
end

-- Texte d'un écran (digilines, techage) : le message que son propre canal lui apporterait. Sa police n'a pas d'accents.
function M.afficher(bot, pos, dit)
	local role = catalogue.role(core.get_node(pos).name)
	if role ~= "ecran" and role ~= "ecran_ta" then return false, S("ce n'est pas un écran") end
	-- un écran est public comme le chat : un bot n'y affirme jamais être humain (docs/SPEC.md §6.4, §6.6)
	if amebots.dialogue.pretend_humain(dit) then
		amebots.disjoncteur.incident(bot, "écran : texte refusé par le filtre « jamais humain »")
		return false, S("ça ne s'écrit pas sur un écran")
	end
	local node, def = autorise(bot, "regler", pos)
	if not node then return false, def end
	local canal = core.get_meta(pos):get_string("channel")
	dit = dit:gsub("[\194-\244][\128-\191]*", function(c)
		local n = amebots.normaliser(c)
		return n:find("^[%w%p ]+$") and n or " "
	end)
	if role == "ecran_ta" then techage_.afficher(pos, node, dit)
	else def.digilines.effector.action(pos, node, canal, dit) end
	return true
end

-- Inventaire ---------------------------------------------------------------------------------------------------------
-- Listes d'une machine à vider : pas celles où le mod travaille (« dst_tmp »), ni les réglages de techage, dont les
-- objets ne sont que des images.
local TECHAGE = { src = true, dst = true, fuel = true }
local function a_reprendre(pos, liste)
	if core.get_node(pos).name:find("^techage:") then return TECHAGE[liste] == true end
	return liste ~= "dst_tmp"
end

-- Ce que contient une machine : [nom] = nombre. Lecture seule.
function M.contenu(pos)
	local t = {}
	for nom, liste in pairs(core.get_meta(pos):get_inventory():get_lists()) do
		for _, p in ipairs(a_reprendre(pos, nom) and liste or {}) do
			if not p:is_empty() then t[p:get_name()] = (t[p:get_name()] or 0) + p:get_count() end
		end
	end
	return t
end

-- Tout ce qu'une machine contient revient dans le sac.
-- Renvoie { [nom] = nombre }, et vrai si tout a tenu ; ou nil, raison.
function M.vider(bot, pos, sans_garde)
	if not sans_garde then
		local node, raison = autorise(bot, "inventaire", pos)
		if not node then return nil, raison end
	end
	local inv, sac = core.get_meta(pos):get_inventory(), amebots.actions.inventaire.get(bot)
	local pris, tout, noms = {}, true, {}
	for nom in pairs(inv:get_lists()) do if a_reprendre(pos, nom) then noms[#noms + 1] = nom end end
	table.sort(noms)
	for _, nom in ipairs(noms) do
		for i, p in ipairs(inv:get_list(nom)) do
			if not p:is_empty() then
				local objet, n = p:get_name(), p:get_count()
				local reste = sac:add_item("main", p)
				pris[objet] = (pris[objet] or 0) + n - reste:get_count()
				inv:set_stack(nom, i, reste)
				if not reste:is_empty() then tout = false end
			end
		end
	end
	amebots.actions.inventaire.sauver(bot)
	return pris, tout
end

-- Avant une annulation demandée par l'administratrice : ce que contient la machine revient dans le sac de son bot.
-- Renvoie faux s'il n'y a pas la place : la machine reste, rien n'est perdu.
function M.avant_annulation(pos, bot)
	if not amebots.telesiege.avant_annulation(pos) then return false end -- quelqu'un est assis sur un de ses sièges
	local f = M.fiche(pos)
	-- (une pièce d'assemblage, comme le four industriel au-dessus de son chauffage, n'est pas au registre)
	if not f and not catalogue.est_piece(core.get_node(pos).name) then return true end
	if not f or not catalogue.CATALOGUE[f.role].contenant then
		local _, tout = M.vider(f and f.bot or bot, pos, true)
		if not tout then return false end
	end
	if f then M.oublier(pos) end
	return true
end

function M.etape_vider(bot, t, e)
	if not M.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
	if vector.distance(amebots.presence.entite.objet(bot):get_pos(), e.pos) > 4 then return "approcher" end
	local pris, tout = M.vider(bot, e.pos)
	if not pris then return "arret", tout end
	if not tout then return "arret", S("ton sac est plein") end
	return "suivante"
end

-- Alimenter ----------------------------------------------------------------------------------------------------------
-- Ce que donneraient ces objets dans cette machine : { fois, temps, sortie = { nom, n } } ou nil. Le calcul du mod.
function M.prevoir(def, objets)
	local piles, fois, temps, sortie = {}, 0, 0, nil
	for i, o in ipairs(objets) do piles[i] = ItemStack(o.nom .. " " .. o.n) end
	while fois < 99 do
		local r = technic.get_recipe(def.recette, piles)
		if not r then break end
		fois, temps = fois + 1, temps + r.time
		local s = ItemStack(type(r.output) == "table" and r.output[1] or r.output)
		sortie = { nom = s:get_name(), n = (sortie and sortie.n or 0) + s:get_count() }
		piles = r.new_input
	end
	if fois == 0 then return nil end
	return { fois = fois, temps = temps / def.vitesse, sortie = sortie }
end

local function mettre(bot, inv, liste, case, objet)
	local pris = amebots.actions.inventaire.get(bot):remove_item("main", ItemStack(objet.nom .. " " .. objet.n))
	if pris:is_empty() then return false end
	inv:set_stack(liste, case, pris)
	return true
end

-- Combustibles du sac, sauf les objets à transformer (corps/four.lua choisit celui qui gaspille le moins).
local function combustible(bot, objets, fois, temps)
	local garder, c = {}, {}
	for _, o in ipairs(objets) do garder[o.nom] = true end
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		local n = p:get_name()
		if not p:is_empty() and not garder[n] and not core.registered_tools[n] then c[n] = (c[n] or 0) + p:get_count() end
	end
	local t = {}
	for n, k in pairs(c) do
		t[#t + 1] = { nom = n, n = k, brule = amebots.four.temps_brule(n), garde = core.get_item_group(n, "torch") > 0 }
	end
	table.sort(t, function(a, b) return a.nom < b.nom end)
	return amebots.four.choisir_combustible(t, fois, temps / fois)
end

local function charger(bot, t, e, def)
	local node, raison = autorise(bot, "inventaire", e.pos)
	if not node then return "arret", raison end
	local pris, tout = M.vider(bot, e.pos)
	if not pris or not tout then return "arret", pris and S("ton sac est plein") or tout end
	local inv = core.get_meta(e.pos):get_inventory()
	if def.charge then
		local case = amebots.actions.inventaire.case_de(bot, e.objets[1].nom)
		if not case then return "arret", S("tu n'as pas de @1", e.objets[1].nom) end
		local sac = amebots.actions.inventaire.get(bot)
		inv:set_stack(def.charge, 1, sac:get_stack("main", case)) -- l'outil lui-même, avec sa charge et son usure
		sac:set_stack("main", case, ItemStack(""))
		amebots.actions.inventaire.sauver(bot)
		t.marche = { debut = maintenant(), bon = maintenant(), fin = maintenant() + e.duree }
		return "patienter"
	end
	if not def.recette then -- un générateur : on le remplit, il brûle tout seul
		if not mettre(bot, inv, def.feu, 1, e.objets[1]) then return "arret", S("tu n'as pas de @1", e.objets[1].nom) end
		amebots.actions.inventaire.sauver(bot)
		return "suivante"
	end
	if def.feu then
		local nom, n = combustible(bot, e.objets, e.prevu.fois, e.prevu.temps)
		if not nom then return "arret", S("rien pour chauffer le four") end
		mettre(bot, inv, def.feu, 1, { nom = nom, n = math.min(99, n) })
	end
	for i, o in ipairs(e.objets) do mettre(bot, inv, "src", i, o) end
	amebots.actions.inventaire.sauver(bot)
	core.log("action", ("[amebots] %s : %s chargé en %s"):format(bot, def.nom, core.pos_to_string(e.pos)))
	t.marche = { debut = maintenant(), bon = maintenant(), fin = maintenant() + e.prevu.temps + MARGE }
	return "patienter"
end

local function finir(bot, t, e, raison)
	local pris, tout = M.vider(bot, e.pos)
	if not pris then return "arret", tout end
	t.produit = pris
	if not tout then return "arret", S("ton sac est plein") end
	if raison then return "arret", raison end
	return "suivante"
end

-- Étape « faire » d'une tâche : e = { pos, objets = { { nom, n } }, prevu, duree }. Charger, attendre le vrai
-- travail de la machine, tout reprendre.
function M.etape_alimenter(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "arret", S("tu n'es pas là") end
	if vector.distance(o:get_pos(), e.pos) > 4 and not t.marche then return "approcher" end
	local role, def = catalogue.role(core.get_node(e.pos).name)
	if not role then return "arret", S("la machine n'est plus là") end
	if not t.marche then return charger(bot, t, e, def) end
	local m, ici = t.marche, maintenant()
	if ici < (m.regard or 0) then return "patienter" end
	m.regard = ici + 0.5
	local meta = core.get_meta(e.pos)
	local inv = meta:get_inventory()
	if def.charge then
		local pile = inv:get_stack(def.charge, 1)
		if pile:is_empty() then return "arret", S("la machine n'est plus là") end
		local charge, max = technic.get_charge(pile)
		if charge >= max then return finir(bot, t, e) end
		if charge ~= m.charge then m.charge, m.bon = charge, ici end
		if ici - m.bon > SANS_COURANT then return finir(bot, t, e, S("pas de courant : la batterie est vide")) end
	else
		if not technic.get_recipe(def.recette, inv:get_list("src")) then return finir(bot, t, e) end
		-- avance-t-elle ? (src_time monte à chaque seconde de travail)
		local avance = meta:get_int("src_time") .. "/" .. inv:get_stack("src", 1):get_count()
		if avance ~= m.avance then m.avance, m.bon = avance, ici end
		if ici - m.bon > SANS_COURANT then
			return finir(bot, t, e, def.feu and S("le four s'est éteint : plus de combustible") or S("pas assez de courant"))
		end
	end
	if ici > m.fin then return finir(bot, t, e, S("la machine n'a pas fini à temps")) end
	return "patienter"
end

-- Ascenseur (modeles/ascenseur.lua) ---------------------------------------------------------------------------------
-- Une valeur tapée dans une pièce d'ascenseur : contrôleur, treuil, bouton.
function M.saisir(bot, pos, champs) return remplir(bot, pos, champs) end

local function fiche_ascenseur(pos)
	local id = core.get_meta(pos):get_int("carid")
	return id, core.deserialize(celevator.storage:get_string("car" .. id)) or {}
end
function M.numero_ascenseur(pos) return (fiche_ascenseur(pos)) end

-- Occupé à digérer la dernière saisie ? (le programme du contrôleur tourne dans un autre fil)
function M.ascenseur_occupe(pos)
	local h = core.hash_node_position(pos)
	return celevator.controller.running[h] == true or #(celevator.controller.equeue[h] or {}) > 0
end

-- Mode de marche (« normal »…), hauteur de la cabine au-dessus du premier palier, défaut, et cabine à l'arrêt.
function M.etat_ascenseur(pos)
	local mem = core.deserialize(core.get_meta(pos):get_string("mem")) or {}
	local variateur = celevator.controller.finddrive(pos)
	local meta = core.get_meta(variateur)
	return mem.carstate, tonumber(meta:get_string("apos")) or 0, mem.fatalfault == true,
		meta:get_string("state") == "stopped"
end

function M.appeler_ascenseur(pos, palier, sens) celevator.controller.handlecallbutton(pos, palier, sens) end

-- La cabine s'est déplacée depuis la pose : l'annulation ne la retrouverait pas. Le mod la retire lui-même. (En bas,
-- elle est là où le bot l'a posée : l'annulation s'en charge.)
function M.ramener_cabine(pos)
	local fiche = M.fiche(pos)
	if not fiche or fiche.role ~= "ascenseur" or not celevator.controller.finddrive(pos) then return end
	local _, f = fiche_ascenseur(pos)
	local _, h = M.etat_ascenseur(pos)
	if not f.origin or h < 0.5 then return end
	local racine = { x = f.origin.x, y = f.origin.y + math.floor(h + 0.5), z = f.origin.z }
	core.load_area(racine)
	local node = core.get_node(racine)
	local sorte = (core.registered_nodes[node.name] or {})._celevator_car_type
	if sorte then celevator.car.types[sorte].remove(racine, core.dir_to_yaw(core.fourdir_to_dir(node.param2))) end
end

-- État d'une machine, en clair ---------------------------------------------------------------------------------------
function M.etat(pos)
	core.load_area(pos)
	local node, f = core.get_node(pos), M.fiche(pos)
	local role, def = catalogue.role(node.name)
	if f then role, def = f.role, catalogue.CATALOGUE[f.role] end
	if not role then return nil end
	local meta, t = core.get_meta(pos), { def.nom }
	local info = texte(meta:get_string("infotext")):gsub("\27%([^)]*%)", ""):gsub("\27.", ""):gsub("%s+", " ")
	if info ~= "" and not def.programme then t[#t + 1] = info:sub(1, 120) end
	if role == "poste_commutation" then
		t[#t + 1] = ("%d EU produits, %d demandés"):format(meta:get_int("supply"), meta:get_int("demand"))
	elseif def.charge then
		t[#t + 1] = ("%d EU en réserve"):format(meta:get_int("internal_EU_charge"))
	end
	if def.canal then t[#t + 1] = "canal « " .. meta:get_string("channel") .. " »" end
	if def.programme then
		t[#t + 1] = node.name:find("burnt") and "grillé"
			or (meta:get_string("code") ~= "" and "programmé" or "sans programme")
	end
	if def.filiere == "techage" then
		t = { def.nom, techage_.etat(pos, def) }
		if t[2] == "" then t[2] = nil end
	elseif node.name:find("_on$") or node.name:find("_active$") then t[#t + 1] = "en marche" end
	local dedans = {}
	for nom, n in pairs(M.contenu(def.atelier and def.ku and techage_.piece(pos, def, def.moteur) or pos)) do
		dedans[#dedans + 1] = ("%d × %s"):format(n, amebots.savoir().nom(nom))
	end
	table.sort(dedans)
	if #dedans > 0 then t[#t + 1] = "dedans : " .. table.concat(dedans, ", ", 1, math.min(5, #dedans)) end
	return table.concat(t, ", "), role
end

return M
