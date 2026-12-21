-- Conception générative d'Archi (docs/SPEC.md §4.4, docs/OUTILS.md §5.3 ; skill build-design) : logique pure.
-- Le modèle écrit un PROGRAMME architectural (volumes, toits, ouvertures, ornements, abords, matériaux pris dans le
-- catalogue) ; ce module le valide (schéma borné, matériaux du catalogue seulement) et le compile de façon
-- déterministe en formes (plans/formes.lua), en appliquant les principes de composition : soubassement, bandeaux,
-- chaînages d'angle, travées séparées de pilastres (jamais plus de 7 blocs de mur plat), fenêtres centrées dans
-- chaque travée avec appui, porte encadrée avec marche (une porte au sud si le programme n'en prévoit pas), toits
-- qui débordent, une lumière au plafond de chaque étage. Le modèle donne l'intention, le compilateur la forme.
-- Repère : celui de plans/formes.lua (sud = façade avant, z le plus petit ; y = 0 : première rangée).
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")
local formes = dofile(racine .. "/plans/formes.lua")
local maison = dofile(racine .. "/plans/maison.lua")
local catalogue = dofile(racine .. "/plans/catalogue.lua")

local M = {}

M.TOITS = { "deux_pans", "croupe", "pagode", "plat" }
M.FACADES = { "sud", "nord", "est", "ouest" }
M.OUVERTURES = { "porte", "fenetres", "arcades" }
M.ORNEMENTS = { "cheminee", "tourelle", "balcon", "portique", "corniche", "lanterne", "jardinieres", "auvent" }
M.ABORDS = { "chemin", "lanternes", "haie", "jardin", "cloture", "banc" }
M.COTE_MAX = 32
M.VOLUME_MAX = 6000
local NORMALES = { sud = { 0, -1 }, nord = { 0, 1 }, est = { 1, 0 }, ouest = { -1, 0 } }
-- facedir d'une direction horizontale (0 : +Z, 1 : +X, 2 : −Z, 3 : −X)
local function facedir(nx, nz)
	if nz > 0 then return 0 elseif nx > 0 then return 1 elseif nz < 0 then return 2 end
	return 3
end

-- Définition du programme (arguments typés, comme un outil) : les matériaux sont des énumérations du catalogue.
function M.defs(cat)
	local mat = {}
	for role, classe in pairs(catalogue.ROLE_DE) do
		local valeurs = {}
		for _, n in ipairs(cat[classe] or {}) do valeurs[#valeurs + 1] = n end
		if role == "accent" then -- chaînages en rondins : un vrai choix (colombages, rustique)
			for _, n in ipairs(cat.bois or {}) do valeurs[#valeurs + 1] = n end
		end
		if #valeurs > 0 then
			mat[role] = { type = "enum", valeurs = valeurs, requis = role == "mur" or role == "base" or role == "toit" }
		end
	end
	local FAC = { type = "enum", valeurs = M.FACADES }
	return {
		nom = { type = "string", max = 40, requis = true },
		materiaux = { type = "objet", champs = mat, requis = true },
		volumes = { type = "objets", max = 6, requis = true, element = {
			nom = { type = "string", max = 24 },
			x = { type = "number", min = -12, max = 12 }, z = { type = "number", min = -12, max = 12 },
			largeur = { type = "number", min = 5, max = 17, requis = true },
			profondeur = { type = "number", min = 5, max = 17, requis = true },
			etages = { type = "number", min = 1, max = 4, requis = true },
			hauteur_etage = { type = "number", min = 4, max = 5 },
			ouvert = { type = "bool" }, -- rez-de-chaussée ouvert entre ses poteaux (halle, pavillon, kiosque)
			toit = { type = "objet", requis = true, champs = {
				type = { type = "enum", valeurs = M.TOITS, requis = true }, sens = { type = "enum", valeurs = { "x", "z" } },
				debord = { type = "number", min = 0, max = 2 } } },
			ouvertures = { type = "objets", max = 8, element = {
				facade = { type = "enum", valeurs = M.FACADES, requis = true },
				type = { type = "enum", valeurs = M.OUVERTURES, requis = true },
				position = { type = "enum", valeurs = { "centre", "gauche", "droite" } },
				etage = { type = "enum", valeurs = { "rdc", "etages", "tous" } } } },
		} },
		ornements = { type = "objets", max = 12, element = {
			type = { type = "enum", valeurs = M.ORNEMENTS, requis = true },
			volume = { type = "number", min = 1, max = 6 }, facade = FAC } },
		abords = { type = "objets", max = 8, element = {
			type = { type = "enum", valeurs = M.ABORDS, requis = true }, cote = FAC } },
		interieur = { type = "string", max = 200 },
	}
end

-- Palette d'une conception : les matériaux du programme, leurs formes (pentes ou escaliers, angles, dalles) tirées
-- du toit, de l'accent et de la base, et les autres rôles (porte, lumières dehors, clôture, plantes…) d'un style de
-- repli. formes_de(nom) -> { pente, escalier, angle, dalle } (noms réels, ou nil : catalogue.formes_de).
function M.palette(materiaux, repli, formes_de)
	local p = {}
	for role, n in pairs(repli) do p[role] = n end
	for role, n in pairs(materiaux) do p[role] = n end
	p.mur2 = materiaux.mur2 or materiaux.mur
	p.accent = materiaux.accent or materiaux.base
	p.poutre = materiaux.poutre or repli.poutre
	local t = formes_de(materiaux.toit) or {}
	p.toit_escalier, p.toit_angle = t.pente or repli.toit_escalier, t.angle or t.pente or repli.toit_angle
	p.toit_dalle = t.dalle or repli.toit_dalle
	local a = formes_de(p.accent) or formes_de(materiaux.base) or {}
	p.appui = a.dalle or repli.appui
	local b = formes_de(materiaux.base) or {}
	p.marche = b.escalier or repli.marche
	return p
end

-- Géométrie d'un volume validé : bornes, côtés impairs (un milieu), hauteur d'étage.
local function geometrie(v)
	local L = commun.impair(v.largeur, { 5, 17 })
	local P = commun.impair(v.profondeur, { 5, 17 })
	local E = commun.borne(v.etages, { 1, 4 })
	local H = commun.borne(v.hauteur_etage or 4, { 4, 5 })
	local x0, z0 = (v.x or 0) - (L - 1) / 2, (v.z or 0) - (P - 1) / 2
	return { L = L, P = P, E = E, H = H, x0 = x0, z0 = z0, x1 = x0 + L - 1, z1 = z0 + P - 1, haut = E * H, v = v }
end

-- Cases d'une façade, de gauche à droite vu de dehors, et sa normale.
local function facade(g, nom)
	local t = {}
	if nom == "sud" then for x = g.x0, g.x1 do t[#t + 1] = { x, g.z0 } end
	elseif nom == "nord" then for x = g.x1, g.x0, -1 do t[#t + 1] = { x, g.z1 } end
	elseif nom == "ouest" then for z = g.z1, g.z0, -1 do t[#t + 1] = { g.x0, z } end
	else for z = g.z0, g.z1 do t[#t + 1] = { g.x1, z } end end
	return t, NORMALES[nom][1], NORMALES[nom][2]
end

local function v3(x, y, z) return { x = x, y = y, z = z } end

-- Découpe m cases de mur en travées de 2 à max cases séparées d'un poteau : d'abord la découpe symétrique de la maison
-- (nombre impair de travées), sinon le moins de travées possible, le reste réparti du milieu vers les bords.
local function travees(m, max)
	local t = maison.travees(m, max)
	if t then return t end
	for k = 2, m do
		local total = m - (k - 1)
		if total < 2 * k then break end
		if total <= max * k then
			local base, reste = math.floor(total / k), total % k
			t = {}
			for i = 1, k do t[i] = base end
			local milieu = math.floor((k + 1) / 2)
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

-- Compile un programme validé. Renvoie le plan (format des générateurs, avec ancre, murs du volume 1), ou nil, raison.
function M.compiler(prog)
	local F = {}
	local function bloc(x0, y0, z0, x1, y1, z1, role, p2)
		F[#F + 1] = { forme = "bloc", de = v3(x0, y0, z0), a = v3(x1, y1, z1), materiau = role, p2 = p2 }
	end
	local function case(x, y, z, role, p2) bloc(x, y, z, x, y, z, role, p2) end
	local vols = {}
	for i, v in ipairs(prog.volumes) do vols[i] = geometrie(v) end
	local portes = {} -- [volume][facade] = index de la porte sur la façade
	local une_porte = false
	for _, g in ipairs(vols) do
		for _, o in ipairs(g.v.ouvertures or {}) do if o.type == "porte" then une_porte = true end end
	end

	for i, g in ipairs(vols) do
		local ouv, fenetres_demandees = {}, false
		for _, o in ipairs(g.v.ouvertures or {}) do
			ouv[#ouv + 1] = o
			if o.type == "fenetres" then fenetres_demandees = true end
		end
		if i == 1 and not une_porte and not g.v.ouvert then
			ouv[#ouv + 1] = { facade = "sud", type = "porte", position = "centre" }
		end
		-- murs, puis soubassement, bandeaux et planchers par-dessus
		F[#F + 1] = { forme = "boite", de = v3(g.x0, 1, g.z0), a = v3(g.x1, g.haut - 1, g.z1), materiau = "mur",
			creuse = true }
		for s = 0, g.E do
			local y = s * g.H
			F[#F + 1] = { forme = "boite", de = v3(g.x0, y, g.z0), a = v3(g.x1, y, g.z1),
				materiau = s == 0 and "base" or "accent", creuse = true }
			bloc(g.x0 + 1, y, g.z0 + 1, g.x1 - 1, y, g.z1 - 1, "sol")
		end
		for s = 1, g.E do case(math.floor((g.x0 + g.x1) / 2), s * g.H, math.floor((g.z0 + g.z1) / 2), "lumiere") end
		if g.v.ouvert then -- halle, pavillon : sol en damier, une lumière contre chaque poteau d'angle
			for x = g.x0 + 1, g.x1 - 1 do
				for z = g.z0 + 1, g.z1 - 1 do if (x + z) % 2 == 0 then case(x, 0, z, "base") end end
			end
			for _, c in ipairs({ { g.x0 + 1, g.z0 + 1 }, { g.x1 - 1, g.z0 + 1 }, { g.x0 + 1, g.z1 - 1 },
					{ g.x1 - 1, g.z1 - 1 } }) do
				case(c[1], 1, c[2], "lumiere_ext")
			end
		end
		-- façades : travées et pilastres, fenêtres, porte, arcades
		portes[i] = {}
		for _, nom in ipairs(M.FACADES) do
			local cases, nx, nz = facade(g, nom)
			local n = #cases
			local largeurs = travees(n - 2, g.v.ouvert and 4 or 5) -- ouvert : un poteau au moins tous les 4 blocs
			local col, k = { [1] = { poteau = true }, [n] = { poteau = true } }, 2
			for t, w in ipairs(largeurs) do
				for j = 0, w - 1 do col[k + j] = { travee = t, j = j, w = w, debut = k } end
				k = k + w
				if t < #largeurs then col[k] = { poteau = true }; k = k + 1 end
			end
			-- ce que le programme demande sur cette façade
			local veut = { fenetres = {}, arcades = false, porte = nil }
			for _, o in ipairs(ouv) do
				if o.facade == nom then
					if o.type == "fenetres" then veut.fenetres[o.etage or "tous"] = true
					elseif o.type == "arcades" then veut.arcades = true
					elseif o.type == "porte" then veut.porte = o.position or "centre" end
				end
			end
			if not fenetres_demandees then veut.fenetres.tous = true end
			local function etage_a_fenetres(s)
				return veut.fenetres.tous or (s == 0 and veut.fenetres.rdc) or (s > 0 and veut.fenetres.etages)
			end
			-- porte : au milieu, ou au milieu de la première ou de la dernière travée
			local ip
			if veut.porte then
				ip = math.floor((n + 1) / 2)
				if veut.porte ~= "centre" then
					local t = veut.porte == "gauche" and 1 or #largeurs
					for c = 1, n do
						if col[c].travee == t then ip = col[c].debut + math.floor((col[c].w - 1) / 2); break end
					end
				end
				portes[i][nom] = ip
			end
			for c = 1, n do
				local x, z = cases[c][1], cases[c][2]
				local cl = col[c]
				if cl.poteau then
					bloc(x, 1, z, x, g.haut - 1, z, "accent") -- chaînage ou pilastre
				else
					for s = 0, g.E - 1 do
						local y0 = s * g.H
						local ww = cl.w <= 2 and 1 or math.min(3, cl.w - 2)
						local debut = math.floor((cl.w - ww) / 2)
						local dans = cl.j >= debut and cl.j < debut + ww
						local ici_porte = s == 0 and ip and math.abs(c - ip) <= 1
						if s == 0 and g.v.ouvert then
							bloc(x, y0 + 1, z, x, y0 + g.H - 1, z, "vide") -- ouvert : rien entre les poteaux
						elseif s == 0 and veut.arcades and not ici_porte then
							bloc(x, y0 + 1, z, x, y0 + g.H - 2, z, "vide") -- arcades : passage sur toute la travée
							case(x, y0 + g.H - 1, z, "accent")
						elseif dans and not ici_porte and etage_a_fenetres(s) then -- 2 rangs ; 3 sous un étage de 5
							bloc(x, y0 + 2, z, x, y0 + g.H - 2, z, "verre", (nom == "est" or nom == "ouest") and 1 or nil)
							case(x + nx, y0 + 1, z + nz, "appui")
						end
					end
				end
			end
			if ip then
				local x, z = cases[ip][1], cases[ip][2]
				bloc(x, 1, z, x, 2, z, "vide")
				case(x, 1, z, "porte", facedir(nx, nz))
				case(x, 3, z, "accent") -- linteau
				for _, d in ipairs({ -1, 1 }) do
					local cc = cases[ip + d]
					if cc and not col[ip + d].poteau then bloc(cc[1], 1, cc[2], cc[1], 3, cc[2], "accent") end
				end
				case(x + nx, 0, z + nz, "marche", facedir(-nx, -nz))
			end
		end
		-- toit : débord d'un bloc au moins, d'un seul sur un petit volume ; croupe et pagode pas plus hautes qu'environ
		-- 0,6 fois les murs (au-delà, sommet plat : le toit n'écrase pas la maison)
		local t = g.v.toit
		local debord = math.max(1, math.min(t.debord or 1, math.min(g.L, g.P) <= 9 and 1 or 2))
		local plein = math.floor((math.min(g.L, g.P) + 2 * debord - 1) / 2) -- rangs d'un toit qui se referme
		local rangs = (t.type == "croupe" or t.type == "pagode") and math.max(2, math.floor(0.6 * g.haut + 0.5)) or nil
		if t.type == "plat" then -- parapet couleur de mur, rythmé d'un dé d'accent aux angles et tous les 4 blocs
			F[#F + 1] = { forme = "boite", de = v3(g.x0, g.haut + 1, g.z0), a = v3(g.x1, g.haut + 1, g.z1),
				materiau = "mur2", creuse = true }
			for x = g.x0, g.x1 do
				if (x - g.x0) % 4 == 0 or x == g.x1 then
					case(x, g.haut + 1, g.z0, "accent")
					case(x, g.haut + 1, g.z1, "accent")
				end
			end
			for z = g.z0, g.z1 do
				if (z - g.z0) % 4 == 0 or z == g.z1 then
					case(g.x0, g.haut + 1, z, "accent")
					case(g.x1, g.haut + 1, z, "accent")
				end
			end
		else
			F[#F + 1] = { forme = "toit", de = v3(g.x0, g.haut + 1, g.z0), a = v3(g.x1, g.haut + 1, g.z1),
				type = t.type, debord = debord, sens = t.sens, rangs = rangs,
				materiau = prog.materiaux.mur2 and "mur2" or "mur" }
		end
		g.sommet = t.type == "plat" and g.haut + 1 or g.haut + 1 + math.min(plein, rangs or plein)
		-- deux pans : une fenêtre haute dans chaque pignon, et sur un pignon de plus de 7 blocs deux poteaux d'accent
		-- de part et d'autre, coupés à la pente (jamais un mur nu ni un mur plat de plus de 7)
		if t.type == "deux_pans" then
			local le_long_de_x = t.sens == "x" or (t.sens ~= "z" and g.L >= g.P)
			local v0, v1 = le_long_de_x and g.z0 or g.x0, le_long_de_x and g.z1 or g.x1
			local c = (v0 + v1) / 2
			local function poser(bout, v, y, role, p2)
				if le_long_de_x then case(bout, y, v, role, p2) else case(v, y, bout, role, p2) end
			end
			for _, bout in ipairs(le_long_de_x and { g.x0, g.x1 } or { g.z0, g.z1 }) do
				if plein >= 3 then poser(bout, c, g.haut + 2, "verre", le_long_de_x and 1 or nil) end
				if v1 - v0 + 1 > 7 then
					for _, v in ipairs({ c - 2, c + 2 }) do
						for k = 0, plein do
							if v > v0 - debord + k and v < v1 + debord - k then poser(bout, v, g.haut + 1 + k, "accent") end
						end
					end
				end
			end
		end
	end
	-- volumes accolés : l'intérieur de chacun est dégagé (ses rangées entre planchers), on passe de l'un à l'autre
	if #vols > 1 then
		for _, g in ipairs(vols) do
			for y = 1, g.haut - 1 do
				if y % g.H ~= 0 then bloc(g.x0 + 1, y, g.z0 + 1, g.x1 - 1, y, g.z1 - 1, "vide") end
			end
		end
	end
	-- ornements
	for _, o in ipairs(prog.ornements or {}) do
		local g = vols[o.volume or 1] or vols[1]
		local cases, nx, nz = facade(g, o.facade or "sud")
		local n = #cases
		if o.type == "cheminee" then
			-- du foyer au faîtage : près du bout de la façade, rentrée jusqu'à la ligne de faîte (jamais un poteau qui
			-- traverse l'avant-toit), dans la pierre d'accent (la base si l'accent est un tronc)
			local c = cases[math.max(2, n - 2)]
			local prof = (nz ~= 0) and (g.P - 1) / 2 or (g.L - 1) / 2
			local x, z = c[1] - nx * prof, c[2] - nz * prof
			local role = (prog.materiaux.accent or ""):find("tree") and "base" or "accent"
			bloc(x, 1, z, x, g.sommet + 1, z, role)
			case(x, g.sommet + 2, z, "toit_dalle")
		elseif o.type == "tourelle" then
			local c = cases[n]
			F[#F + 1] = { forme = "cylindre", centre = v3(c[1] + nx, 0, c[2] + nz), rayon = 1, hauteur = g.haut + 2,
				materiau = "accent" }
			F[#F + 1] = { forme = "toit", de = v3(c[1] + nx - 1, g.haut + 2, c[2] + nz - 1),
				a = v3(c[1] + nx + 1, g.haut + 2, c[2] + nz + 1), type = "croupe", debord = 1 }
		elseif o.type == "balcon" and g.E >= 2 then
			for d = -1, 1 do
				local c = cases[math.floor((n + 1) / 2) + d]
				if c then
					case(c[1] + nx, g.H, c[2] + nz, "appui")
					case(c[1] + 2 * nx, g.H + 1, c[2] + 2 * nz, "cloture")
					case(c[1] + 2 * nx, g.H, c[2] + 2 * nz, "appui")
				end
			end
		elseif o.type == "portique" then
			for c = 1, n do
				local x, z = cases[c][1], cases[c][2]
				bloc(x + nx, 0, z + nz, x + 2 * nx, 0, z + 2 * nz, "base")
				bloc(x + nx, g.H, z + nz, x + 2 * nx, g.H, z + 2 * nz, "toit_dalle")
				if c % 2 == 1 then bloc(x + 2 * nx, 1, z + 2 * nz, x + 2 * nx, g.H - 1, z + 2 * nz, "accent") end
			end
		elseif o.type == "corniche" then
			F[#F + 1] = { forme = "boite", de = v3(g.x0 - 1, g.haut, g.z0 - 1), a = v3(g.x1 + 1, g.haut, g.z1 + 1),
				materiau = "appui", creuse = true }
		elseif o.type == "lanterne" then
			local ip = portes[o.volume or 1] and portes[o.volume or 1][o.facade or "sud"]
			local c = cases[ip or math.floor((n + 1) / 2)]
			for _, d in ipairs({ -2, 2 }) do
				local cc = cases[(ip or math.floor((n + 1) / 2)) + d]
				if cc then case(cc[1] + nx, 0, cc[2] + nz, "lumiere_ext") end
			end
			case(c[1] + 2 * nx, 0, c[2] + 2 * nz, "chemin")
		elseif o.type == "jardinieres" then
			for c = 2, n - 1, 2 do case(cases[c][1] + nx, 0, cases[c][2] + nz, c % 4 == 0 and "plante" or "plante2") end
		elseif o.type == "auvent" then
			for d = -1, 1 do
				local c = cases[math.floor((n + 1) / 2) + d]
				if c then case(c[1] + nx, 3, c[2] + nz, "appui") end
			end
		end
	end
	-- abords, autour du volume 1 (côté : sa façade)
	local g1 = vols[1]
	for _, a in ipairs(prog.abords or {}) do
		local cote = a.cote or "sud"
		local cases, nx, nz = facade(g1, cote)
		local n = #cases
		local ip = portes[1][cote] or math.floor((n + 1) / 2)
		local px, pz = cases[ip][1], cases[ip][2]
		if a.type == "chemin" then
			for d = 1, 5 do case(px + d * nx, -1, pz + d * nz, "chemin") end
		elseif a.type == "lanternes" then
			for _, d in ipairs({ -2, 2 }) do
				local c = cases[ip + d]
				if c then case(c[1] + 3 * nx, 0, c[2] + 3 * nz, "lumiere_ext") end
			end
		elseif a.type == "haie" then
			for c = 1, n do
				if math.abs(c - ip) > 1 then case(cases[c][1] + 3 * nx, 0, cases[c][2] + 3 * nz, "haie") end
			end
		elseif a.type == "jardin" then
			for c = 1, n do
				if math.abs(c - ip) > 1 then
					for d = 1, 2 do
						case(cases[c][1] + d * nx, 0, cases[c][2] + d * nz, (c + d) % 2 == 0 and "plante" or "plante2")
					end
				end
			end
		elseif a.type == "banc" then
			for _, d in ipairs({ -2, 2 }) do
				local c = cases[ip + d]
				if c then case(c[1] + 4 * nx, 0, c[2] + 4 * nz, "marche", facedir(nx, nz)) end
			end
		elseif a.type == "cloture" then
			local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
			for _, g in ipairs(vols) do
				x0, z0, x1, z1 = math.min(x0, g.x0), math.min(z0, g.z0), math.max(x1, g.x1), math.max(z1, g.z1)
			end
			x0, z0, x1, z1 = x0 - 4, z0 - 4, x1 + 4, z1 + 4
			F[#F + 1] = { forme = "boite", de = v3(x0, 0, z0), a = v3(x1, 0, z1), materiau = "cloture", creuse = true }
			case(px + 4 * nx, 0, pz + 4 * nz, "vide") -- l'entrée, face à la porte
		end
	end
	local plan, err = formes.compiler(F, { formes = 2000, volume = M.VOLUME_MAX })
	if not plan then return nil, err end
	if plan.largeur > M.COTE_MAX or plan.profondeur > M.COTE_MAX then
		return nil, ("trop grand : %d × %d (%d au plus)"):format(plan.largeur, plan.profondeur, M.COTE_MAX)
	end
	plan.murs = { x0 = g1.x0 + plan.ancre.x, z0 = g1.z0 + plan.ancre.z, x1 = g1.x1 + plan.ancre.x,
		z1 = g1.z1 + plan.ancre.z, y0 = 0 }
	plan.fondations = "dessous"
	plan.nom = prog.nom
	return plan
end

return M
