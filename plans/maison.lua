-- Plan paramétrique « maison » (skill build-design, docs/OUTILS.md §5.1) : logique pure, sans moteur.
-- generer(params, style) -> { noeuds = { {x, y, z, role, param2} … }, emprise, hauteur, meta } ; nil, raison.
-- Repère local : façade avant au sud (z = 0, vers −Z), x = 0..largeur−1, z = 0..profondeur−1 ; y = 0 est la première
-- rangée au-dessus du sol (soubassement), le terrain extérieur est en y = −1. L'orientation réelle est appliquée
-- ensuite (plans/orienter.lua). param2 : escaliers et dalles en facedir (0 : monte vers +Z, 1 : +X, 2 : −Z, 3 : −X).
-- Principes appliqués : soubassement ; travées symétriques séparées de poteaux, jamais plus de 7 blocs de mur plat ;
-- bandeau à chaque étage ; fenêtres de 2 rangs centrées dans chaque travée, avec appui et linteau ; porte dans l'axe,
-- encadrée, avec marche, auvent et lumières ; toit à deux pans qui déborde d'un bloc, faîtage, pignons ; cheminée ;
-- abords.
local M = {}

local HAUTEUR_ETAGE = 4 -- plancher + 3 rangées
M.BORNES = { largeur = { 5, 17 }, profondeur = { 5, 13 }, etages = { 1, 3 } }

-- Règles de composition propres à un style (structure, pas matériaux : ceux-là viennent de la palette).
local REGLES = {
	-- colombages : l'enduit domine entre les poutres (allège d'enduit, pas d'appui en saillie)
	colombages = { travee_max = 3, poteau = "poutre", bandeau = "poutre", pignon = "mur", allege = "mur" },
	medieval = { travee_max = 5, poteau = "accent", bandeau = "accent", pignon = "mur2", allege = "accent",
		appui = true },
	rustique = { travee_max = 5, poteau = "poutre", bandeau = "poutre", pignon = "mur2", allege = "accent",
		appui = true },
}

local function impair(n, bornes)
	n = math.max(bornes[1], math.min(bornes[2], math.floor(n)))
	return n % 2 == 1 and n or n - 1
end

-- Découpe un mur de m cases intérieures en un nombre impair de travées symétriques séparées par des poteaux :
-- liste des largeurs, de la plus petite configuration dont toutes les travées font 2 à travee_max cases (sinon une
-- seule travée, si elle fait 7 cases au plus). La travée du milieu reçoit le reste.
function M.travees(m, travee_max)
	for k = 1, 7, 2 do
		local total = m - (k - 1)
		if total >= k * 2 then
			local base = math.floor(total / k)
			local reste = total - base * k
			local t = {}
			for i = 1, k do t[i] = base end
			local milieu = (k + 1) / 2
			if reste % 2 == 1 then t[milieu], reste = t[milieu] + 1, reste - 1 end
			local d = 1
			while reste > 0 do -- par paires symétriques, du milieu vers les bords
				t[milieu - d], t[milieu + d], reste, d = t[milieu - d] + 1, t[milieu + d] + 1, reste - 2, d + 1
			end
			local ok = true
			for _, w in ipairs(t) do ok = ok and w >= 2 and w <= travee_max end
			if ok then return t end
		end
	end
	return m <= 7 and { m } or nil
end

function M.generer(params, style)
	local r = REGLES[style] or REGLES.rustique
	local L = impair(params.largeur or 9, M.BORNES.largeur)
	local P = impair(params.profondeur or 7, M.BORNES.profondeur)
	local etages = math.max(M.BORNES.etages[1], math.min(M.BORNES.etages[2], math.floor(params.etages or 1)))
	local H = HAUTEUR_ETAGE
	local haut = etages * H -- rangée du bandeau supérieur (corniche)
	local cases, meta = {}, { fenetres = 0, lumieres = 0 }

	local function poser(x, y, z, role, p2) cases[x .. "," .. y .. "," .. z] = { x, y, z, role, p2 or 0 } end
	local function role_en(x, y, z) local c = cases[x .. "," .. y .. "," .. z]; return c and c[4] end

	-- Soubassement, planchers, bandeaux
	for x = 0, L - 1 do
		for z = 0, P - 1 do
			local bord = x == 0 or z == 0 or x == L - 1 or z == P - 1
			for s = 0, etages do
				local y = s * H
				if bord then poser(x, y, z, s == 0 and "base" or r.bandeau) else poser(x, y, z, "sol") end
			end
		end
	end

	-- Façades : (longueur, fonction case -> x, z), la façade avant est z = 0
	local facades = {
		{ nom = "avant", n = L, pos = function(i) return i, 0 end },
		{ nom = "arriere", n = L, pos = function(i) return L - 1 - i, P - 1 end },
		{ nom = "gauche", n = P, pos = function(i) return 0, P - 1 - i end },
		{ nom = "droite", n = P, pos = function(i) return L - 1, i end },
	}
	local porte_i = (L - 1) / 2
	for _, f in ipairs(facades) do
		local largeurs = M.travees(f.n - 2, r.travee_max) or { f.n - 2 }
		-- colonnes : poteau ou travée (indice de travée, position dans la travée)
		local colonne, i = { [0] = { poteau = true }, [f.n - 1] = { poteau = true } }, 1
		for t, w in ipairs(largeurs) do
			for j = 0, w - 1 do colonne[i + j] = { travee = t, j = j, w = w } end
			i = i + w
			if t < #largeurs then colonne[i] = { poteau = true }; i = i + 1 end
		end
		local milieu = (#largeurs + 1) / 2
		for s = 0, etages - 1 do
			local y0 = s * H
			for c = 0, f.n - 1 do
				local x, z = f.pos(c)
				local col = colonne[c]
				local fenetre = false
				if not col.poteau then
					-- fenêtre centrée : w − 2 de large (1 si la travée fait 2 : côté du milieu, symétrique), 3 au plus
					local ww = col.w <= 2 and 1 or math.min(3, col.w - 2)
					local debut = col.w <= 2 and (col.travee < milieu and col.w - 1 or 0) or math.floor((col.w - ww) / 2)
					fenetre = col.j >= debut and col.j < debut + ww
				end
				local porte_ici = f.nom == "avant" and s == 0 and c == porte_i
				for y = y0 + 1, y0 + H - 1 do
					local role = col.poteau and r.poteau or "mur"
					if porte_ici and y <= y0 + 2 then
						role = y == y0 + 1 and "porte" or nil -- la porte occupe deux rangées (moitié haute posée par le jeu)
					elseif porte_ici and y == y0 + 3 then
						role = "accent" -- linteau
					elseif fenetre and (y == y0 + 2 or y == y0 + 3) then
						role = "verre"
					elseif fenetre and y == y0 + 1 then
						role = r.allege -- allège
					end
					-- vitre plate : dans le plan du mur (facedir 0 : le long de x ; 1 : le long de z)
					-- porte : facedir de la rue (2 : −Z, au sud), d'où le bot la pose
					local p2 = role == "verre" and (f.nom == "gauche" or f.nom == "droite") and 1 or (role == "porte" and 2)
						or nil
					if role then poser(x, y, z, role, p2) end
				end
				if fenetre then meta.fenetres = meta.fenetres + 1 end
				if fenetre and r.appui then
					local ox, oz = x, z -- appui : dalle dehors, sous la fenêtre
					if f.nom == "avant" then oz = -1 elseif f.nom == "arriere" then oz = P elseif f.nom == "gauche" then
						ox = -1 else ox = L end
					poser(ox, y0 + 1, oz, "appui")
				end
			end
		end
	end
	-- encadrement de la porte, marche, lumières, chemin, fleurs
	for y = 1, 3 do
		for _, dx in ipairs({ -1, 1 }) do
			if role_en(porte_i + dx, y, 0) == "mur" then poser(porte_i + dx, y, 0, "accent") end
		end
	end
	poser(porte_i, 0, -1, "marche", 0)
	poser(porte_i, 3, -1, "appui") -- auvent au-dessus de la porte
	for dz = 2, 4 do poser(porte_i, -1, -dz, "chemin") end
	poser(porte_i, -1, -1, "chemin")
	for _, dx in ipairs({ -2, 2 }) do
		poser(porte_i + dx, 0, -2, "lumiere_ext")
		meta.lumieres = meta.lumieres + 1
	end
	for _, x in ipairs({ 1, L - 2 }) do
		if x ~= porte_i - 2 and x ~= porte_i + 2 then poser(x, 0, -2, "plante") end
	end

	-- Lumières intérieures : au plafond de chaque étage, au centre
	local cx, cz = porte_i, (P - 1) / 2
	for s = 1, etages do
		poser(cx, s * H, cz, "lumiere")
		meta.lumieres = meta.lumieres + 1
	end

	-- Toit à deux pans, faîtage parallèle au plus long côté, débord d'un bloc
	local le_long_de_x = L >= P
	local portee = le_long_de_x and P or L -- côté perpendiculaire au faîtage
	local longueur = le_long_de_x and L or P
	local function case_toit(u, v) -- u : le long du faîtage, v : en travers
		if le_long_de_x then return u, v else return v, u end
	end
	local i = 0
	while true do
		local v1, v2, y = -1 + i, portee - i, haut + 1 + i
		if v1 > v2 then break end
		for u = -1, longueur do
			local x1, z1 = case_toit(u, v1)
			local x2, z2 = case_toit(u, v2)
			if v1 == v2 then
				poser(x1, y, z1, "toit_dalle")
			else
				poser(x1, y, z1, "toit_escalier", le_long_de_x and 0 or 1)
				poser(x2, y, z2, "toit_escalier", le_long_de_x and 2 or 3)
			end
		end
		-- pignons : triangle de mur sous la pente, aux deux bouts
		for v = v1 + 1, v2 - 1 do
			for _, u in ipairs({ 0, longueur - 1 }) do
				local x, z = case_toit(u, v)
				poser(x, y, z, r.pignon)
			end
		end
		i = i + 1
	end
	local faite = haut + 1 + math.floor((portee + 1) / 2)

	-- Cheminée : près du pignon de droite, à l'arrière, de l'étage au-dessus du faîtage
	if params.cheminee ~= false then
		local x, z = case_toit(longueur - 3, portee - 2)
		for y = 1, faite + 1 do poser(x, y, z, y <= haut and "base" or "accent") end
		poser(x, faite + 2, z, "toit_dalle")
	end

	local liste = {}
	for _, c in pairs(cases) do liste[#liste + 1] = c end
	table.sort(liste, function(a, b) -- de bas en haut, puis z, puis x : ordre de construction et déterminisme
		if a[2] ~= b[2] then return a[2] < b[2] end
		if a[3] ~= b[3] then return a[3] < b[3] end
		return a[1] < b[1]
	end)
	meta.porte = { x = porte_i, y = 1, z = 0 }
	return { noeuds = liste, largeur = L, profondeur = P, etages = etages, hauteur = faite + 3,
		emprise = { x0 = -1, z0 = -4, x1 = L, z1 = P }, meta = meta }
end

return M
