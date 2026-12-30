-- Présence des bots (docs/SPEC.md §3.6, §3.7, §12.1) : invocation, renvoi, et entretien des corps (un corps par bot
-- présent, recréé s'il a disparu avec son bloc ; bloc tenu chargé tant que le bot est actif). Les bots apparaissent
-- à la base : amebots_base, ou le centre du territoire, au sol ; une position hors du territoire n'est jamais reprise.
local entite = dofile(amebots.modpath .. "/corps/entite.lua")
local carte = dofile(amebots.modpath .. "/corps/carte.lua")

local M = { entite = entite, carte = carte }
local RAYON_BASE = 8
local base_prete = false
local base_demandee = false

local function dans_territoire(pos)
	local t = amebots.cfg.territoire
	return t ~= nil and pos.x >= t.x1 and pos.x <= t.x2 and pos.z >= t.z1 and pos.z <= t.z2
end
M.dans_territoire = dans_territoire

local function centre()
	local cfg = amebots.cfg
	if cfg.base then return cfg.base end
	local t = cfg.territoire
	return { x = math.floor((t.x1 + t.x2) / 2), y = 40, z = math.floor((t.z1 + t.z2) / 2) }
end
M.centre = centre

-- Charge la carte autour de la base (asynchrone), une seule fois.
local function preparer_base()
	if base_demandee then return end
	base_demandee = true
	local c = centre()
	core.emerge_area({ x = c.x - RAYON_BASE, y = c.y - 48, z = c.z - RAYON_BASE },
		{ x = c.x + RAYON_BASE, y = c.y + 48, z = c.z + RAYON_BASE }, function(_, _, restant)
			if restant == 0 then base_prete = true end
		end)
end

-- Premier nœud praticable sous deux nœuds libres et secs (ni solides, ni liquides), en descendant la colonne (x, z).
local function libre(def) return def and not def.walkable and (def.liquidtype or "none") == "none" end

local function de_l_arbre(def)
	return def and def.groups and ((def.groups.leaves or 0) > 0 or (def.groups.tree or 0) > 0)
end

local function sol(x, z)
	local c = centre()
	for y = c.y + 47, c.y - 47, -1 do
		local def = core.registered_nodes[core.get_node({ x = x, y = y, z = z }).name]
		local dessus = core.registered_nodes[core.get_node({ x = x, y = y + 1, z = z }).name]
		local tete = core.registered_nodes[core.get_node({ x = x, y = y + 2, z = z }).name]
		local arbre = de_l_arbre(def)
		if def and (def.groups or {}).snowy then -- la neige sur une branche n'est pas le sol (constaté le 2026-12-27)
			arbre = de_l_arbre(core.registered_nodes[core.get_node({ x = x, y = y - 1, z = z }).name])
		end
		if def and def.walkable and not arbre and libre(dessus) and libre(tete) then
			return { x = x, y = y + 1, z = z }
		end
	end
end

-- Place à la base du bot de rang i (grille de 4 × 2, deux blocs d'écart), ou nil tant que la carte n'est pas prête.
local function place_a_la_base(i)
	preparer_base()
	if not base_prete then return nil end
	local c = centre()
	local x, z = c.x + ((i - 1) % 4) * 2 - 3, c.z + math.floor((i - 1) / 4) * 2 - 1
	local nom, dehors = amebots.fiches.liste[i].nom, nil
	for r = 0, RAYON_BASE - 4 do -- la place prévue, sinon la plus proche autour (eau, falaise…)
		for dx = -r, r do
			for dz = -r, r do
				if math.max(math.abs(dx), math.abs(dz)) == r then
					local p = sol(x + dx, z + dz)
					-- dans une de ses zones, s'il en a : posé juste dehors, il y serait ramené sans fin
					if p and (not amebots.zones.a_des_zones(nom) or amebots.zones.circule(nom, p)) then return p end
					dehors = dehors or p
				end
			end
		end
	end
	return dehors
end

function M.invoquer(fiche)
	local b = amebots.etat.bot(amebots.e, fiche.nom)
	b.present, b.renvoye = true, nil
	amebots.sauver()
	core.log("action", "[amebots] invoqué : " .. fiche.nom)
end

function M.renvoyer(fiche)
	local b = amebots.etat.bot(amebots.e, fiche.nom)
	local obj = entite.objet(fiche.nom)
	if obj then b.pos = entite.noeud(obj:get_pos()) end
	b.present, b.renvoye = false, true -- ne revient pas de lui-même au démarrage (init.lua)
	amebots.esprit.vider(fiche.nom)
	amebots.taches.annuler(fiche.nom)
	entite.retirer(fiche.nom)
	carte.liberer(fiche.nom)
	amebots.voyage.oublier(fiche.nom)
	amebots.suite.oublier(fiche.nom)
	amebots.sauver()
	core.log("action", "[amebots] renvoyé : " .. fiche.nom)
end

-- Téléportation d'un corps : la destination est d'abord gardée chargée (sinon l'entité, arrivée dans un bloc
-- inactif, serait effacée), et la position sauvée tout de suite (si le corps disparaît, il réapparaît là).
function M.teleporter(nom, pos)
	carte.tenir(nom, { pos }, amebots.cfg.max_blocs_forces)
	core.load_area({ x = pos.x, y = pos.y - 2, z = pos.z }, { x = pos.x, y = pos.y + 2, z = pos.z })
	amebots.etat.bot(amebots.e, nom).pos = vector.round(pos)
	local obj = entite.objet(nom)
	if obj then
		if obj:get_attach() then amebots.telesiege.descendre(nom) end -- assis, il n'irait nulle part
		obj:set_velocity({ x = 0, y = 0, z = 0 })
		obj:set_pos(pos)
	end
end

-- Garde chargés le bloc du corps et ceux où il arrive dans 1,5 et 3 s (le moteur met jusqu'à 2 s à activer un bloc),
-- ou à la place du dernier celui que sa tâche demande (son four) : appelé à chaque pas (boucle.lua).
function M.tenir(nom, obj)
	local p = obj:get_pos()
	local v = obj:get_velocity()
	local function dans(s)
		return { x = p.x + v.x * s, y = p.y + math.max(-32, math.min(32, v.y * s)), z = p.z + v.z * s }
	end
	carte.tenir(nom, { p, dans(1.5), amebots.taches.a_tenir(nom) or dans(3) }, amebots.cfg.max_blocs_forces,
		amebots.taches.tenir(nom))
end

-- Frontières (demandes de l'administratrice) : un bot reste dans SES ZONES de travail (la sienne, une où il est
-- invité, la base) ; il n'en sort que pour aller de l'une à l'autre (déplacement en cours). Sans aucune zone, le
-- territoire en tient lieu. Et jamais, même en route, il ne sort du territoire. S'il arrive au bord (poussé, chute,
-- élan), il fait demi-tour ; s'il est quand même dehors, il rentre à pied (jamais de téléport : administratrice,
-- 2026-12-28). Dehors, les garde-fous lui refusent tout.
-- Incident noté. Appelé à chaque pas, pour chaque bot qui a un corps.
local dernier_dedans = {} -- [bot] = dernière position à l'intérieur

local function dedans(nom, p, en_route)
	if amebots.voyage.visite(nom) then return amebots.voyage.en_visite(nom, p), "promenade" end -- Archi en voyage
	if not dans_territoire(p) then return false, "territoire" end
	-- au lit, il ne travaille pas et ne bouge pas : la base lui est ouverte, même sans zone de ce nom (sommeil.lua)
	if en_route or amebots.sommeil.dort(nom) or amebots.suite.permis(nom) or not amebots.zones.a_des_zones(nom) then
		return true
	end
	return amebots.zones.circule(nom, p), "zone de travail"
end
local REGARD = 0.6 -- secondes d'élan regardées devant
local RENTRER = 30   -- secondes entre deux départs, si le premier n'a pas suffi
local rentre = {}   -- [bot] = pas avant (core.get_us_time)

function M.frontiere(nom, obj)
	local p = obj:get_pos()
	local route = amebots.deplacement.en_cours[nom]
	if route and route.retour then return end
	local en_route = route ~= nil
	local ok, quoi = dedans(nom, p, en_route)
	if not ok then
		amebots.deplacement.annuler(nom)
		if not amebots.etat.actif(amebots.e, nom) then return end -- en pause ou en quarantaine, il ne bouge pas
		-- pas de chemin : on réessaie de temps en temps, pas dix fois par seconde (constaté le 2026-12-23)
		if core.get_us_time() < (rentre[nom] or 0) then return end
		rentre[nom] = core.get_us_time() + RENTRER * 1e6
		local retour = dernier_dedans[nom]
		-- sa zone vient peut-être de se fermer sous ses pieds : ce point-là n'est plus dedans non plus
		if not retour or not dedans(nom, retour) then retour = M.place_base(nom) end
		local part = retour and amebots.deplacement.aller(nom, retour, nil, nil, true)
		if part and amebots.suite.finie(nom) then return end -- on l'avait mené là (corps/suite.lua)
		amebots.disjoncteur.incident(nom, "hors de sa " .. quoi .. (part and " : il rentre à pied"
			or " : pas de chemin pour rentrer (/amebots rappel)"))
		return
	end
	if not amebots.sommeil.dort(nom) then dernier_dedans[nom] = p end -- levé, il retourne là où il travaillait
	rentre[nom] = nil
	local v = obj:get_velocity()
	local devant = { x = p.x + v.x * REGARD, y = p.y, z = p.z + v.z * REGARD }
	local ok2, quoi2 = dedans(nom, devant, en_route)
	if not ok2 then
		amebots.deplacement.annuler(nom)
		obj:set_velocity({ x = -v.x, y = v.y, z = -v.z }) -- demi-tour
		amebots.disjoncteur.incident(nom, "bord de sa " .. quoi2 .. " atteint : demi-tour")
	end
end

-- Sous ses pieds, la carte n'est pas chargée : « ignore » n'est pas solide pour le moteur, il passerait au travers
-- du sol (constaté au J3). Il reste suspendu sur place jusqu'au chargement. Appelé à chaque pas.
local suspendus = {}

function M.suspendre_si_vide(nom, obj)
	local p = obj:get_pos()
	if not core.get_node_or_nil({ x = p.x, y = p.y - 1, z = p.z }) then
		suspendus[nom] = true
		obj:set_velocity({ x = 0, y = 0, z = 0 })
		obj:set_acceleration({ x = 0, y = 0, z = 0 })
	elseif suspendus[nom] then
		suspendus[nom] = nil
		local d = amebots.deplacement.en_cours[nom]
		if not d or d.mode == "marche" then obj:set_acceleration({ x = 0, y = -9.81, z = 0 }) end
	end
end

-- Place du bot à la base, où il apparaît et revient (au sol, praticable), ou nil tant que la carte n'est pas prête.
function M.place_base(nom)
	for i, f in ipairs(amebots.fiches.liste) do
		if f.nom == nom then return place_a_la_base(i) end
	end
end

-- Retour immédiat à la base : l'administratrice le rappelle (/amebots rappel), ou une soupape l'écarte (quarantaine).
-- Rien d'autre : les bots marchent.
function M.retour_base(nom)
	amebots.voyage.oublier(nom)
	local pos = M.place_base(nom)
	if pos then M.teleporter(nom, { x = pos.x, y = pos.y + 0.5, z = pos.z }) end
end

-- Quarantaine (disjoncteur, sentinelle) : déplacement coupé, retour immédiat à la base, puis plus rien de tenu.
function M.quarantaine(nom)
	amebots.esprit.vider(nom)
	amebots.taches.annuler(nom)
	amebots.deplacement.annuler(nom)
	M.retour_base(nom)
	carte.liberer(nom)
end

-- Pause ou arrêt : le déplacement s'arrête net, le corps reste où il est, plus rien ne garde son bloc chargé.
function M.geler(nom)
	amebots.esprit.vider(nom)
	amebots.taches.annuler(nom)
	amebots.deplacement.annuler(nom)
	carte.liberer(nom)
end

function M.geler_tout()
	amebots.esprit.vider_tout()
	for _, f in ipairs(amebots.fiches.liste) do amebots.taches.annuler(f.nom) end
	amebots.deplacement.annuler_tout()
	carte.liberer_tout()
end

-- Appelé chaque seconde par boucle.lua.
function M.entretenir()
	if not amebots.cfg.territoire then return end -- territoire invalide : aucun corps (config.lua)
	local e, max = amebots.e, amebots.cfg.max_blocs_forces
	for i, fiche in ipairs(amebots.fiches.liste) do
		local nom = fiche.nom
		local b = e.bots[nom]
		if b and b.present then
			local actif = amebots.etat.actif(e, nom)
			local obj = entite.objet(nom)
			if obj then
				b.pos = entite.noeud(obj:get_pos())
				if not actif then carte.liberer(nom) end
			else
				local pos = b.pos and dans_territoire(b.pos) and b.pos or place_a_la_base(i)
				if pos then
					if actif then carte.tenir(nom, { pos }, max) end
					if core.get_node_or_nil(pos) then
						b.pos = pos
						entite.apparaitre(fiche, { x = pos.x, y = pos.y + 0.5, z = pos.z })
					end
				end
			end
		end
	end
end

return M
