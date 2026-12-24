-- Conception générative (jalon J6) : catalogue de matériaux, programme validé, compilateur. Logique pure.
local T = ...
local ROOT = T.ROOT or "."
local catalogue = dofile(ROOT .. "/plans/catalogue.lua")
local conception = dofile(ROOT .. "/plans/conception.lua")
local mesures = dofile(ROOT .. "/plans/mesures.lua")
local D = dofile(ROOT .. "/esprit/decision.lua")
local json = require("tests.json")

-- Registre fictif.
local DEFS = {
	["default:brick"] = { is_ground_content = false, description = "Brique", groups = { cracky = 3 } },
	["default:wood"] = { is_ground_content = false, description = "Planches", groups = { choppy = 3, wood = 1 } },
	["default:stone"] = { description = "Pierre", groups = { cracky = 3, stone = 1 } },
	["default:dirt"] = { description = "Terre", groups = { crumbly = 3 } },
	["default:sand"] = { description = "Sable", groups = { crumbly = 3, falling_node = 1 } },
	["default:tree"] = { is_ground_content = false, description = "Tronc", groups = { tree = 1 },
		paramtype2 = "facedir" },
	["default:glass"] = { is_ground_content = false, description = "Verre", drawtype = "glasslike_framed_optional" },
	["default:meselamp"] = { is_ground_content = false, description = "Lampe", drawtype = "glasslike", light_source = 14 },
	["default:chest"] = { is_ground_content = false, description = "Coffre", interactif = true },
	["default:ice"] = { is_ground_content = false, description = "Glace", groups = { slippery = 3, cools_lava = 1 } },
	["default:lava_source"] = { description = "Lave", drawtype = "liquid", liquidtype = "source" },
	["stairs:stair_brick"] = { description = "Escalier", drawtype = "nodebox" },
	["stairs:slab_brick"] = { description = "Dalle", drawtype = "nodebox" },
	["moreblocks:slope_brick"] = { description = "Pente", drawtype = "mesh" },
}
local ALIAS = { ["stairs:slab_brick"] = "moreblocks:slab_brick" }
DEFS["moreblocks:slab_brick"] = DEFS["stairs:slab_brick"]
local function existe(n)
	if ALIAS[n] and DEFS[ALIAS[n]] then return ALIAS[n] end
	return DEFS[n] and n or nil
end
local function noms()
	local t = {}
	for n in pairs(DEFS) do t[#t + 1] = n end
	table.sort(t)
	return t
end

T.describe("conception : catalogue", function()
	T.it("classement : blocs, toits et leurs formes, bois, verres, lumières ; ni meuble, ni glace, ni terrain", function()
		local c = catalogue.construire(noms(), function(n) return DEFS[n] end,
			function(n) return catalogue.a_des_formes(n, existe) end, function(n) return n:find("lava") ~= nil end)
		T.eq(table.concat(c.toits, ","), "default:brick", "seule la brique a pente et dalle")
		T.eq(table.concat(c.blocs, ","), "default:brick,default:stone,default:wood")
		T.eq(table.concat(c.bois, ","), "default:tree")
		T.eq(table.concat(c.verres, ","), "default:glass")
		T.eq(table.concat(c.lumieres, ","), "default:meselamp", "une lampe qui ressemble à du verre reste une lumière")
	end)

	T.it("choix selon le brief : tous les mods y passent, à parts mesurées, et la graine fait varier", function()
		local index = { blocs = {}, toits = {}, bois = {}, verres = {}, lumieres = {} }
		for i = 1, 60 do
			table.insert(index.blocs, ("default:pierre%02d"):format(i))
			table.insert(index.blocs, ("darkage:roche%02d"):format(i))
			table.insert(index.blocs, ("bakedclay:terre%02d"):format(i))
		end
		table.insert(index.blocs, "technic:copper_plate")
		local c = catalogue.choisir(index, "une usine steampunk", 1)
		T.eq(#c.blocs, catalogue.QUOTAS.blocs)
		T.contains(table.concat(c.blocs, " "), "technic:copper_plate", "le brief l'évoque")
		local mods = {}
		for _, n in ipairs(c.blocs) do local m = n:match("^%w+"); mods[m] = (mods[m] or 0) + 1 end
		T.ok(mods.default <= 12 and mods.darkage >= 5 and mods.bakedclay >= 5, "aucun mod n'écrase les autres")
		T.eq(table.concat(catalogue.choisir(index, "une usine steampunk", 1).blocs), table.concat(c.blocs))
		T.ok(table.concat(catalogue.choisir(index, "une usine steampunk", 2).blocs) ~= table.concat(c.blocs))
	end)
end)

-- Catalogue des fixtures : tous les matériaux qu'elles citent, par rôle (le vrai catalogue : tools/plan.lua).
local FIXTURES = {}
for _, n in ipairs({ "01_tisserand", "02_boulangerie", "03_tour_de_guet", "04_chapelle", "05_auberge",
	"06_pavillon_the", "07_atelier", "08_maison_garde", "09_halle", "10_villa" }) do
	local f = assert(io.open(ROOT .. "/tests/conceptions/" .. n .. ".json"))
	FIXTURES[n] = json.decode(f:read("*a"))
	f:close()
end
local CAT = { blocs = {}, toits = {}, bois = {}, verres = {}, lumieres = {} }
do
	local vus = {}
	for _, p in pairs(FIXTURES) do
		for role, n in pairs(p.materiaux) do
			local classe = catalogue.ROLE_DE[role]
			if n:find("tree") then classe = "bois" end
			vus[classe] = vus[classe] or {}
			if not vus[classe][n] then vus[classe][n] = true; table.insert(CAT[classe], n) end
		end
	end
	for _, n in ipairs(CAT.toits) do if not vus.blocs or not vus.blocs[n] then table.insert(CAT.blocs, n) end end
	for _, l in pairs(CAT) do table.sort(l) end
end

local function valider(p) return D.valider_args(conception.defs(CAT), p) end

T.describe("conception : programme", function()
	T.it("les 10 conceptions de tests/conceptions/ sont valides contre le catalogue", function()
		for nom, p in pairs(FIXTURES) do
			local prog, err = valider(p)
			T.ok(prog ~= nil, nom .. " : " .. tostring(err))
		end
	end)

	T.it("programme hostile : lave, nœud hors catalogue, 7 volumes, côté de 40, toit inventé, ornement inconnu", function()
		local function avec(f)
			local p = json.decode(json.encode(FIXTURES["01_tisserand"]))
			f(p)
			return select(2, valider(p))
		end
		T.contains(avec(function(p) p.materiaux.mur = "default:lava_source" end), "une valeur parmi")
		T.contains(avec(function(p) p.materiaux.toit = "default:chest" end), "une valeur parmi")
		T.contains(avec(function(p) for i = 2, 7 do p.volumes[i] = p.volumes[1] end end), "6 au plus")
		T.contains(avec(function(p) p.volumes[1].largeur = 40 end), "hors bornes")
		T.contains(avec(function(p) p.volumes[1].toit.type = "soucoupe" end), "une valeur parmi")
		T.contains(avec(function(p) p.ornements[1].type = "catapulte" end), "une valeur parmi")
		T.contains(avec(function(p) p.ambiance = "baroque" end), "une valeur parmi")
		T.contains(avec(function(p) p.volumes = nil end), "argument manquant")
	end)
end)

T.describe("conception : compilateur", function()
	local PALETTE = setmetatable({}, { __index = function(_, role) return "x:" .. (role:gsub("@.*$", "")) end })
	local function compiler(nom)
		local prog = assert(valider(FIXTURES[nom]))
		return assert(conception.compiler(prog)), prog
	end

	T.it("déterministe ; emprise de 32 au plus ; une porte au moins (posée de dehors : facedir de la rue)", function()
		for nom in pairs(FIXTURES) do
			local a, b = compiler(nom), compiler(nom)
			T.eq(#a.noeuds, #b.noeuds, nom)
			for i = 1, #a.noeuds, 37 do T.eq(table.concat(a.noeuds[i], " "), table.concat(b.noeuds[i], " "), nom) end
			T.ok(a.largeur <= 32 and a.profondeur <= 32, nom)
			local portes = 0
			for _, n in ipairs(a.noeuds) do if n[4] == "porte" then portes = portes + 1 end end
			local ouvert = FIXTURES[nom].volumes[1].ouvert
			T.ok(portes >= 1 or ouvert, nom .. " : une porte (sauf un volume ouvert)")
		end
	end)

	T.it("principes : toit qui déborde d'un bloc, mur plat de 7 au plus, une lumière à chaque étage, rien qui flotte",
		function()
			for nom in pairs(FIXTURES) do
				local plan, prog = compiler(nom)
				local bati = {}
				for _, n in ipairs(plan.noeuds) do bati[n[1] .. "," .. n[2] .. "," .. n[3]] = PALETTE[n[4]] end
				local m = mesures.mesurer(plan, PALETTE, function(x, y, z)
					return bati[x .. "," .. y .. "," .. z] or (y < 0 and "default:dirt" or "air")
				end, function(n) return n == "air" and { buildable_to = true } or { walkable = true } end)
				local v = prog.volumes[1]
				if v.toit.type ~= "plat" then T.ok((m.debord or 0) >= 1, nom .. " : débord " .. tostring(m.debord)) end
				T.ok(m.mur_plat <= 7, nom .. " : mur plat " .. m.mur_plat)
				T.ok(m.lumieres >= v.etages, nom .. " : lumières " .. m.lumieres)
				T.eq(m.flottantes, 0, nom)
			end
		end)

	T.it("palette : matériaux du programme, formes tirées du toit et de la base, repli pour le reste", function()
		local p = conception.palette({ base = "default:brick", mur = "default:wood", toit = "default:brick" },
			{ porte = "doors:door_wood", lumiere_ext = "default:torch", toit_escalier = "R", toit_angle = "R",
				toit_dalle = "R", appui = "R", marche = "R", poutre = "default:tree" },
			existe)
		T.eq(p.mur2, "default:wood", "mur2 = mur s'il manque")
		T.eq(p.toit_escalier, "moreblocks:slope_brick")
		T.eq(p.toit_dalle, "moreblocks:slab_brick")
		T.eq(p.marche, "stairs:stair_brick")
		T.eq(p["toit@pente"], "moreblocks:slope_brick")
		T.eq(p.porte, "doors:door_wood")
	end)
end)
