-- Suivre quelqu'un à pied (docs/SPEC.md §6.8 ; administratrice, 2026-12-30 : « je lui ai même dit de venir me suivre,
-- il ne l'a pas fait »). Seulement la Reine ou un joueur de confiance, qui l'a demandé (outils/communs.lua, suivre ;
-- /amebots suivre). Il sort alors de ses zones de travail, jamais du territoire, et n'entre pas chez un joueur : le
-- chemin est refusé (corps/deplacement.lua). Il ne touche à rien : hors de ses zones, garde.lua refuse tout. Arrivé, il
-- a un moment pour ouvrir une zone là où on l'a mené ; sinon il rentre à pied (corps/presence.lua, frontiere).
local M = {}
local S = core.get_translator("amebots")

local DUREE = 900     -- secondes à suivre, au plus
local SUR_PLACE = 45  -- la personne ne bouge plus : il est arrivé
local REPIT = 600     -- secondes où il peut rester là-bas ensuite
local PRES = 4        -- blocs
local ECART = 2       -- secondes entre deux calculs de chemin
local ECHECS_MAX = 15 -- chemins introuvables de suite

local suites = {} -- [bot] = { joueur, fin (à suivre), permis (jusqu'à quand il peut être hors de ses zones) }
local maintenant, pieds = amebots.aides.maintenant, amebots.aides.pieds

-- Peut-il être hors de ses zones, parce qu'on l'a mené là ?
function M.permis(bot)
	local s = suites[bot]
	return s ~= nil and maintenant() < s.permis
end

-- Sa promenade est finie et il rentre : dit une fois (ce n'est pas un incident).
function M.finie(bot)
	local s = suites[bot]
	if not s or maintenant() < s.permis then return false end
	suites[bot] = nil
	return true
end

function M.oublier(bot) suites[bot] = nil end

-- Il vadrouille (outils/explorer.lua) : le même droit, le temps d'aller et de s'y mettre.
function M.autoriser(bot) suites[bot] = { permis = maintenant() + REPIT } end

local function etape(bot, _, e)
	local t, joueur, moi = maintenant(), core.get_player_by_name(e.joueur), pieds(bot)
	if not joueur then return "arret", S("@1 n'est plus là", e.joueur) end
	if not moi then return "arret", S("tu n'es pas là") end
	if t > e.fin then return "suivante" end
	suites[bot].permis = t + REPIT
	local lui = joueur:get_pos()
	if not amebots.presence.dans_territoire(lui) then
		return "arret", S("@1 est sorti de votre territoire : tu t'arrêtes à la frontière", e.joueur)
	end
	if not e.vu or vector.distance(e.vu, lui) > 1.5 then e.vu, e.depuis_quand = vector.new(lui), t end
	if vector.distance(moi, lui) <= PRES then
		e.echecs = 0
		if amebots.deplacement.en_cours[bot] and vector.distance(moi, lui) <= PRES - 1 then
			amebots.deplacement.annuler(bot)
		end
		return t - e.depuis_quand >= SUR_PLACE and "suivante" or "patienter"
	end
	local route = amebots.deplacement.en_cours[bot]
	if t < (e.prochain or 0) or route and vector.distance(route.cible, lui) <= PRES then return "patienter" end
	e.prochain = t + ECART
	core.load_area(vector.round(lui))
	for _, p in ipairs(amebots.approche.pres_de(bot, lui)) do
		local chemin = amebots.deplacement.chemin(bot, moi, p, "marche")
		if chemin and amebots.deplacement.aller(bot, p, "marche", nil, nil, chemin) then
			e.echecs = 0
			return "patienter"
		end
	end
	if route then return "patienter" end -- il va au moins là où elle était
	e.echecs = (e.echecs or 0) + 1
	if e.echecs > ECHECS_MAX then return "arret", S("pas de chemin à pied jusqu'à @1", e.joueur) end
	return "patienter"
end

-- Part suivre ce joueur ; fini(ok, raison). Renvoie vrai, ou nil, raison.
function M.partir(bot, nom, fini)
	local statut = amebots.statut(nom)
	if statut ~= "ADMIN" and statut ~= "CONFIANCE" then
		return nil, S("tu ne suis que la Reine ou un joueur de confiance")
	end
	local joueur = core.get_player_by_name(nom)
	if not joueur then return nil, S("@1 n'est plus là", nom) end
	if not amebots.presence.dans_territoire(joueur:get_pos()) then
		return nil, S("@1 est hors de votre territoire : tu n'en sors pas", nom)
	end
	local lance = amebots.esprit.generation(bot)
	amebots.esprit.mine.sortir(bot, function() -- du fond de sa mine, par l'escalier
		local la = core.get_player_by_name(nom)
		if amebots.esprit.generation(bot) ~= lance or not la or not pieds(bot) then return fini(false, S("interrompu")) end
		amebots.deplacement.eveiller(pieds(bot), la:get_pos(), "marche", function() -- de loin, la carte d'abord
			if amebots.esprit.generation(bot) ~= lance then return fini(false, S("interrompu")) end
			local t = maintenant()
			suites[bot] = { joueur = nom, permis = t + REPIT }
			amebots.taches.lancer(bot, "suivre", { { op = "suivre", pos = vector.round(pieds(bot) or la:get_pos()),
				joueur = nom, fin = t + DUREE, faire = etape } }, fini)
			core.log("action", ("[amebots] %s suit %s"):format(bot, nom))
		end)
	end, joueur:get_pos())
	return true
end

return M
