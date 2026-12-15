-- Autorité (autorite.lua), état et règles de reprise (etat.lua), réglages (config.lua) : logique pure.
local T = ...
local autorite = dofile(T.Mock.ROOT .. "/autorite.lua")
local etat = dofile(T.Mock.ROOT .. "/etat.lua")
local config = dofile(T.Mock.ROOT .. "/config.lua")

local cfg = { admins = { "amelaye" }, confiance = { "Luffy0805", "tanavit", "turrican", "Eolink" } }
local fiches = { par_nom = { ["AmeBot-Miner1"] = {} } }

T.describe("statut (docs/SPEC.md §9.1)", function()
	T.it("admin par nom ou par privilège server ; confiance par nom exact ; bot ; joueur", function()
		T.eq(autorite.statut("amelaye", cfg, fiches, false), "ADMIN")
		T.eq(autorite.statut("dev", cfg, fiches, true), "ADMIN")
		T.eq(autorite.statut("Luffy0805", cfg, fiches, false), "CONFIANCE")
		T.eq(autorite.statut("AmeBot-Miner1", cfg, fiches, true), "BOT", "un bot n'est jamais admin")
		T.eq(autorite.statut("alice", cfg, fiches, false), "JOUEUR")
	end)

	T.it("casse exacte : luffy0805 et eolink ne sont pas de confiance", function()
		T.eq(autorite.statut("luffy0805", cfg, fiches, false), "JOUEUR")
		T.eq(autorite.statut("eolink", cfg, fiches, false), "JOUEUR")
	end)

	T.it("noms réservés : AmeBot- quelle que soit la casse", function()
		for _, n in ipairs({ "AmeBot-Builder1", "amebot-x", "AMEBOT-", "aMeBoT-Pirate" }) do
			T.ok(autorite.nom_reserve(n), n)
		end
		for _, n in ipairs({ "alice", "AmeBot", "MonAmeBot-1", "amebots" }) do
			T.ok(not autorite.nom_reserve(n), n)
		end
	end)

	T.it("droits des commandes", function()
		T.ok(autorite.permis("JOUEUR", "status") and autorite.permis("JOUEUR", "signaler"), "lecture et signalement")
		T.ok(not autorite.permis("JOUEUR", "stop") and not autorite.permis("JOUEUR", "pause"), "jamais l'arrêt (Q17)")
		T.ok(autorite.permis("CONFIANCE", "stop") and autorite.permis("CONFIANCE", "reprendre"), "confiance")
		T.ok(not autorite.permis("CONFIANCE", "invoquer") and not autorite.permis("CONFIANCE", "privs"), "admin seule")
		T.ok(autorite.permis("ADMIN", "invoquer"), "admin")
		T.ok(not autorite.permis("BOT", "status") and not autorite.permis("ADMIN", "inconnue"), "bot, inconnu")
	end)
end)

T.describe("pauses et reprises (docs/SPEC.md §9.2)", function()
	T.it("une pause de l'admin n'est ni remplacée ni levée par un joueur de confiance", function()
		local e = etat.nouveau()
		etat.bot(e, "B").present = true
		etat.pauser(e, "B", "ADMIN", "amelaye")
		etat.pauser(e, "B", "CONFIANCE", "Luffy0805")
		T.eq(e.bots.B.pause.par, "ADMIN")
		local ok, raison = etat.reprendre(e, "B", "CONFIANCE")
		T.ok(not ok)
		T.eq(raison, "pause_admin")
		T.ok(etat.reprendre(e, "B", "ADMIN"))
		T.ok(etat.actif(e, "B"))
	end)

	T.it("arrêt d'urgence : seule l'admin relance, et seulement « tous »", function()
		local e = etat.nouveau()
		etat.bot(e, "B").present = true
		etat.arreter_tout(e, "CONFIANCE", "Eolink")
		T.ok(not etat.actif(e, "B"))
		T.eq(select(2, etat.reprendre(e, "B", "ADMIN")), "urgence")
		T.eq(select(2, etat.reprendre_tout(e, "CONFIANCE")), "urgence")
		T.ok(etat.reprendre_tout(e, "ADMIN"))
		T.ok(etat.actif(e, "B"))
	end)

	T.it("« reprendre tous » d'un joueur de confiance garde les pauses de l'admin", function()
		local e = etat.nouveau()
		etat.bot(e, "A").present, etat.bot(e, "B").present = true, true
		etat.pauser(e, "A", "ADMIN", "amelaye")
		etat.pauser(e, "B", "CONFIANCE", "tanavit")
		T.ok(etat.reprendre_tout(e, "CONFIANCE"))
		T.ok(not etat.actif(e, "A") and etat.actif(e, "B"))
	end)

	T.it("état restauré : texte vide ou invalide -> état neuf", function()
		T.eq(next(etat.restaurer("", function() end).bots), nil)
		T.eq(next(etat.restaurer("x", function() return 42 end).bots), nil)
	end)
end)

T.describe("réglages (config.lua)", function()
	local function lire(t) return config.lire(function(k) return t[k] end) end

	T.it("défauts : territoire de production, admin amelaye, quatre joueurs de confiance", function()
		local c, erreurs = lire({})
		T.eq(#erreurs, 0)
		T.eq(c.territoire.x1, -5637)
		T.eq(c.territoire.z2, 7389)
		T.eq(table.concat(c.admins, ","), "amelaye")
		T.eq(table.concat(c.confiance, ","), "Luffy0805,tanavit,turrican,Eolink")
		T.eq(c.max_blocs_forces, 15)
	end)

	T.it("territoire ordonné, base, bornes ; invalide -> nil et erreur", function()
		local c = lire({ amebots_territoire = "10,20,-10,-20", amebots_base = "1,2,3", amebots_max_blocs_forces = "999" })
		T.eq(c.territoire.x1, -10)
		T.eq(c.territoire.z2, 20)
		T.eq(c.base.y, 2)
		T.eq(c.max_blocs_forces, 64)
		local c2, erreurs = lire({ amebots_territoire = "1,2,3" })
		T.eq(c2.territoire, nil)
		T.eq(#erreurs, 1)
	end)
end)
