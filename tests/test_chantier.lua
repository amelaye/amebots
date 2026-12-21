-- Terrain et mesures d'un chantier (jalon J6 : etudier_terrain, terrasser, inspecter_chantier) : logique pure, sans
-- moteur. Monde fictif : sol plat en y = 8 (herbe sur terre), avec ce que chaque test y ajoute.
local T = ...
local ROOT = T.ROOT or "."
local terrain = dofile(ROOT .. "/plans/terrain.lua")
local mesures = dofile(ROOT .. "/plans/mesures.lua")
local palettes = dofile(ROOT .. "/palettes.lua")
local maison = dofile(ROOT .. "/plans/maison.lua")

local DEFS = {
	air = { walkable = false, buildable_to = true, groups = {} },
	["default:dirt"] = { walkable = true, groups = { crumbly = 3 } },
	["default:dirt_with_grass"] = { walkable = true, groups = { crumbly = 3 } },
	["default:tree"] = { walkable = true, groups = { tree = 1 } },
	["default:leaves"] = { walkable = false, groups = { leaves = 1 } },
	["default:water_source"] = { walkable = false, liquidtype = "source", groups = { water = 3 } },
	["default:cobble"] = { walkable = true, is_ground_content = false, groups = { cracky = 3 } },
	["default:snow"] = { walkable = true, buildable_to = true, groups = { snowy = 1, falling_node = 1 } },
}
local function def(nom) return DEFS[nom] end

-- Monde : ajouts[ "x,y,z" ] = nom (ou false = air) ; ailleurs, herbe en y = 8, terre dessous, air dessus.
local function monde(ajouts, absent)
	return function(x, y, z)
		if absent and absent(x, y, z) then return nil end
		local a = ajouts[x .. "," .. y .. "," .. z]
		if a ~= nil then return a or "air" end
		if y == 8 then return "default:dirt_with_grass" end
		return y < 8 and "default:dirt" or "air"
	end
end

T.describe("terrain (étude, terrassement)", function()
	local R = { x0 = 0, z0 = 0, x1 = 3, z1 = 3 }

	T.it("rectangle centré sur le lieu ; terrain naturel ou non", function()
		local r = terrain.rectangle(10, 20, 9, 5)
		T.eq(r.x0, 6)
		T.eq(r.x1, 14)
		T.eq(r.z0, 18)
		T.eq(r.z1, 22)
		T.ok(terrain.naturel(DEFS["default:dirt"]) and terrain.naturel(DEFS["default:leaves"]))
		T.ok(not terrain.naturel(DEFS["default:cobble"]), "un bloc façonné n'est pas du terrain")
	end)

	T.it("étude : pente, sol dominant, arbre, eau", function()
		local lire = monde({ ["0,9,0"] = "default:dirt", ["0,10,0"] = "default:dirt_with_grass",
			["2,9,2"] = "default:tree", ["2,10,2"] = "default:tree", ["3,9,3"] = "default:water_source" })
		local e = terrain.etudier(lire, def, R, 8)
		T.eq(e.colonnes, 16)
		T.eq(e.manquantes, 0)
		T.eq(e.min, 8)
		T.eq(e.max, 10)
		T.eq(e.pente, 2)
		T.eq(e.sol, "default:dirt_with_grass")
		T.eq(e.arbres, 1, "un tronc posé sur le sol")
		T.eq(e.eau, 1)
	end)

	T.it("terrassement : la bosse creusée de haut en bas, le trou remblayé de bas en haut, l'arbre abattu", function()
		local lire = monde({ ["0,9,0"] = "default:dirt", ["0,10,0"] = "default:dirt_with_grass",
			["1,8,0"] = false, ["2,9,2"] = "default:tree", ["2,10,2"] = "default:tree", ["2,11,2"] = "default:leaves" })
		local etapes, stats = terrain.terrasser(lire, def, R, 8, "default:dirt")
		T.eq(stats.creuses, 5, "deux de la bosse, trois de l'arbre")
		T.eq(stats.remblais, 1)
		T.eq(#etapes, 6)
		T.eq(etapes[1].op, "creuser")
		T.eq(etapes[1].pos.y, 11, "d'abord le plus haut")
		for i = 2, 5 do T.ok(etapes[i].pos.y <= etapes[i - 1].pos.y, "de haut en bas") end
		T.eq(etapes[6].op, "placer")
		T.eq(etapes[6].nom, "default:dirt")
		T.eq(etapes[6].pos.x .. "," .. etapes[6].pos.y .. "," .. etapes[6].pos.z, "1,8,0")
		local rien = terrain.terrasser(monde({}), def, R, 8, "default:dirt")
		T.eq(#rien, 0, "déjà plat")
		local bas, s2 = terrain.terrasser(monde({}), def, R, 7, "default:dirt")
		T.eq(s2.creuses, 16, "niveau −1 : la couche d'herbe")
		T.eq(#bas, 16)
	end)

	T.it("neige sur la cime d'un sapin : pas le sol ; creusée par le terrassement", function()
		local lire = monde({ ["1,9,1"] = "default:tree", ["1,10,1"] = "default:leaves", ["1,11,1"] = "default:snow" })
		T.eq(terrain.surface(lire, def, 1, 1, 20, 0), 8)
		T.eq(terrain.etudier(lire, def, R, 8).pente, 0)
		local _, stats = terrain.terrasser(lire, def, R, 8, "default:dirt")
		T.eq(stats.creuses, 3, "tronc, feuilles et neige")
	end)

	T.it("un toit n'est pas un sol : ni remblai dessus, ni « constructible »", function()
		-- une dalle de pavés posée en y = 12 au-dessus de la colonne (1, 1) : le vide dessous n'est pas à combler
		local lire = monde({ ["1,12,1"] = "default:cobble" })
		local e, raison, ou = terrain.terrasser(lire, def, R, 13, "default:dirt")
		T.eq(e, nil)
		T.eq(raison, "pas du terrain")
		T.eq(ou.y, 12)
		T.eq(terrain.etudier(lire, def, R, 10).bati, 1)
	end)

	T.it("refus d'avance : bloc façonné, liquide, carte absente", function()
		local e, raison, ou = terrain.terrasser(monde({ ["1,9,1"] = "default:cobble" }), def, R, 8, "default:dirt")
		T.eq(e, nil)
		T.eq(raison, "pas du terrain")
		T.eq(ou.nom, "default:cobble")
		T.eq(select(2, terrain.terrasser(monde({ ["3,9,3"] = "default:water_source" }), def, R, 8, "default:dirt")),
			"liquide")
		T.eq(select(2, terrain.terrasser(monde({}, function(x) return x == 2 end), def, R, 8, "default:dirt")), "carte")
	end)
end)

T.describe("mesures d'un chantier", function()
	local tout = {}
	for _, style in pairs(palettes.STYLES) do
		for _, liste in pairs(style) do for _, n in ipairs(liste) do tout[n] = true end end
	end
	local palette = palettes.resoudre("medieval", function(n) return tout[n] == true end)
	local plan = maison.generer({ largeur = 7, profondeur = 5, etages = 1 }, "medieval")
	local function def_bloc(nom)
		if nom == "air" then return DEFS.air end
		return { walkable = true, groups = {} }
	end
	-- Le monde tel que construit : le plan, sur des fondations (y = −1 praticable), sauf ce que `trous` enlève.
	local function bati(trous, sans_fondations)
		local cases = {}
		for _, n in ipairs(plan.noeuds) do cases[n[1] .. "," .. n[2] .. "," .. n[3]] = n[4] end
		return function(x, y, z)
			local role = cases[x .. "," .. y .. "," .. z]
			if role and not (trous and trous[role]) then return palette[role] end
			if y == -1 then return sans_fondations and "air" or "default:cobble" end
			return "air"
		end
	end

	T.it("maison médiévale complète : tout en place, murs rythmés, toit débordant, éclairée, abords", function()
		local m = mesures.mesurer(plan, palette, bati(), def_bloc)
		T.eq(m.faits, m.total)
		T.eq(m.manquants + m.autres, 0)
		T.ok(m.mur_plat <= mesures.MUR_PLAT_MAX, "plus long mur plat : " .. m.mur_plat)
		T.eq(m.debord, 1)
		T.eq(m.flottantes, 0)
		T.eq(m.lumieres, 1)
		T.eq(m.lumieres_ext, 2)
		T.eq(m.faces.avant.fenetres, 2, "deux fenêtres de part et d'autre de la porte")
		T.ok(m.faces.avant.rythme and m.faces.gauche.rythme)
		T.ok(m.materiaux >= 3 and m.materiaux <= mesures.MATERIAUX_MAX, "matériaux : " .. m.materiaux)
		local texte = table.concat(m.phrases, " ; ")
		T.contains(texte, m.total .. "/" .. m.total .. " blocs en place")
		T.contains(texte, "toit débordant de 1 bloc")
		T.ok(not texte:find("plat sur", 1, true) and not texte:find("flotte", 1, true), texte)
	end)

	T.it("ce qui manque, ce qui flotte", function()
		local faitage = 0
		for _, n in ipairs(plan.noeuds) do if n[4] == "toit_dalle" then faitage = faitage + 1 end end
		local m = mesures.mesurer(plan, palette, bati({ toit_dalle = true }, true), def_bloc)
		T.eq(m.manquants, faitage)
		T.eq(m.flottantes, 2 * (plan.largeur + plan.profondeur) - 4)
		local texte = table.concat(m.phrases, " ; ")
		T.contains(texte, faitage .. " manquent")
		T.contains(texte, "flotte sur 20 colonne(s)")
	end)

	T.it("ouvrages sans murs (kiosque, fontaine, jardin) : aucune façade dite « sans fenêtre »", function()
		for _, nom in ipairs({ "kiosque", "fontaine", "jardin" }) do
			local p = dofile(ROOT .. "/plans/" .. nom .. ".lua").generer({ largeur = 9, profondeur = 9 }, "medieval")
			local cases = {}
			for _, n in ipairs(p.noeuds) do cases[n[1] .. "," .. n[2] .. "," .. n[3]] = palette[n[4]] end
			local m = mesures.mesurer(p, palette, function(x, y, z)
				return cases[x .. "," .. y .. "," .. z] or (y < 0 and "default:dirt" or "air")
			end, def_bloc)
			T.eq(m.faits, m.total, nom)
			local texte = table.concat(m.phrases, " ; ")
			T.ok(not texte:find("sans fenêtre", 1, true), nom .. " : " .. texte)
		end
	end)

	T.it("mur plat trop long et façade aveugle signalés ; familles des matériaux", function()
		local p = { largeur = 11, profondeur = 5, hauteur = 3, noeuds = {} }
		for x = 0, 10 do p.noeuds[#p.noeuds + 1] = { x, 1, 0, "mur", 0 } end
		local m = mesures.mesurer(p, { mur = "default:cobble" }, function(x, y, z)
			return (y == 1 and z == 0) and "default:cobble" or (y == -1 and "default:dirt" or "air")
		end, def_bloc)
		T.eq(m.mur_plat, 11)
		T.eq(m.face_plate, "avant")
		local texte = table.concat(m.phrases, " ; ")
		T.contains(texte, "mur avant plat sur 11 blocs")
		T.contains(texte, "façade avant sans fenêtre")
		T.eq(mesures.famille("stairs:slab_stone_block"), "stone_block")
		T.eq(mesures.famille("stairs:stair_inner_wood"), "wood")
		T.eq(mesures.famille("default:cobble"), "cobble")
		T.eq(mesures.famille("moreblocks:slope_straw_outer"), "straw")
		T.eq(mesures.famille("moreblocks:slab_stone_block_quarter"), "stone_block")
		T.eq(mesures.famille("moreblocks:stair_junglewood_inner"), "junglewood")
		T.eq(mesures.famille("moreblocks:slope_pine_wood_outer_cut_half_raised"), "pine_wood")
		T.ok(mesures.forme("moreblocks:slope_brick") and not mesures.forme("default:brick"))
	end)
end)
