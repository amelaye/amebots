-- Contrôles statiques du code du mod (docs/SPEC.md §10.7, point 2 ; agent security-reviewer, points 2, 12 et 14) :
-- les seules écritures directes dans le monde sont dans le journal d'annulation ; les seuls changements de
-- privilèges dans comptes.lua ; aucun coup porté à une entité.
local T = ...

-- Fichiers Lua du mod livré (ni tests/, ni tools/, ni dépendances).
local function fichiers_du_mod()
	local t = {}
	local p = io.popen('cd "' .. T.Mock.ROOT .. '" && find . \\( -path ./tests -o -path ./tools -o -path ./.deps '
		.. '-o -path ./.run -o -path ./dist \\) -prune -o -name "*.lua" -type f -print')
	for f in p:lines() do t[#t + 1] = f:sub(3) end
	p:close()
	table.sort(t)
	return t
end

local function lire(f)
	local h = assert(io.open(T.Mock.ROOT .. "/" .. f, "r"))
	local s = h:read("*a")
	h:close()
	-- les commentaires ne comptent pas
	return (s:gsub("%-%-[^\n]*", ""))
end

local function trouve(motifs, autorises)
	local fautes = {}
	for _, f in ipairs(fichiers_du_mod()) do
		if not autorises[f] then
			local s = lire(f)
			for _, m in ipairs(motifs) do
				if s:find(m) then fautes[#fautes + 1] = f .. " : " .. m end
			end
		end
	end
	return fautes
end

T.describe("code du mod (statique)", function()
	T.it("écritures directes dans le monde : seulement dans annulation.lua", function()
		local fautes = trouve({ "set_node%s*%(", "swap_node%s*%(", "remove_node%s*%(", "add_node%s*%(",
			"bulk_set_node%s*%(", "write_to_map%s*%(", "set_data%s*%(", "place_schematic" },
			{ ["annulation.lua"] = true })
		T.eq(#fautes, 0, table.concat(fautes, " ; "))
	end)

	T.it("inventaire d'un nœud : écrit par le four, le Digtron, l'entrepôt et les machines ; lu par garde, annulation",
		function()
			local fautes = trouve({ "get_meta%b():get_inventory", "get_inventory%s*%(%s*{%s*type%s*=%s*\"node\"" },
				{ ["corps/four.lua"] = true, ["corps/digtron.lua"] = true, ["garde.lua"] = true,
					["corps/coffre.lua"] = true, ["annulation.lua"] = true, ["corps/machines.lua"] = true,
					["corps/techage.lua"] = true })
			T.eq(#fautes, 0, table.concat(fautes, " ; "))
			T.not_contains(lire("annulation.lua"):match("local function coffre_plein.-\nend") or "", "set_")
			T.not_contains(lire("garde.lua"):match("local function inventaire_plein.-\nend") or "", "set_")
		end)

	T.it("changements de privilèges : seulement dans comptes.lua", function()
		local fautes = trouve({ "set_player_privs%s*%(", "change_player_privs%s*%(" }, { ["comptes.lua"] = true })
		T.eq(#fautes, 0, table.concat(fautes, " ; "))
	end)

	T.it("aucun coup porté à une entité ni à un joueur", function()
		local fautes = trouve({ ":punch%s*%(", "set_hp%s*%(" }, {})
		T.eq(#fautes, 0, table.concat(fautes, " ; "))
	end)

	T.it("le test voit bien les fichiers du mod", function()
		local liste = table.concat(fichiers_du_mod(), " ")
		T.contains(liste, "garde.lua")
		T.contains(liste, "corps/actions.lua")
		T.not_contains(liste, "tests/")
	end)
end)
