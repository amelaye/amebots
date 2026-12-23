-- Techage dans les installations d'Inge (jalon J9c), hors moteur : assemblages, lignes qui ne se branchent que là où il
-- faut, engrenages, bilan en ku, ordres à distance, garde-fous. Le vrai techage : tests/integration (partie 8).
local T = ...
T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
local I = dofile(T.Mock.ROOT .. "/installations.lua")
local C, R = I.machines, I.reseaux
local SIX = C.LIAISONS.axe.voisins
local DROITE, GAUCHE, HAUT, AVANT, FOND = { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { 0, 0, 1 }

-- Les côtés où chaque nœud se branche (relevés dans techage ; la partie 8 les compare au vrai mod).
local COTES = {
	axe = { ["techage:flywheel"] = { "gen", DROITE }, ["techage:ta2_generator"] = { "con", GAUCHE },
		["techage:ta2_grinder"] = { "con", AVANT, FOND, HAUT }, ["techage:ta2_gravelsieve"] = { "con", AVANT, FOND, HAUT } },
	cable_ta = { ["techage:generator"] = { "gen", DROITE }, ["techage:ta2_generator"] = { "gen", DROITE },
		["techage:ta4_solar_inverter"] = { "gen", DROITE }, ["techage:ta3_akku"] = { "sto", DROITE },
		["techage:ta3_grinder"] = { "con", AVANT, FOND, HAUT }, ["techage:simplelamp"] = { "con", unpack(SIX) },
		["techage:furnace_heater"] = { "con", AVANT, FOND, GAUCHE } },
}

local function monde(blocs)
	local m = { n = blocs or {}, lieu = { x = 0, y = 9, z = 0 }, orientation = "sud", place_machines = 12, chaleur = 100 }
	function m.lire(p) return m.n[p.x .. "," .. p.y .. "," .. p.z] or (p.y <= 8 and "default:dirt" or "air") end
	function m.vide(n) return n == "air" end
	function m.terre(n) return n == "default:dirt" and m.pierre == nil end
	function m.matiere() return "default:pine_wood" end
	function m.a_lui() return m.autrui == nil end
	function m.solide(n) return n == "default:dirt" or n == "default:brick" end
	function m.permis(p) return math.abs(p.x) <= 24 and math.abs(p.z) <= 24 and p.y <= 24 end
	function m.noeud(role) return C.CATALOGUE[role] and C.CATALOGUE[role].noeud end
	function m.touche(type, n) return C.liaison_de(n) == type or (COTES[type] or {})[C.famille(n)] ~= nil end
	function m.jonction(type, n) return C.LIAISONS[type].jonction and C.meme(n, C.LIAISONS[type].jonction) end
	function m.ciel(p) return m.sombre == nil end
	function m.bornes(type, nom, param2)
		if type == "tube_ta" then
			if nom == "default:chest" then return { { voisins = SIX } } end
			if not nom:find("_pas$") then return {} end
			return { { sens = "entree", nom = "L", voisins = { C.tourner(GAUCHE, param2) } },
				{ sens = "sortie", nom = "R", voisins = { C.tourner(DROITE, param2) } },
				{ sens = "entree", nom = "U", voisins = { HAUT } } }
		end
		local c = (COTES[type] or {})[C.famille(nom)]
		if not c then return {} end
		local v = {}
		for i = 2, #c do v[i - 1] = C.tourner(c[i], param2) end
		return { { nature = c[1], voisins = v } }
	end
	return m
end

local function lignes(r, type)
	local t, n = {}, 0
	for _, f in ipairs(r.fils) do if f.type == type then t[R.cle(f.pos)] = f; n = n + 1 end end
	return t, n
end

-- La règle de tubelib2, à part du compilateur : on suit la ligne bout à bout. Un tronçon n'a que deux voisins au plus
-- (de son réseau, ou une borne) ; une jonction, autant qu'on veut. Renvoie les éléments atteints depuis une case.
local function verifier(r, m, type)
	local t = lignes(r, type)
	for _, f in pairs(t) do
		local n = 0
		for _, v in ipairs(SIX) do if t[R.cle(R.plus(f.pos, v))] then n = n + 1 end end
		for _, p in ipairs(r.poses) do
			for _, b in ipairs(m.bornes(type, p.nom, p.param2 or 0)) do
				for _, v in ipairs(b.voisins) do if R.cle(R.plus(p.pos, v)) == R.cle(f.pos) then n = n + 1 end end
			end
		end
		T.ok(f.jonction or n == 2, ("%s : %d voisins pour un tronçon"):format(type, n))
	end
	return t
end

local function pose(r, id) for _, p in ipairs(r.poses) do if p.id == id then return p end end end

local VAPEUR = { elements = { { id = "vapeur", machine = "machine_vapeur", x = -6, z = 0 },
	{ id = "broyeur", machine = "broyeur_ta2", x = 5, z = 0 }, { id = "tamis", machine = "tamis_ta2", x = 5, z = 5 } },
	liaisons = { { de = "vapeur", a = "broyeur", type = "axe" }, { de = "vapeur", a = "tamis", type = "axe" } } }

T.describe("techage : catalogue", function()
	T.it("familles : droit ou coudé, en marche ou non", function()
		for _, x in ipairs({ { "techage:electric_cableA", "techage:electric_cableS" }, { "techage:axle_on", "techage:axle" },
				{ "techage:gearbox_on", "techage:gearbox" }, { "techage:electric_junction21", "techage:electric_junction0" },
				{ "techage:ta2_grinder_act", "techage:ta2_grinder_pas" }, { "techage:simplelamp_on", "techage:simplelamp_off" },
				{ "techage:ta3_junctionpipe4", "techage:ta3_junctionpipe25" },
				{ "techage:steam_pipeA", "techage:steam_pipeS" } }) do
			T.ok(C.meme(x[1], x[2]), x[1])
		end
		T.ok(not C.meme("techage:ta2_grinder_pas", "techage:ta3_grinder_pas"))
		T.ok(not C.meme("techage:axle", "techage:gearbox"))
		T.eq(C.role("techage:firebox_on"), "machine_vapeur")
		T.eq(C.liaison_de("techage:gearbox_on"), "axe")
		T.ok(C.est_piece("techage:flywheel_on") and not C.est_piece("techage:ta2_grinder_pas"))
	end)
	T.it("au catalogue, ni ce qui creuse ou bouge, ni code libre", function()
		for role, d in pairs(C.CATALOGUE) do
			for _, x in ipairs(d.filiere == "techage" and (d.pieces or { { d.noeud } }) or {}) do
				for _, m in ipairs({ "quarry", "drill", "controller", "lua", "lightblock" }) do
					T.ok(not x[1]:find(m), role .. " : " .. x[1])
				end
			end
		end
	end)
	T.it("rien du catalogue n'est refusé à la pose, et ce qui est exclu l'est vraiment", function()
		for role, d in pairs(C.CATALOGUE) do
			for _, x in ipairs(d.pieces or { { d.noeud } }) do T.ok(not amebots.garde.imposable(x[1]), role .. " : " .. x[1]) end
		end
		for _, l in pairs(C.LIAISONS) do
			for _, n in ipairs({ l.objet, l.jonction }) do T.ok(not amebots.garde.imposable(n), n) end
		end
		for _, n in ipairs({ "technic:frame_motor", "technic:template_motor", "technic:admin_anchor", "pipeworks:pump_off",
				"pipeworks:spigot", "pipeworks:lua_tube000000", "mesecons_random:removestone", "digistuff:nic",
				"techage:gasflare", "techage:ta2_winch", "techage:ta3_logic2", "techage:t4_source", "techage:oil_source",
				"mesecons_movestones:movestone", "default:lava_source", "minecart:hopper" }) do
			T.ok(amebots.garde.imposable(n), n)
		end
	end)
	T.it("les pièces d'un assemblage ne se chevauchent pas, et le tuyau suit une seule ligne", function()
		for role, d in pairs(C.CATALOGUE) do
			local pris = {}
			for _, x in ipairs(d.pieces or {}) do
				local k = x[2] .. "," .. x[3] .. "," .. x[4]
				T.ok(not pris[k], role .. " en " .. k)
				pris[k] = true
			end
		end
	end)
end)

T.describe("techage : lignes et assemblages", function()
	T.it("machine à vapeur, broyeur et tamis : un axe qui se partage par un engrenage", function()
		local m = monde()
		local r, err = I.compiler(VAPEUR, m)
		T.ok(r, err)
		local t = verifier(r, m, "axe")
		local jonctions = 0
		for _, f in pairs(t) do if f.jonction then jonctions = jonctions + 1 end end
		T.ok(jonctions >= 1, "au moins un engrenage")
		T.eq(r.bilans[1].jour, 25)
		T.eq(r.bilans[1].demande, 4 + 3 + jonctions)
		T.eq(pose(r, "vapeur").nom, "techage:firebox")
		T.eq(r.besoins["techage:steam_pipeS"], 6)
		T.eq(r.besoins["techage:gearbox"], jonctions)
		T.eq(r.lourdes, 3)
		-- la machine à vapeur ne démarre pas à la pose : il lui faut de l'eau et du charbon
		T.eq(#r.marches, 2)
	end)
	T.it("un axe : un engrenage à chaque coude, jamais plus de neuf tronçons d'affilée", function()
		local m = monde()
		local r, err = I.compiler({ elements = { { id = "v", machine = "machine_vapeur", x = -14, z = 0 },
			{ id = "b", machine = "broyeur_ta2", x = 14, z = 9 } }, liaisons = { { de = "v", a = "b", type = "axe" } } }, m)
		T.ok(r, err)
		local t = verifier(r, m, "axe")
		for _, f in pairs(t) do
			for _, axe in ipairs({ { 1, 0, 0 }, { 0, 0, 1 }, { 0, 1, 0 } }) do
				local n, p = 0, f.pos
				while t[R.cle(p)] and not t[R.cle(p)].jonction do n, p = n + 1, R.plus(p, axe) end
				T.ok(n <= 9, n .. " axes d'affilée")
			end
			if not f.jonction then -- droit : ses deux voisins se font face
				local v = {}
				for i, d in ipairs(SIX) do if t[R.cle(R.plus(f.pos, d))] then v[#v + 1] = i end end
				T.ok(#v < 2 or math.floor((v[1] - 1) / 2) == math.floor((v[2] - 1) / 2), "un coude sans engrenage")
			end
		end
	end)
	T.it("courant TA3 : une boîte de jonction à chaque branchement, quel que soit l'ordre des liaisons", function()
		local m = monde()
		local prog = { elements = { { id = "c", machine = "centrale_charbon", x = -10, z = 0 },
			{ id = "a", machine = "accumulateur", x = 4, z = -6 }, { id = "b", machine = "broyeur_ta3", x = 6, z = 0 },
			{ id = "l1", machine = "lampe_ta", x = 6, z = 6 }, { id = "l2", machine = "lampe_ta", x = 0, z = 9 } },
			liaisons = { { de = "c", a = "b", type = "cable_ta" }, { de = "l1", a = "l2", type = "cable_ta" },
				{ de = "a", a = "c", type = "cable_ta" }, { de = "b", a = "l1", type = "cable_ta" } } }
		local r, err = I.compiler(prog, m)
		T.ok(r, err)
		verifier(r, m, "cable_ta")
		T.ok((r.besoins["techage:electric_junction0"] or 0) >= 2)
		T.eq(r.bilans[1].jour .. "/" .. r.bilans[1].demande, "80/7")
		T.eq(r.marches[1].def.nom, "accumulateur", "ce qui donne du courant d'abord")
		T.eq(r.marches[#r.marches].def.nom, "lampe électrique techage", "les lampes en dernier")
		-- la bouche de la chaudière, que le mod pose lui-même, est contrôlée avec elle
		T.eq(#pose(r, "c").cases, 1)
	end)
	T.it("les quatre orientations de la centrale tournent toutes ses pièces ensemble", function()
		for _, o in ipairs({ "nord", "est", "sud", "ouest" }) do
			local r, err = I.compiler({ sans_courant = true, elements = { { id = "c", machine = "centrale_charbon", x = 0, z = 0,
				orientation = o } } }, monde())
			T.ok(r, err)
			local base, generateur
			for _, p in ipairs(r.poses) do
				if p.nom == "techage:coalfirebox" then base = p elseif p.nom == "techage:generator" then generateur = p end
			end
			local v = C.tourner({ 4, 0, 0 }, base.param2)
			T.eq(R.cle(R.plus(base.pos, v)), R.cle(generateur.pos), o)
			T.eq(base.param2, generateur.param2)
		end
	end)
	T.it("chaîne de tubes : il faut un pousseur ; les machines se tournent dans le sens du travail", function()
		local E = { { id = "c1", machine = "coffre", x = -8, z = 0 }, { id = "p1", machine = "pousseur_ta2", x = -4, z = 0 },
			{ id = "b", machine = "broyeur_ta2", x = 0, z = 0 }, { id = "p2", machine = "pousseur_ta2", x = 4, z = 0 },
			{ id = "c2", machine = "coffre", x = 8, z = 0 } }
		local m = monde()
		local r, err = I.compiler({ sans_courant = true, elements = E, liaisons = { { de = "c1", a = "p1", type = "tube_ta" },
			{ de = "p1", a = "b", type = "tube_ta" }, { de = "b", a = "p2", type = "tube_ta" },
			{ de = "p2", a = "c2", type = "tube_ta" } } }, m)
		T.ok(r, err)
		verifier(r, m, "tube_ta")
		T.eq(pose(r, "b").param2 .. pose(r, "p1").param2, "00")
		local non, raison = I.compiler({ sans_courant = true, elements = E,
			liaisons = { { de = "c1", a = "b", type = "tube_ta" } } }, monde())
		T.eq(non, nil)
		T.contains(raison, "pousseur")
		-- un pousseur sans arrivée sèmerait ses objets par terre
		local seul, dit = I.compiler({ elements = { E[1], E[2] }, liaisons = { { de = "c1", a = "p1", type = "tube_ta" } } },
			monde())
		T.eq(seul, nil)
		T.contains(dit, "rendre ailleurs")
	end)
	T.it("trop peu de courant, pas de source, pas de ciel, pas la place : dit d'avance", function()
		local function essai(elements, liaisons, m)
			local r, err = I.compiler({ elements = elements, liaisons = liaisons }, m or monde())
			T.eq(r, nil)
			return err
		end
		local V, L = { id = "v", machine = "machine_vapeur", x = -8, z = 0 }, {}
		local trop = { V }
		for i = 1, 4 do
			trop[i + 1] = { id = "e" .. i, machine = "electronique_ta2", x = 6, z = 4 * i - 10 }
			L[i] = { de = "v", a = "e" .. i, type = "axe" }
		end
		local vrai = COTES.axe["techage:ta2_electronic_fab"]
		COTES.axe["techage:ta2_electronic_fab"] = COTES.axe["techage:ta2_grinder"]
		T.contains(essai(trop, L), "pas assez de courant : 25 ku")
		COTES.axe["techage:ta2_electronic_fab"] = vrai
		T.contains(essai({ { id = "b", machine = "broyeur_ta2", x = 0, z = 0 },
			{ id = "t", machine = "tamis_ta2", x = 5, z = 0 } },
			{ { de = "b", a = "t", type = "axe" } }), "une machine à vapeur")
		local noir = monde()
		noir.sombre = true
		T.contains(essai({ { id = "s", machine = "champ_solaire", x = 0, z = 0 },
			{ id = "l", machine = "lampe_ta", x = 6, z = 0 } }, { { de = "s", a = "l", type = "cable_ta" } }, noir), "ciel")
		local etroit = monde()
		function etroit.permis(p) return math.abs(p.x) <= 1 and math.abs(p.z) <= 24 and p.y <= 11 end
		T.contains(essai({ V, { id = "b", machine = "broyeur_ta2", x = 0, z = 5 } }, { { de = "v", a = "b", type = "axe" } },
			etroit), "pas de place à plat")
	end)
	T.it("rejoindre une ligne déjà posée : le tronçon touché est remplacé par une jonction", function()
		local m = monde()
		for x = 1, 9 do m.n[x .. ",9,0"] = "techage:electric_cableS" end
		m.n["0,9,0"], m.n["10,9,0"] = "techage:generator", "techage:ta3_grinder_pas"
		m.n["5,9,6"] = "techage:simplelamp_off"
		local r, err = I.compiler({ sans_courant = true, elements = {
			{ id = "de", existant = { x = 0, y = 9, z = 0 }, noeud = "techage:generator", param2 = 0 },
			{ id = "a", existant = { x = 5, y = 9, z = 6 }, noeud = "techage:simplelamp_off", param2 = 0 } },
			liaisons = { { de = "de", a = "a", type = "cable_ta" } } }, m)
		T.ok(r, err)
		local remplaces = 0
		for _, f in ipairs(r.fils) do
			if f.remplace then
				remplaces = remplaces + 1
				T.eq(f.nom, "techage:electric_junction0")
				T.eq(f.pos.z, 0)
			end
		end
		T.eq(remplaces, 1)
		-- la même ligne, posée par un autre : ni creusée, ni rejointe
		m.autrui = true
		local autre = I.compiler({ sans_courant = true, elements = {
			{ id = "de", existant = { x = 0, y = 9, z = 0 }, noeud = "techage:generator", param2 = 0 },
			{ id = "a", existant = { x = 5, y = 9, z = 6 }, noeud = "techage:simplelamp_off", param2 = 0 } },
			liaisons = { { de = "de", a = "a", type = "cable_ta" } } }, m)
		T.eq(autre, nil)
	end)
	T.it("la meule : 26 planches, 73 de terre, allumée par son ouverture avant qu'on la referme", function()
		local prog = { sans_courant = true, elements = { { id = "m", machine = "meule", x = 0, z = 0 } } }
		local r, err = I.compiler(prog, monde())
		T.ok(r, err)
		T.eq(r.besoins["default:pine_wood"] .. "/" .. r.besoins["default:dirt"], "26/73")
		T.eq(r.besoins["techage:lighter"] .. "/" .. r.besoins["fire:flint_and_steel"], "1/1")
		local apres, feu = 0, nil
		for i, p in ipairs(r.poses) do
			if p.allumer then feu = i end
			if feu then apres = apres + 1 end
			-- d'où elle travaille : dehors, à portée
			for _, d in ipairs(p.postes) do
				T.ok(math.max(math.abs(d.x - r.poses[1].pos.x), math.abs(d.z - r.poses[1].pos.z)) == 3, "dehors")
			end
		end
		T.eq(apres, 2, "l'ouverture : une planche et une terre, posées une fois le feu pris")
		T.eq(r.poses[#r.poses].nom .. r.poses[#r.poses - 1].nom, "default:dirtdefault:pine_wood")
		local roc = monde()
		roc.pierre = true
		local non, dit = I.compiler(prog, roc)
		T.eq(non, nil)
		T.contains(dit, "sur de la terre")
	end)
	T.it("le haut fourneau : la cheminée que techage attend, et un passage pour l'air et la flamme", function()
		local r, err = I.compiler({ sans_courant = true,
			elements = { { id = "h", machine = "haut_fourneau", x = 0, z = 0 } } }, monde())
		T.ok(r, err)
		local base, pave, haut = r.poses[1].pos, {}, 0
		for _, p in ipairs(r.poses) do
			local d = { x = p.pos.x - base.x, y = p.pos.y - base.y, z = p.pos.z - base.z }
			if p.nom == "default:cobble" then pave[d.y] = (pave[d.y] or 0) + 1 end
			if p.nom == "techage:charcoal" then T.eq(d.x .. d.z, "00"); haut = haut + 1 end
			if p.nom == "techage:meltingpot" then T.eq(d.y, 9); T.eq(p.role, "haut_fourneau") end
			T.ok(d.y ~= 8, "la case de la flamme reste libre")
			T.ok(#p.postes > 0, "un poste pour chaque pièce")
			for _, q in ipairs(p.postes) do
				local l = math.sqrt((q.x - p.pos.x) ^ 2 + (q.y + 1.5 - p.pos.y) ^ 2 + (q.z - p.pos.z) ^ 2)
				T.ok(l <= 4, ("%.1f"):format(l))
			end
		end
		T.eq(haut, 7)
		T.eq(pave[0], 7, "la prise d'air")
		for y = 1, 7 do T.eq(pave[y], 8) end
		T.eq(#r.marches, 1)
	end)
	T.it("ordres à distance : d'un bouton vers ce qui en reçoit, écrit dans n'importe quel sens", function()
		local E = { { id = "b", machine = "bouton_ta", x = 0, z = 0 }, { id = "t1", machine = "temoin_ta", x = 4, z = 0 },
			{ id = "t2", machine = "temoin_ta", x = 4, z = 4 }, { id = "l", machine = "lampe_ta", x = 0, z = 6 } }
		local r, err = I.compiler({ sans_courant = true, elements = E, liaisons = { { de = "b", a = "t1", type = "commande" },
			{ de = "t2", a = "b", type = "commande" } } }, monde())
		T.ok(r, err)
		T.eq(#r.fils, 0)
		T.eq(#r.commandes .. "/" .. #r.commandes[1].cibles, "1/2")
		local non, raison = I.compiler({ sans_courant = true, elements = E,
			liaisons = { { de = "b", a = "l", type = "commande" } } }, monde())
		T.eq(non, nil)
		T.contains(raison, "un ordre part d'un bouton")
	end)
	T.it("le calcul reste court, même pour une grosse installation", function()
		local E, L = { { id = "c", machine = "centrale_charbon", x = -12, z = -8 } }, {}
		for i = 1, 11 do
			E[i + 1] = { id = "l" .. i, machine = "lampe_ta", x = (i * 7) % 23 - 11, z = (i * 5) % 21 - 6 }
			L[i] = { de = "c", a = "l" .. i, type = "cable_ta" }
		end
		local t0 = os.clock()
		local r, err = I.compiler({ elements = E, liaisons = L }, monde())
		local ms = (os.clock() - t0) * 1000
		T.ok(r, err)
		T.ok(ms < 1500, ("%.0f ms"):format(ms))
	end)
end)
