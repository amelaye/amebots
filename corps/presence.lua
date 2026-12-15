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

local function sol(x, z)
	local c = centre()
	for y = c.y + 47, c.y - 47, -1 do
		local def = core.registered_nodes[core.get_node({ x = x, y = y, z = z }).name]
		local dessus = core.registered_nodes[core.get_node({ x = x, y = y + 1, z = z }).name]
		local tete = core.registered_nodes[core.get_node({ x = x, y = y + 2, z = z }).name]
		local arbre = def and def.groups and ((def.groups.leaves or 0) > 0 or (def.groups.tree or 0) > 0)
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
	for r = 0, RAYON_BASE - 4 do -- la place prévue, sinon la plus proche autour (eau, falaise…)
		for dx = -r, r do
			for dz = -r, r do
				if math.max(math.abs(dx), math.abs(dz)) == r then
					local p = sol(x + dx, z + dz)
					if p then return p end
				end
			end
		end
	end
end

function M.invoquer(fiche)
	amebots.etat.bot(amebots.e, fiche.nom).present = true
	amebots.sauver()
	core.log("action", "[amebots] invoqué : " .. fiche.nom)
end

function M.renvoyer(fiche)
	local b = amebots.etat.bot(amebots.e, fiche.nom)
	local obj = entite.objet(fiche.nom)
	if obj then b.pos = vector.round(obj:get_pos()) end
	b.present = false
	entite.retirer(fiche.nom)
	carte.liberer(fiche.nom)
	amebots.sauver()
	core.log("action", "[amebots] renvoyé : " .. fiche.nom)
end

-- Pause ou arrêt : le corps reste où il est, mais plus rien ne garde son bloc chargé.
function M.geler(nom)
	carte.liberer(nom)
end

function M.geler_tout()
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
				b.pos = vector.round(obj:get_pos())
				if actif then carte.tenir(nom, b.pos, max) else carte.liberer(nom) end
			else
				local pos = b.pos and dans_territoire(b.pos) and b.pos or place_a_la_base(i)
				if pos then
					if actif then carte.tenir(nom, pos, max) end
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
