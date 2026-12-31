-- Disjoncteur, alertes et incidents (docs/SPEC.md §10.7, points 1 et 6) : jamais par le modèle.
-- Chaque refus des garde-fous est compté : 3 graves en 30 min ou 10 légers en 10 min (réglables) → quarantaine :
-- bot gelé, bloc libéré, retour à la base, alerte. Seule l'administratrice la lève (/amebots reprendre <bot>) ; celle
-- des refus légers tombe aussi au redémarrage du serveur (sa décision, 2026-12-31).
local M = { refus_recents = {} } -- [bot] = { graves = { t… }, legers = { t… } }

local MAX_INCIDENTS = 200
local S = core.get_translator("amebots")

-- De simples ratés, sans rien de défendu : notés par la tâche, jamais comptés vers une quarantaine (administratrice,
-- 2026-12-31 : « enlève les bloquantes »).
local RATES = { [S("la place est prise")] = true, [S("rien à creuser ici")] = true,
	[S("carte pas encore chargée ici")] = true, [S("trop loin")] = true,
	[S("trop haut : tu ne voles pas")] = true }

-- Incidents persistants : { t = horodatage, bot = nom|nil, quoi = texte court } (les plus récents en dernier).
function M.init(stockage)
	M.stockage = stockage
	local lu = stockage:get_string("incidents")
	M.incidents = lu ~= "" and core.parse_json(lu) or {}
end

-- Les bots vivent aussi quand personne n'est là (SPEC §3.7) : à sa connexion, l'administratrice voit ce qui est arrivé
-- depuis la dernière fois (incidents, dons ; docs/SPEC.md §10.7, point 6). « vus » : [admin] = horodatage.
local MONTRES = 5
local function vus()
	local lu = M.stockage:get_string("incidents_vus")
	return lu ~= "" and core.parse_json(lu) or {}
end

local function marquer_vus(nom)
	local v = vus()
	v[nom] = os.time()
	M.stockage:set_string("incidents_vus", core.write_json(v))
end

-- Renvoie le texte à montrer à cette administratrice, ou nil s'il n'y a rien de neuf.
function M.accueil(nom)
	local depuis, neufs = vus()[nom] or 0, {}
	for _, inc in ipairs(M.incidents) do if inc.t > depuis then neufs[#neufs + 1] = inc end end
	marquer_vus(nom)
	if #neufs == 0 then return nil end
	local t = { S("[AmeBots] @1 incident(s) depuis ta dernière visite (/amebots incidents) :", #neufs) }
	for i = #neufs, math.max(1, #neufs - MONTRES + 1), -1 do
		t[#t + 1] = ("%s %s%s"):format(os.date("%d/%m %H:%M", neufs[i].t), neufs[i].bot and (neufs[i].bot .. " : ") or "",
			neufs[i].quoi)
	end
	return table.concat(t, "\n")
end

function M.accueillir()
	core.register_on_joinplayer(function(joueur)
		local nom = joueur:get_player_name()
		if amebots.statut(nom) ~= "ADMIN" then return end
		local texte = M.accueil(nom)
		if texte then core.after(3, core.chat_send_player, nom, texte) end
	end)
	core.register_on_leaveplayer(function(joueur) -- ce qu'elle a vu en direct ne lui est pas remontré
		local nom = joueur:get_player_name()
		if amebots.statut(nom) == "ADMIN" then marquer_vus(nom) end
	end)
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

-- rate : de simples ratés ; une faute grave survenue ensuite la remplace, et ne tombe pas au redémarrage.
function M.quarantaine(bot, raison, rate)
	local e = amebots.e
	local deja = (e.bots[bot] or {}).quarantaine
	if deja and (rate or not deja.rate) then return end
	amebots.etat.mettre_en_quarantaine(e, bot, raison, rate)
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
	if gravite ~= "grave" and RATES[raison] then return end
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
			M.quarantaine(bot, ("%d refus légers en 10 min (dernier : %s)"):format(#r.legers, raison), true)
		end
	end
end

-- Au démarrage (init.lua) : ceux que de simples ratés avaient arrêtés reprennent.
function M.au_demarrage()
	for _, bot in ipairs(amebots.etat.lever_les_ratees(amebots.e)) do
		core.log("action", ("[amebots] %s : quarantaine levée au redémarrage (de simples ratés)"):format(bot))
		M.incident(bot, "quarantaine levée au redémarrage (de simples ratés)")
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
