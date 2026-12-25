-- La pause (docs/SPEC.md §4.6, demande de l'administratrice du 2026-12-25 : « ils peuvent ainsi s'organiser des pauses
-- repas, discuter, cancaner sur le tchat »). Un ouvrage fini : le bot souffle amebots_pause secondes, puis le modèle
-- choisit (continuer, ou autre chose). Pendant ce temps, s'il y a de quoi, il appelle les bots libres à table, au
-- garde-manger ; sinon il va bavarder avec quelqu'un. Les mots viennent du modèle (causerie : parole seule) ; le Lua
-- choisit qui, quand, et sort une portion par convive, jamais celles qu'il faut garder pour les blessés.
-- Rien de tout cela quand le serveur peine (charge.lua) : il se repose sur place.
local M = {}

local RESERVE = 7       -- portions laissées au garde-manger, pour soigner
local LOIN = 160        -- blocs : plus loin, on ne se déplace pas pour manger
local PORTEE = 6        -- comme sante.lua : se servir au garde-manger
local ECART = 3         -- secondes entre deux départs : jamais tous les chemins calculés d'un coup
local PATIENCE = 60     -- secondes : on mange avec ceux qui sont arrivés
local ENTRE_DEUX = 300  -- secondes entre deux bavardages de pause, pour tout le serveur
M.DUREE_REPAS = 150     -- secondes de pause au moins, quand il y a un repas

local esprit, libre -- esprit.lua, et : ce bot est-il libre de venir ? (M.init)
local dernier_repas, dernier_bavardage = -1e9, -1e9
local table_mise = false

function M.init(e, est_libre) esprit, libre = e, est_libre end

local function maintenant() return core.get_us_time() / 1e6 end
local function pieds(bot)
	local o = amebots.presence.entite.objet(bot)
	return o and amebots.presence.entite.noeud(o:get_pos())
end

local function portions()
	local n = 0
	for _, v in ipairs(amebots.coffre.vivres()) do n = n + v.n end
	return n
end

-- Qui peut venir manger : libre, à portée de marche. Celui qui appelle d'abord, puis l'ordre des fiches.
local function convives(bot, coffre)
	local t = { bot }
	for _, f in ipairs(amebots.fiches.liste) do
		local p = f.nom ~= bot and libre(f.nom) and pieds(f.nom)
		if p and vector.distance(p, coffre) <= LOIN then t[#t + 1] = f.nom end
	end
	local ici = pieds(bot)
	if not ici or vector.distance(ici, coffre) > LOIN then return {} end
	while #t > portions() - RESERVE do table.remove(t) end
	return t
end

-- Chacun prend une portion et la mange. Renvoie ceux qui ont mangé.
local function manger(liste, coffre)
	local t = {}
	for _, bot in ipairs(liste) do
		local p, v = pieds(bot), amebots.coffre.vivres()[1]
		if p and v and amebots.etat.actif(amebots.e, bot) and vector.distance(p, coffre) <= PORTEE
				and portions() > RESERVE and (amebots.coffre.deplacer(bot, coffre, "prendre", v.nom, 1) or 0) > 0 then
			amebots.sante.manger(bot, v.nom)
			amebots.humeur.evenement(bot, "repas", amebots.savoir().nom(v.nom))
			t[#t + 1] = bot
		end
	end
	return t
end

local function bavarder(bot, a_table, parmi)
	if amebots.cfg.causerie <= 0 or maintenant() - dernier_bavardage < ENTRE_DEUX then return end
	if esprit.causer(nil, { qui = bot, a_table = a_table, parmi = parmi }) then dernier_bavardage = maintenant() end
end

-- À table ! Renvoie vrai si un repas s'organise.
local function repas(bot)
	local cfg, coffre = amebots.cfg, amebots.coffre.position()
	if cfg.repas <= 0 or table_mise or maintenant() - dernier_repas < cfg.repas or not coffre then return false end
	local liste = convives(bot, coffre)
	if #liste == 0 then return false end
	table_mise, dernier_repas = true, maintenant()
	core.log("action", ("[amebots] repas : %s appelle à table (%d convive(s))"):format(bot, #liste))
	local en_route = #liste
	for i, nom in ipairs(liste) do
		core.after((i - 1) * ECART, function()
			local function arrive() en_route = en_route - 1 end
			-- entre-temps, il a pu recevoir un ordre ou du travail
			if not amebots.charge.calme() or not (nom == bot or libre(nom))
					or not amebots.approche.a_table(nom, coffre, arrive) then arrive() end
		end)
	end
	local attendu = 0
	local function voir()
		attendu = attendu + 1
		if en_route > 0 and attendu < PATIENCE then return core.after(1, voir) end
		table_mise = false
		local la = manger(liste, coffre)
		if #la > 0 then
			core.log("action", ("[amebots] repas : %d bot(s) ont mangé ensemble"):format(#la))
			bavarder(la[1], #la > 1, #la > 1 and la or nil)
		end
	end
	core.after(1, voir)
	return true
end

-- `bot` commence sa pause. Renvoie sa durée (secondes).
function M.commencer(bot)
	local duree = amebots.cfg.pause
	if duree <= 0 or not amebots.charge.calme() then return duree end
	if repas(bot) then return math.max(duree, M.DUREE_REPAS) end
	bavarder(bot)
	return duree
end

-- Pour les tests : tout oublier.
function M.reinitialiser() dernier_repas, dernier_bavardage, table_mise = -1e9, -1e9, false end

return M
