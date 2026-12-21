-- Catalogue de matériaux de la conception générative (docs/SPEC.md §11, docs/OUTILS.md §5.3) : logique pure.
-- Le modèle ne choisit ses matériaux QUE dans ce catalogue (une soixantaine de nœuds réels, jamais tout le registre) ;
-- chaque identifiant est ensuite revérifié. Les formes (escaliers, dalles, pentes) n'y sont pas : le compilateur les
-- tire du matériau du toit ou de la base.
-- noms : noms du registre (triés) ; def(nom) -> définition ; a_des_formes(nom) -> escaliers ou pentes existent pour
-- ce matériau ; exclu(nom) -> liste noire, mod caché. Ordre : les matériaux de construction de minetest_game d'abord
-- (pierre, brique, bois, chaume), puis les autres mods, les blocs de métal et de gemmes en dernier.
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

-- Catalogue : { blocs = { … }, bois, toits, verres, lumieres } ; un matériau de toit est aussi un bloc (mur, base).
function M.construire(noms, def, a_des_formes, exclu)
	local par = { blocs = {}, bois = {}, toits = {}, verres = {}, lumieres = {} }
	local ordre = {}
	for _, n in ipairs(noms) do ordre[#ordre + 1] = n end
	local function rang(n)
		if n:find("^default:%a+block$") or n == "default:mese" then return 2 end -- métaux, gemmes
		if n:find("^default:") or n == "farming:straw" then return 0 end
		return 1
	end
	table.sort(ordre, function(a, b)
		if rang(a) ~= rang(b) then return rang(a) < rang(b) end
		return a < b
	end)
	for _, n in ipairs(ordre) do
		if not exclu(n) then
			local classe = M.classer(n, def(n), a_des_formes)
			if classe then
				local liste = par[classe]
				if #liste < M.QUOTAS[classe] then liste[#liste + 1] = n end
				if classe == "toits" and #par.blocs < M.QUOTAS.blocs then par.blocs[#par.blocs + 1] = n end
			end
		end
	end
	return par
end

-- Formes d'un matériau (noms réels, alias suivis par existe) : pente du toit (moreblocks, sinon escalier), escalier,
-- angle saillant, dalle. Les formes de stairs et de moreblocks portent le nom du bloc (default:brick -> brick).
function M.formes_de(nom, existe)
	local sub = nom and nom:match(":(.+)$")
	if not sub then return nil end
	local function premier(...)
		for _, n in ipairs({ ... }) do
			local r = existe(n)
			if r then return type(r) == "string" and r or n end
		end
	end
	local f = { escalier = premier("stairs:stair_" .. sub, "moreblocks:stair_" .. sub),
		angle = premier("moreblocks:slope_" .. sub .. "_outer", "stairs:stair_outer_" .. sub),
		dalle = premier("stairs:slab_" .. sub, "moreblocks:slab_" .. sub) }
	f.pente = premier("moreblocks:slope_" .. sub) or f.escalier
	if not f.pente or not f.dalle then return nil end
	return f
end

-- Liste des choix d'un rôle du programme (mur, toit…), dans l'ordre du catalogue.
function M.choix(catalogue, role)
	return catalogue[M.ROLE_DE[role]] or {}
end

return M
