-- Objets portés et utilisés (jalon J9b, docs/SPEC.md §3.8), garde-fou des sièges de télésiège, et place des outils dans
-- le prompt de chaque bot. Le vrai goops_rings, le vrai chair_lift : tests/integration (partie 9).
local T = ...

local REGLAGES = { amebots_territoire = "-48,-48,48,48" }
local TREUIL = "AmeBot-Inge2"
local ANNEAU, AUTRE, CLE = "goops_rings:celestial_ring2", "goops_rings:infernal_ring1", "goops_rings:activation_ring"

-- Un sac tenu par le test : { [objet] = nombre }.
local function env_sac(sac, reglages)
	local env = T.env({ settings = reglages or REGLAGES })
	env.auth[TREUIL] = env.auth[TREUIL] or { password = "x", privileges = { interact = true, shout = true } }
	local inv, communs = amebots.actions.inventaire, {}
	-- piles simulées : « nom » ou « nom 1 usure »
	_G.ItemStack = function(v)
		local nom, n, usure = tostring(v):match("^(%S+) ?(%d*) ?(%d*)$")
		local p = { nom = nom, n = tonumber(n) or 1, usure = tonumber(usure) or 0 }
		function p.take_item(q) q.n = q.n - 1; return ItemStack(q.nom .. " 1 " .. q.usure) end
		function p.to_string(q) return q.nom .. " " .. q.n .. " " .. q.usure end
		return p
	end
	local depot = {
		room_for_item = function() return sac.plein == nil end,
		add_item = function(_, _, p)
			sac[p.nom] = (sac[p.nom] or 0) + 1
			sac.usures[p.nom] = p.usure
		end,
		get_stack = function(_, _, objet) return ItemStack(objet .. " " .. sac[objet] .. " " .. (sac.usures[objet] or 0)) end,
		set_stack = function(_, _, objet, p) sac[objet] = p.n > 0 and p.n or nil end,
		remove_item = function(_, _, o) sac[o] = sac[o] > 1 and sac[o] - 1 or nil end,
	}
	sac.usures = sac.usures or {}
	inv.get = function() return depot end
	inv.sauver = function() end
	inv.porte = function(_, o) return sac[o] or 0 end
	inv.case_de = function(_, o) return sac[o] and o end
	inv.propres = function(_, o) return (sac[o] or 0) - (communs[o] or 0) end
	inv.noter_commun = function(_, o, n) communs[o] = (communs[o] or 0) + n end
	core.registered_items[ANNEAU] = { groups = { armor_ring = 2, goops_fx = 3 } }
	core.registered_items[AUTRE] = { groups = { armor_ring = 1, goops_fx = 1 } }
	core.registered_items[CLE] = {}
	core.get_item_group = function(n, g) return ((core.registered_items[n] or {}).groups or {})[g] or 0 end
	amebots.carnet.apprendre = function(_, o) sac.appris = o end
	amebots.carnet.sait = function(_, o) return sac.appris == o end
	return env, communs
end

T.describe("objets portés et utilisés (J9b)", function()
	_G.rings = { effects = { fly = { id = 3 } }, users = {} }

	T.it("porter, remplacer, enlever : rien ne se perd, rien ne se crée", function()
		local sac = { [ANNEAU] = 1, [AUTRE] = 1, ["default:stone"] = 1 }
		env_sac(sac)
		local o = amebots.objets
		T.eq(o.equiper(TREUIL, "default:stone"), nil, "une pierre ne se porte pas")
		T.ok(o.equiper(TREUIL, AUTRE))
		T.eq(sac[AUTRE], nil)
		T.ok(o.equiper(TREUIL, ANNEAU))
		T.eq(sac[AUTRE], 1, "l'ancien revient au sac")
		T.eq(#o.portes(TREUIL), 1)
		sac.plein = true
		T.eq(o.enlever(TREUIL, ANNEAU), nil, "sac plein")
		T.eq(#o.portes(TREUIL), 1, "il le garde sur lui")
		sac.plein = nil
		T.ok(o.enlever(TREUIL, ANNEAU))
		T.eq(sac[ANNEAU], 1)
		T.eq(o.enlever(TREUIL, ANNEAU), nil)
	end)

	T.it("sac plein : l'ancien ne disparaît pas ; l'usure revient avec l'objet", function()
		local sac = { [ANNEAU] = 1, [AUTRE] = 1, usures = { [ANNEAU] = 4000 } }
		env_sac(sac)
		local o = amebots.objets
		o.equiper(TREUIL, AUTRE)
		sac.plein = true
		T.eq(o.equiper(TREUIL, ANNEAU), nil)
		T.eq(sac[ANNEAU], 1, "le nouveau reste au sac")
		T.eq(o.portes(TREUIL)[1].objet, AUTRE, "l'ancien reste sur lui")
		sac.plein = nil
		o.equiper(TREUIL, ANNEAU)
		sac.usures[ANNEAU] = nil
		o.enlever(TREUIL, ANNEAU)
		T.eq(sac.usures[ANNEAU], 4000, "pas de réparation gratuite")
	end)

	T.it("un objet commun porté puis enlevé reste commun (il ne se donne pas à un joueur)", function()
		local sac = { [ANNEAU] = 1 }
		local _, communs = env_sac(sac)
		communs[ANNEAU] = 1
		amebots.objets.equiper(TREUIL, ANNEAU)
		communs[ANNEAU] = nil -- le compte suit ce qu'il a dans le sac
		amebots.objets.enlever(TREUIL, ANNEAU)
		T.eq(communs[ANNEAU], 1)
	end)

	T.it("l'effet dure ce que dit le mod, puis se repose ; jamais de privilège", function()
		local sac = { [ANNEAU] = 1, [CLE] = 1 }
		local env = env_sac(sac, { amebots_territoire = "-48,-48,48,48", rings_dur = "10", rings_cooldown = "5" })
		local o, d = amebots.objets, amebots.deplacement
		T.eq(o.utiliser(TREUIL, CLE), nil, "rien sur lui : rien ne se passe")
		o.equiper(TREUIL, ANNEAU)
		T.eq(o.reprendre_vol(TREUIL), nil, "il n'a encore rien compris")
		T.eq(d.mode(TREUIL, "vol"), "marche")
		T.contains(o.utiliser(TREUIL, CLE), "20 secondes") -- niveau 2 : deux fois dix
		T.eq(d.mode(TREUIL, "noclip"), "vol", "il vole, il ne traverse pas la roche")
		T.eq(d.mode(TREUIL, "marche"), "marche")
		T.eq(core.get_player_privs(TREUIL).fly, nil)
		T.eq(next(_G.rings.users), nil, "le mod n'est pas appelé")
		env:step(21)
		T.eq(o.vole(TREUIL), nil)
		T.eq(d.mode(TREUIL, "vol"), "marche")
		T.eq(o.reprendre_vol(TREUIL), "attendre", "il se repose encore")
		env:step(5)
		T.eq(o.reprendre_vol(TREUIL), true, "il a compris : il recommence de lui-même")
	end)

	T.it("un autre objet du même genre, ou sans le mod : rien", function()
		local sac = { [AUTRE] = 1, [CLE] = 1 }
		env_sac(sac)
		amebots.objets.equiper(TREUIL, AUTRE)
		T.eq(amebots.objets.utiliser(TREUIL, CLE), nil)
		sac[ANNEAU] = 1
		amebots.objets.equiper(TREUIL, ANNEAU)
		_G.rings = nil
		T.eq(amebots.objets.utiliser(TREUIL, CLE), nil)
		T.eq(amebots.objets.vole(TREUIL), nil)
	end)

	T.it("manger, seulement si on a mal", function()
		env_sac({ ["default:apple"] = 2 })
		T.eq(amebots.objets.utiliser(TREUIL, "default:apple"), nil)
		amebots.etat.bot(amebots.e, TREUIL).pv = 12
		T.contains(amebots.objets.utiliser(TREUIL, "default:apple"), "14/20")
		T.eq(amebots.objets.utiliser(TREUIL, "default:stone"), nil)
	end)
	_G.rings = nil
end)

T.describe("sièges de télésiège : garde.verifier_siege (J9b)", function()
	T.it("les siens seulement, vides, dans sa zone, loin des humains", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		env:command("amelaye", "amebots", "invoquer Treuil")
		env:step(2)
		local g, roue = amebots.garde, { x = 1, y = 12, z = 1 }
		local a_lui, zone, proche = true, { bot = TREUIL }, false
		amebots.machines.a_lui = function() return a_lui end
		amebots.zones.zone_de_travail = function() return zone end
		amebots.zones.humain_proche = function() return proche, "alice" end
		local function essai(op, s)
			local ok, _, gravite = g.verifier_siege(TREUIL, op, s)
			amebots.etat.reprendre(amebots.e, TREUIL, "ADMIN") -- trois refus graves : la quarantaine, sinon
			return ok, gravite
		end
		local s = { pos = { x = 5, y = 12, z = 1 }, roue = roue }
		T.ok(essai("poser", s))
		T.ok(essai("reprendre", s))
		-- s'asseoir : sur sa ligne, ou celle du collègue qui le lui a demandé ; jamais celle d'un humain
		T.ok(essai("monter", s))
		T.eq(select(2, essai("monter", { pos = s.pos, roue = roue, hote = "alice" })), "grave")
		T.eq(essai("monter", { pos = s.pos, roue = roue, hote = "AmeBot-Inge1" }), false, "pas la zone de cet hôte")
		T.eq(essai("monter", { pos = s.pos, roue = roue, passager = "alice" }), false, "la place est prise")
		T.eq(select(2, essai("frapper", s)), "grave")
		T.eq(essai("reprendre", { pos = s.pos, roue = roue, passager = "alice" }), false, "quelqu'un est assis")
		T.eq(select(2, essai("reprendre", { pos = s.pos })), "grave", "un siège sans roue connue")
		T.eq(select(2, essai("poser", { pos = { x = 90, y = 12, z = 1 }, roue = roue })), "grave", "hors du territoire")
		a_lui = false
		T.eq(select(2, essai("reprendre", s)), "grave", "la ligne d'un autre")
		a_lui, zone = true, { bot = "AmeBot-Inge1" }
		T.eq(essai("reprendre", s), false, "la zone d'un collègue")
		zone, proche = { bot = TREUIL }, true
		T.eq(select(2, essai("poser", s)), "grave", "trop près de chez alice")
	end)
end)

T.describe("place des outils dans le prompt, tous les mods présents", function()
	-- (constaté au J9b : deux outils communs de plus, et le dernier outil de Sillon et d'Inge aurait été coupé)
	T.it("le catalogue de chaque bot tient dans son budget", function()
		T.env({ settings = REGLAGES })
		local budget = amebots.esprit.prompt.BUDGET
		local familles = {}
		for _, n in ipairs({ "communs", "savoir", "collab", "bois", "construction", "conception", "machines", "mine",
			"digtron", "ferme", "elevage", "telesieges", "rail", "enceinte", "routes", "aeroport", "voyage", "cheffe",
			"terrassement", "ville" }) do
			familles[n] = dofile(T.Mock.ROOT .. "/outils/" .. n .. ".lua")
		end
		familles.feux = familles.routes.feux
		familles.voirie = familles.ville.voirie -- jamais en même temps que concevoir_ville, plus court que lui et paver
		for _, f in ipairs(amebots.fiches.liste) do
			local voulus, taille = {}, 0
			for _, o in ipairs(f.outils) do voulus[o] = true end
			if voulus.donner then taille = #familles.collab.dons.defs.donner.ligne + 1 end
			for n, m in pairs(familles) do
				local commun = n == "communs" or n == "savoir" or n == "collab" or n == "bois" or n == "terrassement"
					or n == "ville"
				for _, o in ipairs(m.liste) do
					if commun or voulus[o] then taille = taille + #m.defs[o].ligne + 1 end
				end
			end
			local max = f.modele == "grand" and budget.outils_grand or budget.outils
			T.ok(taille <= max, ("%s : %d octets d'outils, %d au plus"):format(f.surnom, taille, max))
		end
	end)
end)
