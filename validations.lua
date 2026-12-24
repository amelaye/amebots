-- Demandes de validation (docs/SPEC.md §9.6) : un bot demande (outil demander_validation), l'administratrice
-- décide (/amebots valider | refuser). Elle est prévenue aussitôt si elle est connectée, sinon à sa connexion.
-- Sans réponse, le bot fait autre chose ; une même demande au plus une fois par heure. Mod storage, 50 gardées.
local M = {}
local S = core.get_translator("amebots")

local GARDEES, RELANCE = 50, 3600

local function lire()
	local s = amebots.stockage:get_string("validations")
	local d = s ~= "" and core.parse_json(s) or {}
	d.suivant, d.liste = d.suivant or 1, d.liste or {}
	return d
end

local function ecrire(d) amebots.stockage:set_string("validations", core.write_json(d)) end

local function prevenir_admins(texte)
	for _, j in ipairs(core.get_connected_players()) do
		local nom = j:get_player_name()
		if amebots.statut(nom) == "ADMIN" then core.chat_send_player(nom, texte) end
	end
end

function M.demander(bot, sujet, details, lieu)
	local d = lire()
	local maintenant = os.time()
	for _, v in ipairs(d.liste) do
		if v.bot == bot and amebots.normaliser(v.sujet) == amebots.normaliser(sujet) and maintenant - v.t < RELANCE then
			return nil, S("Déjà demandé il y a moins d'une heure (n° @1) : attends la réponse de la Reine.", v.id)
		end
	end
	local id = d.suivant
	d.suivant = id + 1
	d.liste[#d.liste + 1] = { id = id, bot = bot, sujet = sujet, details = details, lieu = lieu, t = maintenant,
		etat = "attente" }
	while #d.liste > GARDEES do table.remove(d.liste, 1) end
	ecrire(d)
	local f = amebots.fiches.par_nom[bot]
	core.log("action", ("[amebots] demande de validation n° %d de %s : %s"):format(id, bot, sujet))
	prevenir_admins(S("[AmeBots] @1 demande une validation (n° @2) : @3 — /amebots validations", f.surnom, id, sujet))
	return id
end

-- « attente », « validee », « refusee », ou nil si elle n'est plus gardée.
function M.etat(id)
	for _, v in ipairs(lire().liste) do if v.id == id then return v.etat end end
end

function M.en_attente()
	local t = {}
	for _, v in ipairs(lire().liste) do if v.etat == "attente" then t[#t + 1] = v end end
	return t
end

-- ok : accepter ou refuser. Le bot l'apprend aussitôt (événement de priorité 0). Renvoie la demande, ou nil.
function M.decider(id, ok, raison, par)
	local d = lire()
	for _, v in ipairs(d.liste) do
		if v.id == id and v.etat == "attente" then
			v.etat, v.raison, v.par = ok and "validee" or "refusee", raison, par
			ecrire(d)
			amebots.carnet.validation(v.bot, id, ok) -- un projet attendait peut-être cet accord
			amebots.esprit.declencher(v.bot, 0, ("VALIDATION : la Reine a %s ta demande n° %d « %s »%s"):format(
				ok and "ACCEPTÉ" or "REFUSÉ", id, v.sujet, (raison and raison ~= "") and (" : " .. raison) or ""))
			return v
		end
	end
end

function M.init()
	core.register_on_joinplayer(function(joueur)
		local nom = joueur:get_player_name()
		if amebots.statut(nom) ~= "ADMIN" then return end
		local n = #M.en_attente()
		if n > 0 then
			core.after(2, core.chat_send_player, nom,
				S("[AmeBots] @1 demande(s) de validation en attente : /amebots validations", n))
		end
	end)
end

return M
