-- Coupes de moreblocks (plans/coupes.lua) : orientations du moteur, sculpteur, palettes qui taillent, étais.
local T = ...
local ROOT = T.ROOT or "."
local coupes = dofile(ROOT .. "/plans/coupes.lua")
local commun = dofile(ROOT .. "/plans/commun.lua")
local toits = dofile(ROOT .. "/plans/toits.lua")

T.describe("coupes : orientations", function()
	T.it("les 24 sens tournent comme dans le moteur (table facedir_to_dir de builtin/common/item_s.lua, 5.15.1)",
		function()
		local DIRS = { "0,0,1", "1,0,0", "0,0,-1", "-1,0,0", "0,-1,0", "0,1,0" }
		local CARTE = { [0] = 1, 2, 3, 4, 5, 2, 6, 4, 6, 2, 5, 4, 1, 5, 3, 6, 1, 6, 3, 5, 1, 4, 3, 2 }
		for p2 = 0, 23 do
			local x, y, z = coupes.tourner(0, 0, 1, p2)
			T.eq((("%d,%d,%d"):format(x, y, z)), DIRS[CARTE[p2]], "sens " .. p2)
		end
	end)

	T.it("pivoter un bâtiment d'un quart de tour, quatre fois : on revient au départ ; debout comme renversé", function()
		for p2 = 0, 23 do
			local q = p2
			for _ = 1, 4 do q = coupes.pivoter(q, 1) end
			T.eq(q, p2)
		end
		T.eq(coupes.pivoter(0, 3), 3)
		T.ok(coupes.pivoter(20, 1) >= 20, "une dalle haute reste haute")
	end)
end)

T.describe("coupes : sculpteur", function()
	local function poser_toit(g, t)
		g.toit = t
		local c = commun.cases()
		toits.couvrir(c, { g })
		return c
	end
	local function case(c, x, y, z) return c.t[x .. "," .. y .. "," .. z] end

	T.it("toit en croupe : demi-pentes au bord, pentes ensuite, arêtiers aux angles, chacun tourné vers le faîte",
		function()
		local c = poser_toit({ x0 = 0, z0 = 0, x1 = 10, z1 = 6, L = 11, P = 7, haut = 4 }, { type = "croupe", debord = 1 })
		T.eq(case(c, 5, 5, -1)[4], "toit@pente_demi")
		T.eq(case(c, 5, 5, -1)[5], 0, "au sud : monte vers le nord")
		T.eq(case(c, 5, 5, 7)[5], 2, "au nord : monte vers le sud")
		T.eq(case(c, -1, 5, -1)[4], "toit@angle_demi")
		T.eq(case(c, 5, 6, 1)[4], "toit@pente")
		T.eq(case(c, 1, 6, 1)[4], "toit@angle")
	end)

	T.it("deux toits qui se rencontrent : une noue, sans qu'on la demande", function()
		local a = { x0 = 0, z0 = 0, x1 = 16, z1 = 6, L = 17, P = 7, haut = 4, toit = { type = "deux_pans", sens = "x",
			debord = 1 } }
		local b = { x0 = 5, z0 = -8, x1 = 11, z1 = -1, L = 7, P = 8, haut = 4,
			toit = { type = "deux_pans", sens = "z", debord = 1 } }
		local c, noues = commun.cases(), 0
		toits.couvrir(c, { a, b })
		for _, v in pairs(c.t) do if v[4]:find("@noue", 1, true) then noues = noues + 1 end end
		T.ok(noues >= 4, "noues : " .. noues)
	end)

	T.it("chaque type de toit × portée : quelque chose est posé, rien sous les murs", function()
		for _, ty in ipairs(toits.TYPES) do
			if ty ~= "plat" then
				for _, l in ipairs({ 5, 9, 17, 27 }) do
					local c = poser_toit({ x0 = 0, z0 = 0, x1 = l - 1, z1 = 8, L = l, P = 9, haut = 4 }, { type = ty })
					local n = 0
					for _, v in pairs(c.t) do n = n + 1; T.ok(v[2] > 4, ty) end
					T.ok(n > l, ty .. " " .. l .. " : " .. n)
				end
			end
		end
	end)
end)

T.describe("coupes : vrais nœuds", function()
	local REG = {}
	for _, n in ipairs({ "default:brick", "moreblocks:slope_brick", "moreblocks:slope_brick_inner",
		"moreblocks:slab_brick",
			"bakedclay:red", "bakedclay:slope_baked_clay_red", "stairs:stair_wood", "stairs:stair_inner_wood",
			"stairs:slab_wood", "default:wood", "default:dirt" }) do REG[n] = true end
	local function existe(n) return REG[n] and n or nil end
	local function scie(n) if n == "bakedclay:red" then return "bakedclay", "baked_clay_red" end end

	T.it("formes de moreblocks, d'un autre mod par la scie circulaire, ou les escaliers du jeu", function()
		T.eq(coupes.noeud("default:brick", "noue", existe, scie), "moreblocks:slope_brick_inner")
		T.eq(coupes.noeud("bakedclay:red", "pente", existe, scie), "bakedclay:slope_baked_clay_red")
		T.eq(coupes.noeud("default:wood", "noue", existe, scie), "stairs:stair_inner_wood")
		T.eq(coupes.noeud("default:wood", "pente_demi", existe, scie), "stairs:slab_wood", "à défaut, une dalle")
		T.eq(coupes.noeud("default:dirt", "pente", existe, scie), true, "rien : le bloc entier")
		T.eq(coupes.noeud("default:dirt", "angle_coupe", existe, scie), false, "une pièce trop fine : rien")
	end)

	T.it("palette : « rôle@forme » donne le nœud taillé ; rôle inconnu : nil", function()
		local p = coupes.palette({ toit = "default:brick", sol = "default:dirt" }, existe, scie)
		T.eq(p["toit@pente"], "moreblocks:slope_brick")
		T.eq(p["sol@pente"], "default:dirt")
		T.eq(p["sol@angle_coupe"], false)
		T.eq(p["mur@pente"], nil)
	end)
end)
