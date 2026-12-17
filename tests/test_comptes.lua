-- Comptes des bots et commandes d'autorité dans le mock (comptes.lua, admin.lua, corps/presence.lua).
-- Le moteur réel est vérifié par tests/integration (privilèges, /grant, prejoin, corps).
local T = ...

local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
	amebots_joueurs_confiance = "Luffy0805" }

local function cmd(env, nom, ligne)
	local c, p = ligne:match("^/(%S+)%s*(.*)$")
	local _, reponse = env:command(nom, c, p)
	return reponse or ""
end

T.describe("comptes", function()
	T.it("invocation : compte créé (mot de passe haché), privilèges de la fiche, corps au sol", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer Pioche")
		local a = env.auth["AmeBot-Miner1"]
		T.ok(a and a.password:find("^#hash#AmeBot%-Miner1#48$"), "mot de passe aléatoire de 48 caractères, haché")
		T.eq(env.core.privs_to_string(env.core.get_player_privs("AmeBot-Miner1")), "interact,shout")
		env:step(2)
		local o = amebots.presence.entite.objet("AmeBot-Miner1")
		T.ok(o ~= nil, "corps apparu")
		T.eq(math.floor(o:get_pos().y), 9, "posé sur le sol (y = 8)")
		T.eq(env.forceloads, 1, "un bloc tenu chargé")
	end)

	T.it("coiffe 3D : accrochée au corps à l'apparition, retirée avec lui ; casquette à visière pour Treuil", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer Pioche")
		cmd(env, "amelaye", "/amebots invoquer Treuil")
		env:step(2)
		local enfants = amebots.presence.entite.objet("AmeBot-Miner1"):get_children()
		T.eq(#enfants, 1, "une coiffe")
		T.eq(enfants[1]:get_luaentity().name, "amebots:coiffe")
		T.eq(enfants[1].props.mesh, "amebots_coiffe_miner1.obj")
		T.eq(enfants[1].props.textures[1], "amebots_coiffe_miner1.png")
		local parent, os, position = enfants[1]:get_attach()
		T.ok(parent == amebots.presence.entite.objet("AmeBot-Miner1") and os == "" and position.y == 0,
			"accrochée à la racine du corps")
		local treuil = amebots.presence.entite.objet("AmeBot-Inge2"):get_children()
		T.ok(#treuil == 1 and treuil[1].props.mesh == "amebots_coiffe_inge2.obj", "Treuil : casquette à visière")
		cmd(env, "amelaye", "/amebots renvoyer Pioche")
		local restantes, orphelines = 0, 0
		for _, e in pairs(env.core.luaentities) do
			if e.name == "amebots:coiffe" then
				restantes = restantes + 1
				if not e.object:get_attach() then orphelines = orphelines + 1 end
			end
		end
		T.eq(orphelines, 0, "aucune coiffe orpheline après le renvoi")
		T.eq(restantes, 1, "seule celle de Treuil, toujours là")
	end)

	T.it("un privilège accordé par un mod est retiré au pas suivant, avec alerte", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer Treuil")
		env.core.set_player_privs("AmeBot-Inge2", { interact = true, shout = true, fly = true })
		T.ok(env.core.get_player_privs("AmeBot-Inge2").fly, "accordé")
		env:step(0.1)
		T.ok(not env.core.get_player_privs("AmeBot-Inge2").fly, "retiré")
		T.eq(#env:logs_matching("[amebots] ALERTE AmeBot-Inge2 : privilège « fly »", "action"), 1)
	end)

	T.it("les privilèges de la fiche ne déclenchent pas la soupape", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer Archi")
		env:step(0.5)
		T.eq(env.core.privs_to_string(env.core.get_player_privs("AmeBot-Builder1")), "fly,give,interact,noclip,shout")
		T.eq(#env:logs_matching("ALERTE"), 0)
	end)
end)

T.describe("commandes", function()
	T.it("/stop : refusé à un joueur ordinaire, immédiat pour un joueur de confiance", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer tous")
		T.contains(cmd(env, "alice", "/stop Pioche"), "/amebots signaler")
		T.ok(amebots.etat.actif(amebots.e, "AmeBot-Miner1"))
		cmd(env, "Luffy0805", "/stop pioche")
		T.ok(not amebots.etat.actif(amebots.e, "AmeBot-Miner1"), "en pause sans attendre un pas")
	end)

	T.it("signaler : alerte, aucun effet sur le bot, un par heure, texte nettoyé", function()
		local env = T.env({ settings = REGLAGES })
		env.auth.amelaye = { password = "x", privileges = {} }
		cmd(env, "amelaye", "/amebots invoquer Archi")
		T.contains(cmd(env, "bob", "/amebots signaler Archi trop \27(c@#f00)près\n de moi"), "Merci")
		T.ok(amebots.etat.actif(amebots.e, "AmeBot-Builder1"), "aucun effet sur le bot")
		local inc = amebots.disjoncteur.derniers(1)[1]
		T.eq(inc.quoi, "signalement de bob : trop près  de moi")
		T.contains(cmd(env, "bob", "/amebots signaler Archi encore"), "déjà")
	end)

	T.it("sous-commande réservée : message clair, rien ne change", function()
		local env = T.env({ settings = REGLAGES })
		T.contains(cmd(env, "alice", "/amebots invoquer tous"), "réservée à l'administratrice")
		T.contains(cmd(env, "Luffy0805", "/amebots renvoyer tous"), "réservée à l'administratrice")
		T.eq(next(env.auth), nil, "aucun compte créé")
	end)
end)
