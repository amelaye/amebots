-- Plan paramétrique « kiosque » (skill build-design, docs/OUTILS.md §5.1) : logique pure, sans moteur.
-- Pavillon ouvert sur une estrade carrée (côté impair 5 à 9) : poteaux de 4 rangs (5 à partir de 7 de côté, pour
-- voir le banc et la lanterne sous le toit) aux angles et au milieu des côtés (de part et d'autre de l'entrée sur la
-- façade avant, à partir de 7), en pierre (médiéval) ou en bois ; garde-corps
-- bas entre eux, ouvert dans l'axe de la façade avant ; ceinture ; toit bas en pavillon (trois rangs de pentes qui
-- débordent d'un bloc, petit sommet plat) ; lanterne sous le sommet ; banc au fond (à partir de 7) ; marche, chemin et
-- lumières devant. Repère : plans/commun.lua.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")

local M = {}

M.BORNES = { largeur = { 5, 9 } }
local RANGS = 3 -- rangs de pente du toit, puis un petit sommet plat (3 × 3 à 7 de côté)

local REGLES = {
	medieval = { poteau = "accent", ceinture = "base" },
	rustique = { poteau = "poutre", ceinture = "accent" },
	colombages = { poteau = "poutre", ceinture = "mur" },
}

function M.generer(params, style)
	local r = REGLES[style] or REGLES.rustique
	local L = commun.impair(params.largeur or 7, M.BORNES.largeur)
	local m = L - 1
	local axe = m / 2
	local HAUT = L >= 7 and 6 or 5 -- ceinture
	local c, meta = commun.cases(), { fenetres = 0, lumieres = 0 }

	-- estrade
	for x = 0, m do
		for z = 0, m do
			c.poser(x, 0, z, (x == 0 or z == 0 or x == m or z == m) and "base" or "sol")
		end
	end
	-- pourtour : poteaux, garde-corps, entrée ; ceinture
	local function poteau(i, avant)
		if i == 0 or i == m then return true end
		if L < 7 then return false end
		if avant then return i == axe - 1 or i == axe + 1 end
		return i == axe
	end
	local cotes = {
		{ avant = true, pos = function(i) return i, 0 end },
		{ pos = function(i) return i, m end },
		{ pos = function(i) return 0, i end },
		{ pos = function(i) return m, i end },
	}
	for _, f in ipairs(cotes) do
		for i = 0, m do
			local x, z = f.pos(i)
			if poteau(i, f.avant) then
				for y = 1, HAUT - 1 do c.poser(x, y, z, r.poteau) end
			elseif not (f.avant and i == axe) then
				c.poser(x, 1, z, "cloture")
			end
			c.poser(x, HAUT, z, r.ceinture)
		end
	end
	-- banc au fond, tourné vers l'entrée (le dossier contre le garde-corps)
	if L >= 7 then
		for x = axe - 1, axe + 1 do c.poser(x, 1, m - 1, "marche", 0) end
	end
	-- toit, lanterne sous le sommet plat
	local sommet = commun.toit_pyramide(c, -1, -1, L, L, HAUT + 1, RANGS)
	c.poser(axe, sommet - 1, axe, "lumiere")
	meta.lumieres = 1 + commun.entree(c, axe)
	return { noeuds = c.liste(), largeur = L, profondeur = L, etages = 1, hauteur = sommet + 2,
		emprise = { x0 = -1, z0 = -4, x1 = L, z1 = L }, meta = meta }
end

return M
