-- Équipements de la ville (docs/SPEC.md §7.5, docs/OUTILS.md §10.2 ; décision de l'administratrice, 2026-12-24 : c'est
-- Treuil qui les pose) : logique pure, sans moteur. La liste se déduit du plan de la ville : tableau de la place, feux
-- des carrefours, portes automatiques, tubes de l'entrepôt au marché, courant du télésiège. Ici se décident les cases
-- exactes ; rien n'est posé (outils/equipements.lua).
-- Le monde m : { lire(x, y, z) -> nom ou nil, def(nom) -> définition, naturel(def), touche_tube(nom) }.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local villes = dofile(racine .. "/plans/ville.lua")
local reseaux = dofile(racine .. "/plans/reseaux.lua")
local M = {}
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

M.TUBE_MAX = 160           -- tronçons de tube, au plus
local TUBE_CASES = 9000    -- cases regardées au plus pour un tracé
local PORTES_MAX = 4       -- portes équipées par bâtiment
local BRAS = 4.3           -- des yeux au bloc, au plus
local OEIL = 1.5

M.VERS = { sud = { 0, -1 }, nord = { 0, 1 }, ouest = { -1, 0 }, est = { 1, 0 } }
local COTES = { "sud", "nord", "ouest", "est" }

-- La liste ------------------------------------------------------------------------------------------------------------
-- { { id, type, parcelle (son numéro), parcelle2, carrefour } }, toujours dans le même ordre ; apres(e) : parcelles qui
-- doivent être finies avant.
local A_PORTES = { "marche", "halle", "entrepot", "tour", "maison" }
function M.liste(v)
	local t, premiere = {}, {}
	local function ajouter(e) e.id, e.etat = #t + 1, "a_faire"; t[#t + 1] = e end
	for _, p in ipairs(v.parcelles) do premiere[p.fonction] = premiere[p.fonction] or p.id end
	if premiere.place then ajouter({ type = "tableau", parcelle = premiere.place }) end
	for i, g in ipairs(v.feux and villes.grands_carrefours(v.rues) or {}) do
		local ids = {}
		for _, p in ipairs(v.parcelles) do if p.rue == g.rue or p.rue == g.avec then ids[#ids + 1] = p.id end end
		ajouter({ type = "feux", carrefour = i, parcelle = ids[1], parcelle2 = ids[2] })
	end
	if premiere.station_telesiege then ajouter({ type = "courant", parcelle = premiere.station_telesiege }) end
	if premiere.entrepot and premiere.marche then
		ajouter({ type = "tubes", parcelle = premiere.entrepot, parcelle2 = premiere.marche })
	end
	for _, f in ipairs(A_PORTES) do
		for _, p in ipairs(v.parcelles) do if p.fonction == f then ajouter({ type = "portes", parcelle = p.id }) end end
	end
	return t
end

-- Les tubes passent sous les rues : il les faut toutes.
function M.apres(v, e)
	local t = { e.parcelle, e.parcelle2 }
	if e.type == "tubes" then
		for _, p in ipairs(v.parcelles) do if p.fonction == "rue" or p.fonction == "place" then t[#t + 1] = p.id end end
	end
	return t
end

-- Cases ---------------------------------------------------------------------------------------------------------------
local function libre(m, x, y, z)
	local n = m.lire(x, y, z)
	local d = n and m.def(n)
	return d ~= nil and d.buildable_to == true and (d.liquidtype or "none") == "none"
end
local function plein(m, x, y, z) -- un vrai bloc, où une plaque ou une borne tient
	local n = m.lire(x, y, z)
	local d = n and m.def(n)
	return d ~= nil and d.walkable ~= false and not d.buildable_to and (d.drawtype == nil or d.drawtype == "normal")
end
-- ... ou la dernière marche d'un perron : son dos est à la hauteur du seuil (les maisons d'Archi en ont toutes un).
local function porte_plaque(m, x, y, z)
	return plein(m, x, y, z) or (m.lire(x, y, z) or ""):find(":stair_[%w_]+$") ~= nil
end
-- Hauteur d'un nœud au-dessus du bas de sa case : 0 s'il se traverse, 0,25 pour un quart de bloc ; nil : on ne marche
-- pas dessus d'un pas (un poteau, une clôture).
local function epaisseur(d)
	if not d or d.walkable == false then return 0 end
	local b = d.drawtype == "nodebox" and d.node_box and d.node_box.fixed
	if type(b) ~= "table" then return nil end
	if type(b[1]) == "table" then if #b > 1 then return nil end b = b[1] end
	if b[1] > -0.5 or b[4] < 0.5 or b[3] > -0.5 or b[6] < 0.5 then return nil end
	return b[5] + 0.5
end

local MURAL = { ["1,0"] = 2, ["-1,0"] = 3, ["0,1"] = 4, ["0,-1"] = 5 } -- vers le mur -> wallmounted
local FACE = { ["0,-1"] = 0, ["-1,0"] = 1, ["0,1"] = 2, ["1,0"] = 3 }  -- où regarde la façade -> facedir

-- Tableau : une borne au bord de la place, côté rue : deux blocs, l'écran vers la rue ; le contrôleur au sommet, qui
-- touche l'écran et l'horloge (un contrôleur ne parle qu'à ses voisins, un écran ne relaie rien) ; l'horloge sur la
-- marche de derrière. bloc : le matériau de la borne. Renvoie { poses, reglages, programme (position) }, ou nil,
-- raison.
function M.tableau(v, p, m, bloc)
	local milieu = { x = floor((p.x0 + p.x1) / 2), z = floor((p.z0 + p.z1) / 2) }
	local y = p.niveau
	for _, r in ipairs(v.rues) do
		for _, cote in ipairs(COTES) do
			local n = M.VERS[cote]
			local bord = { x0 = p.x0 + n[1], x1 = p.x1 + n[1], z0 = p.z0 + n[2], z1 = p.z1 + n[2] }
			-- la rangée juste dehors, de ce côté-là
			if n[1] < 0 then bord.x1 = bord.x0 elseif n[1] > 0 then bord.x0 = bord.x1 end
			if n[2] < 0 then bord.z1 = bord.z0 elseif n[2] > 0 then bord.z0 = bord.z1 end
			for _, k in ipairs(villes.touche(bord, villes.rect_rue(r)) and { 3, -3, 4, -4, 2, -2, 5, -5 } or {}) do
				-- (a, h) : a rangées vers l'intérieur depuis le bord de la place
				local function en(a, h)
					local x = n[1] == 0 and milieu.x + k or n[1] < 0 and p.x0 + a or p.x1 - a
					local z = n[2] == 0 and milieu.z + k or n[2] < 0 and p.z0 + a or p.z1 - a
					return { x = x, y = y + h, z = z }
				end
				local bon = true
				for a = 0, 2 do
					local q = en(a, 0)
					bon = bon and plein(m, q.x, q.y, q.z)
					for h = 1, 3 do q = en(a, h); bon = bon and libre(m, q.x, q.y, q.z) end
				end
				if bon then
					local derriere = { x = -n[1], z = -n[2] }
					return { programme = en(1, 3), ecran = en(0, 2), horloge = en(2, 2), poses = {
						{ pos = en(1, 1), nom = bloc }, { pos = en(1, 2), nom = bloc }, { pos = en(2, 1), nom = bloc },
						{ pos = en(0, 2), role = "ecran", param2 = MURAL[derriere.x .. "," .. derriere.z] },
						{ pos = en(2, 2), role = "horloge", param2 = 0 }, { pos = en(1, 3), role = "controleur", param2 = 0 } } }
				end
			end
		end
	end
	return nil, "pas de place pour une borne au bord de la place"
end

-- Portes : une plaque de pression de chaque côté. portes : { { x, y, z } } (le bas de chaque porte) ; facade : celle de
-- la parcelle. La plaque du dedans d'abord, posée du dehors par la porte. Renvoie { poses = { { pos, poste } } }, ou
-- nil, raison.
function M.portes(portes, facade, m)
	table.sort(portes, function(a, b)
		if a.y ~= b.y then return a.y < b.y end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	local n, t, faites, prises = M.VERS[facade] or M.VERS.sud, {}, 0, {}
	local function bonne(x, y, z)
		return not prises[x .. "," .. y .. "," .. z] and libre(m, x, y, z) and libre(m, x, y + 1, z)
			and porte_plaque(m, x, y - 1, z)
	end
	for _, q in ipairs(portes) do
		if q.y ~= portes[1].y or faites >= PORTES_MAX then break end -- celles du rez-de-chaussée
		for _, axe in ipairs(n[1] == 0 and { { 0, 1 }, { 1, 0 } } or { { 1, 0 }, { 0, 1 } }) do
			local s = (axe[1] * n[1] + axe[2] * n[2]) < 0 and -1 or 1 -- vers le dehors
			local dx, dz = axe[1] * s, axe[2] * s
			if bonne(q.x + dx, q.y, q.z + dz) and bonne(q.x - dx, q.y, q.z - dz) then
				local loin = { x = q.x + 2 * dx, y = q.y, z = q.z + 2 * dz }
				for _, c in ipairs({ -1, 1 }) do
					local pos = { x = q.x + c * dx, y = q.y, z = q.z + c * dz }
					prises[pos.x .. "," .. pos.y .. "," .. pos.z] = true
					t[#t + 1] = { pos = pos, role = "plaque_pression", poste = loin }
				end
				faites = faites + 1
				break
			end
		end
	end
	if faites == 0 then return nil, "aucune porte à équiper : rien de plat devant et derrière" end
	return { poses = t, portes = faites }
end

-- Tubes ---------------------------------------------------------------------------------------------------------------
-- Ce que l'on sait d'une colonne : { haut, bas } : hauteurs où un tube peut passer ; pied : hauteur (réelle) où l'on
-- s'y tient. Sous une rue ou la place, juste sous le pavage ; sur les deux parcelles, dans les deux premières rangées.
local function colonnes(v, de, a, m)
	local vues = {}
	local function voirie(x, z)
		for _, r in ipairs(v.rues) do
			local e = villes.rect_rue(r)
			if x >= e.x0 and x <= e.x1 and z >= e.z0 and z <= e.z1 then
				return r.niveaux[(r.axe == "x" and x or z) - r.u0]
			end
		end
		for _, p in ipairs(v.parcelles) do
			if p.fonction == "place" and x >= p.x0 and x <= p.x1 and z >= p.z0 and z <= p.z1 then return p.niveau end
		end
	end
	return function(x, z)
		local k = x .. "," .. z
		if vues[k] ~= nil then return vues[k] or nil end
		vues[k] = false
		local y = voirie(x, z)
		if y then
			local n = m.lire(x, y, z)
			local e = n and epaisseur(m.def(m.lire(x, y + 1, z) or ""))
			if n and e and not m.naturel(m.def(n)) then -- pavée, et l'on peut s'y tenir
				vues[k] = { haut = y - 1, bas = e <= 0.3 and y - 2 or y - 1, pied = y + 0.5 + e }
			end
			return vues[k] or nil
		end
		for _, p in ipairs({ de, a }) do
			local n = M.VERS[p.facade]
			local rangee = n[1] < 0 and x - p.x0 or n[1] > 0 and p.x1 - x or n[2] < 0 and z - p.z0 or p.z1 - z
			if x >= p.x0 and x <= p.x1 and z >= p.z0 and z <= p.z1 and rangee <= 1 then
				for h = p.niveau + 3, p.niveau - 3, -1 do
					local d = m.def(m.lire(x, h, z) or "")
					if d and d.walkable ~= false and not d.buildable_to then
						if m.naturel(d) and libre(m, x, h + 1, z) and libre(m, x, h + 2, z) then
							vues[k] = { haut = h, bas = h - 2, pied = h + 0.5, sol = h }
						end
						break
					end
				end
			end
		end
		return vues[k] or nil
	end
end

-- Les places d'un guichet de `n` cases de large au bord de la rue, du milieu de la façade vers ses bouts :
-- { { cases = { { x, z } … }, y (du sol), t (sens) } }. Sur l'herbe seulement : l'allée et le bâtiment restent libres.
local function guichets(p, n, colonne)
	local v, t = M.VERS[p.facade], {}
	local long = v[1] == 0 and p.x1 - p.x0 or p.z1 - p.z0
	for rangee = 0, 1 do
		for u = 0, long - n + 1 do
			for _, sens in ipairs(n > 1 and { 1, -1 } or { 1 }) do
				local g = { cases = {}, t = v[1] == 0 and { sens, 0 } or { 0, sens }, ecart = abs(u + (n - 1) / 2 - long / 2)
					+ 100 * rangee }
				for i = 0, n - 1 do
					local w = sens > 0 and u + i or u + n - 1 - i
					local x = v[1] == 0 and p.x0 + w or v[1] < 0 and p.x0 + rangee or p.x1 - rangee
					local z = v[1] ~= 0 and p.z0 + w or v[2] < 0 and p.z0 + rangee or p.z1 - rangee
					local c = colonne(x, z)
					if not c or not c.sol or g.y and c.sol ~= g.y then g = nil break end
					g.y, g.cases[i + 1] = c.sol, { x = x, z = z }
				end
				if g then g.ordre = #t + 1; t[g.ordre] = g end
			end
		end
	end
	table.sort(t, function(a, b) return a.ecart < b.ecart or a.ecart == b.ecart and a.ordre < b.ordre end)
	return t
end

-- Un poste d'où atteindre ce bloc : dehors, le plus près. Renvoie la case où tenir les pieds, ou nil.
local AUTOUR = {}
for x = -3, 3 do for z = -3, 3 do AUTOUR[#AUTOUR + 1] = { x, z } end end
table.sort(AUTOUR, function(a, b)
	local da, db = a[1] ^ 2 + a[2] ^ 2, b[1] ^ 2 + b[2] ^ 2
	if da ~= db then return da < db end
	if a[1] ~= b[1] then return a[1] < b[1] end
	return a[2] < b[2]
end)
local function poste(colonne, prises, pos)
	for _, d in ipairs(AUTOUR) do
		local x, z = pos.x + d[1], pos.z + d[2]
		local c = colonne(x, z)
		if c and not prises[x .. "," .. z] then
			local dy = c.pied + OEIL - pos.y
			if d[1] ^ 2 + dy ^ 2 + d[2] ^ 2 <= BRAS ^ 2 then return { x = x, y = math.ceil(c.pied), z = z } end
		end
	end
end

local ESSAIS = 3 -- places essayées de chaque côté

-- De l'entrepôt au marché : coffre, injecteur, tube, et l'interrupteur sur le tube ; le tube descend, suit les rues et
-- remonte sous le coffre du marché. droite(param2) -> où pousse l'injecteur. Renvoie { poses, tubes (nombre) }, ou
-- nil, raison.
function M.tubes(v, de, a, m, droite)
	local colonne = colonnes(v, de, a, m)
	local departs, arrivees = guichets(de, 3, colonne), guichets(a, 1, colonne)
	if not departs[1] then return nil, "pas trois cases d'herbe au bord de la rue, devant l'entrepôt" end
	if not arrivees[1] then return nil, "pas une case d'herbe au bord de la rue, devant le marché" end
	local trace, d, g, raison
	for i = 1, min(ESSAIS, #departs) do
		for j = 1, min(ESSAIS, #arrivees) do
			if not trace then
				-- du milieu vers les bouts : des places éloignées les unes des autres, pas trois voisines
				d = departs[1 + floor((i - 1) * (#departs - 1) / max(1, ESSAIS - 1))]
				g = arrivees[1 + floor((j - 1) * (#arrivees - 1) / max(1, ESSAIS - 1))]
				local c, inj, tube = d.cases[1], d.cases[2], d.cases[3]
				local depart, but = { x = tube.x, y = d.y + 1, z = tube.z }, { x = g.cases[1].x, y = g.y, z = g.cases[1].z }
				trace, raison = reseaux.chemin({ depuis = { depart }, vers = but, longueur = M.TUBE_MAX, cases = TUBE_CASES,
					marge = v.cote, marge_y = 40, voisins = { { 0, -1, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 },
						{ 0, 1, 0 } }, sol = function() return true end,
					libre = function(q)
						if q.x == depart.x and q.y == depart.y and q.z == depart.z then return true end
						-- sous son propre coffre ou son injecteur, il s'y brancherait
						if q.x == c.x and q.z == c.z or q.x == inj.x and q.z == inj.z then return false end
						local col = colonne(q.x, q.z)
						if not col or q.y > col.haut or q.y < col.bas then return false end
						local n = m.lire(q.x, q.y, q.z)
						if not n or not m.naturel(m.def(n)) or (m.def(n).liquidtype or "none") ~= "none" then return false end
						for _, w in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
							local nom = m.lire(q.x + w[1], q.y + w[2], q.z + w[3])
							if nom and m.touche_tube(nom) then return false end
						end
						return true
					end,
					but = function(q) return q.x == but.x and q.y == but.y and q.z == but.z end })
			end
		end
	end
	if not trace then return nil, "aucun passage sous les rues : " .. tostring(raison) end
	local t, prises = {}, {}
	for _, c in ipairs(d.cases) do prises[c.x .. "," .. c.z] = true end
	prises[g.cases[1].x .. "," .. g.cases[1].z] = true
	local function poser(x, y, z, x_)
		x_.pos = { x = x, y = y, z = z }
		x_.poste = poste(colonne, prises, x_.pos)
		t[#t + 1] = x_
		return x_.poste ~= nil
	end
	local bon = true
	for i = #trace, 1, -1 do bon = poser(trace[i].x, trace[i].y, trace[i].z, { liaison = "tube" }) and bon end
	local nd, na = M.VERS[de.facade], M.VERS[a.facade]
	local pousse
	for p2 = 0, 3 do
		local q = droite(p2)
		if q[1] == d.t[1] and q[3] == d.t[2] then pousse = p2 end
	end
	local c = d.cases
	bon = poser(g.cases[1].x, g.y + 1, g.cases[1].z, { role = "coffre", param2 = FACE[na[1] .. "," .. na[2]] }) and bon
	bon = poser(c[1].x, d.y + 1, c[1].z, { role = "coffre", param2 = FACE[nd[1] .. "," .. nd[2]] }) and bon
	bon = poser(c[2].x, d.y + 1, c[2].z, { role = "injecteur", param2 = pousse }) and bon
	bon = poser(c[3].x, d.y + 2, c[3].z, { role = "interrupteur", param2 = FACE[nd[1] .. "," .. nd[2]] }) and bon
	if not bon then return nil, "un bout du tube serait hors de portée depuis la rue" end
	return { poses = t, tubes = #trace }
end

-- Courant du télésiège ------------------------------------------------------------------------------------------------
-- Le programme (installations.lua) : `n` grands panneaux, des batteries, leur poste, câblés au moteur. Les places sont
-- des vœux, autour du moteur ; le compilateur prend la case libre la plus proche.
-- zone : { p1, p2 }, où tout doit tenir ; un pas sur deux, pour que les câbles passent entre les machines.
M.SOURCES_MAX = 10
function M.courant(moteur, n, batteries, zone)
	local ronde = {}
	for x = zone.p1.x + 1, zone.p2.x - 1 do for z = zone.p1.z + 1, zone.p2.z - 1 do
		local dx, dz = x - moteur.pos.x, z - moteur.pos.z
		if dx % 2 == 0 and dz % 2 == 0 and abs(dx) + abs(dz) >= 4 and max(abs(dx), abs(dz)) <= 12 then
			ronde[#ronde + 1] = { dx, dz }
		end
	end end
	table.sort(ronde, function(a, b)
		local da, db = a[1] ^ 2 + a[2] ^ 2, b[1] ^ 2 + b[2] ^ 2
		if da ~= db then return da < db end
		if a[1] ~= b[1] then return a[1] < b[1] end
		return a[2] < b[2]
	end)
	if #ronde < n + batteries + 1 then return nil end
	local prog = { elements = { { id = "moteur", existant = moteur.pos, noeud = moteur.noeud, param2 = moteur.param2 } },
		liaisons = {} }
	for i = 1, n + batteries do
		local id = i <= batteries and "batterie" .. i or "panneau" .. i - batteries
		prog.elements[#prog.elements + 1] = { id = id, machine = i <= batteries and "batterie" or "centrale_solaire",
			x = ronde[i][1], z = ronde[i][2] }
		prog.liaisons[i] = { de = "moteur", a = id, type = "cable_lv" }
	end
	prog.elements[#prog.elements + 1] = { id = "poste", machine = "poste_commutation",
		x = ronde[n + batteries + 1][1], z = ronde[n + batteries + 1][2] }
	prog.liaisons[#prog.liaisons + 1] = { de = "moteur", a = "poste", type = "cable_lv" }
	return prog
end
return M
