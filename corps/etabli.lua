-- L'établi du débutant (docs/SPEC.md §3.9) : de quoi se fabriquer les objets de base d'un joueur (installation.lua,
-- lit.lua) avec les vraies recettes, étape par étape (tronc, planches, bâtons, outil). Le bot emploie ce qu'il porte ;
-- la matière qui manque (tronc, pavé, charbon, laine…) lui est donnée, comptée comme une fourniture : ni livrable, ni à
-- donner. Le modèle n'y a pas accès : seuls les objets de ces deux modules passent par ici.
local M = {}
local S = core.get_translator("amebots")

-- L'objet choisi pour un groupe d'une recette, et ce qui se fabrique au lieu d'être donné
local GROUPES = { ["group:wood"] = "default:wood", ["group:stick"] = "default:stick",
	["group:stone"] = "default:cobble", ["group:tree"] = "default:tree", ["group:wool"] = "wool:white",
	["group:coal"] = "default:coal_lump" }
local INTERMEDIAIRES = { ["default:wood"] = true, ["default:stick"] = true }
-- Un groupe qu'aucune ligne ne prévoit (« group:charcoal » : le charbon de bois d'ethereal, dont une recette de torches
-- se sert ; son serveur, 2026-12-31) : le premier objet du registre, par ordre alphabétique, qui en est. Sinon le nom
-- reçu.
local function matiere(nom)
	if GROUPES[nom] or nom:sub(1, 6) ~= "group:" then return GROUPES[nom] or nom end
	local groupes, choix = nom:sub(7):split(","), nil
	for objet, def in pairs(core.registered_items) do
		local bon = objet ~= "" and (def.groups or {}).not_in_creative_inventory ~= 1 and (not choix or objet < choix)
		for _, g in ipairs(groupes) do bon = bon and core.get_item_group(objet, g:trim()) > 0 end
		if bon then choix = objet end
	end
	return choix or nom
end
local PROFONDEUR = 3
local CASES = 5 -- cases libres qu'il faut au plus : planches, bâtons, matière, objet, restes

function M.donner(bot, objet, n)
	local inv = amebots.actions.inventaire
	if not core.registered_items[objet] then return false end
	if not inv.get(bot):add_item("main", ItemStack(objet .. " " .. n)):is_empty() then return false end
	inv.noter_fourniture(bot, objet, n)
	return true
end

local avant = {} -- [bot] = ce qu'il portait avant de se mettre à l'établi

-- Libère quelques cases le temps de fabriquer et de poser : ce qui y était attend dans la grille d'artisanat du sac.
function M.faire_place(bot)
	avant[bot] = amebots.actions.inventaire.photo(bot)
	local inv, libres = amebots.actions.inventaire.get(bot), 0
	for _, p in ipairs(inv:get_list("main")) do if p:is_empty() then libres = libres + 1 end end
	for i = inv:get_size("main"), 1, -1 do
		if libres >= CASES then return end
		local p = inv:get_stack("main", i)
		if not p:is_empty() and inv:room_for_item("craft", p) then
			inv:add_item("craft", p)
			inv:set_stack("main", i, ItemStack(""))
			libres = libres + 1
		end
	end
end

-- Tout revient dans le sac. S'il est plein, les chutes s'en vont (la planche de trop, d'un tronc donné) : sinon une
-- pile à lui restait dans la grille (constaté le 2026-12-28). Jamais plus que ce qu'il a gagné à l'établi.
function M.remettre(bot)
	local inv = amebots.actions.inventaire.get(bot)
	local function ranger()
		for i = 1, inv:get_size("craft") do
			inv:set_stack("craft", i, inv:add_item("main", inv:get_stack("craft", i)))
		end
	end
	ranger()
	for _, chute in ipairs({ "default:stick", "default:wood" }) do
		if inv:is_empty("craft") then break end
		local porte = amebots.aides.compter(inv:get_list("craft"), amebots.actions.inventaire.photo(bot))
		local trop = (porte[chute] or 0) - ((avant[bot] or porte)[chute] or 0)
		if trop > 0 then
			inv:remove_item("main", ItemStack(chute .. " " .. trop))
			ranger()
		end
	end
	avant[bot] = nil
	amebots.actions.inventaire.sauver(bot)
end

-- Au fond, sa pioche casse (vrai Ollama, J11 : soixante pierres, et la descente s'arrêtait là) : avec le pavé
-- qu'il vient de miner, il s'en refait une, comme un joueur. Seulement s'il n'a plus aucune pioche. Vrai si
-- c'est fait.
function M.repiocher(bot)
	local inv = amebots.actions.inventaire
	for objet in pairs(inv.photo(bot)) do if core.get_item_group(objet, "pickaxe") > 0 then return false end end
	if inv.porte(bot, "default:cobble") < 3 then return false end
	M.faire_place(bot)
	local ok = M.fabriquer(bot, "default:pick_stone", 1)
	M.remettre(bot)
	if ok then core.log("action", ("[amebots] %s s'est refait une pioche"):format(bot)) end
	return ok
end

-- Fabrique jusqu'à porter n × objet. Renvoie vrai, ou faux et la raison.
function M.fabriquer(bot, objet, n, profondeur)
	local outils, inv = amebots.esprit.savoir, amebots.actions.inventaire
	profondeur = profondeur or 1
	for _ = 1, 20 do
		if inv.porte(bot, objet) >= n then return true end
		local manque = outils.manque(bot, objet)
		if not manque then return false, S("rien ne permet de le fabriquer ici : @1", objet) end
		for _, m in ipairs(manque) do
			local quoi = matiere(m[1])
			local fait = INTERMEDIAIRES[quoi] and profondeur < PROFONDEUR
				and M.fabriquer(bot, quoi, inv.porte(bot, quoi) + m[2], profondeur + 1)
			if not fait and not M.donner(bot, quoi, m[2]) then return false, S("il manque : @1", quoi) end
		end
		local ok, raison = outils.a_l_etabli(bot, objet)
		if not ok then return false, raison end
	end
	return false, S("rien ne permet de le fabriquer ici : @1", objet)
end

return M
