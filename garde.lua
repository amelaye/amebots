-- Garde-fous (docs/SPEC.md §10.1) : point de passage UNIQUE de toute modification du monde par un bot.
-- garde.verifier(bot, operation, pos, objet) -> true, entrée du journal | false, raison, gravité ("grave"|"leger").
-- Dans l'ordre, le premier refus gagne ; chaque refus est compté par le disjoncteur. Aucune sécurité ne repose sur
-- le modèle : il ne fait que proposer. Opérations : « placer » (objet = nom de l'objet), « creuser », et « inventaire »
-- (le four, le tunnelier ou une machine du bot, et l'entrepôt commun : ni journal ni jeton, aucun nœud ne change),
-- « regler » (une machine du bot, J9), « allumer » (son allumeur de techage, au briquet, J9c),
-- « labourer » (la houe change la terre, J7b), « raccorder » (un câble sur un bout de bras ou une roue à lui, J9b). Un
-- siège de télésiège : garde.verifier_siege ; un train : garde.verifier_train. Les bêtes de Sillon :
-- garde.verifier_bete. Un cycle de Digtron change plusieurs nœuds d'un coup : garde.verifier_cycle contrôle TOUTES les
-- positions prédites, ou refuse le cycle entier.
local M = {}
local S = core.get_translator("amebots")

local LIMITE_MONDE = 30927
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")
local TIGES = dofile(amebots.modpath .. "/plans/bois.lua").TIGES -- le bambou se coupe comme un arbre

-- Jamais creuser (sauf un bloc que le bot a lui-même posé et qui n'a pas changé depuis) : biens et repères d'autrui.
local JAMAIS_CREUSER = { "^protector:", "_locked", "chest", "door", "sign", "^advtrains", "travelnet", "bedrock",
	"^bones:" }
-- Liste noire de pose (docs/SPEC.md §10.1, contrôle 8 ; Q7).
-- Le feu n'y est plus depuis le 2026-12-23 (décision de l'administratrice : il ne se propage pas sur son serveur) ;
-- feu_dangereux, plus bas, veille au cas où un serveur le laisserait se propager.
local LISTE_NOIRE = { "lava", "corium", "chernobylite", "tnt", "^protector:", "^digtron:auto_controller",
	"nuclear_reactor" }
-- Machines qui changent le monde d'elles-mêmes, plus tard et sans repasser par ici (J9) : jamais posées par un bot. On
-- peut les nommer et les fabriquer (un piston entre dans la recette du compresseur).
local AUTONOMES = { "^mesecons_pistons:", "^mesecons_movestones:", "^mesecons_commandblock:",
	"^mesecons_random:removestone", "^pipeworks:deployer", "^pipeworks:dispenser", "^pipeworks:nodebreaker",
	"^pipeworks:pump_", "^pipeworks:spigot", "^pipeworks:fountainhead", "^pipeworks:lua_tube",
	"^technic:quarry", "^technic:constructor", "^technic:forcefield", "^technic:frame_motor", "^technic:template_motor",
	"^technic:admin_anchor", "^technic:lv_lamp", "^digistuff:piston", "^digistuff:movestone", "^digistuff:controller",
	"^digistuff:nic",
	-- techage (J9c) : ce qui creuse, déplace, assèche, verse, charge la carte ou crée des objets ; la torchère, qui ne
	-- sert qu'au pétrole ; ce qui prend du code libre
	"^techage:.*quarry", "^techage:.*drill", "^techage:oil_", "^techage:oilexplorer", "^techage:.*movecontroller",
	"^techage:moveblock", "^techage:.*turncontroller", "^techage:.*flycontroller", "^techage:.*doorcontroller",
	"^techage:.*forceload", "^techage:.*digitizer", "^techage:.*waterremover", "^techage:.*sluice",
	"^techage:.*gasflare", "^techage:ta2_winch",
	"^techage:ta2_weight_chest", "^techage:ta4_reactor", "^techage:ta4_laser", "^techage:.*collider",
	"^techage:ta5_fr_", "^techage:ta5_tele", "^techage:lightblock", "^techage:itemsource", "^techage:t%d_source",
	"^techage:ta3_logic", "^techage:.*icta_controller", "^techage:.*lua_", "^techage:.*terminal",
	"^techage:.*beduino", "^signs_bot:", "^towercrane:", "^hyperloop:", "^minecart:hopper" }

local function correspond(nom, motifs)
	for _, m in ipairs(motifs) do
		if nom:find(m) then return true end
	end
	return false
end
M.en_liste_noire = function(nom) return correspond(nom, LISTE_NOIRE) end
-- Jamais posé par un bot : ce qu'un catalogue de construction ne doit pas proposer (sinon des refus en série, et une
-- quarantaine sans faute).
M.imposable = function(nom) return correspond(nom, LISTE_NOIRE) or correspond(nom, AUTONOMES) end

-- Le feu se propage-t-il ici (minetest_game, enable_fire ; « auto » : pas sur un serveur), et y a-t-il de quoi ? Une
-- flamme au-dessus d'une cheminée monte jusqu'à douze blocs.
local PROCHE, COLONNE = 3, 12
local function feu_dangereux(pos, sauf)
	if not core.is_yes(core.settings:get("enable_fire") or "") then return false end
	for _, p in ipairs(core.find_nodes_in_area({ x = pos.x - PROCHE, y = pos.y - 1, z = pos.z - PROCHE },
			{ x = pos.x + PROCHE, y = pos.y + COLONNE, z = pos.z + PROCHE }, "group:flammable")) do
		if not sauf or not core.get_node(p).name:find(sauf) then return true end
	end
	return false
end

local budgets = {} -- [bot] = { jetons, t } : seau de blocs par seconde

local function seau(bot)
	local b = budgets[bot] or { jetons = amebots.cfg.blocs_par_seconde, t = core.get_us_time() }
	budgets[bot] = b
	local maintenant = core.get_us_time()
	b.jetons = math.min(amebots.cfg.blocs_par_seconde,
		b.jetons + (maintenant - b.t) / 1e6 * amebots.cfg.blocs_par_seconde)
	b.t = maintenant
	return b
end

local function budget_ok(bot)
	local b = seau(bot)
	if b.jetons < 1 then return false end
	b.jetons = b.jetons - 1
	return true
end

-- A-t-il encore de quoi faire n gestes sans être refusé « trop vite » ? Rien n'est dépensé : une étape qui en fait
-- plusieurs d'affilée demande d'abord, et patiente (corps/coffre.lua).
function M.souffle(bot, n) return seau(bot).jetons >= (n or 1) end

local function inventaire_plein(pos)
	for _, liste in pairs(core.get_meta(pos):get_inventory():get_lists()) do
		for _, pile in ipairs(liste) do
			if not pile:is_empty() then return true end
		end
	end
	return false
end

local function source_eau_au_bord(nom, pos, zone)
	if not nom:find("water_source") then return false end
	return pos.x - zone.p1.x < 2 or zone.p2.x - pos.x < 2 or pos.z - zone.p1.z < 2 or zone.p2.z - pos.z < 2
		or zone.p2.y - pos.y < 2
end
M.source_eau_au_bord = source_eau_au_bord -- vérifié d'avance par les outils (refus grave pendant le travail)

-- Un objet que son mod cache d'un joueur (four allumé, machine en marche) ne se pose pas. Deux exceptions, sans
-- danger :
-- la forme taillée (pente, dalle, escalier…) d'un bloc lui-même permis, que moreblocks ou le mod du bloc cache selon
-- leurs
-- réglages, et la peinture routière de streets (constaté le 2026-12-24 : trois pentes cachées de moretrees, et Archi
-- était en quarantaine au milieu d'un chantier).
local blocs_tailles
local function cache(objet)
	local d = core.registered_items[objet] or {}
	if ((d.groups or {}).not_in_creative_inventory or 0) == 0 then return false end
	if objet:find("^streets:mark_[%w_]+_on_asphalt$") then return false end
	local mod, forme, fin = objet:match("^([^:]+):(%a+)_(.+)$")
	if not (forme == "slope" or forme == "slab" or forme == "stair" or forme == "panel" or forme == "micro") then
		return true end
	if not blocs_tailles then
		blocs_tailles = {}
		local scie = rawget(_G, "circular_saw")
		for bloc, s in pairs(scie and scie.known_nodes or {}) do blocs_tailles[s[1] .. ":" .. s[2]] = bloc end
	end
	while fin do
		local bloc = blocs_tailles[mod .. ":" .. fin]
		if bloc then
			local g = (core.registered_nodes[bloc] or {}).groups or {}
			return correspond(bloc, LISTE_NOIRE) or (g.not_in_creative_inventory or 0) > 0 and not bloc:find("^streets:mark_")
		end
		fin = fin:match("^(.+)_[^_]+$")
	end
	return true
end

-- Ce bloc a-t-il le droit d'être posé, où que ce soit ? Un plan se vérifie d'avance : jamais un refus grave en
-- chantier.
function M.posable(objet)
	return core.registered_items[objet] ~= nil and not correspond(objet, LISTE_NOIRE) and not correspond(objet, AUTONOMES)
		and not cache(objet)
end

-- Opérations qui changent le bloc visé, ou ce qui s'y trouve.
local SUR_LE_BLOC = { creuser = true, placer = true, labourer = true, puiser = true, forer = true }

-- sans_budget : une position parmi celles d'un cycle, qui ne compte que pour une opération.
-- noeud (facultatif) : le nœud que posera cet objet, s'il n'a pas le même nom (un seau d'eau, une carotte à planter).
local function controles(bot, op, pos, objet, sans_budget, noeud)
	local cfg, zones = amebots.cfg, amebots.zones
	-- 1. bot actif
	if not amebots.etat.actif(amebots.e, bot) then return S("tu es en pause"), "leger" end
	-- 2. position chargée, dans le monde
	if math.max(math.abs(pos.x), math.abs(pos.y), math.abs(pos.z)) > LIMITE_MONDE then
		return S("hors du monde"), "grave"
	end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return S("carte pas encore chargée ici"), "leger" end
	-- 3. territoire ; en ville, sa parcelle
	if not amebots.presence.dans_territoire(pos) then return S("hors du territoire des AmeBots"), "grave" end
	local zone = zones.zone_de_travail(bot, pos)
	if not zone then return S("en ville, seulement sur ta parcelle"), "leger" end
	local dessous = zone.type == "mine" and amebots.ville and amebots.ville.refus_mine(pos, zone)
	if dessous then return dessous, "leger" end
	-- 4. spawn
	if cfg.spawn and cfg.rayon_spawn > 0 then
		local dx, dz = pos.x - cfg.spawn.x, pos.z - cfg.spawn.z
		if math.sqrt(dx * dx + dz * dz) < cfg.rayon_spawn then return S("trop près du spawn"), "grave" end
	end
	-- 5. protection, au nom du bot
	if core.is_protected(pos, bot) then return S("zone protégée de quelqu'un d'autre"), "grave" end
	-- 6. humains à moins de la marge (indépendant du contrôle 5)
	local proche, qui = zones.humain_proche(pos)
	if proche then return S("trop près de chez @1", qui or "?"), "grave" end
	-- 7. nœud existant
	local def = core.registered_nodes[node.name] or {}
	local a_lui = amebots.annulation.pose_par(bot, pos) ~= nil
	local owner = core.get_meta(pos):get_string("owner")
	local commun = op == "inventaire" and amebots.coffre.est_entrepot(pos) -- posé par un bot, ouvert à tous les bots
	if owner ~= "" and owner ~= bot and not commun then return S("appartient à @1", owner), "grave" end
	-- la zone commune est à tous, l'ouvrage de chacun reste à lui (sauf dans un emplacement à lui, ou où il est invité) ;
	-- les autres opérations ont leur propre règle, plus sévère
	local autre = zone.type == "commune" and SUR_LE_BLOC[op] and not a_lui and amebots.annulation.auteur(pos)
	if autre and autre ~= bot then
		return S("c'est l'ouvrage de @1", amebots.fiches.par_nom[autre].surnom), "leger"
	end
	if op == "creuser" then
		-- hors de ses emplacements, et pour équiper la ville : dans la terre seulement, jamais dans un ouvrage
		if (zone.type == "equipement" or zone.type == "commune") and not a_lui and node.name ~= "air"
				and not terrain.naturel(def) and not terrain.plante(def) and not TIGES[node.name]
				and ((def.groups or {}).leafdecay_drop or 0) == 0 then
			return S("pas du terrain naturel (@1)", node.name), "leger"
		end
		if node.name == "air" then return S("rien à creuser ici"), "leger" end
		if not a_lui and (def.diggable == false or (def.groups or {}).unbreakable
				or correspond(node.name, JAMAIS_CREUSER)) then
			return S("interdit de creuser ça (@1)", node.name), "grave"
		end
		if not a_lui and inventaire_plein(pos) then return S("ce bloc contient des objets"), "grave" end
	elseif op == "placer" then
		if not def.buildable_to then return S("la place est prise"), "leger" end
		-- 8. objet posé
		local idef = core.registered_items[objet or ""]
		if not idef then return S("objet inconnu"), "leger" end
		if correspond(objet, LISTE_NOIRE) or cache(objet)
				or (noeud and correspond(noeud, LISTE_NOIRE)) then
			return S("interdit de poser ça (@1)", objet), "grave"
		end
		if correspond(objet, AUTONOMES) then
			return S("interdit de poser ça (@1) : elle change le monde toute seule", objet), "leger"
		end
		if zone.type ~= "equipement" and amebots.machines.est_lourde(objet)
				and amebots.machines.compter(zone) >= cfg.max_machines_zone then
			return S("trop de machines dans cette zone (@1 au plus)", cfg.max_machines_zone), "leger"
		end
		-- un rail (J10) : par qui en a le privilège, et dans le couloir d'une de ses lignes ; LuaATC a le sien
		if noeud and (((core.registered_nodes[noeud] or {}).groups or {}).advtrains_track or 0) > 0 then
			if zone.type ~= "couloir" then return S("un rail se pose dans le couloir d'une de tes lignes"), "leger" end
			local lua = noeud:find("^advtrains_luaautomation:") ~= nil
			if not core.check_player_privs(bot, { track_builder = true })
					or lua and not core.check_player_privs(bot, { atlatc = true }) then
				return S("tu n'as pas le privilège @1", lua and "atlatc" or "track_builder"), "leger"
			end
		end
		if ((idef.groups or {}).igniter or 0) > 0 and feu_dangereux(pos) then
			return S("ça prendrait feu : trop de choses brûlent autour"), "leger"
		end
		if source_eau_au_bord(noeud or objet, pos, zone) then return S("eau trop près du bord de la zone"), "grave" end
	elseif op == "inventaire" then
		-- inventaire d'un nœud : seulement le four (corps/four.lua) ou le tunnelier (corps/digtron.lua) de ce bot, ou
		-- l'entrepôt des AmeBots (corps/coffre.lua)
		if not commun and not amebots.four.a_lui(bot, pos) and not amebots.digtron.a_lui(bot, pos)
				and not amebots.machines.a_lui(bot, pos) then
			return S("ce n'est pas à toi"), "grave"
		end
	elseif op == "regler" then -- le menu, le programme ou l'écran d'une machine qu'il a posée (corps/machines.lua)
		if not amebots.machines.a_lui(bot, pos) then return S("ce n'est pas à toi"), "grave" end
	elseif op == "raccorder" then -- le bloc change de nom sur place : son mod dit lequel (corps/telesiege.lua)
		if not a_lui then return S("ce n'est pas à toi"), "grave" end
		if not def._steel_rope_node then return S("aucun câble ne passe là (@1)", node.name), "leger" end
	elseif op == "allumer" then -- un allumeur de techage qu'il a posé (corps/techage.lua)
		if not a_lui then return S("ce n'est pas à toi"), "grave" end
		if node.name ~= "techage:lighter" then return S("ça ne s'allume pas (@1)", node.name), "leger" end
		-- une meule est fermée : seule la cheminée d'un haut fourneau fait des flammes
		if core.find_node_near(pos, 1, "techage:charcoal") and feu_dangereux(pos, "^techage:") then
			return S("ça prendrait feu : trop de choses brûlent autour"), "leger"
		end
	elseif op == "puiser" then
		if (def.groups or {}).water == nil or def.liquidtype ~= "source" then return S("pas d'eau ici"), "leger" end
	elseif op == "labourer" then
		if (def.groups or {}).soil ~= 1 or not def.soil then return S("ça ne se laboure pas (@1)", node.name), "leger" end
	elseif op == "forer" then
		-- la face d'un tunnelier : du vide ou du terrain naturel, jamais un liquide, un coffre, une construction
		if terrain.liquide(def) then return S("lave ou eau devant ton tunnelier"), "leger" end
		if node.name ~= "air" then
			if correspond(node.name, JAMAIS_CREUSER) or inventaire_plein(pos) then
				return S("interdit de creuser ça (@1)", node.name), "grave"
			end
			if not terrain.naturel(def) or def.diggable == false or (def.groups or {}).unbreakable then
				return S("pas du terrain naturel (@1)", node.name), "leger"
			end
		end
	elseif op == "deplacer" then
		if not a_lui or not amebots.digtron.a_lui(bot, pos) then return S("ce n'est pas à toi"), "grave" end
	else
		return S("opération inconnue"), "grave"
	end
	-- 9. budgets
	if not sans_budget and not budget_ok(bot) then return S("trop vite"), "leger" end
	return nil, nil, zone
end

function M.verifier(bot, op, pos, objet, noeud)
	pos = vector.round(pos)
	local raison, gravite, zone = controles(bot, op, pos, objet, nil, noeud)
	if raison then
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s %s %s : %s"):format(bot, op, core.pos_to_string(pos), raison))
		return false, raison, gravite
	end
	-- un inventaire ou un réglage ne change aucun nœud, un allumeur reste celui qu'il a posé : ni journal, ni jeton
	if op == "inventaire" or op == "regler" or op == "allumer" then return true end
	-- 10. journal d'annulation AVANT l'effet, puis jeton à usage unique pour la sentinelle
	local entree = amebots.annulation.noter(bot, pos, zone.id, op)
	amebots.sentinelle.emettre(bot, op, pos)
	return true, entree
end

-- Une bête (corps/betes.lua, docs/SPEC.md §10.6, §12c) : bete = { pos, owner, tamed, protected, nom }. La nourrir est
-- permis si elle est sauvage ou à lui ; la traire, la tondre, la mener, la prendre au lasso, la relâcher : à lui
-- seulement. Celle d'un humain : refus grave. Aucune opération ne la blesse. Pas de journal ni de jeton : aucun nœud
-- ne change.
local ferme = dofile(amebots.modpath .. "/plans/ferme.lua")
local AVEC_UNE_BETE = { nourrir = true, traire = true, tondre = true, mener = true, prendre = true, relacher = true }
function M.verifier_bete(bot, op, bete)
	local function refuser(raison, gravite)
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s %s %s : %s"):format(bot, op, tostring(bete.nom), raison))
		return false, raison, gravite
	end
	if not amebots.etat.actif(amebots.e, bot) then return refuser(S("tu es en pause"), "leger") end
	if not AVEC_UNE_BETE[op] then
		return refuser(S("opération inconnue"), "grave")
	end
	if not ferme.espece(bete.nom or "") then return refuser(S("ce n'est pas une bête de ferme"), "grave") end
	if not amebots.presence.dans_territoire(bete.pos) then return refuser(S("hors du territoire des AmeBots"), "grave") end
	local maitre = ferme.maitre(bete, bot)
	if maitre == "autrui" then
		return refuser(S("cette bête est à @1", (bete.owner or "") ~= "" and bete.owner or "?"), "grave")
	end
	local proche, qui = amebots.zones.humain_proche(bete.pos)
	if proche then return refuser(S("trop près de chez @1", qui or "?"), "grave") end
	if maitre == "sauvage" and op ~= "nourrir" then return refuser(S("cette bête n'est pas à toi"), "leger") end
	if not budget_ok(bot) then return refuser(S("trop vite"), "leger") end
	return true
end

-- Un siège de télésiège (corps/telesiege.lua, docs/SPEC.md §10.6) : siege = { pos (sur le câble), roue, passager }.
-- Poser le sien, ou reprendre un siège VIDE de sa propre ligne : la seule entité qu'un bot frappe ; « monter » : s'y
-- asseoir, sur sa ligne ou celle du collègue qui l'a invité (hote), jamais ailleurs. Ni journal ni jeton.
function M.verifier_siege(bot, op, siege)
	local function refuser(raison, gravite)
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s siège %s : %s"):format(bot, op, raison))
		return false, raison, gravite
	end
	if not amebots.etat.actif(amebots.e, bot) then return refuser(S("tu es en pause"), "leger") end
	if op ~= "poser" and op ~= "reprendre" and op ~= "monter" then return refuser(S("opération inconnue"), "grave") end
	if not amebots.presence.dans_territoire(siege.pos) then
		return refuser(S("hors du territoire des AmeBots"), "grave")
	end
	local maitre = op == "monter" and siege.hote or bot
	if not siege.roue or not amebots.fiches.par_nom[maitre] or not amebots.machines.a_lui(maitre, siege.roue)
			or op == "poser" and not amebots.machines.a_lui(bot, siege.pos) then
		return refuser(S("ce n'est pas à toi"), "grave")
	end
	local zone = amebots.zones.zone_de_travail(bot, siege.roue)
	if not zone or zone.bot ~= maitre then return refuser(S("ce n'est pas à toi"), "leger") end
	local proche, qui = amebots.zones.humain_proche(siege.pos)
	if proche then return refuser(S("trop près de chez @1", qui or "?"), "grave") end
	if op ~= "poser" and siege.passager then return refuser(S("quelqu'un est assis dessus"), "leger") end
	if not budget_ok(bot) then return refuser(S("trop vite"), "leger") end
	return true
end

-- Un train (corps/voie.lua, docs/SPEC.md §10.6) : t = { ligne, train (sa fiche : wagons), cases (rails occupés) }.
-- « creer » : sur sa voie, vide ; « commander », « retirer » : le sien seulement, même si train_admin permet plus, et
-- jamais retiré avec quelqu'un dedans. Ni journal ni jeton : aucun nœud ne change.
function M.verifier_train(bot, op, t)
	local function refuser(raison, gravite)
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s train %s : %s"):format(bot, op, raison))
		return false, raison, gravite
	end
	if not amebots.etat.actif(amebots.e, bot) then return refuser(S("tu es en pause"), "leger") end
	if op ~= "creer" and op ~= "retirer" and op ~= "commander" then return refuser(S("opération inconnue"), "grave") end
	if not core.check_player_privs(bot, { train_operator = true }) then
		return refuser(S("tu n'as pas le privilège @1", "train_operator"), "leger")
	end
	if not t.ligne or t.ligne.bot ~= bot then return refuser(S("ce n'est pas à toi"), "grave") end
	for _, w in ipairs(t.train and t.train.wagons or {}) do
		local d = advtrains.wagons[w]
		if d and d.owner ~= bot then return refuser(S("appartient à @1", tostring(d.owner)), "grave") end
		-- le wagon d'un humain attelé au sien : il disparaîtrait, ou partirait, avec lui
		for _, x in ipairs(d and ((advtrains.trains or {})[d.train_id] or {}).trainparts or {}) do
			local autre = advtrains.wagons[x]
			if autre and autre.owner ~= bot then
				return refuser(S("le wagon de @1 y est attelé", tostring(autre.owner)), "leger")
			end
		end
		if d and op == "retirer" and next(d.seatp or {}) then return refuser(S("quelqu'un est assis dedans"), "leger") end
	end
	if op == "creer" then
		if #(t.cases or {}) == 0 then return refuser(S("opération inconnue"), "grave") end
		-- deux trains seulement là où ils peuvent se croiser
		local max = amebots.voie.plan(t.ligne).evitement and 2 or 1
		if #t.ligne.trains >= max or amebots.voie.compter_trains(bot) >= amebots.cfg.max_trains then
			return refuser(S("assez de trains en service"), "leger")
		end
		for _, r in ipairs(t.cases) do
			local pos = { x = r.x, y = r.y, z = r.z }
			if not amebots.presence.dans_territoire(pos) then return refuser(S("hors du territoire des AmeBots"), "grave") end
			local zone = amebots.zones.zone_de_travail(bot, pos)
			if not zone or zone.type ~= "couloir" or zone.bot ~= bot then
				return refuser(S("ce n'est pas à toi"), "leger")
			end
			local proche, qui = amebots.zones.humain_proche(pos)
			if proche then return refuser(S("trop près de chez @1", qui or "?"), "grave") end
			if not amebots.annulation.pose_par(bot, pos) then return refuser(S("ce n'est pas à toi"), "grave") end
			if advtrains.get_train_at_pos(pos) then return refuser(S("un train est déjà là"), "leger") end
		end
	end
	if not budget_ok(bot) then return refuser(S("trop vite"), "leger") end
	return true
end

-- Une coupe à la tronçonneuse (corps/tronconneuse.lua) : des centaines de blocs d'un seul geste. Chacun est contrôlé
-- comme s'il était creusé, en plusieurs fois (de à a), puis la coupe entière est autorisée : seulement si TOUS l'ont
-- été, et à la suite. Renvoie vrai, ou nil, raison.
local coupes = {} -- [bot] = { positions, vus }
local function est_du_bois(pos)
	local nom = core.get_node(pos).name
	local g = (core.registered_nodes[nom] or {}).groups or {}
	return (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.leafdecay_drop or 0) > 0 or TIGES[nom] ~= nil
end
function M.verifier_coupe(bot, positions, de, a)
	if de == 1 then coupes[bot] = { positions = positions, vus = 0 } end
	local c = coupes[bot]
	if not c or c.positions ~= positions or c.vus ~= de - 1 then return nil, S("opération inconnue") end
	for i = de, a do
		local raison, gravite = controles(bot, "creuser", positions[i], nil, true)
		if not raison and not est_du_bois(positions[i]) then
			raison, gravite = S("ce n'est pas du bois (@1)", core.get_node(positions[i]).name), "leger"
		end
		if raison then
			coupes[bot] = nil
			amebots.disjoncteur.refus(bot, gravite, raison)
			core.log("action", ("[amebots] refus %s coupe %s : %s"):format(bot, core.pos_to_string(positions[i]), raison))
			return nil, raison
		end
		c.vus = i
	end
	return true
end

function M.autoriser_coupe(bot, positions)
	local c = coupes[bot]
	coupes[bot] = nil
	if not c or c.positions ~= positions or c.vus ~= #positions then return nil, S("opération inconnue") end
	if not amebots.etat.actif(amebots.e, bot) then return nil, S("tu es en pause") end
	if not budget_ok(bot) then return nil, S("trop vite") end
	local entrees = {}
	for i, pos in ipairs(positions) do
		entrees[i] = amebots.annulation.noter(bot, pos, amebots.zones.zone_de_travail(bot, pos).id, "coupe")
	end
	return entrees
end

-- Un objet qui se pose sur plusieurs cases d'un coup (cabine, porte palière, treuil d'ascenseur : J9), et qui écrit
-- lui-même les autres : toutes les cases sont contrôlées avant, un seul refus refuse tout. Renvoie les entrées du
-- journal (à compléter), ou nil, raison.
function M.verifier_groupe(bot, objet, positions)
	for _, pos in ipairs(positions) do
		local raison, gravite = controles(bot, "placer", pos, objet, true)
		if raison then
			amebots.disjoncteur.refus(bot, gravite, raison)
			core.log("action", ("[amebots] refus %s groupe %s : %s"):format(bot, core.pos_to_string(pos), raison))
			return nil, raison
		end
	end
	if not budget_ok(bot) then return nil, S("trop vite") end
	local entrees = {}
	for i, pos in ipairs(positions) do
		entrees[i] = amebots.annulation.noter(bot, pos, amebots.zones.zone_de_travail(bot, pos).id, "placer")
	end
	amebots.sentinelle.emettre(bot, "placer", positions[1])
	return entrees
end

-- Une plante qui se casse d'elle-même au-dessus de la coupe, au nom de celui qui coupe (papyrus, bambou :
-- default.dig_up) : chaque bloc du dessus est contrôlé avant, un seul refus refuse tout, puis journal et jeton pour
-- chacun. Sans cela, la sentinelle y voyait des blocs cassés sans autorisation (son serveur, 2026-12-30). Renvoie les
-- entrées du journal (à compléter), ou nil, raison.
function M.verifier_colonne(bot, positions)
	for _, pos in ipairs(positions) do
		local raison, gravite = controles(bot, "creuser", pos, nil, true)
		if raison then
			amebots.disjoncteur.refus(bot, gravite, raison)
			core.log("action", ("[amebots] refus %s creuser %s : %s"):format(bot, core.pos_to_string(pos), raison))
			return nil, raison
		end
	end
	local entrees = {}
	for i, pos in ipairs(positions) do
		entrees[i] = amebots.annulation.noter(bot, pos, amebots.zones.zone_de_travail(bot, pos).id, "creuser")
		amebots.sentinelle.emettre(bot, "creuser", pos)
	end
	return entrees
end

-- Un cycle de tunnelier (plans/digtron.lua, M.cycle) : la face creusée et la machine qui avance. Tout est contrôlé
-- avant le premier effet ; un seul refus refuse le cycle. Renvoie les entrées du journal (à compléter), ou nil, raison.
function M.verifier_cycle(bot, c)
	local face = {}
	local function refuser(pos, raison, gravite)
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s cycle %s : %s"):format(bot, core.pos_to_string(pos), raison))
		return nil, raison
	end
	for _, pos in ipairs(c.creuses) do
		face[core.pos_to_string(pos)] = true
		local raison, gravite = controles(bot, "forer", pos, nil, true)
		if raison then return refuser(pos, raison, gravite) end
	end
	for _, pos in ipairs(c.changent) do
		if not face[core.pos_to_string(pos)] then
			local raison, gravite = controles(bot, "deplacer", pos, nil, true)
			if raison then return refuser(pos, raison, gravite) end
		end
	end
	if not budget_ok(bot) then return nil, S("trop vite") end
	local entrees = {}
	for i, pos in ipairs(c.changent) do
		entrees[i] = amebots.annulation.noter(bot, pos, amebots.zones.zone_de_travail(bot, pos).id, "cycle")
	end
	return entrees
end

return M
