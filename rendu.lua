-- La « photo » d'un morceau de monde ou d'un plan (docs/SPEC.md §4.5), pour l'œil des bots : logique pure, le moteur
-- est
-- fourni par esprit/oeil.lua (registre, textures, décompression). Le même dessin que tools/rendu3d.py : chaque nœud
-- devient des polygones texturés (cube, boîtes, modèle .obj, croix d'une plante), vus en perspective, avec un tampon de
-- profondeur et un éclairage simple. Le travail est long : il cède la main (coroutine.yield) toutes les quelques
-- millisecondes, et la boucle du mod le reprend.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local bit = rawget(_G, "bit") or require("bit")
local band, rshift = bit.band, bit.rshift
local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt

local M = {}

-- Cède la main dès que la tranche a assez duré (secondes de processeur).
M.TRANCHE = 0.004
local debut = 0
local function souffler()
	if os.clock() - debut > M.TRANCHE and coroutine.running() then
		coroutine.yield()
		debut = os.clock()
	end
end

-- PNG ---------------------------------------------------------------------------------------------------------------
local function u32(s, i)
	local a, b, c, d = s:byte(i, i + 3)
	return ((a * 256 + b) * 256 + c) * 256 + d
end

-- Pixels d'un PNG (1 à 8 bits par canal, non entrelacé) : { l, h, r, v, b, a (listes) }, ou nil. gonfler(zlib) ->
-- octets.
function M.lire_png(data, gonfler)
	if type(data) ~= "string" or data:sub(2, 4) ~= "PNG" then return nil end
	local pos, idat, pal, trns, l, h, prof, coul = 9, {}, nil, nil, 0, 0, 0, 0
	while pos + 7 <= #data do
		local n, typ = u32(data, pos), data:sub(pos + 4, pos + 7)
		if typ == "IHDR" then
			l, h, prof, coul = u32(data, pos + 8), u32(data, pos + 12), data:byte(pos + 16), data:byte(pos + 17)
			if data:byte(pos + 20) ~= 0 or prof > 8 or l * h > 1048576 or l * h == 0 then return nil end
		elseif typ == "PLTE" then pal = data:sub(pos + 8, pos + 7 + n)
		elseif typ == "tRNS" then trns = data:sub(pos + 8, pos + 7 + n)
		elseif typ == "IDAT" then idat[#idat + 1] = data:sub(pos + 8, pos + 7 + n) end
		pos = pos + 12 + n
	end
	local ok, brut = pcall(gonfler, table.concat(idat))
	local canaux = ({ [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 })[coul]
	if not ok or type(brut) ~= "string" or not canaux then return nil end
	local bpp, ligne = max(1, canaux * prof / 8), math.ceil(l * canaux * prof / 8)
	if #brut < (ligne + 1) * h then return nil end
	local t = { l = l, h = h, r = {}, v = {}, b = {}, a = {} }
	local prec, i, k = {}, 1, 0
	for x = 1, ligne do prec[x] = 0 end
	local maxi = 2 ^ prof - 1
	for _ = 1, h do
		souffler() -- une grande texture (512 × 512) prend une demi-seconde
		local f, cur = brut:byte(i), {}
		for x = 1, ligne do
			local v, a, b, c = brut:byte(i + x), cur[x - bpp] or 0, prec[x], prec[x - bpp] or 0
			if f == 1 then v = v + a elseif f == 2 then v = v + b elseif f == 3 then v = v + floor((a + b) / 2)
			elseif f == 4 then
				local p = a + b - c
				local pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
				v = v + ((pa <= pb and pa <= pc) and a or pb <= pc and b or c)
			end
			cur[x] = band(v, 255)
		end
		i, prec = i + 1 + ligne, cur
		for x = 0, l - 1 do
			k = k + 1
			local r, g, b, a
			if prof == 8 then
				local j = x * canaux
				r = cur[j + 1]
				if canaux >= 3 then g, b, a = cur[j + 2], cur[j + 3], canaux == 4 and cur[j + 4] or 255
				elseif canaux == 2 then g, b, a = r, r, cur[j + 2] else g, b = r, r end
			else
				local o = x * prof
				r = band(rshift(cur[floor(o / 8) + 1], 8 - prof - o % 8), maxi)
				if coul == 0 then r = floor(r * 255 / maxi); g, b = r, r end
			end
			if coul == 3 then
				local n = r
				r, g, b = (pal or ""):byte(n * 3 + 1, n * 3 + 3)
				a = trns and trns:byte(n + 1) or 255
			end
			t.r[k], t.v[k], t.b[k], t.a[k] = r or 0, g or 0, b or 0, a or 255 -- gris sans alpha
		end
	end
	if h > l then t.h = l end -- animée : la première image
	return t
end

-- Couleur moyenne d'une texture : { r, v, b }, ou nil.
function M.moyenne(t)
	local n, r, v, b = 0, 0, 0, 0
	for i = 1, t and t.l * t.h or 0 do
		if t.a[i] > 128 then n, r, v, b = n + 1, r + t.r[i], v + t.v[i], b + t.b[i] end
	end
	return n > 0 and { r / n, v / n, b / n } or nil
end

-- Une couleur en deux mots, pour un catalogue (« brun sombre »).
function M.nommer(c)
	local r, v, b = c[1], c[2], c[3]
	local haut, bas = max(r, v, b), min(r, v, b)
	local clair = (haut + bas) / 2
	local ton = clair < 60 and "sombre" or clair > 190 and "clair" or nil
	if haut - bas < 22 then
		return clair < 35 and "noir" or clair > 225 and "blanc" or "gris" .. (ton and " " .. ton or "")
	end
	local nom
	if r >= v and r >= b then
		if v > b + (r - b) * 0.72 then nom = clair < 110 and "ocre" or "jaune"
		elseif v > b + (r - b) * 0.3 then nom = clair < 105 and "brun" or "beige orangé"
		else nom = b > v + 25 and "rose" or "rouge" end
	elseif v >= b then nom = b > r + 15 and "turquoise" or "vert"
	else nom = r > v + 15 and "violet" or "bleu" end
	return nom .. (ton and " " .. ton or "")
end

-- Formes ------------------------------------------------------------------------------------------------------------
-- Un polygone : { x1, y1, z1, …(4 sommets), u1, v1, …, tuile } ; tuiles : dessus, dessous, +X, −X, +Z, −Z.
local function boite(t, x0, y0, z0, x1, y1, z1)
	local a, b, c, d, e, f = x0 + 0.5, x1 + 0.5, z0 + 0.5, z1 + 0.5, 0.5 - y1, 0.5 - y0
	t[#t + 1] = { x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0, a, 1 - d, b, 1 - d, b, 1 - c, a, 1 - c, 1 }
	t[#t + 1] = { x0, y0, z0, x1, y0, z0, x1, y0, z1, x0, y0, z1, a, 1 - c, b, 1 - c, b, 1 - d, a, 1 - d, 2 }
	t[#t + 1] = { x1, y1, z0, x1, y1, z1, x1, y0, z1, x1, y0, z0, c, e, d, e, d, f, c, f, 3 }
	t[#t + 1] = { x0, y1, z1, x0, y1, z0, x0, y0, z0, x0, y0, z1, 1 - d, e, 1 - c, e, 1 - c, f, 1 - d, f, 4 }
	t[#t + 1] = { x1, y1, z1, x0, y1, z1, x0, y0, z1, x1, y0, z1, 1 - b, e, 1 - a, e, 1 - a, f, 1 - b, f, 5 }
	t[#t + 1] = { x0, y1, z0, x1, y1, z0, x1, y0, z0, x0, y0, z0, a, e, b, e, b, f, a, f, 6 }
	return t
end
local CUBE = boite({}, -0.5, -0.5, -0.5, 0.5, 0.5, 0.5)
local CROIX = { { -0.4, 0.4, -0.4, 0.4, 0.4, 0.4, 0.4, -0.5, 0.4, -0.4, -0.5, -0.4, 0, 0, 1, 0, 1, 1, 0, 1, 1 },
	{ -0.4, 0.4, 0.4, 0.4, 0.4, -0.4, 0.4, -0.5, -0.4, -0.4, -0.5, 0.4, 0, 0, 1, 0, 1, 1, 0, 1, 1 } }

-- Un personnage debout, d'après sa peau (64 × 32, celle de character.b3d) : tête, chapeau, corps, bras et jambes ;
-- pieds sur le sol de son bloc, visage vers +Z, tourné de `angle` radians. coiffe (facultatif) : polygones de sa coiffe
-- 3D (M.lire_obj), dessinés avec la tuile 2.
local PIXEL = 0.0525
function M.personnage(angle, coiffe)
	local t, c, s = {}, math.cos(angle), math.sin(angle)
	-- x, y, z, l, h, p : le membre, en pixels (centre en x et z, bas en y) ; u, v : son dessin sur la peau
	local function membre(x, y, z, l, h, p, u, v, gonfle)
		local g = gonfle or 0
		local x0, x1, y0, y1 = x - l / 2 - g, x + l / 2 + g, y - g, y + h + g
		local z0, z1 = z - p / 2 - g, z + p / 2 + g
		local function face(a, b, d, e, f0, f1, f2, f3)
			local q = { a[1], a[2], a[3], b[1], b[2], b[3], d[1], d[2], d[3], e[1], e[2], e[3] }
			for i = 1, 12 do q[i] = q[i] * PIXEL end
			q[13], q[14], q[15], q[16] = f0 / 64, f1 / 32, f2 / 64, f1 / 32
			q[17], q[18], q[19], q[20], q[21] = f2 / 64, f3 / 32, f0 / 64, f3 / 32, 1
			t[#t + 1] = q
		end
		local bas = v + p + h
		face({ x1, y1, z1 }, { x0, y1, z1 }, { x0, y0, z1 }, { x1, y0, z1 }, u + p, v + p, u + p + l, bas) -- devant
		face({ x0, y1, z0 }, { x1, y1, z0 }, { x1, y0, z0 }, { x0, y0, z0 }, u + 2 * p + l, v + p, u + 2 * (p + l), bas)
		face({ x1, y1, z0 }, { x1, y1, z1 }, { x1, y0, z1 }, { x1, y0, z0 }, u, v + p, u + p, bas) -- sa droite
		face({ x0, y1, z1 }, { x0, y1, z0 }, { x0, y0, z0 }, { x0, y0, z1 }, u + p + l, v + p, u + 2 * p + l, bas)
		face({ x1, y1, z0 }, { x0, y1, z0 }, { x0, y1, z1 }, { x1, y1, z1 }, u + p, v, u + p + l, v + p) -- dessus
	end
	membre(0, 24, 0, 8, 8, 8, 0, 0)
	membre(0, 24, 0, 8, 8, 8, 32, 0, 0.4)
	membre(0, 12, 0, 8, 12, 4, 16, 16)
	membre(6, 12, 0, 4, 12, 4, 40, 16)
	membre(-6, 12, 0, 4, 12, 4, 40, 16)
	membre(2, 0, 0, 4, 12, 4, 0, 16)
	membre(-2, 0, 0, 4, 12, 4, 0, 16)
	for _, p in ipairs(coiffe or {}) do
		local q = {}
		for i = 1, 20 do q[i] = p[i] end
		q[21] = 2
		t[#t + 1] = q
	end
	for _, p in ipairs(t) do
		for j = 0, 3 do
			local x, z = p[j * 3 + 1], p[j * 3 + 3]
			p[j * 3 + 1], p[j * 3 + 2], p[j * 3 + 3] = x * c + z * s, p[j * 3 + 2] - 0.5, z * c - x * s
		end
	end
	return t
end

-- D'où regarder quelqu'un sans que rien ne le cache : l'azimut, parmi huit, où le moins de nœuds se trouvent entre lui
-- et l'œil. pris(x, y, z) : y a-t-il quelque chose là ?
function M.point_de_vue(p, hauteur, pris)
	local choix, moins
	local e = math.rad(hauteur)
	for i = 0, 7 do
		local azimut, n = (38 + 45 * i) % 360, 0
		local a = math.rad(azimut)
		for d = 1, 9 do -- plus près de l'œil, rien n'est dessiné
			for y = 0, 1 do for cote = -1, 1 do -- ses jambes, sa tête, et un peu autour
				if pris(floor(p.x + math.sin(a) * math.cos(e) * d + math.cos(a) * cote + 0.5),
						floor(p.y + y + math.sin(e) * d + 0.5),
						floor(p.z - math.cos(a) * math.cos(e) * d + math.sin(a) * cote + 0.5)) then
					n = n + (cote == 0 and 3 or 1)
				end
			end end
		end
		if not moins or n < moins then choix, moins = azimut, n end
	end
	return choix
end

-- Modèle Wavefront, comme le lit le moteur (X inversé, V retourné) ; une tuile par groupe. Triangles : 4e sommet
-- doublé.
function M.lire_obj(texte, echelle)
	local v, vt, t, tuiles, n, cle, e = {}, {}, {}, {}, 0, "", echelle or 1
	for ligne in texte:gmatch("[^\r\n]+") do
		local quoi, reste = ligne:match("^(%a+)%s+(.*)$")
		if quoi == "v" then
			local x, y, z = reste:match("(%S+)%s+(%S+)%s+(%S+)")
			v[#v + 1] = { -(tonumber(x) or 0) * e, (tonumber(y) or 0) * e, (tonumber(z) or 0) * e }
		elseif quoi == "vt" then
			local x, y = reste:match("(%S+)%s+(%S+)")
			vt[#vt + 1] = { tonumber(x) or 0, 1 - (tonumber(y) or 0) }
		elseif quoi == "g" or quoi == "usemtl" then cle = quoi .. reste
		elseif quoi == "f" then
			if not tuiles[cle] then n = n + 1; tuiles[cle] = n end
			local s = {}
			for coin in reste:gmatch("%S+") do -- sommet/texture/normale
				local a, b = coin:match("^(%d+)/?(%d*)")
				if a then s[#s + 1] = { v[tonumber(a)], vt[tonumber(b) or 0] or { 0.5, 0.5 } } end
			end
			for i = 2, #s - 1, 2 do
				local p, q = { s[1], s[i], s[i + 1], s[i + 2] or s[i + 1] }, {}
				if not (p[1][1] and p[2][1] and p[3][1] and p[4][1]) then return nil end
				for j = 4, 1, -1 do for k = 1, 3 do q[#q + 1] = p[j][1][k] end end
				for j = 4, 1, -1 do q[#q + 1] = p[j][2][1]; q[#q + 1] = p[j][2][2] end
				q[21] = tuiles[cle]
				t[#t + 1] = q
			end
			if #t > 400 then return nil end -- un meuble trop fin pour une photo
		end
	end
	return #t > 0 and t or nil
end

local function boites_de(def)
	local nb = def.drawtype == "nodebox" and def.node_box or def.selection_box or def.collision_box
	local f = type(nb) == "table" and (nb.fixed or nb.wall_side)
	if type(f) ~= "table" then return nil end
	local t = {}
	for _, b in ipairs(type(f[1]) == "table" and f or { f }) do
		if #b >= 6 and #t < 120 then boite(t, b[1], b[2], b[3], b[4], b[5], b[6]) end
	end
	return #t > 0 and t or nil
end

-- Polygones d'un nœud, tournés selon son param2, et : visible des deux côtés ? modele(fichier, échelle) -> polygones.
local function formes(def, param2, modele)
	local dt = def.drawtype or "normal"
	if dt == "airlike" then return nil end
	if dt == "plantlike" or dt == "firelike" or dt == "torchlike" or dt == "signlike" or dt == "plantlike_rooted" then
		return CROIX, true
	end
	local t, double = nil, false
	if dt == "mesh" and def.mesh then
		t = modele(def.mesh, def.visual_scale)
		double = t ~= nil
	end
	if not t and dt ~= "normal" and not dt:find("^glasslike") and not dt:find("liquid") and dt ~= "allfaces_optional" then
		t = boites_de(def)
	end
	t = t or CUBE
	if (def.paramtype2 or ""):find("dir", 1, true) and param2 % 32 % 24 > 0 then
		local p2, r = param2 % 32 % 24, {}
		for i, p in ipairs(t) do
			local q = {}
			for j = 0, 3 do q[j * 3 + 1], q[j * 3 + 2], q[j * 3 + 3] = coupes.tourner(p[j * 3 + 1], p[j * 3 + 2], p[j * 3 + 3],
				p2) end
			for j = 13, 21 do q[j] = p[j] end
			r[i] = q
		end
		t = r
	end
	return t, double
end

-- Scène -------------------------------------------------------------------------------------------------------------
local SX, SY, SZ = 0.421, 0.782, -0.461 -- vers le soleil
-- Ciel : couleurs du haut et du bas de l'image, et teinte de la lumière (une lampe garde la sienne)
local JOUR = { haut = { 128, 176, 226 }, bas = { 206, 226, 242 }, teinte = { 1, 1, 1 } }
M.SOIR = { haut = { 52, 50, 98 }, bas = { 246, 158, 98 }, teinte = { 0.96, 0.8, 0.74 } }
M.SOUS_TERRE = { haut = { 14, 13, 16 }, bas = { 26, 22, 22 }, teinte = { 0.92, 0.82, 0.68 } }

-- noeuds : { { x, y, z, nom, param2 } … } ; m : { def(nom), texture(nom, tuile) -> pixels, modele(fichier, échelle) } ;
-- o : { l, h, azimut (0 : du sud, 90 : de l'est), hauteur, ciel (JOUR par défaut), vise }. vise = { x, y, z, rayon } :
-- cadre ce point seulement, sans ce qui est tout près de l'œil ; sinon, tout tient dans l'image. Renvoie ses octets
-- RVBA.
function M.photographier(noeuds, m, o)
	debut = os.clock()
	local cases, x0, y0, z0, x1, y1, z1 = {}, math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
	local function cle(x, y, z) return (x + 32768) * 4294967296 + (y + 32768) * 65536 + z + 32768 end
	for _, n in ipairs(noeuds) do
		cases[cle(n[1], n[2], n[3])] = n[4]
		x0, y0, z0 = min(x0, n[1]), min(y0, n[2]), min(z0, n[3])
		x1, y1, z1 = max(x1, n[1]), max(y1, n[2]), max(z1, n[3])
	end
	local opaques = {}
	local function opaque(x, y, z)
		local nom = cases[cle(x, y, z)]
		if not nom then return false end
		if opaques[nom] == nil then opaques[nom] = (m.def(nom) or {}).drawtype == nil or m.def(nom).drawtype == "normal" end
		return opaques[nom], nom
	end
	local l, h = o.l, o.h
	local a, e = math.rad(o.azimut or 38), math.rad(o.hauteur or 24)
	local vx, vy, vz = math.sin(a) * math.cos(e), math.sin(e), -math.cos(a) * math.cos(e) -- vers l'œil
	local dx, dz = math.cos(a), math.sin(a)                                             -- la droite de l'image
	local hx, hy, hz = -vy * math.sin(a), math.cos(e), vy * math.cos(a)                 -- le haut de l'image
	local cx, cy, cz = (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2
	local f, dist = 1 / math.tan(math.rad(16)), 1
	for i = 0, 7 do
		local x = (i % 2 == 0 and x0 - 0.5 or x1 + 0.5) - cx
		local y = (floor(i / 2) % 2 == 0 and y0 - 0.5 or y1 + 0.5) - cy
		local z = (i < 4 and z0 - 0.5 or z1 + 0.5) - cz
		local p = x * vx + y * vy + z * vz
		dist = max(dist, p + abs(x * hx + y * hy + z * hz) * f, p + abs(x * dx + z * dz) * f * h / l)
	end
	dist = dist * 1.02
	local pres = 0.1
	if o.vise then
		cx, cy, cz, dist = o.vise.x, o.vise.y, o.vise.z, o.vise.rayon * f
		pres = dist * 0.55
	end
	local ox, oy, oz, ech = cx + vx * dist, cy + vy * dist, cz + vz * dist, f * h / 2
	local prof, R, V, B = {}, {}, {}, {}
	local ciel = o.ciel or JOUR
	local ch, cb, tr, tv, tb = ciel.haut, ciel.bas, 1, 1, 1
	for y = 0, h - 1 do
		if y % 16 == 0 then souffler() end
		local k = y / h
		for x = 1, l do
			local i = y * l + x
			prof[i], R[i], V[i], B[i] = 1e9, ch[1] + (cb[1] - ch[1]) * k, ch[2] + (cb[2] - ch[2]) * k,
				ch[3] + (cb[3] - ch[3]) * k
		end
	end
	souffler()
	local function triangle(ax, ay, az, bx, by, bz, px, py, pz, au, av, bu, bv, pu, pv, t, k)
		local det = (bx - ax) * (py - ay) - (px - ax) * (by - ay)
		if abs(det) < 1e-6 then return end
		local function plan(p, q, r)
			local gx = ((q - p) * (py - ay) - (r - p) * (by - ay)) / det
			local gy = ((r - p) * (bx - ax) - (q - p) * (px - ax)) / det
			return gx, gy, p - gx * ax - gy * ay
		end
		local tl, th = t and t.l or 1, t and t.h or 1
		local zx, zy, zc = plan(az, bz, pz)
		local ux, uy, uc = plan(au * tl, bu * tl, pu * tl)
		local wx, wy, wc = plan(av * th, bv * th, pv * th)
		for y = max(0, math.ceil(min(ay, by, py) - 0.5)), min(h - 1, floor(max(ay, by, py) - 0.5)) do
			local yc, g, d = y + 0.5, 1e9, -1e9
			local function cote(xa, ya, xb, yb)
				if (ya <= yc) ~= (yb <= yc) then
					local x = xa + (yc - ya) * (xb - xa) / (yb - ya)
					g, d = min(g, x), max(d, x)
				end
			end
			cote(ax, ay, bx, by)
			cote(bx, by, px, py)
			cote(px, py, ax, ay)
			for x = max(0, math.ceil(g - 0.5)), min(l - 1, math.ceil(d - 0.5) - 1) do
				local xc, i = x + 0.5, y * l + x + 1
				local z = zx * xc + zy * yc + zc
				if z < prof[i] then
					if t then
						local j = (floor(wx * xc + wy * yc + wc) % th) * tl + floor(ux * xc + uy * yc + uc) % tl + 1
						if t.a[j] > 100 then
							prof[i], R[i], V[i], B[i] = z, t.r[j] * k * tr, t.v[j] * k * tv, t.b[j] * k * tb
						end
					else
						prof[i], R[i], V[i], B[i] = z, 150 * k * tr, 150 * k * tv, 150 * k * tb
					end
				end
			end
		end
	end
	for i, n in ipairs(noeuds) do
		if i % 8 == 0 then souffler() end
		local def = m.def(n[4])
		local polys, double
		if def then polys, double = formes(def, n[5] or 0, m.modele) end
		local verre = def and (def.drawtype or ""):find("^glasslike")
		local lumineux = def and (def.light_source or 0) >= 8
		if lumineux then tr, tv, tb = 1, 1, 1 else tr, tv, tb = ciel.teinte[1], ciel.teinte[2], ciel.teinte[3] end
		for _, p in ipairs(polys or {}) do
			-- normale, et face cachée par un voisin plein
			local ex, ey, ez = p[4] - p[1], p[5] - p[2], p[6] - p[3]
			local gx, gy, gz = p[7] - p[1], p[8] - p[2], p[9] - p[3]
			local nx, ny, nz = ey * gz - ez * gy, ez * gx - ex * gz, ex * gy - ey * gx
			local norme = sqrt(nx * nx + ny * ny + nz * nz)
			local cachee = norme < 1e-9
			if not cachee then
				nx, ny, nz = nx / norme, ny / norme, nz / norme
				local s = (nx * p[1] + ny * p[2] + nz * p[3])
				if abs(s - 0.5) < 0.001 and max(abs(nx), abs(ny), abs(nz)) > 0.99 then
					local q, nom = opaque(n[1] + floor(nx + 0.5), n[2] + floor(ny + 0.5), n[3] + floor(nz + 0.5))
					cachee = q or (verre and nom == n[4])
				end
			end
			if not cachee then
				local face = (p[1] + n[1] - ox) * nx + (p[2] + n[2] - oy) * ny + (p[3] + n[3] - oz) * nz
				if face < 0 or double then
					if face >= 0 then nx, ny, nz = -nx, -ny, -nz end
					local s, devant = {}, true
					for j = 0, 3 do
						local x, y, z = p[j * 3 + 1] + n[1] - ox, p[j * 3 + 2] + n[2] - oy, p[j * 3 + 3] + n[3] - oz
						local d = -(x * vx + y * vy + z * vz)
						devant = devant and d > pres
						s[j * 3 + 1], s[j * 3 + 2], s[j * 3 + 3] = l / 2 + (x * dx + z * dz) * ech / d,
							h / 2 - (x * hx + y * hy + z * hz) * ech / d, d
					end
					if devant then
						local jour = max(0, nx * SX + ny * SY + nz * SZ)
						local k = lumineux and 1 or 0.52 + 0.1 * ny + 0.06 * abs(nx) + 0.42 * jour
						local t = m.texture(n[4], p[21])
						triangle(s[1], s[2], s[3], s[4], s[5], s[6], s[7], s[8], s[9], p[13], p[14], p[15], p[16], p[17], p[18], t, k)
						triangle(s[1], s[2], s[3], s[7], s[8], s[9], s[10], s[11], s[12], p[13], p[14], p[17], p[18], p[19], p[20], t, k)
					end
				end
			end
		end
	end
	local lignes, char = {}, string.char
	for y = 0, h - 1 do
		local t = {}
		for x = 1, l do
			local i = y * l + x
			t[x] = char(min(255, floor(R[i])), min(255, floor(V[i])), min(255, floor(B[i])), 255)
		end
		lignes[#lignes + 1] = table.concat(t)
		souffler()
	end
	return table.concat(lignes)
end

return M
