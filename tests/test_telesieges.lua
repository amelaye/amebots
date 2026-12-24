-- Télésièges de Treuil (jalon J9b) : compilateur, boucle du câble, profil des pylônes. Les tables de pose sont celles
-- du vrai chair_lift (tests/regles_chair_lift.lua) ; le vrai mod, ses sièges, ses moteurs : tests/integration (9).
local T = ...
local L = dofile(T.Mock.ROOT .. "/telesieges.lua")
local REGLES = dofile(T.Mock.ROOT .. "/tests/regles_chair_lift.lua")
local cle = L.cle

local function regles(nom)
	local r = REGLES[nom]
	if r then return r.cable, r.pose, r.frottement end
end

-- Un terrain : relief(x, z) -> y du sol ; blocs : ce qu'on y ajoute.
local function monde(relief, blocs)
	local m = { n = blocs or {}, regles = regles, longueur_max = 64 }
	relief = relief or function() return 8 end
	function m.sol(x, z) return relief(x, z) end
	function m.lire(p) return m.n[cle(p)] or (p.y <= relief(p.x, p.z) and "default:dirt" or "air") end
	function m.vide(n) return n == "air" end
	function m.plein(n) return n ~= "air" end
	function m.coupable(n) return n == "default:leaves" or n == "default:tree" end
	return m
end

local function p(x, z, y) return { x = x, y = y or 9, z = z } end

-- Contrôles qui valent pour toute ligne : chaque case une seule fois, câble assez haut, boucle d'un seul tenant.
local function verifier(plan, m)
	local vues, noeuds = {}, {}
	for _, liste in ipairs({ plan.pieces, plan.moteur, plan.cables }) do
		for _, x in ipairs(liste) do
			T.ok(not vues[cle(x.pos)], "deux pièces en " .. cle(x.pos))
			vues[cle(x.pos)] = true
			noeuds[cle(x.pos)] = { name = x.nom, param2 = x.param2 }
		end
	end
	for _, x in ipairs(plan.raccords) do noeuds[cle(x.pos)].name = x.nom end
	for _, c in ipairs(plan.anneau) do
		T.ok(c.y >= m.sol(c.x, c.z) + L.HAUTEUR, "câble trop bas en " .. cle(c))
		T.ok(vues[cle(c)], "rien de prévu en " .. cle(c))
	end
	-- posés dans l'ordre : chaque segment part d'un nœud déjà là
	local la = {}
	for _, x in ipairs(plan.raccords) do la[cle(x.pos)] = true end
	for _, c in ipairs(plan.cables) do
		T.ok(la[cle(c.sur)], "posé dans le vide en " .. cle(c.pos))
		la[cle(c.pos)] = true
	end
	local b = L.suivre(plan.roue, function(q) return noeuds[cle(q)] end, regles)
	T.ok(b.ferme, "boucle ouverte")
	T.eq(#b.cases, #plan.anneau)
	-- tout tient dans les zones, et un couloir fait neuf blocs
	for k in pairs(vues) do
		local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
		x, y, z = tonumber(x), tonumber(y), tonumber(z)
		local dedans = false
		for _, b_ in ipairs(plan.zones) do
			local a, c = b_[1], b_[2]
			dedans = dedans or x >= a.x and x <= c.x and y >= a.y and y <= c.y and z >= a.z and z <= c.z
		end
		T.ok(dedans, "hors des zones : " .. k)
	end
	return noeuds
end

T.describe("télésièges : compilateur (J9b)", function()
	T.it("ligne plate dans les quatre directions", function()
		for _, a in ipairs({ p(40, 0), p(-40, 0), p(0, 40), p(0, -40) }) do
			local m = monde()
			local plan = T.ok(L.compiler(p(0, 0), a, m))
			verifier(plan, m)
			T.eq(plan.denivele, 0)
			T.eq(plan.haut_max, 5)
			T.eq(plan.pylones, 5) -- 40 blocs, un pylône tous les 12 au plus
			T.eq(#plan.anneau, 2 * 41 + 10)
			T.eq(plan.besoins[L.CABLE], #plan.anneau) -- un câble par case, raccords compris
		end
	end)

	T.it("un petit écart se rattrape en décalant l'arrivée, un grand fait tourner la ligne", function()
		local m = monde()
		local plan = L.compiler(p(0, 0), p(30, 5), m)
		verifier(plan, m)
		T.eq(plan.decalage, 5)
		T.eq(plan.arrivee.z, 0)
		for _, a in ipairs({ p(30, 20), p(30, -20), p(-25, 24), p(-20, -30), p(12, 9), p(9, -13) }) do
			plan = T.ok(L.compiler(p(0, 0), a, m), cle(a))
			verifier(plan, m)
			T.ok(plan.coude)
			T.ok(math.abs(plan.arrivee.x - a.x) + math.abs(plan.arrivee.z - a.z) <= 2, "arrivée loin de " .. cle(a))
		end
	end)

	T.it("une colline : le câble monte d'un bloc tous les deux blocs au plus", function()
		local m = monde(function(x) return 8 + math.max(0, math.min(12, math.floor((x - 8) / 2.5))) end)
		local plan = T.ok(L.compiler(p(0, 0), p(50, 0, 21), m))
		verifier(plan, m)
		T.eq(plan.denivele, 12)
		local pentes = 0
		for _, c in ipairs(plan.cables) do if c.nom == "chair_lift:steel_rope_ver" then pentes = pentes + 1 end end
		T.ok(pentes >= 48, "pentes : " .. pentes) -- douze blocs, deux cases chacun, deux brins
		-- et dans l'autre sens, en équerre aussi
		verifier(T.ok(L.compiler(p(50, 0, 21), p(0, 0), m)), m)
		verifier(T.ok(L.compiler(p(0, 0), p(45, 20, 21), m)), m)
		verifier(T.ok(L.compiler(p(45, 20, 21), p(0, 0), m)), m)
	end)

	T.it("un relief quelconque : jamais une ligne fausse", function()
		local faites = 0
		for graine = 1, 24 do
			local a, b, c = graine * 0.7, 9 + graine % 7, 11 + graine % 5
			local m = monde(function(x, z) return 8 + math.floor(3 * math.sin((x + a) / b) + 3 * math.cos((z - a) / c)) end)
			local plan, raison = L.compiler(p(0, 0), p(20 + graine, (graine * 7) % 40 - 20), m)
			if plan then
				verifier(plan, m)
				faites = faites + 1
			else
				T.ok(type(raison) == "string" and raison ~= "")
			end
		end
		T.ok(faites >= 18, "lignes trouvées : " .. faites)
	end)

	T.it("trop près, trop loin, trop raide, eau : refusé avec une raison", function()
		local m = monde()
		local function non(a, monde_, motif)
			local plan, raison = L.compiler(p(0, 0), a, monde_)
			T.eq(plan, nil)
			T.contains(raison, motif)
		end
		non(p(6, 0), m, "trop près")
		non(p(80, 0), m, "trop loin")
		non(p(20, 0), monde(function(x) return x > 10 and 30 or 8 end), "trop raide")
		local mare = monde()
		mare.sol = function(x) return 8, x >= 17 end
		non(p(20, 0), mare, "l'eau")
		local trou = monde()
		trou.sol = function(x) if x ~= 12 then return 8 end end
		non(p(20, 0), trou, "pas de sol")
	end)

	T.it("un mur refuse la ligne, un arbre se coupe", function()
		local m = monde(nil, { ["10,12,2"] = "default:brick" })
		local plan, raison = L.compiler(p(0, 0), p(30, 0), m)
		T.eq(plan, nil)
		T.contains(raison, "10,12,2")
		m = monde(nil, { ["10,12,2"] = "default:leaves", ["10,11,2"] = "default:tree", ["10,20,2"] = "default:leaves" })
		plan = T.ok(L.compiler(p(0, 0), p(30, 0), m))
		T.eq(#plan.couper, 2) -- ce qui est au-dessus du câble ne gêne pas
		T.eq(plan.couper[1].y, 11)
	end)

	T.it("le moteur suit la longueur du câble", function()
		local m = monde()
		local court = L.compiler(p(0, 0), p(30, 0), m)
		T.eq(court.besoins_moteur[L.MOTEURS[1]], 1)
		local long = L.compiler(p(0, 0), p(45, 45), m)
		verifier(long, m)
		T.ok(long.fort)
		T.eq(long.besoins_moteur[L.MOTEURS[2]], 1)
		-- colonne : renvoi en haut derrière la roue, arbre, renvoi au sol, moteur
		T.eq(court.moteur_pos.y, 9)
		T.eq(court.besoins_moteur[L.ARBRE], 3)
	end)

	T.it("suivre : la rupture est nommée, une carte absente aussi", function()
		local m = monde()
		local plan = L.compiler(p(0, 0), p(30, 0), m)
		local n = verifier(plan, m)
		local coupe = plan.anneau[12]
		local garde = n[cle(coupe)]
		n[cle(coupe)] = { name = "air", param2 = 0 }
		local b = L.suivre(plan.roue, function(q) return n[cle(q)] end, regles)
		T.eq(b.ferme, false)
		T.eq(cle(b.rupture), cle(coupe))
		T.eq(b.absente, nil)
		n[cle(coupe)] = nil
		T.eq(L.suivre(plan.roue, function(q) return n[cle(q)] end, regles).absente, true)
		-- un segment tourné ne tient plus au précédent, même si le mod s'en contenterait
		n[cle(coupe)] = { name = garde.name, param2 = (garde.param2 + 1) % 4 }
		T.eq(L.suivre(plan.roue, function(q) return n[cle(q)] end, regles).ferme, false)
	end)

	T.it("le bout d'où part un câble est relu, même dans un bloc de carte endormi (J10b)", function()
		local m = monde()
		local plan = L.compiler(p(0, 0), p(30, 0), m)
		T.env({ settings = { amebots_territoire = "-200,-200,200,200" } })
		local t = amebots.telesiege
		local plan_, objet, tendre = t.plan, amebots.presence.entite.objet, amebots.actions.tendre
		t.plan = function() return plan end
		local e
		for _, x in ipairs(t.etapes_construire({ id = 1 })) do
			if x.op == "tendre" and x.c.sur then e = x break end
		end
		T.ok(e, "un câble qui part d'un autre")
		local poses, eveil = { [cle(e.c.sur)] = { name = e.c.depart.nom, param2 = e.c.depart.param2 } }, {}
		core.load_area = function(a, b)
			b = b or a
			for x = a.x, b.x do for y = a.y, b.y do for z = a.z, b.z do eveil[x .. "," .. y .. "," .. z] = true end end end
		end
		core.get_node = function(q)
			local k = q.x .. "," .. q.y .. "," .. q.z
			return not eveil[k] and { name = "ignore", param2 = 0 } or poses[cle(q)] or { name = "air", param2 = 0 }
		end
		core.get_meta = function() return { get_float = function() return 0 end, get_int = function() return 0 end } end
		amebots.presence.entite.objet = function()
			return { get_pos = function() return { x = e.pos.x, y = e.pos.y - 2, z = e.pos.z + 1 } end }
		end
		local vu
		amebots.actions.tendre = function(_, c) vu = core.get_node(c.sur) return true end
		T.eq(e.faire("AmeBot-Inge2", {}, e), "suivante")
		T.eq(vu.name, e.c.depart.nom)
		T.eq(vu.param2, e.c.depart.param2)
		t.plan, amebots.presence.entite.objet, amebots.actions.tendre = plan_, objet, tendre
	end)
end)
