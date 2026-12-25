-- Charge du serveur (docs/SPEC.md §10.8, demande de l'administratrice du 2026-12-25 : « point important : le lag »).
-- La durée réelle des pas du serveur, lissée sur quelques secondes, règle le travail des bots : plein débit tant qu'il
-- suit, de moins en moins au-delà de amebots_lag_frein, plus rien à partir de amebots_lag_max. Une tâche freinée ou
-- arrêtée ainsi n'échoue pas : elle attend, et reprend où elle en était.
-- Un seul débit pour tous les bots ensemble (amebots_blocs_total ; amebots_blocs_total_joueurs dès qu'un joueur est
-- connecté), en plus de celui de chacun (amebots_blocs_par_seconde).
local M = {}

local LISSAGE = 3      -- secondes
local PAS_MAX = 1      -- un pas plus long ne compte pas davantage : un à-coup (sauvegarde) n'est pas du lag
local RESERVE = 0.5    -- secondes de débit gardées d'avance, au plus
local COUT = { cycle = 10 } -- un cycle de tunnelier déplace la machine entière et creuse toute sa face

local lisse, arrete, jetons = 0, false, 1

-- Part du débit permise pour cette durée de pas : 1 (plein débit) à 0 (arrêt).
function M.part(pas, frein, arret)
	if pas <= frein then return 1 end
	if pas >= arret then return 0 end
	return (arret - pas) / (arret - frein)
end

local function bornes()
	local arret = amebots.cfg.lag_max
	return math.min(amebots.cfg.lag_frein, arret), arret
end

-- 1 : plein débit ; 0 : à l'arrêt. Une fois arrêtés, ils ne reprennent qu'à mi-chemin : sinon ils repartiraient et
-- s'arrêteraient sans cesse.
function M.frein()
	return arrete and 0 or M.part(lisse, bornes())
end
function M.calme() return M.frein() >= 1 end
function M.pas_moyen() return lisse end

-- Blocs par seconde pour tous les bots ensemble, en ce moment.
function M.debit()
	local cfg = amebots.cfg
	return (#core.get_connected_players() > 0 and cfg.blocs_total_joueurs or cfg.blocs_total) * M.frein()
end

-- Chaque pas du serveur (boucle.lua) : la mesure.
function M.pas(dtime)
	local dt = math.min(dtime, PAS_MAX)
	lisse = lisse + (dt - lisse) * (1 - math.exp(-dt / LISSAGE))
	local frein, arret = bornes()
	local avant = arrete
	if lisse >= arret then arrete = true elseif lisse <= (frein + arret) / 2 then arrete = false end
	if arrete ~= avant then
		core.log("action", ("[amebots] charge : pas de %.2f s en moyenne, les bots %s"):format(lisse,
			arrete and "s'arrêtent de travailler" or "reprennent leur travail"))
	end
end

-- Chaque pas, quand un bot au moins est en tâche (corps/taches.lua) : ce que ce temps permet de plus.
function M.crediter(dtime)
	local debit = M.debit()
	jetons = math.min(jetons + dtime * debit, math.max(1, debit * RESERVE))
end

-- Reste-t-il de quoi faire une étape de plus, tous bots confondus ? Puis ce qu'elle a coûté.
function M.permis() return not arrete and jetons >= 1 end
function M.compter(op) jetons = jetons - (COUT[op] or 1) end

-- Pour /amebots status.
function M.etat()
	local f = M.frein()
	return ("Charge : pas de %.2f s ; travail %s, %d blocs/s au plus pour tous"):format(lisse,
		f >= 1 and "à plein débit" or f <= 0 and "à l'arrêt" or ("freiné à %d %%"):format(100 * f), math.floor(M.debit()))
end

return M
