-- L'Esprit (docs/SPEC.md §4.2) : déclencheurs -> file -> prompt -> Ollama -> décision validée -> outil -> résultat ->
-- journal. Appelé seulement sur événement (fin ou échec de tâche, résultat d'une consultation, inactivité ; le chat
-- arrive au jalon J5). Une décision par appel ; décision invalide : UNE réparation, puis « attendre ». Une pause, un
-- arrêt ou une quarantaine vident la file du bot, et une réponse arrivée après est ignorée.
-- Jalon J5 : « dire » est publié par dialogue.lua (nettoyage, filtre « jamais humain », budgets) ; une décision
-- déclenchée par l'administratrice ou un joueur de confiance garde son contexte (meta : interlocuteur, statut,
-- langue) jusqu'à la réponse, et le bot dit sa phrase de repli si le modèle échoue.
local mp = amebots.modpath
local decision = dofile(mp .. "/esprit/decision.lua")
local generatif = dofile(mp .. "/esprit/generatif.lua")
local file_mod = dofile(mp .. "/esprit/file.lua")
local prompt = dofile(mp .. "/esprit/prompt.lua")
local memoire = dofile(mp .. "/esprit/memoire.lua")
local ollama = dofile(mp .. "/esprit/ollama.lua")
local services = dofile(mp .. "/esprit/services.lua")
local communs = dofile(mp .. "/outils/communs.lua")
local construction = dofile(mp .. "/outils/construction.lua")
local conception = dofile(mp .. "/outils/conception.lua")
local savoir = dofile(mp .. "/outils/savoir.lua")
construction.batir = dofile(mp .. "/outils/place.lua").init(construction).batir
local mine = dofile(mp .. "/outils/mine.lua")
local digtron = dofile(mp .. "/outils/digtron.lua").init(mine)
local ferme = dofile(mp .. "/outils/ferme.lua")
local elevage = dofile(mp .. "/outils/elevage.lua").init(ferme)
local collab = dofile(mp .. "/outils/collab.lua")
local bois = dofile(mp .. "/outils/bois.lua")
local ateliers = dofile(mp .. "/outils/machines.lua")
local telesieges = dofile(mp .. "/outils/telesieges.lua")
local rail = dofile(mp .. "/outils/rail.lua")
local vie = dofile(mp .. "/esprit/vie.lua")
local suites = dofile(mp .. "/esprit/suites.lua")
local habitudes = dofile(mp .. "/esprit/habitudes.lua")
local pause = dofile(mp .. "/esprit/pause.lua")
conception.init(construction)
local enceinte = dofile(mp .. "/outils/enceinte.lua").init(conception, construction)
local routes = dofile(mp .. "/outils/routes.lua").init(construction)
local terrassement = dofile(mp .. "/outils/terrassement.lua").init(construction)
local aeroport = dofile(mp .. "/outils/aeroport.lua").init(construction, conception, routes, terrassement)
local voyages = dofile(mp .. "/outils/voyage.lua").init(conception)
local cheffe = dofile(mp .. "/outils/cheffe.lua").init(conception)
local ville = dofile(mp .. "/outils/ville.lua").init(construction, conception, routes, { ferme = ferme, mine = mine })
local lit = dofile(mp .. "/outils/lit.lua")
local explorer = dofile(mp .. "/outils/explorer.lua").init(ferme)
local etapes = dofile(mp .. "/esprit/etapes.lua").init(ferme, ateliers, elevage)
local equipements = dofile(mp .. "/outils/equipements.lua").init(ateliers, routes, telesieges)
amebots.savoir = savoir.savoir -- objets, recettes, noms en jeu (savoir.lua), pour les autres outils

local M = { enceinte = enceinte, aeroport = aeroport, terrassement = terrassement, ollama = ollama, services = services,
	prompt = prompt, memoire = memoire, mine = mine,
	decision = decision, generatif = generatif,
	vie = vie, suites = suites, habitudes = habitudes, pause = pause,
	construction = construction, conception = conception, ville = ville, bois = bois, ateliers = ateliers,
	telesieges = telesieges, rail = rail, equipements = equipements }
vie.init(M)
M.savoir, M.communs = savoir, communs -- s'équiper, hors d'une décision (corps/etabli.lua, corps/installation.lua)
local f = file_mod.nouvelle()
M.file = f
local bots = {} -- [nom] = { prochaine, generation, occupe, dernier_refus, en_poste, recents = { … }, … }

-- Événement de prise de poste : dès qu'un bot est lâché (invoqué, de retour d'une pause ou d'une quarantaine, serveur
-- redémarré), il se met au travail sans attendre sa première réflexion d'inactivité (demande de l'administratrice).
M.PRISE_DE_POSTE = "PRISE DE POSTE : tu arrives au travail. Mets-toi au travail tout de suite : choisis une action "
	.. "utile de ton métier."
-- Initiative (J6b) : sans instruction, un bot feuillette les objets de son métier, en choisit un, cherche sa recette et
-- le fabrique, comme un joueur avec unified_inventory.
M.INACTIF = "Rien de prévu depuis un moment. Que fais-tu ? Si tu ne sais pas : feuillette les objets de ton métier "
	.. "(parcourir_objets), choisis-en un, cherche sa recette (chercher_recette) et fabrique-le."

-- Ni ville, ni projet : celle qui sait en fonder une y pense (SPEC §7.5) ; aucune validation à demander (Q20).
M.REVE_DE_VILLE = "Il n'y a pas encore de ville ici. En fonder une (concevoir_ville) est un beau projet, et il ne "
	.. "demande aucun accord : ne donne pas de « cote »."
M.FONDER = "Rien de prévu depuis un moment, et votre peuple n'a pas encore de ville. Si le cœur t'en dit, fonde-la : "
	.. "concevoir_ville la dessine là où tu dis. Ou commence par un bâtiment : concevoir_batiment le dessine et le bâtit "
	.. "d'un trait. Tu n'as rien à demander à personne."

local function a_l_outil(nom, outil)
	for _, o in ipairs(amebots.fiches.par_nom[nom].outils) do if o == outil then return true end end
	return false
end
local function peut_fonder(nom)
	return amebots.cfg.ville and a_l_outil(nom, "concevoir_ville") and ville.fonder.disponible()
end

-- Ce que les autres aimeraient et qu'il a, et ce qu'un collègue qui cultive pourrait semer (SPEC §7.9).
local function envies_autres(nom)
	local l = amebots.carnet.envies_des_autres(nom)
	if a_l_outil(nom, "semer") or not ferme.disponible() then return l end
	for _, x in ipairs(amebots.fiches.liste) do
		if a_l_outil(x.nom, "semer") and amebots.presence.entite.objet(x.nom) then
			local graines = ferme.a_lui_laisser(nom, x.nom)
			if graines then l[#l + 1] = ("%s pourrait semer ce que tu as : %s"):format(x.surnom, graines) end
		end
	end
	return l
end

-- Un collègue coincé (ce que son outil lui a répondu), qui n'a encore personne : à celui qui n'a rien à faire de voir
-- (administratrice, 2026-12-30 : « ils peuvent aussi collaborer au lieu de faire le pied de grue »). Un seul prévenu à
-- la fois : pas six bots pour une binette.
local COUP_DE_MAIN = 900
local function coup_de_main(nom, t)
	local qui, m
	for _, f in ipairs(amebots.fiches.liste) do
		local x = f.nom ~= nom and amebots.presence.entite.objet(f.nom) and (bots[f.nom] or {}).manque
		if x and t - x.t < 1800 and t - (x.confie or -math.huge) >= COUP_DE_MAIN and (not m or x.t < m.t) then
			qui, m = f, x
		end
	end
	if not m then return "" end
	m.confie = t
	return (" Un collègue est coincé : %s voulait %s, réponse : « %s ». Tu peux l'aider : ce qui manque, trouve-le "
		.. "(explorer, abattre, coffre), fabrique-le, et porte-le-lui (partager) ; ou parle-lui."):format(qui.surnom,
		(m.outil:gsub("_", " ")), m.texte)
end

-- Avec un projet en cours, il ne feuillette pas : il s'y remet (J8) ; sinon, sa parcelle ou la ville l'attend (J10b).
function M.inactif(nom)
	-- quelqu'un aimerait ce qu'il a : il y pense à ses moments creux, et fait comme il veut (SPEC §7.9)
	local autre = envies_autres(nom)[1]
	local suite = (autre and (" Au fait : " .. autre .. " (partager, si tu en as envie).") or "")
		.. coup_de_main(nom, amebots.aides.maintenant())
	for _, p in ipairs(amebots.carnet.vivants(amebots.carnet.lire(nom), os.time())) do
		if p.etat == "actif" then
			return ("Rien de prévu depuis un moment. Reprends ton projet « %s », étape : %s. Si elle est faite : "
				.. "projet(avancer) ; si tu n'y arrives plus : projet(abandonner)."):format(p.nom,
				amebots.carnet.prochaine_etape(p) or "?") .. suite
		end
	end
	local en_ville = amebots.ville.invitation(nom)
	if en_ville then return "Rien de prévu depuis un moment. " .. en_ville .. suite end
	if a_l_outil(nom, "descendre") then -- un mineur a une mine, pas un catalogue (vrai Ollama, J11)
		return "Rien de prévu depuis un moment. " .. mine.invitation(nom) .. suite
	end
	if peut_fonder(nom) then return M.FONDER .. suite end
	local etape = etapes.invitation(nom)
	return (etape and "Rien de prévu depuis un moment. " .. etape or M.INACTIF) .. suite
end

function M.prise_de_poste(nom)
	local etape = a_l_outil(nom, "descendre") and mine.invitation(nom) or etapes.invitation(nom)
	return M.PRISE_DE_POSTE .. (etape and " " .. etape or "")
end

-- Un « souvenir » qui recopie l'événement n'en est pas un (vrai Ollama, J11 : « Rien de prévu depuis un moment »).
local function echo(souvenir, evenements)
	local s = amebots.normaliser(souvenir or "")
	return s ~= "" and amebots.normaliser(table.concat(evenements or {}, " ")):find(s, 1, true) ~= nil
end

-- Au bout d'une pause : le vrai choix (SPEC §4.6). fait : ce qu'il vient de finir, et ce que son outil en dit.
function M.fin_de_pause(nom, fait)
	local suite = amebots.ville.invitation(nom)
	return ("FIN DE TA PAUSE : tu avais fini un ouvrage (%s). À toi de voir : tu continues%s, ou tu as envie d'autre "
		.. "chose, un projet à toi, un coup de main à quelqu'un, une balade, un mot à un ami."):format(fait,
		suite and " (" .. suite:gsub("%.$", "") .. ")" or "")
end

local aides = amebots.aides
local maintenant, texte = aides.maintenant, aides.texte

local function b(nom)
	if not bots[nom] then
		-- la prise de poste vient d'abord (M.pas) ; la file envoie les appels un par un, par priorité
		bots[nom] = { prochaine = maintenant() + amebots.cfg.reflexion_inactif, generation = 0, recents = {} }
	end
	return bots[nom]
end

function M.init(http)
	ollama.init(http)
	services.init(http)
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
	-- outils communs (« communs » dans la fiche : tous)
	for _, famille in ipairs({ communs, savoir, collab, bois, explorer, terrassement, ville, lit }) do
		if famille == savoir then savoir.preparer_defs() end
		for _, nom in ipairs(famille.liste) do
			if (voulus.communs or voulus[nom]) and (not famille.disponible or famille.disponible(fiche.nom)) then
				t.liste[#t.liste + 1] = nom
				t.defs[nom] = famille.defs[nom]
			end
		end
	end
	-- de métier
	for _, famille in ipairs({ construction, conception, enceinte, routes, routes.feux, aeroport, voyages, cheffe,
		ville.fonder, ville.voirie,
		ateliers, mine, digtron, ferme, elevage, telesieges, rail, equipements,
			collab.dons }) do
		for _, nom in ipairs(famille.liste) do
			if voulus[nom] and (not famille.disponible or famille.disponible()) then
				if famille == ateliers then famille.preparer_defs() end
				t.liste[#t.liste + 1] = nom
				t.defs[nom] = famille.defs[nom]
			end
		end
	end
	return t
end

-- Ce bot peut-il réfléchir ? (son modèle est dans Ollama, ou un service hors du serveur répond pour lui)
local function local_pret(nom) return ollama.modele_pret(amebots.cfg.modeles[nom]) end
-- Le service où part sa demande (sa clé), ou nil. Pas quand chacun l'a refusée, si Ollama peut la prendre.
-- La suite d'un ordre reçu puise dans la même réserve que lui (2026-12-28).
-- Pas tout entière : après quelques actions, il reprend son rythme (VITE ; son serveur, 2026-12-30 : un ordre lui
-- coûtait quinze appels en huit minutes, et sa part du jour y passait).
local VITE = 4
local function rang(priorite, meta)
	if meta and meta.ordre and not meta.lent then return 1 end
	return meta and priorite > 1 and (meta.causerie or meta.aparte) and 2 or priorite -- des mots, pas du travail
end
local function dehors(nom, priorite, meta)
	if meta and (meta.essais or 0) >= services.nombre(nom) and local_pret(nom) then return nil end
	local s = services.choisir(nom, rang(priorite, meta))
	return s and s.cle
end
-- Hors du serveur, il laisse du temps entre deux décisions (amebots_<service>_intervalle), sauf si un humain lui
-- parle ou attend la suite de son ordre : ce qui arrive entre-temps attend dans la file, et compte dans la suivante.
-- Une causerie a sa propre horloge : elle retardait d'autant la prochaine action, et des bots qui se parlaient
-- restaient plantés là (son serveur, 2026-12-30). Quand Ollama remplace le service, plus d'attente : il a déjà son
-- repos, et il passe avant toute habitude (administratrice, 2026-12-31 : « Mammouth > Lua et Ollama > Lua »).
local function horloge(meta) return meta and (meta.causerie or meta.parole_seule) and "bavarde" or "decide" end
local function souffle(nom, priorite, meta)
	local d = b(nom)[horloge(meta)]
	local r = rang(priorite, meta)
	if local_pret(nom) and not services.choisir(nom, r) and not services.bientot(nom, r) then return false end
	return d ~= nil and r > 1 and not (meta and meta.aparte)
		and maintenant() - d < services.intervalle(nom)
end
-- Il réfléchit déjà (une seule décision à la fois), ou il travaille : un projet qui naît, un chantier du voisin
-- attendent la fin de sa tâche (vrai Groq, 2026-12-28 : il lâchait son escalier pour en recommencer un). Pas une
-- causerie.
local function retenu(nom, priorite, meta)
	-- un humain n'attend pas la réponse d'Ollama si un service peut lui répondre : l'autre sera ignorée (M.tour)
	if priorite <= 1 and b(nom).reflechit == "ollama" and services.choisir(nom, priorite) then return false end
	return b(nom).reflechit
		or b(nom).occupe and not b(nom).par_habitude and priorite >= 3 and not (meta and (meta.causerie or meta.aparte))
		or souffle(nom, priorite, meta)
end
-- Retenu, ou un service lui répondra dans un instant.
local function patiente(nom, priorite, meta)
	return retenu(nom, priorite, meta) or services.bientot(nom, rang(priorite, meta)) and not (meta and meta.essais)
end
local function pense(nom) return local_pret(nom) or services.choisir(nom, 0) ~= nil end

-- Modèle d'un bot, pour /amebots status.
function M.modele_texte(nom)
	local m = amebots.cfg.modeles[nom] or ""
	local s = services.premier(nom)
	if s then return ("%s (%s ; sinon %s)"):format((s.modele(nom)), s.nom, m ~= "" and m or "rien") end
	if m == "" then return "sans modèle" end
	return (ollama.etat == "pret" and not ollama.presents[m]) and (m .. " (absent d'Ollama)") or m
end

-- meta (facultatif) : { interlocuteur, statut, langue, ligne, parole_seule, aparte } — aparte : une phrase pour tous,
-- à côté de son travail (homonymes.lua) ; parole_seule : bot en pause qui ne
-- fait que répondre (obéissance à un arrêt demandé dans le chat), aucune action ; causerie : il bavarde avec un autre
-- bot (interlocuteur), aucune action non plus : une tâche en cours continue.
function M.declencher(nom, priorite, evenement, meta)
	if not pense(nom) then return false end
	local actif = amebots.etat.actif(amebots.e, nom)
	if not amebots.presence.entite.objet(nom) then
		if not actif or priorite > 1 then return false end
		-- son corps n'est pas encore apparu : l'ordre d'un humain l'attend (remettre_ordres)
		local e = b(nom)
		e.a_l_arrivee = e.a_l_arrivee or {}
		table.insert(e.a_l_arrivee, { priorite = priorite, evenement = evenement, meta = meta })
		return true
	end
	if not (meta and meta.parole_seule) and not actif then return false end
	if priorite > 1 and amebots.installation.attend(nom) then return false end -- il s'installe d'abord
	if amebots.sommeil.dort(nom) then
		if priorite > 1 then return false end -- les autres bots le laissent dormir
		amebots.sommeil.reveiller(nom, true)
	end
	file_mod.ajouter(f, nom, priorite, evenement, maintenant(), meta)
	return true
end

-- Arrivé et installé : les ordres reçus avant que son corps n'apparaisse passent en tête, avant sa prise de poste.
local function remettre_ordres(nom, t)
	local recus = b(nom).a_l_arrivee
	if not recus or not amebots.presence.entite.objet(nom) or amebots.installation.attend(nom) then return end
	b(nom).a_l_arrivee = nil
	for _, r in ipairs(recus) do file_mod.ajouter(f, nom, r.priorite, r.evenement, t, r.meta) end
end

-- Pause, arrêt, quarantaine, renvoi : plus rien en attente, et toute réponse en route sera ignorée.
function M.vider(nom)
	file_mod.vider(f, nom)
	generatif.annuler(nom)
	vie.oublier(nom)
	local e = b(nom)
	e.generation, e.occupe, e.pause, e.reflechit, e.a_l_arrivee = e.generation + 1, nil, nil, nil, nil
	e.plan, e.par_habitude = nil, nil
end

-- Change à chaque arrêt, pause ou quarantaine : un long travail lancé avant ne doit pas aboutir après.
function M.generation(nom) return b(nom).generation end

function M.vider_tout()
	for _, fiche in ipairs(amebots.fiches.liste) do M.vider(fiche.nom) end
end

local noter_recent

-- Suites automatiques et pauses (SPEC §4.6) -------------------------------------------------------------------------
local function en_veille() return not amebots.cfg.actif_sans_joueur and #core.get_connected_players() == 0 end

-- Personne ne lui a rien demandé, et rien ne l'occupe l'esprit : ni un message, ni une décision en route (une causerie
-- ne compte pas : parole seule), ni voyage, ni siège de télésiège.
local function disponible(nom)
	return amebots.etat.actif(amebots.e, nom) and amebots.presence.entite.objet(nom) ~= nil and not en_veille()
		and not amebots.sommeil.dort(nom)
		and not f.attente[nom] and not b(nom).reflechit
		and not amebots.voyage.visite(nom) and not amebots.telesiege.assis(nom)
end

-- Libre de venir à table : disponible, sans tâche ni trajet, et qui ne souffle pas déjà ailleurs.
pause.init(M, function(nom)
	return disponible(nom) and not b(nom).occupe and not b(nom).pause and not amebots.taches.en_cours[nom]
		and not amebots.deplacement.en_cours[nom]
end)

-- Rien en cours, ni décision qui l'attend (corps/installation.lua).
function M.libre(nom)
	return not b(nom).occupe and not f.attente[nom] and not f.paroles[nom]
		and not b(nom).reflechit and not amebots.taches.en_cours[nom]
		and not amebots.deplacement.en_cours[nom] and not amebots.sommeil.dort(nom) and not amebots.voyage.visite(nom)
		and not amebots.telesiege.assis(nom)
end

-- La Reine passe avant : une consigne en vigueur, et le modèle, qui la lit, décide de tout.
local function routine_permise(nom)
	return amebots.cfg.suites > 0 and disponible(nom) and #amebots.consignes.pour(nom) == 0 and amebots.charge.calme()
end

-- Exécute une suite comme une décision ordinaire : même outil, mêmes garde-fous, même journal. meta (facultatif) :
-- { plan = vrai } pour une action qu'il avait lui-même prévue.
local function agir(nom, action, evenement, meta)
	if not M.outils(amebots.fiches.par_nom[nom]).defs[action.outil] then return false end
	local d = { pensee = "suite automatique", dire = "", a = "", memoire = "", action = action }
	local entree = amebots.journal.noter(nom, { t = os.time(), priorite = 3, evenements = { evenement }, suite = true,
		decision = d })
	M.executer(nom, d, entree, meta or { suite = true })
	return true
end

-- Ce qu'il avait prévu ensuite (« ensuite » de sa décision, administratrice, 2026-12-31 : autonomes), l'une après
-- l'autre, sans rappeler le modèle, tant que ça réussit. Un humain ou un collègue qui l'attend passe avant : il
-- redécide alors, en sachant ce qu'il lui restait. Renvoie vrai si la suite part.
local function poursuivre(nom, fait)
	local e = b(nom)
	local p = e.plan
	if not p or not p[1] or f.attente[nom] and f.attente[nom].priorite <= 2 then return false end
	local gen = e.generation
	core.after(0, function() -- la tâche précédente a fini de se ranger
		if b(nom).generation ~= gen or e.plan ~= p or e.occupe or e.reflechit then return end
		local action = table.remove(p, 1)
		core.log("action", ("[amebots] %s enchaîne : %s (%d ensuite)"):format(amebots.fiches.par_nom[nom].surnom,
			action.outil, #p))
		if not agir(nom, action, fait, { plan = true }) then M.declencher(nom, 3, fait) end
	end)
	return true
end
-- Ce qui restait de sa suite, coupée : un fait pour sa prochaine décision. "" : rien.
local function il_restait(nom)
	local p, t = b(nom).plan or {}, {}
	for i, a in ipairs(p) do t[i] = a.outil end
	b(nom).plan = nil
	return #t > 0 and " ; tu avais prévu ensuite : " .. table.concat(t, ", ") or ""
end

-- Personne pour penser à sa place depuis un moment (appels du jour finis, Ollama qui se repose ou qui réfléchit) : il
-- refait ce que le modèle avait décidé pour lui et qui a réussi (esprit/habitudes.lua). Le modèle prime : rien ne part
-- s'il peut penser maintenant, et sa décision, dès qu'elle arrive, interrompt l'habitude.
local OISIF = 45 -- secondes sans rien faire
local function par_habitude(nom, t)
	local e = b(nom)
	if e.occupe or amebots.taches.en_cours[nom] or amebots.deplacement.en_cours[nom] then e.oisif = t return end
	if e.pause or e.reflechit and e.reflechit ~= "ollama"
			or t - (e.oisif or t) < OISIF or t < (e.attend or 0) then
		e.oisif = e.oisif or t
		return
	end
	local attente = f.attente[nom]
	if attente and attente.priorite <= 1 or e.ordre and e.ordre.n > 0 and services.choisir(nom, 1) then return end
	if services.choisir(nom, 3) or services.bientot(nom, 3) then return end -- il va penser
	if amebots.voyage.visite(nom) or amebots.telesiege.assis(nom) or amebots.charge.frein() <= 0 then return end
	local defs = M.outils(amebots.fiches.par_nom[nom]).defs
	local h = habitudes.suivante(nom, defs)
	e.oisif = h and t or t + 240 -- rien à refaire : on regarde de nouveau dans cinq minutes
	if not h then return end
	e.par_habitude = true
	core.log("action", ("[amebots] %s, par habitude : %s"):format(amebots.fiches.par_nom[nom].surnom,
		habitudes.cle(h.outil, h.args)))
	M.executer(nom, { pensee = "habitude", dire = "", a = "", memoire = "", action = { outil = h.outil,
		args = table.copy(h.args) } }, { evenements = {} }, { habitude = h })
end

function M.occupe_par_habitude(nom) return b(nom).par_habitude == true end

local function habitude_finie(nom, h, ok)
	habitudes.resultat(nom, h, ok)
	b(nom).par_habitude, b(nom).oisif = nil, maintenant()
end

local function souffler(nom, fait)
	local e = b(nom)
	e.ouvrages = 0
	local duree = pause.commencer(nom)
	if duree <= 0 then return M.declencher(nom, 3, M.fin_de_pause(nom, fait)) end
	e.pause = { fait = fait, fin = maintenant() + duree }
	noter_recent(nom, "pause")
	return true
end

-- Il vient de réussir quelque chose : enchaîner, ou souffler. Renvoie vrai si c'est fait : le modèle n'est pas appelé.
-- Un ordre d'un humain n'enchaîne sur rien : le bot lui rend compte.
local function enchainer(nom, action, fait, meta)
	if amebots.cfg.suites <= 0 or meta.statut or not disponible(nom) then return false end
	local e = b(nom)
	if suites.ouvrage(action.outil, action.args) then
		e.ouvrages = (e.ouvrages or 0) + 1
		if e.ouvrages >= amebots.cfg.suites or not amebots.charge.calme() then return souffler(nom, fait) end
	end
	local suite = routine_permise(nom) and suites.apres(nom, action.outil, action.args)
	if not suite then return false end
	local gen = e.generation
	core.after(0, function() -- la tâche précédente a fini de se ranger
		if b(nom).generation ~= gen then return end
		if not (routine_permise(nom) and not e.occupe and agir(nom, suite, fait)) then M.declencher(nom, 3, fait) end
	end)
	return true
end

-- Il n'a rien en cours depuis un moment : la routine de la ville, si aucun projet à lui ni aucun collègue n'attend. Une
-- suite qui vient de rater revient au modèle.
local function reprendre_la_routine(nom)
	if b(nom).suite_ratee or not routine_permise(nom) or #amebots.collab.lignes(nom) > 0 then return false end
	for _, p in ipairs(amebots.carnet.vivants(amebots.carnet.lire(nom), os.time())) do
		if p.etat == "actif" then return false end
	end
	local suite = suites.prochaine(nom)
	return suite ~= nil and agir(nom, suite, "rien de prévu, une routine l'attend")
end

-- Un bâtiment coupé en route se finit d'abord : ni choix ni appel au modèle (son serveur redémarre chaque nuit).
local function finir_un_chantier(nom)
	if amebots.cfg.suites <= 0 or not disponible(nom) or not a_l_outil(nom, "reprendre_chantier")
			or #amebots.consignes.pour(nom) > 0 then return false end
	local id = construction.a_reprendre(nom)
	return id ~= nil and agir(nom, { outil = "reprendre_chantier", args = { chantier = id } }, "un chantier à finir")
end

noter_recent = function(nom, ligne)
	vie.tracer(nom, ligne)
	local r = b(nom).recents
	table.insert(r, 1, ligne)
	while #r > 3 do table.remove(r) end
end

-- Bloc 5 du prompt : ce qui dure (métier, ville, quartier), puis ce qui bouge (santé, sac, position, actions récentes).
-- Dans cet ordre : Ollama relit tout ce qui suit le premier mot changé, et la position, autrefois en tête, change à
-- chaque appel (une centaine de secondes de relecture pour un 8 B, vrai Ollama, J11).
-- Ce qu'il n'a pas encore fait, et que sa fiche raconte : Treuil parlait du télésiège « de la zone 1 » (vrai Ollama,
-- 2026-12-28). nil s'il a commencé.
local function pas_encore(nom)
	if a_l_outil(nom, "tracer_telesiege") and amebots.telesiege.disponible() and #amebots.telesiege.lignes(nom) == 0 then
		return "Tu n'as encore construit aucun télésiège : il n'y en a pas ici."
	end
	if a_l_outil(nom, "tracer_ligne") and amebots.voie.disponible() and #amebots.voie.lignes(nom) == 0 then
		return "Tu n'as encore posé aucune voie : ni ligne, ni gare, ni train ici."
	end
	if a_l_outil(nom, "amenager_champ") and ferme.disponible() and #ferme.fiches(nom, "champs") == 0 then
		return "Tu n'as encore aucun champ : rien n'est semé."
	end
end

-- A-t-il vraiment un Digtron ? Un fait : le mod est là, sa fiche en parle, et il racontait l'avoir sorti (vrai Groq,
-- 2026-12-28). nil pour qui n'en pilote pas.
function M.engin(nom)
	local rien = pas_encore(nom)
	if rien then return rien end
	if not a_l_outil(nom, "forer_digtron") or not amebots.digtron.disponible() then return nil end
	if amebots.digtron.machine(nom) then return "Ton Digtron est monté." end
	for objet in pairs(amebots.actions.inventaire.photo(nom)) do
		if objet:find("^digtron:") then return "Tu as des pièces de Digtron ; il n'est pas monté." end
	end
	return "Tu n'as pas de Digtron : tu creuses à la pioche."
end

local function etat_texte(nom)
	local t, ou = {}, {} -- ou : lignes sur l'endroit, dites après la santé
	local obj = amebots.presence.entite.objet(nom)
	local mods = prompt.mods_metier(amebots.fiches.par_nom[nom])
	if #mods > 0 then t[#t + 1] = "Mods de ton métier sur ce serveur : " .. table.concat(mods, ", ") .. "." end
	t[#t + 1] = M.engin(nom)
	local sait = amebots.carnet.savoirs(nom)
	if #sait > 0 then t[#t + 1] = "Tu sais te servir de : " .. table.concat(sait, ", ") .. "." end
	if obj then
		local p = amebots.presence.entite.noeud(obj:get_pos())
		local proche, d = nil, math.huge
		for r, q in pairs(amebots.zones.reperes()) do
			local dq = vector.distance(p, q)
			if dq < d then proche, d = r, dq end
		end
		ou[1] = ("Position : %s%s."):format(core.pos_to_string(p),
			proche and (", à %d blocs du repère « %s »"):format(math.floor(d + 0.5), proche) or "")
		local z = amebots.zones.ici(nom, p)
		local v = amebots.voyage.visite(nom)
		if v or z then
			ou[2] = v and ("Tu es en voyage à %s : à pied, sans rien toucher ; rentrer pour revenir."):format(v.nom)
				or ("Ici : %s."):format(z)
		end
		t[#t + 1] = amebots.ville.etat(nom)
		if not v and amebots.charte then t[#t + 1] = amebots.charte.etat(nom, p) end -- le ton donné par Archi
		if not v and a_l_outil(nom, "cueillir") and ferme.disponible() then ou[#ou + 1] = ferme.autour(nom, p) end
		if not v and a_l_outil(nom, "capturer") and elevage.disponible() then ou[#ou + 1] = elevage.etat(nom, p) end
	end
	t[#t + 1] = ("Santé : %d/20."):format(amebots.sante.pv(nom))
	for _, l in ipairs(ou) do t[#t + 1] = l end
	t[#t + 1] = "Inventaire : " .. communs.defs.inventaire.executer(nom).resume .. "."
	-- remplissage du sac : un fait, pas une consigne (quand jeter, c'est au modèle de le voir)
	local pleines, cases = 0, 0
	for _, p in ipairs(amebots.actions.inventaire.get(nom):get_list("main")) do
		cases = cases + 1
		if not p:is_empty() then pleines = pleines + 1 end
	end
	t[#t + 1] = ("Sac : %d/%d cases%s."):format(pleines, cases, pleines >= cases - 2 and " (presque plein)" or "")
	-- la nourriture commune, pour un blessé et pour celui qui le soigne (SPEC §7.6)
	if amebots.sante.pv(nom) < 20 or prompt.pour_metier(amebots.fiches.par_nom[nom], "fermier") then
		local n = 0
		for _, v in ipairs(amebots.coffre.vivres()) do n = n + v.n end
		t[#t + 1] = amebots.coffre.position() and ("Garde-manger : %d portion(s)."):format(n) or "Pas encore de garde-manger."
	end
	local porte = {}
	for i, x in ipairs(amebots.objets.portes(nom)) do porte[i] = amebots.savoir().nom(x.objet) end
	if #porte > 0 then t[#t + 1] = "Sur toi : " .. table.concat(porte, ", ") .. "." end
	if amebots.telesiege.assis(nom) then t[#t + 1] = "Tu es assis sur un siège de télésiège, en l'air." end
	local vole = amebots.objets.vole(nom)
	if vole then t[#t + 1] = ("Tu tiens en l'air, encore %d s."):format(math.ceil(vole)) end
	if amebots.dons.peut_offrir(nom) then -- un cadeau vient de lui : il voit qui est là (SPEC §10.6)
		local proches = amebots.dons.joueurs_proches(nom)
		if #proches > 0 then
			t[#t + 1] = "À côté de toi : " .. table.concat(proches, ", ", 1, math.min(3, #proches))
				.. " (tu peux offrir : donner)."
		end
	end
	for _, r in ipairs(b(nom).recents) do t[#t + 1] = "Récemment : " .. r end
	return table.concat(t, "\n")
end
M.etat_texte = etat_texte -- l'état tel que le modèle le lit (tests, /amebots journal)

-- Décisions de suite sans tâche ni attente : trois consultations ou refus, et le bot attend sa prochaine réflexion. Une
-- action instantanée qui produit quelque chose (elle a ses propres limites : ingrédients, étapes, commandes) pèse trois
-- fois moins : sinon un projet qui se fait à l'établi s'arrêtait en route (constaté au J8, scénario `vie_propre`).
local ENCHAINES_MAX, POIDS = 9, 3

-- L'ordre d'un humain pas encore fini, à lui redire : quelques fois seulement (services.rappels) ; ou nil.
local function rappel_ordre(e)
	local o = e.ordre
	if not o or o.n <= 0 then return nil end
	o.n, o.faits = o.n - 1, (o.faits or 0) + 1
	return ("On t'a demandé : %s. Continue ; quand c'est vraiment fait, dis-le, pas avant."):format(o.texte)
end
-- Le contexte de la suite d'un ordre : à qui il est, et s'il a déjà eu ses actions rapides.
local function suite_ordre(e) return { ordre = true, lent = e.ordre.faits > VITE or nil, demandeur = e.ordre.qui } end
-- A-t-il un ordre à finir, et un modèle hors du serveur pour y penser ?
local function ordre_en_cours(nom)
	local o = b(nom).ordre
	return o ~= nil and o.n > 0 and services.choisir(nom, 1) ~= nil
end
local PRODUIT = { fabriquer = true, commander = true, repondre_commande = true, livrer = true, projet = true,
	donner = true, se_fournir = true, creer_style = true, donner_le_ton = true, diriger = true,
	ville = true }
local TACHE_COURTE, COURTES_MAX = 10, 3 -- tâche finie en moins de 10 s ; 3 de suite : répit
local SANS_GLOIRE = { aller = true, rentrer = true, suivre = true } -- se déplacer n'est pas un travail dont on est fier

-- Ce qu'on peut faire assis sur un télésiège.
local SUR_LE_SIEGE = { attendre = true, inventaire = true, observer = true, voir_commandes = true, envie = true,
	projet = true, repondre_commande = true, commander = true }

-- Actions qui ne font rien avancer : elles ne valent pas l'étape d'un projet.
local SANS_EFFET = { attendre = true, aller = true, rentrer = true, suivre = true, explorer = true,
	inventaire = true, projet = true,
	voir_commandes = true, envie = true, ville = true }

-- Ce qui manque à un bot pour travailler, tel que ses outils le lui disent (« il te faut une houe ») : phrases du Lua,
-- jamais un texte de joueur ni du modèle. Oublié quand le même outil réussit, ou après une demi-heure.
local BESOIN_OUBLI = 1800
local MANQUES = { "^il te faut ", "^il te manque ", "^tu n'as plus ", "^tu n'as pas de ", "^tu n'as rien " }

local function noter_manque(nom, outil, ok, raison)
	local e = b(nom)
	if ok then
		if e.manque and e.manque.outil == outil then e.manque = nil end
		return
	end
	for _, m in ipairs(MANQUES) do
		if raison:find(m) then
			e.manque = { outil = outil, texte = prompt.couper(raison, 120), t = maintenant() }
			return
		end
	end
end

M.noter_manque = noter_manque -- pour les tests

-- Son besoin le plus pressant, pour ses causeries : { texte, force, vers (bot qui peut l'aider) }, ou nil.
local function besoin(nom)
	local pv, e = amebots.sante.pv(nom), b(nom)
	local manque = e.manque and maintenant() - e.manque.t < BESOIN_OUBLI and e.manque
	if pv <= 15 and not (manque and pv > 10) then
		local vers
		for _, fi in ipairs(amebots.fiches.liste) do
			if fi.nom ~= nom and prompt.pour_metier(fi, "fermier") then vers = fi.nom end
		end
		return { texte = ("tu as mal, %d/20 de santé : il te faudrait à manger"):format(pv), force = (20 - pv) * 5,
			vers = vers }
	end
	if manque then return { texte = manque.texte, force = 45 } end
	-- une envie se dit une fois, à qui a de quoi la combler (SPEC §7.9)
	local envie, vers = amebots.carnet.envie_a_dire(nom)
	return envie and { force = 25, vers = vers, envie = envie.id, texte = ("tu aimerais avoir : %s%s"):format(
		amebots.savoir().nom(envie.objet), envie.raison ~= "" and (", " .. envie.raison) or "") } or nil
end

-- Contexte de parole d'une décision : réponse à un humain, à un bot, ou parole spontanée.
local function contexte(meta)
	if meta.statut == "ADMIN" or meta.statut == "CONFIANCE" then
		return { origine = "humain", interlocuteur = meta.interlocuteur, langue = meta.langue, question = meta.entendu }
	end
	if meta.statut == "BOT" then
		return { origine = "bot", interlocuteur = meta.interlocuteur, causerie = meta.causerie, debat = meta.debat }
	end
	if meta.aparte then return { origine = "groupe" } end
	return { origine = "initiative", causerie = meta.causerie, debat = meta.debat }
end

-- Une réponse à un humain qui n'est que son nom (« Luffy0805 »), ou le nom du champ (« dire » : vrai Ollama,
-- 2026-12-28), ne dit rien : la phrase de repli la remplace.
local CREUX = { ["dire"] = true, ["null"] = true, ["none"] = true, ["vide"] = true }
local function sans_contenu(texte_dit, interlocuteur)
	local n = amebots.normaliser(texte_dit or "")
	local i = amebots.normaliser(interlocuteur or "")
	if i ~= "" then n = n:gsub(i:gsub("%p", "%%%0"), "") end
	return not n:find("%w") or CREUX[n:gsub("[^%w]+", " "):trim()] == true
end

-- « La Reine m'a dit de ne rien dire… » : pensé, et pas dit.
local function secret_pense(entree)
	local p = amebots.normaliser((entree.decision or {}).pensee or ""):gsub("[^%w]+", " ")
	return p:find("reine m a dit de ne rien dire", 1, true) ~= nil
end

-- Publie la phrase d'une décision (ou la phrase de repli) et le note au journal.
local function dire(nom, texte_dit, a, meta, entree, libre)
	if texte_dit == "" then return end
	if (meta.statut == "ADMIN" or meta.statut == "CONFIANCE") and sans_contenu(texte_dit, meta.interlocuteur) then
		local fiche = amebots.fiches.par_nom[nom]
		if secret_pense(entree) then
			texte_dit = amebots.dialogue.REINE[meta.langue == "en" and "en" or "fr"]
			entree.filtre = "réponse vide remplacée par ce qu'il pensait"
		else
			texte_dit = (meta.langue == "en" and fiche.repli_en or fiche.repli) or ""
			entree.filtre = "réponse vide remplacée par la phrase de repli"
		end
		if texte_dit == "" then return end
	end
	local ctx = contexte(meta)
	ctx.libre = libre
	local ok, s, filtre = amebots.dialogue.parler(nom, texte_dit, a, ctx)
	entree[ok and "parole" or "parole_retenue"] = s
	if filtre then entree.filtre = "jamais humain" end
end

-- Repli (fiche) quand le modèle n'a rien donné de valide à un humain qui attend une réponse.
local function repli(nom, meta, entree)
	if meta.statut ~= "ADMIN" and meta.statut ~= "CONFIANCE" then return end
	local fiche = amebots.fiches.par_nom[nom]
	dire(nom, (meta.langue == "en" and fiche.repli_en or fiche.repli) or "", "", meta, entree)
end

-- « es-tu une IA ? » : une question, à laquelle il a répondu ; « tu peux venir ? » : un ordre poli.
local function question(ordre)
	if not ordre or not ordre:find("%?%s*»$") then return false end
	local s = " " .. amebots.normaliser(ordre):gsub("[^%w]+", " ") .. " "
	for _, m in ipairs({ "peux", "peut", "pourrais", "pourrait", "veux", "voudrais", "can", "could", "will", "would" }) do
		if s:find(" " .. m .. " ", 1, true) then return false end
	end
	return true
end

-- Exécute une décision validée : la phrase d'abord, puis l'action.
function M.executer(nom, d, entree, meta)
	meta = meta or {}
	local e = b(nom)
	local outil = d.action.outil
	-- Il écrit son souvenir en choisissant, avant de savoir si ça marche : refusée ou ratée, l'action n'en laisse pas
	-- (vrais modèles, 2026-12-29 : « j'ai une binette », relu à chaque décision après une fabrication refusée).
	local function retenir()
		if not echo(d.memoire, entree.evenements) then memoire.ajouter(nom, d.memoire) end
	end
	if outil ~= "attendre" then amebots.approche.cesser(nom) end -- au travail : il laisse là ceux vers qui il allait
	dire(nom, d.dire, d.a, meta, entree, outil == "attendre")
	amebots.humeur.montrer(nom, d.emotion)
	if d.bizarre and meta.question then -- il en débattra avec un collègue (causerie.lua)
		e.etrange = { qui = meta.interlocuteur, texte = prompt.couper(meta.question, 160), t = maintenant() }
	end
	local def = M.outils(amebots.fiches.par_nom[nom]).defs[outil]
	local gen, debut = e.generation, maintenant()
	if not (meta.suite or meta.plan or meta.habitude) then e.plan = d.ensuite end -- sa nouvelle suite, ou plus rien
	-- attendre de lui-même, encore et encore : c'est dit à la décision suivante (M.envoyer)
	if not (meta.suite or meta.plan or meta.habitude) then
		e.attentes = outil == "attendre" and not meta.statut and (e.attentes or 0) + 1 or 0
	end
	if outil == "attendre" then -- à la demande de quelqu'un, il ne s'en va pas de lui-même avant un bon moment
		e.attend = maintenant() + ((meta.statut == "ADMIN" or meta.statut == "CONFIANCE") and 1800
			or d.action.args.secondes or 60)
	elseif not meta.habitude then
		e.attend = nil
	end
	if outil ~= "attendre" then e.pause = nil end -- il a mieux à faire que souffler
	e.suite_ratee = nil
	-- un ordre reçu n'est pas une boucle : le compte des tâches courtes repart (constaté au J7b, scénario `ferme` : après
	-- deux ordres vite exécutés, la fin du troisième ne lui était plus rapportée)
	if meta.statut == "ADMIN" or meta.statut == "CONFIANCE" then
		e.courtes, e.enchaines = 0, 0
		local ordre = ((entree.evenements or {})[1] or ""):match("te parle : (« .- »)")
		-- une question n'efface pas l'ordre en cours et n'en est pas un ; un joueur de confiance n'efface pas celui de la
		-- Reine (vrai Ollama, 2026-12-28 : Galène en avait oublié le charbon)
		local garde = question(ordre) or e.ordre and e.ordre.n > 0 and e.ordre.admin and meta.statut ~= "ADMIN"
		if not garde then
			e.ordre = ordre and outil ~= "attendre" and { texte = ordre, n = services.rappels(nom),
				admin = meta.statut == "ADMIN", qui = meta.interlocuteur } or nil
		elseif outil == "attendre" then
			e.reponse = true -- il répond et attend : l'ordre reste
		end
	end
	-- un petit modèle oublie dès le message suivant ce qu'on lui a demandé (vrai Ollama, J11) : c'est redit à la fin de ce
	-- qu'il fait ensuite, quelques fois, sauf s'il s'est mis à attendre
	if outil == "attendre" and not e.reponse then e.ordre = nil end
	e.reponse = nil
	local function rappel()
		local r = rappel_ordre(e)
		return r and ". " .. r or ""
	end
	-- assis sur un siège, en l'air : une autre tâche l'en ferait tomber de haut (J9b)
	local perche = amebots.telesiege.assis(nom) and not SUR_LE_SIEGE[outil]
	local executer = perche and function()
		return { ok = false, resume = "tu es assis sur un siège, en l'air : attends d'être redescendu", duree = "instant" }
	end or def.executer
	local v = amebots.voyage.visite(nom)
	if v and not amebots.voyage.PERMIS[outil] then
		executer = function()
			return { ok = false, resume = ("tu es en voyage à %s : regarde, promène-toi, et rentre avant de travailler"):format(
				v.nom), duree = "instant" }
		end
	end
	local r = executer(nom, d.action.args, function(ok, raison)
		if b(nom).generation ~= gen then return end
		-- il l'a lui-même remplacée par une autre : rien à lui apprendre (vrai Ollama, J11 : « tâche échouée », et il
		-- interrompait aussi la suivante)
		if not ok and texte(tostring(raison or "")):find("^autre tâche") then return end
		e.occupe = nil
		if ok then retenir() end
		local fin = (ok and "tâche terminée : " or "tâche échouée : ") .. outil
			.. (raison and (" (" .. texte(raison) .. ")") or "")
		noter_recent(nom, fin)
		noter_manque(nom, outil, ok, texte(tostring(raison or "")))
		-- une habitude n'est l'étape d'aucun projet, et ne donne pas de leçon : elle ne demande rien au modèle
		if ok and not SANS_EFFET[outil] and not meta.habitude then amebots.carnet.travail_fait(nom) end
		if not SANS_EFFET[outil] and not meta.habitude then
			vie.fin_de_tache(nom, outil, ok, prompt.couper(texte(tostring(raison or "")), 300), maintenant() - debut)
		end
		if not SANS_EFFET[outil] then amebots.soir.travail(nom, outil, ok, texte(tostring(raison or ""))) end
		if not ok then
			amebots.humeur.evenement(nom, "travail_rate", outil)
		elseif maintenant() - debut >= TACHE_COURTE and not SANS_GLOIRE[outil] then
			amebots.humeur.evenement(nom, "travail_reussi", outil)
			amebots.relations.reussite(nom)
		end
		-- Des tâches qui finissent aussitôt relancent chacune une décision : sans ce compte, un bot qui « rentre » à la
		-- base où il est déjà boucle sans fin (constaté avec le vrai Ollama au J5 : 18 décisions de suite). Après 3, la
		-- fin d'une tâche courte ne déclenche plus rien : le bot attend sa prochaine réflexion d'inactivité.
		-- Des travaux DIFFÉRENTS, courts et réussis (récolter, moudre, cuire, déposer) ne sont pas une boucle : seuls
		-- comptent un échec, un déplacement, ou le même outil que la fois d'avant (constaté au J7b, scénario `ferme`).
		-- Équiper une gare, c'est cinq fois poser_element : un autre élément, ou ailleurs, est un autre travail (J10).
		local a = d.action.args or {}
		local travail = outil == "poser_element" and table.concat({ outil, tostring(a.type), tostring(a.endroit),
			tostring(a.pk) }, " ") or outil
		e.courtes = e.courtes or 0
		if maintenant() - debut >= TACHE_COURTE then
			e.courtes = 0
		elseif not ok or SANS_GLOIRE[outil] or e.courte == travail then
			e.courtes = e.courtes + 1
		end
		e.courte = travail
		if meta.habitude then return habitude_finie(nom, meta.habitude, ok) end
		if ok and maintenant() - debut >= TACHE_COURTE then habitudes.noter(nom, outil, a) end
		if not ok then e.suite_ratee = meta.suite end
		if ok and poursuivre(nom, fin) then return end
		fin = fin .. il_restait(nom)
		if ok and enchainer(nom, { outil = outil, args = a }, fin, meta) then return end
		if e.courtes >= COURTES_MAX then
			e.courtes, e.prochaine = COURTES_MAX - 1, maintenant() + amebots.cfg.reflexion_inactif
			core.log("action", ("[amebots] %s : %d tâches trop courtes de suite, plus de relance avant sa prochaine "
				.. "réflexion"):format(nom, COURTES_MAX))
			return
		end
		if outil == "suivre" and ok and e.ordre then e.ordre.n = math.min(e.ordre.n, 2) end -- « suis-moi » : c'est fait
		local suite = rappel()
		M.declencher(nom, 3, fin .. suite, suite ~= "" and suite_ordre(e) or nil)
	end, { meta = meta })
	if r.ok and r.duree ~= "tache" then retenir() end
	entree.resultat = (r.ok and "" or "refus : ") .. texte(r.resume)
	amebots.journal.completer(nom, entree)
	noter_recent(nom, outil .. " → " .. entree.resultat)
	if meta.habitude and (not r.ok or r.duree ~= "tache") then return habitude_finie(nom, meta.habitude, r.ok) end
	-- la même action, la même réponse : elle n'est plus proposée tant qu'il n'a rien fait d'autre (vrai Ollama, J11 :
	-- « prospecter » cinq fois de suite au même endroit)
	local pareil = outil .. " → " .. entree.resultat
	e.barre = r.duree == "instant" and (pareil == e.pareil or outil == e.barre) and outil or nil
	e.pareil = r.duree == "instant" and pareil or nil
	if not r.ok or r.duree ~= "tache" then noter_manque(nom, outil, r.ok, texte(r.resume)) end
	if r.ok and r.duree == "instant" and not SANS_EFFET[outil] then amebots.carnet.travail_fait(nom) end
	local suite
	if not r.ok then
		e.suite_ratee = meta.suite
		amebots.humeur.evenement(nom, "refus", outil)
		local meme = e.dernier_refus == entree.resultat
		e.dernier_refus = entree.resultat
		if not meme then
			suite = "ton action a été refusée : " .. outil .. " : " .. texte(r.resume) .. il_restait(nom)
		end
		e.plan = nil
	else
		e.dernier_refus = nil
		if r.duree == "tache" then
			e.occupe, e.enchaines, e.travail = true, 0, not SANS_GLOIRE[outil] and outil or e.travail
			return
		elseif r.duree == "attente" then
			e.enchaines, e.prochaine = 0, maintenant() + (r.secondes or amebots.cfg.reflexion_inactif)
			return
		end
		suite = "résultat de " .. outil .. " : " .. texte(r.resume)
		if poursuivre(nom, suite) then
			e.enchaines = 0
			return
		end
		if enchainer(nom, d.action, suite, meta) then
			e.enchaines = 0
			return
		end
	end
	e.enchaines = (e.enchaines or 0) + (r.ok and PRODUIT[outil] and 1 or POIDS)
	if suite and e.enchaines < ENCHAINES_MAX then
		local ordre = rappel()
		M.declencher(nom, 3, suite .. ordre, ordre ~= "" and suite_ordre(e) or nil)
	else
		-- Même refus deux fois de suite : 60 s de répit (docs/OUTILS.md §2). Trois décisions sans tâche ni attente
		-- (consultations qui tournent en rond) : le bot est inactif, il attend sa réflexion d'inactivité ; avec 60 s,
		-- un petit modèle relançait inventaire et observer sans fin (vrai Ollama, J5 : une décision toutes les 50 s).
		-- Un modèle hors du serveur ne coûte rien à Luanti : un ordre à finir n'attend qu'une minute (vrai AI Horde,
		-- 2026-12-29 : dix minutes de silence sur quatorze).
		local repit = (not r.ok and suite == nil or ordre_en_cours(nom)) and 60 or amebots.cfg.reflexion_inactif
		e.enchaines, e.dernier_refus, e.prochaine = 0, nil, maintenant() + repit
	end
end

local ATTENDRE = { pensee = "décision invalide deux fois", dire = "", a = "", memoire = "",
	action = { outil = "attendre", args = { secondes = 60 } } }

-- Lieux que le bot peut nommer (schéma de la décision) : base, ici, repères, autres bots présents ; 30 au plus.
local function lieux_connus(nom)
	local t = { "base", "ici" }
	local reperes = {}
	for r in pairs(amebots.zones.reperes()) do
		if r ~= "base" then reperes[#reperes + 1] = r end
	end
	table.sort(reperes)
	for _, l in ipairs(amebots.ville.lieux(nom)) do t[#t + 1] = l end -- ses parcelles d'abord
	for _, r in ipairs(reperes) do t[#t + 1] = r end
	for _, fi in ipairs(amebots.fiches.liste) do
		if fi.nom ~= nom and amebots.presence.entite.objet(fi.nom) then t[#t + 1] = fi.surnom end
	end
	while #t > 30 do table.remove(t) end
	return t
end

-- Personne ne lui a dit d'attendre : il décide pour lui-même, que la Reine soit là ou non (administratrice, 2026-12-31 :
-- « en mon absence, qu'ils prennent des décisions »).
local ATTENTES = " Tu as déjà attendu %d fois sans qu'on te le demande. Personne ne te donnera d'ordre : c'est toi qui "
	.. "décides. Choisis maintenant un travail de ton métier, et fais-le ; pas « attendre »."

local function envoyer(a)
	local nom, meta = a.bot, a.meta or {}
	local fiche = amebots.fiches.par_nom[nom]
	local outils = M.outils(fiche)
	local etat = etat_texte(nom)
	local sys, metier = prompt.systeme(fiche, outils, table.concat(a.evenements, " ") .. " "
		.. etat:gsub("^Mods de ton métier[^\n]*", ""), b(nom).metier) -- la liste des mods ne dit pas ce qu'il fait
	b(nom).metier = metier
	local evenements = a.evenements
	if meta.parole_seule then
		evenements = { evenements[1] .. (meta.aparte and " (Seul « dire » compte, ton travail continue ; action : attendre.)"
			or " (Tu es en pause : seul « dire » compte ; action : attendre.)") }
	end
	if (b(nom).attentes or 0) > 0 and a.priorite >= 3 and not meta.causerie and not meta.aparte then
		evenements = table.copy(evenements)
		evenements[1] = evenements[1] .. ATTENTES:format(b(nom).attentes)
	end
	local humeur = amebots.cfg.emotions and { phrase = amebots.humeur.phrase(nom, true), choix = amebots.humeur.CHOIX,
		liens = amebots.relations.lignes(nom, meta.interlocuteur) }
		or nil
	local moi = b(nom)
	local manque = moi.manque and maintenant() - moi.manque.t < BESOIN_OUBLI and moi.manque.texte or nil
	local usr = prompt.utilisateur(etat, amebots.consignes.pour(nom),
		memoire.selectionner(memoire.liste(nom), a.evenements[1], os.time(), 6),
		amebots.dialogue.conversation_texte(meta.ligne), evenements, humeur, {
			commandes = amebots.collab.lignes(nom), projets = amebots.carnet.lignes(nom), manque = manque,
			envies = amebots.carnet.envies_lignes(nom), envies_autres = envies_autres(nom),
			lecons = memoire.selectionner(amebots.carnet.lecons(nom),
				table.concat(a.evenements, " ") .. " " .. (moi.travail or ""), os.time(), 3, true),
			methodes = amebots.carnet.methodes_utiles(nom, table.concat(a.evenements, " ") .. " "
				.. table.concat(amebots.carnet.lignes(nom), " ")) })
	if a.distant then -- pas de grammaire pour le guider : les valeurs et les lieux en clair
		sys = sys .. "\n\n" .. prompt.valeurs(outils)
		usr = "# Lieux que tu peux nommer\n" .. table.concat(lieux_connus(nom), ", ")
			.. '\nPartout ailleurs, un lieu s\'écrit avec ses coordonnées : {"x": …, "y": …, "z": …}\n\n' .. usr
		if not (meta.causerie or meta.aparte or meta.parole_seule) then usr = usr .. "\n" .. prompt.ENSUITE end
	end
	local proposes, barre = outils.liste, not (meta.statut == "ADMIN" or meta.statut == "CONFIANCE") and b(nom).barre
	if barre and barre ~= "attendre" then -- seulement la grammaire : le texte des outils ne change pas (cache d'Ollama)
		proposes = {}
		for _, o in ipairs(outils.liste) do if o ~= barre then proposes[#proposes + 1] = o end end
	end
	-- causerie : une phrase est attendue, et la seule action permise est d'attendre
	local schema = decision.schema((meta.causerie or meta.aparte) and { "attendre" } or proposes,
		meta.statut == "ADMIN" or meta.statut == "CONFIANCE" or meta.causerie or meta.aparte, outils.defs,
		lieux_connus(nom), humeur and humeur.choix, meta.causerie and meta.debat and "replique"
			or meta.question and not meta.parole_seule and "bizarre" or nil)
	local service = a.distant and services[a.distant]
	local modele = service and service.modele(nom) or amebots.cfg.modeles[nom]
	local gen = b(nom).generation
	local entree = amebots.journal.noter(nom, { t = os.time(), priorite = a.priorite, evenements = a.evenements,
		modele = modele, taille_systeme = #sys, taille_utilisateur = #usr, systeme = sys, utilisateur = usr,
		interlocuteur = meta.interlocuteur, statut = meta.statut, parole_seule = meta.parole_seule,
		causerie = meta.causerie })

	local seul = meta.parole_seule or meta.causerie -- il parle, sans agir : à côté de ses décisions
	if not seul then b(nom).reflechit, b(nom).tour = a.distant or "ollama", (b(nom).tour or 0) + 1 end
	local tour = b(nom).tour
	b(nom)[horloge(meta)] = maintenant()

	local function appeler(s, u, sc, rappel)
		if service then -- de quoi écrire aussi la suite
			return service.appeler(nom, s, u, sc, rappel, { num_predict = amebots.cfg.ollama_num_predict + 400,
				parole = rang(a.priorite, meta) == 2 })
		end
		return ollama.appeler(modele, s, u, sc, rappel)
	end

	local function reponse(ok, contenu, info, repare) -- info : durées et compteurs d'Ollama
		file_mod.terminee(f, a.distant)
		local depasse = not seul and b(nom).tour ~= tour
		if not seul and not depasse and b(nom).generation == gen then b(nom).reflechit = nil end
		entree.duree, entree.tokens_prompt, entree.tokens_sortie = info.duree, info.tokens_prompt, info.tokens_sortie
		entree.modele = info.modele or modele
		if depasse then
			entree.resultat = "réponse ignorée : un ordre est passé devant"
			return amebots.journal.completer(nom, entree)
		end
		if b(nom).generation ~= gen or not (meta.parole_seule and not meta.aparte or amebots.etat.actif(amebots.e, nom)) then
			entree.resultat = "réponse ignorée : pause, arrêt ou quarantaine depuis l'envoi"
			return amebots.journal.completer(nom, entree)
		end
		if not ok and a.distant then -- la même demande repart, pour un autre service, pour Ollama ou pour plus tard
			entree.erreur, entree.resultat = contenu, "la demande repart"
			b(nom)[horloge(meta)] = nil -- rien n'est décidé : elle n'attend pas dix minutes de plus
			local suite = table.copy(meta)
			if not service.bientot(nom, rang(a.priorite, meta)) then suite.essais = (meta.essais or 0) + 1 end
			for i = #a.evenements, 1, -1 do
				if (suite.essais or 0) <= 3 then file_mod.ajouter(f, nom, a.priorite, a.evenements[i], maintenant(), suite) end
			end
			return amebots.journal.completer(nom, entree)
		end
		if not ok then
			entree.erreur = contenu
			local e = b(nom) -- l'événement est perdu : une réflexion d'inactivité le remplace dans une minute
			if not meta.causerie then e.prochaine = math.min(e.prochaine, maintenant() + 60) end
			repli(nom, meta, entree)
			return amebots.journal.completer(nom, entree)
		end
		entree[repare and "sortie_reparee" or "sortie"] = prompt.couper(contenu, 2000)
		local d, err
		if info.fin == "length" then
			err = "réponse tronquée (trop longue)"
		else
			d, err = decision.valider(contenu, outils.defs, core.parse_json)
		end
		if not d then
			entree[repare and "erreur_reparation" or "erreur"] = err
			if not repare then
				amebots.journal.completer(nom, entree)
				file_mod.partie(f, a.distant)
				if not seul then b(nom).reflechit = a.distant or "ollama" end
				return appeler(sys, usr .. "\n\nERREUR dans ta réponse précédente : " .. err
					.. ". Réponds à nouveau : un seul objet JSON valide, avec un de tes outils.", schema,
					function(ok2, c2, m2) reponse(ok2, c2, m2, true) end)
			end
			d = ATTENDRE
			repli(nom, meta, entree)
		end
		entree.decision = d
		if meta.parole_seule then -- bot en pause : il répond, il n'agit pas
			if d ~= ATTENDRE then
				dire(nom, d.dire, d.a, meta, entree)
				amebots.humeur.montrer(nom, d.emotion)
			end
			entree.resultat = meta.aparte and "à part (parole seule)" or "parole seule (en pause)"
			return amebots.journal.completer(nom, entree)
		end
		if meta.causerie then -- il bavarde : sa phrase va à l'autre bot, son travail en cours n'est pas touché
			return amebots.approche.quand_la(nom, function() -- il attend d'être près de lui pour parler (SPEC §6.8)
				if b(nom).generation ~= gen or not amebots.etat.actif(amebots.e, nom) then
					entree.resultat = "réponse ignorée : pause, arrêt ou quarantaine en chemin"
				else
					if d ~= ATTENDRE then
						memoire.ajouter(nom, d.memoire)
						if meta.debat and d.replique and not amebots.dialogue.nie(meta.debat, d.replique) then
							memoire.repartie(nom, meta.debat, d.replique)
						end
						dire(nom, d.dire, meta.interlocuteur, meta, entree)
						-- c'est dit ; mêlé à autre chose, ou phrase retenue : il y reviendra
						if meta.debat and meta.statut ~= "BOT" and entree.parole then b(nom).etrange = nil end
						amebots.humeur.montrer(nom, d.emotion)
					end
					entree.resultat = "causerie (parole seule)"
				end
				amebots.journal.completer(nom, entree)
			end)
		end
		-- le modèle prime (administratrice, 2026-12-31) : ce qu'il refaisait par habitude s'arrête là
		b(nom).par_habitude = nil
		-- au journal du serveur : qui a pensé, en combien de temps, et quoi (l'outil seulement, rien du texte) ; sans cela,
		-- « ils restent statiques » ne disait pas pourquoi (son serveur, 2026-12-31)
		local puis = {}
		for i, x in ipairs(d.ensuite or {}) do puis[i] = x.outil end
		core.log("action", ("[amebots] %s décide (%s, %d s) : %s%s"):format(fiche.surnom, service and service.nom or "Ollama",
			info.duree or 0, d.action.outil, #puis > 0 and ", puis " .. table.concat(puis, ", ") or ""))
		M.executer(nom, d, entree, meta)
	end

	appeler(sys, usr, schema, function(ok, c, m) reponse(ok, c, m, false) end)
end

-- Causerie (SPEC §6.7) : un bot va parler à un autre. Personne n'est dérangé pour cela s'il a déjà une décision en
-- attente. seuil (facultatif) : seulement si quelqu'un en a au moins cette envie. Renvoie vrai si une causerie part.
local causeries, prochaine_causerie, prochain_regard
local DEBAT_REESSAI = 300 -- il est déjà parti en parler : s'il n'a pas pu le dire, il réessaie après
local ETRANGE_OUBLI = 3600 -- secondes : passé ce temps, une question bizarre n'intrigue plus personne

function M.causer(seuil, o) -- o (facultatif) : une pause (causerie.lua, M.lancer)
	causeries = causeries or amebots.causerie.nouvelle()
	local candidats = {}
	for _, fi in ipairs(amebots.fiches.liste) do
		local nom = fi.nom
		if pense(nom) and amebots.etat.actif(amebots.e, nom) and amebots.presence.entite.objet(nom)
				and not f.attente[nom] and not f.paroles[nom] and not amebots.sommeil.dort(nom)
				and not souffle(nom, 4, { causerie = true }) then
			local souvenirs, etrange = memoire.liste(nom), b(nom).etrange
			if etrange and maintenant() - etrange.t > ETRANGE_OUBLI then etrange, b(nom).etrange = nil, nil end
			if etrange and maintenant() - (etrange.parti or -math.huge) < DEBAT_REESSAI then etrange = nil end
			candidats[#candidats + 1] = { nom = nom, surnom = fi.surnom, libre = amebots.dialogue.peut_initier(nom),
				peine = amebots.humeur.peine(nom), humeur = amebots.humeur.phrase(nom), travail = b(nom).travail,
				etrange = etrange, force = amebots.humeur.force(nom), besoin = besoin(nom),
				lien = function(autre) return amebots.relations.sujet_avec(nom, autre) end,
				confidence = function(autre) return amebots.relations.a_confier(nom, autre) end,
				sujets = amebots.carnet.sujets(nom), souvenir = #souvenirs > 0 and souvenirs[#souvenirs].texte or nil }
		end
	end
	for _, x in ipairs(candidats) do -- un ami présent à qui se confier ?
		for _, y in ipairs(candidats) do x.sur_le_coeur = x.sur_le_coeur or x.confidence(y.nom) ~= nil end
	end
	local c = amebots.causerie.lancer(causeries, candidats, maintenant(), seuil, o)
	-- un débat n'attend pas derrière les fins de tâche : elles se mêlaient à lui, et il se perdait (vrai Ollama)
	local parti = c ~= nil and M.declencher(c.de, c.debat and 2 or 4, c.evenement, { interlocuteur = c.a,
		causerie = c.taquin and "taquinerie" or true, debat = c.debat or nil })
	if parti then
		if c.debat then b(c.de).etrange.parti = maintenant() end
		-- il va vers lui pendant que le modèle réfléchit ; une confidence se fait à deux, sinon il rejoint le cercle
		local autres = c.sur and { c.a } or amebots.approche.entourage(c.de, c.a)
		if amebots.approche.vers(c.de, autres, c.a) == "de loin" and #autres > 1 then amebots.approche.vers(c.de, { c.a }) end
		if c.sur then amebots.relations.confie(c.de, c.sur) end
		amebots.carnet.sujet_dit(c.de, c.idee)
		for _, x in ipairs(candidats) do
			if x.nom == c.de and x.besoin and x.besoin.envie then amebots.carnet.envie_dite(x.nom, x.besoin.envie) end
		end
	end
	return parti
end

-- Chaque seconde (boucle.lua) : réflexions d'inactivité, puis envoi de ce que la file permet. Ollama absent, ou un
-- modèle manquant : nouvelle vérification toutes les 5 minutes (l'administratrice peut l'installer après coup).
local prochaine_verification = 0

function M.pas()
	local t = maintenant()
	if ollama.etat ~= "inconnu" and (not ollama.pret() or ollama.incomplet) and t >= prochaine_verification then
		prochaine_verification = t + 300
		ollama.verifier_modeles()
	end
	local cfg = amebots.cfg
	local veille = en_veille()
	if cfg.habitudes and not veille then -- même sans aucun modèle
		for _, fiche in ipairs(amebots.fiches.liste) do
			local nom = fiche.nom
			if amebots.etat.actif(amebots.e, nom) and amebots.presence.entite.objet(nom) and not amebots.sommeil.dort(nom)
					and not amebots.installation.attend(nom) then par_habitude(nom, t) else b(nom).oisif = t end
		end
	end
	if not ollama.pret() and not services.allume() then return end
	for _, fiche in ipairs(amebots.fiches.liste) do remettre_ordres(fiche.nom, t) end
	if not veille then
		for _, fiche in ipairs(amebots.fiches.liste) do
			local nom, e = fiche.nom, b(fiche.nom)
			local la = pense(nom) and amebots.etat.actif(amebots.e, nom) and amebots.presence.entite.objet(nom)
			if not la then
				-- absent, en pause, en quarantaine : il reprendra son poste en revenant, sans attendre
				e.en_poste, e.pause, e.decide, e.bavarde = nil, nil, nil, nil
			elseif amebots.sommeil.dort(nom) then
				e.prochaine = t + 60 -- levé, il aura une minute pour se réveiller
			elseif not e.en_poste and amebots.installation.attend(nom) then -- luacheck: ignore
				-- il s'installe (corps/installation.lua) : sa prise de poste vient après
			elseif not e.en_poste then
				-- priorité 3 (événement de tâche) : au démarrage, sept premiers appels lents se suivent, et une demande
				-- de priorité 4 serait abandonnée après 2 minutes dans la file
				e.en_poste, e.prochaine = true, t + cfg.reflexion_inactif
				if not finir_un_chantier(nom) then file_mod.ajouter(f, nom, 3, M.prise_de_poste(nom), t) end
			elseif e.pause then
				-- la fin d'une pause attend que le serveur respire
				if t >= e.pause.fin and not e.occupe and not amebots.deplacement.en_cours[nom] and amebots.charge.calme() then
					local fait = e.pause.fait
					e.pause, e.prochaine = nil, t + cfg.reflexion_inactif
					file_mod.ajouter(f, nom, 3, M.fin_de_pause(nom, fait), t)
				end
			elseif t >= e.prochaine and not e.occupe and not e.reflechit and not f.attente[nom]
					and not amebots.deplacement.en_cours[nom] then
				e.prochaine = t + cfg.reflexion_inactif
				if ordre_en_cours(nom) then
					local quoi = rappel_ordre(e)
					file_mod.ajouter(f, nom, 3, quoi, t, suite_ordre(e))
				elseif not finir_un_chantier(nom) and not reprendre_la_routine(nom) then
					amebots.humeur.evenement(nom, "inactif")
					file_mod.ajouter(f, nom, 4, M.inactif(nom), t)
				end
			end
		end
	end
	-- La moyenne des derniers pas (charge.lua), pas core.get_server_max_lag() : le moteur garde le pire et met une minute
	-- à en oublier la moitié ; une sauvegarde d'advtrains (2 s) les empêchait de penser (son serveur, 2026-12-30).
	local lag = amebots.charge.frein() <= 0
	if cfg.causerie > 0 and cfg.max_echanges_entre_bots > 0 and not veille then
		prochaine_causerie = prochaine_causerie or t + cfg.causerie
		if t >= prochaine_causerie and not lag then
			prochaine_causerie = t + (M.causer() and cfg.causerie or 60) -- personne de libre : on réessaie bientôt
		elseif t >= prochaine_causerie - cfg.causerie * 2 / 3 and t >= (prochain_regard or 0) and not lag then
			-- une émotion ou un besoin pressant n'attend pas l'heure : dès le tiers de l'intervalle
			prochain_regard = t + 10
			if M.causer(amebots.causerie.VIVE) then prochaine_causerie = t + cfg.causerie end
		end
	end
	local ollama_libre = ollama.pret() and not ollama.suspendu()
	local limites = { paralleles = ollama_libre and cfg.ollama_paralleles or 0,
		distant = function(n, p, m) return not retenu(n, p, m) and dehors(n, p, m) end, attend = patiente,
		local_pret = local_pret, max_appels_minute = cfg.max_appels_minute, veille = veille,
		repos = ollama.au_repos(), perime = cfg.ollama_part < 100 and 3600 or nil }
	local function presse() -- celles qui attendent l'heure d'un service ne retardent pas les rêveries des autres
		for _, la in ipairs({ f.attente, f.paroles }) do
			for n, a in pairs(la) do if not souffle(n, a.priorite, a.meta) then return true end end
		end
		return false
	end
	local function creer() -- conceptions, rêveries, bilans, regards
		generatif.pas(f, file_mod, ollama, function(nom) return cfg.modeles[nom] end, services, presse)
	end
	if not lag and not veille and not file_mod.pressant(f) then creer() end -- d'abord, s'il attend depuis longtemps
	while true do
		local a = file_mod.prochaine(f, t, limites, lag)
		if not a then break end
		envoyer(a)
	end
	generatif.perimer(t)
	-- appels génératifs : seulement quand aucune décision n'attend, jamais sous un serveur qui peine
	if not lag and not veille then
		for _, fiche in ipairs(amebots.fiches.liste) do -- rêverie et bilan (J8)
			local nom, e = fiche.nom, b(fiche.nom)
			local a = f.attente[nom] -- ce qui attend l'heure d'un service ne l'empêche pas de rêver
			if e.en_poste and (not a or souffle(nom, a.priorite, a.meta)) and amebots.etat.actif(amebots.e, nom)
					and not amebots.sommeil.dort(nom) then
				bois.reprendre(nom)
				vie.pas(nom, not e.occupe, function()
					return etat_texte(nom) .. (peut_fonder(nom) and "\n" .. M.REVE_DE_VILLE or "")
				end, function() return lieux_connus(nom) end,
					function() return M.outils(fiche) end)
			end
		end
		creer()
	end
end

-- Pour /amebots status.
function M.etat()
	local n = 0
	for _, la in ipairs({ f.attente, f.paroles }) do for _ in pairs(la) do n = n + 1 end end
	local s = ollama.etat == "pret" and (ollama.suspendu() and "suspendu (erreurs d'Ollama)" or "prêt") or ollama.etat
	local g = services.etat()
	return ("Esprit : %s ; file : %d en attente, %d en cours%s"):format(s, n, f.en_vol + file_mod.ailleurs(f),
		g ~= "" and "\n" .. g or "")
end

return M
