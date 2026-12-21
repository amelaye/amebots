-- Palettes (skill build-design) : un style = des rôles -> nœuds réels, du préféré au repli. Logique pure : la
-- fonction existe(nom) est fournie par l'appelant (registre du moteur, ou liste exportée pour les rendus hors jeu).
-- Un rôle sans nœud valide prend celui du style « rustique » (minetest_game seul), et le remplacement est signalé.
-- Ne figurent ici que des nœuds vérifiés (registre du serveur de dev : minetest_game) ; les nœuds propres au serveur
-- de production (darkage, cottages, bakedclay, morelights…) s'ajouteront en tête des listes après un relevé de son
-- registre.
local M = {}

-- Rôles : soubassement, corps du mur, variation, encadrements et chaînages, poteaux et poutres, toit (bloc, escalier,
-- dalle), sol, vitrage, appui de fenêtre (dalle), marche (escalier), porte, lumières (dedans, dehors), clôture,
-- plantes, chemin.
M.ROLES = { "base", "mur", "mur2", "accent", "poutre", "toit", "toit_escalier", "toit_angle", "toit_dalle", "sol",
	"verre", "appui", "echelle",
	"marche", "porte", "lumiere", "lumiere_ext", "cloture", "plante", "plante2", "chemin", "eau", "haie" }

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
	colombages = { -- enduit clair entre des poutres sombres, toit de tuiles rouges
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
}

-- Style -> { rôle = nœud } et la liste des remplacements { rôle, style d'origine, nœud de repli }. nil, raison si le
-- style est inconnu ou si même le repli manque (registre sans minetest_game). existe(nom) -> le nom réel du nœud
-- (celui d'un alias : sur le serveur, moreblocks fait de stairs:stair_junglewood un alias de
-- moreblocks:stair_junglewood), ou true pour le nom lui-même, ou nil s'il n'existe pas.
function M.resoudre(style, existe)
	local def = M.STYLES[style]
	if not def then return nil, "style inconnu : " .. tostring(style) end
	local palette, remplaces = {}, {}
	for _, role in ipairs(M.ROLES) do
		local function premier(liste)
			for _, n in ipairs(liste or {}) do
				local reel = existe(n)
				if reel then return type(reel) == "string" and reel or n end
			end
		end
		local choisi = premier(def[role])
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
