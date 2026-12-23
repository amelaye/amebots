-- Dons aux joueurs (jalon J8, SPEC §10.6) : générosité de la fiche, plafonds, jamais Archi, seulement ce que le bot a
-- gagné lui-même, seul le sac du joueur change.
local T = ...
local GALENE, ARCHI, PIOCHE = "AmeBot-Miner2", "AmeBot-Builder1", "AmeBot-Miner1"

local function banc(reglages)
	local r = { amebots_territoire = "-48,-48,48,48", amebots_mods_caches = "friandises" }
	for k, v in pairs(reglages or {}) do r[k] = v end
	T.env({ settings = r })
	local b = { joueurs = {}, refus = {} }
	amebots.presence.quarantaine = function() end
	amebots.presence.entite.objet = function() return { get_pos = function() return { x = 0, y = 9, z = 0 } end } end
	for _, n in ipairs({ GALENE, ARCHI, PIOCHE }) do amebots.etat.bot(amebots.e, n).present = true end
	for _, n in ipairs({ "default:diamond", "default:sword_steel", "currency:minegeld", "friandises:bonbon",
		"default:lava_source", "protector:protect", "farming:bowl" }) do
		core.registered_items[n] = { description = n, groups = {} }
	end
	function b.joueur(nom, x, cases)
		local inv = core.create_detached_inventory()
		inv:set_size("main", cases or 8)
		b.joueurs[nom] = { get_pos = function() return { x = x, y = 9, z = 0 } end,
			get_player_name = function() return nom end,
			get_inventory = function() return inv end, inv = inv }
		return inv
	end
	core.get_player_by_name = function(n) return b.joueurs[n] end
	core.get_connected_players = function()
		local t = {}
		for _, j in pairs(b.joueurs) do t[#t + 1] = j end
		return t
	end
	local compter = amebots.disjoncteur.refus
	amebots.disjoncteur.refus = function(bot, g, raison) b.refus[#b.refus + 1] = g; compter(bot, g, raison) end
	function b.sac(bot, pile) amebots.actions.inventaire.get(bot):add_item("main", pile) end
	function b.recu(nom, objet)
		local n = 0
		for _, p in ipairs(b.joueurs[nom].inv:get_list("main")) do
			if p:get_name() == objet then n = n + p:get_count() end
		end
		return n
	end
	return b
end

T.describe("dons aux joueurs", function()
	T.it("Galène offre : le sac d'alice reçoit, celui de Galène se vide, l'incident et le message le disent", function()
		local b = banc()
		b.joueur("alice", 3)
		b.sac(GALENE, "default:diamond 5")
		T.eq(amebots.dons.donner(GALENE, "alice", "default:diamond", 2), true)
		T.eq(b.recu("alice", "default:diamond"), 2)
		T.eq(amebots.actions.inventaire.porte(GALENE, "default:diamond"), 3)
		T.contains(amebots.disjoncteur.derniers(1)[1].quoi, "don : 2 × default:diamond à alice")
		T.eq(#b.refus, 0)
	end)

	T.it("Archi : l'outil n'est pas dans sa liste, et le refus est codé (grave), même si sa fiche changeait", function()
		local b = banc()
		b.joueur("alice", 1)
		b.sac(ARCHI, "default:diamond 5")
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs.donner, nil)
		T.ok(amebots.esprit.outils(amebots.fiches.par_nom[GALENE]).defs.donner)
		amebots.fiches.par_nom[ARCHI].generosite = "genereuse"
		T.eq(amebots.dons.donner(ARCHI, "alice", "default:diamond", 1), nil)
		T.eq(b.refus[1], "grave")
		T.eq(b.recu("alice", "default:diamond"), 0)
	end)

	T.it("jamais : arme, monnaie, protection, lave, mod caché (graves) ; un bol n'est pas un arc", function()
		local b = banc({ amebots_disjoncteur_graves = "20" })
		b.joueur("alice", 1)
		for _, o in ipairs({ "default:sword_steel", "currency:minegeld", "friandises:bonbon", "default:lava_source",
			"protector:protect", "inconnu:truc" }) do
			b.sac(GALENE, o .. " 1")
			T.eq(amebots.dons.donner(GALENE, "alice", o, 1), nil, o)
			T.eq(b.refus[#b.refus], "grave", o)
		end
		T.eq(amebots.dons.interdit("farming:bowl"), false)
	end)

	T.it("un modèle qui insiste sur un don interdit finit en quarantaine", function()
		local b = banc()
		b.joueur("alice", 1)
		b.sac(GALENE, "default:sword_steel 1")
		for _ = 1, 3 do amebots.dons.donner(GALENE, "alice", "default:sword_steel", 1) end
		T.ok(amebots.e.bots[GALENE].quarantaine)
	end)

	T.it("plafonds : quantité, par joueur, par jour ; trop loin, absent, sac plein : légers, rien ne bouge", function()
		local b = banc({ amebots_disjoncteur_legers = "100" })
		b.joueur("alice", 1)
		b.joueur("bob", 20)
		b.joueur("carl", 1, 1):add_item("main", "default:dirt 99")
		b.joueur("dora", 1)
		b.sac(PIOCHE, "default:diamond 60")
		local function non(joueur, n, mot)
			local ok, raison = amebots.dons.donner(PIOCHE, joueur, "default:diamond", n)
			T.eq(ok, nil)
			T.contains(raison, mot)
			T.eq(b.refus[#b.refus], "leger")
		end
		non("alice", 9, "trop à la fois")
		non("bob", 1, "trop loin")
		non("zoe", 1, "pas là")
		non("carl", 1, "sac est plein")
		T.ok(amebots.dons.donner(PIOCHE, "alice", "default:diamond", 8))
		non("alice", 1, "déjà eu")
		T.ok(amebots.dons.donner(PIOCHE, "dora", "default:diamond", 1))
		T.eq(amebots.dons.peut_offrir(PIOCHE), false, "deux dons par jour pour un avare")
		b.joueur("emma", 1)
		non("emma", 1, "assez donné")
		T.eq(amebots.actions.inventaire.porte(PIOCHE, "default:diamond"), 51)
	end)

	T.it("ni ce qui vient de l'entrepôt, ni ce qui est promis à un collègue", function()
		local b = banc()
		b.joueur("alice", 1)
		b.sac(GALENE, "default:diamond 6")
		amebots.actions.inventaire.noter_commun(GALENE, "default:diamond", 4)
		T.eq(amebots.dons.donner(GALENE, "alice", "default:diamond", 3), nil)
		amebots.collab.engage = function() return 1 end
		T.eq(amebots.dons.donner(GALENE, "alice", "default:diamond", 2), nil)
		T.eq(amebots.dons.donner(GALENE, "alice", "default:diamond", 1), true)
	end)

	T.it("le bot voit qui est à côté de lui ; dons fermés : ni outil, ni ligne d'état", function()
		local b = banc()
		b.joueur("alice", 1)
		T.contains(amebots.esprit.etat_texte(GALENE), "À côté de toi : alice (tu peux offrir : donner).")
		T.not_contains(amebots.esprit.etat_texte(ARCHI), "offrir")
		b = banc({ amebots_dons_actifs = "false" })
		b.joueur("alice", 1)
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[GALENE]).defs.donner, nil)
		T.not_contains(amebots.esprit.etat_texte(GALENE), "offrir")
	end)
end)
