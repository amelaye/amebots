-- Garde-fous (docs/SPEC.md §10.1) : point de passage UNIQUE de toute modification du monde par un bot.
-- garde.verifier(bot, operation, pos, objet) -> true, entrée du journal | false, raison, gravité ("grave"|"leger").
-- Dans l'ordre, le premier refus gagne ; chaque refus est compté par le disjoncteur. Aucune sécurité ne repose sur
-- le modèle : il ne fait que proposer. Opérations : « placer » (objet = nom de l'objet), « creuser », et « inventaire »
-- (le four ou le tunnelier du bot, J7 : ni journal ni jeton, aucun nœud ne change). Un cycle de Digtron change
-- plusieurs nœuds d'un coup : garde.verifier_cycle contrôle TOUTES les positions prédites, ou refuse le cycle entier.
local M = {}
local S = core.get_translator("amebots")

local LIMITE_MONDE = 30927
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

-- Jamais creuser (sauf un bloc que le bot a lui-même posé et qui n'a pas changé depuis) : biens et repères d'autrui.
local JAMAIS_CREUSER = { "^protector:", "_locked", "chest", "door", "sign", "^advtrains", "travelnet", "bedrock",
	"^bones:" }
-- Liste noire de pose (docs/SPEC.md §10.1, contrôle 8 ; Q7).
local LISTE_NOIRE = { "lava", "corium", "chernobylite", "^fire:", "tnt", "^protector:", "^digtron:auto_controller" }

local function correspond(nom, motifs)
	for _, m in ipairs(motifs) do
		if nom:find(m) then return true end
	end
	return false
end
M.en_liste_noire = function(nom) return correspond(nom, LISTE_NOIRE) end

local budgets = {} -- [bot] = { jetons, t } : seau de blocs par seconde

local function budget_ok(bot)
	local b = budgets[bot] or { jetons = amebots.cfg.blocs_par_seconde, t = core.get_us_time() }
	budgets[bot] = b
	local maintenant = core.get_us_time()
	b.jetons = math.min(amebots.cfg.blocs_par_seconde,
		b.jetons + (maintenant - b.t) / 1e6 * amebots.cfg.blocs_par_seconde)
	b.t = maintenant
	if b.jetons < 1 then return false end
	b.jetons = b.jetons - 1
	return true
end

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

-- sans_budget : une position parmi celles d'un cycle, qui ne compte que pour une opération.
local function controles(bot, op, pos, objet, sans_budget)
	local cfg, zones = amebots.cfg, amebots.zones
	-- 1. bot actif
	if not amebots.etat.actif(amebots.e, bot) then return S("tu es en pause"), "leger" end
	-- 2. position chargée, dans le monde
	if math.max(math.abs(pos.x), math.abs(pos.y), math.abs(pos.z)) > LIMITE_MONDE then
		return S("hors du monde"), "grave"
	end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return S("carte pas encore chargée ici"), "leger" end
	-- 3. territoire, puis zone de travail
	if not amebots.presence.dans_territoire(pos) then return S("hors du territoire des AmeBots"), "grave" end
	local zone = zones.zone_de_travail(bot, pos)
	if not zone then return S("hors de tes zones de travail"), "leger" end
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
	if owner ~= "" and owner ~= bot then return S("appartient à @1", owner), "grave" end
	if op == "creuser" then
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
		if correspond(objet, LISTE_NOIRE) or ((idef.groups or {}).not_in_creative_inventory or 0) > 0 then
			return S("interdit de poser ça (@1)", objet), "grave"
		end
		if source_eau_au_bord(objet, pos, zone) then return S("eau trop près du bord de la zone"), "grave" end
	elseif op == "inventaire" then
		-- inventaire d'un nœud : seulement le four (corps/four.lua) ou le tunnelier (corps/digtron.lua) de ce bot
		if not amebots.four.a_lui(bot, pos) and not amebots.digtron.a_lui(bot, pos) then
			return S("ce n'est pas à toi"), "grave"
		end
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

function M.verifier(bot, op, pos, objet)
	pos = vector.round(pos)
	local raison, gravite, zone = controles(bot, op, pos, objet)
	if raison then
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s %s %s : %s"):format(bot, op, core.pos_to_string(pos), raison))
		return false, raison, gravite
	end
	-- un inventaire ne change aucun nœud : ni journal d'annulation, ni jeton
	if op == "inventaire" then return true end
	-- 10. journal d'annulation AVANT l'effet, puis jeton à usage unique pour la sentinelle
	local entree = amebots.annulation.noter(bot, pos, zone.id, op)
	amebots.sentinelle.emettre(bot, op, pos)
	return true, entree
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
