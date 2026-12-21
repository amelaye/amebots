-- Compilateur de formes (plans/formes.lua, construire_formes, jalon J6) : logique pure, sans moteur.
local T = ...
local ROOT = T.ROOT or "."
local formes = dofile(ROOT .. "/plans/formes.lua")
local palettes = dofile(ROOT .. "/palettes.lua")
local orienter = dofile(ROOT .. "/plans/orienter.lua")

local function v(x, y, z) return { x = x, y = y, z = z } end

-- Nœuds du plan par position, en coordonnées d'AVANT le recalage (ancre ajoutée).
local function cases(plan)
	local t = {}
	for _, n in ipairs(plan.noeuds) do t[(n[1] - plan.ancre.x) .. "," .. n[2] .. "," .. (n[3] - plan.ancre.z)] = n end
	return t
end

-- Une petite maison libre : boîte creuse 7 × 5, fenêtres au sud, toit à deux pans, une arche au nord.
local MAISON = {
	{ forme = "boite", de = v(-3, 0, -2), a = v(3, 4, 2), materiau = "mur", creuse = true, sol = true, plafond = true },
	{ forme = "fenetres", mur = "sud", pas = 2, hauteur = 2, materiau = "verre" },
	{ forme = "toit", de = v(-3, 5, -2), a = v(3, 5, 2), type = "deux_pans", debord = 1, materiau = "mur2" },
	{ forme = "arche", de = v(-1, 1, 2), a = v(1, 3, 2), materiau = "accent" },
}

T.describe("formes", function()
	T.it("boîte creuse avec sol et plafond ; le lieu est l'ancre, le plan recalé en (0, 0)", function()
		local p = formes.compiler({ MAISON[1] })
		local c = cases(p)
		T.eq(p.largeur, 7)
		T.eq(p.profondeur, 5)
		T.eq(p.ancre.x, 3)
		T.eq(p.ancre.z, 2)
		T.eq(c["0,2,0"], nil, "creuse")
		T.eq(c["0,0,0"][4], "mur", "sol")
		T.eq(c["0,4,0"][4], "mur", "plafond")
		T.eq(c["-3,2,0"][4], "mur", "paroi")
		T.eq(p.fondations, "dessous")
	end)

	T.it("fenêtres sur la face sud de la dernière boîte : symétriques, hors des coins, vitres dans le plan", function()
		local p = formes.compiler({ MAISON[1], MAISON[2] })
		local c = cases(p)
		local xs = {}
		for x = -3, 3 do if c[x .. ",2,-2"][4] == "verre" then xs[#xs + 1] = x end end
		T.eq(table.concat(xs, ","), "-2,0,2")
		T.eq(c["0,3,-2"][4], "verre", "deux rangs")
		T.eq(c["0,4,-2"][4], "mur", "sous le plafond")
		local e = formes.compiler({ MAISON[1], { forme = "fenetres", mur = "est", pas = 2, materiau = "verre" } })
		T.eq(cases(e)["3,2,0"][5], 1, "vitre de côté dans le plan du mur")
		T.eq(select(2, formes.compiler({ MAISON[2] })), "fenetres : aucune boîte avant elles")
	end)

	T.it("toit à deux pans : faîtage le long du plus long côté, pans qui montent vers lui, pignons, débord", function()
		local c = cases(formes.compiler(MAISON))
		T.eq(c["0,5,-3"][4], "toit_escalier", "débord au sud")
		T.eq(c["0,5,-3"][5], 0, "pan sud : monte vers +Z")
		T.eq(c["0,5,3"][5], 2, "pan nord : monte vers −Z")
		T.eq(c["-4,5,-3"][4], "toit_escalier", "débord au bout")
		T.eq(c["0,8,0"][4], "toit_dalle", "faîtage")
		T.eq(c["-3,6,0"][4], "mur2", "pignon")
	end)

	T.it("arche : piliers, linteau, passage percé dans le mur ; « vide » creuse les formes précédentes", function()
		local c = cases(formes.compiler(MAISON))
		T.eq(c["-1,1,2"][4], "accent")
		T.eq(c["0,3,2"][4], "accent", "linteau")
		T.eq(c["0,1,2"], nil, "passage percé dans le mur nord")
		local p = formes.compiler({ MAISON[1], { forme = "bloc", de = v(0, 1, 2), a = v(0, 2, 2), materiau = "vide" } })
		T.eq(cases(p)["0,1,2"], nil, "vide : une porte percée")
	end)

	T.it("escalier, cylindre creux, colonnes, motif de sol", function()
		local e = cases(formes.compiler({ { forme = "escalier", de = v(0, 0, 0), a = v(3, 3, 0), materiau = "base" } }))
		T.eq(e["0,0,0"][4], "marche")
		T.eq(e["3,3,0"][4], "marche")
		T.eq(e["3,3,0"][5], 1, "monte vers +X")
		T.eq(e["3,1,0"][4], "base", "soutenu")
		local r = formes.compiler({ { forme = "cylindre", centre = v(0, 0, 0), rayon = 3, hauteur = 2, materiau = "mur",
			creux = true } })
		T.eq(cases(r)["0,0,0"], nil, "creux")
		T.eq(cases(r)["3,1,0"][4], "mur")
		local k = cases(formes.compiler({ { forme = "colonnes", de = v(0, 0, 0), a = v(6, 3, 0), pas = 3,
			materiau = "poutre" } }))
		T.ok(k["0,3,0"] and k["3,0,0"] and k["6,2,0"] and not k["1,0,0"], "une colonne tous les 3")
		local m = cases(formes.compiler({ { forme = "motif_sol", de = v(0, -1, 0), a = v(2, -1, 2), motif = "bordure",
			materiau = "base", materiau2 = "sol" } }))
		T.eq(m["0,-1,0"][4], "base")
		T.eq(m["1,-1,1"][4], "sol")
	end)

	T.it("bornes : forme hors des ±32, trop de formes, trop de blocs, rien à construire", function()
		T.contains(select(2, formes.compiler({ { forme = "bloc", de = v(0, 0, 0), a = v(40, 0, 0), materiau = "mur" } })),
			"hors des bornes")
		local trop = {}
		for i = 1, 31 do trop[i] = { forme = "bloc", de = v(0, 0, 0), a = v(0, 0, 0), materiau = "mur" } end
		T.contains(select(2, formes.compiler(trop)), "trop de formes")
		T.contains(select(2, formes.compiler({ { forme = "bloc", de = v(-20, 0, -20), a = v(20, 10, 20),
			materiau = "mur" } })), "trop de blocs")
		T.eq(select(2, formes.compiler({ { forme = "bloc", de = v(0, 0, 0), a = v(0, 0, 0), materiau = "vide" } })),
			"rien à construire")
	end)

	T.it("exemples de tests/formes/ : chacun se compile", function()
		local json = require("tests.json")
		for _, nom in ipairs({ "maison_libre", "pavillon" }) do
			local f = assert(io.open(ROOT .. "/tests/formes/" .. nom .. ".json"))
			local p, err = formes.compiler(json.decode(f:read("*a")))
			f:close()
			T.ok(p ~= nil, nom .. " : " .. tostring(err))
		end
	end)

	T.it("chaque style : tous les rôles produits sont dans la palette, le plan se compile et s'oriente", function()
		local tout = {}
		for _, style in pairs(palettes.STYLES) do
			for _, liste in pairs(style) do for _, n in ipairs(liste) do tout[n] = true end end
		end
		for _, style in ipairs(palettes.noms()) do
			local pal = palettes.resoudre(style, function(n) return tout[n] end)
			local p = formes.compiler(MAISON)
			T.ok(orienter.compiler(p, pal, v(0, 0, 0), "ouest") ~= nil, style)
		end
	end)
end)

T.describe("formes : inspection", function()
	local mesures = dofile(ROOT .. "/plans/mesures.lua")
	T.it("maison libre : murs de la dernière boîte, toit qui déborde d'un bloc, abords, rien qui flotte", function()
		local json = require("tests.json")
		local f = assert(io.open(ROOT .. "/tests/formes/maison_libre.json"))
		local p = formes.compiler(json.decode(f:read("*a")))
		f:close()
		local palette = palettes.resoudre("colombages", function() return true end)
		local bati = {}
		for _, n in ipairs(p.noeuds) do bati[n[1] .. "," .. n[2] .. "," .. n[3]] = palette[n[4]] end
		local m = mesures.mesurer(p, palette, function(x, y, z)
			return bati[x .. "," .. y .. "," .. z] or (y < 0 and "default:dirt" or "air")
		end, function(n) return n == "air" and { buildable_to = true } or { walkable = true } end)
		T.eq(m.debord, 1, "débord mesuré depuis les murs, pas depuis l'emprise")
		T.eq(m.flottantes, 0)
		T.ok(m.abords.chemin > 0 and m.abords.plante > 0, "chemin et plantes")
		T.eq(m.lumieres_ext, 2)
	end)
end)
