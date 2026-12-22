-- Travaux de mine (jalon J7) : géométrie (plans/mine.lua, logique pure) et l'étape « miner » des tâches (corps
-- simulé) — vrai outil, vrai temps, lave bouchée avant, gravier qui tombe, plafond horaire. Le vrai moteur :
-- tests/integration (mine de Pioche).
local T = ...
local ROOT = T.ROOT or "."
local mine = dofile(ROOT .. "/plans/mine.lua")

local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end

T.describe("mine : géométrie", function()
	T.it("escalier droit : 3 blocs de haut par marche, du haut vers le bas, jamais sous les pieds", function()
		local r = mine.escalier({ x = 0, y = 10, z = 0 }, "nord", 5, "escalier_droit")
		T.eq(#r.etapes, 16, "15 blocs, puis descendre sur la dernière marche")
		T.eq(r.etapes[16].op, "passer")
		T.eq(cle(r.etapes[16].pos), "0,5,5")
		T.eq(#r.chemin, 6, "le départ et 5 marches")
		T.eq(cle(r.chemin[6]), "0,5,5")
		for _, e in ipairs(r.etapes) do
			T.ok(e.op == "passer" or not (e.pos.x == e.depuis.x and e.pos.z == e.depuis.z and e.pos.y < e.depuis.y),
				"jamais un bloc sous les pieds du bot : " .. cle(e.pos))
		end
		T.eq(cle(r.etapes[1].pos), "0,11,1", "d'abord le haut de la première marche")
		T.eq(cle(r.etapes[3].pos), "0,9,1")
		T.ok(mine.escalier({ x = 0, y = 10, z = 0 }, "nord", 12) == nil, "la cible doit être plus bas")
		T.eq(#mine.escalier({ x = 0, y = 100, z = 0 }, "est", -100).chemin, mine.MARCHES_MAX + 1, "32 marches au plus")
	end)

	T.it("colimaçon : tourne toutes les 2 marches autour d'un pilier, dans un carré de 3 × 3", function()
		local r = mine.escalier({ x = 0, y = 20, z = 0 }, "nord", 4, "colimacon")
		local xs, zs = {}, {}
		for _, p in ipairs(r.chemin) do xs[p.x], zs[p.z] = true, true end
		local nx, nz = 0, 0
		for _ in pairs(xs) do nx = nx + 1 end
		for _ in pairs(zs) do nz = nz + 1 end
		T.ok(nx <= 3 and nz <= 3, "dans un carré de 3 × 3")
		for _, e in ipairs(r.etapes) do T.ok(not (e.pos.x == 1 and e.pos.z == 1), "le pilier reste") end
	end)

	T.it("galerie : section, longueur bornée, une torche au sol tous les 8 blocs, le bot creuse depuis l'arrière",
		function()
			local r = mine.galerie({ x = 0, y = 0, z = 0 }, "est", 16, "3x3")
			local minage = 0
			for _, e in ipairs(r.etapes) do if e.op == "miner" then minage = minage + 1 end end
			T.eq(minage, 16 * 9)
			T.eq(#r.torches, 2)
			T.eq(r.torches[1].x, 8)
			T.eq(r.torches[1].y, 0, "sur le sol")
			for _, e in ipairs(r.etapes) do
				if e.op == "placer" then T.ok(e.facultatif and e.param2 == mine.SOL and e.nom == mine.TORCHE) end
				if e.op == "miner" then T.eq(e.depuis.x, e.pos.x - 1, "depuis la tranche d'avant") end
			end
			T.eq(#mine.galerie({ x = 0, y = 0, z = 0 }, "sud", 999, "1x2").etapes, 32 * 2 + 4, "32 blocs au plus")
			T.ok(mine.galerie({ x = 0, y = 0, z = 0 }, "haut", 4) == nil, "pas de galerie vers le haut ou le bas")
		end)

	T.it("prospecter : seulement les minerais qui touchent l'air ; jamais à travers la roche", function()
		local monde = {}
		for x = -3, 3 do for y = -3, 3 do for z = -3, 3 do monde[cle({ x = x, y = y, z = z })] = "pierre" end end end
		monde["0,0,0"] = "air"
		monde["1,0,0"] = "fer"       -- touche l'air
		monde["3,0,0"] = "fer"       -- enfoui
		monde["0,-2,0"] = "charbon"  -- enfoui (sous la pierre)
		local function lire(p) return monde[cle(p)] or "pierre" end
		local r = mine.visibles({ x = 0, y = 0, z = 0 }, 4, lire, function(n) return n == "fer" or n == "charbon" end,
			function(p) return lire(p) == "air" end)
		T.eq(#r, 1)
		T.eq(r[1].nom, "fer")
		T.eq(r[1].n, 1, "le fer enfoui n'est pas compté")
		T.eq(cle(r[1].plus_proche), "1,0,0")
	end)

	T.it("un minerai au bord d'une grotte fermée n'est pas vu depuis la galerie ; la roche percée, il l'est", function()
		local monde = { ["3,0,0"] = "fer", ["2,0,0"] = "air", ["0,0,3"] = "fer" }
		for z = -4, 2 do monde["0,0," .. z] = "air" end -- la galerie ; la grotte fermée est en (2, 0, 0)
		local function lire(p) return monde[cle(p)] or "pierre" end
		local function vus()
			return mine.visibles({ x = 0, y = 0, z = 0 }, 6, lire, function(n) return n == "fer" end,
				function(p) return lire(p) == "air" end)
		end
		T.eq(vus()[1].n, 1, "seulement celui du bout de la galerie")
		T.eq(cle(vus()[1].plus_proche), "0,0,3")
		monde["1,0,0"] = "air"
		T.eq(vus()[1].n, 2)
	end)

	T.it("éclairer : cases sombres sur un sol, à 6 blocs au moins les unes des autres, 6 au plus", function()
		local function lire(p) return p.y == 0 and "air" or "pierre" end
		local places = mine.eclairage({ x = 0, y = 0, z = 0 }, lire, function(p) return p.y == -1 end,
			function() return 0 end, 6)
		T.eq(#places, 6)
		for i = 1, #places do
			for j = i + 1, #places do
				local a, b = places[i], places[j]
				T.ok((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 >= 36, "espacées")
			end
		end
		T.eq(#mine.eclairage({ x = 0, y = 0, z = 0 }, lire, function(p) return p.y == -1 end, function() return 14 end), 0,
			"assez clair : rien")
	end)
end)

-- Banc : un bot immobile à (0, 0, 0), un monde en table, outils et temps sous contrôle.
local function banc(outil)
	T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
	amebots.cfg.minage_heure = 3 -- (le réglage est borné à 100 au moins)
	local b = { monde = {}, poses = {}, creuses = {}, temps = 0 }
	core.get_us_time = function() return math.floor(b.temps * 1e6) end
	local function lire(p) return { name = b.monde[cle(p)] or "default:stone" } end
	core.get_node_or_nil, core.get_node = lire, lire
	core.registered_nodes["default:stone"] = { walkable = true, groups = { cracky = 3 } }
	core.registered_nodes["default:cobble"] = { walkable = true, is_ground_content = false, groups = { cracky = 3 } }
	core.registered_nodes["default:gravel"] = { walkable = true, groups = { crumbly = 2, falling_node = 1 } }
	core.registered_nodes["default:lava_source"] = { walkable = false, liquidtype = "source", groups = { lava = 3 } }
	core.registered_nodes.air.walkable = false
	amebots.presence.entite.objet = function() return { get_pos = function() return { x = 0, y = 0, z = 0 } end } end
	amebots.deplacement.aller = function(_, _, _, rappel) rappel(true); return true end
	amebots.actions.meilleur_outil = function()
		return outil and { index = 3, temps = outil } or nil, "default:pick_stone"
	end
	amebots.actions.creuser = function(_, pos, index)
		b.creuses[#b.creuses + 1] = cle(pos) .. "@" .. tostring(index)
		b.monde[cle(pos)] = "air"
		return true
	end
	amebots.actions.placer = function(_, pos, nom)
		b.poses[#b.poses + 1] = nom .. "@" .. cle(pos)
		b.monde[cle(pos)] = nom
		return true
	end
	local inv = amebots.actions.inventaire.get("AmeBot-Miner1")
	inv:set_stack("main", 1, ItemStack("default:cobble 10"))
	function b.lancer(etapes)
		amebots.taches.lancer("AmeBot-Miner1", "test", etapes, function(ok, raison) b.fin, b.raison = ok, raison end)
	end
	function b.avancer(secondes)
		for _ = 1, math.floor(secondes * 4) do
			b.temps = b.temps + 0.25
			amebots.taches.pas(0.25)
		end
	end
	return b
end

T.describe("mine : l'étape miner (corps simulé)", function()
	T.it("vrai temps de minage avec le meilleur outil : rien avant, le bloc ensuite", function()
		local b = banc(3)
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(2)
		T.eq(#b.creuses, 0, "2 s pour un bloc de 3 s : pas encore")
		b.avancer(2)
		T.eq(b.creuses[1], "1,0,0@3", "creusé, l'outil de la case 3 en main")
		T.eq(b.fin, true)
	end)

	T.it("lave à côté : bouchée avec du pavé AVANT de creuser ; jamais dans la galerie", function()
		local b = banc(0.5)
		b.monde["1,1,0"] = "default:lava_source"
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(3)
		T.eq(b.poses[1], "default:cobble@1,1,0")
		T.eq(b.creuses[1], "1,0,0@3")
		T.eq(b.fin, true)
	end)

	T.it("lave et rien pour la boucher : la tâche s'arrête, rien n'est creusé", function()
		local b = banc(0.5)
		amebots.actions.inventaire.get("AmeBot-Miner1"):set_stack("main", 1, ItemStack(""))
		b.monde["2,0,0"] = "default:lava_source"
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(2)
		T.eq(b.fin, false)
		T.contains(core.get_translated_string("fr", b.raison), "rien pour la boucher")
		T.eq(#b.creuses, 0)
	end)

	T.it("pas l'outil qu'il faut : la tâche s'arrête et dit lequel", function()
		local b = banc(nil)
		core.registered_items["default:pick_stone"] = { description = "Pioche en pierre" }
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(1)
		T.eq(b.fin, false)
		T.contains(core.get_translated_string("fr", b.raison), "il te faut au moins Pioche en pierre")
	end)

	T.it("gravier au-dessus : il tombe dans le trou, le bot attend et recreuse", function()
		local b = banc(0.25)
		b.monde["1,1,0"] = "default:gravel"
		local creuser = amebots.actions.creuser
		amebots.actions.creuser = function(...) -- comme le moteur : au même instant, le gravier devient une entité
			b.monde["1,1,0"] = "air"
			return creuser(...)
		end
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(0.5)
		T.eq(#b.creuses, 1)
		T.eq(b.fin, nil, "il attend ce qui tombe")
		b.monde["1,0,0"] = "default:gravel" -- tombé
		b.avancer(3)
		T.eq(#b.creuses, 2, "recreusé")
		T.eq(b.fin, true)
	end)

	T.it("terrain jamais généré : demandé au moteur, attendu, puis creusé ; jamais creusé à côté de l'inconnu", function()
		local b = banc(0.25)
		b.monde["2,1,1"] = "ignore" -- un coin du voisinage du bloc
		local demandes = 0
		core.emerge_area = function() demandes = demandes + 1 end
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(5)
		T.eq(#b.creuses, 0)
		T.eq(demandes, 1, "une seule demande")
		b.monde["2,1,1"] = nil -- généré
		b.avancer(2)
		T.eq(b.fin, true)
		b.fin, b.monde["2,1,1"] = nil, "ignore"
		b.monde["1,0,0"] = nil
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } } })
		b.avancer(32)
		T.eq(b.fin, false, "le moteur ne répond pas : la tâche s'arrête")
	end)

	T.it("remonter : passage bouché, la tâche s'arrête au premier refus (pas de quarantaine)", function()
		local b = banc(0.25)
		local essais = 0
		amebots.deplacement.aller = function() essais = essais + 1; return false, "pas de chemin" end
		local etapes = {}
		for i = 1, 12 do etapes[i] = { op = "passer", pos = { x = 20 + i, y = 0, z = 0 } } end
		b.lancer(etapes)
		b.avancer(5)
		T.eq(b.fin, false)
		T.eq(essais, 1)
		T.contains(core.get_translated_string("fr", b.raison), "le passage est bouché")
	end)

	T.it("plafond horaire de minage (amebots_minage_heure) : au-delà, la tâche s'arrête", function()
		local b = banc(0.25)
		local etapes = {}
		for _, p in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 } }) do -- tous à portée
			etapes[#etapes + 1] = { op = "miner", pos = { x = p[1], y = 0, z = p[2] } }
		end
		b.lancer(etapes)
		b.avancer(10)
		T.eq(#b.creuses, 3)
		T.eq(b.fin, false)
		T.contains(core.get_translated_string("fr", b.raison), "assez creusé pour cette heure")
	end)

	T.it("torche facultative qui manque : notée, la tâche finit sans refus", function()
		local b = banc(0.25)
		b.lancer({ { op = "miner", pos = { x = 1, y = 0, z = 0 } },
			{ op = "placer", pos = { x = 1, y = 0, z = 0 }, nom = "default:torch", param2 = 1, facultatif = true } })
		b.avancer(3)
		T.eq(b.fin, true)
		T.eq(#b.poses, 0)
	end)
end)

T.describe("mine : outils, zones", function()
	local REGLAGES = { amebots_territoire = "-200,-200,200,200", amebots_admins = "amelaye",
		amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake" }
	local PIOCHE, ARCHI = "AmeBot-Miner1", "AmeBot-Builder1"

	T.it("meilleur outil : le plus rapide du sac ; aucun ne suffit -> le plus modeste qui suffirait", function()
		T.env({ settings = REGLAGES })
		local function outil(nom, times, maxlevel)
			local d = { description = nom, tool_capabilities = { groupcaps = { cracky = { times = times,
				maxlevel = maxlevel } } } }
			core.registered_items[nom], core.registered_tools[nom] = d, d
		end
		outil("default:pick_wood", { [3] = 1.6 }, 1)
		outil("default:pick_stone", { [2] = 2.0, [3] = 1.0 }, 1)
		outil("default:pick_diamond", { [1] = 2.0, [2] = 1.0, [3] = 0.5 }, 3)
		core.registered_items[""] = { tool_capabilities = { groupcaps = { crumbly = { times = { [3] = 1.5 } } } } }
		core.registered_nodes["default:stone"] = { groups = { cracky = 3 } }
		core.registered_nodes["default:stone_with_iron"] = { groups = { cracky = 2 } }
		local inv = amebots.actions.inventaire.get(PIOCHE)
		inv:set_stack("main", 1, ItemStack("default:cobble 5"))
		inv:set_stack("main", 2, ItemStack("default:pick_wood"))
		local o, besoin = amebots.actions.meilleur_outil(PIOCHE, "default:stone_with_iron")
		T.ok(o == nil)
		T.eq(besoin, "default:pick_stone", "le plus modeste qui creuse le fer (pas le diamant)")
		T.eq(amebots.actions.meilleur_outil(PIOCHE, "default:stone").index, 2)
		inv:set_stack("main", 3, ItemStack("default:pick_stone"))
		local r = amebots.actions.meilleur_outil(PIOCHE, "default:stone")
		T.eq(r.index, 3, "la pioche en pierre est plus rapide")
		T.eq(r.temps, 1.0)
	end)

	T.it("ouvrir_zone : une mine pour Pioche (jusqu'au fond, repère) ; pas de mine pour Archi ; fermer la sienne seule",
		function()
			T.env({ settings = REGLAGES })
			local defs = amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs
			local r = defs.ouvrir_zone.executer(PIOCHE, { type = "mine", lieu = { x = 50, y = 10, z = 50 }, largeur = 16,
				profondeur = 16 })
			T.ok(r.ok, tostring(r.resume))
			local id = tonumber(r.resume:match("zone n° (%d+)"))
			local z = amebots.zones.zones()[tostring(id)]
			T.ok(z.type == "mine" and z.bot == PIOCHE and z.p1.y < -30000 and z.p2.y == 18, "jusqu'au fond du monde")
			T.ok(amebots.zones.reperes()["mine:" .. id] ~= nil, "repère « mine:" .. id .. " »")
			local archi = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs
			r = archi.ouvrir_zone.executer(ARCHI, { type = "mine", lieu = { x = -50, y = 10, z = -50 }, largeur = 16,
				profondeur = 16 })
			T.ok(not r.ok)
			T.contains(r.resume, "pas pour toi")
			T.ok(not archi.fermer_zone.executer(ARCHI, { zone = id }).ok, "la zone d'un autre bot")
			T.ok(defs.fermer_zone.executer(PIOCHE, { zone = id }).ok)
			T.ok(amebots.zones.zones()[tostring(id)] == nil and amebots.zones.reperes()["mine:" .. id] == nil)
		end)
end)


T.describe("mine : fonte (corps/four.lua, logique pure)", function()
	_G.amebots = _G.amebots or {}
	local four = dofile(ROOT .. "/corps/four.lua")

	T.it("combustible : ce qu'il faut pour n cuissons", function()
		T.eq(four.besoin(10, 3, 40), 1, "10 lingots de fer : un charbon")
		T.eq(four.besoin(30, 3, 40), 3)
		T.eq(four.besoin(1, 3, 7), 1)
		T.eq(four.besoin(5, 3, 0), math.huge, "ne brûle pas")
	end)

	T.it("combustible choisi : celui qui suffit en gaspillant le moins ; sinon le plus durable en tout", function()
		local sac = { { nom = "default:wood", n = 20, brule = 7 }, { nom = "default:coal_lump", n = 4, brule = 40 },
			{ nom = "default:coalblock", n = 1, brule = 370 } }
		local nom, k = four.choisir_combustible(sac, 10, 3) -- 30 s : 5 planches (35), 1 charbon (40), 1 bloc (370)
		T.eq(nom, "default:wood")
		T.eq(k, 5)
		nom, k = four.choisir_combustible(sac, 12, 3) -- 36 s : 6 planches (42) ou 1 charbon (40)
		T.eq(nom, "default:coal_lump")
		T.eq(k, 1)
		nom, k = four.choisir_combustible({ { nom = "default:wood", n = 2, brule = 7 },
			{ nom = "default:stick", n = 3, brule = 1 } }, 99, 3)
		T.eq(nom, "default:wood", "rien ne suffit : le plus durable")
		T.eq(k, 2)
		T.ok(four.choisir_combustible({}, 1, 3) == nil)
		local torches = { nom = "default:torch", n = 10, brule = 4, garde = true }
		nom, k = four.choisir_combustible({ torches, { nom = "default:coal_lump", n = 1, brule = 40 } }, 4, 3)
		T.eq(nom, "default:coal_lump", "jamais les torches tant qu'il y a autre chose, même au plus juste")
		T.eq(k, 1)
		nom, k = four.choisir_combustible({ torches }, 4, 3)
		T.eq(nom, "default:torch", "sinon, les torches")
		T.eq(k, 3)
	end)

	T.it("emplacement du four : à côté de sa place, libre, sur du solide, jamais la place d'un autre bot", function()
		local function lire(p)
			if p.y < 10 then return "default:dirt" end
			if p.x == 0 and p.z == -1 then return "default:tree" end
			return "air"
		end
		local function libre(n) return n == "air" end
		local function solide(n) return n == "default:dirt" end
		local p = four.emplacement({ x = 0, y = 10, z = 0 }, lire, libre, solide, { { x = 0, y = 10, z = 1 } })
		T.eq(p.x .. "," .. p.y .. "," .. p.z, "1,10,-1", "arbre devant, un bot derrière")
		T.ok(four.emplacement({ x = 0, y = 20, z = 0 }, lire, libre, solide, {}) == nil, "rien de solide dessous")
	end)
end)
