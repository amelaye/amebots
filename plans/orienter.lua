-- Orientation d'un plan (logique pure) : le repère local a sa façade avant au sud (vers −Z). On le tourne autour de Y
-- pour que la façade regarde l'orientation voulue, puis on le pose à l'origine du chantier. Les nœuds orientables
-- (escaliers, portes : facedir 0..3, debout) tournent avec ; les dalles posées à plat restent à plat.
local M = {}

-- (x, z) local -> (x, z) monde, et décalage du facedir (0 : +Z, 1 : +X, 2 : −Z, 3 : −X).
local ROTATIONS = {
	sud = { function(x, z) return x, z end, 0 },
	nord = { function(x, z) return -x, -z end, 2 },
	est = { function(x, z) return -z, x end, 3 },
	ouest = { function(x, z) return z, -x end, 1 },
}
M.ORIENTATIONS = { "nord", "sud", "est", "ouest" }

-- (x, z) local -> (x, z) monde, sans translation ; nil si l'orientation est inconnue.
function M.tourner(orientation, x, z)
	local r = ROTATIONS[orientation]
	if r then return r[1](x, z) end
end

-- plan : sortie d'un générateur ; palette : rôle -> nœud ; origine : position monde du coin local (0, 0, 0).
-- Renvoie { {pos, nom, param2, role} … } dans l'ordre du plan (de bas en haut), ou nil, raison.
function M.compiler(plan, palette, origine, orientation)
	local r = ROTATIONS[orientation or "sud"]
	if not r then return nil, "orientation inconnue : " .. tostring(orientation) end
	local tourner, decalage = r[1], r[2]
	local t = {}
	for _, n in ipairs(plan.noeuds) do
		local x, y, z, role, p2 = n[1], n[2], n[3], n[4], n[5] or 0
		local nom = palette[role]
		if not nom then return nil, "rôle sans nœud dans la palette : " .. tostring(role) end
		local wx, wz = tourner(x, z)
		if p2 < 4 then p2 = (p2 + decalage) % 4 end
		t[#t + 1] = { pos = { x = origine.x + wx, y = origine.y + y, z = origine.z + wz }, nom = nom, param2 = p2,
			role = role }
	end
	return t
end

return M
