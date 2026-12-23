-- Ascenseur celevator, modèle relu (docs/OUTILS.md §6, `installer_ascenseur` ; jalon J9) : logique pure, testable
-- sans moteur. Géométrie lue dans les sources du mod : la cabine fait 2 × 3 au sol et 3 de haut (car_*.lua), la
-- porte palière est devant elle (drive_entity.lua, movedoors), la machine de treuil à l'aplomb (carsearch descend
-- jusqu'à la cabine), le variateur en haut à côté du contrôleur (controller.lua, finddrive).
-- Repère local : la façade au sud (−z). x de −1 à 2 et z de 0 à 2 : la gaine ; la cabine en (0..1, 0..2, 0..2) ; les
-- portes en z = −1 ; les murs autour, x = −2 et 3, z = −1 et 3 ; la machinerie au-dessus.
local M = {}

M.CABINES = { standard = "celevator:car_standard", dos_vitre = "celevator:car_glassback",
	metal = "celevator:car_metal", metal_verre = "celevator:car_metal_glassback" }
M.PORTES = { verre = "celevator:hwdoor_glass", acier = "celevator:hwdoor_steel" }
M.ORIENTATION = { sud = 0, ouest = 1, nord = 2, est = 3 } -- param2 (4dir) de la cabine, comme plans/orienter.lua
M.HAUTEUR_DEFAUT = 5
local MACHINERIE = 5 -- la machinerie est à 5 blocs au-dessus du dernier palier

-- D'où travailler (constaté le 2026-12-23 : posé de l'intérieur, Inge se coinçait entre ses rails) : du dehors, à trois
-- blocs du mur, par étages de trois ; dans une gaine déjà bâtie, de son milieu. Renvoie les postes possibles, le
-- préféré d'abord ; tous gardent la case à portée.
local function postes(x, y, z)
	local e = y - y % 3 -- trois rangées depuis la même hauteur : moins de trajets
	local t
	if z == 3 then t = { { x <= 0 and -1 or 2, e, 5 } }
	elseif z <= -1 then t = { { x <= 0 and -1 or 2, e, -4 }, { x <= 0 and -1 or 2, e, -3 } }
	elseif x <= -1 then t = { { -4, e, 1 } }
	elseif x >= 2 then t = { { 5, e, 1 } }
	else t = { { 0, y, -3 } } end
	t[#t + 1] = { x <= 0 and 0 or 1, y, 1 }
	return t
end

-- pieces : { x, y, z, nom, param2, cases = { {x,y,z}… } (tout ce que la pose change), facultatif, role }
-- murs : { {x,y,z, postes}… } ; haut : la case la plus haute. Tout est dans l'ordre de la pose, un côté après l'autre.
function M.generer(etages, hauteur, cabine, portes)
	local pieces, murs, mur_en = {}, {}, {}
	local dernier = (etages - 1) * hauteur
	local ym = dernier + MACHINERIE
	local function piece(x, y, z, nom, p2, role, cases, facultatif)
		pieces[#pieces + 1] = { x = x, y = y, z = z, nom = nom, param2 = p2, role = role, facultatif = facultatif,
			cases = cases or { { x, y, z } }, postes = postes(x, y, z) }
	end
	local function bloc(x, y, z, poste)
		local k = x .. "," .. y .. "," .. z
		if not mur_en[k] then
			mur_en[k] = true
			murs[#murs + 1] = { x, y, z, postes = poste and { poste } or postes(x, y, z) }
		end
	end
	-- la gaine d'abord : rails, ruban (aimants à chaque palier), cabine, portes
	for y = 0, ym - 2 do piece(-1, y, 1, "celevator:guide_rail", 3, "rail", nil, true) end
	for y = 0, ym - 2 do
		piece(2, y, 1, "celevator:guide_rail", 1, "rail", nil, true)
		local palier = (y - 3) % hauteur == 0 and y >= 3 and y - 3 <= dernier
		piece(2, y, 2, palier and "celevator:tape_magnets" or "celevator:tape", 1, "ruban", nil, true)
	end
	local cases = {}
	for x = 0, 1 do for y = 0, 2 do for z = 0, 2 do cases[#cases + 1] = { x, y, z } end end end
	piece(0, 0, 0, M.CABINES[cabine], 0, "cabine", cases)
	for k = 0, etages - 1 do
		local c = {}
		for x = 0, 1 do for y = 0, 2 do c[#c + 1] = { x, k * hauteur + y, -1 } end end
		piece(0, k * hauteur, -1, M.PORTES[portes], 0, "porte", c)
	end
	-- les murs, de bas en haut ; les poutres du treuil ; l'appui du variateur
	local function pan(x1, x2, z1, z2, sauf)
		for y = 0, ym - 1 do
			for x = x1, x2 do for z = z1, z2 do if not (sauf and sauf(x, y)) then bloc(x, y, z) end end end
		end
	end
	local function porte(x, y) return (x == 0 or x == 1) and y % hauteur <= 2 and y <= dernier + 2 end
	pan(-2, -2, 0, 2)
	pan(-2, 0, 3, 3)
	pan(1, 3, 3, 3)
	pan(3, 3, 0, 2)
	pan(1, 3, -1, -1, porte)
	pan(-2, 0, -1, -1, porte)
	for x = -1, 2 do bloc(x, ym - 1, 1, { x, ym, -1 }) end -- debout sur le mur de façade
	bloc(3, ym, 3)
	-- la machinerie
	piece(2, ym, 3, "celevator:controller", 0, "controleur", { { 2, ym, 3 }, { 2, ym + 1, 3 } })
	piece(3, ym + 1, 3, "celevator:drive", 0, "variateur")
	piece(0, ym, 1, "celevator:machine", 0, "treuil", { { 0, ym, 1 }, { -1, ym, 1 }, { 0, ym, 0 } })
	pieces[#pieces].postes = { { 0, ym, -2 }, { 0, ym + 2, 1 } }
	piece(0, ym, 3, "celevator:governor", 0, "regulateur")
	-- un bouton d'appel par palier, à droite de la porte
	for k = 0, etages - 1 do
		piece(2, k * hauteur + 1, -2, k == 0 and "celevator:callbutton_up" or k == etages - 1
			and "celevator:callbutton_down" or "celevator:callbutton_both", 0, "bouton")
		pieces[#pieces].palier = k + 1
	end
	return { pieces = pieces, murs = murs, haut = ym + 1, dernier = dernier }
end

-- Ce qu'on tape dans le contrôleur, écran après écran (controllerfw.lua) : autant de paliers, tous de la même hauteur.
-- Il arrive avec trois paliers ; le palier se choisit dans une liste du haut vers le bas.
function M.saisie(etages, hauteur)
	local t = { { next = "1" }, { simplex = "1" } }
	if etages < 3 then
		t[#t + 1] = { floor = "CHG:1" }
		t[#t + 1] = { remove = "1" }
	end
	for _ = 4, etages do t[#t + 1] = { add = "1" } end
	for i = 1, etages do
		t[#t + 1] = { floor = "CHG:" .. (etages - i + 1) }
		t[#t + 1] = { edit = "1" }
		t[#t + 1] = { save = "1", height = tostring(hauteur), name = tostring(i) }
	end
	t[#t + 1] = { next = "1" }
	return t
end

return M
