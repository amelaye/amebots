-- File d'attente des appels à Ollama (docs/SPEC.md §5.2). Logique pure (l'heure est passée en argument).
-- Priorités : 0 admin, 1 joueur de confiance, 2 bot, 3 événement de tâche, 4 réflexion d'inactivité. Au plus une
-- demande en attente par bot : un nouvel événement FUSIONNE (la priorité la plus haute gagne, les autres textes
-- deviennent du contexte). Une causerie (parole seule) attend à part, dans f.paroles : mêlée au travail, elle se
-- perdait, ou il pensait sa réponse sans la dire (vrai Ollama, 2026-12-28, premiers débats). Plafond d'appels par
-- minute (au-delà, priorités 0 et 1 seulement) ; soupape de charge (lag du serveur : priorité 0 seulement) ;
-- réflexions d'inactivité de plus de 2 minutes abandonnées.
local M = {}

local MAX_EVENEMENTS = 4
local INACTIVITE_PERIMEE = 120
local PATIENCE = 600 -- une réflexion d'inactivité qui attend depuis si longtemps passe avec les événements de tâche

function M.nouvelle()
	-- en vol : chez Ollama ; chez : hors du serveur, par service
	return { attente = {}, paroles = {}, en_vol = 0, chez = {}, appels = {} }
end

-- Une demande part ; service : sa clé (« groq »), ou nil chez Ollama.
function M.partie(f, service)
	if service then f.chez[service] = (f.chez[service] or 0) + 1 else f.en_vol = f.en_vol + 1 end
end

-- Un service prend une demande à la fois : AI Horde peut être lent, Groq n'attend pas derrière lui.
function M.libre(f, service) return (f.chez[service] or 0) < 1 end

function M.ailleurs(f)
	local n = 0
	for _, v in pairs(f.chez) do n = n + v end
	return n
end

-- meta (facultatif) : contexte de l'événement (qui parle, statut, langue) ; celui du plus prioritaire est gardé.
function M.ajouter(f, bot, priorite, evenement, t, meta)
	local aparte = meta and meta.aparte or nil
	local la = meta and (meta.causerie or aparte) and f.paroles or f.attente
	local a = la[bot]
	-- un mot à part et une causerie ne se mélangent pas : la causerie, qui attend une réponse, gagne
	if a and la == f.paroles and (a.meta and a.meta.aparte or nil) ~= aparte then
		if aparte then return end
		a = nil
	end
	if not a then
		la[bot] = { bot = bot, priorite = priorite, evenements = { evenement }, t = t, meta = meta }
		return
	end
	if meta and (not a.meta or priorite <= a.priorite) then a.meta = meta end
	-- le plus récent en tête, sauf s'il compte moins : un ordre de la Reine ne passe pas derrière un projet né pendant
	-- qu'il attendait (vrai Ollama, J11). Pas de doublon.
	local rang = priorite > a.priorite and 2 or 1
	if a.evenements[1] ~= evenement and a.evenements[rang] ~= evenement then
		table.insert(a.evenements, rang, evenement)
	end
	a.priorite = math.min(a.priorite, priorite)
	while #a.evenements > MAX_EVENEMENTS do table.remove(a.evenements) end
	if priorite < 4 then a.t = t end
end

function M.vider(f, bot) f.attente[bot], f.paroles[bot] = nil, nil end

-- Prochaine demande à envoyer, ou nil. cfg : { paralleles, max_appels_minute, veille } ; lag_trop_fort : booléen.
-- cfg.distant(bot, priorité, meta) (facultatif) : la clé d'un service hors du serveur qui peut lui répondre
-- (services.lua) ; la demande part alors sans attendre Ollama, une seule à la fois par service (choix.distant), et ne
-- compte pas dans ses limites.
-- cfg.attend(bot, priorité, meta) (facultatif) : il attend encore un peu, plutôt que d'aller chez Ollama.
-- cfg.local_pret(bot) (facultatif) : Ollama a son modèle ; sinon il attend l'autre.
-- repos : Ollama se repose (amebots_ollama_part), les priorités 3 et 4 attendent ; perime : secondes avant d'abandonner
-- une réflexion d'inactivité (120 si absent).
-- veille : personne n'est connecté et l'administratrice ne veut pas qu'ils vivent sans joueur : ses ordres seulement.
-- Ordre : priorité, puis ancienneté, puis nom du bot (déterministe).
function M.prochaine(f, t, cfg, lag_trop_fort)
	local recents = {}
	for _, x in ipairs(f.appels) do if t - x < 60 then recents[#recents + 1] = x end end
	f.appels = recents
	local plafond = #recents >= cfg.max_appels_minute
	local choix, rang, table_choix
	for _, la in ipairs({ f.attente, f.paroles }) do for bot, a in pairs(la) do
		local distant = cfg.distant and cfg.distant(bot, a.priorite, a.meta) or nil
		local ici = not distant and not (cfg.attend and cfg.attend(bot, a.priorite, a.meta))
			and f.en_vol < cfg.paralleles and (not cfg.local_pret or cfg.local_pret(bot))
			and (not plafond or a.priorite <= 1) and (not cfg.repos or a.priorite <= 2)
		if distant and not M.libre(f, distant) then distant = nil end
		if a.priorite == 4 and t - a.t > (cfg.perime or INACTIVITE_PERIMEE) then
			la[bot] = nil
		elseif (distant or ici) and (not lag_trop_fort or a.priorite == 0) and (not cfg.veille or a.priorite <= 1) then
			local p = a.priorite == 4 and t - a.t > PATIENCE and 3 or a.priorite
			if not choix or p < rang or (p == rang and (a.t < choix.t
					or (a.t == choix.t and a.bot < choix.bot))) then
				choix, rang, table_choix = a, p, la
				a.distant = distant
			end
		end
	end end
	if choix then
		table_choix[choix.bot] = nil
		M.partie(f, choix.distant)
		if not choix.distant then f.appels[#f.appels + 1] = t end
	end
	return choix
end

-- Quelqu'un attend-il une réponse (humain, autre bot) ?
function M.pressant(f)
	for _, la in ipairs({ f.attente, f.paroles }) do
		for _, a in pairs(la) do if a.priorite <= 2 then return true end end
	end
	return false
end

function M.terminee(f, service)
	if service then f.chez[service] = math.max(0, (f.chez[service] or 0) - 1)
	else f.en_vol = math.max(0, f.en_vol - 1) end
end

return M
