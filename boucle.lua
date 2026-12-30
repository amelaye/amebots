-- Le seul globalstep du mod (CLAUDE.md §3.11) : à chaque pas, les bots en route et en tâche ; toutes les 0,5 s, la
-- santé ; chaque seconde, l'entretien des corps et le ménage des jetons de la sentinelle ; chaque minute, la
-- sauvegarde.
local acc, acc_sante, depuis_sauvegarde, depuis_purge = 0, 0, 0, 0

-- Chaque bot qui a un corps reste dans le territoire (demi-tour à la frontière) ; chaque bot actif garde chargés
-- son bloc et celui où il arrive (corps/carte.lua).
local function tenir()
	for _, f in ipairs(amebots.fiches.liste) do
		local obj = (amebots.e.bots[f.nom] or {}).present and amebots.presence.entite.objet(f.nom)
		if obj then
			amebots.presence.frontiere(f.nom, obj)
			amebots.presence.suspendre_si_vide(f.nom, obj)
			if amebots.deplacement.en_cours[f.nom] then
				amebots.presence.carte.tenir(f.nom, amebots.deplacement.a_tenir(f.nom, obj:get_pos()),
					amebots.cfg.max_blocs_forces, amebots.taches.tenir(f.nom))
			elseif amebots.etat.actif(amebots.e, f.nom) then
				amebots.presence.tenir(f.nom, obj)
			end
		end
	end
end

local function sante(dt)
	for _, f in ipairs(amebots.fiches.liste) do
		local obj = (amebots.e.bots[f.nom] or {}).present and amebots.presence.entite.objet(f.nom)
		if obj then amebots.sante.pas(f.nom, obj, dt) end
	end
end

core.register_globalstep(function(dtime)
	if not amebots.cfg.actif then return end
	amebots.charge.pas(dtime) -- le débit de tous, selon la charge du serveur
	amebots.deplacement.pas(dtime) -- seulement les bots en route
	amebots.taches.pas(dtime) -- seulement les bots en tâche (construction…)
	amebots.oeil.pas() -- une tranche de la photo en cours, s'il y en a une
	tenir()
	amebots.telesiege.pas() -- la carte d'une ligne en marche, avant que ses sièges n'avancent
	acc_sante = acc_sante + dtime
	if acc_sante >= 0.5 then
		sante(acc_sante)
		amebots.objets.pas()
		amebots.en_main.pas()
		amebots.telesiege.veiller()
		amebots.voie.veiller()
		acc_sante = 0
	end
	acc = acc + dtime
	if acc < 1 then return end
	depuis_sauvegarde = depuis_sauvegarde + acc
	depuis_purge = depuis_purge + acc
	acc = 0
	amebots.presence.entretenir()
	amebots.voyage.veiller()
	amebots.sentinelle.nettoyer()
	amebots.installation.pas() -- à l'arrivée : la base, puis de quoi vivre, avant toute décision
	amebots.esprit.pas()
	amebots.soir.pas() -- le soir venu, la page de chacun
	if depuis_sauvegarde >= 60 then
		depuis_sauvegarde = 0
		amebots.sauver()
		amebots.actions.inventaire.sauver_tout()
	end
	if depuis_purge >= 3600 then -- journal d'annulation : entrées de plus de 30 jours
		depuis_purge = 0
		amebots.annulation.purger()
		amebots.ville.menage() -- parcelles laissées sans nouvelle
	end
end)

core.register_on_shutdown(function()
	amebots.sauver()
	amebots.actions.inventaire.sauver_tout()
end)
