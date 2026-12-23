-- Compilateur des télésièges de Treuil (docs/OUTILS.md §10, docs/SPEC.md §10.6 ; jalon J9b) : deux lieux -> pylônes,
-- roue motrice, retour, boucle complète du câble, colonne du moteur. Logique pure : le monde est lu par `m`, et les
-- règles de pose du câble viennent des tables du mod (_steel_rope, _steel_rope_place), jamais recopiées ici.
-- Faits vérifiés dans le moteur le 2026-12-23 (vrai chair_lift) :
--   * une pente monte d'un bloc tous les DEUX blocs (pas 45°), et part toujours d'un bout de bras ;
--   * un virage est une pièce de coin (steel_rope_hor_2), posée depuis le bout de bras voisin ;
--   * demi-tour : coin, câble, roue (ou bout de bras), câble, coin ; les deux brins sont à deux blocs du poteau.
-- Repère d'une jambe de la ligne : s (le long), t (de côté) ; une ligne en équerre a deux jambes et un angle.
local M = {}

M.POTEAU, M.BRAS = "chair_lift:pole_body", "chair_lift:pole_arm"
M.BOUT, M.BOUT_CABLE = "chair_lift:pole_arm_end", "chair_lift:pole_arm_end_rope"
M.ROUE, M.ROUE_CABLE = "chair_lift:wheel_powered", "chair_lift:wheel_powered_rope"
M.CABLE, M.SIEGE = "chair_lift:steel_rope", "chair_lift:seat"
M.RENVOI_HAUT, M.ARBRE = "power_generators:shaft_verFront", "power_generators:shaft_ver"
M.RENVOI_BAS = "power_generators:shaft_horTop"
-- Du plus faible au plus fort. Celui de 200 cale sous le câble ; celui de 400 tient jusqu'à COUPLE_400 sans graisse.
M.MOTEURS = { "power_generators:electric_engine_400", "power_generators:electric_engine_800" }
local COUPLE_400 = 28000

M.HAUTEUR = 5            -- blocs entre le sol et le câble : le siège pend 2,3 blocs dessous
M.SOUS_LE_SIEGE = 4      -- cases à garder libres sous le câble
local HAUT_MAX = 24      -- un pylône, au plus
local PAS_MIN, PAS_MAX = 3, 12 -- blocs entre deux pylônes
M.LONGUEUR_MIN = 10
local DE_BIAIS = 7       -- jusque-là, on décale l'arrivée ; au-delà, la ligne tourne en équerre
local BRIN = 2           -- distance du poteau à chaque brin
local FOND = 4           -- blocs de fondation sous le moteur, au plus

local DIR = { [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } } -- facedir 0 à 3 -> (x, z), comme core.facedir_to_dir
local function dir(d) return DIR[d % 4] end

local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
M.cle = cle
local function egal(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
local function plus(p, v) return { x = p.x + v.x, y = p.y + v.y, z = p.z + v.z } end

-- Faces d'un nœud orienté (appliances/functions.lua, facedir_toside) : à l'endroit (0 à 3) ou sur la tête (20 à 23).
local TETE = { [20] = 0, [21] = 3, [22] = 2, [23] = 1 }
local function vers(d) local v = dir(d); return { x = v[1], y = 0, z = v[2] } end
function M.face(nom, param2)
	local tete = TETE[param2]
	local d, sens = tete or param2 % 4, tete and -1 or 1
	if nom == "back" then return vers(d) elseif nom == "front" then return vers(d + 2) end
	if nom == "left" then return vers(d + sens) elseif nom == "right" then return vers(d - sens) end
	return { x = 0, y = (nom == "top" and 1 or -1) * sens, z = 0 }
end

-- La case au bout de plusieurs faces : { "front", "bottom" } est en diagonale.
local function vers_faces(pos, param2, faces)
	for _, f in ipairs(faces) do pos = plus(pos, M.face(f, param2)) end
	return pos
end

-- La boucle -----------------------------------------------------------------------------------------------------------
-- Suit le câble depuis la roue, comme le mod (chair_lift.measure_rope). lire(pos) -> { name, param2 } ou nil si la
-- carte n'est pas chargée. Renvoie { ferme, cases, rupture (où il manque un segment), absente (carte) }.
local LONGUEUR_BOUCLE = 1000
function M.suivre(roue, lire, regles)
	local r = { ferme = false, cases = {} }
	local avant, ici = nil, roue
	for _ = 1, LONGUEUR_BOUCLE do
		local n = lire(ici)
		local c = n and regles(n.name)
		if not c then
			r.rupture, r.absente = ici, n == nil or nil
			return r
		end
		local a, b = vers_faces(ici, n.param2, c.forward), vers_faces(ici, n.param2, c.backward)
		-- le mod ne vérifie pas que ce segment tient bien au précédent ; nous, si
		if avant and not egal(a, avant) and not egal(b, avant) then
			r.rupture = ici
			return r
		end
		r.cases[#r.cases + 1] = ici
		local suite = avant and egal(a, avant) and b or a
		avant, ici = ici, suite
		if egal(ici, roue) then
			local premier = lire(roue)
			local f = regles(premier.name).backward
			r.ferme = egal(vers_faces(roue, premier.param2, f), avant)
			if not r.ferme then r.rupture = avant end
			return r
		end
	end
	r.rupture = ici
	return r
end

-- Où cliquer sur le nœud `n` (en `sur`) pour que le mod pose en `cible` un segment qui relie `sur` à `suite`.
-- Renvoie { sur, face, vers (où se tient le poseur : le mod choisit d'après lui), pos, nom, param2 }, ou nil.
local FACES = { "front", "back", "left", "right", "top", "bottom" }
local function clic(sur, n, cible, suite, regles)
	local _, pose = regles(n.name)
	for _, face in ipairs(pose and FACES or {}) do
		local p, choix = pose[face], {}
		if p and p.nearest then
			for k, f in pairs(p.nearest) do
				local nom = type(f) == "string" and f or k
				choix[#choix + 1] = { nom = nom, p = p[nom], faces = type(f) == "string" and { f } or f }
			end
			table.sort(choix, function(a, b) return a.nom < b.nom end)
		elseif p then
			choix[1] = { p = p, faces = { face } }
		end
		for _, c in ipairs(choix) do
			local param2 = c.p.param2[n.param2]
			if param2 and egal(vers_faces(sur, n.param2, c.p.sides), cible) then
				local s = regles(c.p.name)
				local a, b = vers_faces(cible, param2, s.forward), vers_faces(cible, param2, s.backward)
				if egal(a, sur) and egal(b, suite) or egal(b, sur) and egal(a, suite) then
					return { sur = sur, face = face, vers = vers_faces(sur, n.param2, c.faces), pos = cible, nom = c.p.name,
						param2 = param2 }
				end
			end
		end
	end
end

-- Le câble entre les ancrages (roue et bouts de bras, déjà dans `poses`) de l'anneau : posé d'un ancrage vers le
-- suivant tant que le mod le permet, le reste depuis l'autre bout. Renvoie les poses, ou nil, la case impossible.
local function tendre(anneau, poses, regles)
	local t, n = {}, #anneau
	local function a(i) return anneau[(i - 1) % n + 1] end
	local function essayer(i, sens)
		local sur, cible, suite = a(i - sens), a(i), a(i + sens)
		local c = clic(sur, poses[cle(sur)], cible, suite, regles)
		if not c then return false end
		poses[cle(cible)] = { name = c.nom, param2 = c.param2 }
		c.rang = i
		t[#t + 1] = c
		return true
	end
	local i = 2 -- la case 1 est la roue
	while i <= n do
		if poses[cle(a(i))] then
			i = i + 1
		else
			local fin = i
			while not poses[cle(a(fin))] do fin = fin + 1 end
			local j, k = i, fin - 1
			while j <= k and essayer(j, 1) do j = j + 1 end
			while j <= k and essayer(k, -1) do k = k - 1 end
			if j <= k then return nil, a(j) end
			i = fin
		end
	end
	return t
end

-- Le profil : où sont les pylônes, et à quelle hauteur ---------------------------------------------------------------
-- Hauteur du câble à k cases du pylône de gauche, entre deux pylônes à d blocs (y1, y2) ; la pente est contre le
-- premier (a_gauche) ou contre le second.
local function hauteur(y1, y2, d, k, a_gauche)
	local haut, sens = math.abs(y2 - y1), y2 > y1 and 1 or -1
	if a_gauche then return k <= 2 * haut and y1 + sens * math.floor(k / 2) or y2 end
	local q = d - k
	return q <= 2 * haut and y2 - sens * math.floor(q / 2) or y1
end

-- Programmation dynamique le long d'une jambe de n blocs. besoin[i] : hauteur minimale du câble ; sol[i] : sol au pied
-- d'un pylône, ou nil si on ne peut pas en poser là. Le premier pylône est une station (le dernier aussi, si
-- gare_au_bout) : on y monte, le câble y est bas. Un pylône coûte, un câble trop haut aussi. Renvoie { [y] = coût } au
-- dernier pylône, et une fonction qui donne les pylônes { { s, y, a_gauche } } de la meilleure ligne vers ce y.
local COUT_PYLONE, COUT_HAUT, COUT_PERCHE, PORTEE_SOL = 6, 0.3, 4, 6
local function profil(n, besoin, sol, gare_au_bout)
	local plafond = 0
	for i = 0, n do plafond = math.max(plafond == 0 and besoin[i] or plafond, besoin[i]) end
	local etats = {}
	local function cout_case(i, y)
		if y < besoin[i] then return nil end
		return (y - besoin[i]) * COUT_HAUT + (y - (besoin[i] - M.HAUTEUR) > PORTEE_SOL and COUT_PERCHE or 0)
	end
	for i = 0, n do
		etats[i] = {}
		local haut = sol[i] and math.min(plafond, sol[i] + HAUT_MAX) or -math.huge
		if i == 0 or gare_au_bout and i == n then haut = math.min(haut, besoin[i] + 1) end
		for y = besoin[i], haut do
			local ici, mieux = cout_case(i, y) + COUT_PYLONE + 0.5 * (y - sol[i]), nil
			if i == 0 then mieux = { cout = ici } end
			for d = PAS_MIN, math.min(PAS_MAX, i) do
				local pente = math.floor((d - 1) / 2)
				for y1 = y - pente, y + pente do
					local e = etats[i - d][y1]
					for forme = 1, e and (y1 == y and 1 or 2) or 0 do
						local c = e.cout + ici
						for k = 1, d - 1 do
							local x = cout_case(i - d + k, hauteur(y1, y, d, k, forme == 1))
							if not x then c = nil; break end
							c = c + x
						end
						if c and (not mieux or c < mieux.cout) then
							mieux = { cout = c, d = d, y1 = y1, a_gauche = forme == 1 }
						end
					end
				end
			end
			etats[i][y] = mieux
		end
	end
	local function remonter(y)
		local t, i = {}, n
		while i do
			local e = etats[i][y]
			table.insert(t, 1, { s = i, y = y, a_gauche = e.a_gauche })
			i, y = e.d and i - e.d, e.y1
		end
		return t
	end
	local couts = {}
	for y, e in pairs(etats[n]) do couts[y] = e.cout end
	return couts, remonter
end

local function moins_cher(couts)
	local mieux
	for y, c in pairs(couts) do if not mieux or c < couts[mieux] or c == couts[mieux] and y < mieux then mieux = y end end
	return mieux
end

-- Hauteurs du câble, case par case, d'après les pylônes.
local function hauteurs(pylones, y_de)
	for i, p in ipairs(pylones) do
		y_de[p.s] = p.y
		local q = pylones[i + 1]
		for k = 1, q and q.s - p.s - 1 or 0 do y_de[p.s + k] = hauteur(p.y, q.y, q.s - p.s, k, q.a_gauche) end
	end
end

-- La ligne ------------------------------------------------------------------------------------------------------------
-- Une jambe : origine (x, z) et direction d ; case (s, t) -> x, z ; t est du côté d + 1.
local function jambe(x, z, d, n) return { x = x, z = z, d = d, n = n } end
local function case(j, s, t)
	local a, b = dir(j.d), dir(j.d + 1)
	return j.x + s * a[1] + t * b[1], j.z + s * a[2] + t * b[2]
end
local function en(j, s, t, y) local x, z = case(j, s, t); return { x = x, y = y, z = z } end

-- Forme d'une ligne entre deux lieux : { jambes, cote (de quel côté elle tourne), arrivee }, ou nil, raison. Les deux
-- stations sont dans l'axe d'une jambe ; un petit écart est rattrapé en décalant l'arrivée.
function M.forme(depart, arrivee)
	local dx, dz = arrivee.x - depart.x, arrivee.z - depart.z
	local d = math.abs(dx) >= math.abs(dz) and (dx > 0 and 1 or 3) or (dz > 0 and 0 or 2)
	local u, v = dir(d), dir(d + 1)
	local long, biais = dx * u[1] + dz * u[2], dx * v[1] + dz * v[2]
	if long < M.LONGUEUR_MIN then return nil, ("trop près : %d blocs, il en faut %d"):format(long, M.LONGUEUR_MIN) end
	local j1 = jambe(depart.x, depart.z, d, long)
	if math.abs(biais) <= DE_BIAIS then
		return { jambes = { j1 }, arrivee = { case(j1, long, 0) }, decalage = math.abs(biais) }
	end
	local cote = biais > 0 and 1 or -1
	local cx, cz = case(j1, long, 0)
	return { jambes = { j1, jambe(cx, cz, cote > 0 and (d + 1) % 4 or (d + 3) % 4, math.abs(biais)) }, cote = cote,
		arrivee = { arrivee.x, arrivee.z }, decalage = 0 }
end

-- Terrain sous une jambe, de s1 à s2 : hauteur minimale du câble par case, et sol au pied d'un pylône. Ou nil, raison.
local function terrain(j, s1, s2, m)
	local besoin, sol = {}, {}
	for s = s1, s2 do
		for t = -3, 3 do
			local x, z = case(j, s, t)
			local y, eau = m.sol(x, z)
			if not y then return nil, ("pas de sol connu en %d,%d : trop de creux, ou carte pas chargée"):format(x, z) end
			besoin[s] = math.max(besoin[s] or y + M.HAUTEUR, y + M.HAUTEUR)
			if t == 0 and not eau then sol[s] = y end
		end
	end
	return besoin, sol
end

-- Les pylônes d'une ligne droite : { [s] = y }, pylônes ; ou nil, raison.
local TROP_RAIDE = "trop raide, ou trop de creux : un câble monte d'un bloc tous les deux blocs"
local DANS_L_EAU = "une des stations tomberait dans l'eau"
local function station(besoin, s, de, a) for i = de, a do besoin[s] = math.max(besoin[s], besoin[i]) end end

local function droite(j, m)
	local besoin, sol = terrain(j, -3, j.n + 2, m)
	if not besoin then return nil, sol end
	station(besoin, 0, -2, 1)
	station(besoin, j.n, j.n - 1, j.n + 2)
	if not sol[0] or not sol[j.n] then return nil, DANS_L_EAU end
	local couts, remonter = profil(j.n, besoin, sol, true)
	local y = moins_cher(couts)
	if not y then return nil, TROP_RAIDE end
	local pylones, y_de = remonter(y), {}
	hauteurs(pylones, y_de)
	return { { pylones = pylones, y = y_de } }
end

-- En équerre : la première jambe finit trois blocs avant l'angle, la seconde commence quatre blocs après, et tout
-- l'angle est plat. La seconde se calcule depuis l'arrivée, pour choisir la hauteur commune.
local AVANT, APRES = 3, 4
local function equerre(j1, j2, m)
	local b1, s1 = terrain(j1, -3, j1.n + 3, m)
	if not b1 then return nil, s1 end
	local b2, s2 = terrain(j2, -3, j2.n + 2, m)
	if not b2 then return nil, s2 end
	local n1, n2 = j1.n - AVANT, j2.n - APRES
	if not s1[0] or not s2[j2.n] then return nil, DANS_L_EAU end
	station(b1, 0, -2, 1)
	station(b1, n1, n1, j1.n + 3)
	station(b2, j2.n, j2.n - 1, j2.n + 2)
	station(b2, APRES, -3, APRES)
	local r_besoin, r_sol = {}, {}
	for i = 0, n2 do r_besoin[i], r_sol[i] = b2[j2.n - i], s2[j2.n - i] end
	local c1, remonter1 = profil(n1, b1, s1)
	local c2, remonter2 = profil(n2, r_besoin, r_sol)
	local ensemble = {}
	for y, c in pairs(c1) do if c2[y] then ensemble[y] = c + c2[y] end end
	local y = moins_cher(ensemble)
	if not y then return nil, TROP_RAIDE end
	local p1, y1, y2 = remonter1(y), {}, {}
	hauteurs(p1, y1)
	local p2, envers = {}, remonter2(y)
	for i = #envers, 1, -1 do
		local suivant = envers[i + 1] -- la pente était dite depuis l'autre bout
		p2[#p2 + 1] = { s = j2.n - envers[i].s, y = envers[i].y, a_gauche = suivant and not suivant.a_gauche }
	end
	hauteurs(p2, y2)
	return { { pylones = p1, y = y1 }, { pylones = p2, y = y2 } }
end

-- Compile la ligne de depart à arrivee (positions au sol). m : { sol(x, z) -> y du sol, vrai si de l'eau est dessus ;
-- lire(pos) -> nom ; vide(nom) ; coupable(nom) (feuilles, troncs, plantes) ; plein(nom) ; regles(nom) -> _steel_rope,
-- _steel_rope_place, frottement ; longueur_max }. Renvoie le plan, ou nil, raison.
function M.compiler(depart, arrivee, m)
	local f, raison = M.forme(depart, arrivee)
	if not f then return nil, raison end
	local loin = math.sqrt((f.arrivee[1] - depart.x) ^ 2 + (f.arrivee[2] - depart.z) ^ 2)
	if loin > m.longueur_max then
		return nil, ("trop loin : %d blocs, %d au plus"):format(math.ceil(loin), m.longueur_max)
	end
	local j1, j2 = f.jambes[1], f.jambes[2]
	local prof, non
	if j2 then prof, non = equerre(j1, j2, m) else prof, non = droite(j1, m) end
	if not prof then return nil, non end

	local plan = { pieces = {}, moteur = {}, raccords = {}, pylones = 0, haut_max = 0, coude = j2 ~= nil or nil }
	local poses, prises = {}, {}
	local function piece(liste, pos, nom, param2)
		prises[cle(pos)] = pos
		liste[#liste + 1] = { pos = pos, nom = nom, param2 = param2 }
	end
	local function ancrage(pos, nom, avec_cable, param2)
		piece(plan.pieces, pos, nom, param2)
		plan.raccords[#plan.raccords + 1] = { pos = pos, nom = avec_cable }
		poses[cle(pos)] = { name = avec_cable, param2 = param2 }
	end
	-- un poteau en (s, t), et ses bras vers les brins (cotes : +1, −1 ; loin : distance du poteau au brin)
	local function pylone(j, s, t, y, cotes)
		local x, z = case(j, s, t)
		local pied = m.sol(x, z)
		if not pied then return "pas de sol sous un pylône" end
		for h = pied + 1, y do piece(plan.pieces, { x = x, y = h, z = z }, M.POTEAU) end
		for _, c in ipairs(cotes) do
			piece(plan.pieces, en(j, s, t + c, y), M.BRAS, (j.d + 1) % 4)
			ancrage(en(j, s, t + BRIN * c, y), M.BOUT, M.BOUT_CABLE, (j.d + (c > 0 and 3 or 1)) % 4)
		end
		plan.pylones, plan.haut_max = plan.pylones + 1, math.max(plan.haut_max, y - pied)
	end
	local y0 = prof[1].y[0]
	plan.roue = en(j1, -1, 0, y0)
	ancrage(plan.roue, M.ROUE, M.ROUE_CABLE, (j1.d + 2) % 4)
	for i, j in ipairs(f.jambes) do
		for _, p in ipairs(prof[i].pylones) do
			local err = pylone(j, p.s, 0, p.y, { 1, -1 })
			if err then return nil, err end
		end
	end
	local y_angle
	local fin, y_fin = f.jambes[#f.jambes], prof[#prof].y[f.jambes[#f.jambes].n]
	if j2 then -- station d'angle : le brin extérieur tourne plus loin, tenu par un poteau du dehors
		y_angle = prof[2].y[APRES]
		local err = pylone(j1, j1.n + 1, -2 * BRIN * f.cote, y_angle, { f.cote })
		if err then return nil, err end
	end
	ancrage(en(fin, fin.n + 1, 0, y_fin), M.BOUT, M.BOUT_CABLE, (fin.d + 2) % 4)

	-- l'anneau : la roue, un brin jusqu'au retour, l'autre brin jusqu'à la roue
	local anneau = { plan.roue }
	local function brin(t)
		local c = { en(j1, -1, t / 2, y0), en(j1, -1, t, y0) }
		for s = 0, j2 and j1.n - AVANT or j1.n do c[#c + 1] = en(j1, s, t, prof[1].y[s]) end
		if j2 then
			local dedans = t * f.cote > 0
			for s = j1.n - AVANT + 1, j1.n + (dedans and -BRIN or BRIN) do c[#c + 1] = en(j1, s, t, y_angle) end
			for s = dedans and BRIN + 1 or 1 - BRIN, APRES - 1 do c[#c + 1] = en(j2, s, t, y_angle) end
			for s = APRES, j2.n do c[#c + 1] = en(j2, s, t, prof[2].y[s]) end
		end
		c[#c + 1] = en(fin, fin.n + 1, t, y_fin)
		c[#c + 1] = en(fin, fin.n + 1, t / 2, y_fin)
		return c
	end
	for _, p in ipairs(brin(BRIN)) do anneau[#anneau + 1] = p end
	anneau[#anneau + 1] = en(fin, fin.n + 1, 0, y_fin)
	local retour = brin(-BRIN)
	for i = #retour, 1, -1 do anneau[#anneau + 1] = retour[i] end
	local cables, impossible = tendre(anneau, poses, m.regles)
	if not cables then return nil, "câble impossible à poser en " .. cle(impossible) end
	plan.cables, plan.anneau = {}, anneau
	-- ses pylônes dressés, il est au bout de la ligne : il revient en tendant un brin, et repart avec l'autre
	for passe = 1, 2 do
		for _, c in ipairs(cables) do
			if (c.rang > #anneau - #retour) == (passe == 1) then plan.cables[#plan.cables + 1] = c end
		end
	end
	for _, c in ipairs(cables) do c.rang = nil end
	local boucle = M.suivre(plan.roue, function(p) return poses[cle(p)] end, m.regles)
	if not boucle.ferme or #boucle.cases ~= #anneau then
		return nil, "la boucle ne se ferme pas" .. (boucle.rupture and " en " .. cle(boucle.rupture) or "")
	end

	-- le moteur, au sol derrière la roue : renvoi d'angle, arbre vertical, renvoi d'angle, moteur
	local bas, pire = nil, nil
	for s = -3, -2 do
		local y = m.sol(case(j1, s, 0))
		bas, pire = math.max(bas or y, y), math.min(pire or y, y)
	end
	if bas + 2 > y0 or bas - pire > FOND then return nil, "pas la place pour le moteur derrière la roue" end
	for s = -3, -2 do
		local x, z = case(j1, s, 0)
		for h = m.sol(x, z) + 1, bas do piece(plan.moteur, { x = x, y = h, z = z }, M.POTEAU) end
	end
	piece(plan.moteur, en(j1, -2, 0, bas + 1), M.RENVOI_BAS, (j1.d + 2) % 4)
	for h = bas + 2, y0 - 1 do piece(plan.moteur, en(j1, -2, 0, h), M.ARBRE, 0) end
	piece(plan.moteur, en(j1, -2, 0, y0), M.RENVOI_HAUT, (j1.d + 2) % 4)
	local couple = 0
	for _, p in ipairs(anneau) do
		local _, _, frottement = m.regles(poses[cle(p)].name)
		if not egal(p, plan.roue) then couple = couple + (frottement or 0) * 2000 end
	end
	plan.fort = couple > COUPLE_400 or nil
	plan.moteur_pos = en(j1, -3, 0, bas + 1)
	piece(plan.moteur, plan.moteur_pos, M.MOTEURS[plan.fort and 2 or 1], (j1.d + 2) % 4)

	-- la place : chaque case à remplir, et ce qui pend sous le câble ; des arbres se coupent, le reste non
	local couper = {}
	local function degager(pos, bati)
		local n = m.lire(pos)
		if not n then return "carte pas chargée en " .. cle(pos) end
		if m.vide(n) or not bati and not m.plein(n) then return end
		if m.coupable(n) then couper[cle(pos)] = pos; return end
		return ("la place est prise en %s : %s"):format(cle(pos), n)
	end
	for _, p in ipairs(anneau) do
		prises[cle(p)] = p
		for h = 1, M.SOUS_LE_SIEGE do
			local err = degager({ x = p.x, y = p.y - h, z = p.z })
			if err then return nil, err end
		end
	end
	local min, max
	for _, p in pairs(prises) do
		local err = degager(p, true)
		if err then return nil, err end
		min, max = math.min(min or p.y, p.y), math.max(max or p.y, p.y)
	end
	plan.couper = {}
	for _, p in pairs(couper) do plan.couper[#plan.couper + 1] = p end
	-- le long de la ligne, de bas en haut
	table.sort(plan.couper, function(a, b)
		local da = math.abs(a.x - depart.x) + math.abs(a.z - depart.z)
		local db = math.abs(b.x - depart.x) + math.abs(b.z - depart.z)
		if da ~= db then return da < db end
		if a.y ~= b.y then return a.y < b.y end
		return cle(a) < cle(b)
	end)

	-- zones : un couloir de neuf blocs par jambe, et la place du courant autour du moteur (Inge y travaille)
	local function boite(j, sa, sb, t, bas_, haut_)
		local x1, z1 = case(j, sa, -t)
		local x2, z2 = case(j, sb, t)
		return { { x = math.min(x1, x2), y = bas_, z = math.min(z1, z2) },
			{ x = math.max(x1, x2), y = haut_, z = math.max(z1, z2) } }
	end
	plan.zones = { boite(j1, -2, j1.n + 3, 4, min - 3, max + 5) }
	if j2 then plan.zones[2] = boite(j2, -4, j2.n + 3, 4, min - 3, max + 5) end
	table.insert(plan.zones, boite(j1, -13, -3, 7, bas - 4, math.max(bas + 10, y0 + 3)))

	plan.montee = en(j1, 1, 0, m.sol(case(j1, 1, 0)) + 1)
	plan.arrivee = en(fin, fin.n - 1, 0, m.sol(case(fin, fin.n - 1, 0)) + 1)
	plan.longueur, plan.denivele, plan.decalage = #anneau, y_fin - y0, f.decalage
	plan.besoins, plan.besoins_moteur = { [M.CABLE] = #cables + #plan.raccords }, {}
	for _, p in ipairs(plan.pieces) do plan.besoins[p.nom] = (plan.besoins[p.nom] or 0) + 1 end
	for _, p in ipairs(plan.moteur) do plan.besoins_moteur[p.nom] = (plan.besoins_moteur[p.nom] or 0) + 1 end
	return plan
end

return M
