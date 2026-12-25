-- Suites automatiques (docs/SPEC.md §4.6, demande de l'administratrice du 2026-12-25) : ce qui n'a qu'une suite sensée
-- se fait sans demander au modèle (paver la rue qu'on vient de prendre, déclarer finie une parcelle qui l'est, poser
-- l'équipement suivant). Ici : QUELLE suite, d'après le carnet de la ville ; esprit.lua l'exécute comme une décision
-- ordinaire, donc avec les mêmes outils et les mêmes garde-fous.
-- Jamais un choix de goût : ce qu'on bâtit sur une parcelle, un style, un projet, un ouvrage à reprendre restent au
-- modèle. Lecture seule.
local M = {}

-- Les travaux qui achèvent une parcelle, par type de zone. Pas les bâtiments (type chantier) : Archi regarde d'abord
-- son ouvrage et peut vouloir le reprendre ; sa parcelle finie se déclare plus tard, à un moment creux.
local ACHEVE = { amenager_champ = "ferme", construire_enclos = "ferme", construire_installation = "atelier",
	descendre = "mine", poser_voie = "couloir", construire_telesiege = "telesiege" }

-- Ce qui compte comme un ouvrage fini : une pause suit (amebots_suites).
function M.ouvrage(outil, args)
	return outil == "paver" or outil == "equiper_ville" or outil == "ville" and args.operation == "terminer"
end

local function action(outil, args) return { outil = outil, args = args } end
local function terminer(p) return action("ville", { operation = "terminer", parcelle = p.id }) end

-- Il vient de réussir `outil` : la seule suite sensée, ou nil.
function M.apres(bot, outil, args)
	local ville = amebots.ville
	local v = ville.courante()
	if outil == "ville" and args.operation == "prendre" then
		local p = ville.parcelle(args.parcelle, v)
		return p and p.bot == bot and p.etat == "prise" and ville.voirie(p) and action("paver", { parcelle = p.id }) or nil
	end
	if M.ouvrage(outil, args) then return M.prochaine(bot) end
	for _, p in ipairs(ACHEVE[outil] and v and ville.tenues(v, bot) or {}) do
		if ville.type_de(p) == ACHEVE[outil] and ville.verifier(p) then return terminer(p) end
	end
end

-- Il n'a rien en cours : la routine qui l'attend en ville, ou nil s'il a un vrai choix à faire.
function M.prochaine(bot)
	local ville = amebots.ville
	local v = ville.courante()
	if v then
		local tenues = ville.tenues(v, bot)
		for _, p in ipairs(tenues) do
			if ville.voirie(p) and not p.pave then return action("paver", { parcelle = p.id }) end
			if ville.verifier(p) then return terminer(p) end
		end
		if tenues[1] then return nil end -- que bâtir dessus ? à lui de le dire
		local libre = v.etat == "active" and ville.libres(v, amebots.fiches.par_nom[bot])[1]
		if libre then return action("ville", { operation = "prendre", parcelle = libre.id }) end
	end
	local _, _, numero = ville.A_EQUIPER(bot)
	return numero and action("equiper_ville", { equipement = numero }) or nil
end

return M
