-- Routes d'Archi et rues de la ville, avec le mod streets (docs/OUTILS.md §5.8 ; demandes de l'administratrice du
-- 2026-12-24) : logique pure. Asphalte, marquages, trottoirs et lampadaires de streets. Une route est droite ; x : en
-- travers (à droite de qui avance), s : le long, de 1 à n. Des véhicules y roulent : jamais de pente ; le niveau change
-- d'un bloc à la fois, par des dalles de plus en plus épaisses, sans marche de plus d'un quart de bloc. Un carrefour
-- naît quand une route en croise une autre : chaussée nue, passages piétons, un poteau par angle, et sous la chaussée
-- des boîtiers digilines qui relient les poteaux (streets : un boîtier parle au poteau deux cases plus haut) : Inge
-- n'a plus qu'à poser les feux.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local M = {}
local abs, max, min, floor = math.abs, math.max, math.min, math.floor

-- demi : demi-largeur de la chaussée ; trottoir : blocs de chaque côté ; axe : marquage du milieu.
M.TYPES = {
	rue = { demi = 2, trottoir = 2, axe = "axe" },
	avenue = { demi = 4, trottoir = 2, axe = "axe_double", files = true },
	chemin = { demi = 1, trottoir = 0 },
}
M.LONGUEUR_MAX = 96
M.PAS_LAMPE = 14
M.ECART_MAX = 6 -- blocs de déblai ou de remblai
M.PAS = 4       -- pas entre deux changements de niveau, au moins : de quoi loger trois dalles
M.LIBRE = 3     -- autour d'un carrefour, jusqu'au passage piéton : jamais de rampe
local HAUT_LIBRE = 6
local HAUT_LAMPE = 5 -- la crosse, au-dessus de la chaussée : quatre blocs dessous pour un véhicule

-- Monter d'un bloc en k cases, épaisseurs en seizièmes : ce que moreblocks sait tailler (1, 2, 4, 8, 12, 14, 15),
-- jamais plus de 4 d'une case à l'autre dès qu'il y en a trois ; plus il y a de place, plus c'est doux.
M.RAMPES = { { 8 }, { 4, 12 }, { 4, 8, 12 }, { 2, 4, 8, 12 }, { 2, 4, 8, 12, 14 }, { 1, 2, 4, 8, 12, 14 },
	{ 1, 2, 4, 8, 12, 14, 15 } }
M.DALLES = { [1] = "seizieme", [2] = "lame", [4] = "quart", [8] = "dalle", [12] = "trois_quarts", [14] = "quatorze",
	[15] = "quinze" }
-- Le trottoir reste un quart de bloc plus haut que la chaussée, à ce que la scie permet près ; 16 : le bloc entier.
local BORDURE = { [1] = 4, [2] = 4, [4] = 8, [8] = 12, [12] = 16, [14] = 16, [15] = 16 }

M.PALETTE = {
	chaussee = { "streets:asphalt" }, axe = { "streets:mark_dashed_white_center_line_on_asphalt" },
	axe_double = { "streets:mark_double_solid_white_center_line_on_asphalt" },
	rive = { "streets:mark_solid_white_side_line_on_asphalt" }, bande = { "streets:mark_solid_white_stripe_on_asphalt" },
	axe_plein = { "streets:mark_solid_white_center_line_wide_on_asphalt" },
		axe_jaune = { "streets:mark_solid_yellow_center_line_on_asphalt" },
	trottoir = { "streets:sidewalk" }, remblai = { "default:cobble" }, poteau = { "streets:bigpole" },
	gaine = { "streets:digiline_distributor" }, balise = { "default:meselamp" },
	-- lampadaire à crosse : poteau, coude, bras, lampe couchée ; lanterne : une lampe debout sur son poteau. streets les
	-- allume et les éteint seul, à l'heure du jeu.
	coude = { "streets:bigpole_edge" }, bras = { "streets:bigpole" }, lampe = { "streets:light_horizontal_off" },
	lanterne = { "streets:light_vertical_off" },
	plaque = { "streets:asphalt_manhole" }, parking = { "streets:mark_white_parking_on_asphalt" },
}

-- Niveaux de la route : sol[s] = hauteur du terrain ; fixes = { [s] = niveau } imposés (carrefours, bouts). Renvoie la
-- liste, ou nil, raison.
function M.niveaux(sol, fixes)
	local n, lisse = #sol, {}
	for s = 1, n do -- médiane sur sept : ni souche ni trou ne font une bosse
		local v = {}
		for k = max(1, s - 3), min(n, s + 3) do v[#v + 1] = sol[k] end
		table.sort(v)
		lisse[s] = v[floor((#v + 1) / 2)]
	end
	local ancres = {}
	for s in pairs(fixes or {}) do ancres[#ancres + 1] = s end
	table.sort(ancres)
	local L = {}
	local depart = ancres[1] or 1
	L[depart] = fixes and fixes[depart] or lisse[depart]
	local function parcourir(de, a, pas)
		local depuis = ancres[1] and M.PAS or 0 -- un bout de route commence à plat : la rampe a besoin de place
		for s = de + pas, a, pas do
			local avant, vise = L[s - pas], lisse[s]
			-- viser d'avance le prochain niveau imposé
			for _, f in ipairs(ancres) do
				local loin = (f - s) * pas
				if loin >= 0 and loin < (M.PAS + 1) * (abs(fixes[f] - avant) + 1) + 3 then vise = fixes[f] break end
			end
			depuis = depuis + 1
			if fixes and fixes[s] then vise = fixes[s] end
			if vise ~= avant and depuis >= M.PAS and (a - s) * pas >= 2 then
				L[s], depuis = avant + (vise > avant and 1 or -1), 0
			else
				L[s] = avant
			end
		end
	end
	parcourir(depart, n, 1)
	parcourir(depart, 1, -1)
	for s, y in pairs(fixes or {}) do if L[s] ~= y then return nil, "le carrefour n'est pas à la bonne hauteur" end end
	for s = 1, n do
		if abs(L[s] - sol[s]) > M.ECART_MAX then return nil, "trop de relief : une route plus courte, ou ailleurs" end
	end
	return L
end

-- Dalles de chaque pas, en seizièmes de bloc posés sur la chaussée (0 : rien). Une rampe est toujours du côté bas de la
-- marche, et ne déborde ni sur un carrefour, ni sur la marche d'avant. libre(s) : une rampe peut-elle passer là ?
function M.dalles(L, libre)
	local n, e = #L, {}
	for s = 1, n do e[s] = 0 end
	for s = 2, n do
		if L[s] ~= L[s - 1] then
			local monte = L[s] > L[s - 1]
			local bas, pas, k = monte and s - 1 or s, monte and -1 or 1, 0
			while k < #M.RAMPES and L[bas + pas * k] == L[bas] and libre(bas + pas * k) do k = k + 1 end
			-- juste avant une autre marche : une case à ras, sinon les deux rampes feraient une marche de plus d'un quart
			local suivant = L[bas + pas * k]
			if k > 1 and suivant and suivant ~= L[bas] then k = k - 1 end
			for i = 1, k do
				local c = bas + pas * (i - 1)
				e[c] = max(e[c], M.RAMPES[k][k - i + 1])
			end
		end
	end
	return e
end

-- Compile une route : niveaux L, type (nom, ou table comme M.TYPES : plans/ville.lua), carrefours = { { s, demi (de
-- l'autre route), cote (un T : l'autre n'est que de ce côté, 1 ou -1 ; le trottoir d'en face reste) } }. Renvoie
-- { noeuds = { { x, y, s, rôle, param2 } }, vides = { { x, y, s } } (à dégager) }. bouts (facultatif) : { debut, fin
-- } en cul-de-sac, fermés par un trottoir ; le marquage s'arrête avant, de quoi y faire demi-tour.
M.RETOUR = 5
function M.compiler(L, type_, carrefours, bouts)
	local t = type(type_) == "table" and type_ or M.TYPES[type_]
	local n, w, tr = #L, t.demi, t.trottoir
	local bord = w + tr
	local noeuds, vides = {}, {}
	local function poser(x, y, s, role, p2) noeuds[#noeuds + 1] = { x, y, s, role, p2 or 0 } end
	local function pres(s, marge) -- le carrefour à cet endroit, et la distance à son milieu
		for _, c in ipairs(carrefours or {}) do
			if abs(s - c.s) <= c.demi + (marge or 0) then return c, s - c.s end
		end
	end
	local dalles = M.dalles(L, function(s) return pres(s, M.LIBRE) == nil end)
	for s = 1, n do
		local y, e = L[s], dalles[s]
		local c = pres(s)
		local pieton, d = pres(s, M.LIBRE + 1)
		pieton = pieton and abs(d) == pieton.demi + M.LIBRE
		for x = -bord, bord do
			for h = 1, HAUT_LIBRE do vides[#vides + 1] = { x, y + h, s } end
			local ferme = tr > 0 and e == 0 and bouts and (bouts.debut and s == 1 or bouts.fin and s == n)
			if abs(x) <= w and not ferme then
				local role, p2 = "chaussee", 0
				if c or bouts and (bouts.debut and s <= M.RETOUR or bouts.fin and s > n - M.RETOUR) then role = "chaussee"
				elseif pieton then role, p2 = "bande", 1
				elseif x == 0 and t.axe then role = t.axe
				elseif t.files and abs(x) == 2 and s % 2 == 0 then role = "axe"
				elseif abs(x) == w and tr > 0 then role, p2 = "rive", x < 0 and 0 or 2 end
				if e > 0 then -- la dalle porte le même marquage que la chaussée
					poser(x, y, s, "chaussee")
					poser(x, y + 1, s, role .. "@" .. M.DALLES[e], p2)
				else
					poser(x, y, s, role, p2)
				end
			elseif not c or c.cote and (x > 0) ~= (c.cote > 0) then
				local b = e > 0 and BORDURE[e] or 4
				poser(x, y, s, "trottoir")
				poser(x, y + 1, s, b == 16 and "trottoir" or "trottoir@" .. M.DALLES[b])
			end
		end
	end
	-- un lampadaire tous les quatorze pas, d'un côté puis de l'autre ; dans une côte, sur la case à ras la plus proche
	for k = 0, tr > 0 and floor(n / M.PAS_LAMPE) or -1 do
		local vise, place = k * M.PAS_LAMPE + floor(M.PAS_LAMPE / 2), nil
		for ecart = 0, 5 do
			for _, s in ipairs({ vise + ecart, vise - ecart }) do
				if not place and dalles[s] == 0 and not pres(s, 5) then place = s end
			end
		end
		if place then M.lampadaire(poser, k % 2 == 0 and 1 or -1, w, bord, L[place], place) end
	end
	return { noeuds = noeuds, vides = vides, demi = w, bord = bord }
end

-- Lampadaire à crosse, au bord du trottoir (cote : 1 à droite, -1 à gauche), la lampe au-dessus de la rive.
function M.lampadaire(poser, cote, w, bord, y, s)
	for h = 1, HAUT_LAMPE - 1 do poser(cote * bord, y + h, s, "poteau") end
	poser(cote * bord, y + HAUT_LAMPE, s, "coude", cote > 0 and 1 or 3)
	for x = bord - 1, w + 1, -1 do poser(cote * x, y + HAUT_LAMPE, s, "bras", 12) end
	poser(cote * w, y + HAUT_LAMPE, s, "lampe", 1)
end
M.HAUT_LAMPE = HAUT_LAMPE

-- Équipement d'un carrefour de niveau y, en (0, s0) de la route qui arrive (demi-largeurs w ; w2 de l'autre) : poteaux,
-- boîtiers, places des quatre feux (canaux du contrôleur ltc4000e : a et c dans l'axe, b et d en travers) et du
-- contrôleur. On roule à droite ; chaque feu est devant son poteau et regarde qui arrive.
function M.carrefour(s0, y, w, w2)
	local noeuds, X, S = {}, w + 1, w2 + 1
	for x = -X, X do
		noeuds[#noeuds + 1] = { x, y - 1, s0 - S, "gaine", 0 }
		noeuds[#noeuds + 1] = { x, y - 1, s0 + S, "gaine", 0 }
	end
	for s = s0 - S + 1, s0 + S - 1 do noeuds[#noeuds + 1] = { X, y - 1, s, "gaine", 0 } end
	local poteaux = { { X, s0 - S }, { -X, s0 + S }, { -X, s0 - S }, { X, s0 + S } }
	for _, p in ipairs(poteaux) do
		for h = 1, 4 do noeuds[#noeuds + 1] = { p[1], y + h, p[2], "poteau", 0 } end
	end
	return { noeuds = noeuds, feux = {
		{ X, y + 4, s0 - S - 1, 0, "a" }, { -X, y + 4, s0 + S + 1, 2, "c" },
		{ -X - 1, y + 4, s0 - S, 1, "b" }, { X + 1, y + 4, s0 + S, 3, "d" } },
		controleur = { X, y + 2, s0 - S - 1, 0 } }
end

-- Repère de la route -> monde. axe "z" : on avance vers +Z ; "x" : vers +X (la droite est alors vers −Z). c : la
-- coordonnée fixe ; u0 : celle de s = 0.
function M.monde(r, x, y, s, p2)
	if r.axe == "z" then return { x = r.c + x, y = y, z = r.u0 + s }, p2 end
	return { x = r.u0 + s, y = y, z = r.c - x }, p2 and coupes.pivoter(p2, 1)
end

-- s et x d'un point du monde dans le repère d'une route.
function M.local_(r, p)
	if r.axe == "z" then return p.x - r.c, p.z - r.u0 end
	return r.c - p.z, p.x - r.u0
end

return M
