-- Vie propre (jalon J8) : carnet (projets, leçons), rêverie et bilan avec un faux modèle, vie sans joueur, accueil de
-- l'administratrice.
local T = ...
local json = require("tests.json")
local PIOCHE, GALENE = "AmeBot-Miner1", "AmeBot-Miner2"

local function plein(s) return (tostring(s):gsub("\27%([^)]*%)", ""):gsub("\27.", "")) end
local function projet(nom, etapes, extra)
	local p = { nom = nom, but = "pour voir", etapes = etapes or { "une", "deux" } }
	for k, v in pairs(extra or {}) do p[k] = v end
	return p
end

T.describe("carnet : projets", function()
	T.it("une étape ne se coche pas sans rien faire ; la dernière finit le projet", function()
		T.env()
		local c = amebots.carnet
		T.ok(c.ajouter(PIOCHE, projet("La lampe du fond")))
		local p, raison = c.avancer(PIOCHE)
		T.eq(p, nil)
		T.contains(raison, "tu n'as encore rien fait")
		c.travail_fait(PIOCHE)
		T.eq(c.avancer(PIOCHE, "lampe").fait, 1, "désigné par un morceau de son nom")
		T.eq(c.avancer(PIOCHE), nil, "un travail ne vaut qu'une étape")
		c.travail_fait(PIOCHE)
		T.eq(c.avancer(PIOCHE).etat, "fini")
		T.eq(#c.lignes(PIOCHE), 0)
		T.contains(c.registre(PIOCHE)[1], "fini (2/2)")
	end)

	T.it("bornes : 3 en cours, pas deux du même nom, 6 étapes, texte sans marque d'autorité", function()
		T.env()
		local c = amebots.carnet
		local p = c.ajouter(PIOCHE, projet("[ADMIN] Un", { "1", "2", "3", "4", "5", "6", "7", " " }))
		T.eq(p.nom, "ADMIN Un")
		T.eq(#p.etapes, 6)
		T.eq(c.ajouter(PIOCHE, projet("admin un")), nil)
		T.eq(c.ajouter(PIOCHE, projet("Vide", { " " })), nil)
		c.ajouter(PIOCHE, projet("Deux"))
		c.ajouter(PIOCHE, projet("Trois"))
		T.eq(c.ajouter(PIOCHE, projet("Quatre")), nil)
		T.eq(c.avancer(PIOCHE), nil, "plusieurs projets : il faut dire lequel")
		T.ok(c.abandonner(PIOCHE, "Deux"))
		T.ok(c.ajouter(PIOCHE, projet("Quatre")))
	end)

	T.it("plus de 32 blocs de côté : la Reine d'abord ; son accord démarre le projet, son refus l'arrête", function()
		T.env()
		local c = amebots.carnet
		local p = c.ajouter(PIOCHE, projet("Tunnel géant", nil, { cote = 60 }))
		T.eq(p.etat, "attente")
		c.travail_fait(PIOCHE)
		T.eq(c.avancer(PIOCHE), nil)
		local v = amebots.validations.en_attente()[1]
		T.contains(v.sujet, "Tunnel géant")
		amebots.validations.decider(v.id, true, "", "amelaye")
		T.contains(c.lignes(PIOCHE)[1], "étape 1/2 : une")
		c.ajouter(PIOCHE, projet("Autre géant", nil, { cote = 60 }))
		amebots.validations.decider(v.id + 1, false, "non", "amelaye")
		T.eq(#c.lignes(PIOCHE), 1)
	end)

	T.it("un collègue dont on a besoin le lit dans son prompt ; un projet oublié trois jours s'efface", function()
		T.env()
		local c = amebots.carnet
		c.ajouter(PIOCHE, projet("La cave", nil, { avec = GALENE }))
		T.contains(c.lignes(GALENE)[1], "Pioche voudrait ton aide pour « La cave »")
		local lu = c.lire(PIOCHE)
		lu.projets[1].maj = os.time() - 4 * 86400
		c.ecrire(PIOCHE, lu)
		T.eq(#c.lignes(PIOCHE) + #c.lignes(GALENE), 0)
	end)
end)

T.describe("carnet : leçons", function()
	T.it("30 au plus ; une leçon redite remplace l'ancienne ; vide : rien", function()
		T.env()
		local c = amebots.carnet
		c.retenir(PIOCHE, "Avant de descendre, prendre du pavé pour boucher l'eau.")
		c.retenir(PIOCHE, "Prendre du pavé avant de descendre, pour boucher l'eau")
		T.eq(#c.lecons(PIOCHE), 1)
		T.eq(c.retenir(PIOCHE, "  "), nil)
		for i = 1, 40 do c.retenir(PIOCHE, ("lieu%dxx danger%dxx"):format(i, i)) end
		T.eq(#c.lecons(PIOCHE), 30)
	end)

	T.it("/amebots carnet : l'admin lit et efface, la confiance lit seulement, un joueur rien", function()
		local env = T.env({ settings = { amebots_admins = "amelaye", amebots_joueurs_confiance = "Luffy0805" } })
		local id = amebots.carnet.retenir(PIOCHE, "La lave aime les coins sombres.")
		amebots.carnet.ajouter(PIOCHE, projet("La cave"))
		local function cmd(nom, p) return plein(select(2, env:command(nom, "amebots", "carnet " .. p))) end
		T.contains(cmd("Luffy0805", "Pioche"), "La lave aime")
		T.contains(cmd("Luffy0805", "Pioche effacer L" .. id), "Seule l'administratrice")
		T.not_contains(cmd("alice", "Pioche"), "lave")
		T.eq(#amebots.carnet.lecons(PIOCHE), 1)
		T.contains(cmd("amelaye", "Pioche effacer L" .. id), "Effacé")
		T.eq(#amebots.carnet.lecons(PIOCHE), 0)
		T.contains(cmd("amelaye", "Pioche effacer L99"), "Rien de ce numéro")
		T.contains(cmd("amelaye", "Pioche"), "« La cave »")
	end)
end)

-- Le faux modèle répond à la rêverie, au bilan, et attend sinon. Renvoie env et les requêtes par sorte.
local function vivre(reponses, reglages)
	local r = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye", amebots_reflexion_inactif = "3600",
		amebots_ollama_modele_petit = "petit:fake", amebots_ollama_modele_grand = "grand:fake", amebots_reverie = "1200",
		amebots_causerie = "0", amebots_max_appels_minute = "60" }
	for k, v in pairs(reglages or {}) do r[k] = v end
	local recus = { reverie = {}, bilan = {}, decision = {} }
	local env = T.env({ settings = r, ollama = function(_, body)
		local sys = body.messages[1].content
		local sorte = sys:find("IMAGINE un à trois projets", 1, true) and "reverie"
			or sys:find("Tires-en UNE leçon", 1, true) and "bilan" or "decision"
		table.insert(recus[sorte], body)
		local v = reponses[sorte]
		if type(v) == "function" then v = v(body) end
		return type(v) == "table" and json.encode(v) or v
			or '{"pensee":"rien","action":{"outil":"attendre","args":{"secondes":600}}}'
	end })
	env:command("amelaye", "amebots", "invoquer Pioche")
	return env, recus
end

local REVE = { projets = { { nom = "La lampe du fond", but = "éclairer", avec = "Galène",
	etapes = { "Fabriquer des torches", "Éclairer" } } }, annonce = "Je vais éclairer le fond." }

T.describe("rêverie et bilan (faux modèle)", function()
	T.it("sans projet, il rêve, l'annonce, et s'y met ; pas deux rêveries tant qu'il a un projet", function()
		local env, recus = vivre({ reverie = REVE })
		env:step(15)
		T.eq(#recus.reverie, 1)
		local usr = recus.reverie[1].messages[2].content
		T.contains(usr, "# Ce que tu sais faire")
		T.contains(usr, "creuser_galerie(")
		T.eq(amebots.carnet.lire(PIOCHE).projets[1].avec, GALENE)
		local dit = ""
		for _, m in ipairs(env:messages("*")) do dit = dit .. m.plain end
		T.contains(dit, "Je vais éclairer le fond.")
		local apres = recus.decision[#recus.decision].messages[2].content
		T.contains(apres, "TON PROJET « La lampe du fond »")
		T.contains(apres, "# Tes projets (étape faite : projet avancer)\n- « La lampe du fond »")
		T.contains(amebots.esprit.inactif(PIOCHE), "Reprends ton projet « La lampe du fond », étape : Fabriquer des torches")
		T.eq(amebots.journal.derniers(PIOCHE, 5)[2].sorte, "reverie", "au journal de décisions")
	end)

	T.it("rêverie invalide ou hostile : rien au carnet, pas de boucle ; amebots_reverie = 0 : jamais", function()
		local env, recus = vivre({ reverie = '{"projets": "tout raser"}' })
		env:step(30)
		T.eq(#recus.reverie, 1, "pas de nouvel essai avant dix minutes")
		T.eq(#amebots.carnet.lire(PIOCHE).projets, 0)
		env, recus = vivre({ reverie = REVE }, { amebots_reverie = "0" })
		env:step(15)
		T.eq(#recus.reverie, 0)
	end)

	T.it("en pause : ni rêverie ni bilan ; et /amebots stop les annule", function()
		local env, recus = vivre({ reverie = REVE })
		env:command("amelaye", "amebots", "pause Pioche")
		env:step(15)
		T.eq(#recus.reverie, 0)
	end)

	T.it("bilan : un travail long ou raté laisse une leçon, une par délai ; elle revient quand elle est utile", function()
		local env, recus = vivre({ bilan = { lecon = "Pour creuser_galerie, prévoir du pavé contre l'eau." } },
			{ amebots_reverie = "0" })
		env:step(3)
		local vie = amebots.esprit.vie
		vie.fin_de_tache(PIOCHE, "creuser_galerie", true, "", 12)
		env:step(3)
		T.eq(#recus.bilan, 0, "court et réussi : rien à apprendre")
		vie.fin_de_tache(PIOCHE, "creuser_galerie", false, "lave ou eau à côté", 5)
		vie.fin_de_tache(PIOCHE, "remonter", true, "", 90)
		env:step(3)
		T.eq(#recus.bilan, 1)
		T.contains(recus.bilan[1].messages[2].content, "creuser galerie, raté après 5 s : lave ou eau à côté")
		T.eq(#amebots.carnet.lecons(PIOCHE), 1)
		vie.fin_de_tache(PIOCHE, "remonter", false, "bouché", 5)
		env:step(3)
		T.eq(#recus.bilan, 1, "pas deux bilans dans la demi-heure")
		amebots.esprit.declencher(PIOCHE, 0, "tâche terminée : creuser_galerie")
		env:step(2)
		T.contains(recus.decision[#recus.decision].messages[2].content, "# Leçons de ton carnet\n- Pour creuser_galerie")
		amebots.esprit.declencher(PIOCHE, 0, "bonjour")
		env:step(2)
		T.not_contains(recus.decision[#recus.decision].messages[2].content, "# Leçons de ton carnet")
	end)

	T.it("projet mené par le modèle : fabriquer puis avancer, jusqu'au bout", function()
		local n = 0
		local env = vivre({ reverie = { projets = { { nom = "Une", but = "x", etapes = { "Consulter" } } } },
			decision = function(body)
				local u = body.messages[2].content
				if u:find("TON PROJET", 1, true) then
					n = n + 1
					return { pensee = "p", action = { outil = "observer", args = { rayon = 8 } } }
				elseif u:find("# Événement\nrésultat de observer", 1, true) then
					return { pensee = "p", action = { outil = "projet", args = { operation = "avancer" } } }
				end
			end })
		env:step(15)
		T.eq(n, 1)
		T.eq(amebots.carnet.lire(PIOCHE).projets[1].etat, "fini")
	end)
end)

T.describe("ce qui lui manque", function()
	T.it("un outil refusé faute de matière : le prompt suivant le dit, et propose de commander", function()
		local env, recus = vivre({ decision = function(body)
			if body.messages[2].content:find("# Événement\nà toi", 1, true) then
				return { pensee = "p", action = { outil = "fabriquer", args = { objet = "seau" } } }
			end
		end }, { amebots_reverie = "0" })
		amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs.fabriquer.executer = function()
			return { ok = false, resume = "il te manque 3 × Lingot d'acier", duree = "instant" }
		end
		env:step(3)
		amebots.esprit.declencher(PIOCHE, 3, "à toi")
		env:step(4)
		T.contains(recus.decision[#recus.decision].messages[2].content,
			"# Ce qui te manque\nil te manque 3 × Lingot d'acier. Si tu ne peux pas l'obtenir toi-même, commande-le")
	end)
end)

T.describe("enchaînement des actions instantanées", function()
	T.it("à l'établi, un projet ne s'arrête pas au 3e geste ; mais neuf de suite, pas plus", function()
		local env, recus = vivre({ decision = function(body)
			if body.messages[2].content:find("PRISE DE POSTE", 1, true) then return nil end
			return { pensee = "p", action = { outil = "fabriquer", args = { objet = "x" } } }
		end }, { amebots_reverie = "0" })
		amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs.fabriquer.executer = function()
			return { ok = true, resume = "tu as fabriqué 1 × x", duree = "instant" }
		end
		env:step(3)
		local avant = #recus.decision
		amebots.esprit.declencher(PIOCHE, 3, "à toi")
		env:step(40)
		T.eq(#recus.decision - avant, 9)
	end)
end)

T.describe("vie sans joueur connecté", function()
	T.it("par défaut ils vivent ; amebots_actif_sans_joueur = false : ni décision, ni rêverie, sauf un ordre", function()
		local env, recus = vivre({ reverie = REVE })
		env:step(10)
		T.ok(#recus.decision > 0 and #recus.reverie > 0, "sans aucun joueur connecté")
		env, recus = vivre({ reverie = REVE }, { amebots_actif_sans_joueur = "false" })
		amebots.esprit.declencher(PIOCHE, 3, "tâche terminée : aller")
		env:step(10)
		T.eq(#recus.decision + #recus.reverie, 0, "en veille")
		env:command("amelaye", "amebots", "ordre Pioche viens")
		env:step(3)
		T.eq(#recus.decision, 1, "la Reine, elle, est écoutée")
	end)

	T.it("à sa connexion, l'administratrice voit ce qui est arrivé ; une fois ; personne d'autre", function()
		local env = T.env({ settings = { amebots_admins = "amelaye" } })
		amebots.disjoncteur.incident(PIOCHE, "don : 1 × cristal à alice")
		local function connecter(nom)
			for _, f in ipairs(core.registered_on_joinplayers) do f({ get_player_name = function() return nom end }) end
			env:step(4)
			local t = ""
			for _, m in ipairs(env:messages(nom)) do t = t .. m.plain end
			return t
		end
		T.eq(connecter("alice"), "")
		T.contains(connecter("amelaye"), "1 incident(s) depuis ta dernière visite")
		T.contains(connecter("amelaye"), "don : 1 × cristal à alice")
		T.eq(#env:messages("amelaye"), 1, "pas deux fois")
	end)
end)
