-- File d'attente des appels à Ollama (docs/SPEC.md §5.2). Logique pure (l'heure est passée en argument).
-- Priorités : 0 admin, 1 joueur de confiance, 2 bot, 3 événement de tâche, 4 réflexion d'inactivité. Au plus une
-- demande en attente par bot : un nouvel événement FUSIONNE (la priorité la plus haute gagne, les autres textes
-- deviennent du contexte). Plafond d'appels par minute (au-delà, priorités 0 et 1 seulement) ; soupape de charge
-- (lag du serveur : priorité 0 seulement) ; réflexions d'inactivité de plus de 2 minutes abandonnées.
local M = {}

local MAX_EVENEMENTS = 4
local INACTIVITE_PERIMEE = 120
local PATIENCE = 600 -- une réflexion d'inactivité qui attend depuis si longtemps passe avec les événements de tâche

function M.nouvelle()
	return { attente = {}, en_vol = 0, appels = {} }
end

-- meta (facultatif) : contexte de l'événement (qui parle, statut, langue) ; celui du plus prioritaire est gardé.
function M.ajouter(f, bot, priorite, evenement, t, meta)
	local a = f.attente[bot]
	if not a then
		f.attente[bot] = { bot = bot, priorite = priorite, evenements = { evenement }, t = t, meta = meta }
		return
	end
	-- Une causerie n'agit pas (parole seule) : mêlée à autre chose, elle redevient une décision ordinaire, sinon la fin
	-- d'une tâche ou un ordre se perdrait dans le bavardage.
	local causerie = a.meta and a.meta.causerie and meta and meta.causerie
	if meta and (not a.meta or priorite <= a.priorite) then a.meta = meta end
	if a.meta and a.meta.causerie and not causerie then
		local m = {}
		for k, v in pairs(a.meta) do if k ~= "causerie" then m[k] = v end end
		a.meta = m
	end
	a.priorite = math.min(a.priorite, priorite)
	if a.evenements[1] ~= evenement then table.insert(a.evenements, 1, evenement) end -- pas de doublon
	while #a.evenements > MAX_EVENEMENTS do table.remove(a.evenements) end
	if priorite < 4 then a.t = t end
end

function M.vider(f, bot) f.attente[bot] = nil end

function M.vider_tout(f) f.attente = {} end

-- Prochaine demande à envoyer, ou nil. cfg : { paralleles, max_appels_minute, veille } ; lag_trop_fort : booléen.
-- repos : Ollama se repose (amebots_ollama_part), les priorités 3 et 4 attendent ; perime : secondes avant d'abandonner
-- une réflexion d'inactivité (120 si absent).
-- veille : personne n'est connecté et l'administratrice ne veut pas qu'ils vivent sans joueur : ses ordres seulement.
-- Ordre : priorité, puis ancienneté, puis nom du bot (déterministe).
function M.prochaine(f, t, cfg, lag_trop_fort)
	if f.en_vol >= cfg.paralleles then return nil end
	local recents = {}
	for _, x in ipairs(f.appels) do if t - x < 60 then recents[#recents + 1] = x end end
	f.appels = recents
	local plafond = #recents >= cfg.max_appels_minute
	local choix, rang
	for bot, a in pairs(f.attente) do
		if a.priorite == 4 and t - a.t > (cfg.perime or INACTIVITE_PERIMEE) then
			f.attente[bot] = nil
		elseif (not lag_trop_fort or a.priorite == 0) and (not cfg.veille or a.priorite <= 1)
				and (not plafond or a.priorite <= 1) and (not cfg.repos or a.priorite <= 2) then
			local p = a.priorite == 4 and t - a.t > PATIENCE and 3 or a.priorite
			if not choix or p < rang or (p == rang and (a.t < choix.t
					or (a.t == choix.t and a.bot < choix.bot))) then
				choix, rang = a, p
			end
		end
	end
	if choix then
		f.attente[choix.bot] = nil
		f.en_vol = f.en_vol + 1
		f.appels[#f.appels + 1] = t
	end
	return choix
end

-- Quelqu'un attend-il une réponse (humain, autre bot) ?
function M.pressant(f)
	for _, a in pairs(f.attente) do if a.priorite <= 2 then return true end end
	return false
end

function M.terminee(f) f.en_vol = math.max(0, f.en_vol - 1) end

return M
