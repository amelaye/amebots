-- Commandes de l'administratrice et des joueurs de confiance (docs/SPEC.md §9.2) : déterministes, jamais soumises au
-- modèle, jamais annulables par lui. Jalon J2 : status, invoquer, renvoyer, pause, reprendre, stop, incidents,
-- signaler, privs sync, et la commande courte /stop <bot|tous>. J3 : zones, repères, annulations. J4 : journal.
-- J5 : ordre, rappel, consignes, oublie, validations.
local autorite = dofile(amebots.modpath .. "/autorite.lua")

local M = {}
local S = core.get_translator("amebots")
local SIGNALEMENT_DELAI = 3600 -- un signalement par joueur et par heure
local derniers_signalements = {}

local function fiches() return amebots.fiches end

-- Texte d'un joueur : hostile par défaut (CLAUDE.md §3.9) — sans séquences d'échappement ni sauts de ligne, borné.
local function nettoyer(texte, max)
	texte = tostring(texte or ""):gsub("\27%([^)]*%)", ""):gsub("[%c]", " ")
	return texte:sub(1, max)
end

-- « tous », ou un bot par nom, surnom ou appel (casse et accents ignorés). Renvoie une liste de fiches ou nil.
local function cibles(texte)
	if amebots.normaliser(texte) == "tous" then return fiches().liste end
	local f = amebots.trouver(texte)
	return f and { f } or nil
end

local function etat_texte(nom)
	local e = amebots.e
	local b = e.bots[nom]
	if not b or not b.present then return S("absent") end
	if b.quarantaine then return S("QUARANTAINE (@1)", b.quarantaine.raison) end
	if e.urgence then return S("arrêt d'urgence (@1)", e.urgence.qui) end
	if b.pause then return S("en pause (@1)", b.pause.qui) end
	if amebots.sommeil.dort(nom) then return S("au lit") end
	return S("actif")
end

local function pause_un(fiche, statut, qui, raison)
	amebots.etat.pauser(amebots.e, fiche.nom, statut, qui)
	amebots.presence.geler(fiche.nom)
	amebots.sauver()
	core.log("action", ("[amebots] %s : %s par %s"):format(fiche.nom, raison, qui))
	amebots.disjoncteur.incident(fiche.nom, raison .. " par " .. qui)
end

local function arret_urgence(statut, qui)
	amebots.etat.arreter_tout(amebots.e, statut, qui)
	amebots.presence.geler_tout()
	amebots.sauver()
	core.log("action", "[amebots] ARRÊT D'URGENCE par " .. qui)
	amebots.disjoncteur.incident(nil, "arrêt d'urgence par " .. qui)
	return true, S("Arrêt d'urgence : tous les AmeBots sont gelés. Seule l'administratrice peut les relancer "
		.. "(/amebots reprendre tous).")
end

local RAISONS_REFUS = {
	urgence = S("Arrêt d'urgence en cours : seule l'administratrice relance, avec /amebots reprendre tous."),
	pause_admin = S("Ce bot a été mis en pause par l'administratrice : elle seule peut le relancer."),
	pas_en_pause = S("Ce bot n'est pas en pause."),
	quarantaine = S("Ce bot est en quarantaine : seule l'administratrice la lève (/amebots reprendre <bot>)."),
}

local sous = {}

function sous.status(_, _, args)
	local lignes = { S("AmeBots @1 — @2 bot(s), blocs tenus chargés : @3", amebots.version, #fiches().liste,
		amebots.presence.carte.compte()) }
	local liste = args ~= "" and cibles(args) or fiches().liste
	if not liste then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	for _, f in ipairs(liste) do
		local b = amebots.e.bots[f.nom]
		local ou = b and b.present and b.pos and core.pos_to_string(b.pos) or ""
		local humeur = b and b.present and amebots.humeur.phrase(f.nom)
		lignes[#lignes + 1] = ("%s (%s) : %s %s — %s%s"):format(f.surnom, f.nom, etat_texte(f.nom), ou,
			amebots.esprit.modele_texte(f.nom), humeur and (" — " .. humeur) or "")
	end
	lignes[#lignes + 1] = amebots.esprit.etat()
	lignes[#lignes + 1] = amebots.charge.etat()
	return true, table.concat(lignes, "\n")
end

function sous.invoquer(_, _, args)
	if not amebots.cfg.territoire then
		return false, S("Territoire invalide (amebots_territoire) : rien n'est invoqué.")
	end
	local liste = cibles(args)
	if not liste then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	for _, f in ipairs(liste) do
		amebots.comptes.assurer(f)
		amebots.presence.invoquer(f)
	end
	return true, S("Invoqué(s) : @1", #liste)
end

function sous.renvoyer(_, _, args)
	local liste = cibles(args)
	if not liste then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	for _, f in ipairs(liste) do amebots.presence.renvoyer(f) end
	return true, S("Renvoyé(s) : @1", #liste)
end

function sous.pause(nom, statut, args)
	local liste = cibles(args)
	if not liste then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	for _, f in ipairs(liste) do pause_un(f, statut, nom, "pause") end
	return true, S("En pause : @1", #liste)
end

function sous.reprendre(nom, statut, args)
	if amebots.normaliser(args) == "tous" then
		local ok, raison = amebots.etat.reprendre_tout(amebots.e, statut)
		if not ok then return false, RAISONS_REFUS[raison] end
		amebots.sauver()
		core.log("action", "[amebots] reprise de tous par " .. nom)
		return true, S("Reprise.")
	end
	local f = amebots.trouver(args)
	if not f then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	local ok, raison = amebots.etat.reprendre(amebots.e, f.nom, statut)
	if not ok then return false, RAISONS_REFUS[raison] end
	amebots.sauver()
	core.log("action", ("[amebots] %s : reprise par %s"):format(f.nom, nom))
	return true, S("@1 reprend.", f.surnom)
end

function sous.stop(nom, statut)
	return arret_urgence(statut, nom)
end

function sous.incidents(_, _, args)
	local bot = nil
	if args ~= "" then
		local f = amebots.trouver(args)
		if not f then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
		bot = f.nom
	end
	local liste = amebots.disjoncteur.derniers(15, bot)
	if #liste == 0 then return true, S("Aucun incident.") end
	local lignes = {}
	for _, inc in ipairs(liste) do
		lignes[#lignes + 1] = ("%s %s%s"):format(os.date("%Y-%m-%d %H:%M", inc.t), inc.bot and (inc.bot .. " : ") or "",
			inc.quoi)
	end
	return true, table.concat(lignes, "\n")
end

-- Alerte seulement (Q13) : aucun effet sur le bot ; un par joueur et par heure.
function sous.signaler(nom, _, args)
	local quoi, raison = args:match("^(%S+)%s*(.-)$")
	local f = quoi and amebots.trouver(quoi)
	if not f then return false, S("Usage : /amebots signaler <bot> [raison]") end
	local maintenant = os.time()
	if derniers_signalements[nom] and maintenant - derniers_signalements[nom] < SIGNALEMENT_DELAI then
		return false, S("Tu as déjà fait un signalement il y a peu : l'administratrice est prévenue.")
	end
	derniers_signalements[nom] = maintenant
	amebots.disjoncteur.alerter(f.nom, ("signalement de %s : %s"):format(nom, nettoyer(raison, 120)))
	return true, S("Merci, c'est signalé à l'administratrice et aux joueurs de confiance.")
end

function sous.privs(_, _, args)
	local quoi, qui = args:match("^(%S+)%s+(.+)$")
	local f = qui and amebots.trouver(qui)
	if quoi ~= "sync" or not f then return false, S("Usage : /amebots privs sync <bot>") end
	amebots.comptes.assurer(f)
	amebots.comptes.appliquer(f)
	return true, S("Privilèges de @1 réappliqués depuis sa fiche.", f.nom)
end

local function point(s)
	local x, y, z = (s or ""):gsub("[()%s]", ""):match("^(-?%d+),(-?%d+),(-?%d+)$")
	return x and { x = tonumber(x), y = tonumber(y), z = tonumber(z) } or nil
end

-- Zones de travail (docs/SPEC.md §12.2) : l'admin les ouvre pour un bot (mêmes contrôles qu'un bot, sauf le type).
function sous.zone(nom, _, args)
	local quoi, reste = args:match("^(%S+)%s*(.-)$")
	if quoi == "ouvrir" then
		local qui, type, a, b, inv = reste:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s*(.-)$")
		local f, p1, p2 = qui and amebots.trouver(qui), point(a), point(b)
		if not (f and p1 and p2) then
			return false, S("Usage : /amebots zone ouvrir <bot> <type> <x,y,z> <x,y,z> [invités]")
		end
		local invites = {}
		if type == "base" then
			for _, autre in ipairs(fiches().liste) do
				if autre.nom ~= f.nom then invites[#invites + 1] = autre.nom end
			end
		else
			for i in inv:gmatch("[^,%s]+") do
				local g = amebots.trouver(i)
				if not g then return false, S("Bot inconnu : @1", nettoyer(i, 40)) end
				invites[#invites + 1] = g.nom
			end
		end
		p1, p2 = amebots.zones.trier(p1, p2)
		local refus = amebots.zones.refus_ouverture(f, type, p1, p2, true)
		if refus then return false, S("Zone refusée : @1", refus) end
		local z = amebots.zones.ouvrir(f, type, p1, p2, invites, nom)
		return true, S("Zone @1 ouverte (@2) pour @3.", z.id, type, f.surnom)
	elseif quoi == "liste" then
		local filtre = reste ~= "" and amebots.trouver(reste)
		local lignes = {}
		for _, z in pairs(amebots.zones.zones()) do
			if not filtre or z.bot == filtre.nom then
				lignes[#lignes + 1] = ("%d %s %s %s → %s"):format(z.id, z.type, z.bot, core.pos_to_string(z.p1),
					core.pos_to_string(z.p2))
			end
		end
		table.sort(lignes)
		return true, #lignes > 0 and table.concat(lignes, "\n") or S("Aucune zone.")
	elseif quoi == "fermer" then
		if not amebots.zones.fermer(tonumber(reste)) then return false, S("Zone inconnue : @1", nettoyer(reste, 20)) end
		return true, S("Zone @1 fermée.", reste)
	end
	return false, S("Usage : /amebots zone ouvrir|liste|fermer …")
end

function sous.repere(_, _, args)
	local a, b = args:match("^(%S+)%s*(.-)$")
	if a == "liste" then
		local t = {}
		for n, p in pairs(amebots.zones.reperes()) do t[#t + 1] = n .. " " .. core.pos_to_string(p) end
		table.sort(t)
		return true, #t > 0 and table.concat(t, "\n") or S("Aucun repère.")
	elseif a == "retirer" and b ~= "" then
		amebots.zones.repere(b, nil)
		return true, S("Repère @1 retiré.", b)
	end
	local p = point(b)
	if not a or not a:match("^[%w_%-:]+$") or not p then return false, S("Usage : /amebots repere <nom> <x,y,z>") end
	if not amebots.presence.dans_territoire(p) then return false, S("Hors du territoire des AmeBots.") end
	amebots.zones.repere(a, p)
	return true, S("Repère @1 : @2", a, core.pos_to_string(p))
end

local function bilan_annulation(faits, laisses, manquants)
	local dit = S("@1 bloc(s) remis, @2 laissé(s) car modifiés depuis par quelqu'un d'autre.", faits, laisses)
	if manquants == 0 then return dit end
	return dit .. " " .. S("@1 objet(s) déjà employés ou rangés : le bot ne les avait plus.", manquants)
end

-- Annulation large (docs/SPEC.md §10.7, point 5) et d'une zone : jamais d'écrasement d'une modification d'autrui.
function sous.annuler(_, _, args)
	local qui, minutes = args:match("^(%S+)%s+(%d+)$")
	local f = qui and amebots.trouver(qui)
	if not f then return false, S("Usage : /amebots annuler <bot> <minutes>") end
	return true, bilan_annulation(amebots.annulation.annuler(f.nom, os.time() - tonumber(minutes) * 60, nil))
end

function sous.annuler_chantier(_, _, args)
	local qui, id = args:match("^(%S+)%s+(%d+)$")
	local f = qui and amebots.trouver(qui)
	if not f then return false, S("Usage : /amebots annuler_chantier <bot> <zone>") end
	return true, bilan_annulation(amebots.annulation.annuler(f.nom, 0, tonumber(id)))
end

-- Journal de décisions (administratrice seulement) : un résumé par décision ; le détail complet (prompts, sorties
-- brutes) reste dans le stockage du mod, exporté par l'outillage de dev (tools/server.sh journal).
function sous.journal(_, _, args)
	local qui, n = args:match("^(%S+)%s*(%d*)$")
	local f = qui and amebots.trouver(qui)
	if not f then return false, S("Usage : /amebots journal <bot> [nombre]") end
	local liste = amebots.journal.derniers(f.nom, math.min(tonumber(n) or 5, 20))
	if #liste == 0 then return true, S("Aucune décision.") end
	local lignes = {}
	for _, e in ipairs(liste) do
		local d = e.decision
		local quoi = d and (d.action.outil .. " " .. core.write_json(d.action.args)) or ("erreur : " .. tostring(e.erreur))
		lignes[#lignes + 1] = nettoyer(("#%d %s p%d %.1fs [%s] %s -> %s"):format(e.n, os.date("%H:%M:%S", e.t),
			e.priorite or 9, e.duree or 0, (e.evenements or {})[1] or "", quoi, e.resultat or ""), 300)
	end
	return true, table.concat(lignes, "\n")
end

-- Message prioritaire, sans passer par le chat public (SPEC §9.2) : même chemin qu'une interpellation.
function sous.ordre(nom, statut, args)
	local qui, texte = args:match("^(%S+)%s+(.+)$")
	local liste = qui and cibles(qui)
	if not liste then return false, S("Usage : /amebots ordre <bot|tous> <texte>") end
	local n = amebots.dialogue.ordre(nom, statut, liste, texte)
	return true, S("Ordre transmis à @1 bot(s).", n)
end

-- Annule la tâche en cours et ramène le bot à la base (SPEC §9.2).
function sous.rappel(nom, _, args)
	local f = amebots.trouver(args)
	if not f then return false, S("Usage : /amebots rappel <bot>") end
	amebots.esprit.vider(f.nom)
	amebots.deplacement.annuler(f.nom)
	amebots.presence.retour_base(f.nom)
	core.log("action", ("[amebots] %s : rappel à la base par %s"):format(f.nom, nom))
	return true, S("@1 est rappelé à la base.", f.surnom)
end

-- Les faire venir et les emmener, à pied, sans passer par le modèle (corps/suite.lua).
function sous.suivre(nom, _, args)
	local liste = cibles(args)
	if not liste then return false, S("Usage : /amebots suivre <bot|tous>") end
	local n, non = 0, nil
	for _, f in ipairs(liste) do
		if amebots.etat.actif(amebots.e, f.nom) and amebots.presence.entite.objet(f.nom) then
			amebots.esprit.vider(f.nom)
			amebots.taches.annuler(f.nom)
			local ok, raison = amebots.suite.partir(f.nom, nom, function(bien, pourquoi)
				amebots.esprit.declencher(f.nom, 3, bien and "Tu as suivi la Reine jusqu'ici : regarde où tu es, et vois ce que "
					.. "tu peux y faire." or "Tu suivais quelqu'un, et c'est fini : " .. amebots.aides.texte(tostring(pourquoi))
					.. ".")
			end)
			if ok then n = n + 1 else non = raison end
		end
	end
	if n == 0 then return false, non or S("Personne ne peut te suivre : ils sont absents, ou en pause.") end
	return true, S("@1 bot(s) te suivent.", n)
end

-- Consignes permanentes (SPEC §9.5) : consigne <bot|tous> <texte> | consigne retirer <id> ; consignes [bot].
function sous.consigne(nom, _, args)
	local a, b = args:match("^(%S+)%s+(.+)$")
	if a == "retirer" then
		if amebots.consignes.retirer(tonumber(b) or -1) then return true, S("Consigne @1 retirée.", b) end
		return false, S("Consigne inconnue : @1", nettoyer(b, 20))
	end
	local cible = a and (amebots.normaliser(a) == "tous" and "tous" or (amebots.trouver(a) or {}).nom)
	if not cible then return false, S("Usage : /amebots consigne <bot|tous> <texte> | consigne retirer <id>") end
	local id, err = amebots.consignes.ajouter(cible, b, nom)
	if not id then return false, err end
	return true, S("Consigne n° @1 notée.", id)
end

function sous.consignes(_, _, args)
	local bot
	if args ~= "" then
		local f = amebots.trouver(args)
		if not f then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
		bot = f.nom
	end
	local t = {}
	for _, c in ipairs(amebots.consignes.liste(bot)) do
		t[#t + 1] = ("%d [%s] %s (%s)"):format(c.id, c.cible, c.texte, c.par)
	end
	return true, #t > 0 and table.concat(t, "\n") or S("Aucune consigne.")
end

function sous.liens(_, _, args)
	local liste = args ~= "" and cibles(args) or fiches().liste
	if not liste then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	local t = {}
	for _, f in ipairs(liste) do
		local l = amebots.relations.cahier(f.nom)
		if #l > 0 then t[#t + 1] = f.surnom .. " → " .. table.concat(l, "\n    ") end
	end
	return true, #t > 0 and table.concat(t, "\n") or S("Aucun lien pour l'instant.")
end

function sous.oublie(nom, _, args)
	local f = amebots.trouver(args)
	if not f then return false, S("Usage : /amebots oublie <bot>") end
	amebots.esprit.memoire.oublier(f.nom)
	core.log("action", ("[amebots] %s : souvenirs effacés par %s"):format(f.nom, nom))
	return true, S("Souvenirs de @1 effacés (les consignes restent).", f.surnom)
end

-- Carnet d'un bot (SPEC §4.4) : projets, leçons, conceptions et styles d'Archi. Un joueur de confiance peut lire,
-- l'administratrice seule efface : « effacer L3 » (leçon), « P2 » (projet), « E1 » (envie),
-- « S4 » (sujet de conversation), « M2 » (méthode), « C1 » (conception).
function sous.carnet(nom, statut, args)
	local qui, reste = args:match("^(%S+)%s*(.-)$")
	local f = qui and amebots.trouver(qui)
	if not f then return false, S("Usage : /amebots carnet <bot> [effacer <numéro>]") end
	if reste ~= "" then
		if statut ~= "ADMIN" then return false, S("Seule l'administratrice efface une page d'un carnet.") end
		local sorte, id = reste:match("^effacer%s+(%a)(%d+)$")
		if not sorte then return false, S("Usage : /amebots carnet <bot> [effacer <numéro>]") end
		sorte, id = sorte:lower(), tonumber(id)
		local ok
		if sorte == "c" then ok = amebots.esprit.conception.effacer(f.nom, id)
		elseif sorte == "i" then ok = amebots.esprit.ateliers.effacer(f.nom, id)
		else ok = amebots.carnet.effacer(f.nom, sorte, id) end
		if not ok then return false, S("Rien de ce numéro dans son carnet : @1", nettoyer(reste, 20)) end
		core.log("action", ("[amebots] carnet de %s : %s effacé par %s"):format(f.nom, nettoyer(reste, 20), nom))
		return true, S("Effacé.")
	end
	local t = amebots.carnet.registre(f.nom)
	for _, l in ipairs(amebots.esprit.conception.registre(f.nom)) do t[#t + 1] = l end
	for _, l in ipairs(amebots.esprit.ateliers.registre(f.nom)) do t[#t + 1] = l end
	for _, l in ipairs(amebots.telesiege.registre(f.nom)) do t[#t + 1] = l end
	for _, l in ipairs(amebots.voie.registre(f.nom)) do t[#t + 1] = l end
	return true, #t > 0 and table.concat(t, "\n") or S("Carnet vide.")
end

-- Une page du journal du soir tout de suite (SPEC §4.7), sans attendre l'heure ; elle se lit dans unified_inventory.
function sous.soir(_, _, args)
	local liste = args ~= "" and cibles(args)
	if not liste then return false, S("Usage : /amebots soir <bot|tous>") end
	local t = {}
	for _, f in ipairs(liste) do if amebots.soir.demander(f.nom) then t[#t + 1] = f.surnom end end
	if #t == 0 then return false, S("Personne n'est là pour écrire.") end
	return true, S("Page du soir demandée à : @1. À lire dans l'inventaire, bouton « Journaux du soir ».",
		table.concat(t, ", "))
end

-- Commandes entre bots (SPEC §7.1), les plus récentes d'abord.
function sous.commandes(_, _, args)
	local f = args ~= "" and amebots.trouver(args)
	if args ~= "" and not f then return false, S("Bot inconnu : @1", nettoyer(args, 40)) end
	local t = amebots.collab.registre(f and f.nom, 15)
	return true, #t > 0 and table.concat(t, "\n") or S("Aucune commande.")
end

-- Chartes des quartiers d'Archi (SPEC §7.10). Tout le monde lit ; l'administratrice seule efface.
function sous.charte(nom, statut, args)
	local id = args:match("^effacer%s+(%d+)$")
	if id then
		if statut ~= "ADMIN" then return false, S("Seule l'administratrice efface une charte.") end
		if not amebots.charte.effacer(tonumber(id)) then return false, S("Pas de charte n° @1.", id) end
		core.log("action", ("[amebots] charte %s effacée par %s"):format(id, nom))
		return true, S("Effacé.")
	elseif args ~= "" then
		return false, S("Usage : /amebots charte [effacer <numéro>]")
	end
	local t = amebots.charte.registre()
	return true, #t > 0 and table.concat(t, "\n") or S("Aucune charte.")
end

-- La ville (SPEC §7.5) : tout le monde lit ; l'administratrice seule la suspend, la reprend, l'abandonne, et rend aux
-- bots une parcelle dont elle avait fermé la zone.
function sous.ville(nom, statut, args)
	local quoi, id = args == "" and "voir" or args, args:match("^rouvrir%s+(%d+)$")
	if quoi == "voir" then
		local t = amebots.ville.registre()
		return true, #t > 0 and table.concat(t, "\n") or S("Aucune ville.")
	elseif quoi ~= "suspendre" and quoi ~= "reprendre" and quoi ~= "abandonner" and not id then
		return false, S("Usage : /amebots ville [voir|suspendre|reprendre|abandonner|rouvrir <parcelle>]")
	end
	if statut ~= "ADMIN" then return false, S("Seule l'administratrice décide pour la ville.") end
	if id then
		if not amebots.ville.rouvrir(tonumber(id)) then return false, S("La parcelle @1 n'est pas fermée.", id) end
		core.log("action", ("[amebots] ville : parcelle %d rouverte par %s"):format(id, nom))
		return true, S("La parcelle @1 est de nouveau libre.", id)
	end
	local v
	if quoi == "abandonner" then v = amebots.ville.abandonner() else v = amebots.ville.suspendre(quoi == "suspendre") end
	if not v then return false, S("Aucune ville.") end
	core.log("action", ("[amebots] ville %d « %s » : %s par %s"):format(v.id, v.nom, quoi, nom))
	return true, ({ suspendre = S("@1 est suspendue : plus aucune parcelle ne se prend.", v.nom),
		reprendre = S("@1 reprend.", v.nom),
		abandonner = S("@1 est abandonnée : rien n'est démoli, plus rien ne s'y bâtit.", v.nom) })[quoi]
end

-- Demandes de validation (SPEC §9.6).
function sous.validations()
	local t = {}
	for _, v in ipairs(amebots.validations.en_attente()) do
		local f = amebots.fiches.par_nom[v.bot]
		t[#t + 1] = ("%d %s : %s — %s%s"):format(v.id, f and f.surnom or v.bot, v.sujet, v.details,
			v.lieu and (" (" .. v.lieu .. ")") or "")
	end
	return true, #t > 0 and table.concat(t, "\n") or S("Aucune demande en attente.")
end

local function decider(nom, args, ok)
	local id, raison = args:match("^(%d+)%s*(.-)$")
	local v = id and amebots.validations.decider(tonumber(id), ok, nettoyer(raison, 200), nom)
	if not v then return false, S("Demande inconnue ou déjà traitée : @1", nettoyer(args, 20)) end
	return true, ok and S("Demande @1 acceptée.", id) or S("Demande @1 refusée.", id)
end

function sous.valider(nom, _, args) return decider(nom, args, true) end
function sous.refuser(nom, _, args) return decider(nom, args, false) end

local AIDE = S("/amebots status [bot] | invoquer <bot|tous> | renvoyer <bot|tous> | pause <bot|tous> | "
	.. "reprendre <bot|tous> | stop | incidents [bot] | signaler <bot> [raison] | privs sync <bot> | "
	.. "zone ouvrir <bot> <type> <x,y,z> <x,y,z> [invités] | zone liste [bot] | zone fermer <id> | "
	.. "repere <nom> <x,y,z> | repere retirer <nom> | repere liste | annuler <bot> <minutes> | "
	.. "annuler_chantier <bot> <zone> | journal <bot> [nombre] | ordre <bot|tous> <texte> | rappel <bot> | "
	.. "suivre <bot|tous> | "
	.. "consigne <bot|tous> <texte> | consigne retirer <id> | consignes [bot] | liens [bot] | oublie <bot> | "
	.. "carnet <bot> [effacer <numéro>] | soir <bot|tous> | commandes [bot] | charte [effacer <numéro>] | "
	.. "ville [voir|suspendre|reprendre|abandonner|rouvrir <parcelle>] | validations | valider <id> | "
	.. "refuser <id> [raison]")

-- Pause d'un bot (aussi par les mots-clés d'arrêt du chat, dialogue.lua).
M.pauser = pause_un

function M.init()
	core.register_chatcommand("amebots", {
		params = "<sous-commande> …",
		description = S("Commandes des AmeBots (selon ton statut)"),
		privs = {},
		func = function(nom, param)
			local action, args = param:match("^(%S*)%s*(.-)$")
			if action == "" then return true, AIDE end
			if not sous[action] then return false, S("Sous-commande inconnue : @1", nettoyer(action, 30)) .. "\n" .. AIDE end
			local statut = amebots.statut(nom)
			if not autorite.permis(statut, action) then
				return false, S("Cette commande est réservée à l'administratrice@1.",
					autorite.DROITS[action] == "admin_confiance" and S(" et aux joueurs de confiance") or "")
			end
			return sous[action](nom, statut, args)
		end,
	})

	-- /stop <bot|tous> (Q13) : admin et joueurs de confiance seulement, jamais les autres (Q17) ; aucun réglage ne
	-- l'ouvre. Une commande /stop déjà enregistrée par un autre mod n'est pas remplacée (repli : /amebots pause).
	if core.registered_chatcommands.stop then
		core.log("warning", "[amebots] une commande /stop existe déjà (autre mod) : non remplacée, utiliser "
			.. "/amebots pause <bot> ou /amebots stop")
		return
	end
	core.register_chatcommand("stop", {
		params = "<bot|tous>",
		description = S("Arrêter immédiatement un AmeBot, ou tous (administratrice et joueurs de confiance)"),
		privs = {},
		func = function(nom, param)
			local statut = amebots.statut(nom)
			if statut ~= "ADMIN" and statut ~= "CONFIANCE" then
				return false, S("Seules l'administratrice et les joueurs de confiance peuvent arrêter un AmeBot. "
					.. "Un souci ? /amebots signaler <bot> [raison]")
			end
			if amebots.normaliser(param) == "tous" then return arret_urgence(statut, nom) end
			local f = amebots.trouver(param)
			if not f then return false, S("Usage : /stop <bot|tous>") end
			pause_un(f, statut, nom, "/stop")
			return true, S("@1 est arrêté.", f.surnom)
		end,
	})
end

return M
