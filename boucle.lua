-- Le seul globalstep du mod (CLAUDE.md §3.11) : un accumulateur, puis les tâches périodiques. Jalon J2 : entretien
-- des corps chaque seconde, sauvegarde de l'état chaque minute. Les tâches des bots s'y ajoutent au jalon J3.
local acc, depuis_sauvegarde = 0, 0

core.register_globalstep(function(dtime)
	acc = acc + dtime
	if acc < 1 then return end
	depuis_sauvegarde = depuis_sauvegarde + acc
	acc = 0
	if not amebots.cfg.actif then return end
	amebots.presence.entretenir()
	if depuis_sauvegarde >= 60 then
		depuis_sauvegarde = 0
		amebots.sauver()
	end
end)

core.register_on_shutdown(function() amebots.sauver() end)
