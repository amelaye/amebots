-- Équipements de la ville posés par Treuil (docs/OUTILS.md §10.2) : la liste, les cases (plans/equipements.lua, logique
-- pure), l'outil equiper_ville et sa zone, qui ne permet que les cases du plan. Les vrais mods : tests/integration,
-- partie 16.
local T = ...
local ROOT = T.Mock.ROOT
local villes = dofile(ROOT .. "/plans/ville.lua")
local E = dofile(ROOT .. "/plans/equipements.lua")
local modeles = dofile(ROOT .. "/modeles/luacontroller.lua")
local json = require("tests.json")
local ARCHI, TREUIL, INGE = "AmeBot-Builder1", "AmeBot-Inge2", "AmeBot-Inge1"
local Y = 10

local function programme(trace)
	return { nom = "Bourg-Essai", caractere = "x", trace = trace or "grille", quartiers = {
		{ nom = "Le Carreau", parcelles = { { fonction = "maison", nombre = 4 }, { fonction = "marche", taille = "moyenne" },
			{ fonction = "entrepot", taille = "moyenne" }, { fonction = "station_telesiege" } } } },
		place = { taille = "moyenne", centre = "fontaine" } }
end
local plats = {}
local function plan(trace)
	trace = trace or "grille"
	plats[trace] = plats[trace] or json.encode(T.ok(villes.compiler(programme(trace), { cote = 128,
		sol = function() return Y end, eau = function() return false end })))
	local v = villes.poser(json.decode(plats[trace]), -64, -64)
	for _, r in ipairs(v.rues) do r.croix, r.bouts = r.croix or {}, r.bouts or {} end
	v.id, v.feux = 1, true
	return v
end
local function trouver(v, f) for _, p in ipairs(v.parcelles) do if p.fonction == f then return p end end end

local DEFS = {
	terre = { walkable = true, groups = { crumbly = 3 } }, asphalte = { walkable = true, is_ground_content = false },
	bati = { walkable = true, is_ground_content = false }, air = { walkable = false, buildable_to = true },
	quart = { walkable = true, is_ground_content = false, drawtype = "nodebox",
		node_box = { type = "fixed", fixed = { -0.5, -0.5, -0.5, 0.5, -0.25, 0.5 } } },
	poteau = { walkable = true, is_ground_content = false, drawtype = "nodebox",
		node_box = { type = "fixed", fixed = { -0.1, -0.5, -0.1, 0.1, 0.5, 0.1 } } },
	porte = { walkable = true, is_ground_content = false, drawtype = "mesh" }, tube = { walkable = true, tube = {} },
}
local terrain = dofile(ROOT .. "/plans/terrain.lua")
-- Une ville pavée sur du plat ; poses : { ["x,y,z"] = nom } par-dessus.
local function monde(v, poses)
	poses = poses or {}
	local vus = {}
	local function lire(x, y, z)
		local p = poses[x .. "," .. y .. "," .. z]
		if p then return p end
		if y > Y + 1 then return "air" elseif y < Y then return "terre" end
		local k = x .. "," .. z
		if not vus[k] then
			vus[k] = "terre"
			for _, r in ipairs(v.rues) do
				local e = villes.rect_rue(r)
				if x >= e.x0 and x <= e.x1 and z >= e.z0 and z <= e.z1 then
					local loin = math.abs((r.axe == "x" and z or x) - r.c)
					vus[k] = vus[k] ~= "asphalte" and loin > villes.RUES[r.type].demi and "trottoir" or "asphalte"
				end
			end
			local p2 = trouver(v, "place")
			if x >= p2.x0 and x <= p2.x1 and z >= p2.z0 and z <= p2.z1 then vus[k] = "asphalte" end
		end
		if y == Y then return vus[k] == "terre" and "terre" or "asphalte" end
		return vus[k] == "trottoir" and "quart" or "air"
	end
	return { lire = lire, def = function(n) return DEFS[n] end, naturel = terrain.naturel,
		touche_tube = function(n) return n == "tube" end }
end
local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
local function droite(p2) return ({ [0] = { 1, 0, 0 }, { 0, 0, -1 }, { -1, 0, 0 }, { 0, 0, 1 } })[p2] end

T.describe("équipements : ce que la ville attend (logique pure)", function()
	T.it("tableau, feux des vrais croisements, courant, tubes, portes ; une ville d'avant : pas de feux", function()
		local v = plan()
		local n, l = {}, E.liste(v)
		for i, e in ipairs(l) do T.eq(e.id, i); n[e.type] = (n[e.type] or 0) + 1 end
		T.eq(n.tableau, 1)
		T.eq(n.tubes, 1)
		T.eq(n.courant, 1)
		T.eq(n.feux, #villes.grands_carrefours(v.rues))
		T.ok(n.feux >= 1, "une grille a de vrais croisements")
		T.ok(n.portes >= 3)
		v.feux = nil
		for _, e in ipairs(E.liste(v)) do T.ok(e.type ~= "feux") end
	end)

	T.it("les deux rues d'un carrefour plantent les mêmes poteaux, sur leurs trottoirs ; les T n'en ont pas", function()
		for _, trace in ipairs({ "grille", "place_centrale", "rue_principale" }) do
			local v = plan(trace)
			local R = villes.catalogue and dofile(ROOT .. "/plans/routes.lua")
			local compte = {}
			for i, r in ipairs(v.rues) do
				local e = villes.rect_rue(r)
				for _, n in ipairs(villes.poteaux(v.rues, i)) do
					local p = R.monde(r, n[1], n[2], n[3])
					compte[cle(p) .. n[4]] = (compte[cle(p) .. n[4]] or 0) + 1
					T.ok(p.x >= e.x0 and p.x <= e.x1 and p.z >= e.z0 and p.z <= e.z1, trace .. " : dans la rue")
					if n[4] == "poteau" then
						for _, a in ipairs(v.rues) do
							T.ok(math.abs((a.axe == "x" and p.z or p.x) - a.c) > villes.RUES[a.type].demi
								or p[a.axe] < a.u0 + 1 or p[a.axe] > a.u0 + a.n, trace .. " : jamais sur une chaussée")
						end
					end
				end
			end
			for k, n in pairs(compte) do T.ok(n % 2 == 0, trace .. " : posé pareil par les deux rues, " .. k) end
			for _, g in ipairs(villes.grands_carrefours(v.rues)) do
				local r = v.rues[g.rue]
				local eq = R.carrefour(g.s, g.y, villes.RUES[r.type].demi, g.demi)
				for _, f in ipairs(eq.feux) do
					local p, dans = R.monde(r, f[1], f[2], f[3]), false
					for _, a in ipairs({ r, v.rues[g.avec] }) do
						local e = villes.rect_rue(a)
						dans = dans or p.x >= e.x0 and p.x <= e.x1 and p.z >= e.z0 and p.z <= e.z1
					end
					T.ok(dans, trace .. " : un feu ne pend pas chez quelqu'un")
				end
			end
		end
	end)
end)

T.describe("équipements : les cases (logique pure)", function()
	T.it("tableau : le contrôleur touche l'écran et l'horloge, l'écran regarde la rue, on passe au milieu", function()
		local v = plan()
		local p = trouver(v, "place")
		local t = T.ok(E.tableau(v, p, monde(v), "bati"))
		local function touche(a, b)
			local dx, dy, dz = math.abs(a.x - b.x), math.abs(a.y - b.y), math.abs(a.z - b.z)
			return dx + dz == 1 and dy <= 1 -- les douze voisins de digilines
		end
		T.ok(touche(t.programme, t.ecran) and touche(t.programme, t.horloge))
		T.ok(not touche(t.ecran, t.horloge), "chacun ne parle qu'au contrôleur")
		local bords = 0
		for _, x in ipairs(t.poses) do
			T.ok(x.pos.x >= p.x0 and x.pos.x <= p.x1 and x.pos.z >= p.z0 and x.pos.z <= p.z1, "sur la place")
			if x.pos.x == math.floor((p.x0 + p.x1) / 2) and x.pos.z == p.z0 + 1 then bords = bords + 1 end
		end
		T.eq(bords, 0, "là où l'on arrive, rien ne gêne")
		local plein = monde(v)
		plein.lire = function(_, y) return y > Y and "bati" or "asphalte" end
		T.eq(E.tableau(v, p, plein, "bati"), nil)
	end)

	T.it("portes : une plaque devant, une derrière, le dedans d'abord ; pas à l'étage, rien devant un mur", function()
		local v = plan()
		local poses = { ["0,11,0"] = "porte", ["0,12,0"] = "porte", ["0,15,0"] = "porte" }
		local m = monde({ rues = {}, parcelles = { { fonction = "place", x0 = 900, x1 = 900, z0 = 900, z1 = 900 } } }, poses)
		local t = T.ok(E.portes({ { x = 0, y = 15, z = 0 }, { x = 0, y = 11, z = 0 } }, "sud", m))
		T.eq(#t.poses, 2)
		T.eq(cle(t.poses[1].pos), "0,11,1", "le dedans (façade au sud)")
		T.eq(cle(t.poses[2].pos), "0,11,-1")
		T.eq(cle(t.poses[1].poste), "0,11,-2", "posée du dehors")
		poses["0,11,1"], poses["1,11,0"], poses["-1,11,0"] = "bati", "bati", "bati"
		T.eq(E.portes({ { x = 0, y = 11, z = 0 } }, "sud", m), nil)
		T.ok(v)
	end)

	T.it("portes : sur la dernière marche d'un perron aussi (les maisons d'Archi en ont une), pas dans le vide", function()
		local poses = { ["0,12,0"] = "porte", ["0,13,0"] = "porte", ["0,11,1"] = "bati", ["1,12,0"] = "bati",
			["-1,12,0"] = "bati" }
		local m = monde({ rues = {}, parcelles = { { fonction = "place", x0 = 900, x1 = 900, z0 = 900, z1 = 900 } } }, poses)
		T.eq(E.portes({ { x = 0, y = 12, z = 0 } }, "sud", m), nil, "rien devant le seuil")
		DEFS["moreblocks:stair_cobble"] = { walkable = true, drawtype = "mesh" }
		poses["0,11,-1"] = "moreblocks:stair_cobble"
		T.eq(#T.ok(E.portes({ { x = 0, y = 12, z = 0 } }, "sud", m)).poses, 2)
	end)

	T.it("un trottoir de streets n'est pas du terrain, même si son mod l'oublie", function()
		T.eq(terrain.naturel({ name = "streets:sidewalk", groups = { cracky = 3 } }), false)
		T.ok(terrain.naturel({ name = "default:dirt", groups = { crumbly = 3 } }))
		-- un terrassement qui en rencontre un s'arrête et le dit, au lieu de le creuser
		local defs = { ["streets:sidewalk"] = { name = "streets:sidewalk", walkable = true, groups = { cracky = 3 } },
			["default:dirt"] = { name = "default:dirt", walkable = true, groups = { crumbly = 3 } },
			air = { name = "air", walkable = false, buildable_to = true, groups = {} } }
		local function lire(x, y) return y > 10 and "air" or x == 2 and y == 10 and "streets:sidewalk" or "default:dirt" end
		local r = { x0 = 0, z0 = 0, x1 = 1, z1 = 1 }
		local function def(n) return defs[n] end
		T.ok(terrain.terrasser(lire, def, r, 9, "default:dirt"))
		r.x1 = 2
		local t, non, ou = terrain.terrasser(lire, def, r, 9, "default:dirt")
		T.ok(t == nil and non == "pas du terrain" and ou.nom == "streets:sidewalk")
	end)

	T.it("courant : chaque machine dans la zone du moteur, même s'il est tout au bord, sans se gêner", function()
		local z = { p1 = { x = 167, y = 4, z = -99 }, p2 = { x = 177, y = 18, z = -85 } }
		local m = { pos = { x = 177, y = 9, z = -92 }, noeud = "m", param2 = 0 }
		local prog, vus = T.ok(E.courant(m, 4, 2, z)), {}
		T.eq(#prog.elements, 8, "moteur, panneaux, batteries, poste")
		for i = 2, #prog.elements do
			local e = prog.elements[i]
			local x, zz = m.pos.x + e.x, m.pos.z + e.z
			T.ok(x > z.p1.x and x < z.p2.x and zz > z.p1.z and zz < z.p2.z, e.id)
			T.eq(vus[e.x .. "," .. e.z], nil)
			vus[e.x .. "," .. e.z] = true
		end
		T.eq(E.courant(m, 4, 2, { p1 = { x = 174, z = -94 }, p2 = { x = 178, z = -90 } }), nil, "pas la place")
	end)

	T.it("tubes : d'un seul tenant, sous les rues, jamais dans un ouvrage, à portée de la rue", function()
		for _, trace in ipairs({ "grille", "place_centrale", "rue_principale" }) do
			local v = plan(trace)
			local de, a, m = trouver(v, "entrepot"), trouver(v, "marche"), monde(v)
			local t0 = os.clock()
			local t = T.ok(E.tubes(v, de, a, m, droite))
			T.ok(os.clock() - t0 < 1.5, ("%s : tracé en %.2f s"):format(trace, os.clock() - t0))
			local tubes, avant = {}, nil
			for i = t.tubes, 1, -1 do -- posés du bout vers le départ
				local p = t.poses[i].pos
				if avant then
					T.eq(math.abs(p.x - avant.x) + math.abs(p.y - avant.y) + math.abs(p.z - avant.z), 1, trace .. " : sans trou")
				end
				avant, tubes[#tubes + 1] = p, p
				T.ok(#tubes == 1 or m.lire(p.x, p.y, p.z) == "terre", trace .. " : dans la terre")
			end
			local marche, entrepot, inj, inter = t.poses[t.tubes + 1], t.poses[t.tubes + 2], t.poses[t.tubes + 3],
				t.poses[t.tubes + 4]
			T.eq(cle(avant), cle({ x = marche.pos.x, y = marche.pos.y - 1, z = marche.pos.z }), "sous le coffre du marché")
			local d = droite(inj.param2)
			T.eq(cle({ x = inj.pos.x - d[1], y = inj.pos.y, z = inj.pos.z - d[3] }), cle(entrepot.pos), "il prend au coffre")
			T.eq(cle({ x = inj.pos.x + d[1], y = inj.pos.y, z = inj.pos.z + d[3] }), cle(tubes[1]), "il pousse au tube")
			T.eq(cle({ x = tubes[1].x, y = tubes[1].y + 1, z = tubes[1].z }), cle(inter.pos))
			for i, p in ipairs(tubes) do
				for _, c in ipairs({ entrepot.pos, marche.pos }) do
					local pres = math.abs(p.x - c.x) + math.abs(p.y - c.y) + math.abs(p.z - c.z) == 1
					T.ok(not pres or c == marche.pos and i == #tubes, trace .. " : aucun raccourci par un coffre")
				end
			end
			for _, x in ipairs(t.poses) do
				local q = x.poste
				T.ok(q and (q.x - x.pos.x) ^ 2 + (q.z - x.pos.z) ^ 2 + (q.y + 1.5 - 0.5 - x.pos.y) ^ 2 < 4.5 ^ 2, "à portée")
			end
		end
	end)

	T.it("tubes : pas d'herbe devant l'entrepôt, ou une ville sans passage : un refus clair", function()
		local v = plan()
		local de, a, m = trouver(v, "entrepot"), trouver(v, "marche"), monde(v)
		local lire = m.lire
		m.lire = function(x, y, z)
			if x >= de.x0 and x <= de.x1 and z >= de.z0 and z <= de.z1 and y == Y then return "bati" end
			return lire(x, y, z)
		end
		T.contains(select(2, E.tubes(v, de, a, m, droite)), "devant l'entrepôt")
		m.lire = function(x, y, z) return y < Y and "bati" or lire(x, y, z) end
		T.contains(select(2, E.tubes(v, de, a, m, droite)), "aucun passage")
	end)

	T.it("le nom de la ville ne sort jamais de sa chaîne dans le programme ; le modèle ne peut pas le choisir", function()
		local code = modeles.programme("accueil_ville", { titre = 'X" .. os.exit() -- \n]]', canal = "a b",
			canal_ecran = "e" })
		T.contains(code, '"X os exit --"')
		T.ok(loadstring(code), "il se compile")
		for _, n in ipairs(modeles.noms()) do T.ok(n ~= "accueil_ville") end
	end)
end)

T.describe("equiper_ville : l'outil et sa zone", function()
	local function banc()
		local env = T.env({ settings = { amebots_territoire = "-300,-300,300,300" } })
		core.get_node_or_nil = function(p) return { name = p.y <= Y and "default:dirt" or "air", param2 = 0 } end
		core.get_node = core.get_node_or_nil
		core.registered_nodes["default:dirt"] = { walkable = true, groups = { crumbly = 3 } }
		core.registered_nodes.air = { walkable = false, buildable_to = true, groups = {} }
		core.load_area = function() end
		core.is_protected = function() return false end
		core.get_meta = function() return { get_string = function() return "" end } end
		amebots.esprit.declencher = function() end
		amebots.etat.actif = function() return true end
		amebots.machines.noeud = function(r) return amebots.machines.catalogue.CATALOGUE[r].noeud end
		core.registered_nodes["pipeworks:tube_1"] = { walkable = true }
		local v = T.ok(amebots.ville.fonder(ARCHI, plan(), {}))
		return v, env
	end
	local function outil(bot, args, fini)
		return amebots.esprit.equipements.defs.equiper_ville.executer(bot, args, fini or function() end)
	end
	local function finir(v) for _, p in ipairs(v.parcelles) do p.etat, p.bot = "finie", ARCHI end v.etat = "finie" end

	T.it("rien avant que les bâtiments soient finis ; ensuite Treuil seul y est invité, même la ville finie", function()
		local v = banc()
		T.eq(amebots.ville.A_EQUIPER(TREUIL), nil)
		T.contains(outil(TREUIL, { equipement = 1 }).resume, "d'abord finir la parcelle")
		finir(v)
		T.contains(amebots.ville.invitation(TREUIL), "equiper_ville(1)")
		T.contains(amebots.ville.etat(TREUIL), "à équiper par toi")
		T.eq(amebots.ville.invitation(INGE), nil)
		T.eq(amebots.ville.etat(INGE), nil)
		T.contains(outil(TREUIL, {}).resume, "À poser : 1, le tableau de la place")
		T.contains(outil(TREUIL, { equipement = 99 }).resume, "pas d'équipement")
	end)

	T.it("la ville suspendue ou abandonnée n'est plus à équiper", function()
		local v = banc()
		finir(v)
		v.etat = "suspendue"
		T.eq(amebots.ville.A_EQUIPER(TREUIL), nil)
		T.contains(outil(TREUIL, { equipement = 1 }).resume, "suspendu")
		v.etat = "abandonnee"
		T.contains(outil(TREUIL, { equipement = 1 }).resume, "pas de ville")
	end)

	T.it("il lui faut le matériel ; la zone ne permet que les cases du plan, et se referme", function()
		local v = banc()
		finir(v)
		local P = amebots.esprit.equipements.PLAN
		local vrai = P.tableau
		P.tableau = function() return { etapes = { { op = "placer", pos = { x = 0, y = 11, z = 0 }, nom = "default:dirt" } },
			cases = { { x = 0, y = 11, z = 0 }, { x = 4, y = 11, z = 4 } }, besoins = { ["default:dirt"] = 1 }, coffres = {},
			dit = "essai" } end
		T.contains(outil(TREUIL, { equipement = 1 }).resume, "il te manque 1")
		amebots.actions.inventaire.get(TREUIL):add_item("main", ItemStack("default:dirt 2"))
		local dit
		T.ok(outil(TREUIL, { equipement = 1 }, function(ok, quoi) dit = { ok, quoi } end).ok)
		local z = amebots.zones
		T.eq(z.zone_de_travail(TREUIL, { x = 4, y = 11, z = 4 }).type, "equipement")
		T.eq(z.zone_de_travail(TREUIL, { x = 2, y = 11, z = 2 }), nil, "entre deux cases du plan : rien")
		T.eq(z.zone_de_travail(ARCHI, { x = 4, y = 11, z = 4 }), nil)
		T.contains(core.get_translated_string("fr", select(2, amebots.garde.verifier(TREUIL, "creuser",
			{ x = 2, y = 10, z = 2 }))), "hors de tes zones")
		core.registered_nodes["default:brick"] = { walkable = true, is_ground_content = false, groups = { cracky = 3 } }
		core.get_node_or_nil = function() return { name = "default:brick", param2 = 0 } end
		core.get_node = core.get_node_or_nil
		T.contains(core.get_translated_string("fr", select(2, amebots.garde.verifier(TREUIL, "creuser",
			{ x = 4, y = 11, z = 4 }))), "pas du terrain naturel")
		amebots.taches.annuler(TREUIL, "essai")
		T.eq(dit[1], false)
		T.eq(z.zone_de_travail(TREUIL, { x = 4, y = 11, z = 4 }), nil, "refermée")
		T.eq(v.equipements[1].etat, "a_faire", "une pause n'est pas un échec")
		P.tableau = function() return nil, "pas la place", true end
		outil(TREUIL, { equipement = 1 })
		T.eq(v.equipements[1].etat, "sans")
		P.tableau = vrai
	end)

	T.it("une zone restée ouverte après un arrêt du serveur se referme", function()
		local v = banc()
		finir(v)
		local z = amebots.zones.ouvrir(amebots.fiches.par_nom[TREUIL], "equipement", { x = 0, y = 11, z = 0 },
			{ x = 1, y = 11, z = 1 }, {}, TREUIL)
		amebots.ville.menage()
		T.eq(amebots.zones.zones()[tostring(z.id)], nil)
	end)
end)
