-- Mesures d'un chantier (logique pure, sans moteur ; docs/OUTILS.md §5 inspecter_chantier ; skill build-design).
-- Le plan (sortie d'un générateur, rôles compris) est comparé au monde réel : blocs en place, matériaux de
-- l'enveloppe, plus long mur plat, rythme des fenêtres, débord du toit, éclairage, raccord au sol, abords. Renvoie des
-- chiffres et des phrases courtes qu'Archi peut corriger (« mur arrière plat sur 11 blocs »).
-- monde(x, y, z) -> nom du nœud en coordonnées LOCALES du plan (façade avant en z = 0), ou nil (carte absente) ;
-- def(nom) -> définition ou nil ; palette : rôle -> nœud attendu ; nommer(nom) -> nom lisible (facultatif).
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local M = {}

M.MUR_PLAT_MAX = 7 -- au-delà, un mur plat est signalé (skill build-design, principe 3)
M.MATERIAUX_MAX = 7 -- murs, bases, chaînes, bois, toit et ses rives

-- Enveloppe visible : la palette « sobre » se juge là (ni le plancher intérieur, ni les abords)
local ENVELOPPE = { base = true, mur = true, mur2 = true, accent = true, poutre = true, toit = true,
	toit_escalier = true, toit_dalle = true, appui = true }
local TOIT = { toit = true, toit_escalier = true, toit_dalle = true, rive = true }
local MUR = { mur = true, mur2 = true }
local FACES = { "avant", "arriere", "gauche", "droite" }

-- Même nœud, ou variante du même (porte : doors:door_wood_a ; vitre reliée : xpanes:bar pour xpanes:bar_flat).
local function meme(vu, attendu)
	return vu == attendu or vu:sub(1, #attendu) == attendu or attendu:sub(1, #vu) == vu
end

-- Famille d'un matériau : une forme découpée compte avec son bloc (stairs:slab_stone_block -> stone_block,
-- moreblocks:slope_straw_outer -> straw, moreblocks:slab_stone_block_quarter -> stone_block).
local FORMES = { "stair_inner_", "stair_outer_", "stair_", "slab_", "slope_", "panel_", "micro_" }
local VARIANTES = { outer = true, inner = true, half = true, raised = true, cut = true, quarter = true, three = true,
	two = true, sides = true, u = true, alt = true }

function M.famille(nom)
	local f = nom:match(":(.+)$") or nom
	for _, prefixe in ipairs(FORMES) do
		if f:sub(1, #prefixe) == prefixe then
			f = f:sub(#prefixe + 1)
			while true do -- variantes de moreblocks, en suffixe
				local reste, mot = f:match("^(.+)_(%w+)$")
				if reste and (VARIANTES[mot] or mot:match("^%d+$")) then f = reste else break end
			end
			return f
		end
	end
	return f
end

-- Forme découpée (escalier, dalle, pente…) plutôt que bloc plein ?
function M.forme(nom) return M.famille(nom) ~= (nom:match(":(.+)$") or nom) end

-- Rectangle des murs : celui que le plan déclare (formes : la dernière boîte), sinon tout le plan.
local function murs(plan)
	return plan.murs or { x0 = 0, z0 = 0, x1 = plan.largeur - 1, z1 = plan.profondeur - 1, y0 = 0 }
end

-- Cases de chaque façade, dans l'ordre le long du mur.
local function face(plan, nom)
	local w, t = murs(plan), {}
	if nom == "avant" then for x = w.x0, w.x1 do t[#t + 1] = { x, w.z0, 0, -1 } end
	elseif nom == "arriere" then for x = w.x1, w.x0, -1 do t[#t + 1] = { x, w.z1, 0, 1 } end
	elseif nom == "gauche" then for z = w.z1, w.z0, -1 do t[#t + 1] = { w.x0, z, -1, 0 } end
	else for z = w.z0, w.z1 do t[#t + 1] = { w.x1, z, 1, 0 } end end
	return t
end

-- Rythme : écarts entre centres de fenêtres réguliers (à 1 près) ou symétriques autour du milieu du mur.
local function rythme(centres, n)
	if #centres < 2 then return true end
	local mini, maxi = math.huge, -math.huge
	for i = 2, #centres do
		local d = centres[i] - centres[i - 1]
		mini, maxi = math.min(mini, d), math.max(maxi, d)
	end
	if maxi - mini <= 1 then return true end
	for i = 1, #centres do
		if math.abs(centres[i] + centres[#centres + 1 - i] - (n - 1)) > 0.01 then return false end
	end
	return true
end

function M.mesurer(plan, palette, monde, def, nommer)
	nommer = nommer or function(n) return n end
	local m = { total = #plan.noeuds, faits = 0, manquants = 0, autres = 0, familles = {}, exemples = {}, lumieres = 0,
		coupes = 0, relief = 0,
		lumieres_ext = 0, abords = { chemin = 0, plante = 0, marche = 0 }, faces = {} }
	local roles = {}
	local tx0, tx1, tz0, tz1
	for _, n in ipairs(plan.noeuds) do
		local x, y, z, role = n[1], n[2], n[3], n[4]
		roles[x .. "," .. y .. "," .. z] = coupes.role(role)
		local attendu, vu = palette[role], monde(x, y, z)
		if attendu == false then m.total = m.total - 1 end -- une coupe que ce matériau n'a pas : rien n'était prévu
		if role:find("@", 1, true) then m.coupes = m.coupes + 1 end
		role = coupes.role(role)
		local d = vu and def(vu)
		local present = vu and attendu and meme(vu, attendu)
		if present then
			m.faits = m.faits + 1
		elseif attendu ~= false and (not vu or vu == "air" or (d and d.buildable_to)) then
			m.manquants = m.manquants + 1
		elseif attendu ~= false then
			m.autres = m.autres + 1
		end
		if vu and vu ~= "air" and not (d and d.buildable_to) and ENVELOPPE[role] then
			local f = M.famille(vu)
			m.familles[f] = (m.familles[f] or 0) + 1
			if not m.exemples[f] or M.forme(m.exemples[f]) then m.exemples[f] = vu end -- le bloc plutôt
		end
		if present then
			if role == "lumiere" then m.lumieres = m.lumieres + 1 end
			if role == "lumiere_ext" then m.lumieres_ext = m.lumieres_ext + 1 end
			if m.abords[role] then m.abords[role] = m.abords[role] + 1 end
		end
		if TOIT[role] then
			tx0, tx1 = math.min(tx0 or x, x), math.max(tx1 or x, x)
			tz0, tz1 = math.min(tz0 or z, z), math.max(tz1 or z, z)
		end
	end
	-- matériaux de la structure
	local total, noms = 0, {}
	for f, c in pairs(m.familles) do total, noms[#noms + 1] = total + c, f end
	table.sort(noms, function(a, b)
		if m.familles[a] ~= m.familles[b] then return m.familles[a] > m.familles[b] end
		return a < b
	end)
	m.materiaux, m.dominant = #noms, noms[1]
	m.part_dominant = total > 0 and math.floor(100 * m.familles[noms[1]] / total + 0.5) or 0
	-- façades : plus long mur plat (même rôle de mur, même nœud attendu) et fenêtres
	m.mur_plat, m.face_plate = 0, nil
	for _, nom in ipairs(FACES) do
		local cases = face(plan, nom)
		local f = { mur_plat = 0, fenetres = 0, rythme = true, murs = 0 }
		local colonnes = {}
		for y = 0, plan.hauteur do
			local suite, avant = 0, nil
			for i, c in ipairs(cases) do
				local role = roles[c[1] .. "," .. y .. "," .. c[2]]
				if role and MUR[role] then
					f.murs = f.murs + 1
					-- un pilastre, un volet, un appui devant le mur : ce n'est plus un mur plat
					if roles[(c[1] + (c[3] or 0)) .. "," .. y .. "," .. (c[2] + (c[4] or 0))] then
						m.relief, suite = m.relief + 1, 0
					else
						suite = (role == avant) and suite + 1 or 1
					end
					f.mur_plat = math.max(f.mur_plat, suite)
				else
					suite = 0
				end
				avant = role
				if role == "verre" then colonnes[i] = true end
			end
		end
		local centres, i = {}, 1
		while i <= #cases do
			if colonnes[i] then
				local j = i
				while colonnes[j + 1] do j = j + 1 end
				centres[#centres + 1] = (i + j) / 2 - 1
				i = j + 1
			else
				i = i + 1
			end
		end
		f.fenetres, f.rythme = #centres, rythme(centres, #cases)
		f.longueur = #cases
		m.faces[nom] = f
		if f.mur_plat > m.mur_plat then m.mur_plat, m.face_plate = f.mur_plat, nom end
	end
	-- débord du toit : le plus petit des quatre côtés
	local w = murs(plan)
	if tx0 then
		m.debord = math.min(w.x0 - tx0, tx1 - w.x1, w.z0 - tz0, tz1 - w.z1)
	end
	-- raccord au sol : sous le pourtour (chaque case une fois), en y = −1, du praticable (fondations ou terrain)
	m.flottantes = 0
	local vues = {}
	for _, nom in ipairs(FACES) do
		for _, c in ipairs(face(plan, nom)) do
			local k = c[1] .. "," .. c[2]
			local dessous = not vues[k] and monde(c[1], (w.y0 or 0) - 1, c[2])
			vues[k] = true
			local d = dessous and def(dessous)
			if dessous and not (d and d.walkable) then m.flottantes = m.flottantes + 1 end
		end
	end
	m.phrases = M.phrases(m, nommer)
	return m
end

local NOMS_FACES = { avant = "avant", arriere = "arrière", gauche = "gauche", droite = "droite" }

-- Phrases courtes pour le modèle : d'abord ce qui manque, puis ce qui est à reprendre, puis ce qui va bien.
function M.phrases(m, nommer)
	local t = {}
	if m.manquants + m.autres == 0 then
		t[#t + 1] = ("%d/%d blocs en place"):format(m.faits, m.total)
	else
		t[#t + 1] = ("%d/%d blocs en place, %d manquent, %d remplacés par autre chose"):format(m.faits, m.total,
			m.manquants, m.autres)
	end
	if m.materiaux > M.MATERIAUX_MAX then
		t[#t + 1] = ("%d matériaux, c'est beaucoup (%d au plus)"):format(m.materiaux, M.MATERIAUX_MAX)
	elseif m.dominant then
		t[#t + 1] = ("%d matériaux, surtout %s (%d %%)"):format(m.materiaux, nommer(m.exemples[m.dominant]),
			m.part_dominant)
	end
	if m.mur_plat > M.MUR_PLAT_MAX then
		t[#t + 1] = ("mur %s plat sur %d blocs : ajoute un poteau ou une fenêtre"):format(NOMS_FACES[m.face_plate],
			m.mur_plat)
	end
	for _, nom in ipairs(FACES) do
		local f = m.faces[nom]
		if f.fenetres == 0 and f.longueur >= 5 and f.murs > 0 then -- un kiosque ou un jardin n'a pas de mur
			t[#t + 1] = ("façade %s sans fenêtre"):format(NOMS_FACES[nom])
		elseif not f.rythme then
			t[#t + 1] = ("fenêtres de la façade %s irrégulières"):format(NOMS_FACES[nom])
		end
	end
	if m.debord then
		t[#t + 1] = m.debord >= 1 and ("toit débordant de %d bloc(s)"):format(m.debord)
			or "toit sans débord : il écrase la façade"
	end
	if m.flottantes > 0 then t[#t + 1] = ("flotte sur %d colonne(s) : fondations à reprendre"):format(m.flottantes) end
	t[#t + 1] = ("%d lumière(s) dedans, %d dehors"):format(m.lumieres, m.lumieres_ext)
	local a = m.abords
	if a.chemin + a.plante + a.marche == 0 then
		t[#t + 1] = "pas d'abords : ni chemin ni plantes"
	else
		t[#t + 1] = ("abords : %d pavé(s) de chemin, %d plante(s)"):format(a.chemin, a.plante)
	end
	return t
end

return M
