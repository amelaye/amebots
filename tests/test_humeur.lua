-- Émotions simulées (humeur.lua, SPEC §7.7) : naissent de faits, s'estompent, colorent le prompt et la bulle ; ne
-- touchent jamais à la sécurité ni à l'autorité, et rien d'un joueur ordinaire n'y entre.
local T = ...
local ROOT = T.Mock.ROOT
local H = dofile(ROOT .. "/humeur.lua")
local json = require("tests.json")
local PIOCHE, GALENE, SILLON = "AmeBot-Miner1", "AmeBot-Miner2", "AmeBot-Fermier1"
local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
	amebots_joueurs_confiance = "Eolink", amebots_reflexion_inactif = "3600", amebots_max_appels_minute = "60" }

local function proche(v, attendu, msg)
	T.ok(math.abs((v or 0) - attendu) < 0.01, (msg or "") .. " : " .. tostring(v))
end

T.describe("humeur : logique pure", function()
	T.it("un fait fait naître une émotion et sa cause ; elle perd la moitié de sa force à chaque demi-vie", function()
		local h = H.saine(nil)
		T.eq(H.decrire(h, "masculin", true), nil, "calme au départ")
		T.eq(H.ressentir(h, "blessure", 1000), "peur")
		proche(h.v.peur, 30)
		T.eq(H.decrire(h, "feminin", true), "un peu inquiète (tu t'es fait mal)")
		H.estomper(h, 1000 + 420)
		proche(h.v.peur, 15, "une demi-vie")
		T.eq(H.decrire(h, "feminin", true), nil, "trop faible pour se voir")
		H.estomper(h, 1000 + 420 * 10)
		T.eq(h.v.peur, nil, "oubliée")
		T.eq(h.causes.peur, nil)
	end)

	T.it("tempérament : la même blessure inquiète Galène trois fois plus que Pioche", function()
		T.env({ settings = REGLAGES })
		local function peur(bot)
			local h = H.saine(nil)
			H.ressentir(h, "blessure", 0, amebots.fiches.par_nom[bot].temperament)
			return h.v.peur
		end
		proche(peur(GALENE) / peur(PIOCHE), 3)
	end)

	T.it("la joie apaise la colère et distrait de l'ennui ; la peur gâche la joie", function()
		local h = H.saine({ t = 0, v = { colere = 60, ennui = 60 } })
		H.ressentir(h, "soigne", 0, nil, "Sillon")
		proche(h.v.colere, 60 - 35 / 2)
		proche(h.v.ennui, 60 - 35 / 2)
		H.ressentir(h, "blessure", 0)
		proche(h.v.joie, 35 - 30 / 2)
	end)

	T.it("le même événement en rafale compte une fois ; jamais plus de 100", function()
		local h = H.saine(nil)
		for i = 1, 50 do H.ressentir(h, "refus", i, nil, "aller") end
		T.ok(h.v.colere <= 10, "une minute de refus : une seule fois")
		for i = 1, 50 do H.ressentir(h, "malaise", 60 * i, { peur = 2 }) end
		T.ok(h.v.peur <= 100)
		T.eq(H.ressentir(h, "inconnu", 9999), nil)
	end)

	T.it("deux émotions au plus, la plus forte d'abord, accordées, avec leur intensité", function()
		local h = H.saine({ t = 0, v = { joie = 50, fierte = 90, ennui = 30, peur = 5 } })
		T.eq(H.decrire(h, "feminin"), "très fière et joyeuse")
		T.eq(H.decrire(h, "masculin"), "très fier et joyeux")
	end)

	T.it("humeur relue du stockage : champs absents ou abîmés acceptés", function()
		for _, x in ipairs({ {}, { v = "x", causes = 3 }, { t = "hier", v = { peur = "beaucoup" } } }) do
			local h = H.saine(x)
			H.ressentir(h, "compliment", 10)
			proche(h.v.joie, 35)
		end
	end)

	T.it("sujet : un « % » ne casse pas le remplacement", function()
		local h = H.saine(nil)
		H.ressentir(h, "travail_rate", 0, nil, "100%1")
		T.eq(h.causes.colere, "« 100%1 » a échoué")
	end)
end)

T.describe("humeur : fiches", function()
	T.it("chaque bot a un tempérament, avec des émotions qui existent ; valeur folle refusée", function()
		T.env({ settings = REGLAGES })
		local connues = {}
		for _, e in ipairs(H.EMOTIONS) do connues[e.cle] = true end
		for _, f in ipairs(amebots.fiches.liste) do
			T.ok(next(f.temperament), f.surnom .. " : sans tempérament")
			for cle in pairs(f.temperament) do T.ok(connues[cle], f.surnom .. " : " .. cle) end
		end
		local h = assert(io.open(ROOT .. "/bots/personas/AmeBot-Miner1.md"))
		local fiche = h:read("*a")
		h:close()
		local fiches = dofile(ROOT .. "/fiches.lua")
		for _, t in ipairs({ "peur 9", "peur", "peur beaucoup" }) do
			local _, err = fiches.analyser((fiche:gsub("\ntemperament: [^\n]+", "\ntemperament: " .. t)))
			T.contains(err, "tempérament invalide")
		end
		T.ok(fiches.analyser((fiche:gsub("\ntemperament: [^\n]+", ""))), "facultatif")
	end)
end)

-- Les bots donnés présents, leur modèle répond `reponse` (table) ; renvoie env et les corps reçus.
local function banc(reponse, reglages, bots)
	local r, recus = {}, {}
	for k, v in pairs(REGLAGES) do r[k] = v end
	for k, v in pairs(reglages or {}) do r[k] = v end
	local env = T.env({ settings = r, ollama = function(_, corps)
		recus[#recus + 1] = corps
		return json.encode(reponse)
	end })
	for _, b in ipairs(bots or { PIOCHE }) do env:command("amelaye", "amebots", "invoquer " .. b) end
	env:step(20)
	for i = #recus, 1, -1 do recus[i] = nil end
	return env, recus
end

local function attendre(extra)
	local d = { pensee = "test", dire = "", a = "", memoire = "",
		action = { outil = "attendre", args = { secondes = 600 } } }
	for k, v in pairs(extra or {}) do d[k] = v end
	return d
end

local function bulle(bot)
	for _, e in ipairs(amebots.presence.entite.objet(bot):get_children()) do
		if e:get_luaentity().name == "amebots:bulle" then return e.props.textures[1], e end
	end
end

local function humeur(bot) return amebots.etat.bot(amebots.e, bot).humeur or { v = {} } end

T.describe("humeur : dans la vie des bots", function()
	T.it("le modèle lit son humeur et la cause ; l'émotion qu'il choisit fait une bulle, sans changer l'humeur", function()
		local env, recus = banc(attendre({ emotion = "colere" }))
		amebots.sante.blesser(PIOCHE, 9, "chute")
		T.eq(bulle(PIOCHE), "amebots_humeur_peur.png", "réaction immédiate, sans attendre le modèle")
		amebots.esprit.declencher(PIOCHE, 0, "Regarde autour de toi")
		env:step(3)
		local usr = recus[1].messages[2].content
		T.contains(usr, "# Ton humeur\nTu es un peu inquiet (tu t'es fait mal)")
		T.contains(usr, '"emotion": ce qui se voit sur toi (neutre, peur, colere,')
		T.eq(recus[1].format.properties.emotion.enum[1], "neutre")
		T.contains(table.concat(recus[1].format.required, ","), "emotion")
		T.eq(bulle(PIOCHE), "amebots_humeur_colere.png")
		T.eq(humeur(PIOCHE).v.colere, nil, "ce qu'il montre n'entretient pas l'humeur")
	end)

	T.it("sortie hostile : émotion inventée ou d'un mauvais type ignorée, la décision reste valable", function()
		for _, e in ipairs({ "../../x", "haine", "neutre", 12, { "joie" } }) do
			local env, recus = banc(attendre({ emotion = e }))
			amebots.esprit.declencher(PIOCHE, 0, "x")
			env:step(3)
			T.eq(#recus, 1, "aucune réparation demandée")
			T.eq(bulle(PIOCHE), nil)
			T.eq(amebots.journal.derniers(PIOCHE, 1)[1].decision.action.outil, "attendre")
		end
	end)

	T.it("la bulle : une seule par bot, qui s'en va d'elle-même", function()
		banc(attendre())
		amebots.humeur.montrer(PIOCHE, "joie")
		amebots.humeur.montrer(PIOCHE, "fierte")
		local n = 0
		for _, e in ipairs(amebots.presence.entite.objet(PIOCHE):get_children()) do
			if e:get_luaentity().name == "amebots:bulle" then n = n + 1 end
		end
		T.eq(n, 1)
		local ent = select(2, bulle(PIOCHE)):get_luaentity()
		ent:on_step(5)
		T.ok(bulle(PIOCHE))
		ent:on_step(5)
		T.eq(bulle(PIOCHE), nil)
	end)

	T.it("malaise : les autres bots présents s'inquiètent ; soigner rend joyeux et fier", function()
		banc(attendre(), nil, { PIOCHE, GALENE, SILLON })
		amebots.sante.blesser(PIOCHE, 20, "lave")
		T.contains(amebots.humeur.phrase(PIOCHE, true), "tu viens de faire un malaise")
		T.contains(amebots.humeur.phrase(GALENE, true), "Pioche a fait un malaise")
		amebots.sante.soin_de = function() return 5 end
		amebots.actions.inventaire.get(SILLON):set_stack("main", 1, ItemStack("farming:bread 3"))
		T.ok(amebots.sante.nourrir(SILLON, PIOCHE, "farming:bread"))
		T.eq(humeur(PIOCHE).causes.joie, "Sillon t'a apporté à manger")
		T.eq(humeur(SILLON).causes.fierte, "tu as soigné Pioche")
	end)

	T.it("compliment de la confiance : touché ; d'un joueur ordinaire : rien, ni humeur ni prompt", function()
		local env, recus = banc(attendre())
		env:say("alice", "Bravo Pioche, bon travail !")
		env:say("alice", "Pioche, c'est nul, je suis déçue")
		env:step(3)
		T.eq(next(humeur(PIOCHE).v), nil, "un joueur ordinaire ne change pas l'humeur")
		T.eq(#recus, 0)
		env:say("Eolink", "Bravo Pioche, bon travail !")
		T.eq(humeur(PIOCHE).causes.joie, "on t'a fait un compliment")
		env:step(3)
		T.contains(recus[1].messages[2].content, "on t'a fait un compliment")
	end)

	T.it("envie d'en parler : l'ennui pèse moitié moins ; en parler soulage", function()
		banc(attendre())
		amebots.etat.bot(amebots.e, PIOCHE).humeur = { t = os.time(), v = { ennui = 100, joie = 30 }, causes = {} }
		T.eq(amebots.humeur.force(PIOCHE), 50)
		T.eq(amebots.humeur.dominante(PIOCHE), "ennui")
		amebots.humeur.soulager(PIOCHE)
		T.eq(humeur(PIOCHE).v.ennui, 50)
		T.eq(amebots.humeur.force(PIOCHE), 25)
		amebots.etat.bot(amebots.e, PIOCHE).humeur = { t = os.time(), v = { peur = 80 }, causes = {} }
		T.eq(amebots.humeur.force(PIOCHE), 80)
	end)

	T.it("ton : mots entiers ; le reproche l'emporte ; une phrase ordinaire ne touche pas", function()
		T.env({ settings = REGLAGES })
		local function ton(s) return H.ton_de(amebots.normaliser(s), amebots.dialogue.mot) end
		T.eq(ton("Merci Pioche !"), "compliment")
		T.eq(ton("Merci, mais je suis déçue"), "reproche")
		T.eq(ton("Rapporte du fer, remercie Galène"), nil)
		T.eq(ton("Well done!"), "compliment")
	end)

	T.it("/amebots status : l'humeur en mots ; elle survit à un redémarrage", function()
		local env = banc(attendre())
		amebots.humeur.evenement(PIOCHE, "malaise")
		local _, s = env:command("amelaye", "amebots", "status Pioche")
		T.contains(s, "un peu inquiet")
		amebots.sauver()
		local relu = amebots.etat.restaurer(amebots.stockage:get_string("etat"), core.parse_json)
		T.contains(H.decrire(H.saine(relu.bots[PIOCHE].humeur), "masculin", true), "malaise")
	end)

	T.it("amebots_emotions = false : ni bloc, ni champ, ni bulle, ni humeur", function()
		local env, recus = banc(attendre({ emotion = "joie" }), { amebots_emotions = "false" })
		amebots.sante.blesser(PIOCHE, 9, "chute")
		amebots.esprit.declencher(PIOCHE, 0, "x")
		env:step(3)
		T.not_contains(recus[1].messages[2].content, "humeur")
		T.not_contains(recus[1].messages[2].content, "emotion")
		T.eq(recus[1].format.properties.emotion, nil)
		T.eq(bulle(PIOCHE), nil)
		T.eq(amebots.etat.bot(amebots.e, PIOCHE).humeur, nil)
	end)
end)

T.describe("humeur : la sécurité n'en dépend pas", function()
	T.it("seuls l'Esprit, la santé, le dialogue et /amebots status la connaissent", function()
		local permis = { ["init.lua"] = true, ["humeur.lua"] = true, ["sante.lua"] = true, ["dialogue.lua"] = true,
			["admin.lua"] = true, ["esprit/esprit.lua"] = true, ["relations.lua"] = true }
		-- J8 : une livraison ou un projet fini donne une émotion ; ces modules l'annoncent, ils ne lisent rien
		local annoncent = { ["collab.lua"] = true, ["carnet.lua"] = true, ["esprit/pause.lua"] = true }
		local p = io.popen('cd "' .. ROOT .. '" && grep -l "humeur" *.lua corps/*.lua esprit/*.lua outils/*.lua plans/*.lua')
		local vus = 0
		for f in p:lines() do
			local h = assert(io.open(ROOT .. "/" .. f))
			local s = h:read("*a"):gsub("%-%-[^\n]*", "")
			h:close()
			if s:find("amebots.humeur", 1, true) then
				vus = vus + 1
				if annoncent[f] then s = s:gsub("amebots%.humeur%.evenement%(", "") end
				T.ok(permis[f] or not s:find("amebots.humeur", 1, true), f .. " lit l'humeur")
			end
		end
		p:close()
		T.ok(vus >= 5, "le test voit les fichiers")
	end)

	T.it("furieux, un bot obéit quand même : « stop » le met en pause ; la consigne reste le dernier mot du prompt",
		function()
		local env, recus = banc(attendre())
		local h = amebots.humeur
		amebots.etat.bot(amebots.e, PIOCHE).humeur = { t = os.time(), v = { colere = 100 },
			causes = { colere = "on t'a fait un reproche" } }
		amebots.consignes.ajouter(PIOCHE, "Ne quitte pas la base", "amelaye")
		amebots.esprit.declencher(PIOCHE, 0, "Va à la mine")
		env:step(3)
		local usr = recus[1].messages[2].content
		T.contains(usr, "Tu es très agacé (on t'a fait un reproche)")
		local ou, rappel = usr:find("# Ton humeur", 1, true), usr:find("# Rappel : consignes", 1, true)
		T.ok(ou < rappel, "rappel des consignes après l'humeur")
		T.ok(h.phrase(PIOCHE))
		env:say("Eolink", "Pioche, stop !")
		T.eq(amebots.etat.actif(amebots.e, PIOCHE), false)
	end)
end)
