-- Briques communes des plans paramétriques (logique pure, sans moteur ; skill build-design). Repère local : voir
-- plans/maison.lua (façade avant au sud en z = 0, y = 0 première rangée au-dessus du sol, terrain en y = −1).
-- param2 des escaliers : facedir (0 : monte vers +Z, 1 : +X, 2 : −Z, 3 : −X).
local M = {}

-- Nombre impair ramené dans ses bornes (un côté impair a un milieu : porte, axe, symétrie).
function M.impair(n, bornes)
	n = math.max(bornes[1], math.min(bornes[2], math.floor(n)))
	return n % 2 == 1 and n or n - 1
end

function M.borne(n, bornes) return math.max(bornes[1], math.min(bornes[2], math.floor(n))) end

-- Cases d'un plan : une seule par position (la dernière posée gagne), liste triée de bas en haut, puis z, puis x
-- (ordre de construction et déterminisme).
function M.cases()
	local c = { t = {} }
	function c.poser(x, y, z, role, p2) c.t[x .. "," .. y .. "," .. z] = { x, y, z, role, p2 or 0 } end
	function c.role(x, y, z)
		local v = c.t[x .. "," .. y .. "," .. z]
		return v and v[4]
	end
	function c.liste()
		local l = {}
		for _, v in pairs(c.t) do l[#l + 1] = v end
		table.sort(l, function(a, b)
			if a[2] ~= b[2] then return a[2] < b[2] end
			if a[3] ~= b[3] then return a[3] < b[3] end
			return a[1] < b[1]
		end)
		return l
	end
	return c
end

-- Toit en pyramide (en croupe sur un rectangle) couvrant x0..x1 × z0..z1 (débord compris), premier rang en y :
-- chaque rang rentre d'un bloc, pans (pentes ou escaliers) montant vers le centre, pièces d'angle aux coins (pointe
-- vers le centre : facedir 1 au sud-ouest, 0 au sud-est, 3 au nord-est, 2 au nord-ouest, lu dans les boîtes de
-- moreblocks et de stairs) ; le dernier rang (une case ou une ligne) en dalles.
-- rangs (facultatif) : au plus tant de rangs d'escaliers, puis un sommet plat en dalles (toit bas, en pavillon).
-- Largeur ou profondeur paire : les deux derniers pans se touchent, il n'y a pas de ligne de dalles. Cette boucle-là ne
-- finissait jamais, et le serveur restait figé (son serveur, 2026-12-31). Renvoie le y du sommet.
function M.toit_pyramide(c, x0, z0, x1, z1, y, rangs)
	local n = 0
	while true do
		if x0 > x1 or z0 > z1 then return y - 1 end
		if x0 == x1 or z0 == z1 or (rangs and n == rangs) then
			for x = x0, x1 do
				for z = z0, z1 do c.poser(x, y, z, "toit_dalle") end
			end
			return y
		end
		for x = x0 + 1, x1 - 1 do
			c.poser(x, y, z0, "toit_escalier", 0)
			c.poser(x, y, z1, "toit_escalier", 2)
		end
		for z = z0 + 1, z1 - 1 do
			c.poser(x0, y, z, "toit_escalier", 1)
			c.poser(x1, y, z, "toit_escalier", 3)
		end
		c.poser(x0, y, z0, "toit_angle", 1)
		c.poser(x1, y, z0, "toit_angle", 0)
		c.poser(x1, y, z1, "toit_angle", 3)
		c.poser(x0, y, z1, "toit_angle", 2)
		x0, z0, x1, z1, y, n = x0 + 1, z0 + 1, x1 - 1, z1 - 1, y + 1, n + 1
	end
end

-- Abords d'une entrée en (px, ·, 0), façade avant : marche, chemin de 4 pavés, deux lumières à 2 blocs de l'axe ;
-- auvent (facultatif) : dalles au-dessus de la porte, sur tant de blocs de large. Renvoie le nombre de lumières posées.
function M.entree(c, px, auvent)
	if auvent then
		for dx = -math.floor(auvent / 2), math.floor(auvent / 2) do c.poser(px + dx, 3, -1, "appui") end
	end
	c.poser(px, 0, -1, "marche", 0)
	for dz = 1, 4 do c.poser(px, -1, -dz, "chemin") end
	for _, dx in ipairs({ -2, 2 }) do c.poser(px + dx, 0, -2, "lumiere_ext") end
	return 2
end

-- Un plan à partir de cases posées en coordonnées libres : le « vide » creuse, le coin minimal vient en (0, ·, 0),
-- l'ancre dit où tombe le lieu demandé, les fenêtres et les lumières sont comptées. volume : blocs au plus. Renvoie le
-- plan, ou nil, raison.
function M.plan(c, volume)
	-- « vide » : creuse dans les formes précédentes ; il ne reste que des blocs
	for k, v in pairs(c.t) do if v[4] == "vide" then c.t[k] = nil end end
	local noeuds = c.liste()
	if #noeuds == 0 then return nil, "rien à construire" end
	if #noeuds > volume then return nil, ("trop de blocs (%d, %d au plus)"):format(#noeuds, volume) end
	-- recalé pour que le coin minimal soit en (0, ·, 0) ; ancre : où tombe le lieu demandé
	local x0, z0, x1, z1, y1 = math.huge, math.huge, -math.huge, -math.huge, -math.huge
	for _, n in ipairs(noeuds) do
		x0, z0 = math.min(x0, n[1]), math.min(z0, n[3])
		x1, z1, y1 = math.max(x1, n[1]), math.max(z1, n[3]), math.max(y1, n[2])
	end
	local meta = { fenetres = 0, lumieres = 0 }
	for _, n in ipairs(noeuds) do
		n[1], n[3] = n[1] - x0, n[3] - z0
		if n[4] == "verre" then meta.fenetres = meta.fenetres + 1 end
		if n[4] == "lumiere" then meta.lumieres = meta.lumieres + 1 end
	end
	return { noeuds = noeuds, largeur = x1 - x0 + 1, profondeur = z1 - z0 + 1, etages = 1, hauteur = y1 + 2,
		emprise = { x0 = 0, z0 = 0, x1 = x1 - x0, z1 = z1 - z0 }, ancre = { x = -x0, z = -z0 },
		fondations = "dessous", meta = meta }
end

-- Ce qui est posé au sol autour d'un bâtiment, et qu'on raccourcit sans rien abîmer : l'allée, les lanternes, la haie…
local AU_SOL = { chemin = true, lumiere_ext = true, haie = true, plante = true, plante2 = true, cloture = true }
local function au_sol(n) return AU_SOL[n[4]] and n[2] <= 0 end

-- Emprise de ce qui est bâti, abords exceptés : { x0, z0, x1, z1 }.
function M.bati(plan)
	local e = { x0 = math.huge, z0 = math.huge, x1 = -math.huge, z1 = -math.huge }
	for _, n in ipairs(plan.noeuds) do
		if not au_sol(n) then
			e.x0, e.z0 = math.min(e.x0, n[1]), math.min(e.z0, n[3])
			e.x1, e.z1 = math.max(e.x1, n[1]), math.max(e.z1, n[3])
		end
	end
	return e
end

-- Les abords ramenés dans ce rectangle (repère du plan) ; le bâti, lui, ne se coupe pas. Le plan est modifié (coin
-- minimal en (0, 0), ancre et murs déplacés d'autant). Renvoie le plan, ou nil si le bâti lui-même dépasse.
function M.rogner(plan, x0, z0, x1, z1)
	local b = M.bati(plan)
	if b.x0 < x0 or b.z0 < z0 or b.x1 > x1 or b.z1 > z1 then return nil end
	local t, g = {}, { x0 = math.huge, z0 = math.huge, x1 = -math.huge, z1 = -math.huge }
	for _, n in ipairs(plan.noeuds) do
		if n[1] >= x0 and n[1] <= x1 and n[3] >= z0 and n[3] <= z1 then
			t[#t + 1] = n
			g.x0, g.z0, g.x1, g.z1 = math.min(g.x0, n[1]), math.min(g.z0, n[3]), math.max(g.x1, n[1]), math.max(g.z1, n[3])
		end
	end
	if #t == #plan.noeuds then return plan end
	plan.rogne = { x0, z0, x1, z1 } -- de quoi refaire le même plan (outils/construction.lua, inspecter_chantier)
	for _, n in ipairs(t) do n[1], n[3] = n[1] - g.x0, n[3] - g.z0 end
	plan.noeuds, plan.largeur, plan.profondeur = t, g.x1 - g.x0 + 1, g.z1 - g.z0 + 1
	plan.emprise = { x0 = 0, z0 = 0, x1 = g.x1 - g.x0, z1 = g.z1 - g.z0 }
	if plan.ancre then plan.ancre = { x = plan.ancre.x - g.x0, z = plan.ancre.z - g.z0 } end
	local m = plan.murs
	if m then m.x0, m.x1, m.z0, m.z1 = m.x0 - g.x0, m.x1 - g.x0, m.z0 - g.z0, m.z1 - g.z0 end
	return plan
end

-- Un plan ramené à une façade et une profondeur données (une parcelle) : la place qui reste va d'abord devant, pour
-- l'allée, et se partage de chaque côté. Seulement pour un plan « à ancre » (conceptions, formes) ; nil : trop grand.
function M.tailler(plan, largeur, profondeur)
	if plan.largeur <= largeur and plan.profondeur <= profondeur then return plan end
	if not plan.ancre then return nil end
	local b = M.bati(plan)
	local fx, fz = largeur - (b.x1 - b.x0 + 1), profondeur - (b.z1 - b.z0 + 1)
	if fx < 0 or fz < 0 then return nil end
	local gauche, devant = math.min(b.x0, math.floor(fx / 2)), math.min(b.z0, fz)
	gauche = math.max(gauche, fx - (plan.largeur - 1 - b.x1)) -- ce que la droite n'emploie pas
	gauche = math.min(gauche, fx)
	return M.rogner(plan, b.x0 - gauche, b.z0 - devant, b.x1 + fx - gauche, b.z1 + fz - devant)
end

return M
