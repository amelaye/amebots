-- Carte chargée (docs/SPEC.md §3.6) : chaque bot actif garde chargé le bloc où il se trouve, par forceload
-- TRANSITOIRE (jamais sauvegardé), dans un budget global (amebots_max_blocs_forces). Tout est libéré à la pause.
local M = { tenus = {} } -- [bot] = coin du bloc tenu

local function bloc(pos)
	return { x = math.floor(pos.x / 16) * 16, y = math.floor(pos.y / 16) * 16, z = math.floor(pos.z / 16) * 16 }
end

function M.compte()
	local n = 0
	for _ in pairs(M.tenus) do n = n + 1 end
	return n
end

function M.liberer(bot)
	local b = M.tenus[bot]
	if b then
		core.forceload_free_block(b, true)
		M.tenus[bot] = nil
	end
end

-- Garde chargé le bloc de pos pour ce bot ; false si le budget est atteint ou si le moteur refuse.
function M.tenir(bot, pos, max)
	local b = bloc(pos)
	local actuel = M.tenus[bot]
	if actuel and actuel.x == b.x and actuel.y == b.y and actuel.z == b.z then return true end
	M.liberer(bot)
	if M.compte() >= max then return false end
	if not core.forceload_block(b, true) then return false end
	M.tenus[bot] = b
	return true
end

function M.liberer_tout()
	for bot in pairs(M.tenus) do M.liberer(bot) end
end

return M
