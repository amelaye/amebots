-- Voyages d'Archi hors du territoire (docs/SPEC.md §12.6 ; décisions de l'administratrice des 2026-12-24 et 28) : elle
-- seule, tant qu'elle a le privilège teleport, et quand un humain le lui demande (outils/voyage.lua). Elle arrive par
-- téléportation à une destination du réglage amebots_voyages, se promène À PIED dans un cercle, regarde et parle ; elle
-- ne pose ni ne creuse rien (garde.lua refuse tout hors du territoire, et aucun autre outil ne lui est proposé là-bas).
-- Elle n'entre pas chez un joueur : seulement dans les zones de l'administratrice. Le voyage a une fin, qui la ramène ;
-- une pause l'arrête sur place, une quarantaine la ramène.
local M = { visites = {} } -- [bot] = { nom, x, z, rayon, fin }
local S = core.get_translator("amebots")
local DUREE = 1800 -- secondes
local HAUT, BAS = 160, -32 -- où chercher le sol d'une destination

-- Ce qu'on peut faire en voyage.
M.PERMIS = { attendre = true, aller = true, rentrer = true, observer = true, regarder = true, voyager = true,
	se_promener = true, projet = true, envie = true, retenir_avis = true, creer_style = true, noter_consigne = true,
	voir_commandes = true, inventaire = true, repondre_commande = true }

function M.destinations()
	local t = {}
	for _, d in ipairs(amebots.cfg.voyages) do t[#t + 1] = d.nom end
	return t
end

function M.destination(nom)
	for _, d in ipairs(amebots.cfg.voyages) do
		if amebots.normaliser(d.nom) == amebots.normaliser(nom) then return d end
	end
end

function M.visite(bot) return M.visites[bot] end

-- Cette position fait-elle partie du voyage en cours de ce bot ?
function M.en_visite(bot, p)
	local v = M.visites[bot]
	return v ~= nil and (p.x - v.x) ^ 2 + (p.z - v.z) ^ 2 <= v.rayon ^ 2
end

function M.oublier(bot) M.visites[bot] = nil end

-- Où poser le pied : autour du point, la place à ciel ouvert la plus basse (la rue, plutôt qu'un toit).
local function arrivee(d)
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map({ x = d.x - 6, y = BAS, z = d.z - 6 }, { x = d.x + 6, y = HAUT, z = d.z + 6 })
	local zone, data = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data()
	local mieux
	for dx = -6, 6 do
		for dz = -6, 6 do
			for y = HAUT, BAS + 1, -1 do
				local c = data[zone:index(d.x + dx, y, d.z + dz)]
				if c ~= core.CONTENT_AIR and c ~= core.CONTENT_IGNORE then
					local def = core.registered_nodes[core.get_name_from_content_id(c)] or {}
					if def.walkable ~= false then
						local note = y + (math.abs(dx) + math.abs(dz)) * 0.25
						if (def.liquidtype or "none") == "none" and (not mieux or note < mieux.note) then
							mieux = { x = d.x + dx, y = y + 1, z = d.z + dz, note = note }
						end
						break
					elseif (def.liquidtype or "none") ~= "none" then break end
				end
			end
		end
	end
	return mieux and { x = mieux.x, y = mieux.y + 0.5, z = mieux.z }
end

-- Part en voyage ; rappel(ok, raison). La carte de l'arrivée est lue d'abord (elle existe déjà).
function M.partir(bot, d, rappel)
	if not core.check_player_privs(bot, { teleport = true }) then
		return rappel(false, S("tu n'as pas le privilège @1", "teleport"))
	end
	local generation = {}
	core.emerge_area({ x = d.x - 6, y = BAS, z = d.z - 6 }, { x = d.x + 6, y = HAUT, z = d.z + 6 }, function(_, _, reste)
		if reste > 0 or generation.fini then return end
		generation.fini = true
		if not amebots.etat.actif(amebots.e, bot) or not amebots.presence.entite.objet(bot) then
			return rappel(false, S("interrompu"))
		end
		local p = arrivee(d)
		if not p then return rappel(false, S("carte pas chargée là-bas")) end
		amebots.taches.annuler(bot)
		amebots.deplacement.annuler(bot)
		M.visites[bot] = { nom = d.nom, x = d.x, z = d.z, rayon = d.rayon, fin = core.get_us_time() / 1e6 + DUREE }
		amebots.presence.teleporter(bot, p)
		core.log("action", ("[amebots] %s en voyage : %s, %s"):format(bot, d.nom, core.pos_to_string(vector.round(p))))
		rappel(true)
	end)
end

function M.rentrer(bot)
	local v = M.visites[bot]
	if not v then return false end
	M.visites[bot] = nil
	amebots.deplacement.annuler(bot)
	amebots.presence.retour_base(bot)
	core.log("action", ("[amebots] %s rentre de voyage (%s)"):format(bot, v.nom))
	return true
end

-- Chaque seconde (boucle.lua) : un voyage a une fin, et le privilège se vérifie tant qu'il dure.
function M.veiller()
	for bot, v in pairs(M.visites) do
		if amebots.etat.actif(amebots.e, bot) and (core.get_us_time() / 1e6 > v.fin
				or not core.check_player_privs(bot, { teleport = true })) then
			M.rentrer(bot)
			amebots.esprit.declencher(bot, 3, ("Ton voyage à %s est fini : tu es de retour à la base."):format(v.nom))
		end
	end
end

return M
