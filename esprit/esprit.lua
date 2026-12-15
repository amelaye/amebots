-- L'Esprit (docs/SPEC.md §4.2) : déclencheurs -> file -> prompt -> Ollama -> décision validée -> outil -> résultat ->
-- journal. Appelé seulement sur événement (fin ou échec de tâche, résultat d'une consultation, inactivité ; le chat
-- arrive au jalon J5). Une décision par appel ; décision invalide : UNE réparation, puis « attendre ». Une pause, un
-- arrêt ou une quarantaine vident la file du bot, et une réponse arrivée après est ignorée.
-- Jalon J4 : « dire » est journalisé mais PAS publié dans le chat (dialogue, filtres et budgets : jalon J5).
local mp = amebots.modpath
local decision = dofile(mp .. "/esprit/decision.lua")
local file_mod = dofile(mp .. "/esprit/file.lua")
local prompt = dofile(mp .. "/esprit/prompt.lua")
local memoire = dofile(mp .. "/esprit/memoire.lua")
local ollama = dofile(mp .. "/esprit/ollama.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = { ollama = ollama, prompt = prompt, memoire = memoire, decision = decision }
local f = file_mod.nouvelle()
M.file = f
local bots = {} -- [nom] = { prochaine, generation, occupe, dernier_refus, recents = { … } }

local function maintenant() return core.get_us_time() / 1e6 end
local function texte(s) return core.get_translated_string("fr", s or "") end

local function b(nom)
	if not bots[nom] then
		local i = 1
		for k, fi in ipairs(amebots.fiches.liste) do if fi.nom == nom then i = k end end
		-- premières réflexions étalées : les sept bots n'appellent pas Ollama en même temps
		bots[nom] = { prochaine = maintenant() + amebots.cfg.reflexion_inactif * (0.2 + 0.1 * i), generation = 0,
			recents = {} }
	end
	return bots[nom]
end

function M.init(http)
	ollama.init(http)
	prompt.charger(mp .. "/bots/competences", function(d) return core.get_dir_list(d, false) end, function(chemin)
		local h = io.open(chemin, "r")
		if not h then return nil end
		local t = h:read("*a")
		h:close()
		return t
	end)
	core.after(0, ollama.verifier_modeles)
end

-- Outils disponibles pour ce bot : ceux de sa fiche (« communs » = tous les outils communs) qui existent déjà.
function M.outils(fiche)
	local voulus = {}
	for _, o in ipairs(fiche.outils) do voulus[o] = true end
	local t = { liste = {}, defs = {} }
	for _, nom in ipairs(communs.liste) do
		if voulus.communs or voulus[nom] then
			t.liste[#t.liste + 1] = nom
			t.defs[nom] = communs.defs[nom]
		end
	end
	return t
end

function M.declencher(nom, priorite, evenement)
	if not ollama.pret() or not amebots.etat.actif(amebots.e, nom) then return false end
	file_mod.ajouter(f, nom, priorite, evenement, maintenant())
	return true
end

-- Pause, arrêt, quarantaine, renvoi : plus rien en attente, et toute réponse en route sera ignorée.
function M.vider(nom)
	file_mod.vider(f, nom)
	local e = b(nom)
	e.generation, e.occupe = e.generation + 1, nil
end

function M.vider_tout()
	for _, fiche in ipairs(amebots.fiches.liste) do M.vider(fiche.nom) end
end

local function noter_recent(nom, ligne)
	local r = b(nom).recents
	table.insert(r, 1, ligne)
	while #r > 3 do table.remove(r) end
end

-- Bloc 5 du prompt : position (repère le plus proche), zone, santé, inventaire résumé, actions récentes.
local function etat_texte(nom)
	local t = {}
	local obj = amebots.presence.entite.objet(nom)
	if obj then
		local p = vector.round(obj:get_pos())
		local proche, d = nil, math.huge
		for r, q in pairs(amebots.zones.reperes()) do
			local dq = vector.distance(p, q)
			if dq < d then proche, d = r, dq end
		end
		t[#t + 1] = ("Position : %s%s."):format(core.pos_to_string(p),
			proche and (", à %d blocs du repère « %s »"):format(math.floor(d + 0.5), proche) or "")
		local z = amebots.zones.zone_de_travail(nom, p)
		t[#t + 1] = z and ("Tu es dans ta zone %d (%s)."):format(z.id, z.type) or "Tu es hors de tes zones."
	end
	t[#t + 1] = ("Santé : %d/20."):format(amebots.sante.pv(nom))
	t[#t + 1] = "Inventaire : " .. communs.defs.inventaire.executer(nom).resume .. "."
	for _, r in ipairs(b(nom).recents) do t[#t + 1] = "Récemment : " .. r end
	return table.concat(t, "\n")
end

local ENCHAINES_MAX = 3 -- décisions de suite sans tâche ni attente (consultations, refus)

-- Exécute une décision validée.
function M.executer(nom, d, entree)
	local e = b(nom)
	memoire.ajouter(nom, d.memoire)
	local outil = d.action.outil
	local def = M.outils(amebots.fiches.par_nom[nom]).defs[outil]
	local gen = e.generation
	local r = def.executer(nom, d.action.args, function(ok, raison)
		if b(nom).generation ~= gen then return end
		e.occupe = nil
		local fin = (ok and "tâche terminée : " or "tâche échouée : ") .. outil
			.. (raison and (" (" .. texte(raison) .. ")") or "")
		noter_recent(nom, fin)
		M.declencher(nom, 3, fin)
	end)
	entree.resultat = (r.ok and "" or "refus : ") .. texte(r.resume)
	amebots.journal.completer(nom, entree)
	noter_recent(nom, outil .. " → " .. entree.resultat)
	local suite
	if not r.ok then
		local meme = e.dernier_refus == entree.resultat
		e.dernier_refus = entree.resultat
		if not meme then suite = "ton action a été refusée : " .. outil .. " : " .. texte(r.resume) end
	else
		e.dernier_refus = nil
		if r.duree == "tache" then
			e.occupe, e.enchaines = true, 0
			return
		elseif r.duree == "attente" then
			e.enchaines, e.prochaine = 0, maintenant() + (r.secondes or amebots.cfg.reflexion_inactif)
			return
		end
		suite = "résultat de " .. outil .. " : " .. texte(r.resume)
	end
	e.enchaines = (e.enchaines or 0) + 1
	if suite and e.enchaines < ENCHAINES_MAX then
		M.declencher(nom, 3, suite)
	else
		-- Même refus deux fois de suite, ou trop de décisions sans tâche ni attente : 60 s de répit avant la
		-- prochaine réflexion (docs/OUTILS.md §2 ; pas de boucle d'appels).
		e.enchaines, e.dernier_refus, e.prochaine = 0, nil, maintenant() + 60
	end
end

local ATTENDRE = { pensee = "décision invalide deux fois", dire = "", a = "", memoire = "",
	action = { outil = "attendre", args = { secondes = 60 } } }

local function envoyer(a)
	local nom = a.bot
	local fiche = amebots.fiches.par_nom[nom]
	local outils = M.outils(fiche)
	local etat = etat_texte(nom)
	local sys = prompt.systeme(fiche, outils, table.concat(a.evenements, " ") .. " " .. etat)
	local usr = prompt.utilisateur(etat, memoire.selectionner(memoire.liste(nom), a.evenements[1], os.time(), 6),
		a.evenements)
	local schema = decision.schema(outils.liste)
	local modele = fiche.modele == "grand" and amebots.cfg.modele_grand or amebots.cfg.modele_petit
	local gen = b(nom).generation
	local entree = amebots.journal.noter(nom, { t = os.time(), priorite = a.priorite, evenements = a.evenements,
		modele = modele, taille_systeme = #sys, taille_utilisateur = #usr, systeme = sys, utilisateur = usr })

	local function reponse(ok, contenu, meta, repare)
		file_mod.terminee(f)
		entree.duree, entree.tokens_prompt, entree.tokens_sortie = meta.duree, meta.tokens_prompt, meta.tokens_sortie
		if b(nom).generation ~= gen or not amebots.etat.actif(amebots.e, nom) then
			entree.resultat = "réponse ignorée : pause, arrêt ou quarantaine depuis l'envoi"
			return amebots.journal.completer(nom, entree)
		end
		if not ok then
			entree.erreur = contenu
			local e = b(nom) -- l'événement est perdu : une réflexion d'inactivité le remplace dans une minute
			e.prochaine = math.min(e.prochaine, maintenant() + 60)
			return amebots.journal.completer(nom, entree)
		end
		entree[repare and "sortie_reparee" or "sortie"] = prompt.couper(contenu, 2000)
		local d, err
		if meta.fin == "length" then
			err = "réponse tronquée (trop longue)"
		else
			d, err = decision.valider(contenu, outils.defs, core.parse_json)
		end
		if not d then
			entree[repare and "erreur_reparation" or "erreur"] = err
			if not repare then
				amebots.journal.completer(nom, entree)
				f.en_vol = f.en_vol + 1
				return ollama.appeler(modele, sys, usr .. "\n\nERREUR dans ta réponse précédente : " .. err
					.. ". Réponds à nouveau : un seul objet JSON valide, avec un de tes outils.", schema,
					function(ok2, c2, m2) reponse(ok2, c2, m2, true) end)
			end
			d = ATTENDRE
		end
		entree.decision = d
		M.executer(nom, d, entree)
	end

	ollama.appeler(modele, sys, usr, schema, function(ok, c, m) reponse(ok, c, m, false) end)
end

-- Chaque seconde (boucle.lua) : réflexions d'inactivité, puis envoi de ce que la file permet. Ollama absent ou sans
-- les bons modèles : nouvelle vérification toutes les 5 minutes (l'administratrice peut l'installer après coup).
local prochaine_verification = 0

function M.pas()
	local t = maintenant()
	if not ollama.pret() then
		if ollama.etat ~= "inconnu" and t >= prochaine_verification then
			prochaine_verification = t + 300
			ollama.verifier_modeles()
		end
		return
	end
	local cfg = amebots.cfg
	if cfg.actif_sans_joueur or #core.get_connected_players() > 0 then
		for _, fiche in ipairs(amebots.fiches.liste) do
			local nom, e = fiche.nom, b(fiche.nom)
			if t >= e.prochaine and not e.occupe and not f.attente[nom] and not amebots.deplacement.en_cours[nom]
					and amebots.etat.actif(amebots.e, nom) and amebots.presence.entite.objet(nom) then
				e.prochaine = t + cfg.reflexion_inactif
				file_mod.ajouter(f, nom, 4, "Rien de prévu depuis un moment. Que fais-tu ?", t)
			end
		end
	end
	if ollama.suspendu() then return end
	local lag = core.get_server_max_lag() > cfg.lag_max
	local limites = { paralleles = cfg.ollama_paralleles, max_appels_minute = cfg.max_appels_minute }
	while true do
		local a = file_mod.prochaine(f, t, limites, lag)
		if not a then break end
		envoyer(a)
	end
end

-- Pour /amebots status.
function M.etat()
	local n = 0
	for _ in pairs(f.attente) do n = n + 1 end
	local s = ollama.etat == "pret" and (ollama.suspendu() and "suspendu (erreurs d'Ollama)" or "prêt") or ollama.etat
	return ("Esprit : %s ; file : %d en attente, %d en cours"):format(s, n, f.en_vol)
end

return M
