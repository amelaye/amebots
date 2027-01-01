-- Ferme de Sillon (logique pure, sans moteur ; docs/OUTILS.md §9, docs/SPEC.md §10.6 ; jalon J7b) : tracé d'un champ
-- (rigoles, terre labourée, clôture, épouvantail), clôture d'un enclos qui suit le terrain, cultures de farming redo,
-- espèces de mobs_animal et plafonds du troupeau. Rien ici ne touche au monde : ce sont des listes d'étapes.
local M = {}

M.COTE_MAX = 16
M.PORTEE_EAU = 3     -- farming redo mouille une terre labourée à 3 blocs de l'eau (soil.lua, find_node_near)
M.PENTE_CHAMP = 2    -- écart de hauteur qu'on aplanit pour un champ
M.PENTE_ENCLOS = 3   -- une clôture suit le terrain, jusqu'à cet écart

local function borner(v, a, b) return math.max(a, math.min(b, v)) end

-- Rangées d'eau d'un champ de `profondeur` rangées (rang 0 à profondeur - 1) : chaque rangée a de l'eau à 3 blocs au
-- plus, avec le moins de rigoles possible.
function M.rigoles(profondeur)
	local pas = 2 * M.PORTEE_EAU + 1
	local n = math.ceil(profondeur / pas)
	local t = {}
	for i = 1, n do t[i] = math.floor((2 * i - 1) * profondeur / (2 * n)) end
	return t
end

-- Champ dans le rectangle r (x0, z0, x1, z1), sol à la hauteur y (le bloc de terre). options : cloture, portillon
-- (noms d'objets, ou nil), epouvantail (booléen). Une seule source par rigole, au milieu : l'eau coule de 7 blocs de
-- chaque côté, et farming redo compte l'eau qui coule. Renvoie { etapes, cases (x, z à semer), sources }.
function M.champ(r, y, options)
	options = options or {}
	local eau = {}
	for _, i in ipairs(M.rigoles(r.z1 - r.z0 + 1)) do eau[r.z0 + i] = true end
	local mx = math.floor((r.x0 + r.x1) / 2)
	local epouvantail
	local etapes, cases, sources = {}, {}, {}
	-- où se tenir : au plus à 1 bloc sur la même rangée, jamais dans la rigole
	local function depuis(x, z)
		if eau[z] then z = (z + 1 <= r.z1) and z + 1 or z - 1 end
		return { x = borner(r.x0 + math.floor((x - r.x0) / 3) * 3 + 1, r.x0, r.x1), y = y + 1, z = z }
	end
	for z = r.z0, r.z1 do
		if eau[z] then
			for x = r.x0, r.x1 do
				etapes[#etapes + 1] = { op = "creuser", pos = { x = x, y = y, z = z }, depuis = depuis(x, z) }
			end
			local s = { x = mx, y = y, z = z }
			sources[#sources + 1] = s
			etapes[#etapes + 1] = { op = "placer", pos = s, nom = "bucket:bucket_water", attendu = "default:water_source",
				depuis = depuis(mx, z) }
			if options.epouvantail and not epouvantail then
				epouvantail = { x = mx, y = y + 1, z = (z + 1 <= r.z1) and z + 1 or z - 1 }
			end
		end
	end
	for z = r.z0, r.z1 do
		if not eau[z] then
			for x = r.x0, r.x1 do
				if not (epouvantail and epouvantail.x == x and epouvantail.z == z) then
					cases[#cases + 1] = { x = x, z = z }
					etapes[#etapes + 1] = { op = "labourer", pos = { x = x, y = y, z = z }, depuis = depuis(x, z) }
				end
			end
		end
	end
	if epouvantail then
		etapes[#etapes + 1] = { op = "placer", pos = epouvantail, nom = "farming:scarecrow_bottom", param2 = 0,
			facultatif = true }
	end
	return { etapes = etapes, cases = cases, sources = sources, epouvantail = epouvantail }
end

-- Tour du rectangle r (une case plus loin que r si dehors), dans l'ordre où on marche : { x, z, dedans_x, dedans_z }.
function M.tour(r)
	local t = {}
	local function ajouter(x, z)
		t[#t + 1] = { x = x, z = z, dx = borner(x, r.x0 + 1, r.x1 - 1), dz = borner(z, r.z0 + 1, r.z1 - 1) }
	end
	for x = r.x0, r.x1 do ajouter(x, r.z0) end
	for z = r.z0 + 1, r.z1 do ajouter(r.x1, z) end
	for x = r.x1 - 1, r.x0, -1 do ajouter(x, r.z1) end
	for z = r.z1 - 1, r.z0 + 1, -1 do ajouter(r.x0, z) end
	return t
end

-- Clôture sur le pourtour de r, qui suit le terrain. sol(x, z) -> y du sol, ou nil. Une bête ne saute pas une clôture,
-- mais elle passerait par-dessus depuis un sol plus haut : chaque poteau monte au-dessus du sol de ses huit voisins.
-- Portillon (fermé) au milieu du côté sud. Renvoie { etapes, clotures (nombre), portillon (position) } ou nil, raison.
function M.cloture(r, sol, cloture, portillon)
	local etapes, n, min, max = {}, 0, nil, nil
	local mx = math.floor((r.x0 + r.x1) / 2)
	local porte
	for _, c in ipairs(M.tour(r)) do
		local s = sol(c.x, c.z)
		if not s then return nil, "carte" end
		min, max = math.min(min or s, s), math.max(max or s, s)
		local haut = s
		for dx = -1, 1 do
			for dz = -1, 1 do haut = math.max(haut, sol(c.x + dx, c.z + dz) or s) end
		end
		local dedans = sol(c.dx, c.dz) or s
		-- regroupés par trois : le bot ne se déplace pas pour chaque poteau
		local px, pz = c.dx, c.dz
		if c.z == r.z0 or c.z == r.z1 then px = borner(r.x0 + 2 + math.floor((c.x - r.x0) / 3) * 3, r.x0 + 1, r.x1 - 1)
		else pz = borner(r.z0 + 2 + math.floor((c.z - r.z0) / 3) * 3, r.z0 + 1, r.z1 - 1) end
		dedans = sol(px, pz) or dedans
		for y = s + 1, haut + 1 do
			local pos = { x = c.x, y = y, z = c.z }
			local est_porte = c.x == mx and c.z == r.z0 and y == s + 1
			if est_porte then porte = pos else n = n + 1 end
			etapes[#etapes + 1] = { op = "placer", pos = pos, nom = est_porte and portillon or cloture,
				param2 = est_porte and 0 or nil, depuis = { x = px, y = dedans + 1, z = pz } }
		end
	end
	if max - min > M.PENTE_ENCLOS then return nil, "pente", max - min end
	return { etapes = etapes, clotures = n, portillon = porte }
end

-- Cultures (farming redo : farming.registered_plants) ----------------------------------------------------------------
-- plantes : la table du mod ; noeud(nom) -> vrai si ce nœud existe. Renvoie la liste triée { crop, seed, jeune (le
-- nœud posé en semant), mure (le nœud mûr) } ; sans les plantes à tuteur (haricot, raisin, cacao).
function M.cultures(plantes, noeud)
	local t = {}
	for _, p in pairs(plantes or {}) do
		if type(p) == "table" and p.crop and p.seed and p.steps and not p.trellis then
			local mure = p.crop .. "_" .. p.steps
			local jeune = noeud(p.seed) and p.seed or (p.crop .. "_1")
			if noeud(mure) and noeud(jeune) then
				t[#t + 1] = { crop = p.crop, seed = p.seed, jeune = jeune, mure = mure }
			end
		end
	end
	table.sort(t, function(a, b) return a.crop < b.crop end)
	return t
end

-- La culture désignée par une graine, un légume ou un de ses nœuds, ou nil.
function M.culture(cultures, nom)
	for _, c in ipairs(cultures) do
		if nom == c.seed or nom == c.crop or nom == c.jeune or nom:match("^(.*)_%d+$") == c.crop then return c end
	end
end

-- Bêtes (mobs_animal) ------------------------------------------------------------------------------------------------
M.ESPECES = { "vache", "mouton", "poule", "lapin", "phacochere" }
local MOTIFS = { vache = "^mobs_animal:cow$", mouton = "^mobs_animal:sheep_", poule = "^mobs_animal:chicken$",
	lapin = "^mobs_animal:bunny$", phacochere = "^mobs_animal:warthog$" }

function M.espece(nom)
	for _, e in ipairs(M.ESPECES) do if nom:find(MOTIFS[e]) then return e end end
end

-- Attraper une bête : chances sur cent et usure, celles de mobs_redo (api.lua, capture_mob) et de mobs_animal. Le lasso
-- d'abord ; le filet suffit aux petites.
M.PRISES = { "mobs:lasso", "mobs:net" }
M.CHANCES = { ["mobs:lasso"] = { vache = 60, mouton = 60, poule = 80, lapin = 80, phacochere = 50 },
	["mobs:net"] = { vache = 5, mouton = 5, poule = 50, lapin = 50, phacochere = 5 } }
M.USURE = { ["mobs:lasso"] = 650, ["mobs:net"] = 4000 }

-- À qui est cette bête ? "sauvage", "a_lui", ou "autrui" (un humain, un autre bot, ou apprivoisée sans maître connu :
-- dans le doute, on n'y touche pas).
function M.maitre(bete, bot)
	local owner = bete.owner or ""
	if owner == bot then return "a_lui" end
	if owner ~= "" or bete.tamed or bete.protected then return "autrui" end
	return "sauvage"
end

-- Combien de bêtes de cette espèce peut-il encore avoir ? compte : { [espèce] = n }.
function M.places(compte, espece, espece_max, total_max)
	local total = 0
	for _, n in pairs(compte) do total = total + n end
	return math.max(0, math.min(espece_max - (compte[espece] or 0), total_max - total))
end

-- Repas à donner à une bête apprivoisée. mobs_redo : au 8e repas (4e pour le lapin) elle cherche un partenaire ; sans
-- reproduction on s'arrête donc juste avant. repas : ce qu'elle a déjà mangé (self.food).
M.REPAS = { vache = 8, mouton = 8, poule = 8, lapin = 4, phacochere = 8 }
function M.repas(espece, mange, reproduire)
	local reste = M.REPAS[espece] - (mange or 0)
	return math.max(0, reproduire and reste or math.min(1, reste - 1))
end

return M
