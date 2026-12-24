-- Palettes (skill build-design) : un style = des rôles -> nœuds réels, du préféré au repli. Logique pure : la
-- fonction existe(nom) est fournie par l'appelant (registre du moteur, ou liste exportée pour les rendus hors jeu).
-- Un rôle sans nœud valide prend celui du style « rustique » (minetest_game seul), et le remplacement est signalé.
-- Ne figurent ici que des nœuds vérifiés dans un vrai registre (tools/registre.sh : minetest_game et les mods de décor
-- du serveur) ; chaque liste finit par un nœud de minetest_game, pour un serveur qui n'aurait pas ces mods.
-- Les formes (pentes, dalles, escaliers) ne se listent pas : elles sont taillées dans le matériau (plans/coupes.lua).
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local M = {}

-- Rôles : soubassement, corps du mur, variation, encadrements et chaînages, poteaux et poutres, toit (bloc, escalier,
-- dalle), sol, vitrage, appui de fenêtre (dalle), marche (escalier), porte, lumières (dedans, dehors), clôture,
-- plantes, chemin.
M.ROLES = { "base", "mur", "mur2", "accent", "poutre", "toit", "toit_escalier", "toit_angle", "toit_dalle", "sol",
	"verre", "appui", "echelle",
	"marche", "porte", "lumiere", "lumiere_ext", "cloture", "plante", "plante2", "chemin", "eau", "haie",
	"rive", "pignon", "volet", "souche", "metal", "cuivre", "cuve", "signal", "neon", "garde_corps", "balustrade",
	"caisse", "carrelage" }

-- Rôles secondaires d'une ambiance : ce qu'ils valent quand son style n'en dit rien. « rôle@forme » : une coupe du
-- matériau de ce rôle.
M.DERIVES = { toit_escalier = "toit@pente", toit_angle = "toit@angle", toit_dalle = "toit@dalle",
	appui = "accent@dalle", marche = "base@escalier", rive = "accent", pignon = "mur2", volet = "mur2", souche = "accent",
	cuve = "poutre" }
-- et ceux qui sont les mêmes partout
M.COMMUNS = {
	metal = { "technic:stainless_steel_block", "default:steelblock" }, cuivre = { "default:copperblock" },
	signal = { "scifi_nodes:stripes", "wool:yellow" }, neon = { "scifi_nodes:lighttop", "default:meselamp" },
	balustrade = { "xpanes:bar_flat", "default:fence_wood" }, garde_corps = { "factory_bridges:a02",
		"default:fence_wood" }, caisse = { "scifi_nodes:crate", "default:pine_wood" },
	lumiere = { "default:meselamp" }, lumiere_ext = { "default:mese_post_light", "default:torch" },
	carrelage = { "ma_pops_furniture:tile_kitchen", "darkage:marble_tile", "default:silver_sandstone_block" },
	eau = { "default:water_source" }, echelle = { "default:ladder_steel", "default:ladder_wood" },
	porte = { "doors:door_wood" }, cloture = { "default:fence_wood" }, chemin = { "default:gravel" },
	plante = { "flowers:rose" }, plante2 = { "flowers:dandelion_white" }, haie = { "default:bush_leaves",
		"default:leaves" },
}

M.STYLES = {
	rustique = { -- bois clair, poteaux de rondins, toit de chaume
		base = { "default:cobble" }, mur = { "default:wood" }, mur2 = { "default:pine_wood" },
		accent = { "default:pine_tree" }, poutre = { "default:tree" },
		toit = { "farming:straw" }, toit_escalier = { "moreblocks:slope_straw", "stairs:stair_straw" },
		toit_angle = { "moreblocks:slope_straw_outer", "stairs:stair_outer_straw" }, toit_dalle = { "stairs:slab_straw" },
		sol = { "default:pine_wood" }, verre = { "xpanes:pane_flat", "default:glass" }, appui = { "stairs:slab_wood" },
		marche = { "stairs:stair_cobble" }, porte = { "doors:door_wood" },
		lumiere = { "default:meselamp" }, lumiere_ext = { "default:mese_post_light", "default:torch" },
		cloture = { "default:fence_wood" }, plante = { "flowers:rose", "flowers:tulip" },
		plante2 = { "flowers:tulip", "flowers:rose" }, chemin = { "default:gravel" },
		eau = { "default:water_source" }, haie = { "default:bush_leaves", "default:leaves" },
		echelle = { "default:ladder_wood" },
	},
	medieval = { -- pierre de taille grise, bois sombre, toit de planches sombres
		base = { "default:mossycobble", "default:cobble" }, mur = { "default:stonebrick" },
		mur2 = { "default:cobble" }, accent = { "default:stone_block" }, poutre = { "default:jungletree" },
		toit = { "default:junglewood" }, toit_escalier = { "moreblocks:slope_junglewood", "stairs:stair_junglewood" },
		toit_angle = { "moreblocks:slope_junglewood_outer", "stairs:stair_outer_junglewood" },
		toit_dalle = { "stairs:slab_junglewood" }, sol = { "default:wood" },
		verre = { "xpanes:bar_flat", "xpanes:pane_flat" }, appui = { "stairs:slab_stone_block" },
		marche = { "stairs:stair_mossycobble", "stairs:stair_cobble" }, porte = { "doors:door_wood" },
		lumiere = { "default:meselamp" }, lumiere_ext = { "default:mese_post_light", "default:torch" },
		cloture = { "walls:cobble", "default:fence_junglewood" }, plante = { "flowers:dandelion_yellow" },
		plante2 = { "flowers:viola", "flowers:dandelion_white" },
		chemin = { "default:cobble" }, eau = { "default:water_source" }, echelle = { "default:ladder_steel",
			"default:ladder_wood" },
		haie = { "default:pine_bush_needles", "default:bush_leaves" },
	},
	-- enduit clair entre des poutres sombres, toit de tuiles rouges
	colombages = { volet = { "bakedclay:dark_green", "default:pine_wood" },
		base = { "default:cobble" }, mur = { "default:silver_sandstone" }, mur2 = { "default:sandstone" },
		accent = { "default:junglewood" }, poutre = { "default:junglewood" },
		toit = { "default:brick" }, toit_escalier = { "moreblocks:slope_brick", "stairs:stair_brick" },
		toit_angle = { "moreblocks:slope_brick_outer", "stairs:stair_outer_brick" }, toit_dalle = { "stairs:slab_brick" },
		sol = { "default:acacia_wood" }, verre = { "xpanes:pane_flat", "default:glass" },
		appui = { "stairs:slab_junglewood" }, marche = { "stairs:stair_cobble" }, porte = { "doors:door_wood" },
		lumiere = { "default:meselamp" }, lumiere_ext = { "default:mese_post_light", "default:torch" },
		cloture = { "default:fence_aspen_wood", "default:fence_junglewood" }, plante = { "flowers:geranium", "flowers:rose" },
		plante2 = { "flowers:rose", "flowers:geranium" },
		chemin = { "default:stone_block", "default:gravel" }, eau = { "default:water_source" },
		echelle = { "default:ladder_wood" },
		haie = { "default:blueberry_bush_leaves", "default:bush_leaves" },
	},
	manoir = { -- pierre claire à chaînes sombres, ardoise, boiseries
		base = { "darkage:basalt_brick", "default:stonebrick" }, mur = { "darkage:stone_brick", "default:sandstonebrick" },
		mur2 = { "darkage:tuff_bricks", "default:sandstone_block" }, accent = { "darkage:slate_brick",
			"default:stone_block" },
		poutre = { "building_blocks:hardwood", "default:junglewood" }, toit = { "darkage:slate_tile", "default:stonebrick" },
		sol = { "moretrees:oak_planks", "default:wood" }, verre = { "xpanes:pane_flat", "default:glass" },
		volet = { "bakedclay:cyan", "default:junglewood" }, chemin = { "darkage:gneiss", "default:gravel" },
		cloture = { "walls:cobble", "default:fence_wood" }, haie = { "default:bush_leaves" },
	},
	steampunk = { -- brique, cuivre vert-de-gris, laiton, fonte, bois sombre
		base = { "darkage:basalt_brick", "default:obsidianbrick" }, mur = { "darkage:ors_brick", "default:brick" },
		mur2 = { "darkage:old_tuff_bricks", "default:stonebrick" }, accent = { "building_blocks:hardwood",
			"default:junglewood" }, poutre = { "moretrees:sequoia_planks", "default:acacia_wood" },
		toit = { "moreblocks:copperpatina", "default:copperblock" }, sol = { "moretrees:spruce_planks",
			"default:junglewood" },
		verre = { "xpanes:pane_flat", "default:glass" }, rive = { "basic_materials:brass_block", "default:bronzeblock" },
		metal = { "basic_materials:brass_block", "default:bronzeblock" }, cuivre = { "default:copperblock" },
		souche = { "darkage:basalt_brick", "default:stonebrick" }, cuve = { "default:bronzeblock" },
		volet = { "default:copperblock" }, lumiere = { "darkage:lamp", "default:meselamp" },
		porte = { "doors:door_steel" }, chemin = { "gloopblocks:pavement", "default:cobble" },
		cloture = { "default:fence_junglewood" },
	},
	industriel = { -- manufacture de brique, bandeaux de béton, acier
		base = { "darkage:basalt_brick", "default:stonebrick" }, mur = { "default:brick" },
		mur2 = { "moreblocks:grey_bricks", "default:stonebrick" }, accent = { "basic_materials:concrete_block",
			"default:silver_sandstone_block" }, poutre = { "building_blocks:Tar", "default:steelblock" },
		toit = { "darkage:slate_tile", "default:stonebrick" }, sol = { "streets:sidewalk", "default:stone_block" },
		verre = { "xpanes:pane_flat", "default:glass" }, rive = { "darkage:slate_brick", "default:stone_block" },
		metal = { "bakedclay:dark_green", "default:steelblock" }, souche = { "default:brick" },
		cuve = { "technic:stainless_steel_block", "default:tinblock" }, porte = { "doors:door_steel" },
		chemin = { "streets:asphalt", "default:cobble" }, cloture = { "default:fence_wood" },
	},
	haussmann = { -- pierre de taille blonde, zinc, fer forgé
		base = { "darkage:gneiss", "default:stone_block" }, mur = { "default:sandstone_block" },
		mur2 = { "default:sandstonebrick" }, accent = { "default:sandstone" }, poutre = { "building_blocks:hardwood",
			"default:junglewood" }, toit = { "bakedclay:dark_grey", "default:stone_block" },
		sol = { "moretrees:oak_planks", "default:wood" }, verre = { "xpanes:pane_flat", "default:glass" },
		rive = { "bakedclay:grey", "default:tinblock" }, volet = { "bakedclay:white", "default:aspen_wood" },
		souche = { "default:brick" }, chemin = { "streets:sidewalk", "default:stone_block" },
	},
	verriere = { -- halle de fer et de verre
		base = { "darkage:stone_brick", "default:stonebrick" }, mur = { "darkage:marble_tile", "default:sandstone_block" },
		mur2 = { "darkage:marble", "default:sandstone" }, accent = { "bakedclay:dark_green", "default:steelblock" },
			poutre = { "bakedclay:dark_green", "default:steelblock" },
		toit = { "moreblocks:copperpatina", "default:tinblock" }, sol = { "darkage:marble", "default:stone_block" },
		verre = { "moreblocks:iron_glass", "default:glass" }, metal = { "bakedclay:dark_green", "default:steelblock" },
		rive = { "bakedclay:dark_green", "default:steelblock" }, porte = { "doors:door_glass" },
		chemin = { "darkage:gneiss", "default:gravel" },
	},
	nucleaire = { -- béton clair, bandes de signalisation, acier inox
		base = { "darkage:basalt_brick", "default:stonebrick" }, mur = { "basic_materials:concrete_block",
			"default:silver_sandstone" }, mur2 = { "techage:cement_block", "default:silver_sandstone_block" },
		accent = { "bakedclay:grey", "default:tinblock" }, poutre = { "technic:stainless_steel_block", "default:steelblock" },
		toit = { "bakedclay:dark_grey", "default:stone_block" }, sol = { "streets:sidewalk", "default:stone_block" },
		verre = { "moreblocks:clean_glass", "default:glass" }, rive = { "bakedclay:dark_grey", "default:stone_block" },
		metal = { "technic:stainless_steel_block", "default:steelblock" }, porte = { "doors:door_steel" },
		signal = { "scifi_nodes:stripes", "wool:yellow" }, chemin = { "streets:asphalt", "default:cobble" },
		volet = { "bakedclay:grey" },
	},
	futuriste = { -- panneaux blancs, joints sombres, lignes de lumière
		base = { "scifi_nodes:grey", "default:stone_block" }, mur = { "scifi_nodes:whiteoct",
			"default:silver_sandstone_block" },
		mur2 = { "scifi_nodes:whitetile", "default:silver_sandstone" }, accent = { "scifi_nodes:bluemetal",
			"default:steelblock" }, poutre = { "scifi_nodes:black_detail", "default:obsidian_block" },
		toit = { "scifi_nodes:bluetile", "default:tinblock" }, sol = { "scifi_nodes:greytile", "default:stone_block" },
		verre = { "moreblocks:clean_glass", "default:glass" }, metal = { "scifi_nodes:grey", "default:steelblock" },
		neon = { "scifi_nodes:bluwllight", "default:meselamp" }, lumiere = { "scifi_nodes:light", "default:meselamp" },
		porte = { "doors:door_glass" }, chemin = { "streets:sidewalk", "default:stone_block" },
	},
	art_deco = { -- marbre clair, laiton, verticales sombres
		base = { "darkage:slate_brick", "default:obsidianbrick" }, mur = { "building_blocks:Marble",
			"default:silver_sandstone_block" }, mur2 = { "darkage:serpentine", "default:silver_sandstone" },
		accent = { "darkage:marble_tile", "default:silver_sandstone" }, poutre = { "darkage:basalt",
			"default:obsidian_block" },
		rive = { "basic_materials:brass_block", "default:goldblock" }, volet = { "darkage:basalt", "default:obsidian_block" },
		toit = { "darkage:slate_tile", "default:obsidianbrick" }, sol = { "darkage:marble_tile", "default:stone_block" },
		verre = { "xpanes:pane_flat", "default:glass" }, metal = { "basic_materials:brass_block", "default:goldblock" },
		porte = { "doors:door_glass" }, chemin = { "darkage:marble", "default:stone_block" },
	},
	japonais = { -- murs blancs, bois sombre, tuiles d'ardoise
		base = { "darkage:slate_rubble", "default:cobble" }, mur = { "bakedclay:white", "default:silver_sandstone" },
		mur2 = { "bakedclay:natural", "default:aspen_wood" }, accent = { "building_blocks:hardwood", "default:junglewood" },
		poutre = { "building_blocks:hardwood", "default:junglewood" }, toit = { "darkage:slate_tile", "default:stonebrick" },
		sol = { "default:pine_wood" }, verre = { "xpanes:wood_frame_flat", "xpanes:pane_flat", "default:glass" },
		rive = { "bakedclay:red", "default:acacia_wood" }, chemin = { "default:gravel" },
		cloture = { "default:fence_junglewood" }, haie = { "default:pine_bush_needles", "default:bush_leaves" },
	},
	roman = { -- travertin, colonnes de marbre, tuiles de terre cuite
		base = { "darkage:tuff_bricks", "default:sandstonebrick" }, mur = { "building_blocks:Marble",
			"default:silver_sandstone" }, mur2 = { "darkage:tuff", "default:sandstone_block" },
		accent = { "darkage:marble", "default:silver_sandstone_block" }, poutre = { "darkage:marble",
			"default:silver_sandstone_block" }, toit = { "darkage:rhyolitic_tuff_bricks", "default:brick" },
		sol = { "darkage:marble_tile", "default:sandstone_block" }, verre = { "xpanes:pane_flat", "default:glass" },
		volet = { "bakedclay:red", "default:acacia_wood" }, chemin = { "darkage:gneiss", "default:gravel" },
	},
	moderne = { -- blanc, bois, verre, béton
		base = { "basic_materials:cement_block", "default:stone_block" }, mur = { "techage:cement_block",
			"default:silver_sandstone" }, mur2 = { "moretrees:cedar_planks", "default:pine_wood" },
		accent = { "bakedclay:dark_grey", "default:stone_block" }, poutre = { "moretrees:cedar_planks", "default:pine_wood" },
		toit = { "bakedclay:dark_grey", "default:stone_block" }, sol = { "moretrees:birch_planks", "default:pine_wood" },
		verre = { "moreblocks:clean_glass", "default:glass" }, porte = { "doors:door_glass" },
		chemin = { "streets:sidewalk", "default:stone_block" },
	},
	desert = { -- terre crue, grès, bois clair
		base = { "default:desert_sandstone_brick" }, mur = { "building_blocks:Adobe", "default:desert_sandstone" },
		mur2 = { "bakedclay:natural", "default:sandstone" }, accent = { "darkage:ors_brick", "default:desert_stonebrick" },
		poutre = { "moretrees:date_palm_planks", "default:acacia_wood" }, toit = { "darkage:rhyolitic_tuff",
			"default:desert_sandstone_block" }, sol = { "default:sandstone_block" },
		verre = { "xpanes:wood_frame_flat", "xpanes:pane_flat", "default:glass" }, volet = { "bakedclay:cyan",
			"default:acacia_wood" }, chemin = { "default:desert_sandstone_block" }, plante = { "default:dry_shrub" },
	},
	nordique = { -- rondins et planches rouges, pierre, ardoise
		base = { "darkage:gneiss_rubble", "default:cobble" }, mur = { "moretrees:sequoia_planks", "default:acacia_wood" },
		mur2 = { "moretrees:spruce_planks", "default:pine_wood" }, accent = { "techage:cement_block", "default:aspen_wood" },
		poutre = { "moretrees:spruce_planks", "default:pine_tree" }, toit = { "darkage:slate_tile", "default:stonebrick" },
		sol = { "default:pine_wood" }, verre = { "xpanes:pane_flat", "default:glass" }, rive = { "techage:cement_block",
			"default:aspen_wood" }, haie = { "default:pine_bush_needles", "default:bush_leaves" },
	},
}

-- Style -> { rôle = nœud } et la liste des remplacements { rôle, style d'origine, nœud de repli }. nil, raison si le
-- style est inconnu ou si même le repli manque (registre sans minetest_game). existe(nom) -> le nom réel du nœud
-- (celui d'un alias : sur le serveur, moreblocks fait de stairs:stair_junglewood un alias de
-- moreblocks:stair_junglewood), ou true pour le nom lui-même, ou nil s'il n'existe pas. scie(nom) (facultatif) :
-- plans/coupes.lua, M.noeud. La palette rendue taille ses matériaux : p["toit@noue"].
function M.resoudre(style, existe, scie)
	local def = M.STYLES[style]
	if not def then return nil, "style inconnu : " .. tostring(style) end
	local palette, remplaces = {}, {}
	coupes.palette(palette, existe, scie)
	local function premier(liste)
		for _, n in ipairs(liste or {}) do
			local reel = existe(n)
			if reel then return type(reel) == "string" and reel or n end
		end
	end
	for _, role in ipairs(M.ROLES) do
		local choisi = premier(def[role])
		if not choisi and not def[role] then choisi = premier(M.COMMUNS[role]) end
		if not choisi and not def[role] and M.DERIVES[role] then -- d'abord les matériaux dont il découle
			local de = coupes.role(M.DERIVES[role])
			palette[de] = rawget(palette, de) or premier(def[de]) or premier(M.STYLES.rustique[de])
			choisi = palette[M.DERIVES[role]] or nil
		end
		if not choisi then
			choisi = premier(M.STYLES.rustique[role])
			if not choisi then return nil, ("rôle %s sans nœud dans le registre (style %s)"):format(role, style) end
			remplaces[#remplaces + 1] = { role = role, style = style, noeud = choisi }
		end
		palette[role] = choisi
	end
	return palette, remplaces
end

-- Noms des styles, triés (déterminisme).
function M.noms()
	local t = {}
	for nom in pairs(M.STYLES) do t[#t + 1] = nom end
	table.sort(t)
	return t
end

return M
