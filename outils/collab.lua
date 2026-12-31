-- Outils de collaboration (docs/OUTILS.md §4, §4.1 ; docs/SPEC.md §7 ; jalon J8) : commander, repondre_commande,
-- livrer, voir_commandes, partager, envie, projet (communs), et donner (selon la fiche, jamais Archi). Le tableau des
-- commandes est dans collab.lua, projets et envies dans carnet.lua, les règles des dons dans dons.lua ; une livraison
-- est une tâche ordinaire (corps/taches.lua) : à pied, dans ses zones, coupée par /stop.
local communs = dofile(amebots.modpath .. "/outils/communs.lua")

local M = {}
local S = core.get_translator("amebots")

local LOIN = 64        -- au-delà, on ne court pas après le collègue : l'entrepôt
local CHANTIER = 24    -- des travaux se voient à moins de 24 blocs du lieu demandé

local aides = amebots.aides
local texte, refus, fait, nom_de = aides.texte, aides.refus, aides.fait, aides.nom_de
local function surnom(bot) return amebots.fiches.par_nom[bot].surnom end
local function propre(s, max) return amebots.carnet.propre(s, max) end

local pieds = aides.position

local BOTS = {}
for _, f in ipairs(amebots.fiches.liste) do BOTS[#BOTS + 1] = f.surnom end

-- Un minerai se commande tel qu'il sort de la mine : le bloc « minerai de fer » ne se ramasse pas, il donne du fer brut
-- (vraie commande de Treuil, 2026-12-31 : quatre blocs que personne ne pouvait livrer).
local function tel_qu_il_sort(id)
	for _, m in pairs(core.registered_ores or {}) do
		if m.ore == id then
			local d = (core.registered_nodes[id] or {}).drop
			local n = type(d) == "string" and ItemStack(d):get_name() or ""
			return core.registered_items[n] and n or id
		end
	end
	return id
end

-- Une commande que l'autre ne pourra jamais livrer (Inge demandait à Galène du fer de techage : 2026-12-31).
-- Tout se lit dans le registre du serveur, réglages et mods maison compris : l'objet ne se fait que dans une machine, et
-- il n'en pose pas ; ou rien ne dit comment l'obtenir, et il n'élève pas de bêtes. Renvoie la raison ; nil : il le
-- peut, ou il y en a déjà.
local SANS_MACHINE = { normal = true, shapeless = true, cooking = true }
local function a_l_outil(nom, outil) return table.indexof(amebots.fiches.par_nom[nom].outils, outil) > 0 end
local function hors_de_sa_portee(autre, id)
	if a_l_outil(autre.nom, "poser_machine") or core.check_player_privs(autre.nom, { give = true })
			or amebots.actions.inventaire.porte(autre.nom, id) > 0 or (amebots.coffre.contenu()[id] or 0) > 0 then
		return nil
	end
	local s, machine = amebots.savoir(), nil
	if s.naturel(id) then return nil end
	for _, r in ipairs(s.recettes(id)) do
		if SANS_MACHINE[r.type] or r.type:find("digging", 1, true) then return nil end
		machine = machine or r
	end
	if machine then
		return ("%s ne peut pas te le livrer : %s ne se fait que dans une machine, il n'en a pas (chercher_recette)"):format(
			autre.surnom, nom_de(id))
	elseif not a_l_outil(autre.nom, "recolter_betes") then
		return ("%s ne peut pas te le livrer : %s ne se fabrique pas ici, et ne se trouve pas non plus"):format(
			autre.surnom, nom_de(id))
	end
end

local function commander(bot, args)
	local autre = amebots.trouver(args.a)
	if not autre or autre.nom == bot then return refus("une commande se passe à un collègue") end
	local c = { de = bot, pour = autre.nom, type = args.type, raison = propre(args.raison, 120) }
	if args.type == "objets" then
		if not args.objet then return refus("quel objet ?") end
		local id, err = amebots.savoir().resoudre(args.objet)
		if not id then return refus(err) end
		c.objet, c.quantite = tel_qu_il_sort(id), math.floor(args.quantite or 1)
		local non = hors_de_sa_portee(autre, c.objet)
		if non then return refus(non) end
	elseif args.type == "aide" then -- lui montrer un outil (objet), ou faire ce qu'il n'arrive pas à faire
		c.travaux = propre(args.travaux or args.raison, 160)
		if args.objet then
			local id, err = amebots.savoir().resoudre(args.objet)
			if not id then return refus(err) end
			c.objet = id
		elseif c.travaux == "" then
			return refus("de l'aide pour quoi ?")
		end
		if args.lieu then
			local pos, inconnu = communs.lieu(bot, args.lieu)
			if not pos then return refus(inconnu) end
			c.pos = vector.round(pos)
			c.lieu = type(args.lieu) == "string" and args.lieu ~= "ici" and args.lieu or core.pos_to_string(c.pos)
			local l = amebots.telesiege.du_lieu(bot, args.lieu) -- son télésiège : lui demander d'y faire un tour (J9b)
			if l then
				if not l.essayee then return refus("un siège vide doit d'abord en faire le tour (poser_sieges)") end
				c.telesiege = l.id
			end
		end
	else
		c.travaux = propre(args.travaux, 160)
		if c.travaux == "" then return refus("quels travaux ?") end
		if not args.lieu then return refus("où ? il faut un lieu") end
		local pos, raison = communs.lieu(bot, args.lieu)
		if not pos then return refus(raison) end
		c.pos = vector.round(pos)
		if not amebots.presence.dans_territoire(c.pos) then return refus("hors du territoire des AmeBots") end
		c.lieu = type(args.lieu) == "string" and args.lieu or core.pos_to_string(c.pos)
	end
	local ok, raison = amebots.collab.commander(c)
	if not ok then return refus(raison) end
	return fait(("commande n° %d passée à %s : il va te répondre ; en attendant, fais autre chose"):format(c.id,
		autre.surnom))
end

-- À qui remettre en main propre : le client présent, pas trop loin, là où le livreur a le droit d'aller.
local function en_main_propre(bot, client)
	local moi, lui = pieds(bot), pieds(client)
	return moi and lui and vector.distance(moi, lui) <= LOIN and amebots.zones.circule(bot, lui)
end

-- Porte n × objet à un collègue : en main propre si on peut aller à lui, sinon à l'entrepôt. fini(ok, raison, nombre,
-- depose) ; depose : à l'entrepôt.
local function porter(bot, client, objet, n, fini)
	if not en_main_propre(bot, client) then
		return communs.au_coffre(bot, "deposer", objet, n, function(ok, raison, k) fini(ok, raison, k, true) end)
	end
	local remis = 0
	local function remettre(b, t, e)
		local moi, lui = pieds(b), pieds(client)
		if not moi or not lui then return "arret", S("il n'est plus là") end
		if vector.distance(moi, lui) > 3 then
			if not amebots.zones.circule(b, lui) then return "arret", S("il est parti là où tu ne vas pas") end
			e.pos = amebots.presence.entite.noeud(lui)
			e.depuis = amebots.approche.a_cote(b, e.pos)
			return "approcher"
		end
		amebots.approche.regarder(client, b)
		remis = amebots.coffre.passer(b, client, objet, n)
		if remis == 0 then return "arret", S("son sac est plein") end
		return "suivante"
	end
	amebots.taches.lancer(bot, "livrer", { { op = "livrer", pos = amebots.presence.entite.noeud(pieds(client)),
		faire = remettre } }, function(ok, raison, t)
		if remis == 0 then return fini(false, texte(tostring(raison or (t and t.derniere) or ok)), 0) end
		amebots.actions.inventaire.noter_commun(client, objet, remis)
		fini(true, nil, remis, false)
	end)
	return { ok = true, resume = ("tu portes %d × %s à %s"):format(n, nom_de(objet), surnom(client)), duree = "tache" }
end

-- Aider (commande de type « aide ») : à un lieu, avoir vraiment fait quelque chose là-bas ; sinon aller près de lui, et
-- lui montrer l'outil, si on sait soi-même s'en servir.
local MONTRER = 5 -- secondes côte à côte
local function aider(bot, c, fini)
	if c.telesiege then return amebots.esprit.telesieges.faire_un_tour(bot, c, fini) end
	if c.objet and not amebots.carnet.sait(bot, c.objet) then
		return refus(("tu ne sais pas te servir de : %s ; dis-le-lui (repondre_commande)"):format(nom_de(c.objet)))
	end
	if not c.objet and c.pos then
		if not amebots.annulation.a_travaille(bot, c.pos, CHANTIER, c.acceptee or c.cree) then
			return refus("rien n'est encore fait là-bas : aide-le d'abord")
		end
		amebots.collab.livree(c.id, 0, false)
		return fait(("tu as aidé %s, il est prévenu"):format(surnom(c.de)))
	end
	if not en_main_propre(bot, c.de) then return refus(("%s n'est pas là où tu peux aller"):format(surnom(c.de))) end
	local montre
	local function a_cote(b, _, e)
		local moi, lui = pieds(b), pieds(c.de)
		if not moi or not lui then return "arret", S("il n'est plus là") end
		if vector.distance(moi, lui) > 3 then
			e.pos = amebots.presence.entite.noeud(lui)
			e.depuis = amebots.approche.a_cote(b, e.pos)
			return "approcher"
		end
		local t = core.get_us_time() / 1e6
		if not montre then amebots.approche.regarder(c.de, b) end
		montre = montre or t
		return t - montre < MONTRER and "patienter" or "suivante"
	end
	amebots.taches.lancer(bot, "aider", { { op = "aider", pos = amebots.presence.entite.noeud(pieds(c.de)),
		faire = a_cote } }, function(ok, raison, t)
		if not ok or (t and t.sautees > 0) then
			return fini(false, texte(tostring(raison or (t and t.derniere))))
		end
		if c.objet then amebots.carnet.apprendre(c.de, c.objet) end
		amebots.collab.livree(c.id, 0, false)
		fini(true, c.objet and ("tu as montré à %s : %s"):format(surnom(c.de), nom_de(c.objet))
			or ("tu as aidé %s"):format(surnom(c.de)))
	end)
	return { ok = true, resume = ("tu vas aider %s"):format(surnom(c.de)), duree = "tache" }
end

local function livrer(bot, args, fini)
	local c = amebots.collab.commande(math.floor(args.id))
	if not c or c.pour ~= bot then return refus(("pas de commande n° %d pour toi"):format(args.id)) end
	if not amebots.collab.ouverte(c) then return refus("cette commande est déjà finie") end
	if c.type == "aide" then return aider(bot, c, fini) end
	if c.type == "travaux" then
		if c.statut ~= "acceptee" then return refus("accepte d'abord cette commande (repondre_commande)") end
		if not amebots.annulation.a_travaille(bot, c.pos, CHANTIER, c.acceptee) then
			return refus("rien n'est encore fait là-bas : fais les travaux d'abord")
		end
		amebots.collab.livree(c.id, 0, false)
		return fait(("travaux de la commande n° %d finis, %s est prévenu"):format(c.id, surnom(c.de)))
	end
	local inv = amebots.actions.inventaire
	if inv.porte(bot, c.objet) == 0 then
		return refus(("tu n'as pas de %s : procure-t'en d'abord"):format(nom_de(c.objet)))
	end
	local id, err = communs.a_partager(bot, c.objet) -- jamais les fournitures d'Archi
	if not id then return refus(err) end
	local n = math.min(math.floor(args.quantite or 999), c.quantite - c.livre, inv.porte(bot, id))
	return porter(bot, c.de, id, n, function(ok, raison, k, depose)
		if not ok then return fini(false, raison) end
		local _, reste = amebots.collab.livree(c.id, k, depose)
		fini(true, ("%s %d × %s%s %s%s"):format(depose and "déposé" or "remis", k, nom_de(id),
			depose and " à l'entrepôt pour" or " à", surnom(c.de),
			(reste or 0) > 0 and (" ; il en manque encore %d"):format(reste) or " : commande finie"))
	end)
end

-- Partager (SPEC §7.9) : donner à un collègue, sans commande, ce qu'on veut bien lui laisser.
local function partager(bot, args, fini)
	local autre = amebots.trouver(args.a)
	if not autre or autre.nom == bot then return refus("à un collègue") end
	if not pieds(autre.nom) then return refus(("%s n'est pas là"):format(autre.surnom)) end
	local id, err = communs.a_partager(bot, args.objet) -- jamais les fournitures d'Archi
	if not id then return refus(err) end
	local libre = amebots.carnet.a_donner(bot, id)
	if libre <= 0 then return refus("tu l'as promis à quelqu'un : livre d'abord ta commande") end
	local non = amebots.collab.cadeau_refuse(bot, autre.nom, id)
	if non then return refus(non) end
	return porter(bot, autre.nom, id, math.min(math.floor(args.quantite), libre), function(ok, raison, k, depose)
		if not ok then return fini(false, raison) end
		amebots.collab.cadeau(bot, autre.nom, id, k, propre(args.raison, 120), depose)
		fini(true, ("donné %d × %s à %s%s"):format(k, nom_de(id), autre.surnom, depose and " (à l'entrepôt)" or ""))
	end)
end

local function envie(bot, args)
	local id, err = amebots.savoir().resoudre(args.objet)
	if not id then return refus(err) end
	amebots.carnet.envier(bot, id, math.floor(args.quantite or 1), args.raison)
	return fait(("c'est noté : les autres sauront que tu aimerais %d × %s"):format(args.quantite or 1, nom_de(id)))
end

local function projet(bot, args)
	local carnet, op = amebots.carnet, args.operation
	if op == "voir" then
		local l = carnet.lignes(bot)
		return fait(#l > 0 and table.concat(l, " ; ") or "aucun projet en cours")
	end
	local p, err
	if op == "ajouter" then
		p, err = carnet.ajouter(bot, args)
		if not p then return refus(err) end
		if p.etat == "attente" then
			return fait(("projet « %s » : il faut l'accord de la Reine, tu l'as demandé"):format(p.nom))
		end
		return fait(("projet « %s » noté ; première étape : %s"):format(p.nom, p.etapes[1]))
	elseif op == "avancer" then
		p, err = carnet.avancer(bot, args.nom)
		if not p then return refus(err) end
		if p.etat == "fini" then return fait(("projet « %s » mené à bout, bravo"):format(p.nom)) end
		return fait(("projet « %s », étape suivante : %s"):format(p.nom, carnet.prochaine_etape(p)))
	end
	p, err = carnet.abandonner(bot, args.nom)
	if not p then return refus(err) end
	return fait(("projet « %s » abandonné"):format(p.nom))
end

M.liste = { "commander", "repondre_commande", "livrer", "voir_commandes", "partager", "envie", "projet" }

M.defs = {
	commander = {
		args = { a = { type = "enum", valeurs = BOTS, requis = true },
			type = { type = "enum", valeurs = { "objets", "travaux", "aide" }, requis = true },
			objet = { type = "string", max = 80 }, quantite = { type = "number", min = 1, max = 999 },
			travaux = { type = "string", max = 160 }, lieu = { type = "lieu" }, raison = { type = "string", max = 120 } },
		ligne = "commander(a, type objets|travaux|aide, objet, quantite | travaux, lieu, raison) — demander à un collègue",
		executer = commander,
	},
	repondre_commande = {
		args = { id = { type = "number", min = 1, max = 1000000, requis = true }, accepte = { type = "bool", requis = true },
			raison = { type = "string", max = 120 } },
		ligne = "repondre_commande(id, accepte, raison) — accepter ou refuser (la tienne : l'annuler)",
		executer = function(bot, args)
			local c, raison = amebots.collab.reponse(math.floor(args.id), bot, args.accepte, propre(args.raison, 120))
			if not c then return refus(raison) end
			return fait(("commande n° %d %s"):format(c.id, ({ acceptee = c.type ~= "objets" and
				"acceptée : fais ce qu'il demande, puis livrer" or "acceptée : procure-toi les objets, puis livrer",
				refusee = "refusée", annulee = "annulée" })[c.statut]))
		end,
	},
	livrer = {
		args = { id = { type = "number", min = 1, max = 1000000, requis = true },
			quantite = { type = "number", min = 1, max = 999 } },
		ligne = "livrer(id, quantite) — porter ce qu'on t'a commandé (travaux, aide : c'est fait)",
		executer = livrer,
	},
	voir_commandes = {
		args = {},
		ligne = "voir_commandes() — les commandes reçues et passées",
		executer = function(bot)
			local l, n = amebots.collab.lignes(bot)
			return fait(#l > 0 and (table.concat(l, " ; ") .. (n > #l and (" ; et %d autre(s)"):format(n - #l) or ""))
				or "aucune commande en cours")
		end,
	},
	partager = {
		args = { a = { type = "enum", valeurs = BOTS, requis = true }, objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 99, requis = true }, raison = { type = "string", max = 120 } },
		ligne = "partager(a, objet, quantite, raison) — donner à un collègue ce que tu veux bien lui laisser",
		executer = partager,
	},
	envie = {
		args = { objet = { type = "string", max = 80, requis = true }, quantite = { type = "number", min = 1, max = 99 },
			raison = { type = "string", max = 100 } },
		ligne = "envie(objet, quantite, raison) — dire ce que tu aimerais avoir",
		executer = envie,
	},
	projet = {
		args = { operation = { type = "enum", valeurs = { "voir", "ajouter", "avancer", "abandonner" }, requis = true },
			nom = { type = "string", max = 40 }, but = { type = "string", max = 160 },
			etapes = { type = "textes", max = 6, long = 80 } },
		ligne = "projet(operation voir|ajouter|avancer|abandonner, nom, but, etapes) — tes projets (avancer : étape faite)",
		executer = projet,
	},
}

-- Donner : à part des communs, seulement dans les fiches qui le nomment.
M.dons = { liste = { "donner" }, defs = {
	donner = {
		args = { joueur = { type = "string", max = 40, requis = true }, objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 32, requis = true } },
		ligne = "donner(joueur, objet, quantite) — offrir à un joueur à côté de toi un petit cadeau gagné par toi",
		executer = function(bot, args)
			local id, err = communs.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.objet)
			if not id then return refus(err) end
			local ok, raison = amebots.dons.donner(bot, args.joueur, id, math.floor(args.quantite))
			if not ok then return refus(raison) end
			return fait(("tu as offert %d × %s à %s"):format(args.quantite, nom_de(id), args.joueur))
		end,
	},
} }
function M.dons.disponible() return amebots.cfg.dons_actifs end

return M
