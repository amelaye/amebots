-- Suites automatiques et pauses (docs/SPEC.md §4.6 ; esprit/suites.lua, esprit/pause.lua, esprit.lua). La ville est
-- vraie, le terrain plat ; les outils qui bâtissent sont remplacés par des tâches d'une seconde.
local T = ...
local ROOT = T.Mock.ROOT
local json = require("tests.json")
local plans = dofile(ROOT .. "/plans/ville.lua")
local ARCHI, SILLON, TREUIL = "AmeBot-Builder1", "AmeBot-Fermier1", "AmeBot-Inge2"

local PROGRAMME = { nom = "Bourg-Essai", caractere = "un bourg", trace = "rue_principale",
	quartiers = { { nom = "Le Carreau", ambiance = "serré", parcelles = { { fonction = "maison", nombre = 3,
		taille = "petite" }, { fonction = "ferme" } } } }, place = { taille = "moyenne", centre = "fontaine" } }
local PLAT
local function decision(outil, args, dire)
	return json.encode({ pensee = "x", dire = dire or "", a = "", memoire = "", emotion = "neutre",
		action = { outil = outil, args = args or {} } })
end

-- choix(texte de l'événement) -> réponse du modèle, ou nil (attendre 600 s). recus : les événements vus par le modèle.
local function banc(bots, reglages, choix)
	local r = { amebots_territoire = "-300,-300,300,300", amebots_admins = "amelaye", amebots_suites = "1",
		amebots_causerie = "0", amebots_bilan = "0", amebots_max_appels_minute = "60", amebots_vue = "false" }
	for k, v in pairs(reglages or {}) do r[k] = v end
	local recus = {}
	local env = T.env({ settings = r, ollama = function(_, corps)
		local ev = corps.messages[2].content:match("# Événement\n(.-)\n\nRéponds") or corps.messages[2].content
		recus[#recus + 1] = ev
		return choix and choix(ev) or decision("attendre", { secondes = 600 })
	end })
	core.get_node_or_nil = function(p) return { name = p.y <= 10 and "default:dirt" or "air" } end
	core.get_node = core.get_node_or_nil
	core.registered_nodes["default:dirt"] = { walkable = true, groups = { crumbly = 3 } }
	core.registered_nodes.air = { walkable = false, buildable_to = true, groups = {} }
	core.load_area = function() end
	local t = { plat = true, sol = function() return 10 end, eau = function() return false end, cote = 128 }
	PLAT = PLAT or json.encode(T.ok(plans.compiler(PROGRAMME, t)))
	local v = T.ok(amebots.ville.fonder(ARCHI, plans.poser(json.decode(PLAT), -64, -64), {}))
	local faits = {}
	local function tache(outil, finir)
		return function(bot, args, fini)
			faits[#faits + 1] = outil .. " " .. tostring(args.parcelle or args.equipement or "")
			core.after(1, function()
				local raison = finir and finir(bot, args)
				fini(raison ~= false, raison or nil)
			end)
			return { ok = true, resume = "au travail", duree = "tache" }
		end
	end
	amebots.esprit.ville.voirie.defs.paver.executer = tache("paver", function(bot, args)
		amebots.ville.parcelle(args.parcelle).pave = true
		amebots.ville.terminer(bot, args.parcelle)
		return "c'est pavé"
	end)
	for _, b in ipairs(bots) do env:command("amelaye", "amebots", "invoquer " .. b) end
	env:step(5)
	return { env = env, v = v, recus = recus, faits = faits, tache = tache }
end
local function parcelle(v, fonction)
	for _, p in ipairs(v.parcelles) do if p.fonction == fonction and p.etat == "libre" then return p end end
end
local function vu(recus, texte)
	local n = 0
	for _, e in ipairs(recus) do if e:find(texte, 1, true) then n = n + 1 end end
	return n
end
-- Il prend la première rue, puis attend.
local function prend_la_rue(b_)
	local fait = false
	return function(ev)
		if ev:find("PRISE DE POSTE", 1, true) and not fait then
			fait = true
			return decision("ville", { operation = "prendre", parcelle = b_.id or 1 })
		end
	end
end

T.describe("suites automatiques", function()
	T.it("une rue prise se pave sans demander ; l'ouvrage fini, une pause, puis le vrai choix", function()
		local x = banc({ "Archi" }, {}, prend_la_rue({}))
		T.eq(x.faits[1], "paver 1")
		T.eq(#x.recus, 1, "un seul appel au modèle : sa prise de poste")
		T.eq(x.v.parcelles[1].etat, "finie")
		x.env:step(60)
		T.eq(#x.recus, 1, "il souffle")
		x.env:step(70)
		T.eq(#x.recus, 2)
		T.contains(x.recus[2], "FIN DE TA PAUSE")
		T.contains(x.recus[2], "ville(prendre, 2)")
		local e = amebots.journal.derniers(ARCHI, 5)
		T.ok(e[2].suite and e[2].decision.action.outil == "paver", "au journal comme une décision")
	end)

	T.it("plus de régularité : trois ouvrages avant la pause ; à 0, le modèle décide de tout", function()
		local x = banc({ "Archi" }, { amebots_suites = "3" }, prend_la_rue({}))
		x.env:step(20)
		T.eq(#x.faits, 3)
		T.eq(#x.recus, 1)
		x = banc({ "Archi" }, { amebots_suites = "0" }, prend_la_rue({}))
		x.env:step(20)
		T.eq(#x.faits, 0)
		T.contains(x.recus[2], "résultat de ville")
	end)

	T.it("jamais un choix de goût : une maison prise, le modèle dit ce qu'il y bâtit", function()
		local x = banc({ "Archi" })
		for _, p in ipairs(x.v.parcelles) do if amebots.ville.voirie(p) then p.etat = "finie" end end
		local m = parcelle(x.v, "maison")
		x.env:step(700) -- un moment creux : il prend la parcelle, puis on lui demande
		T.eq(m.etat, "prise")
		T.ok(vu(x.recus, "concevoir_batiment") >= 1)
		T.eq(amebots.esprit.suites.prochaine(ARCHI), nil)
		amebots.ville.VERIFIER.chantier = function() return true end
		T.eq(amebots.esprit.suites.apres(ARCHI, "construire_conception", {}), nil, "il regarde d'abord son ouvrage")
		T.eq(amebots.esprit.suites.prochaine(ARCHI).args.operation, "terminer", "plus tard, il la déclare finie")
	end)

	T.it("la ferme de Sillon : l'enclos bâti, sa parcelle est déclarée finie", function()
		local x = banc({ "Sillon" })
		local f = parcelle(x.v, "ferme")
		amebots.ville.prendre(SILLON, f.id)
		amebots.ville.VERIFIER.ferme = function() return true end
		T.eq(amebots.esprit.suites.apres(SILLON, "semer", {}), nil)
		local s = amebots.esprit.suites.apres(SILLON, "construire_enclos", {})
		T.ok(s.outil == "ville" and s.args.operation == "terminer" and s.args.parcelle == f.id)
	end)

	T.it("Treuil : les équipements de la ville, l'un après l'autre", function()
		local x = banc({ "Treuil" }, { amebots_suites = "2" })
		local reste = { 3, 5 }
		amebots.ville.A_EQUIPER = function(bot)
			if bot == TREUIL and reste[1] then return "les feux", x.v, reste[1] end
		end
		amebots.esprit.equipements.defs.equiper_ville.executer = x.tache("equiper", function() table.remove(reste, 1) end)
		x.env:step(700)
		T.eq(table.concat(x.faits, ","), "equiper 3,equiper 5")
	end)

	T.it("la Reine d'abord : un ordre n'enchaîne sur rien, une consigne rend la main au modèle", function()
		local x = banc({ "Archi" }, {}, function(ev)
			if ev:find("la Reine", 1, true) then return decision("ville", { operation = "prendre", parcelle = 1 }, "Bien.") end
		end)
		x.env:say("amelaye", "Archi, prends la parcelle 1")
		x.env:step(20)
		T.eq(x.v.parcelles[1].etat, "prise")
		T.eq(#x.faits, 0)
		T.contains(x.recus[#x.recus], "résultat de ville")
		T.ok(amebots.consignes.ajouter(ARCHI, "ne pave rien aujourd'hui", "amelaye"))
		x.env:step(700)
		T.eq(#x.faits, 0)
		T.ok(vu(x.recus, "Rien de prévu depuis un moment") >= 1)
	end)

	T.it("le serveur peine : aucune suite ne part ; une suite qui rate revient au modèle, sans boucle", function()
		local x = banc({ "Archi" })
		amebots.charge.calme = function() return false end
		x.env:step(700)
		T.eq(#x.faits, 0)
		T.eq(x.v.parcelles[1].etat, "libre")
		amebots.charge.calme = function() return true end
		amebots.esprit.ville.voirie.defs.paver.executer = x.tache("paver", function() return false end)
		x.env:step(1300)
		T.ok(vu(x.recus, "tâche échouée : paver") >= 1)
		T.ok(#x.faits <= 2, "pas d'acharnement : " .. #x.faits)
	end)

	T.it("un arrêt coupe la suite et la pause", function()
		local x = banc({ "Archi" }, {}, prend_la_rue({}))
		x.env:command("amelaye", "amebots", "pause Archi")
		x.env:step(200)
		T.eq(vu(x.recus, "FIN DE TA PAUSE"), 0)
	end)
end)

T.describe("pauses : manger, cancaner", function()
	-- Un garde-manger de n pains ; les bots y vont sans marcher.
	local function garde_manger(n, venus)
		local stock = n
		amebots.coffre.position = function() return { x = 0, y = 11, z = 0 } end
		amebots.coffre.vivres = function() return stock > 0 and { { nom = "farming:bread", n = stock, soin = 5 } } or {} end
		amebots.coffre.deplacer = function(bot)
			stock = stock - 1
			venus[#venus + 1] = bot
			return 1
		end
		amebots.sante.manger = function() end -- son sac n'est pas simulé
		amebots.approche.a_table = function(bot, centre, arrive)
			amebots.presence.entite.objet(bot):set_pos(centre)
			core.after(2, arrive)
			return true
		end
		return function() return stock end
	end

	T.it("à table : les bots libres sont appelés, une portion chacun, puis l'un cancane ; sept restent", function()
		local x = banc({ "Archi", "Sillon", "Galène" }, { amebots_causerie = "86400" })
		local venus = {}
		local stock = garde_manger(20, venus)
		x.v.parcelles[1].etat = "libre"
		amebots.esprit.pause.reinitialiser()
		T.eq(amebots.esprit.pause.commencer(ARCHI), 150)
		x.env:step(20)
		T.eq(#venus, 3)
		T.eq(venus[1], ARCHI, "celui qui appelle")
		T.eq(stock(), 17)
		T.contains(amebots.humeur.phrase(SILLON, true) or "", "tu as bien mangé")
		x.env:step(10)
		T.eq(vu(x.recus, "vous mangez ensemble au garde-manger"), 1)
		T.eq(amebots.esprit.pause.commencer(ARCHI), 120, "pas deux repas de suite")
	end)

	T.it("trop peu de vivres : personne ne mange la part des blessés", function()
		banc({ "Archi", "Sillon" })
		local venus = {}
		garde_manger(7, venus)
		T.eq(amebots.esprit.pause.commencer(ARCHI), 120)
		T.eq(#venus, 0)
		garde_manger(8, venus)
		T.eq(amebots.esprit.pause.commencer(ARCHI), 150)
	end)

	T.it("sous le lag : ni trajet ni bavardage", function()
		local x = banc({ "Archi", "Sillon" }, { amebots_causerie = "86400" })
		local venus = {}
		garde_manger(50, venus)
		amebots.charge.calme = function() return false end
		T.eq(amebots.esprit.pause.commencer(ARCHI), 120)
		x.env:step(30)
		T.eq(#venus, 0)
		T.eq(vu(x.recus, "CAUSERIE"), 0)
	end)

	T.it("cancaner : sur un absent, d'après des faits, jamais méchant ; chacun son tour", function()
		T.env({})
		local c = amebots.causerie.nouvelle()
		local l = { { nom = "A", surnom = "Archi", libre = true, force = 0 }, { nom = "B", surnom = "Sillon", force = 0 },
			{ nom = "C", surnom = "le Chef", travail = "poser_voie", force = 0 },
			{ nom = "D", surnom = "Pioche", humeur = "un peu las", force = 0 } }
		local p = amebots.causerie.lancer(c, l, 100, nil, { qui = "A", parmi = { "B" } })
		T.eq(p.de .. p.a, "AB")
		T.contains(p.evenement, "c'est ta pause")
		T.contains(p.evenement, "cancaner un peu sur le Chef (son dernier travail : poser voie)")
		T.contains(p.evenement, "jamais méchant")
		p = amebots.causerie.lancer(c, l, 200, nil, { qui = "A", parmi = { "B" }, a_table = true })
		T.contains(p.evenement, "sur Pioche (il paraît un peu las)")
		T.eq(amebots.causerie.lancer(c, l, 300, nil, { qui = "A", parmi = { "Z" } }), nil)
	end)
end)
