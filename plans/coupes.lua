-- Les coupes de moreblocks (skill build-design) : logique pure, sans moteur. Un matériau a une vingtaine de formes :
-- pentes entières, demi-pentes, angles saillants, noues (angles rentrants), coupes, dalles, panneaux, escaliers, et
-- chacune se pose dans 24 sens (facedir). Un plan les demande par un rôle composé, « toit@noue » : la palette en tire
-- le vrai nœud du matériau (M.palette), ou ce qui s'en approche s'il n'a pas cette forme.
-- Le sculpteur (M.sculpter) part d'une forme continue (un toit, un dôme, un arc, un engrenage : une fonction qui dit si
-- un point est dans la matière) et choisit pour chaque case la coupe et le sens qui l'épousent le mieux. Arêtiers,
-- noues et courbes n'ont donc pas à être décrits case par case.
-- Repère d'une case : son milieu en (0, 0, 0), ses faces à ±0,5 ; sens 0 : une pente monte vers +Z, un angle a sa
-- pointe en (−X, +Z), une noue est haute le long de +Z et de −X (lu dans les modèles de moreblocks).
local partage = rawget(_G, "amebots") -- en jeu, un seul exemplaire pour tous les modules
if partage and partage.coupes then return partage.coupes end
local bit = rawget(_G, "bit") or require("bit")
local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift

local M = {}
local min, max, floor, abs = math.min, math.max, math.floor, math.abs

-- nom -> { famille et suffixe chez moreblocks, dedans(x, y, z), gêne : départage deux coupes aussi proches,
--   repli : la forme à prendre si le matériau n'a pas celle-ci (true : le bloc entier ; false : rien) }
M.FORMES = {
	pente = { "slope_", "", function(_, y, z) return y <= z end, 0, true },
	pente_demi = { "slope_", "_half", function(_, y, z) return y <= z / 2 - 0.25 end, 0, "dalle" },
	pente_haute = { "slope_", "_half_raised", function(_, y, z) return y <= z / 2 + 0.25 end, 0, true },
	angle = { "slope_", "_outer", function(x, y, z) return y <= min(z, -x) end, 0, true },
	angle_demi = { "slope_", "_outer_half", function(x, y, z) return y <= min(z, -x) / 2 - 0.25 end, 0, "dalle" },
	angle_haute = { "slope_", "_outer_half_raised", function(x, y, z) return y <= min(z, -x) / 2 + 0.25 end, 0, true },
	noue = { "slope_", "_inner", function(x, y, z) return y <= max(z, -x) end, 0, true },
	noue_demi = { "slope_", "_inner_half", function(x, y, z) return y <= max(z, -x) / 2 - 0.25 end, 0, "dalle" },
	noue_haute = { "slope_", "_inner_half_raised", function(x, y, z) return y <= max(z, -x) / 2 + 0.25 end, 0, true },
	angle_coupe = { "slope_", "_outer_cut", function(x, y, z) return y <= z - x - 0.5 end, 1, false },
	noue_coupe = { "slope_", "_inner_cut", function(x, y, z) return y <= z - x + 0.5 end, 1, true },
	coupe = { "slope_", "_cut", function(x, y, z) return y <= (z - x) / 2 end, 1, "pente" },
	dalle = { "slab_", "", function(_, y) return y <= 0 end, 0, true },
	quart = { "slab_", "_quarter", function(_, y) return y <= -0.25 end, 0, "dalle" },
	trois_quarts = { "slab_", "_three_quarter", function(_, y) return y <= 0.25 end, 0, true },
	lame = { "slab_", "_2", function(_, y) return y <= -0.375 end, 0, "dalle" },
	panneau = { "panel_", "", function(_, y, z) return y <= 0 and z >= 0 end, 1, "dalle" },
	tasseau = { "panel_", "_4", function(_, y, z) return y <= -0.25 and z >= 0 end, 2, "dalle" },
	cube = { "micro_", "", function(x, y, z) return y <= 0 and z >= 0 and x <= 0 end, 2, "dalle" },
	escalier = { "stair_", "", function(_, y, z) return y <= 0 or z >= 0 end, 3, true },
	escalier_angle = { "stair_", "_outer", function(x, y, z) return y <= 0 or (z >= 0 and x <= 0) end, 3, true },
	escalier_noue = { "stair_", "_inner", function(x, y, z) return y <= 0 or z >= 0 or x <= 0 end, 3, true },
}
-- Dalles que le sculpteur n'emploie pas (trop fines pour sa grille) : celles des rampes d'une route (plans/routes.lua).
local DALLES = { seizieme = { "slab_", "_1", nil, 0, "lame" }, quatorze = { "slab_", "_14", nil, 0, "trois_quarts" },
	quinze = { "slab_", "_15", nil, 0, true } }
local NOMS = {}
for nom in pairs(M.FORMES) do NOMS[#NOMS + 1] = nom end
table.sort(NOMS)

-- Rotations du facedir --------------------------------------------------------------------------------------------
local function tour(a, b, q)
	for _ = 1, q % 4 do a, b = -b, a end
	return a, b
end

-- Un point du nœud (sens 0) dans le monde : la rotation du moteur (mapnode.cpp).
function M.tourner(x, y, z, p2)
	local axe, q = floor(p2 / 4), p2 % 4
	if axe == 0 then
		x, z = tour(x, z, -q)
	elseif axe == 1 or axe == 2 then
		y, z = tour(y, z, axe == 1 and 1 or -1)
		x, y = tour(x, y, axe == 1 and q or -q)
	elseif axe == 3 or axe == 4 then
		x, y = tour(x, y, axe == 3 and -1 or 1)
		y, z = tour(y, z, axe == 3 and q or -q)
	else
		x, y = tour(x, y, 2)
		x, z = tour(x, z, q)
	end
	return x, y, z
end

-- TOURS[p2][q] : le sens p2 après q quarts de tour du bâtiment (0 -> 1 -> 2 -> 3, comme les facedir debout).
local TOURS = {}
do
	local function image(p2, q)
		local t = {}
		for _, v in ipairs({ { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }) do
			local x, y, z = M.tourner(v[1], v[2], v[3], p2)
			if q then x, z = tour(x, z, -q) end
			t[#t + 1] = x .. "," .. y .. "," .. z
		end
		return (table.concat(t, ";"):gsub("%-0", "0"))
	end
	local par_image = {}
	for p2 = 0, 23 do par_image[image(p2)] = p2 end
	for p2 = 0, 23 do
		TOURS[p2] = {}
		for q = 0, 3 do TOURS[p2][q] = par_image[image(p2, q)] end
	end
end
function M.pivoter(p2, q) return p2 < 24 and TOURS[p2][q % 4] or p2 end

-- Empreintes : 4 × 4 × 4 points par case, en deux mots de 32 bits ----------------------------------------------------
local C = { -0.375, -0.125, 0.125, 0.375 }
local EPS = 1e-6

local function empreinte(dedans, ox, oy, oz)
	local a, b, n = 0, 0, 0
	for i = 0, 3 do
		for j = 0, 3 do
			for k = 0, 3 do
				if dedans(ox + C[i + 1], oy + C[j + 1], oz + C[k + 1]) then
					n = n + 1
					if i < 2 then a = bor(a, lshift(1, i * 16 + j * 4 + k)) else b = bor(b, lshift(1, (i - 2) * 16 + j * 4 + k)) end
				end
			end
		end
	end
	return a, b, n
end

local function compter(v)
	v = v - band(rshift(v, 1), 0x55555555)
	v = band(v, 0x33333333) + band(rshift(v, 2), 0x33333333)
	v = band(v + rshift(v, 4), 0x0f0f0f0f)
	return rshift(band(v, 0xff) + band(rshift(v, 8), 0xff) + band(rshift(v, 16), 0xff) + rshift(v, 24), 0)
end

-- Une pièce est-elle droite le long d'un axe ? « debout » : la même à toutes les hauteurs (pan coupé, demi-bloc de
-- chant) ; « face » : la même dans l'épaisseur d'une façade au sud (arc, engrenage) ; « long » : la même d'est en
-- ouest.
local function droites(a, b)
	local function lu(i, j, k) return band(rshift(i < 2 and a or b, (i % 2) * 16 + j * 4 + k), 1) end
	local t = { debout = true, face = true, long = true }
	for i = 0, 3 do for j = 0, 3 do for k = 0, 3 do
		local v = lu(i, j, k)
		if v ~= lu(i, 0, k) then t.debout = false end
		if v ~= lu(i, j, 0) then t.face = false end
		if v ~= lu(0, j, k) then t.long = false end
	end end end
	return t
end

-- Toutes les coupes dans tous les sens, une seule fois chaque empreinte (la moins gênante, au plus petit sens).
local PIECES
local function toutes_les_pieces() -- au premier usage : un demi-millier d'empreintes
	PIECES = {}
	local vues = {}
	for _, nom in ipairs(NOMS) do
		local f = M.FORMES[nom]
		for p2 = 0, 23 do
			local a, b = 0, 0
			for i = 1, 4 do for j = 1, 4 do for k = 1, 4 do
				if f[3](C[i], C[j], C[k]) then
					local x, y, z = M.tourner(C[i], C[j], C[k], p2)
					local u, v, w = (x + 0.375) * 4, (y + 0.375) * 4, (z + 0.375) * 4
					if u < 2 then a = bor(a, lshift(1, u * 16 + v * 4 + w)) else b = bor(b, lshift(1, (u - 2) * 16 + v * 4 + w)) end
				end
			end end end
			local cle, p = a .. "," .. b, { a = a, b = b, n = compter(a) + compter(b), forme = nom, p2 = p2, gene = f[4],
				axes = f[1] ~= "stair_" and droites(a, b) or {} }
			local la = vues[cle]
			if not la then
				vues[cle] = p
				PIECES[#PIECES + 1] = p
			elseif p.gene < la.gene then
				la.forme, la.p2, la.gene = nom, p2, p.gene
			end
		end
	end
end

-- La coupe la plus proche d'une empreinte : { forme, p2 }, "plein", ou "vide". permises : formes acceptées, ou nil ;
-- "debout", "face", "long" : seulement les pièces droites le long de cet axe. À égalité, celle dont le volume est le
-- plus juste (un dessin symétrique
-- garde ainsi ses symétries).
local MEMOIRE = {}
local function proche(a, b, n, permises)
	if n >= 61 then return "plein" elseif n <= 3 then return "vide" end
	local memoire = MEMOIRE[permises or 0]
	if not memoire then memoire = {}; MEMOIRE[permises or 0] = memoire end
	local cle = a .. "," .. b
	if memoire[cle] then return memoire[cle] end
	if not PIECES then toutes_les_pieces() end
	local mieux, ecart = "plein", 64 - n + 1
	if n < ecart then mieux, ecart = "vide", n + 1 end
	for _, p in ipairs(PIECES) do
		if not permises or p.axes[permises] or type(permises) == "table" and permises[p.forme] then
			local e = compter(bxor(a, p.a)) + compter(bxor(b, p.b)) + p.gene + abs(n - p.n) * 0.1
			if e < ecart then mieux, ecart = p, e end
		end
	end
	memoire[cle] = mieux
	return mieux
end

-- Sens d'une forme qui remplit la région voulue : pour nommer une pièce posée (« dalle contre le mur »).
function M.piece(forme, dedans)
	local a, b = empreinte(dedans, 0, 0, 0)
	for p2 = 0, 23 do
		local x, y = 0, 0
		for i = 1, 4 do for j = 1, 4 do for k = 1, 4 do
			if M.FORMES[forme][3](C[i], C[j], C[k]) then
				local u, v, w = M.tourner(C[i], C[j], C[k], p2)
				u, v, w = (u + 0.375) * 4, (v + 0.375) * 4, (w + 0.375) * 4
				if u < 2 then x = bor(x, lshift(1, u * 16 + v * 4 + w)) else y = bor(y, lshift(1, (u - 2) * 16 + v * 4 + w)) end
			end
		end end end
		if x == a and y == b then return { forme = forme, p2 = p2 } end
	end
	error("aucun sens de " .. forme .. " ne remplit cette région")
end

-- Pièces d'architecture, façade au sud : le mur est derrière (+Z), la rue devant (−Z). Ailleurs, on les pivote.
local REGIONS = {
	dalle_mur = { "dalle", function(_, _, z) return z >= 0 end },            -- pilastre d'un demi-bloc
	quart_mur = { "quart", function(_, _, z) return z >= 0.25 end },         -- volet, plaque
	lame_mur = { "lame", function(_, _, z) return z >= 0.375 end },
	dalle_haute = { "dalle", function(_, y) return y >= 0 end },
	quart_haut = { "quart", function(_, y) return y >= 0.25 end },           -- appui de fenêtre
	fruit = { "pente", function(_, y, z) return y <= z end },                -- pied de mur en talus
	fruit_demi = { "pente_demi", function(_, y, z) return y <= z / 2 - 0.25 end },
	corbeau = { "pente", function(_, y, z) return y >= -z end },             -- console sous un encorbellement
	corniche = { "escalier", function(_, y, z) return y >= 0 or z >= 0 end }, -- escalier renversé
	corniche_coin = { "escalier_angle", function(x, y, z) return y >= 0 or (z >= 0 and x <= 0) end },
	fruit_coin = { "angle", function(x, y, z) return y <= math.min(z, -x) end },
	pan_droite = { "pente", function(x, _, z) return z >= x end },           -- coin droit d'un mur, coupé
	corbeau_coin = { "angle", function(x, y, z) return -y <= math.min(z, -x) end },
	gradin = { "escalier", function(_, y, z) return y <= 0 or z >= 0 end },
	poteau_gauche = { "panneau", function(x, _, z) return x <= 0 and z >= 0 end },
	poteau_droite = { "panneau", function(x, _, z) return x >= 0 and z >= 0 end },
	tuyau_plat = { "panneau", function(_, y, z) return y <= 0 and z >= 0 end },
	jambe_gauche = { "pente", function(x, y) return y <= -x end },           -- écharpe de colombage, dans le plan du mur
	jambe_droite = { "pente", function(x, y) return y <= x end },
	aisselle_gauche = { "pente", function(x, y) return y >= x end },         -- aisselier, sous une poutre
	aisselle_droite = { "pente", function(x, y) return y >= -x end },
	auvent = { "pente_demi", function(_, y, z) return y <= z / 2 - 0.25 end },
}
M.PIECES = setmetatable({}, { __index = function(t, nom) -- chacune calculée quand on s'en sert
	local r = REGIONS[nom]
	if not r then return nil end
	local p = M.piece(r[1], r[2])
	rawset(t, nom, p)
	return p
end })

local VOISINS = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }

-- Sculpteur ---------------------------------------------------------------------------------------------------------
-- c : cases (plans/commun.lua) ; b : { x0, y0, z0, x1, y1, z1 } en cases ; dedans(x, y, z) : matière en ce point ;
-- role : nom, ou fonction(x, y, z, coupe, quoi) -> nom, ou nil pour laisser la case ; o.massif : aussi l'intérieur ;
-- o.permises : ensemble de formes ; ou l'axe d'une forme extrudée : "debout" (tour, cheminée : la matière est lue à
-- mi-hauteur de chaque rangée, des anneaux nets), "face" (arc, engrenage : dans l'épaisseur d'une façade au sud),
-- "long"
-- (voûte d'est en ouest). Une case toute pleine n'est posée que si elle se voit (à côté d'une case vide) ;
-- o.etanche : aussi derrière une coupe (dôme, tour ronde : aucun jour entre deux coupes), ou derrière certaines formes.
-- Renvoie quoi(x, y, z) : "plein", "vide" ou la coupe, pour qui voudrait savoir ce qui est là.
function M.sculpter(c, b, dedans, role, o)
	o = o or {}
	local vu = {}
	if o.permises == "debout" then
		local plein = dedans
		dedans = function(x, y, z) return plein(x, floor(y + 0.5), z) end
	end
	local function quoi(x, y, z)
		local k = x .. "," .. y .. "," .. z
		if vu[k] == nil then
			local a, d, n = empreinte(dedans, x, y, z)
			vu[k] = proche(a, d, n, o.permises)
		end
		return vu[k]
	end
	local function visible(x, y, z)
		if o.massif then return true end
		for _, d in ipairs(VOISINS) do
			local q = quoi(x + d[1], y + d[2], z + d[3])
			if q == "vide" or (o.etanche and q ~= "plein" and (o.etanche == true or o.etanche[q.forme])) then
				return true
			end
		end
		return false
	end
	for y = b[2], b[5] do
		for x = b[1], b[4] do
			for z = b[3], b[6] do
				local q = quoi(x, y, z)
				if q ~= "vide" and (q ~= "plein" or visible(x, y, z)) then
					local r = type(role) == "function" and role(x, y, z, q, quoi) or type(role) == "string" and role
					if r then
						if q == "plein" then c.poser(x, y, z, r, 0) else c.poser(x, y, z, r .. "@" .. q.forme, q.p2) end
					end
				end
			end
		end
	end
	return quoi
end
M.EPS = EPS

-- Vrais nœuds -------------------------------------------------------------------------------------------------------
-- Forme d'un matériau : le nom réel, true pour le bloc entier (il n'a pas cette forme, le bloc fait l'affaire), false
-- pour rien. existe(nom) -> nom réel ou nil ; scie(nom) -> mod, fin de nom sous lesquels la scie circulaire de
-- moreblocks range ses formes (facultatif : un bloc de darkage ou de bakedclay a les siennes sous le nom de son mod).
function M.noeud(materiau, forme, existe, scie)
	local f = M.FORMES[forme] or DALLES[forme]
	if not f or not materiau then return false end
	local mod, fin
	if scie then mod, fin = scie(materiau) end
	local sub = fin or materiau:match(":(.+)$") or materiau
	for _, m in ipairs(mod and { mod, "moreblocks" } or { "moreblocks", (materiau:match("^([^:]+):")) }) do
		local n = existe(m .. ":" .. f[1] .. sub .. f[2])
		if n then return type(n) == "string" and n or m .. ":" .. f[1] .. sub .. f[2] end
	end
	local ESCALIERS = { pente = "stair_", escalier = "stair_", angle = "stair_outer_", escalier_angle = "stair_outer_",
		noue = "stair_inner_", escalier_noue = "stair_inner_", dalle = "slab_" }
	local s = ESCALIERS[forme] and "stairs:" .. ESCALIERS[forme] .. sub
	local n = s and existe(s)
	if n then return type(n) == "string" and n or s end
	if type(f[5]) == "string" then return M.noeud(materiau, f[5], existe, scie) end
	return f[5]
end

-- Rôle sans sa forme : « toit@noue » -> « toit », « noue ».
function M.role(r)
	local base, forme = r:match("^(.-)@(.+)$")
	return base or r, forme
end

-- Palette qui sait tailler ses matériaux : p["toit@noue"] -> le nœud, ou false s'il ne faut rien poser.
function M.palette(p, existe, scie)
	return setmetatable(p, { __index = function(t, cle)
		if type(cle) ~= "string" then return nil end
		local base, forme = cle:match("^(.-)@(.+)$")
		if not base then return nil end
		local materiau = rawget(t, base)
		if not materiau then return nil end
		local n = M.noeud(materiau, forme, existe, scie)
		if n == true then n = materiau end
		rawset(t, cle, n)
		return n
	end })
end

if partage then partage.coupes = M end
M.arrondi = function(v) return floor(v + 0.5) end
M.abs = abs
return M
