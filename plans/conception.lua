-- Conception générative d'Archi (docs/SPEC.md §4.4, docs/OUTILS.md §5.3 ; skill build-design) : logique pure.
-- Le modèle écrit un PROGRAMME architectural : volumes, toits, façades, ornements, abords, une ambiance et des
-- matériaux
-- pris dans le catalogue. Ce module le valide (schéma borné) et le compile de façon déterministe. Le modèle donne
-- l'intention et le goût ; la technique est ici : façades en relief (plans/facades.lua), toits à noues et lucarnes
-- (plans/toits.lua), ornements et ouvrages d'industrie (plans/ornements.lua), toutes les coupes de moreblocks
-- (plans/coupes.lua).
-- Repère : sud = façade avant, z le plus petit ; y = 0 : première rangée au-dessus du sol.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")
local coupes = dofile(racine .. "/plans/coupes.lua")
local toits = dofile(racine .. "/plans/toits.lua")
local facades = dofile(racine .. "/plans/facades.lua")
local ornements = dofile(racine .. "/plans/ornements.lua")
local interieurs = dofile(racine .. "/plans/interieurs.lua")
local catalogue = dofile(racine .. "/plans/catalogue.lua")
local palettes = dofile(racine .. "/palettes.lua")

local M = { coupes = coupes }
local floor, max, min = math.floor, math.max, math.min

M.TOITS = toits.TYPES
M.FACADES = { "sud", "nord", "est", "ouest" }
M.STYLES_FACADE = facades.NOMS
M.OUVERTURES = { "porte", "portail", "fenetres", "arcades" }
M.ORNEMENTS = ornements.TYPES
M.ABORDS = { "chemin", "lanternes", "haie", "jardin", "cloture", "banc" }
M.COTE_MAX = 32
M.VOLUME_MAX = 8000
M.HAUT_MAX = 32

-- Définition du programme (arguments typés, comme un outil) : les matériaux sont des énumérations du catalogue.
-- ambiances : noms des ambiances connues (livres de départ et carnet) ; sans elles, celles de palettes.lua.
function M.defs(cat, ambiances)
	local mat = {}
	for role, classe in pairs(catalogue.ROLE_DE) do
		local valeurs = {}
		for _, n in ipairs(cat[classe] or {}) do valeurs[#valeurs + 1] = n end
		if role == "accent" then -- chaînages en rondins : un vrai choix (colombages, rustique)
			for _, n in ipairs(cat.bois or {}) do valeurs[#valeurs + 1] = n end
		end
		if #valeurs > 0 then mat[role] = { type = "enum", valeurs = valeurs } end
	end
	local FAC = { type = "enum", valeurs = M.FACADES }
	local POS = { type = "enum", valeurs = { "centre", "gauche", "droite" } }
	return {
		nom = { type = "string", max = 40, requis = true },
		ambiance = { type = "enum", valeurs = ambiances or palettes.noms() },
		nom_ambiance = { type = "string", max = 24 }, -- celle qu'elle invente ici (materiaux par-dessus ambiance)
		materiaux = { type = "objet", champs = mat },
		volumes = { type = "objets", max = 6, requis = true, element = {
			nom = { type = "string", max = 24 },
			x = { type = "number", min = -14, max = 14 }, z = { type = "number", min = -14, max = 14 },
			largeur = { type = "number", min = 5, max = 27, requis = true },
			profondeur = { type = "number", min = 5, max = 27, requis = true },
			etages = { type = "number", min = 1, max = 7, requis = true },
			hauteur_etage = { type = "number", min = 4, max = 12 },
			plan = { type = "enum", valeurs = { "rectangle", "rond" } },
			facade = { type = "enum", valeurs = facades.NOMS },
			fenetres = { type = "enum", valeurs = { "droite", "arc", "fente", "bandeau" } },
			ouvert = { type = "bool" }, -- rez-de-chaussée ouvert entre ses poteaux (halle, pavillon, kiosque)
			toit = { type = "objet", requis = true, champs = {
				type = { type = "enum", valeurs = M.TOITS, requis = true }, sens = { type = "enum", valeurs = { "x", "z" } },
				pente = { type = "enum", valeurs = { "douce", "normale", "raide" } }, verriere = { type = "bool" },
				debord = { type = "number", min = 0, max = 2 } } },
			ouvertures = { type = "objets", max = 8, element = {
				facade = { type = "enum", valeurs = M.FACADES, requis = true },
				type = { type = "enum", valeurs = M.OUVERTURES, requis = true }, position = POS,
				etage = { type = "enum", valeurs = { "rdc", "etages", "tous" } } } },
		} },
		ornements = { type = "objets", max = 12, element = {
			type = { type = "enum", valeurs = M.ORNEMENTS, requis = true },
			volume = { type = "number", min = 1, max = 6 }, facade = FAC, position = POS } },
		abords = { type = "objets", max = 8, element = {
			type = { type = "enum", valeurs = M.ABORDS, requis = true }, cote = FAC } },
		interieur = { type = "string", max = 200 },
		pieces = { type = "objets", max = 12, element = { usage = { type = "enum", valeurs = interieurs.USAGES,
			requis = true } } },
	}
end

-- Palette d'une conception : l'ambiance (repli : { rôle = nœud }), et par-dessus les matériaux du programme ; ce qui
-- découle d'un matériau changé (bords du toit, pignons, souches) suit. existe, scie : plans/coupes.lua, M.noeud.
function M.palette(materiaux, repli, existe, scie)
	local p = {}
	materiaux = materiaux or {}
	for role, n in pairs(repli) do if not role:find("@", 1, true) then p[role] = n end end
	for role, n in pairs(materiaux) do p[role] = n end
	if materiaux.mur and not materiaux.mur2 then p.mur2 = materiaux.mur end
	coupes.palette(p, existe, scie)
	for role, de in pairs(palettes.DERIVES) do
		if materiaux[coupes.role(de)] and not materiaux[role] then p[role] = p[de] or p[coupes.role(de)] end
	end
	p.pignon = p.mur2
	local graine = 0
	for i = 1, #(p.mur or "") do graine = graine + p.mur:byte(i) end
	for i = 1, #(p.toit or "") do graine = graine + p.toit:byte(i) end
	for role, n in pairs(interieurs.palette(existe, graine)) do p[role] = n end
	p.reserve = false -- la place d'un meuble large : rien à poser
	return p
end

-- Géométrie d'un volume validé : bornes, côtés impairs (un milieu), hauteur d'étage.
local function geometrie(v, cote)
	local L = commun.impair(v.largeur, { 5, cote or 27 })
	local P = commun.impair(v.profondeur, { 5, cote or 27 })
	local E = commun.borne(v.etages, { 1, 7 })
	local H = commun.borne(v.hauteur_etage or 4, { 4, E == 1 and 12 or 6 })
	while E > 1 and E * H > M.HAUT_MAX - 6 do E = E - 1 end
	if v.plan == "rond" then L = min(L, P); P = L end
	local x0, z0 = floor((v.x or 0) + 0.5) - (L - 1) / 2, floor((v.z or 0) + 0.5) - (P - 1) / 2
	local style = facades.STYLES[v.facade] and v.facade or "travees"
	local g = { L = L, P = P, E = E, H = H, x0 = x0, z0 = z0, x1 = x0 + L - 1, z1 = z0 + P - 1, haut = E * H, v = v,
		facade = style, toit = v.toit, ronde = v.plan == "rond", saillie = 0 }
	if facades.STYLES[style].saillie and E > 1 and not g.ronde and not v.ouvert then g.saillie = 1 end
	-- halle : assez haute pour qu'on voie la charpente
	g.halle = E == 1 and H >= 6
	g.mur_de = function(y) return g.saillie > 0 and y < H and "mur2" or "mur" end
	return g
end

local function lumieres(c, g, y)
	local nx, nz = max(1, floor(g.L / 8 + 0.5)), max(1, floor(g.P / 8 + 0.5))
	for i = 1, nx do for k = 1, nz do
		c.poser(floor(g.x0 + (i - 0.5) * (g.L - 1) / nx + 0.5), y, floor(g.z0 + (k - 0.5) * (g.P - 1) / nz + 0.5), "lumiere")
	end end
end

-- Murs, planchers, plafonds, charpente d'un volume rectangulaire.
local function corps(c, g)
	for y = 0, g.haut do
		local bande = y % g.H == 0
		for x = g.x0, g.x1 do
			for z = g.z0, g.z1 do
				if x == g.x0 or x == g.x1 or z == g.z0 or z == g.z1 then
					c.poser(x, y, z, y == 0 and "base" or bande and "accent" or g.mur_de(y))
				end
			end
		end
	end
	local function dalle(y, role) for x = g.x0 + 1, g.x1 - 1 do for z = g.z0 + 1, g.z1 - 1 do c.poser(x, y, z, role) end
		end end
	-- autour de machines : le sol se change à leurs pieds, une rangée plus bas ; on ne pose rien à leur place
	if g.autour then dalle(-1, "sol") else dalle(0, "sol") end
	for s = 1, g.E - 1 do dalle(s * g.H, "sol"); lumieres(c, g, s * g.H) end
	if g.toit.type == "plat" then dalle(g.haut, "toit") elseif not g.halle then dalle(g.haut, "sol") end
	if g.halle and g.toit.type ~= "plat" then -- entraits de la charpente, une lampe au milieu de chacun
		local long_x = g.L >= g.P
		for u = 3, (long_x and g.L or g.P) - 4, 4 do
			for v = 1, (long_x and g.P or g.L) - 2 do
				local x, z = g.x0 + (long_x and u or v), g.z0 + (long_x and v or u)
				c.poser(x, g.haut, z, "poutre")
			end
			local m = floor((long_x and g.P or g.L) / 2)
			c.poser(g.x0 + (long_x and u or m), g.haut, g.z0 + (long_x and m or u), "lumiere")
		end
	else
		lumieres(c, g, g.toit.type == "plat" and g.haut - 1 or g.haut)
	end
	if g.v.ouvert then -- halle, pavillon : sol en damier
		for x = g.x0 + 1, g.x1 - 1 do
			for z = g.z0 + 1, g.z1 - 1 do if (x + z) % 2 == 0 then c.poser(x, 0, z, "base") end end
		end
	end
end

-- Escalier intérieur : une volée par étage le long du mur nord, une fois dans un sens, une fois dans l'autre.
local function escaliers(c, g)
	if g.E < 2 or g.L - 2 < g.H + 1 or g.P < 7 then return end
	for s = 0, g.E - 2 do
		local y0, dir = s * g.H, s % 2 == 0 and 1 or -1
		local x = dir == 1 and g.x0 + 1 or g.x1 - 1
		local z = g.z1 - 1 - (g.v.fenetres == "arc" and 1 or 0)
		for k = 1, g.H do
			c.poser(x + dir * k, y0 + k, z, "sol@escalier", dir == 1 and 1 or 3)
			if k >= 2 and k < g.H then c.poser(x + dir * k, y0 + g.H, z, "vide") end
		end
	end
end

-- Parapet d'un toit plat : un muret coiffé d'une demi-dalle, des dés d'accent.
local function parapet(c, g)
	local s = g.saillie
	for x = g.x0 - s, g.x1 + s do
		for z = g.z0 - s, g.z1 + s do
			if x == g.x0 - s or x == g.x1 + s or z == g.z0 - s or z == g.z1 + s then
				local d = (x - g.x0 + s) % 4 == 0 and (z - g.z0 + s) % 4 == 0
				local coin = (x == g.x0 - s or x == g.x1 + s) and (z == g.z0 - s or z == g.z1 + s)
				c.poser(x, g.haut + 1, z, (d or coin) and "accent" or "mur2")
				c.poser(x, g.haut + 2, z, coin and "accent@trois_quarts" or "rive@quart", 0)
			end
		end
	end
end

-- Volume rond : tour, silo, rotonde. Renvoie l'axe de sa porte par façade.
local function rond(c, g, ouv)
	local cx, cz, r = (g.x0 + g.x1) / 2, (g.z0 + g.z1) / 2, g.L / 2
	ornements.revolution(c, cx, cz, 0, g.haut, function(y) return y == 0 and r + 0.6 or r end, function(y)
		return y == 0 and "base" or y % g.H == 0 and "accent" or "mur"
	end, true)
	for s = 0, g.E do
		for x = g.x0, g.x1 do for z = g.z0, g.z1 do
			local d = math.sqrt((x - cx) ^ 2 + (z - cz) ^ 2)
			if d < r - 1 then c.poser(x, s * g.H, z, "sol") end
		end end
		if s > 0 then c.poser(cx, s * g.H, cz, "lumiere") end
	end
	local portes = {}
	for _, o in ipairs(ouv) do if o.type == "porte" or o.type == "portail" then portes[o.facade] = floor((g.L + 1) / 2)
		end end
	for _, nom in ipairs(M.FACADES) do
		local f = facades.cadre(c, g, nom)
		local m = floor((f.n + 1) / 2)
		for s = 0, g.E - 1 do
			for y = s * g.H + 2, s * g.H + g.H - 1 do
				if not (s == 0 and portes[nom]) then f.poser(m, y, 0, "verre") end
			end
			if not (s == 0 and portes[nom]) then f.poser(m, s * g.H + 1, 1, "accent", coupes.PIECES.quart_haut) end
		end
		if portes[nom] then
			f.poser(m, 1, 0, "porte", 2)
			f.poser(m, 2, 0, "vide")
			f.poser(m, 3, 0, "accent")
			f.poser(m, 3, 1, "toit", coupes.PIECES.auvent)
			f.poser(m, 0, 1, "marche", 0)
			for d = -1, 1 do f.poser(m + d, 1, 1, "vide"); f.poser(m + d, 2, 1, "vide") end
		end
	end
	if g.toit.type == "dome" then ornements.coupole(c, cx, cz, g.haut + 1, r, "toit")
	elseif g.toit.type ~= "plat" then ornements.fleche(c, cx, cz, g.haut + 1, r + 1, "toit")
	else
		ornements.revolution(c, cx, cz, g.haut + 1, g.haut + 1, function() return r + 0.5 end, "accent", true)
	end
	return portes
end

-- Volumes accolés : un passage entre deux murs qui se touchent ; l'intérieur de chacun reste dégagé.
local function passages(c, vols)
	for i, a in ipairs(vols) do
		for y = 1, a.haut - 1 do
			if y % a.H ~= 0 and #vols > 1 and not a.ronde then
				for x = a.x0 + 1, a.x1 - 1 do for z = a.z0 + 1, a.z1 - 1 do
					local r = c.role(x, y, z)
					if r and r ~= "verre" and r ~= "sol@escalier" and r ~= "souche" then
						for j, b in ipairs(vols) do
							if j ~= i and not b.ronde and x >= b.x0 - 1 and x <= b.x1 + 1 and z >= b.z0 - 1 and z <= b.z1 + 1 then
								c.poser(x, y, z, "vide")
							end
						end
					end
				end end
			end
		end
		for j = i + 1, #vols do
			local b = vols[j]
			local x0, x1 = max(a.x0, b.x0) + 1, min(a.x1, b.x1) - 1
			local z0, z1 = max(a.z0, b.z0) + 1, min(a.z1, b.z1) - 1
			local function percer(xa, xb, za, zb)
				for x = xa, xb do for z = za, zb do for y = 1, 3 do c.poser(x, y, z, y == 3 and "accent" or "vide") end end end
			end
			if x1 >= x0 and (a.z1 + 1 == b.z0 or b.z1 + 1 == a.z0) then
				local z, m = min(a.z1, b.z1), floor((x0 + x1) / 2)
				percer(m, min(x1, m + 1), z - 1, z + 2)
			elseif z1 >= z0 and (a.x1 + 1 == b.x0 or b.x1 + 1 == a.x0) then
				local x, m = min(a.x1, b.x1), floor((z0 + z1) / 2)
				percer(x - 1, x + 2, m, min(z1, m + 1))
			end
		end
	end
end

-- Les pièces : un étage long se coupe en deux par une cloison (un couloir reste au nord, devant l'escalier), et chaque
-- pièce reçoit ses meubles. Rien autour de machines, ni sous une halle ouverte.
local function meubler(c, prog, vols, portes)
	local rang = 1
	for i, g in ipairs(vols) do
		if not g.autour and not g.v.ouvert then
			for s = 0, g.E - 1 do
				local y0 = s * g.H
				local marge = g.ronde and max(2, floor(g.L * 0.15 + 1.5)) or 1
				local r = { x0 = g.x0 + marge, z0 = g.z0 + marge, x1 = g.x1 - marge, z1 = g.z1 - marge, y = y0 + 1 }
				if g.E > 1 and not g.ronde and g.P >= 9 then r.z1 = r.z1 - 2 end -- le couloir de l'escalier
				local function reserve(x, z) -- devant les portes de la rue
					for nom, axe in pairs(s == 0 and portes[i] or {}) do
						local dx, dz = facades.cadre(c, g, nom).xz(axe, 0)
						if math.abs(x - dx) + math.abs(z - dz) <= 2 then return true end
					end
					return false
				end
				local usages = interieurs.usages(g, s, prog.pieces, rang, i)
				if r.x1 - r.x0 >= 10 and not g.halle and not g.ronde then
					local m = floor((r.x0 + r.x1) / 2)
					local passage = floor((r.z0 + r.z1) / 2)
					for z = r.z0, r.z1 do
						for y = y0 + 1, y0 + g.H - 1 do
							local ouvert = z == passage and y <= y0 + 2
							if not ouvert and not reserve(m, z) and not c.role(m, y, z) then c.poser(m, y, z, "mur2") end
						end
					end
					local function pres(x, z) return reserve(x, z) or math.abs(x - m) <= 1 and z == passage end
					interieurs.meubler(c, { x0 = r.x0, z0 = r.z0, x1 = m - 1, z1 = r.z1, y = r.y }, usages[1], pres)
					interieurs.meubler(c, { x0 = m + 1, z0 = r.z0, x1 = r.x1, z1 = r.z1, y = r.y }, usages[2], pres)
					rang = rang + 2
				else
					interieurs.meubler(c, r, usages[1], reserve)
					rang = rang + 1
				end
			end
		end
	end
end

local function abords(c, prog, vols, portes)
	local g1 = vols[1]
	for _, a in ipairs(prog.abords or {}) do
		local cote = a.cote or "sud"
		local f = facades.cadre(c, g1, cote)
		local n = f.n
		local ip = portes[1][cote] or floor((n + 1) / 2)
		if a.type == "chemin" then
			for d = 1, 6 do
				f.poser(ip, -1, d, "chemin")
				if d > 1 then f.poser(ip + (d % 2 == 0 and 1 or -1), -1, d, "chemin") end
			end
		elseif a.type == "lanternes" then
			for _, d in ipairs({ -2, 2 }) do f.poser(ip + d, 0, 4, "lumiere_ext") end
		elseif a.type == "haie" then
			for i = 0, n + 1 do if math.abs(i - ip) > 1 then f.poser(i, 0, 4, "haie") end end
		elseif a.type == "jardin" then
			for i = 1, n do
				if math.abs(i - ip) > 2 then
					f.poser(i, 0, 3, (i * 7) % 3 == 0 and "plante" or (i * 7) % 3 == 1 and "haie" or "plante2")
					if i % 2 == 0 then f.poser(i, 0, 2, "plante2") end
				end
			end
		elseif a.type == "banc" then
			for _, d in ipairs({ -3, 3 }) do f.poser(ip + d, 0, 4, "marche", 2) end
		elseif a.type == "cloture" then
			local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
			for _, g in ipairs(vols) do
				x0, z0, x1, z1 = min(x0, g.x0), min(z0, g.z0), max(x1, g.x1), max(z1, g.z1)
			end
			x0, z0, x1, z1 = x0 - 5, z0 - 5, x1 + 5, z1 + 5
			local px, pz = f.xz(ip, 5)
			for x = x0, x1 do for z = z0, z1 do
				local bord = x == x0 or x == x1 or z == z0 or z == z1
				if bord and math.abs(x - px) + math.abs(z - pz) > 1 and not c.role(x, 0, z) then c.poser(x, 0, z, "cloture") end
			end end
		end
	end
end

-- Compile un programme validé. grand (facultatif, pour un plan écrit ici : un terminal d'aéroport) : côté permis au
-- lieu
-- de ceux d'un chantier. Renvoie le plan (format des générateurs, avec ancre, murs du volume 1), ou nil, raison.
function M.compiler(prog, grand)
	local c, vols, portes = commun.cases(), {}, {}
	for i, v in ipairs(prog.volumes) do vols[i] = geometrie(v, grand) end
	vols[1].autour = prog.autour or nil
	local une_porte = false
	for _, g in ipairs(vols) do
		for _, o in ipairs(g.v.ouvertures or {}) do
			if o.type == "porte" or o.type == "portail" then une_porte = true end
		end
	end
	local function prise(moi)
		return function(x, y, z)
			for _, g in ipairs(vols) do
				if g ~= moi and y <= g.haut and x >= g.x0 and x <= g.x1 and z >= g.z0 and z <= g.z1 then return true end
			end
			return false
		end
	end
	for _, g in ipairs(vols) do if not g.ronde then corps(c, g) end end
	for i, g in ipairs(vols) do
		local par_cote, toutes = {}, true
		for _, nom in ipairs(M.FACADES) do par_cote[nom] = {} end
		for _, o in ipairs(g.v.ouvertures or {}) do
			table.insert(par_cote[o.facade], o)
			if o.type == "fenetres" then toutes = false end
		end
		if i == 1 and not une_porte and not g.v.ouvert then
			table.insert(par_cote.sud, { facade = "sud", type = "porte", position = "centre" })
		end
		portes[i] = {}
		if g.ronde then
			local tout = {}
			for _, nom in ipairs(M.FACADES) do for _, o in ipairs(par_cote[nom]) do tout[#tout + 1] = o end end
			portes[i] = rond(c, g, tout)
		else
			for _, nom in ipairs(M.FACADES) do
				portes[i][nom] = facades.facade(c, g, nom, par_cote[nom], toutes, prise(g))
			end
			if g.toit.type == "plat" then parapet(c, g) end
			escaliers(c, g)
		end
	end
	-- toits, avec leurs lucarnes
	local lucarnes = {}
	for _, o in ipairs(prog.ornements or {}) do
		local g = vols[o.volume or 1] or vols[1]
		local t = g.toit.type
		if o.type == "lucarnes" and not g.ronde and (t == "deux_pans" or t == "croupe" or t == "mansarde"
				or t == "demi_croupe") then
			local f = facades.cadre(c, g, o.facade or "sud")
			for _, i in ipairs(toits.places_lucarnes(f.n)) do
				local x, z = f.xz(i, 0)
				lucarnes[#lucarnes + 1] = { g = g, facade = f.nom, x = x, z = z }
			end
		end
	end
	local quoi = toits.couvrir(c, vols, lucarnes)
	local ctx = { sous_toit = function(x, y, z) return quoi ~= nil and quoi(x, y, z) ~= "vide" end }
	passages(c, vols)
	for _, o in ipairs(prog.ornements or {}) do
		local i = vols[o.volume or 1] and (o.volume or 1) or 1
		local g, poser = vols[i], ornements.POSER[o.type]
		if poser then
			ctx.portes = portes[i]
			poser(c, g, facades.cadre(c, g, o.facade or "sud", prise(g)), o, ctx)
		end
	end
	meubler(c, prog, vols, portes)
	abords(c, prog, vols, portes)
	for _, v in pairs(c.t) do
		if v[2] > 40 or v[2] < -1 then return nil, "trop haut" end
	end
	local plan, err = commun.plan(c, M.VOLUME_MAX)
	if not plan then return nil, err end
	if not grand and (plan.largeur > M.COTE_MAX or plan.profondeur > M.COTE_MAX) then
		return nil, ("trop grand : %d × %d (%d au plus)"):format(plan.largeur, plan.profondeur, M.COTE_MAX)
	end
	local g1, a = vols[1], plan.ancre
	plan.murs = { x0 = g1.x0 + a.x, z0 = g1.z0 + a.z, x1 = g1.x1 + a.x, z1 = g1.z1 + a.z, y0 = 0 }
	plan.nom = prog.nom
	return plan
end

return M
