-- Tâches en étapes (corps/taches.lua) : le bot rejoint son poste, agit, saute ce qu'il ne peut pas faire, et une tâche
-- finit toujours. Corps, déplacement et actions simulés ; le vrai mouvement : tests/integration (maison du J6).
local T = ...

local ARCHI = "AmeBot-Builder1"

-- Banc : aller(cible) « arrive » au pas suivant, les pieds en cible + decalage (là où il retombe).
local function banc(decalage)
	T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
	local b = { allers = 0, pos = { x = 0, y = 9, z = -10 }, monde = {} }
	local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
	core.registered_nodes.air.buildable_to = true
	core.get_node_or_nil = function(p)
		return { name = b.monde[cle(p)] or (p.y <= 8 and "default:dirt" or "air") }
	end
	core.get_node = core.get_node_or_nil
	amebots.presence.entite.objet = function() return { get_pos = function() return b.pos end } end
	amebots.deplacement.aller = function(_, cible, _, rappel)
		b.allers = b.allers + 1
		b.arrivee = function()
			b.pos = vector.add(cible, decalage)
			rappel(true)
		end
		return true
	end
	amebots.deplacement.annuler = function() end
	amebots.actions.inventaire.case_de = function() return 1 end
	amebots.actions.placer = function(_, pos, nom)
		b.monde[cle(pos)] = nom
		return true
	end
	function b.lancer(etapes)
		amebots.taches.lancer(ARCHI, "test", etapes, function(ok, raison, t) b.fin, b.raison, b.t = ok, raison, t end)
	end
	function b.tourner(n)
		for _ = 1, n do
			amebots.taches.pas(1)
			local arrivee = b.arrivee
			b.arrivee = nil
			if arrivee then arrivee() end
		end
	end
	return b, cle
end

T.describe("tâches en étapes", function()
	T.it("bloc ordinaire : le bot monte à son poste, au-dessus du bloc, et le pose", function()
		local b, cle = banc({ x = 0, y = 0, z = 0 })
		b.lancer({ { op = "placer", pos = { x = 0, y = 9, z = 0 }, nom = "default:wood" } })
		b.tourner(5)
		T.eq(b.fin, true)
		T.eq(b.monde[cle({ x = 0, y = 9, z = 0 })], "default:wood")
		T.eq(b.allers, 1)
	end)

	T.it("un poste qui se cherche encore : on patiente, sans aller ailleurs entre-temps", function()
		local b, cle = banc({ x = 0, y = 0, z = 0 })
		local appels, but = 0, { x = 1, y = 9, z = 0 }
		b.lancer({ { op = "placer", pos = { x = 0, y = 9, z = 0 }, nom = "default:wood", poste = function()
			appels = appels + 1
			if appels < 4 then return nil, nil, true end
			return but
		end } })
		b.tourner(3)
		T.eq(b.allers, 0, "il cherche encore")
		b.tourner(4)
		T.eq(b.allers, 1)
		T.eq(b.pos.x, but.x)
		T.eq(b.monde[cle({ x = 0, y = 9, z = 0 })], "default:wood")
	end)

	T.it("fournitures : juste ce qui reste à poser de ce nœud, pas une pile entière (sac plein au 4e chantier)",
		function()
			local b = banc({ x = 0, y = 0, z = 0 })
			local sac, demandes = {}, {}
			amebots.actions.inventaire.case_de = function(_, nom) return (sac[nom] or 0) > 0 and 1 or nil end
			local placer = amebots.actions.placer
			amebots.actions.placer = function(bot, pos, nom)
				sac[nom] = sac[nom] - 1
				return placer(bot, pos, nom)
			end
			local etapes = {}
			for x = 0, 4 do etapes[#etapes + 1] = { op = "placer", pos = { x = x, y = 9, z = 0 }, nom = "default:wood" } end
			etapes[#etapes + 1] = { op = "placer", pos = { x = 0, y = 10, z = 0 }, nom = "default:glass" }
			etapes[#etapes + 1] = { op = "placer", pos = { x = 1, y = 10, z = 0 }, nom = "default:wood" }
			amebots.taches.lancer(ARCHI, "test", etapes, function(ok) b.fin = ok end, function(_, nom, n)
				demandes[#demandes + 1] = nom .. " " .. tostring(n)
				sac[nom] = (sac[nom] or 0) + n
				return true, n
			end)
			b.tourner(40)
			T.eq(b.fin, true)
			T.eq(table.concat(demandes, ", "), "default:wood 6, default:glass 1", "une demande par nœud, au plus juste")
			T.eq(sac["default:wood"], 0, "aucun reste dans le sac")
		end)

	T.it("porte : pieds poussés sur la marche à son poste devant la façade, elle est posée (blocage du J6)", function()
		-- Poste (0, 11, −2) ; il retombe sur la marche voisine : pieds en (0, 11, −1,3), yeux à 12,5. Contrôlé aux yeux,
		-- le poste semblait hors d'atteinte (1,66 > 1,5) et le bot y retournait sans fin.
		local b, cle = banc({ x = 0, y = 0, z = 0.7 })
		b.lancer({ { op = "placer", pos = { x = 0, y = 12, z = 0 }, nom = "doors:door_wood",
			depuis = { x = 0, y = 11, z = -2 } } })
		b.tourner(5)
		T.eq(b.fin, true)
		T.eq(b.monde[cle({ x = 0, y = 12, z = 0 })], "doors:door_wood")
		T.eq(b.allers, 1, "une seule approche")
	end)

	T.it("en forêt : le poste juste au-dessus est dans les feuilles, le bot travaille d'un poste libre voisin", function()
		local b, cle = banc({ x = 0, y = 0, z = 0 })
		core.registered_nodes["default:leaves"] = { walkable = true, groups = { leaves = 1 } }
		b.monde[cle({ x = 0, y = 11, z = 0 })] = "default:leaves"
		local vise
		local aller = amebots.deplacement.aller
		amebots.deplacement.aller = function(bot, cible, mode, rappel)
			vise = cible
			return aller(bot, cible, mode, rappel)
		end
		b.lancer({ { op = "placer", pos = { x = 0, y = 9, z = 0 }, nom = "default:wood" } })
		b.tourner(5)
		T.eq(b.fin, true)
		T.ok(vise and not (vise.x == 0 and vise.y == 11 and vise.z == 0), "pas dans les feuilles")
		T.eq(b.monde[cle({ x = 0, y = 9, z = 0 })], "default:wood")
	end)

	T.it("poste jamais tenu : l'étape est sautée après 3 approches, la tâche finit quand même", function()
		local b, cle = banc({ x = 0, y = 0, z = 3 })
		b.lancer({
			{ op = "placer", pos = { x = 0, y = 12, z = 0 }, nom = "doors:door_wood", depuis = { x = 0, y = 11, z = -2 } },
			{ op = "placer", pos = { x = 0, y = 9, z = 1 }, nom = "default:wood" },
		})
		b.tourner(20)
		T.eq(b.allers, 3, "trois approches de la porte, puis plus rien pour elle")
		T.eq(b.fin, true, "tâche finie")
		T.eq(b.t.sautees, 1)
		T.eq(b.t.faites, 1)
		T.contains(tostring(b.t.derniere), "impossible d'approcher (à ")
		T.eq(b.monde[cle({ x = 0, y = 12, z = 0 })], nil, "pas de porte")
		T.eq(b.monde[cle({ x = 0, y = 9, z = 1 })], "default:wood", "l'étape suivante est faite")
	end)
end)

T.describe("déplacement : carte chargée avant le chemin", function()
	T.it("à pied et en vol, la région entre départ et cible est chargée avant le calcul ; bornée", function()
		T.env({ settings = { amebots_territoire = "-200,-200,200,200" } })
		local charges, ordre = {}, {}
		core.load_area = function(a, b) charges[#charges + 1] = { a, b }; ordre[#ordre + 1] = "charge" end
		core.find_path = function(a, b) ordre[#ordre + 1] = "chemin"; return { a, b } end
		local ch = amebots.deplacement.chemin(ARCHI, { x = 0, y = 9, z = 0 }, { x = 20, y = 9, z = -10 }, "marche")
		T.ok(ch ~= nil)
		T.eq(table.concat(ordre, ","), "charge,chemin", "chargée AVANT find_path (un bloc déchargé se lit vide)")
		local a, b = charges[1][1], charges[1][2]
		T.ok(a.x <= 0 and b.x >= 20 and a.z <= -10 and b.z >= 0 and a.y <= 3 and b.y >= 15, "départ et cible inclus")
		charges = {}
		amebots.deplacement.chemin(ARCHI, { x = 0, y = 9.5, z = 0 }, { x = 10, y = 9, z = 10 }, "vol")
		T.ok(#charges == 1 and charges[1][2].y >= 9 + 32, "en vol : jusqu'à la hauteur de croisière")
		charges = {}
		amebots.deplacement.chemin(ARCHI, { x = -150, y = 9, z = 0 }, { x = 150, y = 9, z = 0 }, "marche")
		T.eq(#charges, 0, "trop loin : rien de chargé d'un coup (M.eveiller le fait)")
	end)

	-- constaté le 2026-12-23 (scénario eclairage_auto) : une minute suspendu au-dessus d'une lampe à poser sous un arbre
	T.it("en vol, la cible sous un toit : il suit le sol au lieu de rester bloqué au-dessus", function()
		banc()
		local vrai = core.get_node
		core.get_node = function(p) -- un feuillage de x = 5 à 30 en y = 13, qui descend jusqu'à y = 11 en x = 8
			local plein = p.x >= 5 and p.x <= 30 and p.y == 13 or p.x == 8 and p.y >= 11 and p.y <= 13
			return { name = p.y <= 8 and "default:dirt" or plein and "default:leaves" or "air" }
		end
		core.registered_nodes["default:leaves"] = { walkable = true, groups = { leaves = 1 } }
		core.get_node_or_nil = core.get_node
		local vers
		core.find_path = function(a, b) vers = b; return { a, b } end
		local ch = amebots.deplacement.chemin("AmeBot-Inge1", { x = 0, y = 9.5, z = 0 }, { x = 15, y = 11, z = 0 }, "vol")
		T.ok(ch and vers, "chemin au sol demandé")
		T.eq(vers.y, 9, "jusqu'au sol, sous la cible")
		core.get_node = vrai
	end)

	T.it("debout sous y = 0 (pieds à -2,5) : le départ est le bloc des pieds, pas la roche d'en dessous", function()
		T.env({ settings = { amebots_territoire = "-200,-200,200,200" } })
		local noeud = amebots.presence.entite.noeud
		for _, c in ipairs({ { -2.5, -2 }, { -2.499, -2 }, { -2.501, -2 }, { 5.5, 6 }, { -0.5, 0 }, { 0.5, 1 }, { 3, 3 },
			{ -3, -3 }, { -1.6, -2 } }) do
			T.eq(noeud({ x = 36, y = c[1], z = 58 }).y, c[2], "pieds à " .. c[1])
		end
		local depart
		core.find_path = function(a, b) depart = a; return { a, b } end
		amebots.deplacement.chemin(ARCHI, { x = 0, y = -2.5, z = 0 }, { x = 2, y = 9, z = 0 }, "marche")
		T.eq(depart.y, -2)
	end)
end)

-- Constaté en bâtissant une ville entière (J10b, partie 15).
T.describe("long trajet, sac plein", function()
	T.it("à plus de 96 blocs, la carte est lue en tâche de fond avant de chercher le chemin ; un arrêt annule", function()
		T.env({ settings = { amebots_territoire = "-300,-300,300,300" } })
		local d, demandes, parti, fin = amebots.deplacement, {}, 0, nil
		core.emerge_area = function(a, b, suite) demandes[#demandes + 1] = { a, b, suite } end
		core.after = function(_, f, ...) f(...) end
		T.ok(not d.loin({ x = 0, y = 9, z = 0 }, { x = 96, y = 9, z = 0 }) and
			not d.loin({ x = 0, y = 9, z = 0 }, { x = 300, y = 9, z = 0 }))
		local pres
		d.eveiller({ x = 0, y = 9, z = 0 }, { x = 20, y = 9, z = 0 }, "marche", function() pres = true end)
		T.ok(pres and #demandes == 0, "tout près : tout de suite")
		amebots.presence.entite.objet = function() return { get_pos = function() return { x = 0, y = 9, z = 0 } end } end
		d.aller = function() parti = parti + 1 return true end
		local aller = amebots.esprit.outils(amebots.fiches.par_nom["AmeBot-Miner1"]).defs.aller.executer
		local function demander()
			return aller("AmeBot-Miner1", { cible = { x = 126, y = 9, z = -40 } }, function(ok) fin = ok end)
		end
		T.eq(demander().duree, "tache")
		T.eq(#demandes, 1)
		T.ok(demandes[1][1].z <= -40 and demandes[1][2].x >= 126, "tout le trajet")
		T.eq(parti, 0, "pas avant d'avoir lu la carte")
		demandes[1][3](nil, nil, 0)
		T.eq(parti, 1)
		demander()
		local generation = amebots.esprit.generation
		amebots.esprit.generation = function(bot) return generation(bot) + 1 end
		demandes[2][3](nil, nil, 0)
		T.eq(parti, 1, "arrêté entre-temps : il ne part pas")
		T.eq(fin, false)
	end)

	T.it("sac plein : Archi garde une pile de chaque terrain, puis rend ses fournitures ; jamais une livraison", function()
		T.env({ settings = {} })
		local inv = amebots.actions.inventaire
		core.registered_nodes["default:dirt"] = { walkable = true, groups = { crumbly = 3, soil = 1 } }
		core.registered_nodes["default:brick"] = { walkable = true, is_ground_content = false, groups = { cracky = 3 } }
		core.check_player_privs = function(bot) return bot == ARCHI end
		for _, bot in ipairs({ ARCHI, "AmeBot-Miner1" }) do
			for i = 1, 5 do inv.get(bot):set_stack("main", i, ItemStack("default:dirt 99")) end
			inv.get(bot):set_stack("main", 6, ItemStack("default:brick 30"))
		end
		T.eq(inv.alleger("AmeBot-Miner1"), false)
		T.eq(inv.porte("AmeBot-Miner1", "default:dirt"), 495, "ce qu'un mineur a creusé est à lui")
		T.ok(inv.alleger(ARCHI))
		T.eq(inv.porte(ARCHI, "default:dirt"), 99)
		T.eq(inv.porte(ARCHI, "default:brick"), 30)
		T.eq(inv.alleger(ARCHI), false, "rien d'autre qui soit à elle")
		inv.noter_fourniture(ARCHI, "default:brick", 30)
		inv.noter_commun(ARCHI, "default:brick", 5)
		T.eq(inv.alleger(ARCHI), false, "des briques livrées sont dans le tas")
		inv.noter_commun(ARCHI, "default:brick", -5)
		T.ok(inv.alleger(ARCHI))
		T.eq(inv.porte(ARCHI, "default:brick"), 0)
	end)
end)
