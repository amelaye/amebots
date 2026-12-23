-- Installations d'Inge (jalon J9) : catalogue, familles de nœuds, tracé des fils, compilation, bilan d'énergie. Le vrai
-- technic, le vrai mesecons et le vrai digilines : tests/integration (partie 7).
local T = ...
T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
local I = dofile(T.Mock.ROOT .. "/installations.lua")
local C, R = I.machines, I.reseaux
local DOUZE, SIX = C.LIAISONS.fil_mesecons.voisins, C.LIAISONS.cable_lv.voisins

-- Un monde plat (sol en y = 8, donc machines en y = 9), avec ce qu'on y ajoute. Les bornes disent ce que le vrai moteur
-- dirait (corps/machines.lua) : portes logiques d'un côté à l'autre, contrôleur par ses quatre lettres.
local function monde(blocs)
	local m = { n = blocs or {}, lieu = { x = 0, y = 9, z = 0 }, orientation = "sud", place_machines = 12 }
	function m.lire(p) return m.n[p.x .. "," .. p.y .. "," .. p.z] or (p.y <= 8 and "default:dirt" or "air") end
	function m.vide(n) return n == "air" end
	function m.a_lui() return m.autrui == nil end
	function m.solide(n) return n == "default:dirt" or n == "default:brick" end
	function m.permis(p) return math.abs(p.x) <= 20 and math.abs(p.z) <= 20 end
	function m.noeud(role) return C.CATALOGUE[role].noeud end
	function m.touche(type, n)
		if C.liaison_de(n) == type then return true end
		local _, d = C.role(n)
		return d ~= nil and #(m.bornes(type, n, 0, C.role(n)) or {}) > 0
	end
	local DROITE = { [0] = { 1, 0, 0 }, { 0, 0, -1 }, { -1, 0, 0 }, { 0, 0, 1 } }
	function m.bornes(type, _, param2, role)
		local d = C.CATALOGUE[role]
		if type == "cable_lv" then
			if role == "poste_commutation" then return { { voisins = { { 0, -1, 0 } } } } end
			return (d.eu or d.reserve) and { { voisins = SIX } } or {}
		elseif type == "tube" then
			if d.contenant then return { { voisins = SIX } } end
			return d.injecte and { { sens = "sortie", voisins = { DROITE[param2] } } } or {}
		elseif type == "fil_digiline" then
			return (d.canal or d.programme) and { { voisins = DOUZE } } or {}
		end
		if d.programme then
			return { { nom = "a", voisins = { { -1, 0, 0 } } }, { nom = "b", voisins = { { 0, 0, 1 } } },
				{ nom = "c", voisins = { { 1, 0, 0 } } }, { nom = "d", voisins = { { 0, 0, -1 } } } }
		elseif d.porte then
			local s = DROITE[param2]
			return { { sens = "sortie", voisins = { s } }, { sens = "entree", voisins = { { -s[1], 0, -s[3] } } } }
		end
		local t = {}
		if d.sortie then t[1] = { sens = "sortie", voisins = DOUZE } end
		if d.entree then t[#t + 1] = { sens = "entree", voisins = DOUZE } end
		return t
	end
	return m
end

local function pose(r, id) for _, p in ipairs(r.poses) do if p.id == id then return p end end end

-- Tout ce qu'un signal parti de `depart` atteint, en suivant les fils prévus : le contrôle du tracé, à part du
-- compilateur.
local function atteint(r, m, type, depart, param2, role)
	local fils, vus, file = {}, {}, {}
	for _, f in ipairs(r.fils) do if f.type == type then fils[R.cle(f.pos)] = f.pos end end
	for _, b in ipairs(m.bornes(type, "", param2, role)) do
		if b.sens ~= "entree" then for _, v in ipairs(b.voisins) do file[#file + 1] = R.plus(depart, v) end end
	end
	local touche, i = {}, 1
	while file[i] do
		local k = R.cle(file[i])
		if fils[k] and not vus[k] then
			vus[k] = true
			for _, p in ipairs(r.poses) do
				for _, b in ipairs(m.bornes(type, "", p.param2, p.role)) do
					for _, v in ipairs(b.voisins) do
						if b.sens ~= "sortie" and R.cle(R.plus(p.pos, v)) == k then touche[p.id] = true end
					end
				end
			end
			for _, v in ipairs(C.LIAISONS[type].voisins) do file[#file + 1] = R.plus(file[i], v) end
		end
		i = i + 1
	end
	return touche
end

T.describe("catalogue des machines (logique pure)", function()
	T.it("un nœud allumé, relié ou à moitié chargé reste de sa famille ; un autre n'en est pas", function()
		T.ok(C.meme("mesecons:wire_10100000_on", "mesecons:wire_00000000_off"))
		T.ok(C.meme("mesecons_lamp:lamp_on", "mesecons_lamp:lamp_off"))
		T.ok(C.meme("mesecons_luacontroller:luacontroller0101", "mesecons_luacontroller:luacontroller0000"))
		T.ok(C.meme("mesecons_luacontroller:luacontroller_burnt", "mesecons_luacontroller:luacontroller0000"))
		T.ok(C.meme("technic:lv_battery_box5", "technic:lv_battery_box0"))
		T.ok(C.meme("technic:lv_grinder_active", "technic:lv_grinder"))
		T.ok(C.meme("pipeworks:tube_7", "pipeworks:tube_1"))
		T.ok(C.meme("digilines:wire_std_10100000", "digilines:wire_std_00000000"))
		T.ok(not C.meme("technic:lv_grinder", "technic:lv_generator"))
		T.ok(not C.meme("mesecons_gates:and_on", "mesecons_gates:or_off"))
		T.ok(not C.meme("pipeworks:tube_1", "pipeworks:mese_tube_1"))
		T.eq(C.role("technic:lv_generator_active"), "generateur")
		T.eq(C.liaison_de("mesecons:wire_00000000_off"), "fil_mesecons")
		T.eq(C.role("default:stone"), nil)
	end)

	T.it("rien qui change le monde tout seul, ni réacteur", function()
		for role, d in pairs(C.CATALOGUE) do
			for _, m in ipairs({ "reactor", "piston", "movestone", "deployer", "nodebreaker", "quarry", "forcefield",
				"lv_lamp", "corium", "commandblock" }) do
				T.ok(not d.noeud:find(m), role .. " : " .. d.noeud)
			end
		end
	end)
end)

T.describe("tracé des fils (logique pure)", function()
	T.it("le plus court chemin au sol, en contournant un mur ; rien si c'est fermé", function()
		local mur = {}
		for z = -3, 3 do mur["3," .. z] = true end
		local function chercher(borne)
			return R.chemin({ depuis = { { x = 1, y = 9, z = 0 } }, voisins = SIX,
				libre = function(p) return p.y == 9 and not mur[p.x .. "," .. p.z] and math.abs(p.z) <= borne end,
				sol = function() return true end, but = function(p) return p.x == 5 and p.z == 0 end })
		end
		T.eq(#chercher(10), 13)
		T.eq(chercher(3), nil)
	end)
	-- constaté le 2026-12-23 : ce calcul se fait dans un pas du serveur, un tracé impossible ne doit pas le figer
	T.it("une arrivée enfermée : abandon après un nombre borné de cases", function()
		local n = 0
		local r = R.chemin({ depuis = { { x = -10, y = 9, z = -10 } }, voisins = DOUZE, vers = { x = 10, y = 9, z = 10 },
			libre = function() n = n + 1; return true end, sol = function(p) return p.y == 9 end,
			but = function() return false end })
		T.eq(r, nil)
		T.ok(n < 20000, n .. " cases examinées")
	end)
	T.it("48 tronçons au plus", function()
		local r, raison = R.chemin({ depuis = { { x = 1, y = 9, z = 0 } }, voisins = SIX,
			libre = function(p) return p.y == 9 and p.z == 0 end, sol = function() return true end,
			but = function(p) return p.x == 60 end })
		T.eq(r, nil)
		T.contains(raison, "aucun passage")
	end)
end)

local ECLAIRAGE = { elements = { { id = "cellule", machine = "cellule_solaire", x = 0, z = 0 },
	{ id = "non", machine = "inverseur", x = 3, z = 0 }, { id = "l1", machine = "lampe", x = 7, z = 3 },
	{ id = "l2", machine = "lampe", x = 7, z = -3 } },
	liaisons = { { de = "cellule", a = "non", type = "fil_mesecons" }, { de = "non", a = "l1", type = "fil_mesecons" },
		{ de = "non", a = "l2", type = "fil_mesecons" } } }

T.describe("installations : compilation", function()
	T.it("éclairage du soir : la cellule n'atteint que l'inverseur, l'inverseur atteint les deux lampes", function()
		for _, o in ipairs({ "sud", "nord", "est", "ouest" }) do
			local m = monde()
			m.orientation = o
			local r, err = I.compiler(ECLAIRAGE, m)
			T.ok(r, tostring(err))
			local c, n = pose(r, "cellule"), pose(r, "non")
			T.eq(c.pos.y, 9)
			T.eq(c.param2, 1, "posée au sol")
			local t = atteint(r, m, "fil_mesecons", c.pos, c.param2, "cellule_solaire")
			T.ok(t.non and not t.l1 and not t.l2, o .. " : cellule -> inverseur seulement")
			t = atteint(r, m, "fil_mesecons", n.pos, n.param2, "inverseur")
			T.ok(t.l1 and t.l2 and not t.non, o .. " : inverseur -> les deux lampes")
			T.eq(r.lourdes, 0)
			T.eq(r.besoins["mesecons:wire_00000000_off"], #r.fils)
		end
	end)

	T.it("le même programme donne toujours les mêmes blocs", function()
		local function trace()
			local t = {}
			for _, f in ipairs(I.compiler(ECLAIRAGE, monde()).fils) do t[#t + 1] = R.cle(f.pos) end
			return table.concat(t, " ")
		end
		T.eq(trace(), trace())
	end)

	T.it("une lampe qui rallumerait la cellule solaire est refusée", function()
		local r, err = I.compiler({ elements = { { id = "c", machine = "cellule_solaire", x = 0, z = 0 },
			{ id = "l", machine = "lampe", x = 2, z = 0 } },
			liaisons = { { de = "c", a = "l", type = "fil_mesecons" } } }, monde())
		T.eq(r, nil)
		T.contains(err, "clignoterait")
	end)

	T.it("des portes logiques en boucle : refusées, elles s'emballeraient", function()
		local prog = { elements = { { id = "a", machine = "inverseur", x = 0, z = 0 },
			{ id = "b", machine = "porte_ou", x = 5, z = 0 }, { id = "l", machine = "lampe", x = 9, z = 0 } },
			liaisons = { { de = "a", a = "b", type = "fil_mesecons" }, { de = "b", a = "a", type = "fil_mesecons" },
				{ de = "b", a = "l", type = "fil_mesecons" } } }
		local r, err = I.compiler(prog, monde())
		T.eq(r, nil)
		T.contains(err, "en boucle")
	end)

	T.it("atelier LV : poste de commutation ajouté au-dessus d'un câble, bilan compté", function()
		local prog = { elements = { { id = "g1", machine = "generateur", x = 0, z = 0 },
			{ id = "g2", machine = "generateur", x = 0, z = 4 }, { id = "four", machine = "four_electrique", x = 5, z = 0 } },
			liaisons = { { de = "g1", a = "four", type = "cable_lv" }, { de = "g2", a = "four", type = "cable_lv" } } }
		local r, err = I.compiler(prog, monde())
		T.ok(r, tostring(err))
		T.eq(r.bilans[1].jour .. "/" .. r.bilans[1].demande, "400/300")
		local poste = r.poses[#r.poses]
		T.eq(poste.role, "poste_commutation", "posé en dernier")
		local dessous = false
		for _, f in ipairs(r.fils) do
			if f.pos.x == poste.pos.x and f.pos.z == poste.pos.z and f.pos.y == poste.pos.y - 1 then dessous = true end
		end
		T.ok(dessous, "sur un câble")
		T.eq(r.lourdes, 4, "le poste ajouté compte aussi")
	end)

	T.it("courant : trop peu, aucune source, machine oubliée, deux postes : refusé avec la raison", function()
		local function essai(elements, liaisons) return select(2, I.compiler({ elements = elements, liaisons = liaisons },
			monde())) end
		local g = { id = "g", machine = "generateur", x = 0, z = 0 }
		local f = { id = "f", machine = "four_electrique", x = 5, z = 0 }
		local gf = { { de = "g", a = "f", type = "cable_lv" } }
		T.contains(essai({ g, f }, gf), "200 EU produits, 300 demandés")
		T.contains(essai({ f, { id = "b", machine = "broyeur", x = 0, z = 0 } },
			{ { de = "f", a = "b", type = "cable_lv" } }),
			"rien ne produit")
		T.contains(essai({ g, f }, {}), "n'est relié à aucun courant")
		T.contains(essai({ g, { id = "p", machine = "poste_commutation", x = 4, z = 0 },
			{ id = "q", machine = "poste_commutation", x = 8, z = 0 } }, { { de = "g", a = "p", type = "cable_lv" },
				{ de = "p", a = "q", type = "cable_lv" } }), "un seul poste")
	end)

	T.it("tri : l'injecteur se colle au coffre où il prend, tourné vers l'autre ; un tube part de sa sortie", function()
		local m = monde()
		local r, err = I.compiler({ elements = { { id = "c1", machine = "coffre", x = 0, z = 0 },
			{ id = "c2", machine = "coffre", x = 6, z = 0 }, { id = "inj", machine = "injecteur", x = -9, z = -9 },
			{ id = "i", machine = "interrupteur", x = 0, z = -4 } },
			liaisons = { { de = "c1", a = "inj", type = "tube" }, { de = "inj", a = "c2", type = "tube" },
				{ de = "i", a = "inj", type = "fil_mesecons" } } }, m)
		T.ok(r, tostring(err))
		local c1, inj = pose(r, "c1"), pose(r, "inj")
		T.eq(inj.pos.x - c1.pos.x, 1)
		T.eq(inj.param2, 0, "sa droite regarde vers +x")
		T.ok(atteint(r, m, "tube", inj.pos, 0, "injecteur").c2)
		T.ok(atteint(r, m, "fil_mesecons", pose(r, "i").pos, 0, "interrupteur").inj)
	end)

	T.it("contrôleur : deux bornes, deux réseaux qui ne se touchent pas ; sans programme, refusé", function()
		local prog = { elements = { { id = "ctrl", machine = "controleur", x = 0, z = 0 },
			{ id = "b", machine = "interrupteur", x = 0, z = 6 }, { id = "l", machine = "lampe", x = -6, z = 0 } },
			liaisons = { { de = "ctrl", a = "l", type = "fil_mesecons", borne = "a" },
				{ de = "b", a = "ctrl", type = "fil_mesecons", borne_a = "b" } } }
		T.contains(select(2, I.compiler(prog, monde())), "n'a pas de programme")
		prog.programmes = { { element = "ctrl", modele = "bascule" } }
		local m = monde()
		local r, err = I.compiler(prog, m)
		T.ok(r, tostring(err))
		local t = atteint(r, m, "fil_mesecons", pose(r, "b").pos, 0, "interrupteur")
		T.ok(t.ctrl and not t.l)
	end)

	T.it("un fil ne touche jamais un circuit déjà là qui n'est pas le sien", function()
		local blocs = {}
		for z = -8, 8 do blocs["3,9," .. z] = "mesecons:wire_01010000_off" end
		local m = monde(blocs)
		local r = I.compiler({ elements = { { id = "i", machine = "interrupteur", x = 0, z = 0 },
			{ id = "l", machine = "lampe", x = 8, z = 0 } }, liaisons = { { de = "i", a = "l", type = "fil_mesecons" } } }, m)
		if r then
			for _, f in ipairs(r.fils) do
				for _, v in ipairs(DOUZE) do
					T.not_contains(m.lire(R.plus(f.pos, v)), "mesecons:wire", "contact en " .. R.cle(f.pos))
				end
			end
		end
	end)

	T.it("relier deux machines déjà posées : seulement des fils, qui se raccordent à ceux qui existent", function()
		local blocs = { ["0,9,0"] = "mesecons_switch:mesecon_switch_off", ["1,9,0"] = "mesecons:wire_10100000_off",
			["2,9,0"] = "mesecons:wire_00100000_off", ["9,9,0"] = "mesecons_lamp:lamp_off" }
		local r, err = I.compiler({ elements = {
			{ id = "de", existant = { x = 0, y = 9, z = 0 }, noeud = "mesecons_switch:mesecon_switch_off", param2 = 0 },
			{ id = "a", existant = { x = 9, y = 9, z = 0 }, noeud = "mesecons_lamp:lamp_off", param2 = 1 } },
			liaisons = { { de = "de", a = "a", type = "fil_mesecons" } } }, monde(blocs))
		T.ok(r, tostring(err))
		T.eq(#r.poses, 0)
		T.eq(#r.fils, 6, "de x = 3 à x = 8")
	end)

	T.it("hors de la zone, trop de machines, trop loin, hors catalogue : refusé", function()
		local function essai(x, place, n)
			local m = monde()
			m.place_machines = place
			local t = {}
			for i = 1, n or 1 do t[i] = { id = "g" .. i, machine = "four_alliage_charbon", x = x, z = 3 * i } end
			return I.compiler({ elements = t, liaisons = {} }, m)
		end
		T.ok(essai(0, 12))
		T.contains(select(2, essai(40, 12)), "trop loin")
		T.contains(select(2, essai(0, 1, 3)), "trop de machines")
		local m = monde()
		m.lieu = { x = 19, y = 9, z = 0 }
		T.contains(select(2, I.compiler({ elements = { { id = "g", machine = "generateur", x = 14, z = 0 } } }, m)),
			"pas de place libre")
		T.contains(select(2, I.compiler({ elements = { { id = "r", machine = "reacteur", x = 0, z = 0 } } }, monde())),
			"pas de « reacteur »")
	end)
end)
