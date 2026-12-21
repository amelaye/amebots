-- Plan paramétrique « tour » (skill build-design, docs/OUTILS.md §5.1) : logique pure, sans moteur.
-- Base carrée (côté impair 5 à 9), 2 à 4 étages de 4 blocs : soubassement, chaînages d'angle sur toute la hauteur,
-- bandeau à chaque étage, une fenêtre étroite de 2 rangs au milieu de chaque façade et à chaque étage (au
-- rez-de-chaussée de la façade avant, la porte dans l'axe, avec son linteau), appuis dehors ; au sommet, créneaux sur
-- un encorbellement d'un bloc, une lumière à chaque coin de la plate-forme (médiéval), ou toit en pyramide qui
-- déborde d'un bloc (rustique, colombages) ; une lumière au plafond de chaque étage ; une échelle d'étage en étage
-- (jusqu'aux créneaux) ; auvent sur la porte, marche, chemin et lumières devant. Repère : plans/commun.lua.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")

local M = {}

local H = 4 -- plancher + 3 rangées
M.BORNES = { largeur = { 5, 9 }, etages = { 2, 4 } }

local REGLES = {
	medieval = { angle = "accent", bandeau = "accent", sommet = "creneaux", appui = true },
	rustique = { angle = "poutre", bandeau = "poutre", sommet = "pyramide", appui = true },
	colombages = { angle = "poutre", bandeau = "poutre", sommet = "pyramide" },
}

function M.generer(params, style)
	local r = REGLES[style] or REGLES.rustique
	local L = commun.impair(params.largeur or 7, M.BORNES.largeur)
	local etages = commun.borne(params.etages or 3, M.BORNES.etages)
	local m, haut = L - 1, etages * H
	local axe = m / 2
	local c, meta = commun.cases(), { fenetres = 0, lumieres = 0 }

	-- soubassement, planchers, bandeaux ; une lumière au plafond de chaque étage
	for x = 0, m do
		for z = 0, m do
			local bord = x == 0 or z == 0 or x == m or z == m
			for s = 0, etages do
				if bord then c.poser(x, s * H, z, s == 0 and "base" or r.bandeau) else c.poser(x, s * H, z, "sol") end
			end
		end
	end
	for s = 1, etages do
		c.poser(axe, s * H, axe, "lumiere")
		meta.lumieres = meta.lumieres + 1
	end

	-- façades : (x, z) de la case i, normale vers l'extérieur
	local facades = {
		{ nom = "avant", pos = function(i) return i, 0 end, nx = 0, nz = -1 },
		{ nom = "arriere", pos = function(i) return m - i, m end, nx = 0, nz = 1 },
		{ nom = "gauche", pos = function(i) return 0, m - i end, nx = -1, nz = 0 },
		{ nom = "droite", pos = function(i) return m, i end, nx = 1, nz = 0 },
	}
	for _, f in ipairs(facades) do
		local cote = f.nom == "gauche" or f.nom == "droite"
		for s = 0, etages - 1 do
			local y0 = s * H
			local porte = f.nom == "avant" and s == 0
			for i = 0, m do
				local x, z = f.pos(i)
				for y = y0 + 1, y0 + H - 1 do
					local role = "mur"
					if i == 0 or i == m then
						role = r.angle
					elseif i == axe and porte then
						role = (y == y0 + 1 and "porte") or (y == y0 + 3 and "accent") or nil -- moitié haute : le jeu
					elseif i == axe and (y == y0 + 2 or y == y0 + 3) then
						role = "verre"
					end
					if role then c.poser(x, y, z, role, role == "verre" and cote and 1 or (role == "porte" and 2) or nil) end
				end
				if i == axe and not porte then
					meta.fenetres = meta.fenetres + 1
					if r.appui then c.poser(x + f.nx, y0 + 1, z + f.nz, "appui") end
				end
			end
		end
	end

	-- échelle contre le mur nord, dans l'angle ouest (loin des fenêtres) : à travers chaque plancher, jusqu'à la
	-- plate-forme des créneaux ou jusqu'au dernier étage sous la pyramide (wallmounted 4 : portée par le mur au nord)
	local dernier = r.sommet == "creneaux" and haut or (etages - 1) * H
	for y = 1, dernier do c.poser(1, y, m - 1, "echelle", 4) end

	-- sommet
	local sommet
	if r.sommet == "creneaux" then
		-- encorbellement d'un bloc au niveau du dernier plancher, parapet, merlons un sur deux (coins compris)
		for i = -1, L do
			for _, xz in ipairs({ { i, -1 }, { i, L }, { -1, i }, { L, i } }) do
				local x, z = xz[1], xz[2]
				c.poser(x, haut, z, "accent")
				c.poser(x, haut + 1, z, "mur")
				if (i + 1) % 2 == 0 then c.poser(x, haut + 2, z, "mur") end
			end
		end
		for _, xz in ipairs({ { 0, 0 }, { m, 0 }, { 0, m }, { m, m } }) do c.poser(xz[1], haut + 1, xz[2], "lumiere_ext") end
		meta.lumieres = meta.lumieres + 4
		sommet = haut + 2
	else
		sommet = commun.toit_pyramide(c, -1, -1, L, L, haut + 1)
	end

	meta.lumieres = meta.lumieres + commun.entree(c, axe, 3)
	meta.porte = { x = axe, y = 1, z = 0 }
	return { noeuds = c.liste(), largeur = L, profondeur = L, etages = etages, hauteur = sommet + 2,
		emprise = { x0 = -1, z0 = -4, x1 = L, z1 = L }, meta = meta }
end

return M
