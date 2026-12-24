-- Carte chargée (docs/SPEC.md §3.6) : chaque bot actif garde chargés, par forceload TRANSITOIRE (jamais sauvegardé),
-- le bloc où il se trouve et ceux où il arrive dans les 3 secondes (d'après sa vitesse) — sinon une entité qui passe
-- dans un bloc inactif est gelée ou effacée, et le moteur met jusqu'à 2 s à activer un bloc demandé (constaté au J3 :
-- vol, chute). Trois blocs au plus par bot, et ceux qu'une tâche demande en plus (un enclos de Sillon : quatre au
-- plus), dans un budget global (amebots_max_blocs_forces). Libérés à la pause.
local M = { tenus = {} } -- [bot] = { [clé] = coin du bloc }

-- Bloc de carte d'une position : celui de son nœud, comme le moteur. Un corps debout en y = -0,49 est dans le nœud 0,
-- pas dans le bloc d'en dessous (constaté au J10b : Pioche, au fond de son puits, s'éteignait et reprenait son poste
-- toutes les 32 secondes).
local function bloc(pos)
	local function coin(v) return math.floor(math.floor(v + 0.5) / 16) * 16 end
	return { x = coin(pos.x), y = coin(pos.y), z = coin(pos.z) }
end

local function cle(b) return b.x .. "," .. b.y .. "," .. b.z end

function M.compte()
	local n = 0
	for _, blocs in pairs(M.tenus) do
		for _ in pairs(blocs) do n = n + 1 end
	end
	return n
end

function M.liberer(bot)
	for _, b in pairs(M.tenus[bot] or {}) do core.forceload_free_block(b, true) end
	M.tenus[bot] = nil
end

-- Garde chargés les blocs de ces positions (trois au plus) pour ce bot, et ceux de `aussi` (quatre au plus,
-- abandonnés les premiers si le budget manque) ; false si le budget est atteint.
function M.tenir(bot, positions, max, aussi)
	local voulus = {}
	for i = 1, math.min(3, #positions) do
		local b = bloc(positions[i])
		voulus[cle(b)] = b
	end
	for i = 1, math.min(4, #(aussi or {})) do
		local b = bloc(aussi[i])
		voulus[cle(b)] = b
	end
	local actuels = M.tenus[bot] or {}
	local pareil = true
	for k in pairs(voulus) do if not actuels[k] then pareil = false end end
	for k in pairs(actuels) do if not voulus[k] then pareil = false end end
	if pareil then return true end
	M.liberer(bot)
	local n = 0
	for _ in pairs(voulus) do n = n + 1 end
	if M.compte() + n > max then
		if aussi and #aussi > 0 then return M.tenir(bot, positions, max) end -- son propre bloc avant celui de l'enclos
		return false
	end
	M.tenus[bot] = {}
	for k, b in pairs(voulus) do
		if core.forceload_block(b, true) then M.tenus[bot][k] = b end
	end
	return true
end

-- Terrain jamais généré (nœuds « ignore ») dans cette petite boîte (16 blocs de côté au plus : ses coins suffisent) ?
-- Une mine profonde en rencontre : personne n'y est jamais allé (constaté le 2026-12-22). On demande sa génération au
-- moteur, sans l'attendre. `t` garde la demande en cours. Renvoie "prete", "attendre", ou "absente" après 30 s.
local GENERATION_MAX = 30
function M.generer(t, p1, p2)
	core.load_area(p1, p2)
	local manque = false
	for _, x in ipairs({ p1.x, p2.x }) do
		for _, y in ipairs({ p1.y, p2.y }) do
			for _, z in ipairs({ p1.z, p2.z }) do
				local n = core.get_node_or_nil({ x = x, y = y, z = z })
				if not n or n.name == "ignore" then manque = true end
			end
		end
	end
	if not manque then
		t.generation = nil
		return "prete"
	end
	local maintenant = core.get_us_time() / 1e6
	if not t.generation then
		t.generation = maintenant
		core.emerge_area(p1, p2)
	end
	return maintenant - t.generation < GENERATION_MAX and "attendre" or "absente"
end

function M.liberer_tout()
	for bot in pairs(M.tenus) do M.liberer(bot) end
end

return M
