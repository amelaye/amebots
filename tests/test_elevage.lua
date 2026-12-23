-- Élevage de Sillon (jalon J7b) : la bête d'un autre n'est JAMAIS touchée, aucun coup, plafonds du troupeau tenus.
-- Bêtes simulées (table comme une entité de mobs_redo) ; les vraies : tests/integration (ferme de Sillon).
local T = ...
local F = dofile(T.Mock.ROOT .. "/plans/ferme.lua")
local SILLON = "AmeBot-Fermier1"

T.describe("élevage : à qui est la bête (logique pure)", function()
	T.it("sauvage, à lui, à autrui ; dans le doute, à autrui", function()
		T.eq(F.maitre({ owner = "" }, SILLON), "sauvage")
		T.eq(F.maitre({ owner = SILLON, tamed = true }, SILLON), "a_lui")
		T.eq(F.maitre({ owner = "alice", tamed = true }, SILLON), "autrui")
		T.eq(F.maitre({ owner = "", tamed = true }, SILLON), "autrui", "apprivoisée sans maître connu")
		T.eq(F.maitre({ owner = "", protected = true }, SILLON), "autrui")
		T.eq(F.maitre({ owner = "AmeBot-Miner1" }, SILLON), "autrui", "un autre bot non plus")
	end)

	T.it("espèces : seulement celles de la ferme", function()
		T.eq(F.espece("mobs_animal:cow"), "vache")
		T.eq(F.espece("mobs_animal:sheep_white"), "mouton")
		T.eq(F.espece("mobs_animal:bunny"), "lapin")
		for _, n in ipairs({ "mobs_animal:kitten", "mobs_animal:panda", "mobs_npc:trader", "amebots:corps" }) do
			T.eq(F.espece(n), nil, n)
		end
	end)

	T.it("plafonds : par espèce, et en tout", function()
		T.eq(F.places({}, "vache", 8, 24), 8)
		T.eq(F.places({ vache = 7 }, "vache", 8, 24), 1)
		T.eq(F.places({ vache = 9 }, "vache", 8, 24), 0)
		T.eq(F.places({ vache = 8, mouton = 8, poule = 7 }, "lapin", 8, 24), 1)
		T.eq(F.places({}, "vache", 0, 24), 0)
	end)

	T.it("repas : jusqu'au 8e pour un petit ; sinon jamais le dernier, qui ferait chercher un partenaire", function()
		T.eq(F.repas("vache", 0, true), 8)
		T.eq(F.repas("vache", 5, true), 3)
		T.eq(F.repas("lapin", 0, true), 4)
		T.eq(F.repas("vache", 0, false), 1)
		T.eq(F.repas("vache", 7, false), 0)
	end)
end)

-- Banc : Sillon en (0, 9, 0), des bêtes en table, du blé et des outils dans son sac.
local function banc(sac)
	T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
	local b = { temps = 0, betes = {}, coups = 0, pos = { x = 0, y = 9, z = 0 } }
	core.get_us_time = function() return math.floor(b.temps * 1e6) end
	core.get_item_group = function() return 0 end
	core.registered_nodes.air.buildable_to = true
	_G.vector.direction = function() return { x = 0, y = 0, z = 1 } end
	amebots.presence.entite.objet = function()
		return { get_pos = function() return b.pos end, set_yaw = function() end }
	end
	amebots.zones.humain_proche = function(p) return b.humain ~= nil and vector.distance(p, b.humain) < 12, "alice" end
	amebots.zones.dans_ses_zones_xz = function() return true end
	amebots.deplacement.aller = function(_, cible, _, rappel)
		b.pos = { x = cible.x, y = cible.y, z = cible.z }
		rappel(true)
		return true
	end
	amebots.deplacement.annuler = function() end
	amebots.etat.bot(amebots.e, SILLON).present = true
	local inv = amebots.actions.inventaire.get(SILLON)
	for i, p in ipairs(sac or {}) do inv:set_stack("main", i, ItemStack(p)) end
	amebots.actions.inventaire.sauver = function() end
	amebots.actions.inventaire.faux_joueur = function(_, _, _, index)
		return { index = index, get_player_name = function() return SILLON end }
	end
	-- comme mobs_redo : 8 repas, puis la bête est à lui
	function b.bete(champs)
		local e = { name = "mobs_animal:cow", owner = "", food = 0, health = 10, follow = { "farming:wheat" }, repas = 0,
			child = false, gotten = false, order = "" }
		for k, v in pairs(champs) do e[k] = v end
		local pos = e.pos
		e.pos = nil
		e.object = { get_pos = function() return pos end, set_pos = function(_, p) pos = p end,
			set_velocity = function() end, get_luaentity = function() return e end,
			punch = function() b.coups = b.coups + 1 end }
		function e:on_rightclick(joueur)
			local pile = inv:get_stack("main", joueur.index)
			if pile:get_name() == "farming:wheat" then
				pile:take_item(1)
				inv:set_stack("main", joueur.index, pile)
				self.repas, self.food = self.repas + 1, self.food + 1
				if self.food >= 8 then self.food, self.tamed, self.owner = 0, true, joueur:get_player_name() end
			elseif pile:get_name() == "bucket:bucket_empty" and not self.gotten then
				self.gotten = true
			end
		end
		function e.set_velocity() end
		b.betes[#b.betes + 1] = e
		return e
	end
	core.get_objects_in_area = function(p1, p2)
		local t = {}
		for _, e in ipairs(b.betes) do
			local p = e.object:get_pos()
			if p.x >= p1.x and p.x <= p2.x and p.z >= p1.z and p.z <= p2.z then t[#t + 1] = e.object end
		end
		return t
	end
	core.registered_entities["mobs_animal:cow"] = { follow = { "farming:wheat" } }
	core.registered_items["farming:wheat"] = { description = "Blé" }
	amebots.savoir = function() return { nom = function(n) return n end } end
	local mp = core.get_modpath
	core.get_modpath = function(m) return (m == "mobs" or m == "mobs_animal") and "/m" or mp(m) end
	b.defs = amebots.esprit.outils(amebots.fiches.par_nom[SILLON]).defs
	function b.faire(outil, args, secondes)
		b.fin, b.raison = nil, nil
		local r = b.defs[outil].executer(SILLON, args, function(ok, raison) b.fin, b.raison = ok, raison end)
		for _ = 1, (secondes or 30) * 4 do
			if b.fin ~= nil or r.duree ~= "tache" then break end
			b.temps = b.temps + 0.25
			amebots.taches.pas(0.25)
		end
		return r
	end
	function b.enclos(r)
		amebots.stockage:set_string("ferme:" .. SILLON, core.write_json({ suivant = 2, champs = {},
			enclos = { ["1"] = { id = 1, r = r, y = 8, espece = "vache" } } }))
	end
	return b
end

T.describe("élevage : gestes dans le mock", function()
	T.it("apprivoiser : la vache sauvage, nourrie 8 fois, devient sienne ; celle d'alice n'est pas touchée", function()
		local b = banc({ "farming:wheat 20" })
		local alice = b.bete({ pos = { x = 1, y = 9, z = 0 }, owner = "alice", tamed = true })
		local libre = b.bete({ pos = { x = 6, y = 9, z = 0 } })
		b.faire("apprivoiser", { espece = "vache", rayon = 12 })
		T.eq(b.fin, true, tostring(b.raison))
		T.eq(libre.owner, SILLON)
		T.eq(libre.repas, 8)
		T.eq(alice.repas, 0, "la vache d'alice, plus proche, n'a rien reçu")
		T.eq(alice.owner, "alice")
		T.eq(b.coups, 0)
		T.eq(amebots.betes.troupeau(SILLON).vache, 1, "comptée")
	end)

	T.it("apprivoiser deux bêtes : la deuxième attend son tour, puis elles sont libres ; jamais celle d'alice", function()
		local b = banc({ "farming:wheat 20" })
		local alice = b.bete({ pos = { x = 1, y = 9, z = 0 }, owner = "alice", tamed = true })
		local v1, v2 = b.bete({ pos = { x = 4, y = 9, z = 0 } }), b.bete({ pos = { x = 6, y = 9, z = 0 } })
		local attendait
		local clic = v1.on_rightclick
		v1.on_rightclick = function(...) attendait = v2.order; return clic(...) end
		b.faire("apprivoiser", { espece = "vache", rayon = 12 })
		T.eq(attendait, "stand", "elle attend pendant que l'autre mange")
		T.eq(v1.owner, SILLON)
		T.eq(v2.owner, SILLON)
		T.eq(v1.order .. v2.order, "", "relâchées à la fin")
		T.eq(alice.order, "", "jamais celle d'un autre")
		T.eq(v2.amebots_retenue, nil, "plus de marque")
		-- une bête sauvage immobile pour une autre raison n'est pas à lui : il n'y change rien
		local autre = b.bete({ pos = { x = 8, y = 9, z = 0 } })
		autre.order = "stand"
		b.enclos({ x0 = 20, z0 = -4, x1 = 28, z1 = 4 })
		b.faire("conduire", { espece = "vache", enclos = 1 })
		T.eq(autre.order, "stand")
	end)

	T.it("seulement des bêtes d'un humain autour : rien, et il sait pourquoi", function()
		local b = banc({ "farming:wheat 20" })
		local alice = b.bete({ pos = { x = 1, y = 9, z = 0 }, owner = "alice", tamed = true })
		b.faire("apprivoiser", { espece = "vache", rayon = 12 })
		T.eq(b.fin, false)
		T.contains(b.raison, "elles ont un maître")
		T.eq(alice.repas, 0)
	end)

	T.it("bête sauvage à côté de chez alice : laissée tranquille", function()
		local b = banc({ "farming:wheat 20" })
		b.humain = { x = 8, y = 9, z = 0 }
		local v = b.bete({ pos = { x = 6, y = 9, z = 0 } })
		b.faire("apprivoiser", { espece = "vache", rayon = 12 })
		T.eq(b.fin, false)
		T.eq(v.repas, 0)
	end)

	T.it("pas assez à manger, troupeau complet : refus avant de bouger", function()
		local b = banc({ "farming:wheat 7" })
		local r = b.faire("apprivoiser", { espece = "vache", rayon = 12 })
		T.eq(r.ok, false)
		T.contains(r.resume, "il te faut 8 portions")
		b = banc({ "farming:wheat 20" })
		amebots.cfg.troupeau_espece_max = 0
		T.contains(b.faire("apprivoiser", { espece = "vache", rayon = 12 }).resume, "au complet")
	end)

	T.it("garde-fous : toute opération sur la bête d'un humain est un refus grave", function()
		banc({})
		for _, op in ipairs({ "nourrir", "traire", "tondre", "mener" }) do
			local ok, _, g = amebots.garde.verifier_bete(SILLON, op, { pos = { x = 0, y = 9, z = 0 }, owner = "alice",
				nom = "mobs_animal:cow" })
			T.eq(ok, false, op)
			T.eq(g, "grave", op)
			amebots.disjoncteur.refus_recents[SILLON] = nil
		end
		local sauvage = { pos = { x = 0, y = 9, z = 0 }, owner = "", nom = "mobs_animal:cow" }
		T.ok(amebots.garde.verifier_bete(SILLON, "nourrir", sauvage))
		T.eq(amebots.garde.verifier_bete(SILLON, "traire", sauvage), false, "sauvage : seulement la nourrir")
		T.eq(amebots.garde.verifier_bete(SILLON, "frapper", sauvage), false, "aucune opération ne blesse")
		amebots.disjoncteur.refus_recents[SILLON] = nil
		T.eq(amebots.garde.verifier_bete(SILLON, "nourrir", { pos = { x = 0, y = 9, z = 0 }, owner = "",
			nom = "mobs_npc:trader" }), false)
		amebots.disjoncteur.refus_recents[SILLON] = nil
	end)

	T.it("enclos : traire les siennes seulement ; celle d'alice, entrée là, garde son lait", function()
		local b = banc({ "bucket:bucket_empty 2" })
		b.enclos({ x0 = -5, z0 = -5, x1 = 5, z1 = 5 })
		local a = b.bete({ pos = { x = 2, y = 9, z = 2 }, owner = SILLON, tamed = true })
		local alice = b.bete({ pos = { x = 1, y = 9, z = 1 }, owner = "alice", tamed = true })
		b.faire("recolter_betes", { enclos = 1, quoi = "lait" })
		T.eq(a.gotten, true)
		T.eq(alice.gotten, false)
	end)

	T.it("nourrir sans reproduire : un repas, jamais celui qui ferait chercher un partenaire", function()
		local b = banc({ "farming:wheat 20" })
		b.enclos({ x0 = -5, z0 = -5, x1 = 5, z1 = 5 })
		local a = b.bete({ pos = { x = 2, y = 9, z = 2 }, owner = SILLON, tamed = true, food = 7 })
		local c = b.bete({ pos = { x = -2, y = 9, z = 2 }, owner = SILLON, tamed = true })
		b.faire("nourrir_betes", { enclos = 1, reproduire = false })
		T.eq(a.repas, 0)
		T.eq(c.repas, 1)
	end)

	T.it("reproduire : refusé au plafond, et dit quand aucun joueur n'est dans les parages (vaches)", function()
		local b = banc({ "farming:wheat 40" })
		b.enclos({ x0 = -5, z0 = -5, x1 = 5, z1 = 5 })
		b.bete({ pos = { x = 2, y = 9, z = 2 }, owner = SILLON, tamed = true })
		b.bete({ pos = { x = -2, y = 9, z = 2 }, owner = SILLON, tamed = true })
		b.faire("nourrir_betes", { enclos = 1, reproduire = true })
		T.contains(b.raison, "un joueur est dans les parages")
		amebots.cfg.troupeau_espece_max = 2
		b.faire("nourrir_betes", { enclos = 1, reproduire = true })
		T.contains(b.raison, "au complet")
	end)

	T.it("reproduire : la première du couple attend pendant que l'autre mange ; libres ensuite", function()
		local b = banc({ "farming:wheat 40" })
		core.get_connected_players = function() return { { get_pos = function() return { x = 0, y = 9, z = 0 } end } } end
		b.enclos({ x0 = -5, z0 = -5, x1 = 5, z1 = 5 })
		local a = b.bete({ pos = { x = 2, y = 9, z = 2 }, owner = SILLON, tamed = true, hornytimer = 0 })
		local c = b.bete({ pos = { x = -2, y = 9, z = 2 }, owner = SILLON, tamed = true, hornytimer = 0 })
		local ordres, vrai = {}, c.on_rightclick
		c.on_rightclick = function(...) ordres[#ordres + 1] = a.order .. "/" .. c.order; return vrai(...) end
		b.faire("nourrir_betes", { enclos = 1, reproduire = true })
		T.eq(a.repas + c.repas, 16, tostring(b.raison))
		T.eq(ordres[1], "stand/stand")
		T.eq(a.order .. "/" .. c.order, "/", "aucune ne reste figée")
	end)

	T.it("blocs gardés chargés : les quatre coins couvrent tout le rectangle, où qu'il tombe sur la grille", function()
		banc({})
		local function b(v) return math.floor(v / 16) end
		for depart = 0, 15 do
			for _, cote in ipairs({ 5, 16, 17 }) do
				local tenus = {}
				for _, p in ipairs(amebots.betes.coins({ x0 = depart, z0 = 3, x1 = depart + cote - 1, z1 = 3 + cote - 1 }, 9)) do
					tenus[b(p.x) .. "," .. b(p.z)] = true
				end
				for x = depart, depart + cote - 1 do
					for z = 3, 3 + cote - 1 do T.ok(tenus[b(x) .. "," .. b(z)], ("trou en %d,%d"):format(x, z)) end
				end
			end
		end
	end)

	T.it("travaux : ses bêtes restent en place, jamais une sauvage ; libres à la fin ou à l'arrêt", function()
		local b = banc({})
		local a = b.bete({ pos = { x = 2, y = 9, z = 2 }, owner = SILLON, tamed = true })
		local libre = b.bete({ pos = { x = 3, y = 9, z = 2 } })
		local t = {}
		amebots.betes.retenir(t, { { ent = a, maitre = "a_lui" }, { ent = libre, maitre = "sauvage" } })
		T.eq(a.order, "stand")
		T.eq(libre.order, "")
		amebots.betes.lacher(t)
		T.eq(a.order, "")
	end)

	T.it("conduire : chaque quart du terrain est réveillé avant d'être regardé, quatre blocs à la fois", function()
		local b = banc({})
		b.enclos({ x0 = 20, z0 = -4, x1 = 28, z1 = 4 })
		local vus, pas = {}, amebots.taches.pas
		amebots.taches.pas = function(dt)
			local t = amebots.taches.tenir(SILLON)
			if #t > 0 then vus[t[1].x .. "," .. t[1].z .. ":" .. #t] = true end
			return pas(dt)
		end
		b.faire("conduire", { espece = "vache", enclos = 1 })
		amebots.taches.pas = pas
		for _, coin in ipairs({ "-16,-16:4", "0,-16:4", "-16,0:4", "0,0:4", "20,-4:4" }) do T.ok(vus[coin], coin) end
		T.contains(b.raison, "aucune bête à toi dehors")
	end)

	T.it("mener : la bête suit la trace du bot jusqu'à l'enclos, puis est libre ; /stop la libère aussi", function()
		local b = banc({})
		b.enclos({ x0 = 6, z0 = -4, x1 = 14, z1 = 4 })
		local v = b.bete({ pos = { x = 1, y = 9, z = 1 }, owner = SILLON, tamed = true })
		b.faire("conduire", { espece = "vache", enclos = 1 })
		T.eq(b.fin, true, tostring(b.raison))
		T.ok(v.object:get_pos().x > 6 and v.object:get_pos().x < 14, "dans l'enclos")
		T.eq(v.order, "")
		-- coupée en route
		v.object:set_pos({ x = 1, y = 9, z = 1 })
		b.pos = { x = 0, y = 9, z = 0 }
		amebots.deplacement.aller = function(_, _, _, rappel) b.en_route = rappel; return true end
		local fini
		b.defs.conduire.executer(SILLON, { espece = "vache", enclos = 1 }, function(ok) fini = ok end)
		for _ = 1, 60 do -- elle est dans le dernier des quatre quarts cherchés, trois secondes chacun
			b.temps = b.temps + 0.25
			amebots.taches.pas(0.25)
		end
		T.eq(v.order, "stand", "tenue pendant le trajet")
		amebots.taches.annuler(SILLON)
		T.eq(fini, false)
		T.eq(v.order, "", "relâchée")
	end)
end)
