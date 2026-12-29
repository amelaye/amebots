-- « Le livre des AmeBots » (administratrice, 2026-12-29 : « un vrai livre ! » ; docs/SPEC.md §9.7) : dans
-- unified_inventory, à côté du bouton des quêtes, pour elle seule, donc en français seulement. Une couverture, puis des
-- doubles pages : un sommaire, les instructions (livre/*.md, « --- » change de page), et quatre pages par personnage,
-- avec son portrait (livre/portraits.txt) et sa vraie fiche. Aucune clé n'y paraît. Images : tools/make_livre.py.
local commun = amebots.page_admin
local M = {}
local F = core.formspec_escape
-- Texte sûr, et ponctuation française qui ne se coupe pas en fin de ligne.
local function texte(s)
	return (commun.texte(s):gsub("« ", "«\194\160"):gsub(" ([»:;!?])", "\194\160%1"))
end
local PAGE, IMG = "amebots_livre", "amebots_livre_"
local ENCRE, ROUGE, SEPIA = "#3B2616", "#8A2F22", "#7A5A34"

local lu, pas_de = {}, {} -- [joueur] = page ouverte (0 : la couverture) ; pages visibles à la fois

local function fichier(nom)
	local h = io.open(amebots.modpath .. "/livre/" .. nom, "r")
	if not h then return "" end
	local t = h:read("*a")
	h:close()
	return t
end

-- Les textes ---------------------------------------------------------------------------------------------------------
-- { { titre, pages = { markdown… } } … }, dans l'ordre des fichiers.
local function lire_chapitres()
	local noms, t = core.get_dir_list(amebots.modpath .. "/livre", false) or {}, {}
	table.sort(noms)
	for _, nom in ipairs(noms) do
		local titre, corps = (nom:match("%.md$") and fichier(nom) or ""):match("^# ([^\n]+)\n(.*)$")
		if titre then
			local c = { titre = titre, pages = {} }
			for p in (corps .. "\n---\n"):gmatch("(.-)\n%-%-%-\n") do c.pages[#c.pages + 1] = p:trim() end
			t[#t + 1] = c
		end
	end
	return t
end
M.chapitres = lire_chapitres()

M.portraits = {}
for compte, corps in fichier("portraits.txt"):gsub("\n%[", "\n\1["):gmatch("%[(AmeBot%-%w+)%]\n([^\1]*)") do
	M.portraits[compte] = corps:trim()
end

local function style(s, couleur, taille) return ("<style color=%s size=%d>%s</style>"):format(couleur, taille, s) end
local function titre(s, t) return "<center><b>" .. style(texte(s), ROUGE, t * 1.35) .. "</b></center>" end

-- Markdown réduit -> hypertext : « ## titre », « - puce », quatre espaces (à recopier tel quel), **gras**. t : taille.
function M.rendre(md, t)
	local l = {}
	for ligne in (md .. "\n"):gmatch("(.-)\n") do
		local haut, puce, code = ligne:match("^## (.+)$"), ligne:match("^%- (.+)$"), ligne:match("^    (.+)$")
		local s = texte(code or puce or ligne)
		if haut then s = titre(haut, t)
		elseif code then s = "<mono>" .. style(s, SEPIA, t * 0.82) .. "</mono>"
		else s = (puce and "• " or "") .. s:gsub("%*%*(.-)%*%*", "<b>%1</b>") end
		l[#l + 1] = s
	end
	return table.concat(l, "\n")
end

-- Une belle première lettre, puis le texte.
local function lettrine(s, t)
	local a, reste = s:match("^([%z\1-\127\194-\244][\128-\191]*)(.*)$")
	return "<b>" .. style(texte(a or ""), ROUGE, t * 2.4) .. "</b>" .. texte(reste or "")
end

-- Les fiches s'écrivent sans accents là où le mod compare des mots ; ici, elle lit du français.
local MOTS = { amitie = "amitié", rivalite = "rivalité", chamaille = "chamaillerie", genereuse = "généreuse",
	moderee = "modérée", fierte = "fierté", colere = "colère", batisseuse = "bâtisseuse", ingenieur = "ingénieur",
	etudier = "étudier", batiment = "bâtiment", creer = "créer", batir = "bâtir", amenager = "aménager",
	aeroport = "aéroport", decorer = "décorer", demolir = "démolir", eclairer = "éclairer", securiser = "sécuriser",
	recolter = "récolter", betes = "bêtes", element = "élément", telesiege = "télésiège", regler = "régler",
	trace = "tracé", verifier = "vérifier", equiper = "équiper", siege = "siège", sieges = "sièges", cable = "câble",
	reparer = "réparer", demonter = "démonter" }
local function mot(s) return (s:gsub("_", " "):gsub("%a+", MOTS)) end
local function metier(f) return f.metier == "mineur" and f.genre == "féminin" and "mineuse" or mot(f.metier) end

-- Les pages ----------------------------------------------------------------------------------------------------------
-- Une page : fonction(r, t, nom) -> formspec. r : { x, y, w, h } où écrire ; t : taille du texte.
local function bloc(r, t, corps, nom, taille)
	return ("hypertext[%g,%g;%g,%g;%s_%s;%s]"):format(r.x, r.y, r.w, r.h, PAGE, nom or "texte",
		F(("<global margin=0 color=%s size=%d>"):format(ENCRE, taille or t) .. corps))
end
local function image(x, y, w, h, nom) return ("image[%g,%g;%g,%g;%s]"):format(x, y, w, h, F(IMG .. nom .. ".png")) end
local function filet(r, y) return image(r.x + r.w * 0.1, r.y + y, r.w * 0.8, r.w * 0.8 / 15, "filet") end
local function dessous(r, y) return { x = r.x, y = r.y + y, w = r.w, h = r.h - y } end
local function portrait(f) return (f.peau:gsub("^amebots_", ""):gsub("%.png$", "")) end
local function de_texte(md) return function(r, t) return bloc(r, t, M.rendre(md, t)) end end
local function blanche(r) return filet(r, r.h / 2) end

local function garde(r, t) -- la page de titre, avec toute l'équipe
	local bots, s = amebots.fiches.liste, ""
	local l = r.w / #bots
	for i, f in ipairs(bots) do s = s .. image(r.x + (i - 1) * l, r.y + 3.5, l, l * 336 / 208, portrait(f)) end
	return bloc(r, t, "\n<center>" .. style("Le livre des", SEPIA, t * 1.5) .. "\n<b>" .. style("AmeBots", ROUGE, t * 3)
		.. "</b></center>") .. filet(r, 3) .. s .. bloc(dessous(r, 5.4), t, "<center><i>"
		.. texte("Sept ouvriers clandestins, leurs manies,\nleurs secrets, et l'art de s'en faire obéir.") .. "</i>\n\n"
		.. style(texte("Exemplaire unique, réservé à la Reine"), SEPIA, t * 0.9) .. "</center>")
end

local function sommaire(entrees)
	return function(r, t)
		local l = { titre("Sommaire", t), "" }
		for _, e in ipairs(entrees) do
			if e.nom then
				l[#l + 1] = ("<action name=p%d>%s</action>  %s"):format(e.page, style(texte(e.nom), ENCRE, t * 1.25),
					style("page " .. e.page, SEPIA, t * 0.85))
			else
				l[#l + 1] = "\n<center><i>" .. style(texte(e.partie), ROUGE, t) .. "</i></center>"
			end
		end
		return bloc(r, t, table.concat(l, "\n"), "sommaire")
	end
end

local function etat(f)
	if not amebots.presence.entite.objet(f.nom) then return "Pas encore invoqué" end
	return amebots.etat.actif(amebots.e, f.nom) and "Au travail" or "En pause"
end

local function visage(f)
	return function(r, t)
		local h = 4.7
		local w = h * 208 / 336
		return image(r.x + (r.w - w) / 2, r.y + 0.1, w, h, portrait(f)) .. filet(r, h + 0.15) .. bloc(dessous(r, h + 0.6), t,
			"<center><b>" .. style(texte(f.surnom), ROUGE, t * 2.2) .. "</b>\n<i>" .. style(texte(metier(f)), ENCRE, t * 1.2)
			.. "</i>\n" .. style(texte(f.nom .. "  ·  " .. etat(f)), SEPIA, t * 0.85) .. "</center>")
	end
end

local function histoire(f)
	return function(r, t)
		local s = M.portraits[f.nom] or (f.sections.Voix or ""):gsub("\n", " ")
		return bloc(r, t, titre("Son portrait", t) .. "\n" .. lettrine((s:gsub("\n", "\n\n")), t * 1.06), nil, t * 1.06)
	end
end

local function traits(f)
	return function(r, t)
		local s, y = { bloc(r, t, titre("Ses traits", t)) }, 0.95
		local function jauge(nom, part)
			local x, l = r.x + r.w * 0.44, r.w * 0.54
			s[#s + 1] = bloc({ x = r.x, y = r.y + y, w = r.w * 0.44, h = 0.6 }, t, texte(nom), "j")
				.. ("box[%g,%g;%g,0.24;#7A5A3440]box[%g,%g;%g,0.24;%s]"):format(x, r.y + y + 0.06, l, x, r.y + y + 0.06,
				math.max(0.05, l * math.min(1, part)), f.couleur)
			y = y + 0.52
		end
		local emotions = {}
		for e in pairs(f.temperament or {}) do emotions[#emotions + 1] = e end
		table.sort(emotions)
		for _, e in ipairs(emotions) do jauge(mot(e):gsub("^%l", string.upper), f.temperament[e] / 2) end
		jauge("Débrouillardise", f.debrouillardise / 5)
		local l = { titre("Ses liens, au départ", t) }
		for _, x in ipairs(f.liens_declares or {}) do
			l[#l + 1] = ("• <b>%s</b> : %s, %d sur 100"):format(texte(x.qui), mot(x.sentiment), x.n)
		end
		l[#l + 1] = "\n" .. titre("Avec les joueurs", t)
		l[#l + 1] = "Générosité : " .. texte(mot(f.generosite)) .. "."
		s[#s + 1] = filet(r, y + 0.1) .. bloc(dessous(r, y + 0.5), t, table.concat(l, "\n"), "liens")
		return table.concat(s)
	end
end

-- Ce que chaque outil permet, en deux mots : seulement ceux de son métier.
local function talents(f)
	local t = {}
	for _, o in ipairs(f.outils) do if o ~= "communs" then t[#t + 1] = mot(o) end end
	return table.concat(t, ", ")
end

local function esprit(f)
	return function(r, t)
		local services = amebots.esprit.services
		local s = services.premier(f.nom)
		local local_ = amebots.cfg.modeles[f.nom] or f.ollama
		local l = { titre("Son esprit", t), texte((f.genre == "féminin" and "Elle" or "Il") .. " pense avec : ")
			.. "<b>" .. texte(s and (s.modele(f.nom)) or local_) .. "</b>, " .. (s and "chez " .. s.nom or "dans Ollama") .. "." }
		for _, x in ipairs(services.liste) do
			if x ~= s and f[x.cle] then
				l[#l + 1] = texte("• En secours, " .. x.nom .. " : " .. f[x.cle] .. (x.modele(f.nom) and "" or " (éteint)"))
			end
		end
		if s then l[#l + 1] = texte("• En dernier secours, Ollama : " .. local_) end
		l[#l + 1] = "\n" .. titre("Ses talents", t) .. "\n" .. texte(talents(f)) .. "."
		l[#l + 1] = style("Privilèges : " .. texte(table.concat(f.privileges, ", ")), SEPIA, t * 0.85)
		local dits = {}
		for d in (f.sections.Exemples or ""):gmatch("→ « ([^»]-) »") do dits[#dits + 1] = d:trim() end
		if dits[1] then l[#l + 1] = "\n" .. titre("On l'entend dire", t) end
		for i = 1, math.min(2, #dits) do l[#l + 1] = "<i>« " .. texte(dits[i]) .. " »</i>" end
		return bloc(r, t, table.concat(l, "\n"))
	end
end

-- Toutes les pages, et ce qui commence où : { page, … }, { [compte] = page }. Une partie commence toujours à gauche.
function M.pages()
	local t, entrees, ou = { garde, false }, { { partie = "Pour s'en servir" } }, {}
	local function a_gauche() if #t % 2 == 1 then t[#t + 1] = blanche end end
	for _, c in ipairs(M.chapitres) do
		a_gauche()
		entrees[#entrees + 1] = { nom = c.titre, page = #t + 1 }
		for _, p in ipairs(c.pages) do t[#t + 1] = de_texte(p) end
	end
	entrees[#entrees + 1] = { partie = "Les sept" }
	for _, f in ipairs(amebots.fiches.liste) do
		a_gauche()
		ou[f.nom] = #t + 1
		entrees[#entrees + 1] = { nom = f.surnom .. ", " .. metier(f), page = #t + 1 }
		for _, p in ipairs({ visage(f), histoire(f), traits(f), esprit(f) }) do t[#t + 1] = p end
	end
	t[2] = sommaire(entrees)
	return t, ou
end

-- Le livre à l'écran -------------------------------------------------------------------------------------------------
-- Les places sont celles de l'image (tools/make_livre.py) : e unités par pixel.
local function gabarit(s)
	if s.is_lite_mode then
		local e = (s.formh - 0.6) / 400
		return { x = 0.3, y = 0.3, e = e, w = 330 * e, h = 400 * e, fond = "page", gauches = { 38 }, large = 254 }
	end
	local e = math.min((s.main_button_y - 0.7) / 400, (s.formw - 2.2) / 640)
	return { x = 0.35, y = 0.4, e = e, w = 640 * e, h = 400 * e, fond = "ouvert", gauches = { 40, 346 }, large = 254 }
end

-- Taille du texte pour que la page se lise pareil sur un petit et un grand écran.
local function taille(nom, s)
	local i = core.get_player_window_information and core.get_player_window_information(nom)
	if not i or not i.size or (i.real_gui_scaling or 0) <= 0 then return 16 end
	local unite = math.min(i.size.y * 0.95 / s.formh, i.size.x * 0.95 / s.formw,
		i.max_formspec_size and i.max_formspec_size.y > 0 and i.size.y / i.max_formspec_size.y or math.huge)
	return math.max(9, math.min(48, math.floor(unite * 0.26 / i.real_gui_scaling + 0.5)))
end

local function bouton(x, y, w, h, nom, img, dit, bulle)
	return ("image_button[%g,%g;%g,%g;%s;%s_%s;%s;true;false]"):format(x, y, w, h, F(IMG .. img), PAGE, nom, F(dit or ""))
		.. (bulle and ("tooltip[%s_%s;%s]"):format(PAGE, nom, F(bulle)) or "")
end

local function couverture(g, t)
	local h = g.h
	local w = h * 0.75
	local x = g.x + (g.w - w) / 2
	return bouton(x, g.y, w, h, "ouvrir", "couverture.png", nil, "Ouvrir le livre")
		.. bloc({ x = x + w * 0.2, y = g.y + h * 0.17, w = w * 0.68, h = h * 0.28 }, t, "<center>"
		.. style("Le livre des", "#E9CF8E", t * 1.6) .. "\n<b>" .. style("AmeBots", "#F4D686", t * 3.1) .. "</b></center>")
end

function M.dessiner(nom, s)
	local g, t, n = gabarit(s), taille(nom, s), lu[nom] or 0
	if n == 0 then return couverture(g, t) end
	local pages, ou = M.pages()
	local pas, e = #g.gauches, g.e
	n = math.max(1, math.min(#pages, n))
	n = n - (n - 1) % pas
	lu[nom] = n
	local l = { image(g.x, g.y, g.w, g.h, g.fond) }
	-- les signets dépassent du livre ; celui de la page ouverte, un peu plus
	local signets = { { cle = "s0", dit = "Sommaire", couleur = "#A3672F", page = 1, fin = 2 } }
	for i, f in ipairs(amebots.fiches.liste) do
		signets[i + 1] = { cle = "s" .. i, dit = f.surnom, couleur = f.couleur, page = ou[f.nom], fin = ou[f.nom] + 3 }
	end
	for i, b in ipairs(signets) do
		local ici = n >= b.page and n <= b.fin
		l[#l + 1] = ("style[%s_%s;textcolor=#FFFFFF;font=bold]"):format(PAGE, b.cle)
			.. bouton(g.x + g.w - (ici and 0.12 or 0.3), g.y + 0.75 + (i - 1) * 1.02, 1.75, 0.73, b.cle,
				"signet.png^[multiply:" .. b.couleur, b.dit)
	end
	for k, gauche in ipairs(g.gauches) do
		local p = pages[n + k - 1]
		local r = { x = g.x + gauche * e, y = g.y + 36 * e, w = g.large * e, h = 306 * e }
		if p then
			l[#l + 1] = p(r, t, nom)
			l[#l + 1] = bloc({ x = r.x + r.w * 0.35, y = g.y + 349 * e, w = r.w * 0.3, h = 0.55 }, t, "<center>"
				.. style(tostring(n + k - 1), SEPIA, t * 0.9) .. "</center>", "numero" .. k)
		end
	end
	local y = g.y + 347 * e
	l[#l + 1] = bouton(g.x + g.gauches[1] * e, y, 1.2, 0.67, "avant", "avant.png", nil,
		n == 1 and "Fermer" or "Page d'avant")
	if n + pas <= #pages then
		l[#l + 1] = bouton(g.x + (g.gauches[pas] + g.large) * e - 1.2, y, 1.2, 0.67, "apres", "apres.png", nil,
			"Page suivante")
	end
	pas_de[nom] = pas
	return table.concat(l)
end

-- Un clic. Renvoie vrai si la page change.
function M.clic(nom, champs)
	local n, pas = lu[nom] or 0, pas_de[nom] or 2
	local lien = (champs[PAGE .. "_sommaire"] or ""):match("^action:p(%d+)$")
	if champs[PAGE .. "_ouvrir"] or champs[PAGE .. "_s0"] then n = 1
	elseif lien then n = tonumber(lien)
	elseif champs[PAGE .. "_avant"] then n = n <= pas and 0 or n - pas
	elseif champs[PAGE .. "_apres"] then n = n + pas
	else
		local _, ou = M.pages()
		local vers
		for i, f in ipairs(amebots.fiches.liste) do if champs[PAGE .. "_s" .. i] then vers = ou[f.nom] end end
		if not vers then return false end
		n = vers
	end
	lu[nom] = n
	return true
end

commun.installer({ nom = PAGE, image = IMG .. "bouton.png", infobulle = "Le livre des AmeBots", dessiner = M.dessiner,
	clic = M.clic, apres = "minerland_quests" })
core.register_on_leaveplayer(function(joueur)
	local nom = joueur:get_player_name()
	lu[nom], pas_de[nom] = nil, nil
end)

return M
