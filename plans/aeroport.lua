-- Aéroport d'Archi (docs/OUTILS.md §5.9 ; demande de l'administratrice du 2026-12-24 : « un gros, pour loger des PA
-- d'APercy ») : logique pure. Dimensions tirées des modèles des avions du serveur : Super Cub 10 blocs d'envergure,
-- PA-28
-- 12 × 8, JU-52 27 × 16 et 6 de haut. x : le long de la piste, z : du sud (piste) au nord (bâtiments, qui regardent le
-- tarmac). y = −1 : le revêtement, au ras du sol ; tout est au même niveau.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")
local coupes = dofile(racine .. "/plans/coupes.lua")
local toits = dofile(racine .. "/plans/toits.lua")
local facades = dofile(racine .. "/plans/facades.lua")
local ornements = dofile(racine .. "/plans/ornements.lua")
local conception = dofile(racine .. "/plans/conception.lua")
local P = coupes.PIECES
local M = {}
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

M.PALETTE = { tarmac = { "basic_materials:concrete_block", "default:stone_block" }, papi = { "airutils:papi" },
	manche = { "wool:orange" }, manche2 = { "wool:white" } }

-- Deux tailles. L'international : deux pistes parallèles ; entre elles, trois terminaux reliés par des galeries, la
-- tour,
-- une avenue et son parking, puis les hangars, qui regardent la piste nord (cette moitié est la première, tournée d'un
-- demi-tour). L'aérodrome : une piste et une rangée de bâtiments, quand le terrain manque.
M.TAILLES = {
	international = { long = 224, large = 184, etapes = { "piste_sud", "taxiway_sud", "tarmac_sud", "terminal_1",
		"terminal_2",
		"terminal_3", "galeries", "tour", "esplanade", "piste_nord", "taxiway_nord", "tarmac_nord", "grand_hangar_1",
		"grand_hangar_2", "hangar_1", "hangar_2", "hangar_3", "hangar_4", "hangar_5", "caserne" } },
	aerodrome = { long = 128, large = 76, etapes = { "piste_sud", "taxiway_sud", "tarmac_sud", "grand_hangar_1",
		"hangar_1",
		"hangar_2", "hangar_3", "tour", "terminal_1" } },
}
M.NOMS = { piste_sud = "la piste sud", piste_nord = "la piste nord", taxiway_sud = "le taxiway sud",
	taxiway_nord = "le taxiway nord", tarmac_sud = "le tarmac des terminaux", tarmac_nord = "le tarmac des hangars",
	terminal_1 = "le terminal 1", terminal_2 = "le terminal 2", terminal_3 = "le terminal 3", galeries = "les galeries",
	tour = "la tour de contrôle", esplanade = "l'avenue et le parking", grand_hangar_1 = "le hangar du JU-52",
	grand_hangar_2 = "le second grand hangar", caserne = "la caserne des pompiers" }
for i = 1, 5 do M.NOMS["hangar_" .. i] = ("le hangar %d des PA"):format(i) end

local PISTE0, PISTE1, AXE = 2, 16, 9 -- quinze blocs de large
local TAXI, TARMAC0 = 27, 30
local HALL = 62                      -- façade des terminaux, côté tarmac
local CENTRES = { 40, 112, 184 }     -- leurs milieux

local function piste(c, L)
	for x = 0, L - 1 do
		for z = PISTE0 - 2, PISTE1 + 2 do
			local role, p2 = "chaussee", 0
			local seuil = min(x, L - 1 - x)
			if z < PISTE0 or z > PISTE1 then role = "tarmac"
			-- les « touches de piano »
			elseif seuil >= 2 and seuil <= 6 and z ~= AXE and z > PISTE0 and z < PISTE1 then role = "bande"
			-- zone de toucher
			elseif seuil >= 22 and seuil <= 26 and (abs(z - AXE) == 3 or abs(z - AXE) == 4) then role = "bande"
			elseif z == AXE and seuil > 8 and x % 8 < 5 then role, p2 = "axe_plein", 1
			elseif z == PISTE0 then role, p2 = "rive", 3 elseif z == PISTE1 then role, p2 = "rive", 1 end
			c.poser(x, -1, z, role, p2)
		end
		if x % 8 == 4 then
			c.poser(x, 0, PISTE0 - 1, "balise@quart", 0)
			c.poser(x, 0, PISTE1 + 1, "balise@quart", 0)
		end
	end
	-- indicateurs de pente (PAPI), à gauche de qui se pose ; manche à air
	c.poser(18, 0, PISTE1 + 2, "papi", 1)
	c.poser(L - 19, 0, PISTE0 - 2, "papi", 3)
	for y = 0, 4 do c.poser(L / 2, y, PISTE1 + 2, "poteau", 0) end
	for k = 1, 4 do
		c.poser(L / 2 + k, 4, PISTE1 + 2, (k % 2 == 1 and "manche" or "manche2") .. (k < 4 and "" or "@dalle"), 0)
	end
end

local function taxiway(c, L)
	for x = 0, L - 1 do
		for z = TAXI - 2, TAXI + 2 do c.poser(x, -1, z, z == TAXI and "axe_jaune" or "chaussee", z == TAXI and 1 or 0) end
	end
	local bretelles = { 4, L - 5 }
	for k = 1, floor(L / 60) do bretelles[#bretelles + 1] = floor(L * k / (floor(L / 60) + 1)) - 8 end
	for _, m in ipairs(bretelles) do
		for z = PISTE1 + 3, TAXI - 3 do
			for x = m - 2, m + 2 do if x >= 0 and x < L then c.poser(x, -1, z, x == m and "axe_jaune" or "chaussee", 0) end end
		end
		c.poser(m, -1, TAXI, "axe_jaune", 0)
	end
	for x = 6, L - 1, 12 do c.poser(x, 0, TAXI - 3, "balise@quart", 0) end
end

-- places : milieux des emplacements ; profond : rangées de tarmac.
local function tarmac(c, L, profond, places)
	local en = {}
	for _, x in ipairs(places) do en[x] = true end
	for x = 1, L - 2 do
		for z = TARMAC0, TARMAC0 + profond - 1 do
			local role, p2 = "tarmac", 0
			if en[x] and z <= TARMAC0 + 12 then role = "axe_jaune" -- la ligne qui guide jusqu'à l'emplacement
			elseif z == TARMAC0 + 12 and (en[x - 1] or en[x - 2] or en[x - 3] or en[x + 1] or en[x + 2] or en[x + 3]) then
				role, p2 = "axe_jaune", 1
			elseif (x * 5 + z * 7) % 173 == 0 then role = "plaque" end
			c.poser(x, -1, z, role, p2)
		end
	end
end
local function mats(c, xs, z)
	for _, x in ipairs(xs) do
		for y = 0, 5 do c.poser(x, y, z, "poteau", 0) end
		c.poser(x, 6, z, "lampe@dalle", 0)
	end
end
local function suite(de, a, pas) local t = {} for x = de, a, pas do t[#t + 1] = x end return t end

-- Un hangar (l : largeur ; l'ouverture en fait quatre de moins) : murs à pilastres, voûte dans la profondeur, façade
-- ouverte de bout en bout, vantaux rangés sur les côtés.
local function hangar(c, x0, front, l, p, h)
	local g = { x0 = x0, z0 = front, x1 = x0 + l - 1, z1 = front + p - 1, L = l, P = p, haut = h, H = h, E = 1,
		saillie = 0,
		facade = "beton", v = {}, toit = { type = "voute", sens = "z", aplati = 0.38 } }
	g.mur_de = function() return "mur" end
	for x = g.x0, g.x1 do for z = g.z0, g.z1 do
		local bord = x == g.x0 or x == g.x1 or z == g.z0 or z == g.z1
		c.poser(x, -1, z, bord and "base" or x == g.x0 + floor(l / 2) and "axe_jaune" or "tarmac", 0)
		if bord then for y = 0, h do c.poser(x, y, z, y == 0 and "base" or y == h and "accent" or "mur") end end
	end end
	for _, nom in ipairs({ "nord", "est", "ouest" }) do
		local f = facades.cadre(c, g, nom)
		for i = 1, f.n do
			f.poser(i, 0, 1, "base", P.fruit)
			f.poser(i, h, 1, "accent", P.corniche)
			if i % 4 == 1 or i == f.n then
				for y = 1, h - 1 do f.poser(i, y, 1, "mur2", P.dalle_mur) end
			elseif i % 4 == 3 and h >= 6 then
				for y = h - 3, h - 2 do f.poser(i, y, 0, "verre") end -- un bandeau de jour, haut
			end
		end
	end
	local s = facades.cadre(c, g, "sud") -- l'entrée des avions
	for i = 3, l - 2 do for y = 0, h - 1 do s.poser(i, y, 0, "vide") end end
	for i = 1, l do s.poser(i, h, 1, "signal") end
	for _, i in ipairs({ 1, 2, l - 1, l }) do for y = 0, h - 1 do s.poser(i, y, 1, "metal", P.dalle_mur) end end
	toits.couvrir(c, { g })
	for z = g.z0 + 3, g.z1 - 2, 5 do -- fermes et lampes
		for x = g.x0 + 1, g.x1 - 1 do c.poser(x, h, z, "poutre") end
		for _, k in ipairs({ 0.25, 0.75 }) do c.poser(g.x0 + floor(l * k), h, z, "lumiere") end
	end
end

-- Tour de contrôle : un fût rond, une vigie évasée toute vitrée, un balcon, une antenne.
local function tour(c, cx, cz, h)
	ornements.revolution(c, cx, cz, 0, h, function(y) return y <= 1 and 4 or 3.4 end, function(y)
		return y <= 1 and "base" or y % 4 == 0 and "accent" or "mur"
	end, true)
	for y = 0, h do for dx = -1, 1 do for dz = -1, 1 do c.poser(cx + dx, y, cz + dz, "vide") end end end
	for y = 0, h + 1 do c.poser(cx, y, cz + 2, "echelle", 4) end
	for y = 0, h + 1 do if c.role(cx, y, cz + 3) == nil then c.poser(cx, y, cz + 3, "mur") end end
	for z = cz - 4, cz - 2 do for y = 0, 1 do c.poser(cx, y, z, "vide") end end
	c.poser(cx, 0, cz - 3, "porte", 2)
	for y = 5, h - 2, 4 do for _, d in ipairs({ { -3, 0 }, { 3, 0 }, { 0, -3 } }) do
		c.poser(cx + d[1], y, cz + d[2], "verre"); c.poser(cx + d[1], y + 1, cz + d[2], "verre")
	end end
	ornements.revolution(c, cx, cz, h + 1, h + 1, function() return 5.6 end, "accent")
	c.poser(cx, h + 1, cz + 2, "echelle", 4)
	ornements.revolution(c, cx, cz, h + 2, h + 4, function() return 4.4 end, "verre", true)
	for a = 0, 7 do
		local t = a * math.pi / 4
		local x, z = coupes.arrondi(cx + 4 * math.cos(t)), coupes.arrondi(cz + 4 * math.sin(t))
		for y = h + 2, h + 4 do c.poser(x, y, z, "poutre") end
	end
	ornements.revolution(c, cx, cz, h + 5, h + 5, function() return 5.4 end, "accent")
	ornements.revolution(c, cx, cz, h + 6, h + 6, function() return 4 end, "toit")
	c.poser(cx, h + 5, cz, "lumiere")
	for y = h + 7, h + 10 do c.poser(cx, y, cz, "poteau", 0) end
	c.poser(cx, h + 11, cz, "signal@cube", 0)
end

-- Terminaux : un hall vitré, une jetée d'embarquement sur le tarmac, et pour chacun son allure (voûte de verre, dents
-- de
-- scie décalées, rotonde à coupole). Conceptions ordinaires, plus grandes. z : la façade du hall est en HALL.
local FACE = { "sud", "nord", "est", "ouest" }
local function baies(portes)
	local t = {}
	for _, f in ipairs(portes) do t[#t + 1] = { facade = f, type = "portail" } end
	for _, f in ipairs(FACE) do t[#t + 1] = { facade = f, type = "fenetres" } end
	return t
end
local function volume(x, z, l, p, h, facade, toit, portes)
	return { x = x, z = z, largeur = l, profondeur = p, etages = 1, hauteur_etage = h, facade = facade, toit = toit,
		ouvertures = baies(portes or {}) }
end
function M.terminal(n, ambiance, taille)
	if taille == "aerodrome" then
		return conception.compiler({ nom = "Aérogare", ambiance = ambiance, volumes = { volume(0, 0, 23, 13, 7, "verriere",
			{ type = "voute", sens = "x", aplati = 0.5 }, { "sud", "nord" }) },
				ornements = { { type = "auvent", facade = "nord" } },
			abords = { { type = "lanternes", cote = "nord" } } }), { x = 114, z = 62 }
	end
	local v
	if n == 1 then -- la nef de verre
		v = { volume(0, 0, 41, 17, 9, "verriere", { type = "voute", sens = "x", aplati = 0.7, verriere = true },
			{ "nord", "est" }),
			volume(0, -20, 11, 23, 6, "verriere", { type = "voute", sens = "z", aplati = 0.6 }) }
	elseif n == 2 then -- les dents de scie
		v = { volume(0, 0, 41, 17, 8, "futuriste", { type = "quinconce", sens = "x" }, { "nord", "est", "ouest" }),
			volume(0, -20, 11, 23, 6, "futuriste", { type = "plat" }) }
	else -- la rotonde, au bout de sa jetée
		v = { volume(0, 0, 41, 17, 8, "verriere", { type = "croupe", pente = "douce", debord = 2 }, { "nord", "ouest" }),
			volume(0, -16, 9, 15, 6, "verriere", { type = "voute", sens = "z", aplati = 0.6 }),
			{ x = 0, z = -31, largeur = 15, profondeur = 15, etages = 2, hauteur_etage = 4, plan = "rond",
				toit = { type = "dome" } } }
	end
	return conception.compiler({ nom = "Terminal " .. n, ambiance = ambiance, volumes = v,
		ornements = { { type = "auvent", facade = "nord" }, { type = "lanterne", facade = "nord" } } }, 45),
		{ x = CENTRES[n], z = HALL + 8 }
end

-- Une passerelle d'embarquement : un couloir vitré en hauteur, sur un pied, du bord de la jetée à la porte de l'avion.
local function embarquement(c, x, z, sens, n)
	for k = 0, n - 1 do
		local px = x + sens * k
		for dz = -1, 1 do
			c.poser(px, 3, z + dz, "metal@dalle", 20)
			if dz ~= 0 then c.poser(px, 4, z + dz, "verre"); c.poser(px, 5, z + dz, "verre") end
			c.poser(px, 6, z + dz, "toit@quart", 0)
		end
	end
	for y = 0, 2 do c.poser(x + sens * (n - 2), y, z, "metal") end
	c.poser(x + sens * (n - 1), 4, z, "signal")
end

local function galeries(c)
	for i = 1, 2 do -- d'un hall à l'autre
		local x0, x1 = CENTRES[i] + 22, CENTRES[i + 1] - 22 -- le pied des halls reste devant
		for x = x0, x1 do
			for z = HALL + 6, HALL + 11 do
				local bord = z == HALL + 6 or z == HALL + 11
				c.poser(x, 0, z, bord and "base" or "sol")
				if bord then for y = 1, 3 do c.poser(x, y, z, (x - x0) % 5 == 0 and "metal" or "verre") end end
				c.poser(x, 4, z, bord and "accent" or "toit@dalle", 0)
			end
			if (x - x0) % 5 == 2 then c.poser(x, 4, HALL + 8, "lumiere") end
		end
	end
	for n, cx in ipairs(CENTRES) do -- les passerelles, deux de chaque côté de la jetée
		local demi = n == 3 and 6 or 7
		for _, z in ipairs(n == 3 and { HALL - 5 } or { HALL - 6, HALL - 15 }) do
			embarquement(c, cx + demi, z, 1, 7)
			embarquement(c, cx - demi, z, -1, 7)
		end
	end
end

-- Devant les terminaux : dépose-minute, avenue, terre-pleins plantés, parking peint.
local function esplanade(c, L)
	local z0 = HALL + 22
	for x = 2, L - 3 do
		for z = z0 - 3, z0 - 1 do c.poser(x, -1, z, "trottoir") end
		for z = z0, z0 + 8 do
			local k = z - z0
			local role, p2 = "chaussee", 0
			if k == 4 then role, p2 = "axe_double", 1 elseif (k == 2 or k == 6) and x % 2 == 0 then role, p2 = "axe", 1
			elseif k == 0 then role, p2 = "rive", 3 elseif k == 8 then role, p2 = "rive", 1 end
			for _, cx in ipairs(CENTRES) do if abs(x - cx) <= 2 then role, p2 = "bande", 0 end end -- passage piéton
			c.poser(x, -1, z, role, p2)
		end
		c.poser(x, -1, z0 + 9, "trottoir")
		for z = z0 + 10, z0 + 20 do
			local k = z - z0 - 10
			local role, p2 = "chaussee", 0
			if (k == 1 or k == 9) and x % 4 == 1 then role, p2 = "parking", k == 1 and 0 or 2
			elseif (k <= 2 or k >= 8) and x % 4 == 3 then role = "axe" end
			c.poser(x, -1, z, role, p2)
		end
		if x % 4 ~= 0 then c.poser(x, 0, z0 + 9, "haie") end
	end
	mats(c, suite(14, L - 10, 28), z0 - 2)
	mats(c, suite(28, L - 10, 28), z0 + 15)
end

-- La moitié nord : la même que la sud, tournée d'un demi-tour.
local function retourner(c, L, Z)
	return { poser = function(x, y, z, role, p2) c.poser(L - 1 - x, y, Z - 1 - z, role, coupes.pivoter(p2 or 0, 2)) end,
		role = function(x, y, z) return c.role(L - 1 - x, y, Z - 1 - z) end }
end

local PLACES_NORD = { 19, 55, 82, 101, 120, 139, 158, 190 } -- une ligne au sol devant chaque hangar
local FRONT = TARMAC0 + 24

local function poser_etape(c, etape, t)
	local L, inter = t.long, t.long > 200
	local nord = retourner(c, L, t.large)
	local cote, quoi = etape:match("_nord$") and nord or c, etape:gsub("_%a+$", ""):gsub("_%d+$", "")
	local n = tonumber(etape:match("_(%d+)$"))
	if quoi == "piste" then piste(cote, L)
	elseif quoi == "taxiway" then taxiway(cote, L)
	elseif etape == "tarmac_nord" then
		tarmac(nord, L, 24, PLACES_NORD)
		mats(nord, suite(36, L - 6, 38), FRONT - 2)
	elseif quoi == "tarmac" then
		local places = suite(10, L - 8, 18)
		if inter then -- entre les jetées, et au bout de chaque passerelle
			places = { 8, 22, 58, 76, 94, 130, 148, 166, 202, 216 }
		end
		tarmac(c, L, inter and 51 or 24, places)
		mats(c, inter and { 67, 85, 139, 157 } or suite(1, L - 2, 25), inter and TARMAC0 + 16 or FRONT - 2)
	elseif quoi == "grand_hangar" then
		if inter then hangar(nord, n == 1 and 2 or 38, FRONT, 33, 20, 8) else hangar(c, 2, FRONT, 33, 20, 8) end
	elseif quoi == "hangar" then
		if inter then hangar(nord, 74 + (n - 1) * 19, FRONT, 17, 20, 6) else hangar(c, 18 + n * 19, FRONT, 17, 20, 6) end
	elseif quoi == "caserne" then hangar(nord, 176, FRONT, 29, 14, 6)
	elseif quoi == "tour" then
		if inter then tour(c, 76, HALL - 6, 25) else tour(c, 97, FRONT + 6, 17) end
	elseif quoi == "galeries" then galeries(c)
	elseif quoi == "esplanade" then esplanade(c, L)
	else return false end
	return true
end

-- Une étape compilée au format des chantiers (outils/construction.lua), et où tombe son ancre dans l'aéroport (x, z) ;
-- ou nil, raison.
function M.compiler(etape, taille, ambiance)
	local t = M.TAILLES[taille]
	local terminal = tonumber(etape:match("^terminal_(%d)$"))
	if terminal then
		local plan, ou = M.terminal(terminal, ambiance, taille)
		if not plan then return nil, "terminal impossible à bâtir" end
		return plan, ou
	end
	local c = commun.cases()
	if not poser_etape(c, etape, t) then return nil, "étape inconnue" end
	local plan, err = commun.plan(c, 14000)
	if not plan then return nil, err end
	return plan, { x = 0, z = 0 }
end

-- Terrain -------------------------------------------------------------------------------------------------------------
-- Le meilleur endroit : hauteur(x, z) -> niveau du sol estimé, ou nil (eau, falaise) ; b : { x0, z0, x1, z1 } où
-- chercher ; pas : maille. Renvoie des places { x0, z0, axe, ecart } de la plus plate à la moins plate (cinq au plus).
function M.sites(hauteur, b, pas, taille)
	local vues, t, T = {}, {}, M.TAILLES[taille] -- rendues : le moins de terre à remuer d'abord
	local function h(x, z)
		local k = x .. "," .. z
		if vues[k] == nil then vues[k] = hauteur(x, z) or false end
		return vues[k]
	end
	for _, axe in ipairs({ "x", "z" }) do
		local l, p = axe == "x" and T.long or T.large, axe == "x" and T.large or T.long
		for x0 = b.x0, b.x1 - l, pas do
			for z0 = b.z0, b.z1 - p, pas do
				local bas, haut, trous, n, somme, niveaux = math.huge, -math.huge, 0, 0, 0, {}
				for x = x0, x0 + l, pas do for z = z0, z0 + p, pas do
					local y = h(x, z)
					n = n + 1
					niveaux[n] = y or 0
					if y then bas, haut, somme = min(bas, y), max(haut, y), somme + y else trous = trous + 1 end
				end end
				if trous == 0 and haut - bas <= 26 then
					local milieu, terre = floor(somme / n + 0.5), 0
					for _, y in ipairs(niveaux) do terre = terre + abs(y - milieu) end
					t[#t + 1] = { x0 = x0, z0 = z0, axe = axe, ecart = haut - bas, niveau = milieu,
						terre = floor(terre / n * l * p + 0.5) } -- blocs à remuer, à peu près
				end
			end
		end
	end
	table.sort(t, function(u, v)
		if u.terre ~= v.terre then return u.terre < v.terre end
		if u.x0 ~= v.x0 then return u.x0 < v.x0 end
		if u.z0 ~= v.z0 then return u.z0 < v.z0 end
		return u.axe < v.axe
	end)
	local r = {}
	for i = 1, min(5, #t) do r[i] = t[i] end
	return r
end

return M
