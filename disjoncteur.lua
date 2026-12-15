-- Alertes et incidents (docs/SPEC.md §10.7). Jalon J2 : alerte (admins et joueurs de confiance connectés, journal),
-- liste bornée des incidents. Refus graves et légers, quarantaine : jalon J3.
local M = {}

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
