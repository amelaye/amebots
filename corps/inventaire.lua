-- Inventaire des bots (docs/SPEC.md §3.5) et faux joueur (§3.4). Inventaire détaché, visible du seul compte du bot,
-- non modifiable par les joueurs ; sauvegardé dans le mod storage. Pas de mort, pas de perte d'objets.
-- Le faux joueur (fakelib) porte le nom du bot, sa position, sa direction et CET inventaire : ce que les mods
-- attribuent au « joueur » (propriétaire d'une machine, objets ramassés en creusant) va au bot.
local M = { inventaires = {} }
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

local LISTES = { main = 32, craft = 9 }
local REFUS = { allow_move = function() return 0 end, allow_put = function() return 0 end,
	allow_take = function() return 0 end }

local function cle(bot) return "inv:" .. bot end

function M.sauver(bot)
	local inv = M.inventaires[bot]
	if not inv then return end
	M.ajuster(bot)
	local t = {}
	for liste in pairs(LISTES) do
		t[liste] = {}
		for i, pile in ipairs(inv:get_list(liste)) do t[liste][i] = pile:to_string() end
	end
	amebots.aides.ecrire(cle(bot), t)
end

function M.get(bot)
	local inv = M.inventaires[bot]
	if inv then return inv end
	inv = core.create_detached_inventory("amebots_" .. bot, REFUS, bot)
	for liste, taille in pairs(LISTES) do inv:set_size(liste, taille) end
	local t = amebots.aides.lire(cle(bot)) or {}
	for liste in pairs(LISTES) do
		for i, s in ipairs(t[liste] or {}) do inv:set_stack(liste, i, ItemStack(s)) end
	end
	M.inventaires[bot] = inv
	return inv
end

function M.sauver_tout()
	for bot in pairs(M.inventaires) do M.sauver(bot) end
end

-- Faux joueur du bot, tenant en main la case `index` de son inventaire principal (recréé avant chaque action).
-- index absent : il n'a rien de particulier en main (un menu, une machine), et rien ne se voit (corps/en_main.lua).
function M.faux_joueur(bot, pos, direction, index)
	if index and amebots.en_main then
		amebots.en_main.servir(bot, M.get(bot):get_stack("main", index):get_name())
	end
	return fakelib.create_player({ name = bot, position = pos, direction = direction or { x = 0, y = 0, z = 1 },
		inventory = M.get(bot), wield_list = "main", wield_index = index or 1 })
end

-- Provenance des objets du sac (docs/SPEC.md §10.6) : les fournitures d'Archi, et ce qu'elle en fabrique, ne se
-- livrent ni ne se donnent ; ce qui vient de l'entrepôt ou d'une livraison ne se donne pas à un joueur.
-- Stockage : « fournitures » et « communs », { [bot] = { [objet] = nombre } }, relus une fois, gardés en mémoire.
local registres = {}

local function lire(registre)
	if not registres[registre] then
		registres[registre] = amebots.aides.lire(registre) or {}
	end
	return registres[registre]
end

local function ecrire(registre) amebots.aides.ecrire(registre, lire(registre)) end

local function compter(registre, bot, objet, n)
	local d = lire(registre)
	d[bot] = d[bot] or {}
	d[bot][objet] = (d[bot][objet] or 0) + n
	ecrire(registre)
end

function M.porte(bot, objet)
	local n = 0
	for _, pile in ipairs(M.get(bot):get_list("main")) do
		if pile:get_name() == objet then n = n + pile:get_count() end
	end
	return n
end

-- Un compte ne dépasse jamais ce que le bot porte encore : ce qui est employé est oublié. Pour une fourniture, le
-- terrain naturel seulement (Archi pose un tronc, puis en abat dix : ceux-là sont à elle) ; une brique le reste.
function M.ajuster(bot)
	for _, registre in ipairs({ "fournitures", "communs" }) do
		local change = false
		for objet, n in pairs(lire(registre)[bot] or {}) do
			if registre == "communs" or terrain.naturel(core.registered_nodes[objet]) then
				local reste = math.min(n, M.porte(bot, objet))
				if reste ~= n then
					lire(registre)[bot][objet] = reste > 0 and reste or nil
					change = true
				end
			end
		end
		if change then ecrire(registre) end
	end
end

-- Pour Archi, une brique reste une fourniture. Les autres n'ont reçu que la matière de leurs premiers outils : dès
-- qu'ils en portent davantage, c'est qu'ils l'ont gagnée (son serveur, 2026-12-31 : leur pavé était refusé à
-- l'entrepôt, à cause de celui de leur installation, et les mineurs le jetaient).
function M.est_fourniture(bot, objet)
	local n = (lire("fournitures")[bot] or {})[objet] or 0
	return n > 0 and (core.check_player_privs(bot, { give = true }) or M.porte(bot, objet) <= n)
end
function M.noter_fourniture(bot, objet, n) compter("fournitures", bot, objet, n) end

-- Reçu de l'entrepôt ou d'un collègue.
function M.noter_commun(bot, objet, n) compter("communs", bot, objet, n) end

-- Combien de ces objets il a gagnés lui-même.
function M.propres(bot, objet)
	return math.max(0, M.porte(bot, objet) - ((lire("communs")[bot] or {})[objet] or 0))
end

-- Ce que contient le sac : { [objet] = nombre } ; et ce qui a changé depuis une telle photo : gagné, perdu (ou nil).
function M.photo(bot)
	return amebots.aides.compter(M.get(bot):get_list("main"))
end
function M.depuis_photo(bot, avant)
	local apres, gagne, perdu = M.photo(bot), {}, {}
	for o, n in pairs(apres) do if n > (avant[o] or 0) then gagne[o] = n - (avant[o] or 0) end end
	for o, n in pairs(avant) do if n > (apres[o] or 0) then perdu[o] = n - (apres[o] or 0) end end
	return next(gagne) and gagne or nil, next(perdu) and perdu or nil
end

-- Ce qu'une pose a changé dans le sac : gagné (le seau vide), perdu (l'objet posé) ; son annulation fait l'inverse. Les
-- fournitures d'Archi ne reviennent pas : elles viennent de rien, et rempliraient son sac.
function M.pris(bot, avant)
	local gagne, perdu = M.depuis_photo(bot, avant)
	for objet in pairs(perdu or {}) do if M.est_fourniture(bot, objet) then return gagne, nil end end
	return gagne, perdu
end

-- Le sac d'Archi est plein : ses déblais et ses fournitures y prennent toute la place (constaté au J10b : la Grand-Rue
-- d'une ville, taillée dans un coteau, donne 24 piles de terre, et plus rien ne se bâtissait). Elle garde une pile de
-- chaque terrain, le reste est détruit, comme avec jeter ; si ça ne libère rien, ses fournitures retournent d'où elles
-- viennent, elle en reprendra. Jamais ce qu'on lui a livré ; et jamais le sac de qui ne se fournit pas : sa pierre est
-- son gain. Renvoie vrai si une case s'est libérée.
function M.alleger(bot)
	if not core.check_player_privs(bot, { give = true }) then return false end
	local inv, jetes, vus = M.get(bot), {}, {}
	local communs = lire("communs")[bot] or {}
	local function livre(objet) return (communs[objet] or 0) > 0 end
	local function vider(i, pile)
		jetes[#jetes + 1] = pile:get_count() .. " × " .. pile:get_name()
		inv:set_stack("main", i, ItemStack(""))
	end
	for i, pile in ipairs(inv:get_list("main")) do
		local objet = pile:get_name()
		if not pile:is_empty() and not livre(objet) and terrain.naturel(core.registered_nodes[objet]) then
			if vus[objet] then vider(i, pile) end
			vus[objet] = true
		end
	end
	if #jetes == 0 then
		for i, pile in ipairs(inv:get_list("main")) do
			local objet = pile:get_name()
			if not pile:is_empty() and not livre(objet) and M.est_fourniture(bot, objet) then vider(i, pile) end
		end
	end
	if #jetes == 0 then return false end
	M.sauver(bot)
	core.log("action", ("[amebots] %s : sac plein, allégé de %s"):format(bot, table.concat(jetes, ", ")))
	return true
end

-- Première case de l'inventaire principal qui contient cet objet, ou nil.
function M.case_de(bot, objet)
	for i, pile in ipairs(M.get(bot):get_list("main")) do
		if pile:get_name() == objet then return i end
	end
end

return M
