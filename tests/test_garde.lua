-- Garde-fous : géométrie et règles des zones (zones.lua), liste noire (garde.lua), disjoncteur (disjoncteur.lua).
-- Le comportement réel (areas, protector, poses, fouilles, sentinelle, annulation) : tests/integration.
local T = ...

local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye" }

T.describe("zones (logique pure)", function()
	local env = T.env({ settings = REGLAGES })
	local z = amebots.zones

	T.it("trier, dedans, chevauche, élargir", function()
		local a, b = z.trier({ x = 5, y = 1, z = -2 }, { x = -5, y = 9, z = 3 })
		T.eq(a.x, -5)
		T.eq(b.z, 3)
		T.ok(z.dedans({ x = 0, y = 5, z = 0 }, a, b))
		T.ok(not z.dedans({ x = 6, y = 5, z = 0 }, a, b))
		T.ok(z.chevauche(a, b, { x = 5, y = 9, z = 3 }, { x = 9, y = 12, z = 9 }), "coin commun")
		T.ok(not z.chevauche(a, b, { x = 6, y = 0, z = 0 }, { x = 9, y = 12, z = 9 }))
		local c, d = z.elargir(a, b, 12)
		T.eq(c.x, -17)
		T.eq(d.y, 21)
	end)

	T.it("tailles par type ; une mine n'a pas de hauteur maximale", function()
		T.ok(z.taille_ok("chantier", { x = 0, y = 0, z = 0 }, { x = 31, y = 31, z = 31 }))
		T.ok(not z.taille_ok("chantier", { x = 0, y = 0, z = 0 }, { x = 32, y = 5, z = 5 }))
		T.ok(z.taille_ok("atelier", { x = 0, y = 0, z = 0 }, { x = 31, y = 31, z = 31 }), "une usine et sa cheminée")
		T.ok(not z.taille_ok("atelier", { x = 0, y = 0, z = 0 }, { x = 5, y = 32, z = 5 }))
		T.ok(z.taille_ok("mine", { x = 0, y = -30000, z = 0 }, { x = 47, y = 10, z = 47 }))
		T.ok(not z.taille_ok("inconnu", { x = 0, y = 0, z = 0 }, { x = 1, y = 1, z = 1 }))
	end)

	T.it("types de zone de chaque bot, d'après ses outils", function()
		local function types(nom)
			local t = {}
			for k in pairs(z.types_du_bot(amebots.fiches.par_nom[nom])) do t[#t + 1] = k end
			table.sort(t)
			return table.concat(t, ",")
		end
		T.eq(types("AmeBot-Builder1"), "aeroport,base,bois,chantier,route,ville")
		T.eq(types("AmeBot-Inge1"), "atelier,base,bois")
		T.eq(types("AmeBot-Miner1"), "base,bois,mine")
		T.eq(types("AmeBot-Fermier1"), "base,bois,cueillette,ferme")
		T.eq(types("AmeBot-Inge2"), "base,bois,equipement,telesiege")
	end)
	T.ok(env)
end)

T.describe("liste noire de pose (docs/SPEC.md §10.1, contrôle 8)", function()
	T.env({ settings = REGLAGES })
	T.it("le feu est permis (décision du 2026-12-23)", function()
		T.ok(not amebots.garde.en_liste_noire("fire:permanent_flame"))
		T.ok(not amebots.garde.imposable("techage:lighter"))
	end)
	T.it("lave, corium, chernobylite, TNT, blocs de protection, contrôleur automatique de Digtron", function()
		for _, n in ipairs({ "default:lava_source", "default:lava_flowing", "technic:corium_source",
			"technic:chernobylite_block", "tnt:tnt", "protector:protect",
			"digtron:auto_controller" }) do
			T.ok(amebots.garde.en_liste_noire(n), n)
		end
	end)
	T.it("matériaux ordinaires acceptés", function()
		for _, n in ipairs({ "default:stone", "default:wood", "default:glass", "default:torch", "default:water_source" }) do
			T.ok(not amebots.garde.en_liste_noire(n), n)
		end
	end)
end)

T.describe("disjoncteur (docs/SPEC.md §10.7, point 1)", function()
	T.it("3 refus graves -> quarantaine, alerte ; seule l'admin la lève", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		env:command("amelaye", "amebots", "invoquer Pioche")
		env:step(2)
		for i = 1, 2 do amebots.disjoncteur.refus("AmeBot-Miner1", "grave", "test " .. i) end
		T.ok(amebots.etat.actif(amebots.e, "AmeBot-Miner1"), "encore actif après 2")
		amebots.disjoncteur.refus("AmeBot-Miner1", "grave", "test 3")
		T.ok(not amebots.etat.actif(amebots.e, "AmeBot-Miner1"), "quarantaine après 3")
		T.eq(#env:logs_matching("ALERTE AmeBot-Miner1 : QUARANTAINE", "action"), 1)
		T.eq(select(2, amebots.etat.reprendre(amebots.e, "AmeBot-Miner1", "CONFIANCE")), "quarantaine")
		T.ok(amebots.etat.reprendre(amebots.e, "AmeBot-Miner1", "ADMIN"))
	end)

	T.it("refus légers : il en faut 10 en 10 minutes", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		env:command("amelaye", "amebots", "invoquer Galène")
		env:step(2)
		for i = 1, 9 do amebots.disjoncteur.refus("AmeBot-Miner2", "leger", "léger " .. i) end
		T.ok(amebots.etat.actif(amebots.e, "AmeBot-Miner2"), "9 refus légers : encore actif")
		amebots.disjoncteur.refus("AmeBot-Miner2", "leger", "léger 10")
		T.ok(not amebots.etat.actif(amebots.e, "AmeBot-Miner2"), "10 : quarantaine")
	end)
end)

T.describe("journal d'annulation (docs/SPEC.md §10.4)", function()
	-- Le premier cycle de Digtron dans le vrai moteur a arrêté le serveur : core.serialize refuse les ItemStack.
	T.it("bloc avec un inventaire : les piles du moteur (userdata) sont gardées en texte", function()
		T.env({ settings = REGLAGES })
		local function pile(texte)
			local u = newproxy(true)
			getmetatable(u).__index = { to_string = function() return texte end }
			return u
		end
		local contenu = { main = { pile("default:cobble 12"), pile("") } }
		core.get_meta = function()
			return { to_table = function() return { fields = {}, inventory = contenu } end }
		end
		local recu
		core.serialize = function(t)
			for _, liste in pairs(t.inventory) do
				for _, p in ipairs(liste) do assert(type(p) == "string", "unsupported type: " .. type(p)) end
			end
			recu = t
			return "return {}"
		end
		local e = amebots.annulation.noter("AmeBot-Miner1", { x = 1, y = 2, z = 3 }, 1, "cycle")
		T.ok(e.meta, "métadonnées gardées")
		T.eq(recu.inventory.main[1], "default:cobble 12")
		-- rien dedans et aucun champ : rien à garder
		contenu = { main = { pile(""), pile("") } }
		T.eq(amebots.annulation.noter("AmeBot-Miner1", { x = 1, y = 2, z = 3 }, 1, "cycle").meta, nil)
	end)

	T.it("là où la carte dort, un bloc du bot reste le sien ; remplacé par un autre, il ne l'est plus (J10)", function()
		T.env({ settings = REGLAGES })
		local P, la, chargee = { x = 1, y = 2, z = 3 }, "default:dirt", true
		core.get_node = function() return { name = chargee and la or "ignore", param2 = 0 } end
		core.get_node_or_nil = function(pos) return chargee and core.get_node(pos) or nil end
		core.load_area = function() chargee = true end
		core.get_meta = function() return { to_table = function() return { fields = {}, inventory = {} } end } end
		local e = amebots.annulation.noter("AmeBot-Miner1", P, 1, "placer")
		la = "default:cobble"
		amebots.annulation.completer("AmeBot-Miner1", e)
		chargee = false
		T.eq(amebots.annulation.pose_par("AmeBot-Miner1", P), e, "relu avant de juger")
		la, chargee = "default:wood", false
		T.eq(amebots.annulation.pose_par("AmeBot-Miner1", P), nil, "quelqu'un l'a changé")
	end)
end)

T.describe("objets cachés de l'inventaire créatif", function()
	T.it("une pente d'un bloc permis et la peinture routière passent ; le reste, non (quarantaine du 2026-12-24)",
		function()
		T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		local function noeud(nom, cache)
			core.registered_nodes[nom] = { groups = { cracky = 3, not_in_creative_inventory = cache and 1 or nil } }
			core.registered_items[nom] = core.registered_nodes[nom]
		end
		_G.circular_saw = { known_nodes = { ["moretrees:spruce_planks"] = { "moretrees", "spruce_planks" },
			["secret:bloc"] = { "secret", "bloc" } } }
		noeud("moretrees:spruce_planks")
		noeud("moretrees:slope_spruce_planks_outer_half", true)
		noeud("secret:bloc", true)
		noeud("secret:slope_bloc", true)
		noeud("streets:mark_solid_white_stripe_on_asphalt", true)
		noeud("default:furnace_active", true)
		local g = amebots.garde
		T.ok(g.posable("moretrees:slope_spruce_planks_outer_half"))
		T.ok(g.posable("streets:mark_solid_white_stripe_on_asphalt"))
		T.ok(not g.posable("secret:slope_bloc"), "la pente d'un bloc caché reste cachée")
		T.ok(not g.posable("default:furnace_active"))
		T.ok(not g.posable("default:lava_source"))
		_G.circular_saw = nil
	end)
end)
