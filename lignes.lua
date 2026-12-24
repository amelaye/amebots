-- Compilateur des lignes de train du Chef (docs/OUTILS.md §7, jalon J10) : logique pure, testable sans moteur.
-- De deux gares, il tire un tracé : chaque rail (nœud et orientation), son ballast, ses remblais, ponts et tunnels,
-- les deux gares, et le couloir à ouvrir. Faits lus dans advtrains (helpers.lua, track_reg_helper.lua) :
-- seize directions ; un rail droit suit la sienne, une courbe tourne d'un seizième de tour ; une pente prend trois
-- rails pour un bloc, et seulement dans les quatre directions franches. monde : { sol(x, z) -> y du sol ou du dessus
-- de l'eau, vrai si c'est de l'eau, vrai si c'est bâti ; lire(x, y, z) -> nom ; vide(nom) ; naturel(nom) ; plein(nom)
-- }.
local M = {}

M.POSEUR, M.POSEUR_PENTE = "advtrains:dtrack_placer", "advtrains:dtrack_slopeplacer"
M.GARE = 24          -- rails droits et plats d'une gare
M.QUAI = { 4, 19 }   -- rails de la gare bordés par le quai, comptés depuis le bout de la ligne
M.HAUTEUR = 4        -- cases libres au-dessus du ballast, rail compris
M.PONT_MAX = 8       -- du sol au ballast : plus haut, il ne pourrait pas monter les piles
M.EAU = 4            -- du dessus de l'eau au rail : deux cases libres pour les bateaux, le tablier, le rail
M.PILE = 8           -- rails entre deux piles d'un pont
M.VITESSES = { 4, 10 }
M.CROISEMENT = 26    -- rails droits de la voie de croisement : le plus long train, et de quoi freiner
M.ECART = 4          -- blocs entre elle et la voie principale
local INFINI = math.huge

-- Matériaux des ouvrages, par style.
M.STYLES = {
	pierre = { ballast = "default:gravel", remblai = "default:cobble", tablier = "default:stonebrick",
		pile = "default:stonebrick", parapet = "stairs:slab_stonebrick" },
	bois = { ballast = "default:gravel", remblai = "default:cobble", tablier = "default:wood",
		pile = "default:tree", parapet = "default:fence_wood" },
}

-- Directions d'advtrains : 0 = nord (+z), 4 = est (+x), 8 = sud, 12 = ouest.
M.DIRS = { [0] = { 0, 1 }, { 1, 2 }, { 1, 1 }, { 2, 1 }, { 1, 0 }, { 2, -1 }, { 1, -1 }, { 1, -2 }, { 0, -1 },
	{ -1, -2 }, { -1, -1 }, { -2, -1 }, { -1, 0 }, { -2, 1 }, { -1, 1 }, { -1, 2 } }
local ROTATIONS = { [0] = "", "_30", "_45", "_60" }

local function cle(x, z) return x .. "," .. z end
function M.cle(p) return p.x .. "," .. p.y .. "," .. p.z end

-- Rail droit : prefixe .. « _st », sa première extrémité tournée vers cap (0 à 15).
function M.droit(prefixe, cap)
	return prefixe .. "_st" .. ROTATIONS[cap % 4], math.floor(cap / 4)
end

-- Le rail qu'il faut pour entrer dans la direction a et sortir dans la direction b.
function M.rail(a, b)
	if a == b then return M.droit("advtrains:dtrack", a % 8) end
	local k = (b - a) % 16 == 1 and b or (a + 8) % 16
	return "advtrains:dtrack_cr" .. ROTATIONS[k % 4], math.floor(k / 4)
end

-- Tracés possibles --------------------------------------------------------------------------------
-- commandes : { droit = n } ou { vers = ±1, pas = seizièmes de tour, large = rails droits entre deux }.
-- Renvoie les rails { x, z, a (direction d'arrivée), b (de départ) }, et le point qui suit le dernier.
local function parcourir(x, z, cap, commandes)
	local t = {}
	local function rail(b)
		t[#t + 1] = { x = x, z = z, a = cap, b = b }
		cap, x, z = b, x + M.DIRS[b][1], z + M.DIRS[b][2]
	end
	for _, c in ipairs(commandes) do
		for _ = 1, c.droit or 0 do rail(cap) end
		for i = 1, c.pas or 0 do
			rail((cap + c.vers) % 16)
			for _ = 1, i < c.pas and c.large or 0 do rail(cap) end
		end
	end
	return t, x, z
end
M.parcourir = parcourir

-- Chemin de A à B qui part dans la direction `cap`, avec ces virages et ces morceaux droits à répartir. forme :
-- « esse » (deux virages opposés), « angle » (un quart de tour), « zigzag » (deux quarts de tour). part : où tourner.
-- Repère local : u devant, v à droite.
local function tracer(A, B, cap, forme, part)
	local du, dv = M.DIRS[cap], M.DIRS[(cap + 4) % 16]
	local dx, dz = B.x - A.x, B.z - A.z
	local u, v = dx * du[1] + dz * du[2], dx * dv[1] + dz * dv[2]
	local cote = v >= 0 and 1 or -1
	v = v * cote
	if u < 0 then return nil end
	local function mesurer(commandes) -- ce que prennent les virages, dans le repère local
		local _, x, z = parcourir(0, 0, cap, commandes)
		return x * du[1] + z * du[2], (x * dv[1] + z * dv[2]) * cote
	end
	local commandes
	if forme == "esse" then
		if v == 0 then
			commandes = { { droit = u + 1 } }
		else
			local pas = v >= 8 and 2 or 1
			local milieu = { { vers = cote, pas = pas }, { droit = 0 }, { vers = -cote, pas = pas } }
			local _, pris = mesurer(milieu)
			milieu[2].droit = v - pris
			if v < pris then return nil end
			local long = mesurer(milieu)
			local reste = u + 1 - long - 2 * M.GARE
			if reste < 0 then return nil end
			local avant = math.floor(reste * part)
			commandes = { { droit = M.GARE + avant }, milieu[1], milieu[2], milieu[3],
				{ droit = M.GARE + reste - avant } }
		end
	elseif forme == "angle" then
		local virage = { vers = cote, pas = 4, large = 1 }
		local pu, pv = mesurer({ virage })
		local a, b = u - pu, v + 1 - pv
		if v == 0 or a < M.GARE or b < M.GARE then return nil end
		commandes = { { droit = a }, virage, { droit = b } }
	else
		local v1, v2 = { vers = cote, pas = 4, large = 1 }, { vers = -cote, pas = 4, large = 1 }
		local pu, pv = mesurer({ v1, v2 })
		local reste = u + 1 - pu - 2 * M.GARE
		if reste < 0 or v < pv then return nil end
		local avant = math.floor(reste * part)
		commandes = { { droit = M.GARE + avant }, v1, { droit = v - pv }, v2, { droit = M.GARE + reste - avant } }
	end
	local t = parcourir(A.x, A.z, cap, commandes)
	if t[#t].x ~= B.x or t[#t].z ~= B.z then return nil end
	return t
end

-- Tous les tracés à essayer de A à B, dans un ordre fixe.
function M.candidats(A, B, longueur_max)
	local t, vus = {}, {}
	local caps = { B.x >= A.x and 4 or 12, B.z >= A.z and 0 or 8 }
	if math.abs(B.z - A.z) > math.abs(B.x - A.x) then caps = { caps[2], caps[1] } end
	local trop_long = false
	for _, essai in ipairs({ { "esse", 0.5 }, { "angle", 0 }, { "esse", 0.15 }, { "esse", 0.85 }, { "zigzag", 0.5 },
			{ "zigzag", 0.15 }, { "zigzag", 0.85 } }) do
		for _, cap in ipairs(caps) do
			local rails = tracer(A, B, cap, essai[1], essai[2])
			if rails and #rails >= 2 * M.GARE then
				local signature = {}
				for i, r in ipairs(rails) do signature[i] = cle(r.x, r.z) end
				signature = table.concat(signature, ";")
				if #rails > longueur_max then trop_long = true
				elseif not vus[signature] then
					vus[signature] = true
					t[#t + 1] = rails
				end
			end
		end
	end
	return t, trop_long and "trop long" or "trop court"
end

-- Voie de croisement ------------------------------------------------------------------------------
-- Une seconde voie, à gauche, sur un morceau droit de la ligne : deux trains s'y croisent. Ses deux aiguillages ne
-- bougent jamais : un train qui arrive par le talon passe toujours (advtrains, conn_map), et par la pointe chaque sens
-- a sa voie, tout droit à l'aller, par la voie de croisement au retour.
local SAUT = 2 * M.ECART            -- rails de la voie principale le long d'une branche oblique
local LONG = 2 * SAUT + M.CROISEMENT + 1

local function voie_de_croisement(rails, de)
	local r, cap = rails[de], (rails[de].a + 15) % 16
	return parcourir(r.x + M.DIRS[cap][1], r.z + M.DIRS[cap][2], cap, { { droit = M.ECART - 1 }, { vers = 1, pas = 1 },
		{ droit = M.CROISEMENT }, { vers = 1, pas = 1 }, { droit = M.ECART - 1 } })
end

-- Où la mettre : droit, à peu près plat, ni eau ni construction, au plus près du milieu. Renvoie { de, a (rangs des
-- deux aiguillages), rails }, ou nil.
function M.croisement(rails, monde)
	local n, mieux = #rails, nil
	for de = M.GARE + 4, n - M.GARE - 3 - LONG do
		local ok = true
		for i = de - 1, de + LONG + 1 do
			ok = ok and rails[i].a == rails[i].b and rails[i].a == rails[de].a and rails[de].a % 4 == 0
		end
		local autre = ok and voie_de_croisement(rails, de)
		local bas, haut = INFINI, -INFINI
		local function voir(r)
			local g, eau, bati = monde.sol(r.x, r.z)
			if not g or eau or bati then ok = false else bas, haut = math.min(bas, g), math.max(haut, g) end
		end
		for i = de, ok and de + LONG or 0 do voir(rails[i]) end
		for _, r in ipairs(ok and autre or {}) do voir(r) end
		if ok and haut - bas <= 2 then
			local note = math.abs(de + LONG / 2 - n / 2) + 12 * (haut - bas)
			if not mieux or note < mieux.note then mieux = { note = note, de = de, a = de + LONG, rails = autre } end
		end
	end
	return mieux
end

-- Les deux aiguillages : { i, nom, param2, etat }. L'état est celui qu'ils gardent.
function M.aiguillages(plan)
	local c = plan.evitement
	if not c then return {} end
	local cap = plan.rails[c.de].a
	return { { i = c.de, nom = "advtrains:dtrack_swlst", param2 = (cap + 8) % 16 / 4, etat = "st" },
		{ i = c.a, nom = "advtrains:dtrack_swrcr", param2 = cap / 4, etat = "cr" } }
end

-- Les tronçons où un seul train passe à la fois : { ["x,y,z"] = "depart" | "droite" | "evitement" | "arrivee" }. Près
-- des aiguillages, les deux voies sont trop proches pour deux trains : ces rails-là comptent avec le bout de la ligne.
function M.troncons(plan)
	local t, c = {}, plan.evitement
	local marge = 2 * (M.ECART - 1)
	for i, r in ipairs(plan.rails) do
		t[M.cle(r)] = i <= c.de + marge and "depart" or i >= c.a - marge and "arrivee" or "droite"
	end
	for i, r in ipairs(c.rails) do
		t[M.cle(r)] = i < M.ECART - 1 and "depart" or i > #c.rails - M.ECART + 2 and "arrivee" or "evitement"
	end
	return t
end

-- Qui doit attendre ? trains : { { touche = { [tronçon] = vrai }, vers = tronçon où il va entrer, ou nil } }, dans un
-- ordre fixe. Renvoie { [rang] = vrai } pour ceux qui attendent : le tronçon d'après est pris.
function M.attentes(trains)
	local pris, attend = {}, {}
	for k, x in ipairs(trains) do for b in pairs(x.touche) do pris[b] = pris[b] or k end end
	for k, x in ipairs(trains) do
		if x.vers and not x.touche[x.vers] then
			if pris[x.vers] and pris[x.vers] ~= k then attend[k] = true else pris[x.vers] = k end
		end
	end
	return attend
end

-- Profil : à quelle hauteur passe chaque rail -----------------------------------------------------
local function cout(s, y) -- s : { g (sol ou eau), eau }
	if s.eau then
		local h = y - s.g - M.EAU
		return h < 0 and INFINI or 2 + 0.2 * h
	end
	local d = y - 1 - s.g
	if d == 0 then return 0 end
	if d > 0 then return d > M.PONT_MAX and INFINI or d <= 2 and 1.2 * d or 3 + 0.5 * d end
	return d >= -3 and -1.5 * d or 7
end

local PENTE = 1.5 -- une pente coûte un peu : la ligne ne tremble pas à chaque motte

-- Donne à chaque rail son niveau y et sa pente (1 monte, -1 descend, rang 1 à 3). Le moins cher, de proche en proche.
-- Renvoie le coût, ou nil, raison.
-- croisement (facultatif) : aucune pente le long de cette voie, qui prend le niveau de la principale.
function M.profil(rails, monde, croisement)
	local n, sols = #rails, {}
	local bas, haut = INFINI, -INFINI
	for i, r in ipairs(rails) do
		local g, eau, bati = monde.sol(r.x, r.z)
		if not g then return nil, "carte" end
		if bati then return nil, "bati" end
		sols[i] = { g = g, eau = eau }
		bas, haut = math.min(bas, g + 1), math.max(haut, g + (eau and M.EAU or 1))
	end
	local function en_pente(i)
		if croisement and i >= croisement.de - 1 and i <= croisement.a + 1 then return false end
		return i > M.GARE and i <= n - M.GARE and rails[i].a == rails[i].b and rails[i].a % 4 == 0
	end
	local F, D = {}, {}
	for i = 0, n do F[i], D[i] = {}, {} end
	for y = bas, haut do F[0][y] = 0 end
	local function mieux(i, y, c, de)
		if c < (F[i][y] or INFINI) then F[i][y], D[i][y] = c, de end
	end
	for i = 0, n - 1 do
		local pentes = i + 3 <= n and en_pente(i + 1) and en_pente(i + 2) and en_pente(i + 3)
		for y = bas, haut do
			local f = F[i][y]
			if f then
				mieux(i + 1, y, f + cout(sols[i + 1], y), 0)
				for _, s in ipairs(pentes and { 1, -1 } or {}) do
					local niveau = s == 1 and y or y - 1 -- les trois rails d'une pente sont à son niveau bas
					if niveau >= bas and y + s <= haut then
						mieux(i + 3, y + s, f + PENTE + cout(sols[i + 1], niveau) + cout(sols[i + 2], niveau)
							+ cout(sols[i + 3], niveau), s)
					end
				end
			end
		end
	end
	local fin
	for y = bas, haut do if F[n][y] and (not fin or F[n][y] < F[n][fin]) then fin = y end end
	if not fin then return nil, "relief" end
	local total, i, y = F[n][fin], n, fin
	while i > 0 do
		local s = D[i][y]
		if s == 0 then
			rails[i].y, i = y, i - 1
		else
			local niveau = s == 1 and y - 1 or y
			for k = 0, 2 do rails[i - k].y, rails[i - k].pente, rails[i - k].rang = niveau, s, 3 - k end
			i, y = i - 3, y - s
		end
	end
	for k, r in ipairs(rails) do r.g, r.eau = sols[k].g, sols[k].eau end
	for _, r in ipairs(croisement and croisement.rails or {}) do
		r.y, r.g, r.eau = rails[croisement.de].y, monde.sol(r.x, r.z)
	end
	return total + 0.05 * n
end

-- Le nœud de chaque rail, une fois le profil connu.
function M.noeud(r)
	if not r.pente then return M.rail(r.a, r.b) end
	local monte = r.pente == 1 and r.a or (r.a + 8) % 16
	return "advtrains:dtrack_vst3" .. (r.pente == 1 and r.rang or 4 - r.rang), monte / 4
end

-- Ouvrages ----------------------------------------------------------------------------------------
-- Colonnes autour de la voie : { x, z, i (rail le plus proche), d (écart à la voie, 0 à 2) }. Les rails d'une courbe
-- sautent une case : le milieu de chaque saut compte aussi. À écart égal, le rail en face (sinon l'entrée d'un tunnel
-- ouvrirait la montagne jusqu'au ciel).
local function colonnes(rails)
	local t, par = {}, {}
	local function toucher(x, z, i, large)
		for dx = -2, 2 do for dz = -2, 2 do
			local d, e = math.max(math.abs(dx), math.abs(dz)), dx * dx + dz * dz
			if d == 0 or large then
				local k = cle(x + dx, z + dz)
				local c = par[k]
				if not c then
					c = { x = x + dx, z = z + dz, i = i, d = d, e = e }
					par[k], t[#t + 1] = c, c
				elseif d < c.d or d == c.d and e < c.e then
					c.i, c.d, c.e = i, d, e
				end
			end
		end end
	end
	for i, r in ipairs(rails) do
		toucher(r.x, r.z, i, true)
		local s = M.DIRS[r.b]
		if i < #rails and math.abs(s[1]) + math.abs(s[2]) == 3 then
			toucher(r.x + (s[1] > 0 and math.floor or math.ceil)(s[1] / 2),
				r.z + (s[2] > 0 and math.floor or math.ceil)(s[2] / 2), i, false)
		end
	end
	return t
end

local function genre(r)
	if r.eau or r.y - 1 - r.g > 2 then return "pont" end
	return r.g >= r.y + M.HAUTEUR and "tunnel" or "terre"
end

-- Renvoie creuser { { i, x, z, y0, y1 } } et poser { { i, x, y, z, matériau } } ; ou nil, raison, { x, y, z, nom }.
-- Les rails du croisement comptent à la suite de ceux de la voie.
function M.ouvrages(rails, monde, croisement)
	local creuser, poser, tous = {}, {}, {}
	for i, r in ipairs(rails) do
		tous[i], r.genre = r, genre(r)
		if r.genre == "pont" and (i <= M.GARE or i > #rails - M.GARE) then return nil, "gare" end
		if croisement and i >= croisement.de and i <= croisement.a and r.genre ~= "terre" then return nil, "croisement" end
	end
	for _, r in ipairs(croisement and croisement.rails or {}) do
		tous[#tous + 1], r.genre = r, genre(r)
		if r.genre ~= "terre" then return nil, "croisement" end
	end
	-- un bloc à poser ; un tronc ou une souche y est peut-être (le sol se lit sous les arbres) : il se creuse d'abord
	local function porter(c, h, quoi)
		local la = monde.lire(c.x, h, c.z)
		if not la then return "carte" end
		if not monde.vide(la) then
			if not monde.naturel(la) then return "bati" end
			creuser[#creuser + 1] = { c.i, c.x, c.z, h, h }
		end
		poser[#poser + 1] = { c.i, c.x, h, c.z, quoi }
	end
	for _, c in ipairs(colonnes(tous)) do
		local non
		local r = tous[c.i]
		local y, g, eau, bati = r.y, monde.sol(c.x, c.z)
		if not g then return nil, "carte" end
		if bati and g >= y - 2 then return nil, "bati", { x = c.x, y = g, z = c.z, nom = monde.lire(c.x, g, c.z) } end
		-- le passage : trois cases de large dans un tunnel, cinq ailleurs ; une tranchée s'ouvre jusqu'au ciel
		local dessous = monde.lire(c.x, y - 2, c.z)
		if eau and c.d == 0 and r.genre ~= "pont" then return nil, "eau" end
		if c.d <= 1 or r.genre ~= "tunnel" then
			local haut = r.genre == "tunnel" and y + M.HAUTEUR - 1 or math.max(g, y + M.HAUTEUR - 1)
			local a, b
			for h = y, haut do
				local nom = monde.lire(c.x, h, c.z)
				if not nom then return nil, "carte" end
				if not monde.vide(nom) then
					if not monde.naturel(nom) then return nil, "bati", { x = c.x, y = h, z = c.z, nom = nom } end
					a, b = a or h, h
				end
			end
			if a then creuser[#creuser + 1] = { c.i, c.x, c.z, a, b } end
		end
		if r.genre == "pont" then
			if g < y - 1 or eau then
				non = porter(c, y - 1, "tablier")
				if c.d == 2 then poser[#poser + 1] = { c.i, c.x, y, c.z, "parapet" } end
			end
		elseif c.d == 0 then
			-- un lit de ballast à fleur de sol, une case de large ; un creux dessous : du remblai, qui ne tombe pas
			local creux = not (dessous and monde.plein(dessous))
			local quoi = creux and g < y - 2 and "ballast" or creux and "remblai" or "ballast"
			for h = g + 1, y - 2 do non = non or porter(c, h, "remblai") end
			non = non or porter(c, y - 1, quoi)
		elseif c.d == 1 and not eau and y - 1 - g <= 3 then
			for h = g + 1, y - 1 do non = non or porter(c, h, "remblai") end
		end
		if non then return nil, non, { x = c.x, y = y, z = c.z } end
	end
	-- aux deux bouts, le remblai descend en marches : sans elles, une gare perchée de deux blocs n'a aucun accès, ni pour
	-- les voyageurs ni pour lui (constaté le 2026-12-24 : descendu poser son quai, il ne pouvait plus remonter)
	for _, bout in ipairs({ 1, #rails }) do
		local r = rails[bout]
		local d, s = M.DIRS[r.a], bout == 1 and -1 or 1
		for cote = -1, 1 do
			for k = 2, M.COULOIR do
				local c = { i = bout, x = r.x + s * k * d[1] + cote * d[2], z = r.z + s * k * d[2] + cote * d[1] }
				local g, eau, bati = monde.sol(c.x, c.z)
				if not g or eau or bati or g >= r.y - k or g < r.y - k - 2 then break end
				for h = g + 1, r.y - k do
					local non = porter(c, h, "remblai")
					if non then return nil, non, { x = c.x, y = h, z = c.z } end
				end
			end
		end
	end
	-- les piles : une tous les huit rails, du tablier au sol ; dans l'eau, jusqu'à sa surface
	local depuis = 0
	for i, r in ipairs(rails) do
		depuis = r.genre == "pont" and depuis + 1 or 0
		if depuis % M.PILE == 1 then
			for h = r.g + 1, r.y - 2 do poser[#poser + 1] = { i, r.x, h, r.z, "pile" } end
		end
	end
	return creuser, poser
end

-- Couloir : des boîtes de trois blocs de chaque côté de la voie, assez courtes pour ne pas prendre tout un pays.
M.COULOIR = 3
function M.zones(rails, creuser, poser)
	local bas, haut = {}, {}
	for i, r in ipairs(rails) do bas[i], haut[i] = r.y - 3, r.y + 6 end
	for _, c in ipairs(creuser) do haut[c[1]] = math.max(haut[c[1]], c[5] + 1) end
	for _, p in ipairs(poser) do bas[p[1]] = math.min(bas[p[1]], p[3] - 1) end
	local t, b = {}, nil
	for i, r in ipairs(rails) do
		local p1 = { x = r.x - M.COULOIR, y = bas[i], z = r.z - M.COULOIR }
		local p2 = { x = r.x + M.COULOIR, y = haut[i], z = r.z + M.COULOIR }
		if b then
			local q1 = { x = math.min(b[1].x, p1.x), y = math.min(b[1].y, p1.y), z = math.min(b[1].z, p1.z) }
			local q2 = { x = math.max(b[2].x, p2.x), y = math.max(b[2].y, p2.y), z = math.max(b[2].z, p2.z) }
			local lx, lz = q2.x - q1.x + 1, q2.z - q1.z + 1
			if math.max(lx, lz) <= 48 and math.min(lx, lz) <= 14 and q2.y - q1.y < 40 then
				b[1], b[2] = q1, q2
			else
				-- la boîte suivante reprend le rail d'avant : aucun bord entre les deux
				local d = rails[i - 1]
				t[#t + 1] = b
				b = { { x = math.min(p1.x, d.x - M.COULOIR), y = math.min(p1.y, bas[i - 1]),
					z = math.min(p1.z, d.z - M.COULOIR) }, { x = math.max(p2.x, d.x + M.COULOIR),
					y = math.max(p2.y, haut[i - 1]), z = math.max(p2.z, d.z + M.COULOIR) } }
			end
		else
			b = { p1, p2 }
		end
	end
	t[#t + 1] = b
	return t
end

-- Gares -------------------------------------------------------------------------------------------
-- Rails parcourus pendant un freinage (advtrains freine de 3 blocs par seconde, chaque seconde), arrondi au-dessus.
function M.freinage(v) return math.ceil(v * v / 6) + 1 end

-- Une gare de passage sur un morceau droit et plat, au plus près de `vise` ; sinon nil.
local function gare_de_passage(rails, vise, prises)
	local mieux
	for s = M.GARE + 4, #rails - 2 * M.GARE - 3 do
		local ok = true
		for i = s, s + M.GARE - 1 do
			local r = rails[i]
			if r.a ~= r.b or r.a % 4 ~= 0 or r.pente or r.genre ~= "terre" or prises[i] or r.a ~= rails[s].a
					or r.y ~= rails[s].y then
				ok = false
				break
			end
		end
		local ecart = math.abs(s + M.GARE / 2 - vise)
		if ok and (not mieux or ecart < mieux.ecart) then mieux = { s = s, ecart = ecart } end
	end
	return mieux and mieux.s
end

-- Les gares, dans l'ordre : { nom, de, a (rails du quai), arrets = { { i, cap } } } ; un arrêt est le rail où un train
-- qui arrive dans la direction cap commence à freiner. Le quai est toujours à droite de la ligne.
function M.gares(rails, vitesse, passages, croisement)
	local n, f, t, prises = #rails, M.freinage(vitesse), {}, {}
	for i = croisement and croisement.de or 1, croisement and croisement.a or 0 do prises[i] = true end
	t[1] = { nom = "depart", de = M.QUAI[1], a = M.QUAI[2], arrets = { { i = 4 + f, cap = (rails[1].a + 8) % 16 } } }
	for k = 1, passages or 0 do
		local s = gare_de_passage(rails, k * n / (passages + 1), prises)
		if s then
			for i = s - 2, s + M.GARE + 1 do prises[i] = true end
			t[#t + 1] = { nom = "gare" .. k, de = s + M.QUAI[1] - 1, a = s + M.QUAI[2] - 1, arrets = {
				{ i = s + M.GARE - 3 - f, cap = rails[s].a }, { i = s + 2 + f, cap = (rails[s].a + 8) % 16 } } }
		end
	end
	t[#t + 1] = { nom = "arrivee", de = n + 1 - M.QUAI[2], a = n + 1 - M.QUAI[1],
		arrets = { { i = n - 3 - f, cap = rails[n].b } } }
	return t
end

-- À `ecart` blocs à droite (négatif : à gauche) du rail i, au niveau du rail.
function M.a_cote(r, ecart)
	local d = M.DIRS[(r.a + 4) % 16]
	return { x = r.x + ecart * d[1], y = r.y, z = r.z + ecart * d[2] }
end

-- Le quai d'une gare : bordure à deux blocs de la voie, dallage derrière, et de quoi les porter.
-- Renvoie creuser { pos }, poser { { pos, nom, param2 } } ; ou nil, raison.
M.BORDURE, M.DALLAGE = "advtrains:platform_high_stonebrick", "default:stonebrick"
function M.quai(rails, gare, monde)
	local creuser, poser = {}, {}
	for i = gare.de, gare.a do
		for ecart = 2, 3 do
			local r = rails[i]
			local p = M.a_cote(r, ecart)
			for h = p.y + 3, p.y, -1 do
				local nom = monde.lire(p.x, h, p.z)
				if not nom then return nil, "carte" end
				local voulu = h == p.y and (ecart == 2 and M.BORDURE or M.DALLAGE)
				if nom ~= voulu and not monde.vide(nom) then
					if not monde.naturel(nom) then return nil, "bati" end
					creuser[#creuser + 1] = { x = p.x, y = h, z = p.z }
				end
			end
			local fond = p.y - 1
			while fond > p.y - 4 and not monde.plein(monde.lire(p.x, fond, p.z) or "") do fond = fond - 1 end
			for h = fond + 1, p.y - 1 do poser[#poser + 1] = { pos = { x = p.x, y = h, z = p.z }, nom = M.DALLAGE } end
			poser[#poser + 1] = { pos = p, nom = ecart == 2 and M.BORDURE or M.DALLAGE,
				param2 = ecart == 2 and ((r.a + 4) % 16) / 4 or nil }
		end
	end
	return creuser, poser
end

-- Plan complet d'un tracé dont le profil est fait. options : { vitesse, passages, style, nom(objet) -> son vrai nom sur
-- ce serveur (moreblocks renomme les dalles de minetest_game), croisement }. Tout ce qui sera gardé.
-- plan.evitement : la voie de croisement, faite comme un plan ({ de, a, rails, creuser, poser }).
function M.plan(rails, monde, options)
	local croisement = options.croisement
	local creuser, poser, ou = M.ouvrages(rails, monde, croisement)
	if not creuser then return nil, poser, ou end
	local style = M.STYLES[options.style] or M.STYLES.pierre
	local plan = { rails = {}, creuser = {}, poser = {}, vitesse = options.vitesse, style = options.style,
		ponts = 0, tunnels = 0, rampes = 0, besoins = {} }
	local autre = croisement and { de = croisement.de, a = croisement.a, rails = {}, creuser = {}, poser = {} }
	local function besoin(nom) plan.besoins[nom] = (plan.besoins[nom] or 0) + 1 end
	-- à chacune des deux voies ses ouvrages, rangés d'après ses rails à elle
	local function partager(liste, quoi)
		for _, x in ipairs(liste) do
			local a = x[1] > #rails and autre
			if a then x[1] = x[1] - #rails end
			table.insert((a or plan)[quoi], x)
		end
	end
	partager(creuser, "creuser")
	partager(poser, "poser")
	plan.zones = M.zones(rails, plan.creuser, plan.poser)
	for _, z in ipairs(autre and M.zones(croisement.rails, autre.creuser, autre.poser) or {}) do
		plan.zones[#plan.zones + 1] = z
	end
	plan.gares = M.gares(rails, options.vitesse, options.passages, croisement)
	local function garder(i, r, ici)
		local nom, param2 = M.noeud(r)
		ici[i] = { x = r.x, y = r.y, z = r.z, a = r.a, b = r.b, nom = nom, param2 = param2, pente = r.pente }
		besoin(r.pente and M.POSEUR_PENTE or M.POSEUR)
	end
	for i, r in ipairs(rails) do
		garder(i, r, plan.rails)
		if r.genre == "pont" then plan.ponts = plan.ponts + 1 elseif r.genre == "tunnel" then
			plan.tunnels = plan.tunnels + 1 end
		if r.rang == 1 then plan.rampes = plan.rampes + 1 end
	end
	if autre then
		for i, r in ipairs(croisement.rails) do garder(i, r, autre.rails) end
		besoin(M.POSEUR) -- d'avance, pour changer un rail en aiguillage : l'ancien revient au sac
		plan.evitement = autre
	end
	for _, p in ipairs(poser) do
		p[5] = options.nom and options.nom(style[p[5]]) or style[p[5]]
		besoin(p[5])
	end
	return plan
end

-- Suit la voie rail par rail, comme un train. connexions(nom, param2) -> { { c, y }, … } ou nil ; noeud(pos) -> { name,
-- param2 }. Renvoie le nombre de rails parcourus depuis le premier, et la position où elle s'interrompt (ou nil).
function M.suivre(plan, noeud, connexions)
	local n = #plan.rails
	for i, r in ipairs(plan.rails) do
		local la = noeud(r)
		local conns = la and connexions(la.name, la.param2)
		if not conns then return i - 1, r end
		local entree, sortie = i == 1, i == n
		for _, c in ipairs(conns) do
			entree = entree or c.c == (r.a + 8) % 16
			sortie = sortie or c.c == r.b
		end
		if not entree or not sortie then return i - 1, r end
	end
	return n
end

-- Commandes ATC -----------------------------------------------------------------------------------
-- Celle que propose le modèle, lue mot à mot (advtrains, atc.lua) : seulement S B W D O R ; jamais de condition, de
-- couplage ni d'expulsion. Elle est réécrite pour cette gare : vitesse de la ligne au plus, portes du côté du quai, et
-- seulement pour les trains qui arrivent (« I+ … ; » : le rail est posé vers eux).
-- terminus : le train doit s'arrêter, puis repartir dans l'autre sens. cote : « L » ou « R ».
-- Renvoie la commande, ou nil, raison.
function M.commande_atc(texte, vitesse, terminus, cote)
	local s = tostring(texte or ""):upper():gsub("%s+", "")
	if s == "" then s = terminus and "B0WOLD10OCD1RSM" or "B0WOLD10OCD1SM" end
	if #s > 60 then return nil, "trop longue (60 caractères au plus)" end
	local mots, i = {}, 1
	local vise, arrete, ouvert, retourne, repart = nil, false, false, false, false
	while i <= #s do
		local lettre, n = s:match("^([SB])(%d+)", i)
		if s:find("^SM", i) then lettre, n = "S", tostring(vitesse) end
		if lettre then
			local v = tonumber(n)
			i = i + (s:find("^SM", i) and 2 or 1 + #n)
			if lettre == "S" then v = math.min(v, vitesse) end
			if lettre == "S" and v > 0 then
				if ouvert then return nil, "il partirait les portes ouvertes : OC d'abord" end
				repart, arrete = true, false
			end
			vise = v
			mots[#mots + 1] = lettre .. v
		elseif s:find("^W", i) then
			arrete = arrete or vise == 0
			mots[#mots + 1], i = "W", i + 1
		elseif s:find("^D%d+", i) then
			local d = s:match("^D(%d+)", i)
			if tonumber(d) > 120 then return nil, "deux minutes d'attente au plus (D120)" end
			mots[#mots + 1], i = "D" .. tonumber(d), i + 1 + #d
		elseif s:find("^O[LRC]", i) then
			if not arrete then return nil, "les portes ne s'ouvrent qu'à l'arrêt : B0 W d'abord" end
			ouvert = s:sub(i + 1, i + 1) ~= "C"
			mots[#mots + 1], i = ouvert and "O" .. cote or "OC", i + 2
		elseif s:find("^R", i) then
			if not arrete then return nil, "on ne repart en arrière qu'à l'arrêt : B0 W d'abord" end
			retourne = not retourne
			mots[#mots + 1], i = "R", i + 1
		else
			return nil, ("« %s » n'est pas une commande permise (S, B, W, D, OL, OR, OC, R)"):format(s:sub(i, i + 2))
		end
	end
	if terminus and (not s:find("B0W") or repart and not retourne) then
		return nil, "au bout de la ligne il faut s'arrêter (B0 W), et faire demi-tour (R) avant de repartir"
	end
	if not terminus and retourne then return nil, "pas de demi-tour dans une gare de passage" end
	return "I+" .. table.concat(mots, " ") .. ";"
end

return M
