-- Pages d'unified_inventory pour l'administratrice seule (page_soir.lua, page_livre.lua). Les autres ne voient ni
-- bouton, ni page : le statut est vérifié au dessin du bouton, à l'ouverture et à chaque clic. unified_inventory reste
-- facultatif : sans lui, rien ne se passe.
local M = {}
local F = core.formspec_escape

function M.admin(nom) return amebots.statut(nom) == "ADMIN" end

-- Texte dans un « hypertext » : ses balises sont neutralisées (le formspec s'échappe ensuite).
function M.texte(s) return (tostring(s or ""):gsub("\\", ""):gsub("<", "\\<")) end

-- Place utile de la page, selon l'interface du joueur (complète ou allégée) : largeur, bas.
function M.place(style)
	return style.is_lite_mode and style.main_button_x - 0.7 or style.formw - 0.8,
		(style.is_lite_mode and style.formh or style.main_button_y) - 0.3
end

-- Une rangée d'onglets : { { cle, texte, couleur }, … } ; choisi : la clé de celui qui est ouvert.
function M.onglets(page, onglets, choisi, x0, y, large)
	local t, pas = {}, large / math.max(1, #onglets)
	for i, o in ipairs(onglets) do
		local ouvert = o.cle == choisi
		t[#t + 1] = ("style[%s_%s;bgcolor=%s;textcolor=%s]button[%g,%g;%g,0.8;%s_%s;%s]"):format(page, o.cle,
			ouvert and o.couleur or "#3A3A3A", ouvert and "#FFFFFF" or o.couleur, x0 + (i - 1) * pas, y, pas - 0.1, page,
			o.cle, F(o.texte))
	end
	return table.concat(t)
end

-- page : { nom, image, infobulle, dessiner(joueur, style) -> formspec, clic(joueur, champs) -> vrai si elle change,
-- apres (facultatif) : la page dont son bouton suit le bouton, installer(ui) (facultatif) }.
function M.installer(page)
	core.register_on_mods_loaded(function()
		local ui = rawget(_G, "unified_inventory")
		if not (ui and ui.register_page and ui.register_button) then return end
		ui.register_page(page.nom, { get_formspec = function(joueur, style)
			local nom = joueur:get_player_name()
			return { formspec = M.admin(nom) and page.dessiner(nom, style) or "", draw_inventory = false,
				draw_item_list = false }
		end })
		local bouton = { type = "image", image = page.image, tooltip = F(page.infobulle) }
		-- unified_inventory grise un bouton refusé au lieu de le cacher : `condition`, appelée juste avant le dessin pour ce
		-- joueur, lui ôte aussi son dessin. Les autres joueurs ne voient rien.
		function bouton.condition(joueur)
			local oui = M.admin(joueur:get_player_name())
			bouton.type = oui and "image" or "cache"
			return oui
		end
		ui.register_button(page.nom, bouton)
		for i, b in ipairs(ui.buttons or {}) do
			if page.apres and b.name == page.apres then
				table.insert(ui.buttons, i + 1, table.remove(ui.buttons))
				break
			end
		end
		core.register_on_player_receive_fields(function(joueur, formulaire, champs)
			local nom = joueur:get_player_name()
			if formulaire ~= "" or ui.current_page[nom] ~= page.nom or not M.admin(nom) then return end
			if page.clic(nom, champs) then ui.set_inventory_formspec(joueur, page.nom) end
		end)
		if page.installer then page.installer(ui) end
	end)
end

return M
