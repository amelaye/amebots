-- Catalogue de matériaux de la conception générative (docs/SPEC.md §11, docs/OUTILS.md §5.3) : logique pure.
-- Le modèle ne choisit ses matériaux QUE dans ce catalogue (une soixantaine de nœuds réels, jamais tout le registre) ;
-- chaque identifiant est ensuite revérifié. Les formes (escaliers, dalles, pentes) n'y sont pas : le compilateur les
-- tire du matériau du toit ou de la base.
-- noms : noms du registre ; def(nom) -> définition ; a_des_formes(nom) -> ce matériau a ses pentes et ses dalles ;
-- exclu(nom) -> liste noire, mod caché. Tous les mods du serveur y passent, à parts mesurées.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local M = {}

-- Rôles du programme (clés de « materiaux ») et leur nombre de choix au plus.
M.QUOTAS = { blocs = 34, bois = 8, toits = 24, verres = 5, lumieres = 5 }
M.ROLE_DE = { base = "blocs", mur = "blocs", mur2 = "blocs", accent = "blocs", sol = "blocs", poutre = "bois",
	toit = "toits", verre = "verres", lumiere = "lumieres" }

local function g(d, k) return ((d and d.groups) or {})[k] or 0 end

-- Meuble ou machine (coffre, four, bibliothèque : un inventaire ou un menu) : jamais un matériau. Hors du moteur,
-- l'export du mod de dev le note dans « interactif ».
local function interactif(d) return d.interactif or d.on_construct ~= nil or d.on_rightclick ~= nil end

-- Bloc plein, posable, qui ne coule ni ne tombe, ni minerai ni terrain couvert d'herbe ; ni meuble, ni glace (elle
-- fond).
local function plein(nom, d)
	return d and (d.drawtype == nil or d.drawtype == "normal") and d.walkable ~= false and (d.liquidtype or "none")
		== "none" and g(d, "falling_node") == 0 and g(d, "not_in_creative_inventory") == 0 and g(d, "leaves") == 0
		and (d.description or "") ~= "" and not nom:find("_with_", 1, true) and (d.light_source or 0) == 0
		and not interactif(d) and g(d, "slippery") == 0 and g(d, "cools_lava") == 0
end

-- Matériau de construction : façonné (is_ground_content = false), ou une pierre brute.
local function de_construction(d)
	return d.is_ground_content == false or g(d, "stone") > 0
end

function M.classer(nom, d, a_des_formes)
	if not d or g(d, "not_in_creative_inventory") > 0 then return nil end -- caché d'un joueur (four allumé…)
	local dt = d.drawtype or "normal"
	if (d.light_source or 0) >= 8 and (dt == "normal" or dt:find("^glasslike")) and not interactif(d) then
		return "lumieres"
	end
	if (dt:find("^glasslike") and d.walkable ~= false) or nom:find("^xpanes:.+_flat$") then return "verres" end
	if not plein(nom, d) then return nil end
	if g(d, "tree") > 0 then return "bois" end
	if not de_construction(d) then return nil end
	if a_des_formes(nom) then return "toits" end
	return "blocs"
end

-- Tout ce que le serveur offre, classé une fois pour toutes : { classe = { noms triés } } ; un matériau de toit est
-- aussi
-- un bloc (mur, base).
function M.indexer(noms, def, a_des_formes, exclu)
	local par = { blocs = {}, bois = {}, toits = {}, verres = {}, lumieres = {} }
	local ordre = {}
	for _, n in ipairs(noms) do ordre[#ordre + 1] = n end
	table.sort(ordre)
	for _, n in ipairs(ordre) do
		if not exclu(n) then
			local classe = M.classer(n, def(n), a_des_formes)
			if classe then
				table.insert(par[classe], n)
				if classe == "toits" then table.insert(par.blocs, n) end
			end
		end
	end
	return par
end

-- Ce qu'évoque un mot du brief : des morceaux d'identifiants. Le goût reste au modèle ; ceci ne fait que mettre sous
-- ses
-- yeux, parmi des centaines de blocs, ceux qui ont une chance de lui servir.
M.EVOQUE = {
	{ "steampunk vapeur cuivre laiton engrenage machine", { "copper", "brass", "bronze", "rust", "cast_iron", "basalt",
		"ors", "hardwood", "sequoia", "patina" } },
	{ "usine industriel atelier manufacture filature entrepot hangar", { "brick", "concrete", "cement", "steel", "tar",
		"iron", "asphalt", "sidewalk", "grey" } },
	{ "nucleaire centrale reacteur beton bunker", { "concrete", "cement", "stainless", "resistant", "grey", "steel" } },
	{ "futur futuriste moderne laboratoire villa contemporain", { "scifi", "white", "concrete", "cement", "cedar", "birch",
		"glass", "steel" } },
	{ "haussmann immeuble paris bourgeois art_deco palace hotel theatre", { "sandstone", "marble", "tuff", "brass", "gold",
		"slate", "gneiss", "serpentine" } },
	{ "medieval chateau manoir gothique auberge taverne colombage", { "stone_brick", "slate", "cobble", "gneiss", "tuff",
		"chalk", "oak", "hardwood", "schist", "basalt" } },
	{ "japon japonais pagode temple zen asiatique", { "hardwood", "white", "natural", "slate", "red", "pine", "cedar" } },
	{ "romain roman villa forum thermes antique grec", { "marble", "tuff", "ors", "sandstone", "rhyolitic", "gneiss" } },
	{ "desert riad oasis sable souk oriental", { "adobe", "desert", "sandstone", "ors", "natural", "date_palm",
		"orange" } },
	{ "chalet montagne nordique neige scandinave foret cabane", { "spruce", "fir", "sequoia", "pine", "gneiss", "slate",
		"aspen", "birch" } },
	{ "maison cottage ferme grange campagne jardin", { "wood", "planks", "straw", "brick", "cobble", "oak", "clay" } },
	{ "marin port phare plage bateau", { "white", "blue", "cyan", "planks", "chalk", "birch" } },
}

local function hasard(s, graine) -- un nombre stable tiré d'un nom : le choix change d'une demande à l'autre
	local h = 5381 + (graine or 0) * 131
	for i = 1, #s do h = (h * 33 + s:byte(i)) % 1000003 end
	return h
end

-- Un catalogue à la mesure du prompt (M.QUOTAS), tiré de l'index selon le brief : ce qu'il évoque d'abord, de tous les
-- mods à la fois (aucun ne prend plus du tiers), et une part d'imprévu selon la graine. Listes triées (déterminisme).
function M.choisir(index, brief, graine)
	local motifs, texte = {}, " " .. (brief or ""):lower() .. " "
	for _, e in ipairs(M.EVOQUE) do
		for mot in e[1]:gmatch("%S+") do
			if texte:find(mot, 1, true) then
				for _, m in ipairs(e[2]) do motifs[m] = true end
				break
			end
		end
	end
	local par = {}
	for classe, noms in pairs(index) do
		local notes = {}
		for _, n in ipairs(noms) do
			local note = hasard(n, graine) % 100
			for m in pairs(motifs) do if n:find(m, 1, true) then note = note + 150 break end end
			if n:find("^default:") then note = note + 20 end
			if n:find("^default:%a+block$") and not motifs.copper and not motifs.gold then note = note - 60 end
			notes[#notes + 1] = { n, note }
		end
		table.sort(notes, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
		local quota, compte, liste, restants = M.QUOTAS[classe], {}, {}, {}
		local par_mod = math.max(3, math.ceil(quota / 3))
		for _, x in ipairs(notes) do
			local mod = x[1]:match("^([^:]+)")
			if #liste < quota and (compte[mod] or 0) < par_mod then
				compte[mod] = (compte[mod] or 0) + 1
				liste[#liste + 1] = x[1]
			else
				restants[#restants + 1] = x[1]
			end
		end
		for _, n in ipairs(restants) do if #liste < quota then liste[#liste + 1] = n end end
		table.sort(liste)
		par[classe] = liste
	end
	return par
end

-- Catalogue sans brief (tests, outils hors du jeu).
function M.construire(noms, def, a_des_formes, exclu)
	return M.choisir(M.indexer(noms, def, a_des_formes, exclu), "", 0)
end

-- Le matériau a-t-il ses pentes et ses dalles (de quoi faire un toit) ?
function M.a_des_formes(nom, existe, scie)
	for _, forme in ipairs({ "pente", "dalle" }) do
		local n = coupes.noeud(nom, forme, existe, scie)
		if type(n) ~= "string" then return false end
	end
	return true
end

-- Liste des choix d'un rôle du programme (mur, toit…), dans l'ordre du catalogue.
function M.choix(catalogue, role)
	return catalogue[M.ROLE_DE[role]] or {}
end

return M
