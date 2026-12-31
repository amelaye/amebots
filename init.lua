-- AmeBots : chargement ordonné des modules, rien d'autre (CLAUDE.md §4).
-- Les modules arrivent jalon par jalon (docs/PLAN.md). Une seule globale : amebots.

amebots = {
	version = "0.5.0-dev",
	modpath = core.get_modpath("amebots"),
	stockage = core.get_mod_storage(),
}
local mp = amebots.modpath
amebots.aides = dofile(mp .. "/aides.lua") -- petites fonctions partagées

-- Réglages
local erreurs
local config = dofile(mp .. "/config.lua")
local function reglage(k) return core.settings:get(k) end
amebots.cfg, erreurs = config.lire(reglage)
for _, err in ipairs(erreurs) do core.log("error", "[amebots] " .. err) end

-- Fiches des personnages (données, jamais exécutées)
local fiches = dofile(mp .. "/fiches.lua")
amebots.fiches, erreurs = fiches.charger(mp .. "/bots/personas", function(d) return core.get_dir_list(d, false) end,
	function(chemin)
		local f = io.open(chemin, "r")
		if not f then return nil end
		local t = f:read("*a")
		f:close()
		return t
	end)
for _, err in ipairs(erreurs) do core.log("error", "[amebots] fiche refusée : " .. err) end
amebots.normaliser = fiches.normaliser
-- Modèle d'Ollama de chaque bot : celui de sa fiche, sauf réglage de l'administratrice (bot, puis gabarit)
amebots.cfg.modeles, erreurs = config.modeles(reglage, amebots.cfg, amebots.fiches.liste, fiches.normaliser)
for _, err in ipairs(erreurs) do core.log("error", "[amebots] " .. err) end
for _, service in ipairs({ "mammouth", "groq", "horde" }) do
	amebots.cfg[service .. "_modeles"], erreurs = config.service(service, reglage, amebots.fiches.liste, fiches.normaliser)
	for _, err in ipairs(erreurs) do core.log("error", "[amebots] " .. err) end
end
function amebots.trouver(texte) return fiches.trouver(amebots.fiches, texte) end

-- Autorité : le statut vient du nom authentifié, jamais du contenu d'un message (docs/SPEC.md §9.1)
local autorite = dofile(mp .. "/autorite.lua")
function amebots.statut(nom)
	return autorite.statut(nom, amebots.cfg, amebots.fiches, core.check_player_privs(nom, { server = true }))
end

-- État (présence, pauses, arrêt d'urgence), persistant
amebots.etat = dofile(mp .. "/etat.lua")
amebots.e = amebots.etat.restaurer(amebots.stockage:get_string("etat"), core.parse_json)
function amebots.sauver()
	amebots.aides.ecrire("etat", amebots.e)
end

-- Soupapes (jalon J2 : alertes et incidents), comptes, corps, commandes, boucle
amebots.disjoncteur = dofile(mp .. "/disjoncteur.lua")
amebots.disjoncteur.init(amebots.stockage)
amebots.disjoncteur.au_demarrage() -- les quarantaines pour de simples ratés tombent
amebots.disjoncteur.accueillir()
amebots.comptes = dofile(mp .. "/comptes.lua")
amebots.comptes.init(amebots.fiches)
amebots.presence = dofile(mp .. "/corps/presence.lua")
amebots.voyage = dofile(mp .. "/corps/voyage.lua")
amebots.suite = dofile(mp .. "/corps/suite.lua") -- suivre la Reine à pied, si elle le demande

-- Garde-fous (jalon J3) : zones et repères, journal d'annulation, sentinelle, garde.lua, actions du Corps
amebots.zones = dofile(mp .. "/zones.lua")
amebots.zones.init(amebots.stockage)
amebots.annulation = dofile(mp .. "/annulation.lua")
amebots.annulation.init(amebots.fiches, amebots.stockage)
amebots.sentinelle = dofile(mp .. "/sentinelle.lua")
amebots.sentinelle.init()
amebots.garde = dofile(mp .. "/garde.lua")
amebots.four = dofile(mp .. "/corps/four.lua")
amebots.four.init(amebots.stockage)
amebots.coffre = dofile(mp .. "/corps/coffre.lua")
amebots.machines = dofile(mp .. "/corps/machines.lua")
amebots.machines.init(amebots.stockage)
amebots.digtron = dofile(mp .. "/corps/digtron.lua")
amebots.digtron.init(amebots.stockage)
amebots.actions = dofile(mp .. "/corps/actions.lua")
amebots.tronconneuse = dofile(mp .. "/corps/tronconneuse.lua")
amebots.objets = dofile(mp .. "/corps/objets.lua")
amebots.telesiege = dofile(mp .. "/corps/telesiege.lua")
amebots.telesiege.init(amebots.stockage)
amebots.voie = dofile(mp .. "/corps/voie.lua")
amebots.voie.init(amebots.stockage)
amebots.deplacement = dofile(mp .. "/corps/deplacement.lua")
amebots.charge = dofile(mp .. "/charge.lua") -- le lag : le travail des bots ralentit, puis s'arrête
amebots.taches = dofile(mp .. "/corps/taches.lua")
amebots.approche = dofile(mp .. "/corps/approche.lua")
amebots.etabli = dofile(mp .. "/corps/etabli.lua") -- les objets de base d'un joueur, vraies recettes
amebots.installation = dofile(mp .. "/corps/installation.lua") -- la base s'ouvre, chacun s'équipe
amebots.lit = dofile(mp .. "/corps/lit.lua") -- chacun fabrique et pose le sien
amebots.sommeil = dofile(mp .. "/corps/sommeil.lua") -- la nuit : son lit, sa page, puis au lit
amebots.en_main = dofile(mp .. "/corps/en_main.lua") -- l'outil qu'on lui voit en main, et son bras qui travaille
amebots.betes = dofile(mp .. "/corps/betes.lua")
amebots.sante = dofile(mp .. "/sante.lua")
amebots.humeur = dofile(mp .. "/humeur.lua")
amebots.relations = dofile(mp .. "/relations.lua")

-- Collaboration et vie propre (jalon J8) : commandes entre bots, carnets (projets, leçons), dons aux joueurs
amebots.collab = dofile(mp .. "/collab.lua")
amebots.carnet = dofile(mp .. "/carnet.lua")
amebots.dons = dofile(mp .. "/dons.lua")
amebots.charte = dofile(mp .. "/charte.lua") -- Archi, cheffe de chantier
amebots.ville = dofile(mp .. "/ville.lua") -- la ville : parcelles, qui les tient, avancement (jalon J10b)

-- Esprit (jalon J4) : journal de décisions, client Ollama, file, prompt, décisions. L'API HTTP se demande au
-- chargement, dans ce fichier (secure.http_mods = amebots ; jamais trusted_mods).
amebots.journal = dofile(mp .. "/journal.lua")
amebots.esprit = dofile(mp .. "/esprit/esprit.lua")
amebots.esprit.init(core.request_http_api and core.request_http_api())
amebots.oeil = dofile(mp .. "/esprit/oeil.lua")
amebots.soir = dofile(mp .. "/soir.lua") -- journal du soir : une page par bot et par jour, avec son portrait

-- Dialogue (jalon J5) : chat entendu, autorité avant le modèle, parole publique, consignes, validations.
amebots.consignes = dofile(mp .. "/consignes.lua")
amebots.validations = dofile(mp .. "/validations.lua")
amebots.validations.init()
amebots.causerie = dofile(mp .. "/causerie.lua")
amebots.dialogue = dofile(mp .. "/dialogue.lua")
amebots.dialogue.init()

amebots.homonymes = dofile(mp .. "/homonymes.lua") -- un joueur porte le prénom d'un bot : ils réagissent
amebots.page_admin = dofile(mp .. "/page_admin.lua") -- pages d'unified_inventory pour elle seule
amebots.page_soir = dofile(mp .. "/page_soir.lua") -- lue dans unified_inventory, par l'administratrice
amebots.page_livre = dofile(mp .. "/page_livre.lua") -- instructions, et une page par personnage
amebots.admin = dofile(mp .. "/admin.lua")
amebots.admin.init()
dofile(mp .. "/boucle.lua")

-- L'administratrice invoque les bots (/amebots invoquer ; SPEC §3.7) ; ceux qu'elle a invoqués restent d'un démarrage à
-- l'autre. amebots_invoques_au_demarrage (vide ; « tous » en dev) en fait venir d'eux-mêmes, sauf ceux qu'elle a
-- renvoyés. Au premier pas : les comptes ne peuvent pas être créés pendant le chargement.
core.after(0, function()
	for _, f in ipairs(amebots.fiches.liste) do amebots.comptes.completer(f) end
	amebots.esprit.conception.prechauffer()
	amebots.oeil.prechauffer()
	amebots.zones.assurer_territoire()
	amebots.zones.oublier_les_vides()
	if not amebots.cfg.territoire then return end
	for _, qui in ipairs(amebots.cfg.invoques) do
		local liste = amebots.normaliser(qui) == "tous" and amebots.fiches.liste or { amebots.trouver(qui) }
		for _, f in ipairs(liste) do
			local b = amebots.etat.bot(amebots.e, f.nom)
			if not b.renvoye then
				amebots.comptes.assurer(f)
				if not b.present then amebots.presence.invoquer(f) end
			end
		end
	end
end)

core.log("action", ("[amebots] chargé (version %s, %d bots, territoire %s)"):format(amebots.version,
	#amebots.fiches.liste, amebots.cfg.territoire and ("%d,%d → %d,%d"):format(amebots.cfg.territoire.x1,
	amebots.cfg.territoire.z1, amebots.cfg.territoire.x2, amebots.cfg.territoire.z2) or "INVALIDE"))
