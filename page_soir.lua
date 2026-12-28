-- Page « Journaux du soir » d'unified_inventory (docs/SPEC.md §4.7) : pour l'administratrice seule. Les autres ne
-- voient ni bouton, ni page, ni image : le statut est vérifié au dessin du bouton, à l'ouverture, à chaque clic et
-- à l'envoi. unified_inventory reste facultatif : sans lui, ce fichier ne fait rien.
local M = {}
local S = core.get_translator("amebots")
local F = core.formspec_escape
local PAGE = "amebots_soir"

local vues = {} -- [joueur] = { bot, n (nil : la dernière page), images = { [fichier] = "envoi" | "la" } }

local function admin(nom) return amebots.statut(nom) == "ADMIN" end
local function vue(nom)
	vues[nom] = vues[nom] or { bot = amebots.fiches.liste[1] and amebots.fiches.liste[1].nom, images = {} }
	return vues[nom]
end

-- Rang de la page regardée dans la liste ; la dernière par défaut.
local function rang(pages, n)
	for i, p in ipairs(pages) do if p.n == n then return i end end
	return #pages
end

local function fichier(bot, n) return ("amebots_soir_%s_%d.png"):format(bot:gsub("[^%w]", "_"), n) end

local function redessiner(nom)
	local joueur, ui = core.get_player_by_name(nom), rawget(_G, "unified_inventory")
	if joueur and ui.current_page[nom] == PAGE then ui.set_inventory_formspec(joueur, PAGE) end
end

-- L'image n'est envoyée qu'à elle, une fois par connexion, et le serveur l'oublie aussitôt.
local function envoyer(nom, bot, n)
	local v, f = vue(nom), fichier(bot, n)
	if v.images[f] then return v.images[f] == "la" and f or nil end
	local png = amebots.soir.image(bot, n)
	if not png then return nil end
	v.images[f] = "envoi"
	local ok = core.dynamic_add_media({ filename = f, filedata = png, to_player = nom, ephemeral = true }, function()
		if not vues[nom] or not admin(nom) then return end
		vue(nom).images[f] = "la"
		redessiner(nom)
	end)
	if not ok then v.images[f] = nil end
	return nil
end

-- Texte dans un « hypertext » : ses balises sont neutralisées, puis le formspec échappé.
local function texte(s) return (tostring(s or ""):gsub("\\", ""):gsub("<", "\\<")) end
local function liste(titre, l)
	if not l or #l == 0 then return "" end
	local t = { "<style color=#F0C97A><b>" .. texte(titre) .. "</b></style>" }
	for _, x in ipairs(l) do t[#t + 1] = "• " .. texte(x) end
	return table.concat(t, "\n") .. "\n\n"
end

-- Corps de la page, en hypertext. attend : le récit est demandé au modèle, pas encore arrivé.
function M.corps(p, attend)
	local t = {}
	if p.texte then
		if p.titre and p.titre ~= "" then t[#t + 1] = "<big>" .. texte(p.titre) .. "</big>\n" end
		t[#t + 1] = "<i>" .. texte(p.texte) .. "</i>\n\n"
	elseif attend then
		t[#t + 1] = "<i>" .. texte(S("Il écrit encore…")) .. "</i>\n\n"
	end
	if p.humeur then t[#t + 1] = liste(S("Humeur"), { p.humeur }) end
	t[#t + 1] = liste(S("Travaux"), p.travaux) .. liste(S("Souvenirs"), p.souvenirs) .. liste(S("Leçons"), p.lecons)
	if #p.travaux + #p.souvenirs + #p.lecons == 0 then t[#t + 1] = texte(S("Une journée calme : rien de marquant.")) end
	return table.concat(t)
end

-- Le formspec. style : celui d'unified_inventory pour ce joueur (interface complète ou allégée).
function M.dessiner(nom, style)
	local v, x0 = vue(nom), 0.4
	local large = style.is_lite_mode and style.main_button_x - 0.7 or style.formw - 0.8
	local bas = (style.is_lite_mode and style.formh or style.main_button_y) - 0.3
	local t = { ("label[%g,0.5;%s]"):format(x0, F(S("Journaux du soir"))) }
	local bots = amebots.fiches.liste
	local pas = large / math.max(1, #bots)
	for i, f in ipairs(bots) do
		t[#t + 1] = ("style[%s_%d;bgcolor=%s;textcolor=%s]button[%g,0.9;%g,0.8;%s_%d;%s]"):format(PAGE, i,
			f.nom == v.bot and f.couleur or "#3A3A3A", f.nom == v.bot and "#FFFFFF" or f.couleur, x0 + (i - 1) * pas,
			pas - 0.1, PAGE, i, F(f.surnom))
	end
	local pages = v.bot and amebots.soir.lire(v.bot).pages or {}
	local r = rang(pages, v.n)
	local p = pages[r] and amebots.soir.page(v.bot, pages[r].n)
	if not p then
		t[#t + 1] = ("label[%g,2.4;%s]"):format(x0, F(S("Pas encore de page : la première s'écrira cette nuit.")))
		return table.concat(t)
	end
	local li = large * 0.47
	local hi = li * 0.75
	local f = p.image and envoyer(nom, v.bot, p.n)
	if f then t[#t + 1] = ("image[%g,2;%g,%g;%s]"):format(x0, li, hi, f)
	else
		t[#t + 1] = ("box[%g,2;%g,%g;#00000060]label[%g,%g;%s]"):format(x0, li, hi, x0 + 0.3, 2 + hi / 2,
			F(p.image and S("L'image arrive…") or S("Pas d'image.")))
	end
	local y = 2 + hi + 0.2
	if r > 1 then t[#t + 1] = ("button[%g,%g;0.8,0.8;%s_avant;<]"):format(x0, y, PAGE) end
	if r < #pages then t[#t + 1] = ("button[%g,%g;0.8,0.8;%s_apres;>]"):format(x0 + li - 0.8, y, PAGE) end
	t[#t + 1] = ("label[%g,%g;%s]"):format(x0 + 1, y + 0.4, F(os.date("%d/%m/%Y", p.jour or p.t) .. "   "
		.. S("page @1 sur @2", r, #pages)))
	t[#t + 1] = ("hypertext[%g,2;%g,%g;%s_texte;%s]"):format(x0 + li + 0.3, large - li - 0.3, bas - 2, PAGE,
		F(M.corps(p, amebots.soir.ecrit[v.bot] == p.n)))
	return table.concat(t)
end

-- Un clic. Renvoie vrai si la page change.
function M.clic(nom, champs)
	local v = vue(nom)
	for i, f in ipairs(amebots.fiches.liste) do
		if champs[PAGE .. "_" .. i] then
			v.bot, v.n = f.nom, nil
			return true
		end
	end
	local sens = champs[PAGE .. "_avant"] and -1 or champs[PAGE .. "_apres"] and 1
	if not sens or not v.bot then return false end
	local pages = amebots.soir.lire(v.bot).pages
	local p = pages[math.max(1, math.min(#pages, rang(pages, v.n) + sens))]
	v.n = p and p.n
	return p ~= nil
end

local function installer(ui)
	ui.register_page(PAGE, { get_formspec = function(joueur, style)
		local nom = joueur:get_player_name()
		return { formspec = admin(nom) and M.dessiner(nom, style) or "", draw_inventory = false, draw_item_list = false }
	end })
	local bouton = { type = "image", image = "default_book_written.png", tooltip = F(S("Journaux du soir")) }
	-- unified_inventory grise un bouton refusé au lieu de le cacher : `condition`, appelée juste avant le dessin pour ce
	-- joueur, lui ôte aussi son dessin. Les autres joueurs ne voient rien.
	function bouton.condition(joueur)
		local oui = admin(joueur:get_player_name())
		bouton.type = oui and "image" or "cache"
		return oui
	end
	ui.register_button(PAGE, bouton)
	core.register_on_player_receive_fields(function(joueur, formulaire, champs)
		local nom = joueur:get_player_name()
		if formulaire ~= "" or ui.current_page[nom] ~= PAGE or not admin(nom) then return end
		if M.clic(nom, champs) then ui.set_inventory_formspec(joueur, PAGE) end
	end)
	core.register_on_leaveplayer(function(joueur) vues[joueur:get_player_name()] = nil end)
	amebots.soir.change = function(bot) -- une page ouverte se met à jour quand l'image ou le récit arrive
		for nom, v in pairs(vues) do if v.bot == bot then redessiner(nom) end end
	end
end

core.register_on_mods_loaded(function()
	local ui = rawget(_G, "unified_inventory")
	if ui and ui.register_page and ui.register_button then installer(ui) end
end)

return M
