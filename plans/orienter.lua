-- Orientation d'un plan (logique pure) : le repère local a sa façade avant au sud (vers −Z). On le tourne autour de Y
-- pour que la façade regarde l'orientation voulue, puis on le pose à l'origine du chantier. Les nœuds orientables
-- (escaliers, portes, pentes renversées ou couchées : les 24 sens du facedir) tournent avec.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local interieurs = dofile(racine .. "/plans/interieurs.lua")
local M = {}

-- (x, z) local -> (x, z) monde, et décalage du facedir (0 : +Z, 1 : +X, 2 : −Z, 3 : −X).
local ROTATIONS = {
	sud = { function(x, z) return x, z end, 0 },
	nord = { function(x, z) return -x, -z end, 2 },
	est = { function(x, z) return -z, x end, 3 },
	ouest = { function(x, z) return z, -x end, 1 },
}
M.ORIENTATIONS = { "nord", "sud", "est", "ouest" }
local MURAL = { [2] = { 1, 0 }, [3] = { -1, 0 }, [4] = { 0, 1 }, [5] = { 0, -1 } } -- wallmounted -> (x, z)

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
		if nom == nil then return nil, "rôle sans nœud dans la palette : " .. tostring(role) end
		local wx, wz = tourner(x, z)
		if role == "echelle" then -- wallmounted : le côté du mur qui la porte (2 : +X, 3 : −X, 4 : +Z, 5 : −Z)
			local v = MURAL[p2]
			if v then
				local mx, mz = tourner(v[1], v[2])
				for k, w in pairs(MURAL) do if w[1] == mx and w[2] == mz then p2 = k end end
			end
		elseif role:sub(1, 7) == "meuble." then
			p2 = interieurs.param2(role, p2 + decalage)
		else
			p2 = coupes.pivoter(p2, decalage)
		end
		-- false : une coupe que ce matériau n'a pas, et dont rien ne tient lieu
		if nom then t[#t + 1] = { pos = { x = origine.x + wx, y = origine.y + y, z = origine.z + wz }, nom = nom, param2 = p2,
			role = role } end
	end
	return t
end

return M
