-- Travaux de mine (docs/OUTILS.md §8, docs/SPEC.md §10.6 ; jalon J7) : logique pure, testable sans moteur.
-- Escaliers (droit, en colimaçon), galeries et leurs torches, prospection de ce qui est VISIBLE (jamais à travers la
-- roche), éclairage. Les programmes sont des listes d'étapes pour corps/taches.lua : { op = "miner", pos, depuis } —
-- le bloc est creusé avec un vrai outil, en vrai temps, après avoir bouché lave et eau voisines — et
-- { op = "placer", pos, nom, param2, depuis } pour les torches. Jamais de puits sous les pieds du bot.
local M = {}

M.DIRECTIONS = { nord = { 0, 1 }, sud = { 0, -1 }, est = { 1, 0 }, ouest = { -1, 0 } }
M.SECTIONS = { ["1x2"] = { 1, 2 }, ["2x2"] = { 2, 2 }, ["2x3"] = { 2, 3 }, ["3x3"] = { 3, 3 } }
M.LONGUEUR_MAX = 32  -- blocs d'une galerie par appel
M.MARCHES_MAX = 32   -- marches d'un escalier par appel
M.TORCHE_PAS = 8     -- une torche tous les 8 blocs
M.COLIMACON_COTE = 2 -- marches avant de tourner (colimaçon de 3 × 3 autour d'un pilier)
M.TORCHE = "default:torch"
M.SOL = 1            -- wallmounted : torche posée sur le sol (y−)

local function v(x, y, z) return { x = x, y = y, z = z } end
local function droite(d) return { d[2], -d[1] } end -- vue de dos : nord -> est

-- Escalier qui descend d'un bloc par marche, du point de départ (les pieds du bot) jusqu'à y_cible (32 marches au
-- plus). Chaque marche dégage 3 blocs de haut (on passe debout de la marche du dessus à celle du dessous). Droit :
-- tout droit dans la direction ; colimaçon : tourne à droite toutes les 2 marches, autour d'un pilier.
-- Renvoie { etapes, chemin (les marches, de haut en bas) } ou nil, raison.
function M.escalier(depart, direction, y_cible, type)
	local d = M.DIRECTIONS[direction]
	if not d then return nil, "direction inconnue" end
	local n = depart.y - y_cible
	if n < 1 then return nil, "la cible n'est pas plus bas" end
	n = math.min(n, M.MARCHES_MAX)
	local etapes, chemin = {}, { v(depart.x, depart.y, depart.z) }
	local x, z = depart.x, depart.z
	for k = 1, n do
		if type == "colimacon" and k > 1 and (k - 1) % M.COLIMACON_COTE == 0 then d = droite(d) end
		local avant = v(x, depart.y - (k - 1), z)
		x, z = x + d[1], z + d[2]
		local y = depart.y - k
		for h = 2, 0, -1 do -- du haut vers le bas : le gravier du plafond tombe dans le vide, pas sur le bot
			etapes[#etapes + 1] = { op = "miner", pos = v(x, y + h, z), depuis = avant }
		end
		chemin[#chemin + 1] = v(x, y, z)
	end
	-- descendre sur la dernière marche (creusée depuis celle du dessus : constaté par l'itest, le bot restait une
	-- marche trop haut et sa galerie partait sans sol)
	local bas = chemin[#chemin]
	etapes[#etapes + 1] = { op = "passer", pos = bas, depuis = bas }
	return { etapes = etapes, chemin = chemin }
end

-- Escalier qui monte d'un bloc par marche, tout droit, jusqu'à y_cible (MARCHES_MAX au plus), quand celui par où il est
-- venu est coupé. Chaque marche dégage au-dessus de sa tête, puis devant ; dans le vide, un pavé où poser le pied.
function M.montee(depart, direction, y_cible)
	local d = M.DIRECTIONS[direction]
	local n = math.min(y_cible - depart.y, M.MARCHES_MAX)
	if not d or n < 1 then return nil, "la surface n'est pas plus haut" end
	local etapes, x, y, z = {}, depart.x, depart.y, depart.z
	for _ = 1, n do
		local ici, nx, nz = v(x, y, z), x + d[1], z + d[2]
		for _, p in ipairs({ v(x, y + 2, z), v(nx, y + 3, nz), v(nx, y + 2, nz), v(nx, y + 1, nz) }) do
			etapes[#etapes + 1] = { op = "miner", pos = p, depuis = ici }
		end
		etapes[#etapes + 1] = { op = "placer", pos = v(nx, y, nz), nom = "default:cobble", facultatif = true, appui = true }
		x, y, z = nx, y + 1, nz
		etapes[#etapes + 1] = { op = "passer", pos = v(x, y, z), depuis = v(x, y, z) }
	end
	return { etapes = etapes, haut = v(x, y, z) }
end

-- Galerie horizontale depuis les pieds du bot, dans une direction, d'une section (largeur × hauteur ; largeur 2 :
-- vers la droite, 3 : centrée), avec une torche sur le sol tous les 8 blocs (dans la colonne de droite si elle
-- existe, pour laisser le milieu libre). Renvoie { etapes, torches } ou nil, raison.
function M.galerie(depart, direction, longueur, section)
	local d = M.DIRECTIONS[direction]
	local s = M.SECTIONS[section or "1x2"]
	if not d then return nil, "direction inconnue" end
	if not s then return nil, "section inconnue" end
	longueur = math.max(1, math.min(M.LONGUEUR_MAX, math.floor(longueur or 1)))
	local r = droite(d)
	local cotes = s[1] == 1 and { 0 } or s[1] == 2 and { 0, 1 } or { -1, 0, 1 }
	local etapes, torches = {}, {}
	for k = 1, longueur do
		local cx, cz = depart.x + k * d[1], depart.z + k * d[2]
		local depuis = v(depart.x + (k - 1) * d[1], depart.y, depart.z + (k - 1) * d[2])
		for h = s[2] - 1, 0, -1 do
			for _, c in ipairs(cotes) do
				etapes[#etapes + 1] = { op = "miner", pos = v(cx + c * r[1], depart.y + h, cz + c * r[2]), depuis = depuis }
			end
		end
		if k % M.TORCHE_PAS == 0 then
			local c = cotes[#cotes]
			local p = v(cx + c * r[1], depart.y, cz + c * r[2])
			torches[#torches + 1] = p
			etapes[#etapes + 1] = { op = "placer", pos = p, nom = M.TORCHE, param2 = M.SOL, depuis = depuis,
				facultatif = true }
		end
	end
	return { etapes = etapes, torches = torches }
end

-- Visible : au moins une face touche l'air (ou un liquide, ou un bloc qu'on traverse). Rien d'autre n'est montré :
-- pas de vision à travers la roche (SPEC §10.6).
local FACES = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
M.FACES = FACES

function M.expose(p, traversable)
	for _, f in ipairs(FACES) do
		if traversable(v(p.x + f[1], p.y + f[2], p.z + f[3])) then return true end
	end
	return false
end

-- Voit-on ce bloc depuis `oeil` ? Le regard doit atteindre, en ligne droite et sans traverser la roche, le vide devant
-- une de ses faces : toucher l'air d'une grotte fermée ne suffit pas (constaté le 2026-12-22 : un diamant enfoui
-- était « vu » depuis la galerie).
function M.en_vue(oeil, p, traversable)
	for _, f in ipairs(FACES) do
		local but = v(p.x + 0.6 * f[1], p.y + 0.6 * f[2], p.z + 0.6 * f[3]) -- juste devant la face
		local dx, dy, dz = but.x - oeil.x, but.y - oeil.y, but.z - oeil.z
		local devant = dx * f[1] + dy * f[2] + dz * f[3] <= 0 -- la face est tournée vers l'oeil
		if devant and traversable(v(p.x + f[1], p.y + f[2], p.z + f[3])) then
			local pas = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy + dz * dz) * 5))
			local libre = true
			for i = 1, pas do
				local k = i / pas
				local q = v(math.floor(oeil.x + dx * k + 0.5), math.floor(oeil.y + dy * k + 0.5),
					math.floor(oeil.z + dz * k + 0.5))
				if not traversable(q) then libre = false; break end
			end
			if libre then return true end
		end
	end
	return false
end

-- Minerais visibles depuis un point (cube de rayon r, 8 au plus) : lire(pos) -> nom ; minerai(nom) -> vrai ;
-- traversable(pos) -> vrai si on voit à travers (air…). Renvoie { [nom] = { n, plus_proche, distance } } trié par
-- distance au plus proche.
function M.visibles(centre, rayon, lire, minerai, traversable)
	rayon = math.max(1, math.min(8, math.floor(rayon or 6)))
	local t = {}
	for x = centre.x - rayon, centre.x + rayon do
		for y = centre.y - rayon, centre.y + rayon do
			for z = centre.z - rayon, centre.z + rayon do
				local p = v(x, y, z)
				local nom = lire(p)
				if nom and minerai(nom) and M.en_vue(centre, p, traversable) then
					local d = math.sqrt((x - centre.x) ^ 2 + (y - centre.y) ^ 2 + (z - centre.z) ^ 2)
					local e = t[nom]
					if not e then e = { nom = nom, n = 0, distance = math.huge }; t[nom] = e end
					e.n = e.n + 1
					if d < e.distance or (d == e.distance and (p.x .. "," .. p.y .. "," .. p.z) <
							(e.plus_proche.x .. "," .. e.plus_proche.y .. "," .. e.plus_proche.z)) then
						e.distance, e.plus_proche = d, p
					end
				end
			end
		end
	end
	local liste = {}
	for _, e in pairs(t) do liste[#liste + 1] = e end
	table.sort(liste, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.nom < b.nom
	end)
	return liste
end

-- Où poser des torches pour éclairer autour d'un point (rayon 8) : cases d'air posées sur un sol solide, trop
-- sombres (lumiere(pos) < 7), à 6 blocs au moins les unes des autres et des lumières déjà là ; 6 au plus, de la plus
-- proche à la plus lointaine. sol(pos) -> vrai si on peut y poser une torche ; lumiere(pos) -> 0..15.
function M.eclairage(centre, lire, sol, lumiere, max)
	local candidats = {}
	for x = centre.x - 8, centre.x + 8 do
		for y = centre.y - 3, centre.y + 3 do
			for z = centre.z - 8, centre.z + 8 do
				local p = v(x, y, z)
				if lire(p) == "air" and sol(v(x, y - 1, z)) and (lumiere(p) or 0) < 7 then
					candidats[#candidats + 1] = { p = p, d = (x - centre.x) ^ 2 + (y - centre.y) ^ 2 + (z - centre.z) ^ 2 }
				end
			end
		end
	end
	table.sort(candidats, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.p.x ~= b.p.x then return a.p.x < b.p.x end
		if a.p.y ~= b.p.y then return a.p.y < b.p.y end
		return a.p.z < b.p.z
	end)
	local choisis = {}
	for _, c in ipairs(candidats) do
		local loin = true
		for _, q in ipairs(choisis) do
			if (c.p.x - q.x) ^ 2 + (c.p.y - q.y) ^ 2 + (c.p.z - q.z) ^ 2 < 36 then loin = false; break end
		end
		if loin then
			choisis[#choisis + 1] = c.p
			if #choisis >= (max or 6) then break end
		end
	end
	return choisis
end

return M
