-- Routes d'Archi avec le mod streets (docs/OUTILS.md §5.8 ; demande de l'administratrice du 2026-12-24) : logique pure.
-- Une route est droite ; x : en travers (à droite de qui avance), s : le long, de 1 à n. Le niveau suit le terrain en
-- douceur : il change d'un bloc au plus tous les trois, par deux demi-pentes. Un carrefour naît quand une route en
-- croise une autre : chaussée nue, passages piétons, un poteau par angle, et sous la chaussée des boîtiers digilines
-- qui
-- relient les poteaux (streets : un boîtier parle au poteau deux cases plus haut) : Inge n'a plus qu'à poser les feux.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local M = {}
local abs, max, min, floor = math.abs, math.max, math.min, math.floor

-- demi : demi-largeur de la chaussée ; trottoir : blocs de chaque côté.
M.TYPES = {
	rue = { demi = 2, trottoir = 2, axe = "axe" },
	avenue = { demi = 4, trottoir = 2, axe = "axe_double", files = true },
	chemin = { demi = 1, trottoir = 0 },
}
M.LONGUEUR_MAX = 96
M.PAS_LAMPE = 14
M.ECART_MAX = 6 -- blocs de déblai ou de remblai
local HAUT_LIBRE = 6

M.PALETTE = {
	chaussee = { "streets:asphalt" }, axe = { "streets:mark_dashed_white_center_line_on_asphalt" },
	axe_double = { "streets:mark_double_solid_white_center_line_on_asphalt" },
	rive = { "streets:mark_solid_white_side_line_on_asphalt" }, bande = { "streets:mark_solid_white_stripe_on_asphalt" },
	axe_plein = { "streets:mark_solid_white_center_line_wide_on_asphalt" },
		axe_jaune = { "streets:mark_solid_yellow_center_line_on_asphalt" },
	trottoir = { "streets:sidewalk" }, remblai = { "default:cobble" }, poteau = { "streets:bigpole" },
	gaine = { "streets:digiline_distributor" }, lampe = { "default:meselamp" }, balise = { "default:meselamp" },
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
		local depuis, plat = 3, 0
		for s = de + pas, a, pas do
			local avant, vise = L[s - pas], lisse[s]
			-- viser d'avance le prochain niveau imposé
			for _, f in ipairs(ancres) do
				if (f - s) * pas >= 0 and (f - s) * pas < 4 * (abs(fixes[f] - avant) + 1) + 3 then vise = fixes[f] break end
			end
			depuis = depuis + 1
			if fixes and fixes[s] then vise = fixes[s] end
			if vise ~= avant and depuis >= 3 then
				L[s], depuis = avant + (vise > avant and 1 or -1), 0
			else
				L[s], plat = avant, plat + 1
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

-- Compile une route : niveaux L, type, carrefours = { { s, demi (de l'autre route), n° } }. Renvoie { noeuds = { { x,
-- y,
-- s, rôle, param2 } }, vides = { { x, y, s } } (à dégager), lampes }.
function M.compiler(L, type_, carrefours)
	local t = M.TYPES[type_]
	local n, w, tr = #L, t.demi, t.trottoir
	local bord = w + tr
	local noeuds, vides = {}, {}
	local function poser(x, y, s, role, p2) noeuds[#noeuds + 1] = { x, y, s, role, p2 or 0 } end
	local function pres(s, marge) -- le carrefour à cet endroit, et la distance à son milieu
		for _, c in ipairs(carrefours or {}) do
			if abs(s - c.s) <= c.demi + (marge or 0) then return c, s - c.s end
		end
	end
	for s = 1, n do
		local y = L[s]
		local forme, sens
		-- une marche entre deux niveaux : deux demi-pentes, du côté le plus bas
		if L[s + 1] == y + 1 then forme, sens = "pente_haute", 0
		elseif L[s + 2] == y + 1 and L[s + 1] == y then forme, sens = "pente_demi", 0
		elseif L[s - 1] == y + 1 then forme, sens = "pente_haute", 2
		elseif L[s - 2] == y + 1 and L[s - 1] == y then forme, sens = "pente_demi", 2 end
		local c = pres(s)
		local pieton, d = pres(s, 4)
		pieton = pieton and abs(d) == pieton.demi + 3
		for x = -bord, bord do
			for h = 1, HAUT_LIBRE do vides[#vides + 1] = { x, y + h, s } end
			if abs(x) <= w then
				local role, p2 = "chaussee", 0
				if c then role = "chaussee"
				elseif pieton and not forme then role, p2 = "bande", 1
				elseif x == 0 and t.axe then role = t.axe
				elseif t.files and abs(x) == 2 and s % 2 == 0 then role = "axe"
				elseif abs(x) == w and tr > 0 then role, p2 = "rive", x < 0 and 0 or 2 end
				if forme then
					poser(x, y, s, "chaussee")
					poser(x, y + 1, s, role .. "@" .. forme, role == "rive" and x > 0 and coupes.pivoter(sens, 0) or sens)
				else
					poser(x, y, s, role, p2)
				end
			elseif not c then
				poser(x, y, s, "trottoir")
				poser(x, y + 1, s, "trottoir@" .. (forme or "quart"), forme and sens or 0)
			end
		end
		if tr > 0 and s % M.PAS_LAMPE == 7 and not forme and not pres(s, 5) then
			local x = (floor(s / M.PAS_LAMPE) % 2 == 0 and 1 or -1) * bord
			for h = 1, 4 do poser(x, y + h, s, "poteau") end
			poser(x, y + 5, s, "lampe@dalle")
		end
	end
	return { noeuds = noeuds, vides = vides, demi = w, bord = bord }
end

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
