-- Tracé des câbles, fils et tubes (docs/OUTILS.md §6, `relier` ; jalon J9) : logique pure, testable sans moteur.
-- Plus court chemin (A*) de case en case, dans une boîte bornée ; un tronçon posé au sol coûte moins qu'un tronçon en
-- l'air. Deux réseaux ne se touchent jamais : une case qui toucherait un autre réseau est interdite. Le calcul se fait
-- d'un trait, dans un pas du serveur : chaque case n'est examinée qu'une fois, et la recherche va vers l'arrivée
-- (mesuré le 2026-12-23 : sans cela, un tracé impossible figeait le serveur pendant des dizaines de secondes).
local M = {}

M.LONGUEUR_MAX = 48 -- tronçons par liaison (docs/OUTILS.md §6)
local CASES_MAX = 2500  -- cases regardées au plus par liaison
local MARGE = 8         -- la boîte de recherche dépasse les deux bouts d'autant, à l'horizontale
local MARGE_Y = 4
local EN_L_AIR = 3      -- coût d'un tronçon sans rien dessous ; au sol : 1

-- Une position en un nombre (16 bits par axe) : bien moins cher qu'un texte, relu des milliers de fois.
local function cle(p) return ((p.x + 32768) * 65536 + p.y + 32768) * 65536 + p.z + 32768 end
M.cle = cle

local function plus(p, v) return { x = p.x + v[1], y = p.y + v[2], z = p.z + v[3] } end
M.plus = plus

-- File de priorité (tas binaire) ; à coût égal, l'ordre d'arrivée : le même tracé à chaque fois.
local function tas()
	local t, n, ordre = {}, 0, 0
	local function avant(a, b) return a.c < b.c or (a.c == b.c and a.o < b.o) end
	return {
		ajouter = function(c, p)
			ordre, n = ordre + 1, n + 1
			local e, i = { c = c, o = ordre, p = p }, n
			while i > 1 do
				local h = math.floor(i / 2)
				if not avant(e, t[h]) then break end
				t[i], i = t[h], h
			end
			t[i] = e
		end,
		prendre = function()
			if n == 0 then return nil end
			local tete, e = t[1], t[n]
			t[n], n = nil, n - 1
			if n > 0 then
				local i = 1
				while true do
					local f = 2 * i
					if f > n then break end
					if f < n and avant(t[f + 1], t[f]) then f = f + 1 end
					if not avant(t[f], e) then break end
					t[i], i = t[f], f
				end
				t[i] = e
			end
			return tete
		end,
	}
end

-- o = { depuis = { positions où poser le premier tronçon, ou tronçons déjà là }, deja = { [clé] = true : tronçons déjà
--   là, gratuits }, but = function(p) -> vrai si un tronçon en p touche l'arrivée, libre = function(p) -> la case peut
--   recevoir un tronçon de ce réseau, sol = function(p) -> quelque chose porte cette case, voisins = { … },
--   vers = position de l'arrivée (pour chercher dans la bonne direction), virage = ce que coûte un coude (moins de 2),
--   longueur, cases, marge, marge_y : au lieu des limites ordinaires (un tube sous toute une ville) }
-- Renvoie la liste des NOUVEAUX tronçons, du départ à l'arrivée (vide si un tronçon déjà là touche l'arrivée), ou nil,
-- raison.
function M.chemin(o)
	local file, cout, avant, long, deja = tas(), {}, {}, {}, o.deja or {}
	local vers = o.vers or o.depuis[1]
	local longueur, cases = o.longueur or M.LONGUEUR_MAX, o.cases or CASES_MAX
	local marge, marge_y = o.marge or MARGE, o.marge_y or MARGE_Y
	local x0, x1, y0, y1, z0, z1 = vers.x, vers.x, vers.y, vers.y, vers.z, vers.z
	for _, p in ipairs(o.depuis) do
		x0, x1 = math.min(x0, p.x), math.max(x1, p.x)
		y0, y1 = math.min(y0, p.y), math.max(y1, p.y)
		z0, z1 = math.min(z0, p.z), math.max(z1, p.z)
	end
	local prix = {} -- ce que coûte un tronçon dans cette case, ou faux : examinée une fois
	local function prix_de(p, k)
		if prix[k] == nil then
			local dedans = p.x >= x0 - marge and p.x <= x1 + marge and p.z >= z0 - marge and p.z <= z1 + marge
				and p.y >= y0 - marge_y and p.y <= y1 + marge_y
			prix[k] = dedans and o.libre(p) and (o.sol(p) and 1 or EN_L_AIR)
		end
		return prix[k]
	end
	-- au moins un tronçon par bloc à l'horizontale, moins celui qui touche l'arrivée
	local function reste(p)
		if not o.vers then return 0 end
		return math.max(0, math.abs(p.x - vers.x) + math.abs(p.z - vers.z) - 2)
	end
	for _, p in ipairs(o.depuis) do
		local k = cle(p)
		local c = deja[k] and 0 or prix_de(p, k)
		if not cout[k] and c then
			cout[k], long[k] = c, deja[k] and 0 or 1
			file.ajouter(c + reste(p), p)
		end
	end
	if not next(cout) then return nil, "aucune case libre à côté du départ" end
	local fini, vues = {}, 0
	while true do
		local e = file.prendre()
		if not e then return nil, "aucun passage libre" end
		local p, k = e.p, cle(e.p)
		if not fini[k] then
			fini[k], vues = true, vues + 1
			if o.but(p) then
				local t = {}
				while p do
					if not deja[cle(p)] then table.insert(t, 1, p) end
					p = avant[cle(p)]
				end
				return t
			end
			if vues > cases then return nil, "aucun passage trouvé" end
			if long[k] < longueur then
				for _, v in ipairs(o.voisins) do
					local q = plus(p, v)
					local kq = cle(q)
					local prix_q = not fini[kq] and not deja[kq] and prix_de(q, kq)
					if prix_q then
						local a, c = o.virage and avant[k], cout[k] + prix_q
						if a and (p.x - a.x ~= v[1] or p.y - a.y ~= v[2] or p.z - a.z ~= v[3]) then c = c + o.virage end
						if not cout[kq] or c < cout[kq] then
							cout[kq], avant[kq], long[kq] = c, p, long[k] + 1
							file.ajouter(c + reste(q), q)
						end
					end
				end
			end
		end
	end
end

-- Tronçons déjà posés qui tiennent à cette position : { [clé] = position }, au plus `max`.
-- est(p) -> vrai si un tronçon de ce type est en p.
function M.suivre(depart, voisins, est, max)
	local t, file, n = {}, {}, 0
	for _, p in ipairs(depart) do
		if est(p) and not t[cle(p)] then t[cle(p)], file[#file + 1], n = p, p, n + 1 end
	end
	local i = 1
	while file[i] and n < max do
		for _, v in ipairs(voisins) do
			local q = plus(file[i], v)
			if not t[cle(q)] and est(q) then t[cle(q)], file[#file + 1], n = q, q, n + 1 end
		end
		i = i + 1
	end
	return t
end

return M
