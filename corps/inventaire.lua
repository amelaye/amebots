-- Inventaire des bots (docs/SPEC.md §3.5) et faux joueur (§3.4). Inventaire détaché, visible du seul compte du bot,
-- non modifiable par les joueurs ; sauvegardé dans le mod storage. Pas de mort, pas de perte d'objets.
-- Le faux joueur (fakelib) porte le nom du bot, sa position, sa direction et CET inventaire : ce que les mods
-- attribuent au « joueur » (propriétaire d'une machine, objets ramassés en creusant) va au bot.
local M = { inventaires = {} }

local LISTES = { main = 32, craft = 9 }
local REFUS = { allow_move = function() return 0 end, allow_put = function() return 0 end,
	allow_take = function() return 0 end }

local function cle(bot) return "inv:" .. bot end

function M.sauver(bot)
	local inv = M.inventaires[bot]
	if not inv then return end
	local t = {}
	for liste in pairs(LISTES) do
		t[liste] = {}
		for i, pile in ipairs(inv:get_list(liste)) do t[liste][i] = pile:to_string() end
	end
	amebots.stockage:set_string(cle(bot), core.write_json(t))
end

function M.get(bot)
	local inv = M.inventaires[bot]
	if inv then return inv end
	inv = core.create_detached_inventory("amebots_" .. bot, REFUS, bot)
	for liste, taille in pairs(LISTES) do inv:set_size(liste, taille) end
	local lu = amebots.stockage:get_string(cle(bot))
	local t = lu ~= "" and core.parse_json(lu) or {}
	for liste in pairs(LISTES) do
		for i, s in ipairs(t[liste] or {}) do inv:set_stack(liste, i, ItemStack(s)) end
	end
	M.inventaires[bot] = inv
	return inv
end

function M.sauver_tout()
	for bot in pairs(M.inventaires) do M.sauver(bot) end
end

-- Faux joueur du bot, tenant en main la case `index` de son inventaire principal (recréé avant chaque action).
function M.faux_joueur(bot, pos, direction, index)
	return fakelib.create_player({ name = bot, position = pos, direction = direction or { x = 0, y = 0, z = 1 },
		inventory = M.get(bot), wield_list = "main", wield_index = index or 1 })
end

-- Première case de l'inventaire principal qui contient cet objet, ou nil.
function M.case_de(bot, objet)
	for i, pile in ipairs(M.get(bot):get_list("main")) do
		if pile:get_name() == objet then return i end
	end
end

return M
