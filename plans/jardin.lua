-- Plan paramétrique « jardin » (skill build-design, docs/OUTILS.md §5.1) : logique pure, sans moteur.
-- Jardin clos (côtés impairs, largeur 7 à 15, profondeur 7 à 13) : clôture sur le pourtour, entrée dans l'axe de la
-- façade avant entre deux lumières ; allées en croix (pavées dans le sol) ; au centre, un buisson taillé sur un socle ;
-- quatre buis taillés autour du centre ; quatre parterres en rangées de deux fleurs alternées, une rangée d'herbe
-- entre deux (les allées restent visibles), une lumière à l'angle extérieur de chaque parterre ; au fond de l'allée
-- centrale, deux bancs tournés vers le jardin, entre deux lumières. Repère : plans/commun.lua.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")

local M = {}

M.BORNES = { largeur = { 7, 15 }, profondeur = { 7, 13 } }

-- La structure ne change pas d'un style à l'autre : la palette suffit (le style n'est pas lu).
function M.generer(params)
	local L = commun.impair(params.largeur or 11, M.BORNES.largeur)
	local P = commun.impair(params.profondeur or 9, M.BORNES.profondeur)
	local mx, mz = L - 1, P - 1
	local ax, az = mx / 2, mz / 2
	local c, meta = commun.cases(), { fenetres = 0, lumieres = 8 }

	-- clôture, entrée entre deux lumières
	for x = 0, mx do
		for z = 0, mz do
			if x == 0 or z == 0 or x == mx or z == mz then c.poser(x, 0, z, "cloture") end
		end
	end
	c.poser(ax, 0, 0, "marche", 0) -- seuil de l'entrée (remplace la clôture)
	c.poser(ax - 1, 0, 0, "lumiere_ext")
	c.poser(ax + 1, 0, 0, "lumiere_ext")
	-- allées en croix, dans le sol
	for z = 0, mz - 1 do c.poser(ax, -1, z, "chemin") end
	for x = 1, mx - 1 do c.poser(x, -1, az, "chemin") end
	for dz = 1, 2 do c.poser(ax, -1, -dz, "chemin") end
	-- centre : buisson taillé sur un socle
	c.poser(ax, 0, az, "accent")
	c.poser(ax, 1, az, "haie")
	-- parterres : buis de deux rangs aux angles du croisement, rangées de fleurs (une sur deux, à partir de l'allée)
	for x = 1, mx - 1 do
		for z = 1, mz - 1 do
			if math.abs(x - ax) == 1 and math.abs(z - az) == 1 then
				c.poser(x, 0, z, "haie")
				c.poser(x, 1, z, "haie")
			elseif x ~= ax and z ~= az and math.abs(z - az) % 2 == 1 then
				c.poser(x, 0, z, (x + z) % 2 == 0 and "plante" or "plante2")
			end
		end
	end
	for _, xz in ipairs({ { 1, 1 }, { mx - 1, 1 }, { 1, mz - 1 }, { mx - 1, mz - 1 } }) do
		c.poser(xz[1], 0, xz[2], "lumiere_ext")
	end
	-- fond de l'allée : deux bancs tournés vers l'entrée, entre deux lumières
	c.poser(ax - 1, 0, mz - 1, "marche", 0)
	c.poser(ax + 1, 0, mz - 1, "marche", 0)
	c.poser(ax - 2, 0, mz - 1, "lumiere_ext")
	c.poser(ax + 2, 0, mz - 1, "lumiere_ext")
	return { noeuds = c.liste(), largeur = L, profondeur = P, etages = 1, hauteur = 4,
		emprise = { x0 = 0, z0 = -2, x1 = mx, z1 = mz }, meta = meta }
end

return M
