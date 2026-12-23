-- S'approcher pour parler (corps/approche.lua, SPEC §6.8) : à deux pas de l'autre, dans le cercle d'un groupe ; jamais
-- au prix d'un travail, ni hors des règles de déplacement. Les vrais trajets : tests/integration.
local T = ...
local json = require("tests.json")
local PIOCHE, GALENE, SILLON, CHEF = "AmeBot-Miner1", "AmeBot-Miner2", "AmeBot-Fermier1", "AmeBot-Cheminot1"

-- Bots placés ; les trajets sont notés, et finissent quand le test appelle arriver(bot).
local function banc(places, reponse)
	local r = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye", amebots_reflexion_inactif = "3600",
		amebots_max_appels_minute = "60", amebots_causerie = "0" }
	local env = T.env({ settings = r, ollama = function()
		return json.encode(reponse or { pensee = "x", dire = "Ça va, toi ?", a = "", memoire = "", emotion = "neutre",
			action = { outil = "attendre", args = { secondes = 600 } } })
	end })
	local b = { env = env, trajets = {}, refus = 0, yaw = {} }
	for nom in pairs(places) do env:command("amelaye", "amebots", "invoquer " .. nom) end
	env:step(20)
	amebots.dialogue.reinitialiser()
	b.debut = #env:messages()
	for nom, p in pairs(places) do
		local o = amebots.presence.entite.objet(nom)
		o:set_pos({ x = p[1], y = 9.5, z = p[2] })
		o.set_yaw = function(_, y) b.yaw[nom] = y end
	end
	local d = amebots.deplacement
	d.chemin = function(_, a, c) if not b.sans_chemin then return { a, c } end end
	d.aller = function(bot, cible, _, rappel)
		b.trajets[#b.trajets + 1] = { bot = bot, cible = cible }
		d.en_cours[bot] = { cible = cible, rappel = rappel, chemin = { cible }, i = 1 }
		return true
	end
	d.annuler = function(bot)
		local e = d.en_cours[bot]
		d.en_cours[bot] = nil
		if e then e.rappel(false) end
	end
	d.pas = function() end
	amebots.disjoncteur.refus = function() b.refus = b.refus + 1 end
	function b.arriver(bot)
		local e = d.en_cours[bot]
		d.en_cours[bot] = nil
		amebots.presence.entite.objet(bot):set_pos({ x = e.cible.x, y = 9.5, z = e.cible.z })
		e.rappel(true)
	end
	function b.dits() return #env:messages() - b.debut end
	return b
end

local function ecart(a, b)
	return vector.distance(amebots.presence.entite.objet(a):get_pos(), amebots.presence.entite.objet(b):get_pos())
end

T.describe("approche : où se placer (logique pure)", function()
	T.it("le groupe : le plus proche et ceux qui l'entourent ; personne à portée : rien", function()
		banc({})
		local A = amebots.approche
		local centre, rayon, membres = A.groupe({ x = 0, y = 0, z = 0 }, { { nom = "loin", pos = { x = 15, y = 0, z = 9 } },
			{ nom = "a", pos = { x = 8, y = 0, z = 0 } }, { nom = "b", pos = { x = 12, y = 0, z = 0 } } })
		T.eq(table.concat(membres, ","), "a,b")
		T.eq(centre.x, 10)
		T.eq(rayon, 2)
		local _, _, avec_loin = A.groupe({ x = 0, y = 0, z = 0 }, { { nom = "a", pos = { x = 3, y = 0, z = 0 } },
			{ nom = "b", pos = { x = 12, y = 0, z = 0 } } }, "b")
		T.eq(table.concat(avec_loin, ","), "b", "celui à qui il parle, pas le plus proche")
		T.eq(A.groupe({ x = 0, y = 0, z = 0 },
			{ { nom = "a", pos = { x = 17, y = 0, z = 0 } } }), nil, "à 17 blocs : trop loin")
	end)

	T.it("les places : toutes à deux pas, la plus proche d'abord, sans doublon", function()
		banc({})
		local t, vues = amebots.approche.autour({ x = 10, y = 9, z = 0 }, { x = 0, y = 9, z = 0 }, 2), {}
		T.eq(t[1].x .. "," .. t[1].z, "8,0")
		for _, p in ipairs(t) do
			local k = p.x .. "," .. p.z
			T.eq(vues[k], nil)
			vues[k] = true
			local d = math.sqrt((p.x - 10) ^ 2 + p.z ^ 2)
			T.ok(d >= 1.4 and d <= 2.9, k)
		end
	end)
end)

T.describe("approche : comme deux personnes", function()
	T.it("il va vers l'autre, à deux pas ; ils se regardent en arrivant", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "en route")
		T.eq(#b.trajets, 1)
		b.arriver(PIOCHE)
		T.ok(ecart(PIOCHE, GALENE) <= 2.5)
		T.ok(math.abs(b.yaw[PIOCHE] + math.pi / 2) < 0.01, "Pioche regarde vers l'est")
		T.ok(math.abs(b.yaw[GALENE] - math.pi / 2) < 0.01, "Galène vers l'ouest")
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "la", "déjà là : il ne bouge plus")
		T.eq(#b.trajets, 1)
	end)

	T.it("un groupe : il rejoint le cercle, sans se mettre au milieu", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 }, [SILLON] = { 16, 0 }, [CHEF] = { 14, 3 } })
		T.eq(amebots.approche.vers(PIOCHE, { GALENE, SILLON, CHEF }), "en route")
		b.arriver(PIOCHE)
		for _, x in ipairs({ GALENE, SILLON, CHEF }) do T.ok(ecart(PIOCHE, x) > 1 and ecart(PIOCHE, x) < 8, x) end
		T.ok(b.yaw[GALENE] and b.yaw[SILLON] and b.yaw[CHEF], "tous se tournent vers lui")
	end)

	T.it("des bots épars ne font pas un cercle : il va jusqu'à celui à qui il parle", function()
		local b = banc({ [GALENE] = { 3, 3 }, [SILLON] = { -3, -3 }, [CHEF] = { 3, -3 }, [PIOCHE] = { -3, 3 } })
		T.eq(amebots.approche.vers(GALENE, amebots.approche.entourage(GALENE, SILLON), SILLON), "en route")
		b.arriver(GALENE)
		T.ok(ecart(GALENE, SILLON) <= 4, "près de lui")
	end)

	T.it("il travaille, ou l'autre est trop loin : il parle de loin, et rien n'est interrompu", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		local tache = amebots.taches.lancer(PIOCHE, "galerie", { { op = "creuser", pos = { x = 0, y = 5, z = 0 },
			faire = function() return "patienter" end } }, function() end)
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "en route", "Galène, libre, vient à lui")
		T.eq(b.trajets[1].bot, GALENE)
		T.eq(amebots.taches.en_cours[PIOCHE], tache)
		b = banc({ [PIOCHE] = { -9, 0 }, [GALENE] = { 9, 0 } })
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "de loin")
		T.eq(#b.trajets, 0)
	end)

	T.it("pas de chemin, ou pas le droit d'y aller : l'autre vient, ou la base ; jamais compté comme un refus", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		b.sans_chemin = true
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "de loin")
		T.eq(b.refus, 0)
		b.sans_chemin = false
		local z = amebots.zones
		z.a_des_zones = function() return true end
		z.dans_ses_zones_xz = function(bot, p) return bot == GALENE and p.x < 5 end -- lui ne peut pas aller chez elle
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "en route")
		T.eq(b.trajets[1].bot, GALENE)
		b.arriver(GALENE)
		amebots.presence.entite.objet(GALENE):set_pos({ x = 12, y = 9.5, z = 0 })
		z.dans_ses_zones_xz = function(_, p) return p.z > 8 end -- seulement la base commune
		amebots.presence.place_base = function() return { x = 6, y = 9, z = 12 } end -- sans repère « base »
		T.eq(amebots.approche.vers(PIOCHE, { GALENE }), "en route")
		T.eq(b.trajets[2].bot .. b.trajets[3].bot, PIOCHE .. GALENE, "ils se retrouvent à la base")
		T.eq(b.refus, 0)
	end)

	T.it("causerie : la phrase attend qu'il soit arrivé ; un /stop en chemin la fait taire", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		T.ok(amebots.esprit.causer())
		b.env:step(5)
		T.eq(#b.trajets, 1)
		T.eq(b.dits(), 0, "il marche encore")
		b.arriver(b.trajets[1].bot)
		b.env:step(2)
		T.ok(b.dits() >= 1, "arrivé, il parle")
		b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		T.ok(amebots.esprit.causer())
		b.env:step(5)
		b.env:command("amelaye", "stop", "tous")
		b.env:step(30)
		T.eq(b.dits(), 0)
	end)

	T.it("bloqué en chemin : il finit par parler quand même", function()
		local b = banc({ [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 } })
		T.ok(amebots.esprit.causer())
		b.env:step(30)
		T.ok(b.dits() >= 1)
	end)

	T.it("hors causerie : il s'approche s'il n'a rien à faire ; une action commence, il laisse là", function()
		local function decision(outil, args, texte)
			return { pensee = "x", dire = texte or "Galène, tu as du fer ?", a = texte and "" or "Galène", memoire = "",
				emotion = "neutre", action = { outil = outil, args = args } }
		end
		local places = { [PIOCHE] = { 0, 0 }, [GALENE] = { 12, 0 }, [SILLON] = { 14, 0 } }
		local b = banc(places)
		amebots.esprit.executer(PIOCHE, decision("attendre", { secondes = 60 }),
			amebots.journal.noter(PIOCHE, { evenements = { "x" } }), {})
		T.eq(b.trajets[1].bot, PIOCHE)
		amebots.esprit.executer(PIOCHE, decision("inventaire", {}),
			amebots.journal.noter(PIOCHE, { evenements = { "x" } }), {})
		T.eq(amebots.deplacement.en_cours[PIOCHE], nil, "au travail")
		b = banc(places)
		amebots.esprit.executer(PIOCHE, decision("attendre", { secondes = 60 }, "Les amis, regardez ça !"),
			amebots.journal.noter(PIOCHE, { evenements = { "x" } }), {})
		T.eq(#b.trajets, 1, "vers le groupe")
		T.ok(b.trajets[1].cible.x >= 8)
	end)
end)
