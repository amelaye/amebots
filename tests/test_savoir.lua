-- Savoir des bots (jalon J6b) : objets comme dans unified_inventory, recherche, résolution des noms, recettes,
-- usages, groupes, plan de fabrication, savoir des blocs (minerais, décors, ce qu'on creuse) ; mods cachés et liste
-- noire jamais montrés ; aucune base extérieure. Logique pure (savoir.lua), puis les outils dans le mock.
local T = ...
local ROOT = T.ROOT or "."
local savoir = dofile(ROOT .. "/savoir.lua")
local normaliser = dofile(ROOT .. "/fiches.lua").normaliser

-- Registre fictif : descriptions en anglais (comme les mods), traductions françaises à part.
local function registre()
	local d = {
		["default:wood"] = { description = "Apple Wood Planks", groups = { wood = 1, choppy = 2 } },
		["default:pine_wood"] = { description = "Pine Wood Planks", groups = { wood = 1, choppy = 3 } },
		["default:stick"] = { description = "Stick", groups = { stick = 1 } },
		["default:pick_wood"] = { description = "Wooden Pickaxe", groups = { pickaxe = 1 } },
		["default:sword_steel"] = { description = "Steel Sword", groups = { sword = 1 } },
		["default:torch"] = { description = "Torch", groups = {} },
		["default:coal_lump"] = { description = "Coal Lump", groups = { coal = 1 } },
		["default:furnace_active"] = { description = "Furnace", groups = { not_in_creative_inventory = 1 } },
		["default:nodesc"] = { description = "", groups = {} },
		["default:lava_source"] = { description = "Lava Source", groups = {} },
		["friandises:bonbon"] = { description = "Candy", groups = {} },
		["bucket:bucket_water"] = { description = "Water Bucket", groups = {} },
	}
	return d
end
local FR = { ["Apple Wood Planks"] = "Planches de pommier", ["Pine Wood Planks"] = "Planches de pin",
	["Stick"] = "Bâton", ["Wooden Pickaxe"] = "Pioche en bois", ["Steel Sword"] = "Épée en acier",
	["Torch"] = "Torche", ["Coal Lump"] = "Morceau de charbon", ["Candy"] = "Bonbon", ["Lava Source"] = "Lave" }
local RECETTES = {
	["default:pick_wood"] = { { method = "normal", type = "normal", width = 3, output = "default:pick_wood",
		items = { "group:wood", "group:wood", "group:wood", "", "default:stick", "", "", "default:stick", "" } } },
	["default:torch"] = { { method = "normal", type = "normal", width = 1, output = "default:torch 4",
		items = { "default:coal_lump", "default:stick" } } },
	["default:stick"] = { { method = "normal", type = "normal", width = 1, output = "default:stick 4",
		items = { "group:wood" } } },
	["default:sword_steel"] = { { method = "normal", type = "normal", width = 1, output = "default:sword_steel",
		items = { "friandises:bonbon", "default:stick" } } }, -- ingrédient d'un mod caché : jamais citée
}

local function source(opts)
	opts = opts or {}
	return {
		items = opts.items or registre(), aliases = { ["default:baton"] = "default:stick" }, ui = opts.ui,
		minerais = opts.minerais, decors = opts.decors,
		recettes = function(n) return RECETTES[n] end,
		traduire = function(s) return FR[s] or s end, brut = function(s) return s end, normaliser = normaliser,
		exclu = function(n) return n == "default:lava_source" or n:match("^friandises:") ~= nil end,
	}
end

-- unified_inventory fictif, aux structures du vrai (api.lua, category.lua).
local function ui_fictif()
	return {
		items_list = { "bucket:bucket_water", "default:coal_lump", "default:lava_source", "default:pick_wood",
			"default:pine_wood", "default:stick", "default:sword_steel", "default:torch", "default:wood",
			"friandises:bonbon" },
		category_list = { { name = "all" }, { name = "uncategorized" }, { name = "plants" }, { name = "tools" },
			{ name = "automation" } },
		registered_category_items = { tools = { ["default:pick_wood"] = true, ["default:sword_steel"] = true },
			plants = { ["default:wood"] = true, ["default:pine_wood"] = true },
			automation = { ["friandises:bonbon"] = true } },
		crafts_for = { recipe = { ["default:torch"] = { { type = "cooking", width = 0, output = { "default:torch" },
			items = { "default:coal_lump" } } } }, usage = {} },
		registered_craft_types = { grinding = { description = "Broyage" } },
	}
end

T.describe("savoir : objets comme dans unified_inventory", function()
	T.it("sans unified_inventory : sa règle sur le registre (description, pas « not_in_creative »), triée", function()
		local s = savoir.nouveau(source())
		T.eq(table.concat(s.objets(), ","), "bucket:bucket_water,default:coal_lump,default:pick_wood,"
			.. "default:pine_wood,default:stick,default:sword_steel,default:torch,default:wood")
		T.eq(table.concat(s.categories(), ","), "tous", "pas de catégories sans unified_inventory")
	end)

	T.it("avec unified_inventory : sa liste, ses catégories en français, celles des mods, « divers »", function()
		local s = savoir.nouveau(source({ ui = ui_fictif() }))
		T.eq(#s.objets(), 8, "lave et mod caché retirés de sa liste")
		T.eq(table.concat(s.categories(), ","), "tous,plantes,outils,automation,divers")
		T.eq(s.parcourir("outils").total, 2)
		T.eq(s.parcourir("automation").total, 0, "un objet d'un mod caché n'apparaît dans aucune catégorie")
		local divers = {}
		for _, o in ipairs(s.parcourir("divers").objets) do divers[#divers + 1] = o.id end
		T.eq(table.concat(divers, ","), "bucket:bucket_water,default:coal_lump,default:stick,default:torch")
		T.ok(s.parcourir("inconnue") == nil, "catégorie inconnue refusée")
	end)

	T.it("mods cachés et liste noire : jamais montrés, jamais trouvés, jamais résolus", function()
		local s = savoir.nouveau(source())
		for _, q in ipairs({ "candy", "bonbon", "lave", "lava", "friandises" }) do
			T.eq(s.parcourir("tous", q).total, 0, q)
		end
		T.ok(s.resoudre("friandises:bonbon") == nil and s.resoudre("Lave") == nil)
	end)

	T.it("recherche : identifiant, description anglaise, traduction ; sans accents ni majuscules", function()
		local s = savoir.nouveau(source())
		T.eq(s.parcourir("tous", "pioche").objets[1].id, "default:pick_wood", "en français")
		T.eq(s.parcourir("tous", "PICKAXE").objets[1].id, "default:pick_wood", "en anglais")
		T.eq(s.parcourir("tous", "epee").objets[1].id, "default:sword_steel", "« epee » trouve « Épée »")
		T.eq(s.parcourir("tous", "sword_st").objets[1].nom, "Épée en acier", "dans l'identifiant ; nom en jeu")
		T.eq(s.parcourir("tous", "planches").total, 2)
	end)

	T.it("pages de 20, bornées : la dernière si on demande trop loin", function()
		local items = registre()
		for i = 1, 45 do items[("test:bloc_%02d"):format(i)] = { description = "Bloc " .. i, groups = {} } end
		local s = savoir.nouveau(source({ items = items }))
		local r = s.parcourir("tous", "bloc", 1)
		T.eq(#r.objets, 20)
		T.eq(r.pages, 3)
		r = s.parcourir("tous", "bloc", 999)
		T.eq(r.page, 3)
		T.eq(#r.objets, 5)
		T.eq(s.parcourir("tous", "bloc", 0).page, 1)
	end)
end)

T.describe("savoir : noms, recettes, usages", function()
	T.it("résoudre : identifiant, alias, nom en jeu exact (français ou anglais), partiel unique ; sinon candidats",
		function()
			local s = savoir.nouveau(source())
			T.eq(s.resoudre("default:torch"), "default:torch")
			T.eq(s.resoudre("default:baton"), "default:stick", "alias suivi")
			T.eq(s.resoudre("bâton"), "default:stick")
			T.eq(s.resoudre("Wooden Pickaxe"), "default:pick_wood")
			T.eq(s.resoudre("charbon"), "default:coal_lump", "partiel unique")
			local id, err = s.resoudre("planches")
			T.ok(id == nil)
			T.contains(err, "Planches de pommier (default:wood)")
			T.contains(err, "Planches de pin (default:pine_wood)")
			T.ok(s.resoudre("default:inexistant") == nil)
		end)

	T.it("recette : ingrédients comptés, groupes expliqués avec des exemples, ce qui manque au bot", function()
		local s = savoir.nouveau(source())
		local t = s.texte_recettes("default:pick_wood", { ["default:pine_wood"] = 5 })
		T.contains(t, "Pioche en bois (default:pick_wood) — fabrication : ")
		T.contains(t, "3 × n'importe quel « wood » (ex. Planches de pin, Planches de pommier)")
		T.contains(t, "il te manque 2 × Bâton")
		t = s.texte_recettes("default:pick_wood", { ["default:pine_wood"] = 3, ["default:stick"] = 2 })
		T.contains(t, "tu as tout")
		T.contains(s.texte_recettes("default:coal_lump", {}), "aucune recette connue")
		T.contains(s.texte_recettes("default:sword_steel", {}), "aucune recette connue",
			"recette qui demande un objet d'un mod caché : jamais citée")
	end)

	T.it("usages : sans unified_inventory, index des recettes du moteur, groupes compris", function()
		local s = savoir.nouveau(source())
		T.contains(s.texte_usages("default:stick"), "Pioche en bois")
		T.contains(s.texte_usages("default:stick"), "Torche")
		T.contains(s.texte_usages("default:pine_wood"), "Bâton", "par le groupe wood")
		T.not_contains(s.texte_usages("default:stick"), "Épée", "recette d'un mod caché absente")
		T.contains(s.texte_usages("default:torch"), "n'entre dans aucune recette")
	end)

	T.it("ordre des recettes : établi avec forme, puis sans forme, puis le reste ; sinon l'ordre reçu", function()
		local src = source()
		src.recettes = function()
			return { { type = "cooking", width = 0, output = "default:torch", items = { "default:coal_lump" } },
				{ method = "normal", type = "normal", width = 0, output = "default:torch", items = { "default:wood" } },
				{ method = "normal", type = "normal", width = 1, output = "default:torch", items = { "default:stick" } } }
		end
		local r = savoir.nouveau(src).recettes("default:torch")
		T.eq(r[1].type .. "," .. r[2].type .. "," .. r[3].type, "normal,shapeless,cooking")
		-- un bloc refait de ses demi-dalles (moreblocks) passe après sa vraie recette, même à l'établi
		src.recettes = function()
			return { { type = "normal", width = 1, output = "default:wood", items = { "moreblocks:slab_wood",
				"moreblocks:slab_wood" } }, { type = "normal", width = 1, output = "default:wood 4",
				items = { "default:stick" } } }
		end
		r = savoir.nouveau(src).recettes("default:wood")
		T.eq(r[1].ingredients[1][1], "default:stick")
	end)

	T.it("avec unified_inventory : ses recettes (types des mods compris), types en français", function()
		local s = savoir.nouveau(source({ ui = ui_fictif() }))
		T.contains(s.texte_recettes("default:torch", {}), "cuisson au four : 1 × Morceau de charbon")
		T.eq(s.type_lisible("grinding"), "Broyage")
		T.eq(s.type_lisible("inconnu"), "inconnu")
	end)

	T.it("savoir des blocs : minerai (profondeurs, roche), bloc creusé qui le donne, décor et son sol", function()
		local items = registre()
		items["default:stone"] = { description = "Stone", drop = "default:cobble", groups = { stone = 1 } }
		items["default:cobble"] = { description = "Cobblestone", groups = { stone = 2 } }
		items["default:stone_with_coal"] = { description = "Coal Ore", drop = "default:coal_lump", groups = {} }
		items["default:dirt_with_grass"] = { description = "Dirt with Grass", groups = {} }
		items["flowers:rose"] = { description = "Red Rose", groups = { flower = 1 } }
		local s = savoir.nouveau(source({ items = items,
			-- indexées par nom ou par identifiant, comme core.registered_ores dans le moteur (pas des listes)
			minerais = { charbon_haut = { ore = "default:stone_with_coal", wherein = "default:stone", y_min = -127,
				y_max = 64 }, [7] = { ore = "default:stone_with_coal", wherein = { "default:stone" }, y_min = -31000,
				y_max = -128 } },
			decors = { rose = { deco_type = "simple", decoration = "flowers:rose",
				place_on = { "default:dirt_with_grass" } } },
		}))
		T.eq(s.origine("default:coal_lump"), "en creusant Coal Ore (minerai naturel entre y = -127 et 64, ou sous "
			.. "y = -128, dans Stone)", "chaque couche, la plus haute d'abord")
		T.eq(s.origine("default:cobble"), "en creusant Stone")
		T.eq(s.origine("flowers:rose"), "pousse dans la nature sur Dirt with Grass")
		T.ok(s.origine("default:torch") == nil, "rien à dire : rien d'inventé")
		T.contains(s.texte_recettes("default:coal_lump", {}), "aucune recette ; en creusant Coal Ore")
		local f = s.fiche("default:coal_lump")
		T.contains(f, "Morceau de charbon (default:coal_lump) : objet du mod default ; en creusant Coal Ore")
		T.contains(f, "sert à faire Torche")
		-- unified_inventory décrit aussi la nature en recettes (« en creusant ») : la fiche ne le répète pas
		local ui = ui_fictif()
		ui.crafts_for.recipe["default:coal_lump"] = { { type = "digging", width = 0, items = { "default:stone_with_coal" },
			output = { "default:coal_lump" } } }
		local s2 = savoir.nouveau(source({ items = items, ui = ui,
			minerais = { { ore = "default:stone_with_coal", wherein = "default:stone", y_min = -31000, y_max = 64 } } }))
		T.not_contains(s2.fiche("default:coal_lump"), "en creusant :")
	end)

	T.it("recherche libre : les mots d'une question désignent des objets ; mots vides ignorés ; mod caché absent",
		function()
			local s = savoir.nouveau(source())
			T.eq(s.chercher("où trouver du charbon ?")[1], "default:coal_lump")
			T.eq(s.chercher("comment faire une pioche en bois")[1], "default:pick_wood")
			T.eq(s.chercher("where is the steel sword")[1], "default:sword_steel", "en anglais")
			T.eq(#s.chercher("où est-ce que ?"), 0, "rien que des mots vides")
			T.eq(#s.chercher("bonbon candy"), 0, "mod caché")
			T.ok(#s.chercher("planches") <= 3)
		end)

	T.it("recherche libre : « où trouver » met devant ce que le monde donne ; sinon ce qui sert le plus", function()
		local items = registre()
		items["moreblocks:iron_glass"] = { description = "Iron Glass", groups = {} }
		items["default:iron_lump"] = { description = "Iron Lump", groups = {} }
		items["default:stone_with_iron"] = { description = "Iron Ore", drop = "default:iron_lump", groups = {} }
		items["default:steel_ingot"] = { description = "Steel Ingot", groups = {} }
		items["default:fern_1"] = { description = "Fern", groups = {} }
		local src = source({ items = items,
			minerais = { { ore = "default:stone_with_iron", wherein = "default:stone", y_min = -255, y_max = -64 } },
			decors = { { decoration = "default:fern_1", place_on = "default:dirt" } } })
		local fr = { ["Iron Glass"] = "Verre de fer", ["Iron Lump"] = "Morceau de fer", ["Iron Ore"] = "Minerai de fer",
			["Steel Ingot"] = "Lingot d'acier", ["Fern"] = "Fougère" }
		local traduire = src.traduire
		src.traduire = function(t) return fr[t] or traduire(t) end
		local recettes = src.recettes
		src.recettes = function(n)
			if n == "default:steel_ingot" then
				return { { type = "cooking", width = 0, output = "default:steel_ingot", items = { "default:iron_lump" } } }
			end
			return recettes(n)
		end
		local s = savoir.nouveau(src)
		local r = s.chercher("où trouver du fer ?")
		T.eq(r[1] .. "," .. r[2] .. "," .. r[3], "default:iron_lump,default:stone_with_iron,moreblocks:iron_glass",
			"le morceau (il sert à l'acier) et le minerai avant le verre de fer ; pas la fougère (« fern »)")
		T.eq(s.chercher("verre de fer")[1], "moreblocks:iron_glass", "sans question de lieu : le nom le plus proche")
	end)

	T.it("plan de fabrication : chaque case servie, le groupe le plus fourni choisi, manques comptés", function()
		local s = savoir.nouveau(source())
		local r = s.recettes("default:pick_wood")[1]
		local p = s.plan(r, { ["default:wood"] = 1, ["default:pine_wood"] = 4, ["default:stick"] = 1 })
		T.eq(p.grille[1], "default:pine_wood")
		T.eq(p.grille[5], "default:stick")
		T.eq(#p.manque, 1)
		T.eq(p.manque[1][1], "default:stick")
		T.eq(p.manque[1][2], 1)
		p = s.plan(r, { ["default:wood"] = 2, ["default:pine_wood"] = 1, ["default:stick"] = 2 })
		T.eq(#p.manque, 0, "deux sortes de planches mélangées : la recette est faite quand même")
	end)
end)

T.describe("savoir : outils dans le mock", function()
	local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
		amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake" }
	local PIOCHE = "AmeBot-Miner1"

	local function outils(extra, minerais)
		T.env({ settings = REGLAGES })
		for n, d in pairs(registre()) do core.registered_items[n] = d end
		for n, d in pairs(extra or {}) do core.registered_items[n] = d end
		for i, m in ipairs(minerais or {}) do core.registered_ores[i] = m end
		return amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs
	end

	T.it("parcourir_objets : une page lisible qui tient dans le budget du résultat ; catégories imposées", function()
		local defs = outils()
		T.eq(table.concat(defs.parcourir_objets.args.categorie.valeurs, ","), "tous")
		local r = defs.parcourir_objets.executer(PIOCHE, { recherche = "wood" })
		T.ok(r.ok and r.duree == "instant")
		T.contains(r.resume, "tous, « wood » : 3 objet(s), page 1/1 : ")
		T.contains(r.resume, "Pine Wood Planks (default:pine_wood)")
		r = defs.parcourir_objets.executer(PIOCHE, {})
		T.ok(#r.resume <= 1100, ("page entière : %d octets"):format(#r.resume))
		T.not_contains(r.resume, "friandises", "mod caché")
		T.not_contains(r.resume, "lava", "liste noire")
	end)

	T.it("chercher_recette : objet inconnu refusé ; usages demandés", function()
		local defs = outils()
		local r = defs.chercher_recette.executer(PIOCHE, { objet = "licorne" })
		T.ok(not r.ok)
		T.contains(r.resume, "je ne connais pas")
		r = defs.chercher_recette.executer(PIOCHE, { objet = "friandises:bonbon" })
		T.ok(not r.ok, "mod caché : inconnu")
		T.ok(defs.chercher_recette.executer(PIOCHE, { objet = "default:stick", sens = "usages" }).ok)
	end)

	T.it("chercher_savoir : sans base extérieure, ce que le serveur sait d'un objet (où, comment, à quoi bon)",
		function()
			local defs = outils({
				["default:stone_with_iron"] = { description = "Iron Ore", drop = "default:iron_lump", groups = {} },
				["default:iron_lump"] = { description = "Iron Lump", groups = {} },
				["default:stone"] = { description = "Stone", groups = {} },
			}, { { ore = "default:stone_with_iron", wherein = "default:stone", y_min = -255, y_max = -64 } })
			local r = defs.chercher_savoir.executer(PIOCHE, { question = "Où trouver du iron lump ?" })
			T.ok(r.ok)
			T.contains(r.resume, "Iron Lump (default:iron_lump)")
			T.contains(r.resume, "en creusant Iron Ore (minerai naturel entre y = -255 et -64, dans Stone)")
			r = defs.chercher_savoir.executer(PIOCHE, { question = "licorne arc-en-ciel" })
			T.contains(r.resume, "aucun objet")
			T.ok(_G.chester == nil and not amebots.cfg.savoir_exclus, "aucune trace de chester")
		end)
end)

T.describe("jeter : vider son sac (J6b)", function()
	local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
		amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake" }
	local ARCHI = "AmeBot-Builder1"

	local function sac()
		T.env({ settings = REGLAGES })
		for n, d in pairs(registre()) do core.registered_items[n] = d end
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs
		local inv = amebots.actions.inventaire.get(ARCHI)
		inv:set_stack("main", 1, ItemStack("default:wood 99"))
		inv:set_stack("main", 2, ItemStack("default:wood 40"))
		inv:set_stack("main", 3, ItemStack("default:stick 5"))
		inv:set_stack("main", 4, ItemStack("default:pine_wood 7"))
		local function compte(nom)
			local n = 0
			for _, p in ipairs(inv:get_list("main")) do if p:get_name() == nom then n = n + p:get_count() end end
			return n
		end
		return defs, compte
	end

	T.it("par identifiant ou nom en jeu, une quantité ou tout ; détruit, jamais posé au sol", function()
		local defs, compte = sac()
		local entites = 0
		for _ in pairs(core.luaentities) do entites = entites + 1 end
		local r = defs.jeter.executer(ARCHI, { objet = "default:wood", quantite = 120 })
		T.ok(r.ok and r.duree == "instant")
		T.eq(compte("default:wood"), 19, "120 jetés sur deux piles")
		r = defs.jeter.executer(ARCHI, { objet = "Stick" })
		T.contains(r.resume, "tu as jeté 5 × Stick")
		T.eq(compte("default:stick"), 0, "sans quantité : tout")
		local apres = 0
		for _ in pairs(core.luaentities) do apres = apres + 1 end
		T.eq(apres, entites, "aucun objet posé dans le monde")
	end)

	T.it("objet absent ou ambigu : refus qui nomme les candidats ; rien n'est jeté", function()
		local defs, compte = sac()
		local r = defs.jeter.executer(ARCHI, { objet = "diamant" })
		T.ok(not r.ok)
		T.contains(r.resume, "pas « diamant » dans ton sac")
		r = defs.jeter.executer(ARCHI, { objet = "wood planks" })
		T.ok(not r.ok)
		T.contains(r.resume, "Apple Wood Planks (default:wood)")
		T.eq(compte("default:wood") + compte("default:pine_wood"), 146)
	end)

	T.it("l'état montre le remplissage du sac (un fait, pas une consigne)", function()
		sac()
		local inv = amebots.actions.inventaire.get(ARCHI)
		local n = #inv:get_list("main")
		for i = 1, n do inv:set_stack("main", i, ItemStack("default:wood 1")) end
		local e = amebots.esprit.etat_texte(ARCHI)
		T.contains(e, ("Sac : %d/%d cases (presque plein)."):format(n, n))
	end)
end)
