-- Routes, carrefours et aéroport (demandes de l'administratrice, 2026-12-24) : profil, marquages, câblage des feux,
-- étapes de l'aéroport à la taille des avions d'APercy. Logique pure.
local T = ...
local ROOT = T.ROOT or "."
local routes = dofile(ROOT .. "/plans/routes.lua")
local aeroport = dofile(ROOT .. "/plans/aeroport.lua")

local function plat(n, y) local t = {} for i = 1, n do t[i] = y end return t end
local function index(noeuds)
	local t = {}
	for _, n in ipairs(noeuds) do t[n[1] .. "," .. n[2] .. "," .. n[3]] = n end
	return t
end

T.describe("routes : profil", function()
	T.it("terrain plat : route plate ; souche et trou ignorés ; butte montée d'un bloc tous les trois au plus", function()
		local sol = plat(40, 8)
		sol[10], sol[20] = 11, 5
		for _, y in ipairs(routes.niveaux(sol)) do T.eq(y, 8) end
		for i = 15, 40 do sol[i] = 12 end
		local L, dernier = routes.niveaux(sol), -9
		T.eq(L[1] .. "," .. L[40], "8,12")
		for s = 2, 40 do
			T.ok(math.abs(L[s] - L[s - 1]) <= 1)
			if L[s] ~= L[s - 1] then T.ok(s - dernier >= 3, "deux marches trop proches"); dernier = s end
		end
	end)

	T.it("un carrefour impose sa hauteur ; trop de relief : refus", function()
		local L = routes.niveaux(plat(40, 8), { [18] = 9, [19] = 9, [20] = 9 })
		T.eq(L[19] .. "," .. L[1], "9,8")
		local falaise = plat(40, 8)
		for i = 20, 40 do falaise[i] = 30 end
		T.eq(routes.niveaux(falaise), nil)
	end)
end)

T.describe("routes : chaussée et carrefour", function()
	T.it("rue plate : axe au milieu, rives dehors, trottoirs, lampadaire ; tout est dégagé au-dessus", function()
		local p = routes.compiler(plat(20, 8), "rue")
		local c = index(p.noeuds)
		T.eq(c["0,8,5"][4], "axe")
		T.eq(c["-2,8,5"][4] .. c["-2,8,5"][5] .. c["2,8,5"][5], "rive02", "la ligne de rive est du côté du trottoir")
		T.eq(c["3,8,5"][4] .. "," .. c["3,9,5"][4], "trottoir,trottoir@quart")
		T.ok(c["-4,13,7"] and c["-4,13,7"][4] == "lampe@dalle" or c["4,13,7"] and c["4,13,7"][4] == "lampe@dalle")
	end)

	T.it("montée : une demi-pente basse puis une haute, tournées vers le haut ; descente : l'inverse", function()
		local L = plat(20, 8)
		for i = 10, 20 do L[i] = 9 end
		local c = index(routes.compiler(L, "rue").noeuds)
		T.eq(c["1,9,8"][4] .. c["1,9,8"][5], "chaussee@pente_demi0")
		T.eq(c["1,9,9"][4] .. c["1,9,9"][5], "chaussee@pente_haute0")
		for i = 1, 20 do L[i] = i < 10 and 9 or 8 end
		c = index(routes.compiler(L, "rue").noeuds)
		T.eq(c["1,9,10"][4] .. c["1,9,10"][5], "chaussee@pente_haute2")
		T.eq(c["1,9,11"][4] .. c["1,9,11"][5], "chaussee@pente_demi2")
	end)

	T.it("carrefour : chaussée nue, passages piétons ; les quatre feux et le contrôleur reliés par les boîtiers",
		function()
		local p = routes.compiler(plat(30, 8), "rue", { { s = 15, demi = 2 } })
		local c = index(p.noeuds)
		T.eq(c["0,8,15"][4], "chaussee")
		T.eq(c["0,8,10"][4] .. c["0,8,20"][4], "bandebande")
		T.eq(c["3,8,15"], nil, "pas de trottoir en travers de l'autre route")
		local eq = routes.carrefour(15, 8, 2, 2)
		-- le réseau digilines : boîtiers voisins ; poteaux l'un sur l'autre ; un boîtier parle deux cases plus haut
		local genre = {}
		for _, n in ipairs(eq.noeuds) do genre[n[1] .. "," .. n[2] .. "," .. n[3]] = n[4] end
		local atteints
		local depart = eq.controleur
		local function voisins(q, g)
			local d = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
			if g == "poteau" then d[5], d[6], d[7] = { 0, 1, 0 }, { 0, -1, 0 }, { 0, -2, 0 } end
			if g == "gaine" then d[5] = { 0, 2, 0 } end
			local t = {}
			for _, v in ipairs(d) do t[#t + 1] = { q[1] + v[1], q[2] + v[2], q[3] + v[3] } end
			return t
		end
		atteints = {}
		local pile = { { depart[1], depart[2], depart[3] } }
		while #pile > 0 do
			local q = table.remove(pile)
			for _, v in ipairs(voisins(q, genre[table.concat(q, ",")])) do
				local k = table.concat(v, ",")
				if genre[k] and not atteints[k] then atteints[k] = true; pile[#pile + 1] = v end
			end
		end
		local canaux = {}
		for _, f in ipairs(eq.feux) do
			local relie = false
			for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
				relie = relie or atteints[(f[1] + d[1]) .. "," .. f[2] .. "," .. (f[3] + d[2])] == true
			end
			T.ok(relie, "feu " .. f[5])
			canaux[#canaux + 1] = f[5]
		end
		table.sort(canaux)
		T.eq(table.concat(canaux), "abcd")
	end)

	T.it("repère -> monde et retour, dans les deux axes ; à droite de qui avance", function()
		for _, axe in ipairs({ "x", "z" }) do
			local r = { axe = axe, c = 5, u0 = -20 }
			local p = routes.monde(r, 3, 8, 7)
			local x, s = routes.local_(r, p)
			T.eq(x .. "," .. s, "3,7")
		end
		T.eq(routes.monde({ axe = "x", c = 5, u0 = 0 }, 2, 0, 1).z, 3, "vers l'est, la droite est au sud")
	end)
end)

T.describe("aéroport", function()
	T.it("les deux tailles : toutes les étapes se compilent, dans l'emprise, sans qu'un bloc en chasse un autre",
		function()
		for taille, t in pairs(aeroport.TAILLES) do
			local pris = {}
			for _, e in ipairs(t.etapes) do
				local plan, ou = aeroport.compiler(e, taille, "moderne")
				T.ok(plan ~= nil and aeroport.NOMS[e] ~= nil, taille .. " " .. e .. " : " .. tostring(ou))
				for _, n in ipairs(plan.noeuds) do
					local x, z = n[1] - plan.ancre.x + ou.x, n[3] - plan.ancre.z + ou.z
					local k = x .. "," .. n[2] .. "," .. z
					T.eq(pris[k], nil, taille .. " " .. e .. " en " .. k)
					pris[k] = e
					T.ok(x >= -1 and x <= t.long and z >= -1 and z <= t.large, taille .. " " .. e .. " hors de l'emprise : " .. k)
				end
			end
		end
	end)

	T.it("les avions d'APercy entrent : PA-28 (12 d'envergure) et JU-52 (27, 6 de haut)", function()
		for etape, demande in pairs({ hangar_1 = { 12, 4 }, hangar_5 = { 12, 4 }, grand_hangar_1 = { 27, 7 } }) do
			local plan = aeroport.compiler(etape, "international", "moderne")
			local pris, mieux = index(plan.noeuds), 0
			for z = 0, plan.profondeur do
				local libre = 0
				for x = 0, plan.largeur do
					local n = pris[x .. ",-1," .. z]
					local ouvert = n ~= nil and n[4] == "base" -- le seuil : la rangée du mur de façade
					for y = 0, demande[2] - 1 do ouvert = ouvert and not pris[x .. "," .. y .. "," .. z] end
					libre = ouvert and libre + 1 or 0
					mieux = math.max(mieux, libre)
				end
			end
			T.ok(mieux > demande[1], ("%s : ouverture de %d blocs"):format(etape, mieux))
		end
	end)

	T.it("terrain : la place la plus plate d'abord ; ni eau, ni falaise ; la grande taille demande plus de place",
		function()
		local function h(x, z)
			if x < 0 then return nil end -- un lac à l'ouest
			return z < 100 and 10 + math.floor(z / 10) or 12
		end
		local s = aeroport.sites(h, { x0 = -200, z0 = 0, x1 = 300, z1 = 400 }, 16, "international")
		T.ok(#s >= 1 and s[1].terre == 0 and s[1].x0 >= 0 and s[1].z0 >= 100, "plate et au sec")
		T.eq(#aeroport.sites(h, { x0 = 0, z0 = 0, x1 = 200, z1 = 200 }, 16, "international"), 0)
		T.ok(#aeroport.sites(h, { x0 = 0, z0 = 0, x1 = 200, z1 = 200 }, 16, "aerodrome") > 0)
	end)
end)
