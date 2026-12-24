-- Ornements et ouvrages des conceptions d'Archi (skill build-design) : logique pure. Chacun se dessine contre une
-- façade (cadre de plans/facades.lua) : de la lucarne au clocheton, et pour l'industrie la grande cheminée, la tour de
-- refroidissement, le réacteur, les silos, les engrenages, la tuyauterie. o : { type, facade, position } du programme ;
-- g : son volume ; ctx : { portes, sous_toit(x, y, z) }.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local P = coupes.PIECES
local M = {}
local floor, max, min, sqrt, cos, atan2 = math.floor, math.max, math.min, math.sqrt, math.cos, math.atan2

local function axe(f, o, marge)
	marge = marge or 2
	if o.position == "gauche" then return min(1 + marge, floor((f.n + 1) / 2)) end
	if o.position == "droite" then return max(f.n - marge, floor((f.n + 1) / 2)) end
	return floor((f.n + 1) / 2)
end

-- Corps de révolution posé au sol, debout : rayon(y) (nil : rien), role(y) ; creux : paroi d'un bloc.
local function revolution(c, cx, cz, y0, y1, rayon, role, creux)
	local r_max = 0
	for y = y0, y1 do r_max = max(r_max, rayon(y) or 0) end
	local r = math.ceil(r_max)
	coupes.sculpter(c, { cx - r, y0, cz - r, cx + r, y1, cz + r }, function(x, y, z)
		if y < y0 or y > y1 then return false end
		local R = rayon(y)
		if not R then return false end
		local d = sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz))
		return d <= R and (not creux or d >= R - 1.05)
	end, function(_, y) return type(role) == "function" and role(y) or role end,
		{ etanche = true, massif = creux, permises = "debout" })
end
M.revolution = revolution

-- Coupole : anneaux qui se referment, puis un épi.
function M.coupole(c, cx, cz, y0, r, role, aplati)
	local h = max(2, floor(r * (aplati or 0.9)))
	revolution(c, cx, cz, y0, y0 + h, function(y)
		local t = (y - y0 + 0.4) / (h + 0.6)
		return max(0.8, r * sqrt(max(0, 1 - t * t)))
	end, role)
	c.poser(cx, y0 + h + 1, cz, "rive@cube", 0)
	return y0 + h + 1
end

-- Flèche à huit pans, raide (deux blocs de haut pour un de large), et son épi.
local function fleche(c, cx, cz, y0, r, role)
	local h, k = floor(2 * r), math.ceil(r)
	coupes.sculpter(c, { cx - k, y0, cz - k, cx + k, y0 + h, cz + k }, function(x, y, z)
		local a, b = math.abs(x - cx), math.abs(z - cz)
		return y > y0 - 0.5 and y - y0 + 0.5 <= 2 * (r - max(a, b, (a + b) * 0.71)) + coupes.EPS
	end, role, { etanche = true })
	c.poser(cx, y0 + h, cz, "metal@cube", 0)
	return y0 + h
end
M.fleche = fleche

M.POSER = {}
local O = M.POSER

function O.cheminee(c, g, f, o, ctx)
	local i = o.position == "gauche" and 3 or max(3, f.n - 2)
	local prof = (f.q % 2 == 0 and g.P or g.L)
	local a = -max(1, floor(prof / 4))
	local x, z = f.xz(i, a)
	local y = g.haut + 1
	while ctx.sous_toit(x, y, z) and y < 40 do y = y + 1 end
	for yy = 1, y + 2 do if yy % g.H ~= 0 or yy > g.haut then c.poser(x, yy, z, "souche") end end
	c.poser(x, y + 3, z, "souche@trois_quarts", 0)
end

function O.tourelle(c, g, f)
	local x, z = f.xz(f.n, 0)
	local haut = g.haut + 3
	revolution(c, x, z, 0, haut, function(y) return y == 0 and 2.9 or y == haut and 2.9 or 2.5 end, function(y)
		return (y == 0 and "base") or (y == haut or (y > 0 and y % g.H == 0)) and "accent" or "mur"
	end, true)
	for y = 1, haut - 1 do for dx = -1, 1 do for dz = -1, 1 do c.poser(x + dx, y, z + dz, "vide") end end end
	for s = 0, g.E do
		for _, d in ipairs({ { 0, 2 }, { 2, 0 } }) do
			for y = s * g.H + 2, min(haut - 1, s * g.H + 3) do f.poser(f.n + d[1], y, d[2], "verre") end
		end
	end
	fleche(c, x, z, haut + 1, 3.4, "toit")
end

function O.balcon(c, g, f, o)
	if g.E < 2 then return end
	local i0, y = axe(f, o, 3), g.H
	local s = g.saillie > 0 and 2 or 1
	for i = i0 - 2, i0 + 2 do
		f.poser(i, y, s, "sol")
		f.poser(i, y, s + 1, "sol@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		f.poser(i, y + 1, s + 1, "cloture")
		if i % 2 == i0 % 2 then f.poser(i, y - 1, s, "poutre", P.corbeau) end
	end
	f.poser(i0 - 2, y + 1, s, "cloture")
	f.poser(i0 + 2, y + 1, s, "cloture")
	f.poser(i0, y + 1, 0, "porte", 2)
	f.poser(i0, y + 2, 0, "vide")
	for d = -1, 1 do f.poser(i0 + d, y + 2, s, "vide") end
	if s == 2 then for d = -1, 1 do f.poser(i0 + d, y + 1, 1, "vide"); f.poser(i0 + d, y + 2, 1, "vide") end end
end

function O.portique(c, g, f)
	local n, h = f.n, min(g.H, 5)
	for i = 0, n + 1 do
		for a = 1, 3 do f.poser(i, 0, a, "base") end
		f.poser(i, 0, 4, "marche", 0)
		f.poser(i, h, 3, "accent")
		f.poser(i, h, 2, "accent@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		f.poser(i, h, 1, "accent@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		f.poser(i, h + 1, 3, "toit", P.fruit_demi)
		f.poser(i, h + 1, 2, "toit@pente_haute", P.fruit_demi.p2)
		f.poser(i, h + 1, 1, "toit")
	end
	for i = 0, n + 1 do
		if i % 3 == (n % 3 == 1 and 2 or 0) or i == 0 or i == n + 1 then
			for y = 1, h - 2 do f.poser(i, y, 3, "accent") end
			f.poser(i, h - 1, 3, "accent", P.corniche)
		end
	end
end

function O.porche(c, g, f, o, ctx)
	local i0 = ctx.portes[f.nom] or axe(f, o, 3)
	for i = i0 - 1, i0 + 1 do for a = 1, 2 do f.poser(i, 0, a, "base") end end
	f.poser(i0, 0, 3, "marche", 0)
	for _, d in ipairs({ -2, 2 }) do
		for y = 0, 3 do f.poser(i0 + d, y, 2, y == 0 and "base" or "poutre") end
	end
	coupes.sculpter(f.toile, { i0 - 3, 4, -3, i0 + 3, 7, -1 }, function(u, y)
		return y >= 3.5 and y <= 3.5 + min(u - i0 + 3.5, i0 + 3.5 - u, 3) + coupes.EPS
	end, function(_, y, z, q)
		return q == "plein" and z == -2 and (y == 4 and "poutre" or "pignon") or q ~= "plein" and (z == -3 and "rive"
			or "toit")
	end, { permises = "face", etanche = true })
end

function O.auvent(c, g, f, o, ctx)
	local i0 = ctx.portes[f.nom] or axe(f, o, 3)
	local y = min(4, g.H - 1)
	for i = i0 - 2, i0 + 2 do
		f.poser(i, y, 2, "toit", P.fruit_demi)
		f.poser(i, y, 1, "toit@pente_haute", P.fruit_demi.p2)
	end
	for _, d in ipairs({ -2, 2 }) do f.poser(i0 + d, y - 1, 1, "poutre", P.corbeau) end
end

function O.lanterne(c, g, f, o, ctx)
	local i0 = ctx.portes[f.nom] or axe(f, o, 3)
	for _, d in ipairs({ -3, 3 }) do f.poser(i0 + d, 0, 2, "lumiere_ext") end
end

function O.jardinieres(c, g, f, o, ctx)
	local ip = ctx.portes[f.nom]
	for i = 1, f.n do
		if not ip or math.abs(i - ip) > 2 then f.poser(i, 0, 2, i % 3 == 0 and "haie" or i % 3 == 1 and "plante"
			or "plante2") end
	end
end

function O.corniche(c, g, f) -- frise sous l'avant-toit, une rangée plus bas
	for i = 1, f.n do if i % 2 == 1 then f.poser(i, g.haut - 1, 1, "accent", P.corbeau) end end
end

function O.oriel(c, g, f, o)
	local i0 = axe(f, o, 4)
	local y0, y1 = g.E > 1 and g.H or 1, g.E > 1 and g.haut - 1 or g.H - 1
	for i = i0 - 1, i0 + 1 do
		f.poser(i, y0, 1, "accent"); f.poser(i, y0, 2, "accent", P.corbeau)
		if y0 > 1 then f.poser(i, y0 - 1, 1, "accent", P.corbeau) end
		f.poser(i, y0 + 1, 2, "mur")
		for y = y0 + 2, y1 do f.poser(i, y, 2, "verre"); f.poser(i, y, 0, "vide") end
		f.poser(i, y0 + 1, 0, "vide")
		f.poser(i, y1 + 1, 2, "toit", P.fruit_demi); f.poser(i, y1 + 1, 1, "toit@pente_haute", P.fruit_demi.p2)
	end
	for _, d in ipairs({ -2, 2 }) do for y = y0, y1 do f.poser(i0 + d, y, 1, "accent") end end
	for y = y0 + 1, y1 do f.poser(i0 - 1, y, 1, "vide"); f.poser(i0, y, 1, "vide"); f.poser(i0 + 1, y, 1, "vide") end
end

-- Un campanile à cheval sur le faîtage : quatre poteaux, une cloche ou une lampe, une flèche.
function O.clocheton(c, g, _, _, ctx)
	local x, z = floor((g.x0 + g.x1) / 2), floor((g.z0 + g.z1) / 2)
	local y = g.haut + 1
	while ctx.sous_toit(x, y, z) and y < 40 do y = y + 1 end
	for dx = -1, 1 do for dz = -1, 1 do
		for yy = y - 3, y do if c.role(x + dx, yy, z + dz) or yy >= y - 1 then c.poser(x + dx, yy, z + dz, "mur") end end
		local coin = dx ~= 0 and dz ~= 0
		c.poser(x + dx, y + 1, z + dz, "accent")
		for yy = y + 2, y + 4 do if coin then c.poser(x + dx, yy, z + dz, "accent") end end
		c.poser(x + dx, y + 5, z + dz, "accent")
	end end
	c.poser(x, y + 4, z, "lumiere")
	for dx = -2, 2 do for dz = -2, 2 do
		if max(math.abs(dx), math.abs(dz)) == 2 then
			c.poser(x + dx, y + 5, z + dz, "accent@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		end
	end end
	coupes.sculpter(c, { x - 2, y + 6, z - 2, x + 2, y + 10, z + 2 }, function(px, py, pz)
		return py <= y + 5.5 + 2 * min(px - x + 2.5, x + 2.5 - px, pz - z + 2.5, z + 2.5 - pz) + coupes.EPS and py > y + 5.5
	end, "toit", { etanche = true })
end

-- Industrie ---------------------------------------------------------------------------------------------------------
-- Grande cheminée de brique : socle, fût qui s'amincit, frettes, couronne ; elle dépasse le toit.
function O.cheminee_usine(c, g, f, o)
	local r = 2.3
	local x, z = f.xz(axe(f, o, 3), 4)
	local haut = min(26, max(g.haut + 9, 16))
	revolution(c, x, z, 0, haut, function(y)
		if y <= 1 then return r + 0.6 elseif y >= haut - 1 then return r - 0.1 elseif y == haut - 2 then return r - 0.4 end
		return r - 0.8 * y / haut
	end, function(y) return y <= 1 and "base" or y >= haut - 1 and "rive" or y % 6 == 0 and "metal" or "souche" end, true)
	c.poser(x, haut, z, "vide")
end

function O.tour_refroidissement(c, g, f, o)
	local r, h = 5, 17
	local x, z = f.xz(axe(f, o, 5), 9)
	local function rayon(y) return r * 0.64 * sqrt(1 + ((y - h * 0.74) / (h * 0.5)) ^ 2) end
	for a = 0, 11 do -- des piles obliques portent la coque : l'air entre par le bas
		local t = a * math.pi / 6
		local px, pz = coupes.arrondi(x + (rayon(2) - 0.6) * cos(t)), coupes.arrondi(z + (rayon(2) - 0.6) * math.sin(t))
		c.poser(px, 0, pz, "base"); c.poser(px, 1, pz, "mur")
	end
	revolution(c, x, z, 2, h, rayon, function(y)
		return (y == h or y == h - 1 or y == 2) and "accent" or (y == h - 4) and "signal" or "mur"
	end, true)
end

function O.reacteur(c, g, f, o)
	local r = 4.4
	local x, z = f.xz(axe(f, o, 4), 7)
	revolution(c, x, z, 0, 7, function(y) return y == 0 and r + 0.6 or r end, function(y)
		return y == 0 and "base" or y == 6 and "signal" or y == 7 and "accent" or "mur"
	end, true)
	M.coupole(c, x, z, 8, r, "mur", 0.8)
	for a = 1, 3 do -- la galerie vers le bâtiment
		for i = -1, 1 do
			local i0 = axe(f, o, 4)
			f.poser(i0 + i, 0, a, "base")
			for y = 1, 2 do if i ~= 0 then f.poser(i0 + i, y, a, "mur") end end
			f.poser(i0 + i, 3, a, "accent")
		end
	end
end

function O.silo(c, g, f, o)
	local i0 = axe(f, o, 3)
	local haut = max(8, min(16, g.haut + 1))
	for k = 0, (f.n >= 13 and o.position ~= "centre") and 1 or 0 do
		local x, z = f.xz(i0 + (o.position == "droite" and -6 or 6) * k, 5)
		revolution(c, x, z, 0, haut, function(y) return y == 0 and 2.9 or (y % 4 == 0) and 2.6 or 2.4 end, function(y)
			return y == 0 and "base" or y % 4 == 0 and "accent" or "metal"
		end, true)
		M.coupole(c, x, z, haut + 1, 2.5, "accent", 0.8)
	end
end

function O.chateau_eau(c, g, f, o)
	local x, z = f.xz(axe(f, o, 3), 5)
	for _, d in ipairs({ { -2, -2 }, { 2, -2 }, { -2, 2 }, { 2, 2 } }) do
		for y = 0, 8 do c.poser(x + d[1], y, z + d[2], y == 0 and "base" or "metal") end
	end
	for _, y in ipairs({ 4, 8 }) do
		for k = -1, 1 do
			c.poser(x + k, y, z - 2, "metal@dalle", 0); c.poser(x + k, y, z + 2, "metal@dalle", 0)
			c.poser(x - 2, y, z + k, "metal@dalle", 0); c.poser(x + 2, y, z + k, "metal@dalle", 0)
		end
	end
	revolution(c, x, z, 9, 13, function(y) return (y == 9 or y == 13) and 3.2 or 2.9 end, function(y)
		return (y == 9 or y == 13) and "accent" or "cuve"
	end, true)
	fleche(c, x, z, 14, 3.3, "toit")
end

-- Roue dentée plaquée sur la façade : jante, moyeu, quatre rais, huit dents.
function O.engrenage(c, g, f, o, ctx)
	local r = max(3, min(5, floor((g.haut - 1) / 2), floor((f.n - 3) / 2)))
	local i0 = axe(f, o, r + 1)
	local ip = ctx.portes[f.nom]
	local y0 = g.haut - r
	if ip and math.abs(ip - i0) <= r and y0 - r < 5 then y0 = min(g.haut + 1, r + 6) end
	for i = i0 - r, i0 + r do -- un fond plein : la roue se lit sur le mur, pas sur une fenêtre
		for y = y0 - r, min(g.haut - 1, y0 + r) do
			if i > 1 and i < f.n and y > 0 then f.poser(i, y, 0, "mur"); f.poser(i, y, 1, "vide") end
		end
	end
	coupes.sculpter(f.toile, { i0 - r - 1, y0 - r - 1, -1, i0 + r + 1, y0 + r + 1, -1 }, function(u, y)
		local a, b = u - i0, y - y0
		local d = sqrt(a * a + b * b)
		local R = cos(8 * atan2(b, a)) > 0 and r + 0.9 or r + 0.1
		return d <= R and (d >= r - 1 or d <= 0.9 or math.abs(a) < 0.5 or math.abs(b) < 0.5)
	end, "cuivre", { massif = true, permises = "face" })
	f.poser(i0, y0, 1, "metal")
end

-- Tuyaux qui montent la façade et courent sous la corniche.
function O.tuyaux(c, g, f, o)
	local n, y1 = f.n, g.haut - 2
	local i0 = o.position == "droite" and n - 1 or 2
	local sens = o.position == "droite" and -1 or 1
	for k = 0, 1 do
		for y = 0, y1 - k do f.poser(i0 + sens * k, y, 1, k == 0 and "cuivre" or "metal", P.poteau_gauche) end
	end
	for i = i0, i0 + sens * (n - 3), sens do f.poser(i, y1 + 1, 1, "cuivre", P.tuyau_plat) end
	f.poser(i0 + sens * (n - 3), y1, 1, "cuivre", P.poteau_gauche)
end

-- Quai de chargement : plate-forme, garde-corps, auvent de tôle sur ses consoles, caisses.
function O.quai(c, g, f, o, ctx)
	local n, ip = f.n, ctx.portes[f.nom]
	local y = min(5, g.H - 1)
	for i = 1, n do
		for a = 1, 3 do
			if not ip or math.abs(i - ip) > 1 then f.poser(i, 0, a, a == 3 and "signal" or "base") else
				f.poser(i, 0, a, a == 3 and "marche" or "base", 0) end
			f.poser(i, y, a, "toit@" .. ({ "pente_haute", "pente_demi", "quart" })[a], a == 3 and 0 or 0)
		end
		if i % 4 == 1 or i == n then
			f.poser(i, y - 1, 1, "metal", P.corbeau)
			for yy = 1, y - 1 do f.poser(i, yy, 3, "metal", P.poteau_gauche) end
		end
	end
	for _, i in ipairs({ 2, 3, n - 1 }) do
		if not ip or math.abs(i - ip) > 2 then f.poser(i, 1, 1, "caisse", 2) end
	end
	if not ip or math.abs(2 - ip) > 2 then f.poser(2, 2, 1, "caisse", 2) end
end

-- Passerelle de métal à mi-hauteur, sur consoles, avec garde-corps.
function O.passerelle(c, g, f)
	local y = g.E > 1 and g.H or max(3, floor(g.haut / 2))
	for i = 1, f.n do
		f.poser(i, y, 1, "metal@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		f.poser(i, y, 2, "metal@" .. P.dalle_haute.forme, P.dalle_haute.p2)
		f.poser(i, y + 1, 2, "garde_corps", 0)
		if i % 4 == 1 then f.poser(i, y - 1, 1, "metal", P.corbeau) end
	end
end

-- Lanterneau : une verrière qui dépasse le long du faîtage, avec son petit toit.
function O.lanterneau(c, g, _, _, ctx)
	local long_x = g.L >= g.P
	if g.toit.sens == "x" or g.toit.sens == "z" then long_x = g.toit.sens == "x" end
	local cx, cz = floor((g.x0 + g.x1) / 2), floor((g.z0 + g.z1) / 2)
	local y = g.haut + 1
	while ctx.sous_toit(cx, y, cz) and y < 40 do y = y + 1 end
	local a0, a1 = (long_x and g.x0 or g.z0) + 2, (long_x and g.x1 or g.z1) - 2
	for a = a0, a1 do
		for b = -1, 1 do
			local x, z = long_x and a or cx + b, long_x and cz + b or a
			local bout = a == a0 or a == a1
			for yy = y - 2, y + 1 do
				if math.abs(b) == 1 or bout then
					c.poser(x, yy, z, yy < y and "mur" or (bout or (a - a0) % 3 == 0) and "metal" or "verre")
				elseif yy < y then c.poser(x, yy, z, "vide") end
			end
		end
	end
	coupes.sculpter(c, long_x and { a0 - 1, y + 2, cz - 2, a1 + 1, y + 4, cz + 2 }
		or { cx - 2, y + 2, a0 - 1, cx + 2, y + 4, a1 + 1 }, function(px, py, pz)
		local v = long_x and pz - cz or px - cx
		return py >= y + 1.5 and py <= y + 1.5 + min(2.5 - math.abs(v), 2) / 2 + coupes.EPS
	end, "toit", { etanche = true })
end

M.TYPES = {}
for nom in pairs(O) do M.TYPES[#M.TYPES + 1] = nom end
M.TYPES[#M.TYPES + 1] = "lucarnes" -- posées avec le toit (plans/toits.lua)
table.sort(M.TYPES)
return M
