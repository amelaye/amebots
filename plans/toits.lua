-- Toits des conceptions d'Archi (skill build-design) : logique pure. Un toit est une hauteur au-dessus de la base
-- (le dessus des murs) en chaque point ; le sculpteur (plans/coupes.lua) la traduit en pentes, demi-pentes, arêtiers et
-- noues. Les toits de volumes accolés se réunissent d'eux-mêmes : le plus haut l'emporte, et la rencontre fait une
-- noue.
-- Un volume g : { x0, z0, x1, z1, L, P, haut, saillie } (murs, en cases) ; son toit t : { type, sens, debord }.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")

local M = { coupes = coupes }
local min, max, floor, abs, sqrt = math.min, math.max, math.floor, math.abs, math.sqrt

M.TYPES = { "deux_pans", "croupe", "demi_croupe", "mansarde", "pagode", "fleche", "appentis", "sheds", "quinconce",
	"voute", "dome", "plat" }

-- Profils : hauteur selon la distance au bord. Le « coyau » (deux demi-pentes au bord) relève l'avant-toit.
local function coyau(t) return t < 2 and t / 2 or t - 1 end
local function raide(t) return 2 * t end
local function pagode(t) return t < 4 and t / 2 or t < 7 and t - 2 or 2 * t - 9 end
local function brisis(t) return t < 1 and 0 or t < 3 and 2 * (t - 1) or 4 + (t - 3) / 2 end

-- Le faîte tombe au milieu d'une rangée quand la portée est impaire : on y coupe la pointe, une dalle la couvre.
local function plafonner(f, portee)
	local h = f(floor(portee + 0.01))
	return function(t) return min(f(t), h) end
end

-- Bords du toit (points, débord compris) et sens du faîtage.
function M.bords(g, t)
	local s = (g.saillie or 0) + 0.5
	local d = s + max(0, min(2, t.debord or 1))
	local type_ = t.type
	if type_ == "sheds" or type_ == "quinconce" or type_ == "plat" or type_ == "voute" then d = s end
	if type_ == "mansarde" then d = s + 1 end
	return g.x0 - d, g.z0 - d, g.x1 + d, g.z1 + d
end

function M.sens(g, t)
	if t.sens == "x" or t.sens == "z" then return t.sens end
	return g.L >= g.P and "x" or "z"
end

-- h(x, z) : hauteur du toit au-dessus de sa base, ou nil hors du toit ; et sa hauteur au plus.
function M.hauteur(g, t)
	local x0, z0, x1, z1 = M.bords(g, t)
	local sens = M.sens(g, t)
	local ty = t.type
	local function dedans(x, z) return x > x0 and x < x1 and z > z0 and z < z1 end
	-- u : le long du faîtage ; v : en travers
	local u0, u1, v0, v1 = x0, x1, z0, z1
	if sens == "z" then u0, u1, v0, v1 = z0, z1, x0, x1 end
	local function uv(x, z) if sens == "x" then return x, z end return z, x end
	local portee, moindre = (v1 - v0) / 2, min(x1 - x0, z1 - z0) / 2
	if ty == "deux_pans" then
		local f = plafonner(t.pente == "raide" and raide or t.pente == "douce" and function(d) return d / 2 end or coyau,
			portee)
		return function(x, z)
			if not dedans(x, z) then return nil end
			local _, v = uv(x, z)
			return f(min(v - v0, v1 - v))
		end, f(portee)
	elseif ty == "croupe" or ty == "pagode" or ty == "fleche" or ty == "mansarde" then
		local f = plafonner(({ croupe = t.pente == "douce" and function(d) return d / 2 end or coyau, pagode = pagode,
			fleche = raide, mansarde = brisis })[ty], moindre)
		return function(x, z)
			return dedans(x, z) and f(min(x - x0, x1 - x, z - z0, z1 - z)) or nil
		end, f(moindre)
	elseif ty == "demi_croupe" then -- un pignon coupé d'un petit pan
		local f, k = plafonner(coyau, portee), floor(portee / 2) + 1
		return function(x, z)
			if not dedans(x, z) then return nil end
			local u, v = uv(x, z)
			return f(min(v - v0, v1 - v, u - u0 + k, u1 - u + k))
		end, f(portee)
	elseif ty == "appentis" then
		return function(x, z)
			if not dedans(x, z) then return nil end
			local _, v = uv(x, z)
			return (v - v0) / 2
		end, (v1 - v0) / 2
	elseif ty == "sheds" or ty == "quinconce" then -- dents de scie ; en quinconce : deux files décalées d'une demi-dent
		local long = u1 - u0
		local n = max(2, floor(long / 4 + 0.5))
		local p = long / n
		if p ~= floor(p) then p = floor(p + 0.5) end
		local milieu = floor((v0 + v1) / 2) + 0.5
		return function(x, z)
			if not dedans(x, z) then return nil end
			local u, v = uv(x, z)
			local d = u - u0 + (ty == "quinconce" and v > milieu and floor(p / 2) or 0)
			return d % p
		end, p, p
	elseif ty == "voute" then
		local fleche = min(portee, max(3, floor(portee * (t.aplati or 0.8))))
		return function(x, z)
			if not dedans(x, z) then return nil end
			local _, v = uv(x, z)
			local s = (v - (v0 + v1) / 2) / portee
			return fleche * sqrt(max(0, 1 - s * s))
		end, fleche
	elseif ty == "dome" then
		local r, cx, cz = moindre, (x0 + x1) / 2, (z0 + z1) / 2
		return function(x, z)
			local d = (x - cx) * (x - cx) + (z - cz) * (z - cz)
			return d < r * r and sqrt(r * r - d) or nil
		end, r
	end
	return function() return nil end, 0 -- plat : pas de comble (le parapet est l'affaire du compilateur)
end

-- Lucarnes d'un pan : positions le long de la façade (milieux, en cases depuis la gauche), 3 cases de large.
function M.places_lucarnes(n)
	if n < 7 then return {} elseif n < 11 then return { floor((n + 1) / 2) } end
	local t, k = {}, n >= 15 and 3 or 2
	for i = 1, k do t[i] = floor((i - 0.5) * n / k + 0.5) end
	for i = 1, floor(k / 2) do t[k + 1 - i] = n + 1 - t[i] end -- symétriques
	return t
end

-- Coupes derrière lesquelles un jour resterait, là où deux toits se rencontrent de biais.
local JOURS = { angle_coupe = true, noue_coupe = true, coupe = true, quart = true, panneau = true, tasseau = true,
	cube = true }

-- Pose les toits de tous les volumes. vols : { g… }, chacun avec g.toit ; lucarnes : { { g, facade, cadre } … } ;
-- Renvoie quoi(x, y, z) : "plein" (sous un toit), "vide" ou la coupe posée là ; nil s'il n'y a aucun toit en pente.
function M.couvrir(c, vols, lucarnes)
	local pieces = {}
	local bb = { math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge }
	for i, g in ipairs(vols) do
		local t = g.toit
		if t.type ~= "plat" and not g.ronde then
			local h, sommet, dent = M.hauteur(g, t)
			local base = g.haut + 0.5
			pieces[#pieces + 1] = { g = g, i = i, h = h, base = base, sommet = sommet, dent = dent, t = t }
			local x0, z0, x1, z1 = M.bords(g, t)
			bb = { min(bb[1], x0 + 0.5), min(bb[2], g.haut + 1), min(bb[3], z0 + 0.5), max(bb[4], x1 - 0.5),
				max(bb[5], g.haut + 2 + floor(sommet)), max(bb[6], z1 - 0.5) }
		end
	end
	for _, l in ipairs(lucarnes or {}) do
		local g = l.g
		l.base = g.haut + 2.5 -- deux rangées de mur sous le petit toit
		pieces[#pieces + 1] = { lucarne = l, g = g, base = l.base, sommet = 3 }
	end
	if #pieces == 0 then return nil end
	-- repère d'une lucarne : a en travers, b en profondeur depuis le nu du mur
	local function ab(l, x, z)
		local cx, cz = l.x, l.z
		if l.facade == "sud" then return x - cx, z - cz elseif l.facade == "nord" then return cx - x, cz - z
		elseif l.facade == "est" then return z - cz, cx - x end
		return cz - z, x - cx
	end
	local function dans_les_murs(g, x, z) return x > g.x0 - 0.5 and x < g.x1 + 0.5 and z > g.z0 - 0.5
		and z < g.z1 + 0.5 end
	-- la pièce dans laquelle tombe un point, ou nil
	local function piece_de(x, y, z)
		local mieux
		for _, p in ipairs(pieces) do
			if p.lucarne then
				local a, b = ab(p.lucarne, x, z)
				if b > -0.5 and b < 9 and dans_les_murs(p.g, x, z) then
					local s = min(a + 2.5, 2.5 - a)
					if s > 0 and y > p.base and y <= p.base + min(s, 2) + coupes.EPS then mieux = mieux or p
					elseif abs(a) < 1.5 and b > -0.5 and y <= p.base and y > p.g.haut + 0.5 then mieux = mieux or p end
				end
			else
				local h = p.h(x, z)
				if h and y <= p.base + h + coupes.EPS and (y >= p.base or dans_les_murs(p.g, x, z)) then return p end
			end
		end
		return mieux
	end
	local function dedans(x, y, z) return piece_de(x, y, z) ~= nil end
	-- une pièce habitée d'un autre volume : pas de toit dedans
	local function habite(x, y, z)
		for _, g in ipairs(vols) do
			if y <= g.haut and x >= g.x0 and x <= g.x1 and z >= g.z0 and z <= g.z1 then return true end
		end
		return false
	end
	local function role(x, y, z, q, autour)
		if habite(x, y, z) then return nil end
		local p = piece_de(x, y - 0.3, z) or piece_de(x, y, z) or pieces[1]
		if p.lucarne then
			local a, b = ab(p.lucarne, x, z)
			if y < p.base then
				if a == 0 and b == 0 then return y == p.g.haut + 2 and "verre" or "mur" end
				return b == 0 and "rive" or "mur"
			end
			if b == 0 then return q == "plein" and "mur" or "rive" end
			return "toit"
		end
		local g, t = p.g, p.t
		-- sous l'avant-toit d'un pignon, rien : on voit le mur
		if q == "plein" and not dans_les_murs(g, x, z) then return nil end
		local x0, z0, x1, z1 = M.bords(g, t)
		local sens = M.sens(g, t)
		local u, u0, u1 = x, x0, x1
		if sens == "z" then u, u0, u1 = z, z0, z1 end
		if p.dent then
			local au_mur = x == g.x0 or x == g.x1 or z == g.z0 or z == g.z1
			if q == "plein" and au_mur then return "mur" end
			if q == "plein" then -- le côté droit de la dent : du vitrage ; les joues entre deux files : du mur
				local vx, vz = sens == "x" and 1 or 0, sens == "x" and 0 or 1
				if autour(x + vx, y, z + vz) == "vide" then return "verre" end
				return "mur"
			end
			return "toit"
		end
		if q == "plein" and dans_les_murs(g, x, z) and (x == g.x0 or x == g.x1 or z == g.z0 or z == g.z1) then
			if t.type ~= "voute" then return "pignon" end
			-- les bouts d'une voûte sont vitrés ; ses longs côtés sont encore du toit
			if sens == "x" and (x == g.x0 or x == g.x1) or sens == "z" and (z == g.z0 or z == g.z1) then return "verre" end
		end
		if t.type == "voute" then
			local k = min(floor(u - u0), floor(u1 - u)) % 4 -- un arc aux deux bouts, puis tous les quatre blocs
			return (t.verriere and k ~= 0) and "verre" or (k == 0 and "rive" or "toit")
		end
		if (t.type == "deux_pans" or t.type == "demi_croupe") and (u < u0 + 1 or u > u1 - 1) then
			-- le petit pan d'une demi-croupe est un toit, pas une rive
			if t.type == "deux_pans" or y < p.base + floor((sens == "x" and z1 - z0 or x1 - x0) / 4) then return "rive" end
		end
		if t.verriere then return (floor(u - u0) % 3 == 0) and "rive" or "verre" end
		return "toit"
	end
	local courbe = false -- une voûte se double partout : ses coupes ne se touchent que par les arêtes
	for _, p in ipairs(pieces) do courbe = courbe or (p.t ~= nil and p.t.type == "voute") end
	local quoi = coupes.sculpter(c, bb, dedans, role, { etanche = courbe or JOURS })
	-- pignons : la case du mur sous la pente, même si le sculpteur ne la voyait pas ; puis le faîtage
	for _, p in ipairs(pieces) do
		if p.t and (p.t.type == "deux_pans" or p.t.type == "demi_croupe" or p.t.type == "voute" or p.t.type == "appentis"
				or p.dent) then
			local g = p.g
			for y = g.haut + 1, g.haut + 1 + floor(p.sommet) do
				for x = g.x0, g.x1 do
					for z = g.z0, g.z1, (x == g.x0 or x == g.x1) and 1 or max(1, g.z1 - g.z0) do
						if quoi(x, y, z) == "plein" and not habite(x, y, z) and not c.role(x, y, z) then
							local bout = M.sens(g, p.t) == "x" and (x == g.x0 or x == g.x1)
								or M.sens(g, p.t) == "z" and (z == g.z0 or z == g.z1)
							c.poser(x, y, z, p.t.type == "voute" and (bout and "verre" or "toit") or p.dent and "mur" or "pignon")
						end
					end
				end
			end
		end
		if p.t and not p.dent and p.t.type ~= "voute" and p.t.type ~= "dome" and p.t.type ~= "appentis" then
			M.faitage(c, p, quoi)
		end
	end
	return quoi
end

-- Faîtage : une demi-dalle d'accent sur le plat du sommet, un épi aux bouts.
function M.faitage(c, p, quoi)
	local x0, z0, x1, z1 = M.bords(p.g, p.t)
	local y = floor(p.base + p.sommet + 0.51)
	for x = x0 + 0.5, x1 - 0.5 do
		for z = z0 + 0.5, z1 - 0.5 do
			local h = p.h(x, z)
			if h and h >= p.sommet - 0.01 and quoi(x, y, z) == "vide" and not c.role(x, y, z)
					and c.role(x, y - 1, z) then
				c.poser(x, y, z, "rive@quart", 0)
			end
		end
	end
end

return M
