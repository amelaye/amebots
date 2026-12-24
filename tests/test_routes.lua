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
	T.it("terrain plat : route plate ; souche et trou ignorés ; butte montée d'un bloc tous les quatre au plus", function()
		local sol = plat(40, 8)
		sol[10], sol[20] = 11, 5
		for _, y in ipairs(routes.niveaux(sol)) do T.eq(y, 8) end
		for i = 15, 40 do sol[i] = 12 end
		local L, dernier = routes.niveaux(sol), -9
		T.eq(L[1] .. "," .. L[40], "8,12")
		for s = 2, 40 do
			T.ok(math.abs(L[s] - L[s - 1]) <= 1)
			if L[s] ~= L[s - 1] then T.ok(s - dernier >= 4, "deux marches trop proches"); dernier = s end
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
		-- lampadaire de streets : poteau au bord du trottoir, coude tourné vers la rue, bras, lampe au-dessus de la rive
		T.eq(c["4,12,7"][4] .. "," .. c["4,13,7"][4] .. c["4,13,7"][5], "poteau,coude1")
		T.eq(c["3,13,7"][4] .. c["3,13,7"][5] .. "," .. c["2,13,7"][4] .. c["2,13,7"][5], "bras12,lampe1")
	end)

	T.it("montée : des dalles de plus en plus épaisses, marquées comme la chaussée ; descente : l'inverse", function()
		local L = plat(20, 8)
		for i = 10, 20 do L[i] = 9 end
		T.eq(table.concat(routes.dalles(L, function() return true end), " "),
			"0 0 1 2 4 8 12 14 15 0 0 0 0 0 0 0 0 0 0 0")
		local c = index(routes.compiler(L, "rue").noeuds)
		T.eq(c["1,8,9"][4] .. " " .. c["1,9,9"][4], "chaussee chaussee@quinze")
		T.eq(c["0,9,7"][4] .. " " .. c["2,9,7"][4] .. c["2,9,7"][5], "axe@trois_quarts rive@trois_quarts2")
		T.eq(c["3,9,5"][4] .. " " .. c["3,9,8"][4], "trottoir@dalle trottoir", "le trottoir monte avec elle")
		for i = 1, 20 do L[i] = i < 10 and 9 or 8 end
		T.eq(table.concat(routes.dalles(L, function() return true end), " "),
			"0 0 0 0 0 0 0 0 0 15 14 12 8 4 2 1 0 0 0 0")
	end)

	T.it("sur n'importe quel relief : jamais une pente, jamais une marche de plus d'un quart de bloc", function()
		local function hauteurs(L, croix) -- le dessus de la chaussée, pas à pas, en seizièmes
			local dessus, p = {}, routes.compiler(L, "rue", croix)
			for _, n in ipairs(p.noeuds) do
				T.ok(not n[4]:find("pente", 1, true) and not n[4]:find("angle", 1, true), n[4])
				if n[1] == 1 and n[2] <= L[n[3]] + 1 then
					local forme, e = n[4]:match("@(.+)$"), 16
					for k, nom in pairs(routes.DALLES) do if nom == forme then e = k end end
					dessus[n[3]] = math.max(dessus[n[3]] or 0, (n[2] - 1) * 16 + e)
				end
			end
			return dessus
		end
		local tracees, marches = 0, 0
		for graine = 1, 40 do
			local sol = {}
			for s = 1, 90 do
				sol[s] = math.floor(12 + 4 * math.sin(s / 13 + graine) + 2 * math.sin(s / 7 - graine * 2) + 0.5)
			end
			local croix = graine % 2 == 0 and { { s = 45, demi = 2 } } or {}
			local fixes = {}
			if croix[1] then for s = 45 - 8, 45 + 8 do fixes[s] = sol[45] end end
			local L = routes.niveaux(sol, fixes)
			if L then
				tracees = tracees + 1
				for s = 2, 90 do if L[s] ~= L[s - 1] then marches = marches + 1 end end
				local h = hauteurs(L, croix)
				for s = 2, 90 do
					T.ok(math.abs(h[s] - h[s - 1]) <= 4, ("graine %d, pas %d : %d seizièmes"):format(graine, s, h[s] - h[s - 1]))
				end
				if croix[1] then for s = 40, 50 do T.eq(h[s], L[45] * 16, "carrefour et passages piétons à plat") end end
			end
		end
		T.ok(tracees >= 15 and marches >= 100, ("%d routes tracées, %d changements de niveau"):format(tracees, marches))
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

	T.it("cul-de-sac : le bout est fermé d'un trottoir sur toute la largeur, sans marquage juste avant", function()
		local c = index(routes.compiler(plat(20, 8), "rue", nil, { fin = true }).noeuds)
		for x = -2, 2 do
			T.eq(c[x .. ",8,20"][4], "trottoir")
			T.eq(c[x .. ",9,20"][4], "trottoir@quart")
			T.eq(c[x .. ",8,17"][4], "chaussee")
		end
		T.eq(c["0,8,1"][4], "axe", "l'autre bout reste ouvert")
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

T.describe("routes : étapes", function()
	T.it("au-dessus d'un creux herbu : remblayé, sans erreur ; une lampe allumée est la même lampe", function()
		T.env({})
		local function n(nom, d) core.registered_nodes[nom], core.registered_items[nom] = d, d end
		n("default:dirt", { walkable = true, groups = { crumbly = 3 } })
		n("default:grass_1", { walkable = false, buildable_to = true, groups = { flora = 1 } })
		n("default:fern_1", { walkable = false, groups = { flora = 1 } }) -- une plante qui gêne la pose
		n("air", { walkable = false, buildable_to = true, groups = {} })
		local monde = { ["1,6,2"] = "default:fern_1", ["4,13,7"] = nil }
		core.get_node_or_nil = function(p)
			return { name = monde[p.x .. "," .. p.y .. "," .. p.z] or (p.y <= 5 and "default:dirt" or "air") }
		end
		local outil = dofile(T.Mock.ROOT .. "/outils/routes.lua").init(amebots.esprit.construction)
		amebots.garde.posable = function() return true end
		local r = { axe = "z", c = 0, u0 = 0, demi = 2, niveaux = plat(12, 8) }
		local plan, sol = routes.compiler(r.niveaux, "rue"), plat(12, 5)
		local function noeud(role)
			return role:find("lampe", 1, true) and "streets:light_horizontal_off" or "test:" .. role
		end
		local function poses(etapes)
			local t = {}
			for _, e in ipairs(etapes) do
				if e.op == "placer" then t[e.pos.x .. "," .. e.pos.y .. "," .. e.pos.z] = e.nom end
			end
			return t
		end
		local t = poses(T.ok(outil.etapes_de(r, plan, sol, {}, noeud)))
		T.eq(t["1,6,2"], "test:remblai", "sous la chaussée, jusqu'au sol")
		T.eq(t["1,7,2"], "test:remblai")
		T.eq(t["2,13,7"], "streets:light_horizontal_off")
		monde["2,13,7"] = "streets:light_horizontal_on" -- il fait nuit : elle est posée, et allumée
		n("streets:light_horizontal_on", { walkable = true, groups = { cracky = 1, streets_light = 1 } })
		T.eq(poses(outil.etapes_de(r, plan, sol, {}, noeud))["2,13,7"], nil, "on n'y revient pas")
	end)

	-- Relecture de sécurité du J10b : reprendre une rue creusait son propre remblai ; et la seconde rue d'un carrefour
	-- retirait l'asphalte de la première de part et d'autre.
	T.it("deux rues en remblai qui se croisent, puis reprises : ni trou dans la chaussée, ni remblai retiré", function()
		T.env({})
		local monde = {}
		local function n(nom, d) core.registered_nodes[nom], core.registered_items[nom] = d, d end
		n("default:dirt", { walkable = true, groups = { crumbly = 3 } })
		n("air", { walkable = false, buildable_to = true, groups = {} })
		local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
		core.get_node_or_nil = function(p)
			return { name = monde[cle(p)] or (p.y <= 5 and "default:dirt" or "air") }
		end
		local outil = dofile(T.Mock.ROOT .. "/outils/routes.lua").init(amebots.esprit.construction)
		amebots.garde.posable = function() return true end
		local function noeud(role)
			n("test:" .. role, { walkable = true, groups = { cracky = 1 } })
			return "test:" .. role
		end
		local type_ = { demi = 2, trottoir = 1, axe = "axe" }
		local rues = { { axe = "z", c = 10, u0 = 0, demi = 2, niveaux = plat(24, 8) },
			{ axe = "x", c = 12, u0 = -2, demi = 2, niveaux = plat(24, 8) } }
		local function paver(i)
			local r = rues[i]
			local plan = routes.compiler(r.niveaux, type_, { { s = 12, demi = 2 } })
			local etapes = T.ok(outil.etapes_de(r, plan, plat(24, 5), nil, noeud, monde)) -- tout ce qui est là est à lui
			local creuse = {}
			for _, e in ipairs(etapes) do
				if e.op == "creuser" then
					creuse[#creuse + 1], monde[cle(e.pos)] = cle(e.pos), nil
				end
			end
			for _, e in ipairs(etapes) do if e.op == "placer" then monde[cle(e.pos)] = e.nom end end
			return creuse, plan
		end
		local function pleins()
			for i, r in ipairs(rues) do
				for s = 1, 24 do for x = -3, 3 do for y = 6, 8 do
					local p = routes.monde(r, x, y, s)
					T.ok(monde[cle(p)], ("rue %d : rien en %s"):format(i, cle(p)))
				end end end
			end
		end
		paver(1)
		paver(2)
		pleins()
		for i = 1, 2 do
			for _, k in ipairs((paver(i))) do T.ok(tonumber(k:match(",(-?%d+),")) > 7, "remblai creusé en " .. k) end
		end
		pleins()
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
