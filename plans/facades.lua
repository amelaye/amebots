-- Façades des conceptions d'Archi (skill build-design) : logique pure. Chaque façade se dessine comme si elle regardait
-- le sud, case i de gauche à droite vue de la rue, rangée y, avancée a (0 : le nu du mur, 1 : devant, −1 : dedans) ; le
-- cadre la pose sur son vrai côté et pivote les coupes. Le relief vient de demi-blocs plaqués (pilastres, bandeaux,
-- appuis, volets), de coupes (pied en talus, corbeaux, corniches, arcs) et, en colombage, d'un étage en encorbellement.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local coupes = dofile(racine .. "/plans/coupes.lua")
local maison = dofile(racine .. "/plans/maison.lua")
local P = coupes.PIECES
local M = { coupes = coupes }
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt

M.COTES = { "sud", "nord", "est", "ouest" }
M.QUART = { sud = 0, est = 3, nord = 2, ouest = 1 }

-- travee : largeur au plus ; pilastre : rôle du relief ; fenetre : forme ; appui, volets, corniche ; baie : toute la
-- travée est vitrée ; saillie : encorbellement des étages.
M.STYLES = {
	travees = { travee = 5, chaine = "accent", pilastre = "accent", fenetre = "droite", appui = true, volets = true,
		corniche = true, bandeau = true },
	arcades = { travee = 4, chaine = "accent", pilastre = "accent", fenetre = "arc", appui = true, corniche = true,
		bandeau = true, passages = true },
	colombages = { travee = 5, chaine = "poutre", fenetre = "droite", appui = true, saillie = 1 },
	industrielle = { travee = 5, chaine = "mur", pilastre = "mur", fenetre = "arc", baie = true, appui = true,
		corniche = true,
		bandeau = true, denticules = true },
	steampunk = { travee = 5, chaine = "mur", pilastre = "metal", fenetre = "arc", baie = true, appui = true,
		corniche = true, bandeau = true, rivets = true },
	verriere = { travee = 4, chaine = "metal", pilastre = "metal", fenetre = "droite", baie = true, haute = true,
		corniche = true },
	beton = { travee = 3, chaine = "mur", pilastre = "mur", fenetre = "fente", bandeau = true, corniche = true },
	futuriste = { travee = 5, chaine = "mur", fenetre = "bandeau", neon = true, pans = true },
	haussmann = { travee = 3, chaine = "mur", fenetre = "droite", appui = true, corniche = true, bandeau = true,
		volets = true, commerce = true, balcons = "nobles" },
	brique = { travee = 4, chaine = "mur", pilastre = "mur", fenetre = "arc", appui = true, corniche = true,
		denticules = true, commerce = true, balcons = "secours" },
	balcons = { travee = 5, chaine = "accent", fenetre = "droite", baie = true, haute = true, balcons = "filants" },
}
-- Repris par le schéma du programme (ordre stable).
M.NOMS = {}
for nom in pairs(M.STYLES) do M.NOMS[#M.NOMS + 1] = nom end
table.sort(M.NOMS)

-- Cadre d'une façade ; prise(x, y, z) : la case est dans un autre volume (on n'y accroche rien).
function M.cadre(c, g, nom, prise)
	local q = M.QUART[nom]
	local f = { nom = nom, q = q, n = (nom == "sud" or nom == "nord") and g.L or g.P }
	function f.xz(i, a)
		if nom == "sud" then return g.x0 + i - 1, g.z0 - a elseif nom == "nord" then return g.x1 - i + 1, g.z1 + a
		elseif nom == "est" then return g.x1 + a, g.z0 + i - 1 end
		return g.x0 - a, g.z1 - i + 1
	end
	function f.poser(i, y, a, role, piece)
		local x, z = f.xz(i, a)
		if a > 0 and prise and prise(x, y, z) then return end
		if type(piece) == "table" then
			c.poser(x, y, z, role .. "@" .. piece.forme, coupes.pivoter(piece.p2, q))
		else
			c.poser(x, y, z, role, coupes.pivoter(piece or 0, q))
		end
	end
	function f.role(i, y, a) local x, z = f.xz(i, a) return c.role(x, y, z) end
	-- un autre volume est-il collé devant cette case ?
	function f.bouche(i, y) local x, z = f.xz(i, 1) return prise ~= nil and prise(x, y, z) or false end
	-- toile du sculpteur : x = i, z = −a
	f.toile = { poser = function(i, y, z, role, p2)
		local x, zz = f.xz(i, -z)
		if z < 0 and prise and prise(x, y, zz) then return end
		c.poser(x, y, zz, role, coupes.pivoter(p2 or 0, q))
	end }
	return f
end

-- Découpe m cases de mur en travées de 2 à `large` cases séparées d'un poteau : symétrique et impaire si possible.
function M.travees(m, large)
	local t = maison.travees(m, large)
	if t then return t end
	for k = 2, m do
		local total = m - (k - 1)
		if total < 2 * k then break end
		if total <= large * k then
			local base, reste = floor(total / k), total % k
			t = {}
			for i = 1, k do t[i] = base end
			local milieu = floor((k + 1) / 2)
			for d = 0, k do
				for _, i in ipairs({ milieu - d, k + 1 - milieu + d }) do
					if reste > 0 and t[i] and t[i] == base then t[i], reste = t[i] + 1, reste - 1 end
				end
			end
			return t
		end
	end
	return { m }
end

-- Ouverture en arc : cases i0..i1, rangées y0..y1 ; fleche : hauteur de l'arc. Le mur (rôle) garde ses écoinçons.
function M.arc(f, i0, i1, y0, y1, fleche, role)
	for i = i0, i1 do for y = y0, y1 do f.poser(i, y, 0, "vide") end end
	local milieu, r, naissance = (i0 + i1) / 2, (i1 - i0 + 1) / 2, y1 + 0.5 - fleche
	coupes.sculpter(f.toile, { i0, y0, 0, i1, y1, 0 }, function(u, y)
		if y <= naissance then return false end
		local s = (u - milieu) / r
		return y >= naissance + fleche * sqrt(max(0, 1 - s * s)) - coupes.EPS
	end, role, { massif = true, permises = "face" })
end

-- Une fenêtre dans la travée [debut, debut + w − 1], étage dont le plancher est en y0, H rangées.
local function fenetre(f, g, st, y0, debut, w, forme)
	local bas, haut = y0 + 2, y0 + g.H - 1
	local ww = st.baie and w or (w <= 2 and w or forme == "arc" and min(3, w) or w - 2)
	if forme == "fente" then ww = 1 end
	if st.haute then bas = y0 + (y0 == 0 and 1 or 2) end
	if g.H >= 7 and not st.haute then bas = y0 + 3 end
	local i0 = debut + floor((w - ww) / 2)
	local i1 = i0 + ww - 1
	if forme == "arc" and ww >= 2 then
		local fleche = ww == 2 and 1 or (haut - bas >= 3 and ww / 2 or 1)
		for i = i0, i1 do for y = bas, haut do f.poser(i, y, -1, "verre") end end
		M.arc(f, i0, i1, bas, haut, fleche, g.mur_de(y0))
		if g.H >= 7 and ww % 2 == 1 then f.poser((i0 + i1) / 2, haut, 1, "accent", P.dalle_mur) end -- la clef
	else
		for i = i0, i1 do for y = bas, haut do f.poser(i, y, 0, "verre") end end
		if st.volets and ww < w and w >= 3 then
			for y = bas, haut do
				f.poser(i0 - 1, y, 1, "volet", P.quart_mur)
				f.poser(i1 + 1, y, 1, "volet", P.quart_mur)
			end
		end
	end
	if st.appui then for i = i0, i1 do f.poser(i, bas - 1, 1, "accent", P.quart_haut) end end
	return i0, i1
end

-- Porte (un vantail) ou portail (trois cases de large, en arc, sans vantail) dans l'axe ip.
local function porte(f, g, ip, portail)
	if portail then
		local haut = min(g.H - 1, g.H >= 6 and 5 or 4)
		if g.H <= 4 then haut = 3 end
		for i = ip - 2, ip + 2 do
			for y = 0, haut + 1 do
				f.poser(i, y, 1, "vide")
				if y >= 1 then f.poser(i, y, -1, "vide") end
			end
		end
		for y = 1, haut + 1 do
			for _, d in ipairs({ -2, 2 }) do f.poser(ip + d, y, 0, "accent"); f.poser(ip + d, y, 1, "accent", P.dalle_mur) end
			for d = -1, 1 do if y == haut + 1 and y < g.H then f.poser(ip + d, y, 0, "accent") end end
		end
		M.arc(f, ip - 1, ip + 1, g.autour and 0 or 1, haut, haut >= 4 and 1.5 or 1, "accent")
		for d = -1, 1 do f.poser(ip + d, haut + 1, 1, "accent", P.corniche) end
		if not g.autour then for d = -1, 1 do f.poser(ip + d, 0, 1, "marche", 0) end end
		for _, d in ipairs({ -2, 2 }) do f.poser(ip + d, 0, 1, "base") end
		return 3
	end
	for y = 1, 3 do
		for d = -1, 1 do
			if f.role(ip + d, y, 0) ~= nil then f.poser(ip + d, y, 0, "accent") end
			f.poser(ip + d, y, 1, "vide")
			f.poser(ip + d, y, -1, "vide")
		end
	end
	f.poser(ip, 1, 0, "porte", 2)
	f.poser(ip, 2, 0, "vide")
	for d = -1, 1 do f.poser(ip + d, 3, 1, "toit", P.auvent) end
	f.poser(ip, 0, 1, "marche", 0)
	for _, d in ipairs({ -1, 1 }) do f.poser(ip + d, 0, 1, "base") end
	return 1
end

-- Une façade entière. ouv : ouvertures demandées sur ce côté ; toutes : fenêtres partout. Renvoie l'axe de la porte.
function M.facade(c, g, nom, ouv, toutes, prise)
	local st, f = M.STYLES[g.facade], M.cadre(c, g, nom, prise)
	local n, haut = f.n, g.haut
	local largeurs = M.travees(n - 2, g.v.ouvert and 4 or st.travee)
	local col, bords, k = { [1] = true, [n] = true }, {}, 2
	for t, w in ipairs(largeurs) do
		bords[t] = { k, w }
		k = k + w
		if t < #largeurs then col[k] = true; k = k + 1 end
	end
	local veut, axe, portail = { tous = toutes }, nil, false
	for _, o in ipairs(ouv) do
		if o.type == "fenetres" then veut[o.etage or "tous"] = true
		elseif o.type == "arcades" then veut.arcades = true
		else -- porte, portail : au milieu, ou au milieu de la première ou de la dernière travée
			axe, portail = floor((n + 1) / 2), o.type == "portail" and n >= 7
			if o.position == "gauche" or o.position == "droite" then
				local b = bords[o.position == "gauche" and 1 or #bords]
				axe = b[1] + floor((b[2] - 1) / 2)
			end
			if portail then axe = max(4, min(n - 3, axe)) end
		end
	end
	-- pied du mur en talus, coins compris
	for i = 1, n do f.poser(i, 0, 1, "base", P.fruit) end
	f.poser(n + 1, 0, 1, "base", P.fruit_coin)
	-- chaînes et pilastres
	for i = 1, n do
		if col[i] then
			for y = 1, haut - 1 do
				if y % g.H ~= 0 then f.poser(i, y, 0, st.chaine == "mur" and g.mur_de(y) or st.chaine) end
				if st.pilastre and not (g.saillie > 0 and y >= g.H) and (i > 1 and i < n or not st.pans) then
					f.poser(i, y, 1, st.pilastre, P.dalle_mur)
				end
			end
		end
	end
	-- ouvertures, étage par étage
	for s = 0, g.E - 1 do
		local y0 = s * g.H
		local ici = veut.tous or (s == 0 and veut.rdc) or (s > 0 and veut.etages)
		local passages = s == 0 and (veut.arcades or st.passages and ici and nom == "sud")
		if s == 0 and g.v.ouvert then
			for _, b in ipairs(bords) do
				for i = b[1], b[1] + b[2] - 1 do for y = 1, g.H - 1 do f.poser(i, y, 0, "vide") end end
				if b[2] >= 2 then M.arc(f, b[1], b[1] + b[2] - 1, 1, g.H - 1, 1, "accent") end
				for i = b[1], b[1] + b[2] - 1 do f.poser(i, 0, 1, "marche", 0) end
			end
		elseif st.fenetre == "bandeau" and ici then
			for i = 2, n - 1 do for y = y0 + 2, y0 + g.H - 2 + (g.H < 5 and 1 or 0) do f.poser(i, y, 0, "verre") end end
		else
			for t, b in ipairs(bords) do
				local dedans = s == 0 and axe and axe >= b[1] - 1 and axe <= b[1] + b[2]
					and (portail or b[2] < 5)
				local mitoyen = f.bouche(b[1], y0 + 2) or f.bouche(b[1] + b[2] - 1, y0 + 2) -- ce mur-là reste aveugle
				if not mitoyen and s == 0 and st.commerce and not dedans and nom == "sud" and g.E > 1 then -- boutiques
					for i = b[1], b[1] + b[2] - 1 do
						for y = 1, g.H - 1 do f.poser(i, y, 0, y == g.H - 1 and "poutre" or "verre") end
						f.poser(i, g.H - 1, 1, "volet", P.auvent)
					end
				elseif not mitoyen and passages and b[2] >= 2 and not dedans then
					M.arc(f, b[1], b[1] + b[2] - 1, 1, g.H - 1, 1, g.mur_de(y0))
				elseif not mitoyen and ici and not dedans and not (st.fenetre == "fente" and t % 2 == 0) then
					fenetre(f, g, st, y0, b[1], b[2], g.v.fenetres or st.fenetre)
				end
			end
		end
	end
	if st.balcons and g.E > 1 then M.balcons(f, g, st.balcons, bords, nom) end
	-- bandeaux, corniche
	for s = 1, g.E do
		local y = s * g.H
		if st.saillie and g.saillie > 0 then
			for i = 0, n + 1 do f.poser(i, y, 1, "poutre", (y == g.H or i < 1 or i > n) and 0 or P.dalle_mur) end
		elseif y == haut and st.corniche and not g.v.ouvert then
			for i = 1, n do
				f.poser(i, y, 1, "accent", st.denticules and i % 2 == 0 and P.corbeau or P.corniche)
			end
			f.poser(n + 1, y, 1, "accent", P.corniche_coin)
		elseif y < haut and st.bandeau then
			for i = 1, n do f.poser(i, y, 1, "accent", P.quart_haut) end
		end
		if st.neon then for i = 1, n do f.poser(i, y, 0, i % 4 == 1 and "accent" or "neon") end end
	end
	if st.rivets then -- une frise de métal sous la corniche
		for i = 2, n - 1 do f.poser(i, haut, 0, i % 2 == 0 and "cuivre" or "metal") end
	end
	if st.pans and haut > 1 then for y = 1, haut do f.poser(n, y, 0, "mur", P.pan_droite) end end
	-- pans de bois : poteaux, écharpes, aisseliers et lisses, une case devant le mur des étages
	if g.saillie > 0 then
		for i = 1, n do
			if col[i] then f.poser(i, g.H - 1, 1, "poutre", P.corbeau) end
			f.poser(i, haut, 1, "poutre")
		end
		for s = 1, g.E - 1 do
			local y0 = s * g.H
			for y = y0 + 1, y0 + g.H - 1 do
				f.poser(n + 1, y, 1, "poutre")
				f.poser(0, y, 1, "poutre")
				for i = 2, n - 1 do if col[i] then f.poser(i, y, 1, "poutre", P.dalle_mur) end end
			end
			for t, b in ipairs(bords) do
				local g0, d0 = b[1], b[1] + b[2] - 1
				if t == 1 then g0 = 1 end
				if t == #bords then d0 = n end
				if t == 1 or t == #bords then -- écharpes aux deux bouts seulement : l'enduit reste clair
					f.poser(t == 1 and g0 or d0, y0 + 1, 1, "poutre", t == 1 and P.jambe_gauche or P.jambe_droite)
					f.poser(t == 1 and g0 or d0, y0 + g.H - 1, 1, "poutre", t == 1 and P.aisselle_gauche or P.aisselle_droite)
				end
			end
		end
	end
	if axe then porte(f, g, axe, portail) end
	return axe, f, portail
end

-- Balcons : « nobles » (filants au 2e et au dernier étage), « filants » (loggias à chaque étage, une travée sur deux),
-- « secours » (passerelles et échelles de fer sur la rue, à la new-yorkaise).
function M.balcons(f, g, genre, bords, nom)
	local n = f.n
	for s = 1, g.E - 1 do
		local y = s * g.H
		if genre == "nobles" and (s == min(2, g.E - 1) or s == g.E - 1) then
			for i = 1, n do
				f.poser(i, y, 1, "accent", P.dalle_haute)
				f.poser(i, y + 1, 1, "balustrade", 0)
			end
			for _, b in ipairs(bords) do -- portes-fenêtres
				f.poser(b[1] + floor((b[2] - 1) / 2), y + 1, 0, "verre")
				f.poser(b[1] - 1, y - 1, 1, "accent", P.corbeau)
			end
		elseif genre == "filants" then
			for t, b in ipairs(bords) do
				if (t + s) % 2 == 0 or #bords == 1 then
					for i = b[1], b[1] + b[2] - 1 do
						f.poser(i, y, 1, "mur2", P.dalle_haute)
						f.poser(i, y, 2, "mur2", P.dalle_haute)
						f.poser(i, y + 1, 2, "balustrade", 0)
					end
					for y1 = y + 1, y + g.H - 1 do
						f.poser(b[1], y1, 1, "poutre", P.poteau_gauche)
						f.poser(b[1] + b[2] - 1, y1, 1, "poutre", P.poteau_droite)
					end
				end
			end
		elseif genre == "secours" and nom == "sud" then
			local m = floor((n + 1) / 2)
			for i = m - 1, m + 1 do
				f.poser(i, y, 1, "metal", P.dalle_haute)
				f.poser(i, y, 2, "metal", P.dalle_haute)
				f.poser(i, y + 1, 2, "balustrade", 0)
			end
		end
	end
end

return M
