-- Relations entre bots (relations.lua, SPEC §7.8) : amitié, amour, chamaillerie, jalousie, rivalité, empathie. Elles
-- naissent de faits, colorent le ton et les causeries, et ne touchent ni à la sécurité ni à l'aide.
local T = ...
local ROOT = T.Mock.ROOT
local R = dofile(ROOT .. "/relations.lua")
local F = dofile(ROOT .. "/fiches.lua")
local json = require("tests.json")
local ARCHI, INGE, CHEF = "AmeBot-Builder1", "AmeBot-Inge1", "AmeBot-Cheminot1"
local PIOCHE, GALENE, SILLON = "AmeBot-Miner1", "AmeBot-Miner2", "AmeBot-Fermier1"

local function lire(chemin)
	local h = assert(io.open(chemin))
	local s = h:read("*a")
	h:close()
	return s
end

local function banc(bots, reglages)
	local r = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye", amebots_reflexion_inactif = "3600",
		amebots_joueurs_confiance = "Eolink", amebots_max_appels_minute = "60", amebots_causerie = "0" }
	for k, v in pairs(reglages or {}) do r[k] = v end
	local recus = {}
	local env = T.env({ settings = r, ollama = function(_, corps)
		if not corps.messages[2].content:find("PRISE DE POSTE", 1, true) then recus[#recus + 1] = corps end
		return json.encode({ pensee = "x", dire = "", a = "", memoire = "", emotion = "neutre",
			action = { outil = "attendre", args = { secondes = 600 } } })
	end })
	for _, b in ipairs(bots) do env:command("amelaye", "amebots", "invoquer " .. b) end
	env:step(20)
	return env, recus
end

T.describe("relations : sentiments (logique pure)", function()
	T.it("ils naissent de faits, une fois par minute, et reviennent lentement au fond du caractère", function()
		local fond = { amitie = 40 }
		local l = R.sain(nil, 0, fond)
		T.ok(R.ressentir(l, "soin_recu", 0, { fond = fond }))
		T.eq(l.v.amitie, 52, "plus il l'aime déjà, moins un geste compte")
		T.eq(R.ressentir(l, "soin_recu", 30, { fond = fond }), false, "le même, trop tôt")
		T.eq(R.ressentir(l, "inconnu", 99, {}), false)
		R.estomper(l, 30 * 86400, fond)
		T.ok(l.v.amitie > 43 and l.v.amitie < 46, "il s'éloigne lentement")
		R.estomper(l, 3000 * 86400, fond)
		T.ok(l.v.amitie >= 40 and l.v.amitie < 41, "le fond reste")
	end)

	T.it("se chamailler puis se réconcilier : un repas, un mot gentil ou un malheur effacent la brouille", function()
		for _, paix in ipairs({ "soin_recu", "compliment", "malheur" }) do
			local l = R.sain(nil, 0)
			R.ressentir(l, "reproche", 0)
			T.eq(l.v.chamaille, 45)
			R.ressentir(l, paix, 1)
			T.ok((l.v.chamaille or 0) <= 25, paix)
		end
	end)

	T.it("amour : si son cœur est libre, et après une vraie amitié ; borné à 100", function()
		local l = R.sain(nil, 0)
		R.ressentir(l, "compliment", 0, { amour = true })
		T.eq(l.v.amour, nil, "pas d'amitié encore")
		l.v.amitie = 60
		R.ressentir(l, "compliment", 100, { amour = false })
		T.eq(l.v.amour, nil, "son cœur est pris")
		for k = 1, 40 do R.ressentir(l, "compliment", 100 + 60 * k, { amour = true }) end
		T.ok(l.v.amour > 90 and l.v.amour <= 100)
	end)

	T.it("en mots : accordés, deux au plus ; rien quand c'est faible", function()
		T.eq(R.decrire({ v = { amitie = 70, chamaille = 30, rivalite = 26 } }, "masculin", "feminin"),
			"c'est ta grande amie, vous vous chamaillez")
		T.eq(R.decrire({ v = { jalousie = 40 } }, "feminin", "masculin"), "tu es un peu jalouse")
		T.eq(R.decrire({ v = { amour = 80 } }, "feminin", "masculin"), "tu es amoureuse en secret")
		T.eq(R.decrire({ v = { amitie = 10 } }, "feminin", "masculin"), nil)
		T.eq(R.sujet({ v = { rivalite = 60, amitie = 30 } }).taquin, true)
	end)
end)

T.describe("relations : tournants (logique pure)", function()
	-- Un événement, et le tournant qu'il provoque.
	local function vivre(l, nom, t, o)
		local avant = {}
		for k, v in pairs(l.v) do avant[k] = v end
		R.ressentir(l, nom, t, o)
		local quoi = R.cap(l, avant, nom)
		return quoi and R.tourner(l, quoi, t) and quoi or nil
	end

	T.it("brouille puis paix : ils en sortent plus proches qu'avant, pour toujours", function()
		local l = R.sain(nil, 0, { amitie = 30 })
		T.eq(vivre(l, "reproche", 0), nil)
		T.eq(vivre(l, "reproche", 100), "brouille")
		local froid = l.v.amitie
		T.eq(vivre(l, "soin_recu", 200), nil, "un premier pas ne suffit pas")
		T.eq(vivre(l, "compliment", 300), nil)
		T.eq(vivre(l, "compliment", 400), "paix")
		T.ok(l.v.amitie > froid + 30)
		T.eq(R.fond({ amitie = 30 }, l.acquis).amitie, 30, "la brouille retire 5, la paix en rend 5")
		T.eq(l.histoire[1].quoi .. l.histoire[2].quoi, "paixbrouille")
		T.contains(R.decrire(l, "feminin", "masculin", 500), "vous venez de faire la paix")
	end)

	T.it("une amitié née en jeu laisse une marque : des mois après, il l'aime encore bien", function()
		local l = R.sain(nil, 0)
		local quoi
		for k = 1, 20 do quoi = vivre(l, "bavardage", k * 100) or vivre(l, "soin_recu", k * 100) or quoi end
		T.eq(quoi, "amitie")
		R.estomper(l, 400 * 86400, R.fond(nil, l.acquis))
		T.ok(l.v.amitie >= 15 and l.v.amitie < 20)
	end)

	T.it("coup de cœur, amour réciproque, rupture : tout peut changer", function()
		local l = R.sain(nil, 0)
		l.v = { amitie = 70, amour = 20 }
		T.eq(vivre(l, "soin_recu", 0, { amour = true }), "coup_de_coeur")
		l.v.amour = 90
		T.ok(R.tourner(l, "aveu", 10))
		T.contains(R.decrire(l, "feminin", "masculin", 11), "vous vous aimez")
		vivre(l, "reproche", 100)
		T.eq(vivre(l, "reproche", 200), "rupture")
		T.eq(l.aveu, nil)
		T.ok(l.v.amour < 40)
	end)

	T.it("rivaux qui s'entraident : respect ; le même tournant, une fois par semaine ; acquis bornés", function()
		local l = R.sain(nil, 0)
		l.v = { rivalite = 70 }
		T.eq(vivre(l, "soin_recu", 0), "respect")
		l.v.rivalite = 70
		T.eq(vivre(l, "soin_recu", 1000), nil, "pas deux fois de suite")
		for k = 1, 30 do R.tourner(l, "respect", k * 8 * 86400) end
		T.eq(l.acquis.amitie, 40)
		T.ok(#l.histoire <= 6)
	end)
end)

T.describe("relations : dans les fiches", function()
	T.it("liens de caractère résolus entre les bots", function()
		banc({})
		local par = amebots.fiches.par_nom
		T.eq(par[PIOCHE].liens[GALENE].amitie, 70)
		T.eq(par[SILLON].liens[CHEF].chamaille, 30)
	end)

	T.it("lien mal écrit, amour décrété, bot inconnu : refusés", function()
		local texte = lire(ROOT .. "/bots/personas/" .. PIOCHE .. ".md")
		for _, mauvais in ipairs({ "Galène amitie", "Galène haine 50", "Galène amitie 300", "Galène amour 80" }) do
			local f, err = F.analyser((texte:gsub("\nliens: [^\n]*", "\nliens: " .. mauvais)))
			T.eq(f, nil)
			T.contains(err, "lien invalide")
		end
		local _, erreurs = F.charger("d", function() return { PIOCHE .. ".md" } end, function() return texte end)
		T.contains(table.concat(erreurs, "|"), "lien avec un bot inconnu : Galène")
	end)
end)

T.describe("relations : dans la vie des bots", function()
	T.it("empathie : un malheur touche plus un ami qu'un indifférent, et efface les brouilles", function()
		banc({ PIOCHE, GALENE, SILLON, CHEF })
		T.ok(amebots.relations.empathie(PIOCHE, GALENE) > 1.5)
		T.eq(amebots.relations.empathie(ARCHI, GALENE), 0.8)
		T.eq(amebots.relations.valeur(SILLON, CHEF, "chamaille") > 25, true)
		amebots.sante.blesser(CHEF, 20, "chute")
		T.ok(amebots.relations.valeur(SILLON, CHEF, "chamaille") < 1, "on oublie la dispute")
		local peine = {}
		for _, b in ipairs({ GALENE, SILLON }) do
			amebots.etat.bot(amebots.e, b).humeur = nil
			amebots.relations.malheur(PIOCHE)
			peine[b] = amebots.etat.bot(amebots.e, b).humeur.v.tristesse
		end
		T.ok(peine[GALENE] > peine[SILLON], "Galène a plus de peine pour Pioche")
		T.contains(amebots.humeur.phrase(GALENE, true), "Pioche a fait un malaise")
	end)

	T.it("on partage une peine ou une joie, pas l'ennui ; celui qui parle est soulagé", function()
		banc({ PIOCHE, GALENE, SILLON })
		local function humeur(b, v) amebots.etat.bot(amebots.e, b).humeur = { t = os.time(), v = v, causes = {} } end
		humeur(SILLON, { ennui = 100 })
		humeur(GALENE, {})
		amebots.relations.causerie(SILLON, GALENE, false)
		T.eq(amebots.etat.bot(amebots.e, GALENE).humeur.v.tristesse, nil, "l'ennui de Sillon n'attriste pas Galène")
		T.eq(amebots.etat.bot(amebots.e, SILLON).humeur.v.ennui, 50)
		humeur(PIOCHE, { tristesse = 80 })
		amebots.relations.causerie(PIOCHE, GALENE, false)
		T.ok(amebots.etat.bot(amebots.e, GALENE).humeur.v.tristesse > 20)
	end)

	T.it("un repas apporté rapproche les deux", function()
		banc({ PIOCHE, SILLON })
		amebots.sante.soin_de = function() return 5 end
		amebots.actions.inventaire.get(SILLON):set_stack("main", 1, ItemStack("farming:bread 3"))
		amebots.etat.bot(amebots.e, PIOCHE).pv = 12
		local avant = amebots.relations.valeur(PIOCHE, SILLON, "amitie")
		amebots.sante.nourrir(SILLON, PIOCHE, "farming:bread")
		T.ok(amebots.relations.valeur(PIOCHE, SILLON, "amitie") >= avant + 10)
	end)

	T.it("la Reine complimente Inge : Archi envie un peu ; un joueur ordinaire n'y change rien", function()
		local env = banc({ ARCHI, INGE })
		env:say("alice", "Bravo Inge, beau travail !")
		T.eq(amebots.relations.valeur(ARCHI, INGE, "jalousie"), 0)
		env:say("amelaye", "Bravo Inge, beau travail !")
		T.ok(amebots.relations.valeur(ARCHI, INGE, "jalousie") > 20)
		T.eq(amebots.relations.valeur(INGE, ARCHI, "jalousie"), 0)
	end)

	T.it("rivalité entre gens du même métier seulement", function()
		banc({ PIOCHE, GALENE, SILLON })
		amebots.relations.reussite(GALENE)
		T.ok(amebots.relations.valeur(PIOCHE, GALENE, "rivalite") > 0)
		T.eq(amebots.relations.valeur(SILLON, GALENE, "rivalite"), 0)
	end)

	T.it("amour : un seul élu ; jaloux quand il bavarde avec un autre ; possible entre tous", function()
		banc({ ARCHI, INGE, CHEF, GALENE })
		local rel = amebots.relations
		amebots.etat.bot(amebots.e, INGE).liens[ARCHI].v = { amitie = 80, amour = 60 }
		rel.causerie(CHEF, ARCHI, false)
		T.ok(rel.valeur(INGE, CHEF, "jalousie") > 15, "jaloux du Chef")
		amebots.etat.bot(amebots.e, INGE).liens[CHEF].v = { amitie = 90 }
		rel.evenement(INGE, "compliment", CHEF)
		T.eq(rel.valeur(INGE, CHEF, "amour"), 0, "son cœur est déjà pris")
		amebots.etat.bot(amebots.e, INGE).liens[GALENE].v = { amitie = 90 }
		amebots.etat.bot(amebots.e, INGE).liens[ARCHI].v = {}
		rel.evenement(INGE, "compliment", GALENE)
		T.ok(rel.valeur(INGE, GALENE, "amour") > 0, "son cœur est libre à nouveau")
		T.eq(rel.evenement(INGE, "compliment", "alice"), false, "jamais envers un joueur")
	end)

	T.it("le modèle lit ses liens, l'interlocuteur d'abord ; /amebots liens : l'administratrice seule ; sauvés", function()
		local env, recus = banc({ PIOCHE, GALENE, SILLON })
		amebots.esprit.declencher(PIOCHE, 2, "bonjour", { interlocuteur = SILLON, statut = "BOT" })
		env:step(3)
		local usr = recus[1].messages[2].content
		T.contains(usr, "# Les autres et toi\n- Sillon : tu l'aimes bien\n- Galène : c'est ta grande amie")
		T.contains(usr, "Tu aides et tu obéis de la même façon")
		for _, qui in ipairs({ "alice", "Eolink" }) do
			T.eq((env:command(qui, "amebots", "liens Pioche")), false, qui .. " ne lit pas dans les cœurs")
			local _, s = env:command(qui, "amebots", "status Pioche")
			T.not_contains(s, "ami")
		end
		local _, s = env:command("amelaye", "amebots", "liens Pioche")
		T.contains(s, "Pioche → ")
		T.contains(s, "Galène : amitié 70")
		amebots.sauver()
		local relu = amebots.etat.restaurer(amebots.stockage:get_string("etat"), core.parse_json)
		T.ok(relu.bots[PIOCHE].liens[GALENE].v.amitie > 60)
	end)

	T.it("un tournant devient un souvenir, une bulle, puis une confidence à un ami ; l'avoir dit soulage", function()
		local env, recus = banc({ PIOCHE, GALENE, SILLON, CHEF }, { amebots_causerie = "900" })
		local rel = amebots.relations
		amebots.etat.bot(amebots.e, SILLON).liens = nil
		T.ok(rel.valeur(SILLON, PIOCHE, "amitie") > 0)
		amebots.etat.bot(amebots.e, SILLON).liens[PIOCHE].v.amitie = 60 -- Pioche est son ami
		rel.valeur(SILLON, CHEF, "chamaille")
		amebots.etat.bot(amebots.e, SILLON).liens[CHEF].v.chamaille = 50
		T.ok(rel.evenement(SILLON, "reproche", CHEF))
		local m = amebots.esprit.memoire.liste(SILLON)
		T.eq(m[#m].texte, "le Chef et moi, on est en froid.")
		local vue
		for _, e in ipairs(amebots.presence.entite.objet(SILLON):get_children()) do
			if e:get_luaentity().name == "amebots:bulle" then vue = e.props.textures[1] end
		end
		T.eq(vue, "amebots_humeur_colere.png")
		T.eq(rel.a_confier(SILLON, GALENE), nil, "pas à n'importe qui")
		T.eq(rel.a_confier(SILLON, CHEF), nil, "pas à l'intéressé")
		T.ok(amebots.esprit.causer(amebots.causerie.SUR_LE_COEUR))
		env:step(3)
		T.contains(recus[1].messages[2].content, "parler un moment avec Pioche. Sujet : tu es en froid avec le Chef : "
			.. "confie à Pioche ce que tu as sur le cœur")
		T.ok(rel.valeur(SILLON, CHEF, "chamaille") < 75, "se confier soulage")
		T.eq(rel.a_confier(SILLON, PIOCHE), nil, "on ne le raconte qu'une fois")
	end)

	T.it("coup de cœur : confié sans nom ; deux cœurs qui se répondent se comprennent", function()
		banc({ ARCHI, INGE, CHEF })
		local rel = amebots.relations
		local function lien(a, b, v) rel.valeur(a, b, "amitie"); amebots.etat.bot(amebots.e, a).liens[b].v = v end
		lien(ARCHI, CHEF, { amitie = 60 })
		lien(ARCHI, INGE, { amitie = 70, amour = 20 })
		rel.evenement(ARCHI, "compliment", INGE)
		rel.evenement(ARCHI, "soin_recu", INGE)
		local s = rel.a_confier(ARCHI, CHEF)
		local c = amebots.causerie.lancer(amebots.causerie.nouvelle(), { { nom = ARCHI, surnom = "Archi", libre = true,
			confidence = function(x) return rel.a_confier(ARCHI, x) end }, { nom = CHEF, surnom = "le Chef" } }, 0)
		T.contains(c.evenement, "confie-le au Chef à demi-mot")
		T.eq(c.sur, INGE)
		T.contains(s.texte, "à demi-mot, sans dire qui")
		T.not_contains(s.texte, "Inge")
		lien(ARCHI, INGE, { amitie = 80, amour = 70 })
		lien(INGE, ARCHI, { amitie = 80, amour = 70 })
		rel.causerie(ARCHI, INGE, false)
		T.contains(table.concat(rel.lignes(INGE), "|"), "vous vous aimez")
		T.contains(table.concat(rel.lignes(ARCHI), "|"), "vous vous aimez")
	end)

	T.it("amebots_emotions = false : aucun lien, nulle part", function()
		local env, recus = banc({ PIOCHE, GALENE }, { amebots_emotions = "false" })
		amebots.esprit.declencher(PIOCHE, 0, "x")
		env:step(3)
		T.not_contains(recus[1].messages[2].content, "Les autres et toi")
		T.eq(amebots.etat.bot(amebots.e, PIOCHE).liens, nil)
	end)

	T.it("la sécurité n'en dépend pas : garde-fous, soupapes, autorité et outils ne lisent pas les liens", function()
		local permis = { ["init.lua"] = true, ["relations.lua"] = true, ["sante.lua"] = true, ["dialogue.lua"] = true,
			["admin.lua"] = true, ["esprit/esprit.lua"] = true }
		local p = io.popen('cd "' .. ROOT .. '" && grep -l "amebots.relations" *.lua corps/*.lua esprit/*.lua outils/*.lua '
			.. 'plans/*.lua')
		local vus = 0
		for f in p:lines() do
			vus = vus + 1
			local h = assert(io.open(T.Mock.ROOT .. "/" .. f))
			local s = h:read("*a")
			h:close()
			-- J8 : une commande livrée ou refusée change un lien ; jamais un lien ne change une réponse
			if f == "collab.lua" then s = s:gsub("amebots%.relations%.evenement%(", "") end
			T.ok(permis[f] or not s:find("amebots.relations", 1, true), f .. " lit les liens")
		end
		p:close()
		T.ok(vus >= 5, "le test voit les fichiers")
	end)
end)
