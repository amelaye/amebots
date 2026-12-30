-- Reconnaître un arbre sauvage (logique pure ; outil `abattre`, docs/SPEC.md §7.9). Un arbre : des troncs qui se
-- touchent, posés sur de la terre, avec un vrai feuillage. Une poutre, une colonne, une haie de jardin n'en sont pas :
-- les feuilles qu'un joueur ou un bot pose portent param2 = 1 (default.after_place_leaves), et un tronc posé par un bot
-- est au journal d'annulation.
local M = {}

M.TRONC_MAX = 40     -- plus gros : un géant, laissé debout
local FEUILLAGE = 4  -- feuilles naturelles au moins

local function cle(x, y, z) return x .. "," .. y .. "," .. z end
M.cle = cle

-- Groupes de troncs qui se touchent (même en diagonale), à partir d'une liste de positions ; ordre stable.
function M.groupes(troncs)
	local la, t = {}, {}
	for _, p in ipairs(troncs) do la[cle(p.x, p.y, p.z)] = p end
	for _, depart in ipairs(troncs) do
		if la[cle(depart.x, depart.y, depart.z)] then
			local g, i = { depart }, 1
			la[cle(depart.x, depart.y, depart.z)] = nil
			while g[i] do
				local p = g[i]
				for dx = -1, 1 do
					for dy = -1, 1 do
						for dz = -1, 1 do
							local k = cle(p.x + dx, p.y + dy, p.z + dz)
							if la[k] then g[#g + 1] = la[k]; la[k] = nil end
						end
					end
				end
				i = i + 1
			end
			t[#t + 1] = g
		end
	end
	return t
end

function M.pied(g)
	local b = g[1]
	for _, p in ipairs(g) do
		if p.y < b.y or (p.y == b.y and (p.x < b.x or (p.x == b.x and p.z < b.z))) then b = p end
	end
	return b
end

-- Ce groupe de troncs est-il un arbre sauvage ? lire(x, y, z) -> nom, param2 ; est = { feuille = f(nom), terre =
-- f(nom) } ; poses[cle] : blocs posés par un bot. Renvoie { base, troncs (du haut vers le bas), feuilles }, ou nil.
function M.arbre(g, lire, est, poses)
	if #g > M.TRONC_MAX then return nil end
	local base = M.pied(g)
	if not est.terre(lire(base.x, base.y - 1, base.z) or "") then return nil end
	local x0, x1, y1, z0, z1 = base.x, base.x, base.y, base.z, base.z
	for _, p in ipairs(g) do
		if poses[cle(p.x, p.y, p.z)] then return nil end
		x0, x1, y1 = math.min(x0, p.x), math.max(x1, p.x), math.max(y1, p.y)
		z0, z1 = math.min(z0, p.z), math.max(z1, p.z)
	end
	local feuilles = {}
	for y = base.y + 1, y1 + 2 do
		for x = x0 - 2, x1 + 2 do
			for z = z0 - 2, z1 + 2 do
				local nom, param2 = lire(x, y, z)
				if nom and est.feuille(nom) then
					if (param2 or 0) ~= 0 or poses[cle(x, y, z)] then return nil end -- un jardin : on n'y touche pas
					feuilles[#feuilles + 1] = { x = x, y = y, z = z }
				end
			end
		end
	end
	if #feuilles < FEUILLAGE then return nil end
	local troncs = {}
	for i, p in ipairs(g) do troncs[i] = p end
	table.sort(troncs, function(a, b)
		if a.y ~= b.y then return a.y > b.y end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	return { base = base, troncs = troncs, feuilles = feuilles, haut = y1 - base.y + 1 }
end

-- Le bambou (ethereal) : pas un tronc, mais du bois quand même (ses planchers font des blocs, du groupe wood). Coupé au
-- pied, il tombe tout entier (default.dig_up ; garde.verifier_colonne). Son serveur, 2026-12-30 : leur base est dans
-- une bambouseraie, et Sillon attendait qu'on lui apporte du bois.
M.TIGES = { ["ethereal:bamboo"] = true }
local TIGE_MIN = 3

-- Tiges sauvages parmi ces positions : d'un seul tenant, sur de la terre, aucune posée par un bot. Même forme qu'un
-- arbre (M.arbre), sans feuillage ; ordre stable.
function M.tiges(positions, lire, est, poses)
	local t = {}
	for _, p in ipairs(positions) do
		local nom = lire(p.x, p.y, p.z)
		if nom ~= lire(p.x, p.y - 1, p.z) and est.terre(lire(p.x, p.y - 1, p.z) or "") then
			local troncs, sauvage, y = {}, true, p.y
			while lire(p.x, y, p.z) == nom do
				table.insert(troncs, 1, { x = p.x, y = y, z = p.z })
				sauvage = sauvage and not poses[cle(p.x, y, p.z)]
				y = y + 1
			end
			if sauvage and #troncs >= TIGE_MIN and #troncs <= M.TRONC_MAX then
				t[#t + 1] = { base = { x = p.x, y = p.y, z = p.z }, troncs = troncs, feuilles = {}, haut = #troncs, tige = nom }
			end
		end
	end
	return t
end

-- La tronçonneuse de technic (technic/tools/chainsaw.lua) : à partir d'un tronc, elle prend de proche en proche, à
-- l'horizontale (8 voisins) et vers le haut, tout ce qui est tronc, feuille ou fruit, sans prévenir personne. Les mêmes
-- règles ici, pour savoir AVANT ce qu'elle prendra. cout(nom) -> charge dépensée, ou nil (elle s'arrête là) ;
-- param2 ~= 0 : posé à la main, elle ne le coupe pas (sauf réglage du serveur : naturel = false alors).
-- Renvoie { positions, cout, naturel, y1 (haut) }, ou nil si elle prendrait plus de `limite` blocs.
local VOISINS = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 1, 0, 1 }, { -1, 0, -1 }, { 1, 0, -1 },
	{ -1, 0, 1 }, { 0, 1, 0 } }
local RAYON, HAUTEUR = 11, 70

local function bornes(c, r1, r2) return math.floor((c - r1) / 16) * 16, math.floor((c + r2) / 16) * 16 + 15 end

function M.coupe(pos, lire, cout, sure, limite)
	local x0, x1 = bornes(pos.x, RAYON, RAYON) -- elle travaille par blocs de carte entiers
	local z0, z1 = bornes(pos.z, RAYON, RAYON)
	local _, haut = bornes(pos.y, 0, HAUTEUR)
	local r = { positions = {}, cout = 0, naturel = true, y1 = pos.y }
	local pile, vus = { pos }, { [cle(pos.x, pos.y, pos.z)] = true }
	while #pile > 0 do
		local p = table.remove(pile)
		local nom, param2 = lire(p.x, p.y, p.z)
		local c = nom and cout(nom)
		if c and (param2 or 0) ~= 0 then
			if sure then c = nil else r.naturel = false end
		end
		if c then
			r.positions[#r.positions + 1] = p
			if #r.positions > limite then return nil end
			r.cout, r.y1 = r.cout + c, math.max(r.y1, p.y)
			for _, v in ipairs(VOISINS) do
				local q = { x = p.x + v[1], y = p.y + v[2], z = p.z + v[3] }
				local k = cle(q.x, q.y, q.z)
				if not vus[k] and q.x >= x0 and q.x <= x1 and q.z >= z0 and q.z <= z1 and q.y <= haut then
					vus[k] = true
					pile[#pile + 1] = q
				end
			end
		end
	end
	return r
end

return M
