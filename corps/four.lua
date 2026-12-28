-- Four du bot (outil commun cuire, docs/OUTILS.md §4 ; fonte des mineurs, jalon J7). Un vrai four de minetest_game,
-- posé par le bot à sa base (étape « placer », donc garde.lua, journal, sentinelle), qui cuit en vrai temps.
-- SEUL module qui écrit dans l'inventaire d'un nœud (vérifié par .tests/test_statique.lua), et seulement dans le four
-- de ce bot : position gardée dans le mod storage (« four:<bot> »), contrôlée par garde.verifier(bot,
-- "inventaire", pos) avant chaque chargement et chaque vidage. Rien n'y reste : à la fin, tout revient dans le sac.
local M = {}
local S = core.get_translator("amebots")

M.FOURS = { ["default:furnace"] = true, ["default:furnace_active"] = true }
M.OBJET = "default:furnace"
M.MARGE = 30 -- secondes de plus que la cuisson prévue avant d'abandonner
local LISTES = { "dst", "src", "fuel" }

-- Logique pure ----------------------------------------------------------------------------------------------------

-- Combustibles qu'il faut pour n cuissons de `cuisson` secondes, avec un combustible qui brûle `brule` secondes.
function M.besoin(n, cuisson, brule)
	if brule <= 0 then return math.huge end
	return math.max(1, math.ceil(n * cuisson / brule))
end

-- Combustible à prendre dans le sac : candidats = { { nom, n, brule, garde } } (déjà sans l'objet à cuire ni les
-- outils ; garde : torches, brûlées seulement s'il n'y a rien d'autre, un mineur en a besoin). Celui qui suffit en
-- gaspillant le moins (secondes brûlées en trop), à égalité le nom ; si aucun ne suffit, celui qui brûle le plus
-- longtemps en tout. Renvoie nom, nombre à prendre (ou nil).
function M.choisir_combustible(candidats, n, cuisson)
	local besoin = n * cuisson
	local tries = {}
	local gardes = {}
	for _, c in ipairs(candidats) do
		local liste = c.garde and gardes or tries
		if c.brule > 0 and c.n > 0 then liste[#liste + 1] = c end
	end
	if #tries == 0 then tries = gardes end
	table.sort(tries, function(a, b) return a.nom < b.nom end)
	local mieux, perte
	for _, c in ipairs(tries) do
		local k = M.besoin(n, cuisson, c.brule)
		if k <= c.n and (not perte or k * c.brule - besoin < perte) then mieux, perte = c, k * c.brule - besoin end
	end
	if mieux then return mieux.nom, M.besoin(n, cuisson, mieux.brule) end
	table.sort(tries, function(a, b)
		if a.n * a.brule ~= b.n * b.brule then return a.n * a.brule > b.n * b.brule end
		return a.nom < b.nom
	end)
	if tries[1] then return tries[1].nom, tries[1].n end
end

-- Lieu du four autour de la place du bot à la base : la première case libre posée sur un sol solide, qui n'est la place
-- d'aucun bot. Ses six voisines d'abord ; puis de plus en plus loin, à un bloc près en hauteur : une base en pente n'a
-- parfois rien de plat à côté (constaté le 2026-12-28). lire(pos) -> nom ; solide(nom), libre(nom) -> booléen.
local AUTOUR = { { 0, 0, -1 }, { 0, 0, 1 }, { 1, 0, -1 }, { -1, 0, -1 }, { 1, 0, 1 }, { -1, 0, 1 } }
local LOIN = 6
for r = 1, LOIN do
	for _, dy in ipairs({ 0, 1, -1 }) do
		for dx = -r, r do for dz = -r, r do
			if math.max(math.abs(dx), math.abs(dz)) == r then AUTOUR[#AUTOUR + 1] = { dx, dy, dz } end
		end end
	end
end
function M.emplacement(place, lire, libre, solide, autres)
	for _, d in ipairs(AUTOUR) do
		local p = { x = place.x + d[1], y = place.y + d[2], z = place.z + d[3] }
		local pris = false
		for _, a in ipairs(autres or {}) do
			if a.x == p.x and a.z == p.z and math.abs(a.y - p.y) <= 1 then pris = true end
		end
		if not pris and libre(lire(p)) and solide(lire({ x = p.x, y = p.y - 1, z = p.z })) then return p end
	end
end

-- Effets -------------------------------------------------------------------------------------------------------------

local stockage
function M.init(st) stockage = st end

local function cle(bot) return "four:" .. bot end

function M.position(bot)
	local s = stockage:get_string(cle(bot))
	return s ~= "" and core.string_to_pos(s) or nil
end

-- Le four de ce bot, désormais (un neuf remplace l'ancien).
function M.garder(bot, pos) stockage:set_string(cle(bot), core.pos_to_string(pos)) end

-- Le four de ce bot : celui de sa fiche de stockage, ou celui qu'il vient de poser (journal d'annulation).
function M.a_lui(bot, pos)
	if not M.FOURS[core.get_node(pos).name] then return false end
	local p = M.position(bot)
	if p and vector.equals(p, pos) then return true end
	return amebots.annulation.pose_par(bot, pos) ~= nil
end

local function temps_cuisson(nom)
	local r = core.get_craft_result({ method = "cooking", width = 1, items = { ItemStack(nom) } })
	return r and not r.item:is_empty() and r.time or nil, r and r.item
end
M.temps_cuisson = temps_cuisson

local function temps_brule(nom)
	local r = core.get_craft_result({ method = "fuel", width = 1, items = { ItemStack(nom) } })
	return r and r.time or 0
end
M.temps_brule = temps_brule

-- Ce qui est resté dans le four du bot (cuisson coupée par /stop, sac plein) : [nom] = nombre. Lecture seule.
function M.contenu(bot)
	local compte, pos = {}, M.position(bot)
	if not pos then return compte end
	core.load_area(pos)
	if not M.FOURS[core.get_node(pos).name] then return compte end
	local finv = core.get_meta(pos):get_inventory()
	for _, l in ipairs(LISTES) do amebots.aides.compter(finv:get_list(l), compte) end
	return compte
end

-- Combustibles du sac et de ce qui est resté dans le four (ni l'objet à cuire, ni un outil), comptés.
function M.combustibles(bot, sauf)
	local compte = M.contenu(bot)
	if sauf then compte[sauf] = nil end
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		local n = p:get_name()
		if not p:is_empty() and n ~= sauf and not core.registered_tools[n] then
			compte[n] = (compte[n] or 0) + p:get_count()
		end
	end
	local t = {}
	for n, k in pairs(compte) do
		local b = temps_brule(n)
		if b > 0 then t[#t + 1] = { nom = n, n = k, brule = b, garde = core.get_item_group(n, "torch") > 0 } end
	end
	table.sort(t, function(a, b) return a.nom < b.nom end)
	return t
end

-- Tout ce qui est dans le four revient dans le sac (ce qui ne tient pas y reste). Renvoie le nombre de `objet`
-- repris, et true si tout a tenu.
local function vider(bot, pos, objet)
	local ok, raison = amebots.garde.verifier(bot, "inventaire", pos)
	if not ok then return nil, raison end
	local finv, sac = core.get_meta(pos):get_inventory(), amebots.actions.inventaire.get(bot)
	local repris, tout = 0, true
	for _, l in ipairs(LISTES) do
		for i, p in ipairs(finv:get_list(l) or {}) do
			if not p:is_empty() then
				local reste = sac:add_item("main", p)
				if l == "dst" and p:get_name() == objet then repris = repris + p:get_count() - reste:get_count() end
				finv:set_stack(l, i, reste)
				if not reste:is_empty() then tout = false end
			end
		end
	end
	amebots.actions.inventaire.sauver(bot)
	return repris, tout
end

local function finir(bot, t, pos, raison)
	local repris, tout = vider(bot, pos, t.four.sortie)
	if not repris then return "echec", tout end
	t.cuit = { nom = t.four.sortie, n = repris }
	if not tout then return "arret", S("sac plein : des objets sont restés dans le four") end
	if raison then return "arret", raison end
	return "suivante"
end

local function charger(bot, t, e)
	local ok, raison = amebots.garde.verifier(bot, "inventaire", e.pos)
	if not ok then return "echec", raison end
	local _, tout = vider(bot, e.pos, "")
	if not tout then return "arret", S("sac plein : des objets sont restés dans le four") end
	if e.quantite < 1 then return "suivante" end -- rien à cuire : seulement reprendre ce qui était resté
	local cuisson, sortie = temps_cuisson(e.objet)
	if not cuisson then return "arret", S("@1 ne se cuit pas", e.objet) end
	local sac = amebots.actions.inventaire.get(bot)
	local src = sac:remove_item("main", ItemStack(e.objet .. " " .. math.min(e.quantite, 99)))
	if src:is_empty() then return "arret", S("tu n'as pas de @1", e.objet) end
	local n = src:get_count()
	local fuel_nom, fuel_n = e.combustible, nil
	local cands = M.combustibles(bot, e.objet)
	if fuel_nom then
		for _, c in ipairs(cands) do
			if c.nom == fuel_nom then fuel_n = math.min(c.n, M.besoin(n, cuisson, c.brule)) end
		end
	else
		fuel_nom, fuel_n = M.choisir_combustible(cands, n, cuisson)
	end
	if not fuel_n then
		sac:add_item("main", src)
		amebots.actions.inventaire.sauver(bot)
		return "arret", S("rien pour chauffer le four")
	end
	local fuel = sac:remove_item("main", ItemStack(fuel_nom .. " " .. math.min(fuel_n, 99)))
	local finv = core.get_meta(e.pos):get_inventory()
	finv:set_stack("src", 1, src)
	finv:set_stack("fuel", 1, fuel)
	amebots.actions.inventaire.sauver(bot)
	core.get_node_timer(e.pos):start(1.0) -- comme quand un joueur remplit le four
	local maintenant = core.get_us_time() / 1e6
	t.four = { debut = maintenant, fin = maintenant + n * cuisson + M.MARGE, sortie = sortie:get_name(), n = n }
	core.log("action", ("[amebots] %s : four %s chargé (%d × %s, %d × %s)"):format(bot, core.pos_to_string(e.pos), n,
		e.objet, fuel:get_count(), fuel_nom))
	return "patienter"
end

-- Étape « four » de corps/taches.lua : charger, attendre la vraie cuisson (node timer du four), tout reprendre.
function M.etape(bot, t, e)
	if not M.a_lui(bot, e.pos) then return "echec", S("ce n'est pas ton four") end
	M.garder(bot, e.pos)
	if not t.four then return charger(bot, t, e) end
	local maintenant = core.get_us_time() / 1e6
	local finv = core.get_meta(e.pos):get_inventory()
	if finv:get_stack("src", 1):is_empty() then return finir(bot, t, e.pos) end
	if maintenant > t.four.fin then return finir(bot, t, e.pos, S("le four n'a pas fini à temps")) end
	-- éteint, avec encore à cuire : plus de combustible (ou plus de place à la sortie)
	if core.get_node(e.pos).name == "default:furnace" and maintenant > t.four.debut + 3 then
		return finir(bot, t, e.pos, S("le four s'est éteint : plus de combustible"))
	end
	return "patienter"
end

return M
