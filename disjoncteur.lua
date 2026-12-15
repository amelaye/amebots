-- Disjoncteur, alertes et incidents (docs/SPEC.md §10.7, points 1 et 6) : jamais par le modèle.
-- Chaque refus des garde-fous est compté : 3 graves en 30 min ou 10 légers en 10 min (réglables) → quarantaine :
-- bot gelé, bloc libéré, retour à la base, alerte. Seule l'administratrice la lève (/amebots reprendre <bot>).
local M = { refus_recents = {} } -- [bot] = { graves = { t… }, legers = { t… } }

local MAX_INCIDENTS = 200
local S = core.get_translator("amebots")

-- Incidents persistants : { t = horodatage, bot = nom|nil, quoi = texte court } (les plus récents en dernier).
function M.init(stockage)
	M.stockage = stockage
	local lu = stockage:get_string("incidents")
	M.incidents = lu ~= "" and core.parse_json(lu) or {}
end

function M.incident(bot, quoi)
	local liste = M.incidents
	liste[#liste + 1] = { t = os.time(), bot = bot, quoi = quoi }
	while #liste > MAX_INCIDENTS do table.remove(liste, 1) end
	M.stockage:set_string("incidents", core.write_json(liste))
end

-- Alerte : journal, incident, message privé à chaque admin et joueur de confiance connecté. Jamais par le modèle.
function M.alerter(bot, quoi)
	core.log("action", "[amebots] ALERTE " .. (bot and (bot .. " : ") or "") .. quoi)
	M.incident(bot, quoi)
	for _, joueur in ipairs(core.get_connected_players()) do
		local nom = joueur:get_player_name()
		local statut = amebots.statut(nom)
		if statut == "ADMIN" or statut == "CONFIANCE" then
			core.chat_send_player(nom, core.colorize("#ff8800", S("[AmeBots] Alerte : @1", (bot and (bot .. " : ") or "")
				.. quoi)))
		end
	end
end

function M.quarantaine(bot, raison)
	local e = amebots.e
	if (e.bots[bot] or {}).quarantaine then return end
	amebots.etat.mettre_en_quarantaine(e, bot, raison)
	amebots.presence.quarantaine(bot)
	amebots.sauver()
	M.alerter(bot, "QUARANTAINE : " .. raison)
end

local function recents(liste, fenetre)
	local maintenant, t = os.time(), {}
	for _, v in ipairs(liste) do if maintenant - v < fenetre then t[#t + 1] = v end end
	return t
end

-- Un refus des garde-fous. gravite : "grave" | "leger".
function M.refus(bot, gravite, raison)
	local r = M.refus_recents[bot] or { graves = {}, legers = {} }
	M.refus_recents[bot] = r
	local cfg = amebots.cfg
	if gravite == "grave" then
		r.graves = recents(r.graves, 1800)
		r.graves[#r.graves + 1] = os.time()
		M.incident(bot, "refus grave : " .. raison)
		if #r.graves >= cfg.disjoncteur_graves then
			M.quarantaine(bot, ("%d refus graves en 30 min (dernier : %s)"):format(#r.graves, raison))
		end
	else
		r.legers = recents(r.legers, 600)
		r.legers[#r.legers + 1] = os.time()
		if #r.legers >= cfg.disjoncteur_legers then
			M.quarantaine(bot, ("%d refus légers en 10 min (dernier : %s)"):format(#r.legers, raison))
		end
	end
end

-- Les n derniers incidents (d'un bot ou de tous), du plus récent au plus ancien.
function M.derniers(n, bot)
	local t = {}
	for i = #M.incidents, 1, -1 do
		local inc = M.incidents[i]
		if bot == nil or inc.bot == bot then t[#t + 1] = inc end
		if #t >= n then break end
	end
	return t
end

return M
