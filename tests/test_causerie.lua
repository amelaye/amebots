-- Causeries entre bots (causerie.lua, SPEC §6.7) : ils se posent des questions, se répondent, puis s'arrêtent ; jamais
-- une action, jamais un travail interrompu.
local T = ...
local C = dofile(T.Mock.ROOT .. "/causerie.lua")
local json = require("tests.json")
local PIOCHE, GALENE, SILLON = "AmeBot-Miner1", "AmeBot-Miner2", "AmeBot-Fermier1"

local function bot(nom, extra)
	local c = { nom = nom, surnom = nom, libre = true }
	for k, v in pairs(extra or {}) do c[k] = v end
	return c
end

T.describe("causerie : qui parle à qui, de quoi (logique pure)", function()
	T.it("chacun son tour, et des paires différentes : 6 causeries à 4 bots couvrent les 6 paires", function()
		local c, vues, initie = C.nouvelle(), {}, {}
		local n = 0
		for t = 1, 6 do
			local r = C.lancer(c, { bot("A"), bot("B"), bot("C"), bot("D") }, t)
			T.ok(r.de ~= r.a)
			local k = r.de < r.a and r.de .. r.a or r.a .. r.de
			if not vues[k] then vues[k], n = true, n + 1 end
			initie[r.de] = (initie[r.de] or 0) + 1
		end
		T.ok(n >= 5, n .. " paires sur 6")
		for _, x in ipairs({ "A", "B", "C", "D" }) do T.ok((initie[x] or 0) >= 1, x .. " n'engage jamais") end
	end)

	T.it("celui qui ne va pas bien passe devant, et on lui demande pourquoi", function()
		local r = C.lancer(C.nouvelle(), { bot("A"), bot("B"), bot("C", { peine = true, humeur = "très inquiète" }) }, 0)
		T.eq(r.de .. r.a, "AC")
		T.contains(r.evenement, "C a l'air très inquiète : demande-lui pourquoi")
	end)

	T.it("sujets à tour de rôle : travail, humeur, souvenir, puis les sujets de fond ; « % » sans piège", function()
		local moi, autre = { humeur = "un peu fier", souvenir = "100%1 fer" }, { travail = "creuser_galerie" }
		T.contains(C.sujet(1, moi, autre), "(creuser galerie)")
		T.contains(C.sujet(2, moi, autre), "tu es un peu fier")
		T.contains(C.sujet(3, moi, autre), "« 100%1 fer »")
		T.eq(C.sujet(4, moi, autre), C.SUJETS[1])
		T.eq(C.sujet(4 + #C.SUJETS, moi, autre), C.sujet(1, moi, autre), "puis on recommence")
		local r = C.lancer(C.nouvelle(), { bot("A", { souvenir = "100%1" }), bot("B%1") }, 0)
		T.contains(r.evenement, "« 100%1 »")
	end)

	T.it("personne de libre, ou un seul bot : pas de causerie", function()
		T.eq(C.lancer(C.nouvelle(), { bot("A") }, 0), nil)
		T.eq(C.lancer(C.nouvelle(), {}, 0), nil)
		T.eq(C.lancer(C.nouvelle(), { bot("A", { libre = false }), bot("B", { libre = false }) }, 0), nil)
	end)
end)

T.describe("causerie : la file ne perd rien", function()
	local F = dofile(T.Mock.ROOT .. "/esprit/file.lua")
	T.it("mêlée à une fin de tâche ou à un ordre, elle redevient une décision ordinaire", function()
		local causerie = { interlocuteur = GALENE, causerie = true }
		local f = F.nouvelle()
		F.ajouter(f, "A", 3, "tâche terminée", 0)
		F.ajouter(f, "A", 2, "bavardage", 1, causerie)
		T.eq(f.attente.A.meta.causerie, nil)
		F.ajouter(f, "B", 2, "bavardage", 0, causerie)
		F.ajouter(f, "B", 3, "tâche terminée", 1)
		T.eq(f.attente.B.meta.causerie, nil)
		F.ajouter(f, "C", 2, "bavardage", 0, causerie)
		F.ajouter(f, "C", 0, "ordre", 1, { statut = "ADMIN" })
		T.eq(f.attente.C.meta.statut, "ADMIN")
		F.ajouter(f, "D", 2, "bavardage", 0, causerie)
		F.ajouter(f, "D", 2, "encore", 1, { interlocuteur = PIOCHE, causerie = true })
		T.eq(f.attente.D.meta.causerie, true, "deux phrases de causerie : toujours une causerie")
		T.eq(causerie.causerie, true, "le contexte d'origine n'est pas modifié")
	end)
end)

-- Des bots présents ; le faux modèle répond toujours par une question, et VEUT creuser (hostile ou distrait).
local function banc(reglages, bots, reponse)
	local r = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye", amebots_reflexion_inactif = "3600",
		amebots_max_appels_minute = "60", amebots_causerie = "300" }
	for k, v in pairs(reglages or {}) do r[k] = v end
	local recus = {}
	local env = T.env({ settings = r, ollama = function(_, corps)
		local usr = corps.messages[2].content
		if usr:find("CAUSERIE", 1, true) then recus[#recus + 1] = corps end
		if usr:find("CAUSERIE", 1, true) and reponse then return json.encode(reponse) end
		return json.encode({ pensee = "x", dire = usr:find("CAUSERIE", 1, true) and "Et toi, tu en penses quoi ?" or "",
			a = "", memoire = "", emotion = "joie", action = { outil = "attendre", args = { secondes = 600 } } })
	end })
	for _, b in ipairs(bots or { PIOCHE, GALENE }) do env:command("amelaye", "amebots", "invoquer " .. b) end
	env:step(20)
	return env, recus
end

-- Un modèle répond en 20 s : au-delà des 15 s entre deux phrases d'un même bot.
local function lent(env)
	local appeler = amebots.esprit.ollama.appeler
	amebots.esprit.ollama.appeler = function(m, s, u, sc, rappel)
		return appeler(m, s, u, sc, function(...)
			local a, n = { ... }, select("#", ...)
			core.after(20, function() rappel(unpack(a, 1, n)) end)
		end)
	end
	return env
end

T.describe("causerie : de bout en bout", function()
	T.it("une question, des réponses qui relancent, une conclusion, puis le silence ; une seule action permise", function()
		local env, recus = banc()
		lent(env)
		env:step(290)
		T.contains(recus[1].messages[2].content, "CAUSERIE : tu as envie de parler un moment avec ")
		T.contains(table.concat(recus[1].format.required, ","), "dire", "une phrase est exigée")
		T.eq(#recus[1].format.properties.action.anyOf, 1, "attendre, et rien d'autre")
		env:step(200)
		T.eq(#recus, 5, "une question et quatre répliques")
		T.eq(#env:messages(), 5)
		T.contains(recus[2].messages[2].content, "réponds-lui avec ta voix, puis pose-lui une question à ton tour")
		T.contains(recus[5].messages[2].content, "conclus d'un mot, sans poser de question")
		T.contains(env:messages()[1].plain, "Galène, Et toi")
		T.ok(amebots.etat.bot(amebots.e, GALENE).humeur.causes.joie, "parler fait du bien")
	end)

	T.it("un travail en cours n'est ni coupé ni oublié, même si le modèle demande une autre action", function()
		local env, recus = banc(nil, nil, { pensee = "x", dire = "Tu creuses quoi ?", a = "alice", memoire = "",
			action = { outil = "rentrer", args = {} } })
		local tache = amebots.taches.lancer(PIOCHE, "galerie", { { op = "creuser", pos = { x = 0, y = 5, z = 0 },
			faire = function() return "patienter" end } }, function() end)
		T.ok(amebots.esprit.causer())
		env:step(5)
		T.ok(#recus >= 1)
		T.eq(amebots.taches.en_cours[PIOCHE], tache, "la galerie continue")
		T.eq(next(amebots.deplacement.en_cours), nil, "personne ne rentre à la base")
		T.eq(amebots.journal.derniers(PIOCHE, 1)[1].resultat, "causerie (parole seule)")
		T.contains(env:messages()[1].plain, "Galène, Tu creuses quoi ?", "la phrase va à l'autre bot, pas à alice")
	end)

	T.it("bots en pause, arrêt d'urgence, réglage à 0, aucun échange permis : personne ne bavarde", function()
		local env, recus = banc()
		env:command("amelaye", "amebots", "pause Galène")
		T.ok(not amebots.esprit.causer(), "seul, Pioche se tait")
		env:command("amelaye", "amebots", "reprendre Galène")
		env:step(20)
		env:command("amelaye", "stop", "tous")
		env:step(400)
		T.eq(#recus, 0)
		for _, r in ipairs({ { amebots_causerie = "0" }, { amebots_max_echanges_entre_bots = "0" } }) do
			env, recus = banc(r)
			env:step(1000)
			T.eq(#recus, 0)
			T.eq(#env:messages(), 0)
		end
	end)

	T.it("pause au milieu d'une causerie : la réponse en route est ignorée", function()
		local env = lent((banc()))
		T.ok(amebots.esprit.causer())
		env:step(5)
		env:command("amelaye", "stop", "tous")
		env:step(60)
		T.eq(#env:messages(), 0)
	end)

	T.it("un malaise attire les questions : l'autre est inquiet pour lui", function()
		local env, recus = banc(nil, { PIOCHE, GALENE, SILLON })
		amebots.sante.blesser(GALENE, 20, "lave")
		amebots.etat.bot(amebots.e, PIOCHE).humeur, amebots.etat.bot(amebots.e, SILLON).humeur = nil, nil
		T.ok(amebots.esprit.causer())
		env:step(2)
		T.contains(recus[1].messages[2].content, "parler un moment avec Galène. Sujet : Galène a l'air très inquiète")
	end)

	T.it("bornes du réglage", function()
		for s, v in pairs({ ["0"] = 0, ["-5"] = 0, ["5"] = 60, ["900"] = 900, ["x"] = 900 }) do
			banc({ amebots_causerie = s }, {})
			T.eq(amebots.cfg.causerie, v, s)
		end
	end)
end)
