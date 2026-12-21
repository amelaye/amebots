-- Briques communes des plans paramétriques (logique pure, sans moteur ; skill build-design). Repère local : voir
-- plans/maison.lua (façade avant au sud en z = 0, y = 0 première rangée au-dessus du sol, terrain en y = −1).
-- param2 des escaliers : facedir (0 : monte vers +Z, 1 : +X, 2 : −Z, 3 : −X).
local M = {}

-- Nombre impair ramené dans ses bornes (un côté impair a un milieu : porte, axe, symétrie).
function M.impair(n, bornes)
	n = math.max(bornes[1], math.min(bornes[2], math.floor(n)))
	return n % 2 == 1 and n or n - 1
end

function M.borne(n, bornes) return math.max(bornes[1], math.min(bornes[2], math.floor(n))) end

-- Cases d'un plan : une seule par position (la dernière posée gagne), liste triée de bas en haut, puis z, puis x
-- (ordre de construction et déterminisme).
function M.cases()
	local c = { t = {} }
	function c.poser(x, y, z, role, p2) c.t[x .. "," .. y .. "," .. z] = { x, y, z, role, p2 or 0 } end
	function c.role(x, y, z)
		local v = c.t[x .. "," .. y .. "," .. z]
		return v and v[4]
	end
	function c.liste()
		local l = {}
		for _, v in pairs(c.t) do l[#l + 1] = v end
		table.sort(l, function(a, b)
			if a[2] ~= b[2] then return a[2] < b[2] end
			if a[3] ~= b[3] then return a[3] < b[3] end
			return a[1] < b[1]
		end)
		return l
	end
	return c
end

-- Toit en pyramide (en croupe sur un rectangle) couvrant x0..x1 × z0..z1 (débord compris), premier rang en y :
-- chaque rang rentre d'un bloc, pans (pentes ou escaliers) montant vers le centre, pièces d'angle aux coins (pointe
-- vers le centre : facedir 1 au sud-ouest, 0 au sud-est, 3 au nord-est, 2 au nord-ouest, lu dans les boîtes de
-- moreblocks et de stairs) ; le dernier rang (une case ou une ligne) en dalles.
-- rangs (facultatif) : au plus tant de rangs d'escaliers, puis un sommet plat en dalles (toit bas, en pavillon).
-- Renvoie le y du sommet.
function M.toit_pyramide(c, x0, z0, x1, z1, y, rangs)
	local n = 0
	while true do
		if x0 == x1 or z0 == z1 or (rangs and n == rangs) then
			for x = x0, x1 do
				for z = z0, z1 do c.poser(x, y, z, "toit_dalle") end
			end
			return y
		end
		for x = x0 + 1, x1 - 1 do
			c.poser(x, y, z0, "toit_escalier", 0)
			c.poser(x, y, z1, "toit_escalier", 2)
		end
		for z = z0 + 1, z1 - 1 do
			c.poser(x0, y, z, "toit_escalier", 1)
			c.poser(x1, y, z, "toit_escalier", 3)
		end
		c.poser(x0, y, z0, "toit_angle", 1)
		c.poser(x1, y, z0, "toit_angle", 0)
		c.poser(x1, y, z1, "toit_angle", 3)
		c.poser(x0, y, z1, "toit_angle", 2)
		x0, z0, x1, z1, y, n = x0 + 1, z0 + 1, x1 - 1, z1 - 1, y + 1, n + 1
	end
end

-- Abords d'une entrée en (px, ·, 0), façade avant : marche, chemin de 4 pavés, deux lumières à 2 blocs de l'axe ;
-- auvent (facultatif) : dalles au-dessus de la porte, sur tant de blocs de large. Renvoie le nombre de lumières posées.
function M.entree(c, px, auvent)
	if auvent then
		for dx = -math.floor(auvent / 2), math.floor(auvent / 2) do c.poser(px + dx, 3, -1, "appui") end
	end
	c.poser(px, 0, -1, "marche", 0)
	for dz = 1, 4 do c.poser(px, -1, -dz, "chemin") end
	for _, dx in ipairs({ -2, 2 }) do c.poser(px + dx, 0, -2, "lumiere_ext") end
	return 2
end

return M
