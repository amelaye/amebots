-- Plan paramétrique « fontaine » (skill build-design, docs/OUTILS.md §5.1) : logique pure, sans moteur.
-- Bassin carré (côté impair 5 à 9) : fond de pierre, margelle de deux rangs (couronnée d'une dalle de pierre en
-- médiéval, de rondins en rustique, de grès en colombages), eau dans le bassin, un rang sous le bord ; au centre, une
-- colonne de 3 rangs (5 ou 6 pour les grandes : elle se voit de toute la place) coiffée d'une source qui retombe dans
-- le bassin (l'eau qui coule tombe aussitôt : elle ne s'étale pas plus loin que la case voisine de la colonne, qui
-- est dans le bassin) ; parvis pavé tout autour, une lumière à chaque coin, des fleurs au milieu de chaque côté.
-- Toute l'eau est à l'intérieur de la margelle (vérifié par .tests/test_plans.lua). Repère : plans/commun.lua.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")

local M = {}

M.BORNES = { largeur = { 5, 9 } }
local COLONNE = { [5] = 3, [7] = 5, [9] = 6 } -- rangées de la colonne centrale, sous la source, selon le côté

local REGLES = {
	medieval = { couronne = "appui", colonne = "accent" },
	rustique = { couronne = "accent", colonne = "base" },
	colombages = { couronne = "mur2", colonne = "mur" },
}

function M.generer(params, style)
	local r = REGLES[style] or REGLES.rustique
	local L = commun.impair(params.largeur or 7, M.BORNES.largeur)
	local m = L - 1
	local centre, colonne = m / 2, COLONNE[L]
	local c, meta = commun.cases(), { fenetres = 0, lumieres = 4 }
	for x = 0, m do
		for z = 0, m do
			if x == 0 or z == 0 or x == m or z == m then
				c.poser(x, 0, z, "base") -- margelle
				c.poser(x, 1, z, r.couronne)
			else
				c.poser(x, -1, z, "base") -- fond du bassin
				c.poser(x, 0, z, "eau")
			end
		end
	end
	for y = 0, colonne - 1 do c.poser(centre, y, centre, r.colonne) end
	c.poser(centre, colonne, centre, "eau")
	-- parvis, lumières aux coins, fleurs au milieu des côtés (dans la terre, au-delà du parvis)
	for i = -1, L do
		for _, xz in ipairs({ { i, -1 }, { i, L }, { -1, i }, { L, i } }) do c.poser(xz[1], -1, xz[2], "chemin") end
	end
	for _, xz in ipairs({ { -1, -1 }, { L, -1 }, { -1, L }, { L, L } }) do c.poser(xz[1], 0, xz[2], "lumiere_ext") end
	for _, xz in ipairs({ { centre, -2 }, { centre, L + 1 }, { -2, centre }, { L + 1, centre } }) do
		c.poser(xz[1], 0, xz[2], "plante")
	end
	return { noeuds = c.liste(), largeur = L, profondeur = L, etages = 1, hauteur = colonne + 3,
		emprise = { x0 = -2, z0 = -2, x1 = L + 1, z1 = L + 1 }, meta = meta }
end

return M
