-- Sillon (jalon J7b), logique pure et corps simulé : tracé des champs, clôtures qui suivent le terrain, cultures,
-- entrepôt commun, soins. Le vrai moteur, avec farming redo et mobs_redo : tests/integration (ferme de Sillon).
local T = ...
local ROOT = T.Mock.ROOT
local F = dofile(ROOT .. "/plans/ferme.lua")
local SILLON, PIOCHE, ARCHI = "AmeBot-Fermier1", "AmeBot-Miner1", "AmeBot-Builder1"
local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye" }

local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end

T.describe("ferme : champ (logique pure)", function()
	T.it("toute rangée a de l'eau à 3 blocs au plus, pour chaque profondeur de 3 à 16", function()
		for prof = 3, 16 do
			local eau = F.rigoles(prof)
			for i = 0, prof - 1 do
				local d = math.huge
				for _, r in ipairs(eau) do d = math.min(d, math.abs(r - i)) end
				T.ok(d <= F.PORTEE_EAU, ("profondeur %d, rangée %d : eau à %d"):format(prof, i, d))
			end
			for k, r in ipairs(eau) do
				T.ok(r > 0 and r < prof - 1, "jamais au bord du champ")
				T.ok(k == 1 or r > eau[k - 1] + 1, "jamais deux rigoles accolées")
			end
		end
	end)

	T.it("champ 9 × 7 : rigole creusée avant l'eau, une source au milieu, le reste labouré, jamais les pieds dans l'eau",
		function()
			local c = F.champ({ x0 = 0, z0 = 0, x1 = 8, z1 = 6 }, 8, {})
			T.eq(#c.sources, 1)
			T.eq(cle(c.sources[1]), "4,8,3")
			T.eq(#c.cases, 9 * 6)
			local creuses, eau = 0, nil
			for i, e in ipairs(c.etapes) do
				if e.op == "creuser" then creuses = creuses + 1; T.eq(e.pos.z, 3) end
				if e.nom == "bucket:bucket_water" then
					eau = i
					T.eq(e.attendu, "default:water_source", "la sentinelle attend de l'eau, pas un seau")
				end
				if e.depuis then T.ok(e.depuis.z ~= 3, "pas debout dans la rigole") end
				if e.op == "labourer" then
					T.ok(eau ~= nil, "l'eau est là avant le labour")
					T.ok(math.abs(e.depuis.x - e.pos.x) <= 1 and e.depuis.z == e.pos.z, "à portée")
				end
			end
			T.eq(creuses, 9)
			T.eq(#F.champ({ x0 = 0, z0 = 0, x1 = 8, z1 = 6 }, 8, { epouvantail = true }).cases, 53,
				"une case laissée à l'épouvantail")
		end)
end)

T.describe("ferme : clôture (logique pure)", function()
	T.it("terrain plat : un tour complet sans trou, un portillon au sud", function()
		local c = F.cloture({ x0 = 0, z0 = 0, x1 = 6, z1 = 4 }, function() return 8 end, "bois", "porte")
		T.eq(#c.etapes, 2 * (7 + 5) - 4)
		T.eq(c.clotures, 19)
		T.eq(cle(c.portillon), "3,9,0")
		local vus = {}
		for _, e in ipairs(c.etapes) do
			vus[e.pos.x .. "," .. e.pos.z] = true
			T.ok(e.depuis.x > 0 and e.depuis.x < 6 and e.depuis.z > 0 and e.depuis.z < 4, "posé de l'intérieur")
			T.ok(math.abs(e.depuis.x - e.pos.x) + math.abs(e.depuis.z - e.pos.z) <= 4, "à portée")
		end
		for x = 0, 6 do T.ok(vus[x .. ",0"] and vus[x .. ",4"]) end
		for z = 0, 4 do T.ok(vus["0," .. z] and vus["6," .. z]) end
	end)

	T.it("terrain en marche : chaque poteau dépasse le sol de ses voisins, une bête ne peut pas l'enjamber d'en haut",
		function()
			local function sol(x) return x >= 3 and 9 or 8 end
			local c = F.cloture({ x0 = 0, z0 = 0, x1 = 6, z1 = 4 }, sol, "bois", "porte")
			local haut = {}
			for _, e in ipairs(c.etapes) do
				local k = e.pos.x .. "," .. e.pos.z
				haut[k] = math.max(haut[k] or 0, e.pos.y)
			end
			T.eq(haut["2,0"], 10, "au pied de la marche : deux de haut")
			T.eq(haut["1,0"], 9)
			T.eq(haut["5,0"], 10)
		end)

	T.it("trop de pente, ou pas de sol : refus", function()
		T.eq(select(2, F.cloture({ x0 = 0, z0 = 0, x1 = 9, z1 = 4 }, function(x) return x end, "b", "p")), "pente")
		T.eq(select(2, F.cloture({ x0 = 0, z0 = 0, x1 = 9, z1 = 4 }, function() return nil end, "b", "p")), "carte")
	end)
end)

T.describe("ferme : cultures de farming redo", function()
	local noeuds = { ["farming:seed_wheat"] = true, ["farming:wheat_1"] = true, ["farming:wheat_8"] = true,
		["farming:carrot_1"] = true, ["farming:carrot_8"] = true, ["farming:beanpole_5"] = true }
	local l = F.cultures({
		a = { crop = "farming:wheat", seed = "farming:seed_wheat", steps = 8 },
		b = { crop = "farming:carrot", seed = "farming:carrot", steps = 8 },
		c = { crop = "farming:beanpole", seed = "farming:beans", steps = 5, trellis = "farming:beanpole" },
	}, function(n) return noeuds[n] == true end)

	T.it("ce qu'on sème, le nœud attendu, le nœud mûr ; plantes à tuteur exclues", function()
		T.eq(#l, 2)
		T.eq(l[1].jeune, "farming:carrot_1", "une carotte se plante telle quelle et donne farming:carrot_1")
		T.eq(l[2].jeune, "farming:seed_wheat")
		T.eq(l[2].mure, "farming:wheat_8")
	end)

	T.it("retrouvée par la graine, le légume ou une plante en croissance", function()
		T.eq(F.culture(l, "farming:seed_wheat").crop, "farming:wheat")
		T.eq(F.culture(l, "farming:wheat_3").crop, "farming:wheat")
		T.eq(F.culture(l, "farming:carrot").crop, "farming:carrot")
		T.eq(F.culture(l, "default:grass_3"), nil)
	end)
end)

-- Inventaire en table, avec add_item et remove (le mock n'a que les piles).
local function inventaire(piles)
	local inv = { piles = {} }
	for i = 1, 8 do inv.piles[i] = ItemStack(piles[i] or "") end
	function inv:get_list() local t = {}; for i, p in ipairs(self.piles) do t[i] = ItemStack(p) end; return t end
	function inv:get_stack(_, i) return ItemStack(self.piles[i]) end
	function inv:set_stack(_, i, p) self.piles[i] = ItemStack(p) end
	function inv:is_empty() for _, p in ipairs(self.piles) do if not p:is_empty() then return false end end return true end
	function inv:add_item(_, p)
		p = ItemStack(p)
		for i, q in ipairs(self.piles) do
			if q:is_empty() or q:get_name() == p:get_name() then
				self.piles[i] = ItemStack(p:get_name() .. " " .. (q:get_count() + p:get_count()))
				return ItemStack("")
			end
		end
		return p
	end
	function inv:remove_item(_, p)
		p = ItemStack(p)
		local pris = 0
		for i, q in ipairs(self.piles) do
			if q:get_name() == p:get_name() then
				local n = math.min(q:get_count(), p:get_count() - pris)
				pris = pris + n
				self.piles[i] = ItemStack(q:get_count() > n and q:get_name() .. " " .. (q:get_count() - n) or "")
			end
		end
		return ItemStack(pris > 0 and p:get_name() .. " " .. pris or "")
	end
	function inv:compte(nom)
		local n = 0
		for _, p in ipairs(self.piles) do if p:get_name() == nom then n = n + p:get_count() end end
		return n
	end
	return inv
end

-- Banc de l'entrepôt : un coffre en (2, 9, 0), dans la base commune.
local function entrepot(owner)
	T.env({ settings = REGLAGES })
	local b = { coffre = inventaire({ "farming:bread 3", "default:cobble 20" }), sacs = {} }
	for _, n in ipairs({ SILLON, PIOCHE, ARCHI }) do b.sacs[n] = inventaire({}) end
	local lire = core.get_node
	b.noeud = "default:chest_locked"
	core.get_node = function(p) return (p.x == 2 and p.y == 9 and p.z == 0) and { name = b.noeud } or lire(p) end
	core.get_node_or_nil = core.get_node
	core.get_item_group = function() return 0 end
	core.get_meta = function() return { get_string = function() return owner end,
		get_inventory = function() return b.coffre end } end
	core.is_protected = function() return false end
	core.registered_nodes["default:chest_locked"] = { walkable = true, groups = { choppy = 2 } }
	core.registered_nodes["default:chest"] = core.registered_nodes["default:chest_locked"]
	amebots.zones.humain_proche = function() return false end
	amebots.actions.inventaire.get = function(n) return b.sacs[n] end
	amebots.actions.inventaire.sauver = function() end
	amebots.zones.ouvrir(amebots.fiches.par_nom[ARCHI], "base", { x = -4, y = 0, z = -4 }, { x = 4, y = 20, z = 4 }, {},
		"t")
	amebots.zones.repere("entrepot", { x = 2, y = 9, z = 0 })
	for _, n in ipairs({ SILLON, PIOCHE, ARCHI }) do amebots.etat.bot(amebots.e, n).present = true end
	b.pos = { x = 2, y = 9, z = 0 }
	return b
end

T.describe("entrepôt commun (corps/coffre.lua)", function()
	T.it("posé par un bot, ouvert à tous les bots : déposer, prendre, rien ne se perd", function()
		local b = entrepot(ARCHI)
		b.sacs[PIOCHE] = inventaire({ "default:cobble 5" })
		T.eq(amebots.coffre.deplacer(PIOCHE, b.pos, "deposer", "default:cobble", 99), 5)
		T.eq(b.coffre:compte("default:cobble"), 25)
		T.eq(b.sacs[PIOCHE]:compte("default:cobble"), 0)
		T.eq(amebots.coffre.deplacer(SILLON, b.pos, "prendre", "farming:bread", 2), 2)
		T.eq(b.coffre:compte("farming:bread"), 1)
		T.eq(b.sacs[SILLON]:compte("farming:bread"), 2)
	end)

	T.it("coffre d'un humain désigné comme entrepôt : ignoré, et refusé par les garde-fous (grave)", function()
		local b = entrepot("alice")
		T.eq(amebots.coffre.position(), nil)
		T.eq(next(amebots.coffre.contenu()), nil)
		local ok, _, gravite = amebots.garde.verifier(PIOCHE, "inventaire", b.pos)
		T.eq(ok, false)
		T.eq(gravite, "grave")
	end)

	T.it("les fournitures d'Archi n'entrent jamais à l'entrepôt ; ses déblais, si", function()
		local b = entrepot(ARCHI)
		b.sacs[ARCHI] = inventaire({ "default:brick 50", "default:dirt 30" })
		amebots.stockage:set_string("fournitures", core.write_json({ [ARCHI] = { ["default:brick"] = 50 } }))
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs
		local r = defs.coffre.executer(ARCHI, { operation = "deposer", objet = "default:brick" }, function() end)
		T.eq(r.ok, false)
		T.contains(r.resume, "fournitures")
		r = defs.coffre.executer(ARCHI, { operation = "deposer", objet = "default:dirt" }, function() end)
		T.eq(r.ok, true, r.resume)
	end)

	T.it("annulation : le bloc creusé revient, son objet repart du sac ; le bloc posé y retourne", function()
		local b = entrepot(ARCHI)
		b.sacs[ARCHI] = inventaire({ "default:cobble 11" })
		core.set_node = function(_, n) b.noeud = n.name end
		core.serialize = function() return nil end
		core.get_meta = function() return { to_table = function() return { fields = {}, inventory = {} } end,
			get_inventory = function() return b.coffre end } end
		local inv = amebots.actions.inventaire
		local function creuser(recu, rendu, avant, apres)
			b.noeud = avant
			local e = amebots.annulation.noter(ARCHI, b.pos, 1, "creuser")
			b.noeud = apres
			amebots.annulation.completer(ARCHI, e, recu, rendu)
		end
		creuser({ ["default:cobble"] = 1 }, nil, "default:stone", "air")
		creuser(nil, { ["default:cobble"] = 1 }, "air", "default:cobble") -- puis il l'a posé là
		b.sacs[ARCHI] = inventaire({ "default:cobble 10" })
		local faits, _, manquants = amebots.annulation.annuler(ARCHI, 0)
		T.eq(faits .. "/" .. manquants, "2/0")
		T.eq(b.noeud, "default:stone")
		T.eq(inv.porte(ARCHI, "default:cobble"), 10, "ni un de plus, ni un de moins")
		-- déjà employé : le bloc revient quand même, et on le sait
		creuser({ ["default:cobble"] = 12 }, nil, "default:stone", "air")
		T.eq(select(3, amebots.annulation.annuler(ARCHI, 0)), 2)
		T.eq(inv.porte(ARCHI, "default:cobble"), 0)
	end)

	T.it("annulation : un coffre plein n'est jamais défait (son contenu serait perdu)", function()
		local b = entrepot(ARCHI)
		local remis = 0
		core.set_node = function() remis = remis + 1 end
		core.serialize = function() return nil end
		core.get_meta = function() return { to_table = function() return { fields = {}, inventory = {} } end,
			get_inventory = function() return b.coffre end } end
		b.noeud = "air"
		local e = amebots.annulation.noter(ARCHI, b.pos, 1, "placer")
		b.noeud = "default:chest_locked"
		amebots.annulation.completer(ARCHI, e)
		local faits, laisses = amebots.annulation.annuler(ARCHI, 0)
		T.eq(faits, 0)
		T.eq(laisses, 1)
		T.eq(remis, 0)
	end)

	T.it("blessé près du garde-manger : il se sert et guérit ; loin, non", function()
		local b = entrepot(ARCHI)
		amebots.etat.bot(amebots.e, PIOCHE).pv = 6
		local obj = { _pos = { x = 30, y = 9, z = 30 }, get_pos = function(o) return o._pos end }
		amebots.presence.entite.objet = function() return obj end
		amebots.sante.pas(PIOCHE, obj, 0.5)
		T.eq(amebots.sante.pv(PIOCHE), 6)
		obj._pos = { x = 0, y = 9, z = 0 }
		amebots.sante.pas(PIOCHE, obj, 0.5)
		T.eq(amebots.sante.pv(PIOCHE), 11, "un pain : 5 points")
		T.eq(b.coffre:compte("farming:bread"), 2)
		amebots.sante.pas(PIOCHE, obj, 0.5)
		T.eq(b.coffre:compte("farming:bread"), 2, "au-dessus du seuil : il ne vide pas le garde-manger")
	end)

	T.it("Sillon nourrit un blessé avec ce qu'il porte ; jamais au-delà de 20", function()
		local b = entrepot(ARCHI)
		b.sacs[SILLON] = inventaire({ "farming:bread 2" })
		amebots.etat.bot(amebots.e, PIOCHE).pv = 18
		T.ok(amebots.sante.nourrir(SILLON, PIOCHE, "farming:bread"))
		T.eq(amebots.sante.pv(PIOCHE), 20)
		T.eq(b.sacs[SILLON]:compte("farming:bread"), 1)
		T.eq(amebots.sante.nourrir(SILLON, PIOCHE, "default:cobble"), false, "ce qui ne se mange pas")
	end)
end)

T.describe("garde-fous de la ferme", function()
	-- Zone de ferme en x 10..30, cueillette en x -30..-10 ; un seul nœud sous contrôle.
	local function banc(noeud)
		T.env({ settings = REGLAGES })
		core.get_node = function() return { name = noeud } end
		core.get_node_or_nil = core.get_node
		core.get_meta = function() return { get_string = function() return "" end,
			get_inventory = function() return { get_lists = function() return {} end } end,
			to_table = function() return { fields = {}, inventory = {} } end } end
		core.is_protected = function() return false end
		core.registered_nodes["default:grass_3"] = { walkable = false, buildable_to = true, groups = { flora = 1 } }
		core.registered_nodes["default:dirt_with_grass"] = { walkable = true, groups = { soil = 1, crumbly = 3 },
			soil = { dry = "farming:soil", wet = "farming:soil_wet", base = "default:dirt" } }
		core.registered_nodes["default:water_source"] = { liquidtype = "source", groups = { water = 3 } }
		core.registered_items["bucket:bucket_water"] = { groups = {} }
		core.registered_items["bucket:bucket_lava"] = { groups = {} }
		core.registered_nodes.air.buildable_to = true
		amebots.zones.humain_proche = function() return false end
		local f = amebots.fiches.par_nom[SILLON]
		amebots.zones.ouvrir(f, "ferme", { x = 10, y = 0, z = 0 }, { x = 30, y = 15, z = 20 }, {}, "t")
		amebots.zones.ouvrir(f, "cueillette", { x = -30, y = 5, z = 0 }, { x = -10, y = 12, z = 20 }, {}, "t")
		amebots.etat.bot(amebots.e, SILLON).present = true
	end
	local FERME, CUEILLETTE = { x = 20, y = 9, z = 10 }, { x = -20, y = 9, z = 10 }

	T.it("zone de cueillette : l'herbe oui ; le sol, une pose, non", function()
		banc("default:grass_3")
		T.ok(amebots.garde.verifier(SILLON, "creuser", CUEILLETTE))
		banc("default:dirt_with_grass")
		local ok, raison = amebots.garde.verifier(SILLON, "creuser", CUEILLETTE)
		T.eq(ok, false)
		T.contains(raison, "des plantes seulement")
		banc("air")
		T.eq(amebots.garde.verifier(SILLON, "placer", CUEILLETTE, "bucket:bucket_water", "default:water_source"), false)
	end)

	T.it("labourer : de la terre, dans une zone de ferme seulement", function()
		banc("default:dirt_with_grass")
		T.ok(amebots.garde.verifier(SILLON, "labourer", FERME))
		T.eq(amebots.garde.verifier(SILLON, "labourer", CUEILLETTE), false)
		banc("air")
		T.eq(amebots.garde.verifier(SILLON, "labourer", FERME), false)
	end)

	T.it("seau : l'eau d'un seau est vue comme de l'eau (jamais au bord de la zone) ; la lave reste interdite", function()
		banc("air")
		T.ok(amebots.garde.verifier(SILLON, "placer", FERME, "bucket:bucket_water", "default:water_source"))
		local ok, _, g = amebots.garde.verifier(SILLON, "placer", { x = 11, y = 9, z = 10 }, "bucket:bucket_water",
			"default:water_source")
		T.eq(ok, false)
		T.eq(g, "grave")
		ok, _, g = amebots.garde.verifier(SILLON, "placer", FERME, "bucket:bucket_lava", "default:lava_source")
		T.eq(ok, false)
		T.eq(g, "grave")
	end)

	T.it("puiser : une source d'eau, dans sa ferme", function()
		banc("default:water_source")
		T.ok(amebots.garde.verifier(SILLON, "puiser", FERME))
		banc("air")
		T.eq(amebots.garde.verifier(SILLON, "puiser", FERME), false)
	end)
end)
