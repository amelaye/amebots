-- La nuit (docs/SPEC.md §4.7 ; demandes de l'administratrice, 2026-12-27) : à l'heure du journal, un bot laisse son
-- travail. S'il n'a pas de lit, il rentre d'abord s'en faire un (corps/lit.lua) ; il écrit sa page (soir.lua) ; puis il
-- se couche, jusqu'au redémarrage du serveur. Rien n'est gardé : après le redémarrage, il est debout. Un ordre de
-- l'administratrice ou d'un joueur de confiance le réveille, et il ne se recouche pas de la nuit. Sans
-- redémarrage, il se lève tout seul.
local M = {}
local SOMMEIL_MAX = 7200 -- secondes
local PRES_DU_LIT = 2.5  -- blocs : de là, il s'y allonge
local AUTOUR = 12        -- blocs autour de sa place à la base, où il cherche un lit libre s'il n'a pas le sien

local dormeurs = {} -- [bot] = { fin, lit (position en texte) } : la nuit est commencée pour lui
local veilleurs = {} -- [bot] = jusqu'à quand il reste debout (un ordre l'a réveillé)

function M.dort(bot)
	local d = dormeurs[bot]
	if d and os.time() >= d.fin then M.reveiller(bot) end
	return dormeurs[bot] ~= nil
end

-- ordre : quelqu'un a besoin de lui.
function M.reveiller(bot, ordre)
	if not dormeurs[bot] then return end
	dormeurs[bot] = nil
	if ordre then veilleurs[bot] = os.time() + SOMMEIL_MAX end
	amebots.presence.entite.animer(bot, "stand")
	core.log("action", ("[amebots] %s se lève"):format(bot))
end

local function veille(bot) return os.time() < (veilleurs[bot] or 0) end

-- Il laisse tout, et rentre à la base à pied, par son escalier s'il est au fond de sa mine. suite(vrai s'il y est, ou
-- s'il n'a pas pu : il passera la nuit où il est ; faux : réveillé en route). Jamais de téléport (administratrice).
local function a_la_base(bot, suite)
	amebots.esprit.vider(bot) -- d'abord : la fin de sa tâche coupée ne compte pas comme un échec
	amebots.taches.annuler(bot)
	amebots.deplacement.annuler(bot)
	amebots.approche.cesser(bot)
	dormeurs[bot] = dormeurs[bot] or { fin = os.time() + SOMMEIL_MAX }
	local place = amebots.presence.place_base(bot)
	local function arrive(ok)
		if not dormeurs[bot] then return suite(false) end -- réveillé en route
		if not ok then core.log("action", ("[amebots] %s : pas de chemin jusqu'à la base, il dort là"):format(bot)) end
		suite(true)
	end
	if amebots.telesiege.assis(bot) then amebots.telesiege.descendre(bot) end
	amebots.esprit.mine.sortir(bot, function()
		if not dormeurs[bot] then return suite(false) end
		if not place or not amebots.deplacement.aller(bot, place, nil, arrive) then arrive(false) end
	end)
end

-- Avant sa page : un lit, s'il n'en a pas. suite() une fois, qu'il y arrive ou non.
function M.preparer(bot, suite)
	if veille(bot) or not amebots.etat.actif(amebots.e, bot) or not amebots.lit.modele()
			or amebots.lit.position(bot) then return suite() end
	a_la_base(bot, function(la)
		if not la then return suite() end
		local function fini(ok, dit)
			dit = core.get_translated_string("fr", tostring(dit or ""))
			amebots.soir.travail(bot, "faire_lit", ok, dit)
			if ok then amebots.esprit.memoire.ajouter(bot, "Je me suis fait un lit, à la base.") end
			suite()
		end
		local ok, raison = amebots.lit.faire(bot, fini)
		if not ok then fini(false, raison) end
	end)
end

-- Où s'allonger : { x, y, z, yaw } sur le lit dont le pied est en q.
local function sur(q)
	local dir = core.facedir_to_dir((core.get_node(q).param2 or 0) % 32)
	return { x = q.x + dir.x / 2, y = q.y + 0.07, z = q.z + dir.z / 2, yaw = math.atan2(dir.x, -dir.z) }
end

-- Son lit ; sinon le premier lit libre près de p, qui n'est pas celui d'un collègue. nil : par terre.
local function lit(bot, p)
	local mien = amebots.lit.position(bot)
	if mien then return mien end
	local pris = {}
	for _, d in pairs(dormeurs) do if d.lit then pris[d.lit] = true end end
	local trouves = core.find_nodes_in_area(vector.subtract(p, { x = AUTOUR, y = 4, z = AUTOUR }),
		vector.add(p, { x = AUTOUR, y = 6, z = AUTOUR }), "group:bed")
	table.sort(trouves, function(a, b)
		local da, db = vector.distance(a, p), vector.distance(b, p)
		if da ~= db then return da < db end
		return core.pos_to_string(a) < core.pos_to_string(b)
	end)
	for _, q in ipairs(trouves) do
		if core.get_item_group(core.get_node(q).name, "bed") == 1 -- 1 : le pied, 2 : la tête
				and not pris[core.pos_to_string(q)] and amebots.presence.dans_territoire(q)
				and not amebots.lit.a_un_autre(bot, q) then return q end
	end
end

function M.coucher(bot)
	if veille(bot) or not amebots.etat.actif(amebots.e, bot) then return end
	a_la_base(bot, function(la)
		local obj = amebots.presence.entite.objet(bot)
		if not la or not obj then return end
		local function s_allonger(q)
			if q then
				local place = sur(q)
				dormeurs[bot].lit = core.pos_to_string(q)
				obj:set_pos(place)
				obj:set_yaw(place.yaw)
			end
			amebots.presence.entite.animer(bot, "lay")
			core.log("action", ("[amebots] %s dort%s"):format(bot, q and " dans un lit" or " par terre"))
		end
		local q = lit(bot, amebots.presence.entite.noeud(obj:get_pos()))
		if not q then return s_allonger(nil) end
		-- il marche jusqu'à côté de son lit, puis s'y couche
		dormeurs[bot].lit = core.pos_to_string(q)
		local function a_cote()
			if not dormeurs[bot] or not obj:get_pos() then return end
			s_allonger(vector.distance(obj:get_pos(), q) <= PRES_DU_LIT and q or nil)
		end
		for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 } }) do
			local p = { x = q.x + d[1], y = q.y, z = q.z + d[2] }
			if vector.distance(obj:get_pos(), q) > PRES_DU_LIT and amebots.deplacement.libre(p)
					and amebots.deplacement.aller(bot, p, nil, a_cote) then return end
		end
		a_cote()
	end)
end

return M
