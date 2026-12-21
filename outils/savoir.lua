-- Outils communs du savoir (docs/OUTILS.md §4, docs/SPEC.md §11 ; jalon J6b) : parcourir_objets, chercher_recette,
-- chercher_savoir, fabriquer. Tout vient de savoir.lua, donc du serveur où le mod tourne (unified_inventory s'il est
-- là, le registre, les minerais et décors du générateur) : aucune base extérieure. Aucun outil ici ne touche au
-- monde : fabriquer ne change que l'inventaire du bot, par une vraie recette du moteur (core.get_craft_result), sans
-- rappel des mods.
local mp = amebots.modpath
local savoir_mod = dofile(mp .. "/savoir.lua")

local M = {}
local FABRIQUER_MAX = 99 -- fabrications au plus par appel (chaque tour : une recette, quelques piles)

local function texte(s) return core.get_translated_string("fr", s or "") end
local function brut(s)
	if core.strip_escapes then return core.strip_escapes(s) end
	return (tostring(s):gsub("\27%([^)]*%)", ""):gsub("\27.", ""))
end

-- Instance du savoir, créée au premier usage (tous les mods chargés). Mods cachés et liste noire : jamais montrés.
local instance
function M.savoir()
	if instance then return instance end
	local caches = amebots.cfg.mods_caches or {}
	instance = savoir_mod.nouveau({
		items = core.registered_items, aliases = core.registered_aliases, ui = rawget(_G, "unified_inventory"),
		recettes = core.get_all_craft_recipes, traduire = texte, brut = brut, normaliser = amebots.normaliser,
		minerais = core.registered_ores, decors = core.registered_decorations,
		exclu = function(n)
			return amebots.garde.en_liste_noire(n) or caches[n:match("^([^:]+):") or ""] == true
		end,
	})
	return instance
end

-- Ce que le bot porte : nom -> nombre.
local function porte(bot)
	local t = {}
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		if not p:is_empty() then t[p:get_name()] = (t[p:get_name()] or 0) + p:get_count() end
	end
	return t
end

-- Une fabrication à l'établi : la grille du plan passée au moteur, qui donne le résultat et les restes (seau vide…).
-- Renvoie le nom fabriqué et le nombre, ou nil, raison.
local function fabriquer_une(bot, recette, plan, voulu)
	local w = recette.type == "shapeless" and 3 or math.max(1, recette.largeur)
	local cases = 0
	for i in pairs(plan.grille) do cases = math.max(cases, i) end
	local items = {}
	if recette.type == "shapeless" then -- sans forme : les objets tassés dans l'ordre de la recette
		local k = {}
		for i in pairs(plan.grille) do k[#k + 1] = i end
		table.sort(k)
		for j = 1, 9 do items[j] = k[j] and plan.grille[k[j]] or "" end
	else
		for i = 1, w * math.ceil(cases / w) do items[i] = plan.grille[i] or "" end
	end
	local sortie, restes = core.get_craft_result({ method = "normal", width = w, items = items })
	local nom = sortie and sortie.item and sortie.item:get_name() or ""
	if nom ~= voulu then return nil, "le moteur refuse cette recette" end
	local inv = amebots.actions.inventaire.get(bot)
	if not inv:room_for_item("main", sortie.item) then return nil, "ton sac est plein" end
	for _, n in ipairs(items) do
		if n ~= "" then inv:remove_item("main", ItemStack(n .. " 1")) end
	end
	-- restes : dans la grille décrémentée, ou à part quand la grille n'a plus de place (sortie.replacements)
	for _, liste in ipairs({ restes and restes.items or {}, sortie.replacements or {} }) do
		for _, r in ipairs(liste) do
			if not r:is_empty() then inv:add_item("main", r) end
		end
	end
	inv:add_item("main", sortie.item)
	return nom, sortie.item:get_count()
end

M.liste = { "parcourir_objets", "chercher_recette", "chercher_savoir", "fabriquer" }

M.defs = {
	parcourir_objets = {
		args = { categorie = { type = "enum", valeurs = { "tous" } }, recherche = { type = "string", max = 40 },
			page = { type = "number", min = 1, max = 999 } },
		ligne = "parcourir_objets(categorie, recherche, page) — feuilleter les objets du serveur",
		executer = function(_, args)
			local s = M.savoir()
			local r, err = s.parcourir(args.categorie or "tous", args.recherche or "", args.page or 1)
			if not r then return { ok = false, resume = err, duree = "instant" } end
			local quoi = (args.categorie or "tous") .. ((args.recherche or "") ~= "" and
				(", « %s »"):format(args.recherche) or "")
			if r.total == 0 then
				return { ok = true, resume = quoi .. " : aucun objet ; essaie une autre recherche", duree = "instant" }
			end
			local l = {}
			for _, o in ipairs(r.objets) do l[#l + 1] = ("%s (%s)"):format(o.nom, o.id) end
			return { ok = true, duree = "instant", resume = ("%s : %d objet(s), page %d/%d : %s"):format(quoi, r.total,
				r.page, r.pages, table.concat(l, ", ")) }
		end,
	},
	chercher_recette = {
		args = { objet = { type = "string", max = 80, requis = true },
			sens = { type = "enum", valeurs = { "recette", "usages" } } },
		ligne = "chercher_recette(objet, sens recette|usages) — sa recette, ou à quoi il sert",
		executer = function(bot, args)
			local s = M.savoir()
			local id, err = s.resoudre(args.objet)
			if not id then return { ok = false, resume = err, duree = "instant" } end
			local r = args.sens == "usages" and s.texte_usages(id) or s.texte_recettes(id, porte(bot))
			return { ok = true, resume = r, duree = "instant" }
		end,
	},
	chercher_savoir = {
		args = { question = { type = "string", max = 200, requis = true } },
		ligne = "chercher_savoir(question) — où trouver un objet, à quoi il sert",
		executer = function(_, args)
			local s = M.savoir()
			local ids = s.chercher(args.question)
			if #ids == 0 then
				return { ok = true, resume = "tu ne connais aucun objet de ce nom ; essaie parcourir_objets",
					duree = "instant" }
			end
			local t = {}
			for _, id in ipairs(ids) do t[#t + 1] = s.fiche(id) end
			return { ok = true, resume = table.concat(t, " | "), duree = "instant" }
		end,
	},
	fabriquer = {
		args = { objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 99 } },
		ligne = "fabriquer(objet, quantite 1–99) — fabriquer avec ce que tu portes",
		executer = function(bot, args)
			local s = M.savoir()
			local id, err = s.resoudre(args.objet)
			if not id then return { ok = false, resume = err, duree = "instant" } end
			local voulu, fait, manque, autre = args.quantite or 1, 0, nil, nil
			for _ = 1, FABRIQUER_MAX do
				if fait >= voulu then break end
				local recette, plan
				for _, r in ipairs(s.recettes(id)) do
					if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == id then
						local p = s.plan(r, porte(bot))
						if #p.manque == 0 then recette, plan = r, p; break end
						manque = manque or p.manque
					elseif r.sortie[1] == id then
						autre = autre or s.type_lisible(r.type)
					end
				end
				if not recette then break end
				local nom, n = fabriquer_une(bot, recette, plan, id)
				if not nom then
					if fait == 0 then return { ok = false, resume = n, duree = "instant" } end
					break
				end
				fait = fait + n
			end
			if fait > 0 then
				local phrase = ("tu as fabriqué %d × %s"):format(fait, s.nom(id))
				amebots.esprit.memoire.ajouter(bot, ("J'ai fabriqué %s (%s)."):format(s.nom(id), id))
				return { ok = true, resume = phrase .. (fait < voulu and " (plus assez d'ingrédients)" or ""),
					duree = "instant" }
			end
			if manque then
				local l = {}
				for _, e in ipairs(manque) do l[#l + 1] = ("%d × %s"):format(e[2], s.ingredient(e[1])) end
				return { ok = false, resume = "il te manque " .. table.concat(l, ", "), duree = "instant" }
			end
			return { ok = false, duree = "instant", resume = autre and
				("%s ne se fabrique pas à l'établi (%s)"):format(s.nom(id), autre) or
				("%s ne se fabrique pas : il se trouve ou se récolte"):format(s.nom(id)) }
		end,
	},
}

-- Catégories de unified_inventory, données au premier usage (sa liste n'existe qu'une fois le serveur démarré).
function M.preparer_defs()
	M.defs.parcourir_objets.args.categorie.valeurs = M.savoir().categories()
end

return M
