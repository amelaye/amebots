-- Compilateur de formes (docs/OUTILS.md §5.2 ; skill build-design) : logique pure, sans moteur.
-- Une liste de formes simples (≤ 30), en coordonnées entières RELATIVES au lieu (bornées à ±32 ; y = 0 : première
-- rangée au-dessus du sol), devient un plan au format des générateurs (plans/maison.lua) : nœuds avec leur RÔLE de
-- palette (jamais un identifiant de nœud : le modèle choisit des rôles), dans l'ordre de la liste (une forme peut en
-- creuser une autre : « vide »). Les toits viennent des briques communes (pentes, angles, faîtage).
-- Repère local avant orientation : sud = z le plus petit (façade avant), nord = z le plus grand, ouest = x le plus
-- petit, est = x le plus grand.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local commun = dofile(racine .. "/plans/commun.lua")

local M = {}

M.MAX_FORMES = 30
M.BORNE = 32       -- |x|, |z| ≤ 32 ; −4 ≤ y ≤ 32
M.VOLUME_MAX = 4096 -- nœuds au plus après compilation
M.MATERIAUX = { "base", "mur", "mur2", "accent", "poutre", "toit", "sol", "verre", "lumiere", "haie", "chemin",
	"plante", "cloture", "lumiere_ext", "vide" }
M.FORMES = { "bloc", "boite", "cylindre", "toit", "arche", "colonnes", "fenetres", "escalier", "motif_sol" }
M.TOITS = { "deux_pans", "croupe", "pagode", "plat" }
M.FACES = { "nord", "sud", "est", "ouest" }
M.MOTIFS = { "damier", "bordure", "chemin" }

local function trier(a, b)
	return { x = math.min(a.x, b.x), y = math.min(a.y, b.y), z = math.min(a.z, b.z) },
		{ x = math.max(a.x, b.x), y = math.max(a.y, b.y), z = math.max(a.z, b.z) }
end

local function dans_bornes(p)
	return p and math.abs(p.x) <= M.BORNE and math.abs(p.z) <= M.BORNE and p.y >= -4 and p.y <= M.BORNE
end

-- Toit à deux pans sur x0..x1 × z0..z1 (les murs), débord d, premier rang en y ; faîtage parallèle au plus long côté
-- (ou au sens imposé, "x" ou "z"), pignons (rôle pignon) sous la pente aux deux bouts des murs. Renvoie le y du
-- faîtage.
local function deux_pans(c, x0, z0, x1, z1, y, d, pignon, sens)
	local le_long_de_x = (x1 - x0) >= (z1 - z0)
	if sens == "x" or sens == "z" then le_long_de_x = sens == "x" end
	local u0, u1 = le_long_de_x and x0 or z0, le_long_de_x and x1 or z1
	local v0, v1 = le_long_de_x and z0 or x0, le_long_de_x and z1 or x1
	local function pos(u, v) if le_long_de_x then return u, v end return v, u end
	local bas, haut = le_long_de_x and 0 or 1, le_long_de_x and 2 or 3 -- pans : montent vers le faîtage
	local i = 0
	while true do
		local va, vb, yy = v0 - d + i, v1 + d - i, y + i
		if va > vb then return yy - 1 end
		for u = u0 - d, u1 + d do
			if va == vb then
				local x, z = pos(u, va)
				c.poser(x, yy, z, "toit_dalle")
			else
				local xa, za = pos(u, va)
				local xb, zb = pos(u, vb)
				c.poser(xa, yy, za, "toit_escalier", bas)
				c.poser(xb, yy, zb, "toit_escalier", haut)
			end
		end
		for v = math.max(va + 1, v0), math.min(vb - 1, v1) do
			for _, u in ipairs({ u0, u1 }) do
				local x, z = pos(u, v)
				c.poser(x, yy, z, pignon)
			end
		end
		i = i + 1
	end
end

-- Cases d'une face de boîte, dans l'ordre (x, z), et la normale vers l'extérieur.
local function face(b0, b1, nom)
	local t = {}
	if nom == "sud" or nom == "nord" then
		local z = nom == "sud" and b0.z or b1.z
		for x = b0.x, b1.x do t[#t + 1] = { x, z } end
		return t, nom == "sud" and -1 or 1, false
	end
	local x = nom == "ouest" and b0.x or b1.x
	for z = b0.z, b1.z do t[#t + 1] = { x, z } end
	return t, nom == "ouest" and -1 or 1, true
end

local COMPILE = {}

-- (p2 : orientation, seulement pour un usage interne : le compilateur des conceptions)
function COMPILE.bloc(c, f)
	local a, b = trier(f.de, f.a)
	for x = a.x, b.x do for y = a.y, b.y do for z = a.z, b.z do c.poser(x, y, z, f.materiau, f.p2) end end end
end

function COMPILE.boite(c, f, etat)
	local a, b = trier(f.de, f.a)
	for x = a.x, b.x do
		for y = a.y, b.y do
			for z = a.z, b.z do
				local bord = x == a.x or x == b.x or z == a.z or z == b.z
				local fond, haut = y == a.y and f.sol, y == b.y and f.plafond
				if not f.creuse or bord or fond or haut then c.poser(x, y, z, f.materiau) end
			end
		end
	end
	etat.boite = { a, b }
end

function COMPILE.cylindre(c, f)
	local r = math.max(1, math.min(12, f.rayon))
	for y = f.centre.y, f.centre.y + math.max(1, f.hauteur) - 1 do
		for x = -r, r do
			for z = -r, r do
				local d = math.sqrt(x * x + z * z)
				if d <= r + 0.5 and (not f.creux or d > r - 0.5) then
					c.poser(f.centre.x + x, y, f.centre.z + z, f.materiau)
				end
			end
		end
	end
end

function COMPILE.toit(c, f)
	local a, b = trier(f.de, f.a)
	local d = math.max(0, math.min(2, f.debord or 1))
	local y = a.y
	if f.type == "deux_pans" then
		return deux_pans(c, a.x, a.z, b.x, b.z, y, d, f.materiau ~= "vide" and f.materiau or "mur", f.sens)
	elseif f.type == "plat" then
		for x = a.x - d, b.x + d do for z = a.z - d, b.z + d do c.poser(x, y, z, "toit_dalle") end end
	elseif f.type == "pagode" then
		-- avant-toit large (un bloc de plus que le débord), deux rangs, plateau ; le second étage part en retrait
		local dd = math.max(1, d) + 1
		local s = commun.toit_pyramide(c, a.x - dd, a.z - dd, b.x + dd, b.z + dd, y, 2)
		-- second étage posé sur le plateau (les dalles du bord restent : un rebord)
		if b.x - a.x >= 4 and b.z - a.z >= 4 then
			commun.toit_pyramide(c, a.x + 1, a.z + 1, b.x - 1, b.z - 1, s, f.rangs and math.max(1, f.rangs - 2))
		end
	else
		commun.toit_pyramide(c, a.x - d, a.z - d, b.x + d, b.z + d, y, f.rangs) -- rangs : toit plus bas (interne)
	end
end

function COMPILE.arche(c, f)
	local a, b = trier(f.de, f.a)
	local le_long_de_x = (b.x - a.x) >= (b.z - a.z)
	local n0, n1 = le_long_de_x and a.x or a.z, le_long_de_x and b.x or b.z
	local w, h = n1 - n0 + 1, b.y - a.y + 1
	local function poser(n, y, role)
		if le_long_de_x then
			for z = a.z, b.z do c.poser(n, y, z, role or f.materiau) end
		else
			for x = a.x, b.x do c.poser(x, y, n, role or f.materiau) end
		end
	end
	for n = n0 + 1, n1 - 1 do -- le passage : percé dans ce qui est déjà là (un mur)
		for y = a.y, b.y - 1 do poser(n, y, "vide") end
	end
	for y = a.y, b.y do
		poser(n0, y)
		poser(n1, y)
	end
	for n = n0, n1 do poser(n, b.y) end
	if w >= 5 and h >= 4 then -- épaulements sous le linteau : l'ouverture s'arrondit
		poser(n0 + 1, b.y - 1)
		poser(n1 - 1, b.y - 1)
	end
end

function COMPILE.colonnes(c, f)
	local a, b = trier(f.de, f.a)
	local pas = math.max(2, math.min(8, f.pas or 3))
	local le_long_de_x = (b.x - a.x) >= (b.z - a.z)
	local n0, n1 = le_long_de_x and a.x or a.z, le_long_de_x and b.x or b.z
	for n = n0, n1, pas do
		for y = a.y, b.y do
			if le_long_de_x then c.poser(n, y, a.z, f.materiau) else c.poser(a.x, y, n, f.materiau) end
		end
	end
end

function COMPILE.fenetres(c, f, etat)
	if not etat.boite then return nil, "fenetres : aucune boîte avant elles" end
	local b0, b1 = etat.boite[1], etat.boite[2]
	local cases, _, de_cote = face(b0, b1, f.mur)
	local n = #cases
	local pas = math.max(2, math.min(6, f.pas or 3))
	local y0 = b0.y + math.max(1, math.min(8, f.rangee or 2))
	local milieu = math.floor((n + 1) / 2)
	for k = 0, n do
		for _, i in ipairs(k == 0 and { milieu } or { milieu - k * pas, milieu + k * pas }) do
			if i > 1 and i < n then
				for y = y0, math.min(y0 + math.max(1, math.min(3, f.hauteur or 2)) - 1, b1.y - 1) do
					c.poser(cases[i][1], y, cases[i][2], f.materiau, f.materiau == "verre" and de_cote and 1 or nil)
				end
			end
		end
	end
end

function COMPILE.escalier(c, f)
	local dx, dz = f.a.x - f.de.x, f.a.z - f.de.z
	local le_long_de_x = math.abs(dx) >= math.abs(dz)
	local sens = le_long_de_x and (dx >= 0 and 1 or -1) or (dz >= 0 and 1 or -1)
	local n = le_long_de_x and math.abs(dx) or math.abs(dz)
	local p2 = le_long_de_x and (sens > 0 and 1 or 3) or (sens > 0 and 0 or 2) -- la marche monte dans le sens de la volée
	for i = 0, n do
		local x = f.de.x + (le_long_de_x and sens * i or 0)
		local z = f.de.z + (le_long_de_x and 0 or sens * i)
		for y = f.de.y, f.de.y + i - 1 do c.poser(x, y, z, f.materiau) end
		c.poser(x, f.de.y + i, z, "marche", p2)
	end
end

function COMPILE.motif_sol(c, f)
	local a, b = trier(f.de, f.a)
	local m1, m2 = f.materiau, f.materiau2 or f.materiau
	local le_long_de_x = (b.x - a.x) >= (b.z - a.z)
	local axe = le_long_de_x and math.floor((a.z + b.z) / 2) or math.floor((a.x + b.x) / 2)
	for x = a.x, b.x do
		for z = a.z, b.z do
			local role
			if f.motif == "damier" then
				role = (x + z) % 2 == 0 and m1 or m2
			elseif f.motif == "bordure" then
				role = (x == a.x or x == b.x or z == a.z or z == b.z) and m1 or m2
			else
				role = ((le_long_de_x and z or x) == axe) and m1 or m2
			end
			c.poser(x, a.y, z, role)
		end
	end
end

-- Formes -> plan. Les formes ont été validées (types, énumérations, bornes) par esprit/decision.lua ; on revérifie
-- l'essentiel (défense en profondeur). limites (facultatif, usage interne) : { formes, volume } au lieu des plafonds
-- de construire_formes. Renvoie le plan, ou nil, raison.
function M.compiler(formes, limites)
	local max_formes = limites and limites.formes or M.MAX_FORMES
	local max_volume = limites and limites.volume or M.VOLUME_MAX
	if type(formes) ~= "table" or #formes == 0 then return nil, "aucune forme" end
	if #formes > max_formes then return nil, ("trop de formes (%d au plus)"):format(max_formes) end
	local c, etat = commun.cases(), {}
	for i, f in ipairs(formes) do
		local compile = COMPILE[f.forme]
		if not compile then return nil, ("forme %d inconnue"):format(i) end
		for _, cle in ipairs({ "de", "a", "centre" }) do
			if f[cle] ~= nil and not dans_bornes(f[cle]) then return nil, ("forme %d hors des bornes (±32)"):format(i) end
		end
		local _, err = compile(c, f, etat)
		if err then return nil, err end
	end
	-- « vide » : creuse dans les formes précédentes ; il ne reste que des blocs
	for k, v in pairs(c.t) do if v[4] == "vide" then c.t[k] = nil end end
	local noeuds = c.liste()
	if #noeuds == 0 then return nil, "rien à construire" end
	if #noeuds > max_volume then return nil, ("trop de blocs (%d, %d au plus)"):format(#noeuds, max_volume) end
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
	-- murs : ceux de la dernière boîte (façades, débord du toit et raccord au sol de l'inspection)
	local b = etat.boite
	local murs = b and { x0 = b[1].x - x0, z0 = b[1].z - z0, x1 = b[2].x - x0, z1 = b[2].z - z0, y0 = b[1].y }
	return { noeuds = noeuds, largeur = x1 - x0 + 1, profondeur = z1 - z0 + 1, etages = 1, hauteur = y1 + 2,
		emprise = { x0 = 0, z0 = 0, x1 = x1 - x0, z1 = z1 - z0 }, ancre = { x = -x0, z = -z0 },
		fondations = "dessous", murs = murs, meta = meta }
end

return M
