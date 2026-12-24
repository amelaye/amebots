-- Plan de ville (docs/SPEC.md §7.5, docs/OUTILS.md §5.4 ; jalon J10b) : logique pure, sans moteur. Le modèle écrit un
-- PROGRAMME URBAIN (nom, caractère, tracé, quartiers, ce qu'on y trouve) ; ce module le valide (schéma borné) et en
-- fait un plan : les rues, qui suivent le relief et évitent l'eau, la place, puis les parcelles, façade sur rue,
-- quartier par quartier. Même programme et même terrain : même plan. Ce qui ne tient pas est retiré, les grandes
-- parcelles d'abord. Repère local : x vers l'est, z vers le nord, de 0 à cote − 1 ; hauteurs : celles du monde.
local racine = rawget(_G, "amebots") and amebots.modpath or "."
local routes = dofile(racine .. "/plans/routes.lua")
local catalogue = dofile(racine .. "/plans/catalogue.lua")
local M = {}
local abs, floor, max, min = math.abs, math.floor, math.max, math.min

M.TRACES = { "rue_principale", "place_centrale", "grille", "rive" }
M.TAILLES = { "petite", "moyenne", "grande" }
M.CENTRES = { "fontaine", "kiosque", "tour", "jardin" }
M.QUARTIERS_MAX, M.PARCELLES_MAX = 4, 40
M.COTE_MIN = 48
local VILLAGE = 88  -- en dessous, un village : les métiers n'y ont pas tous leur part
M.CASE = 8          -- maille du relevé du sol (M.dessous)
M.SOUS = 8          -- une galerie passe au moins à tant de blocs sous la ville
local GRANDE_VAUT = 3  -- petites parcelles que remplace une grande
local TERRE_MAX = 1000 -- terre à remuer sur une parcelle, au plus (un seul terrassement d'Archi)

-- Ce qu'une parcelle accueille. zone : le type de zone qu'elle ouvre, donc le métier qui peut la prendre (zones.lua) ;
-- bord : au bord de la ville ; pente : relief toléré ; mesures : façade × profondeur imposées ; loin : à l'écart de la
-- place (positif) ou tout près (négatif) ; plat : cherche le plus plat (ces métiers n'ont pas la pelle d'Archi).
M.FONCTIONS = {
	maison = { zone = "chantier", nom = "une maison" },
	halle = { zone = "chantier", nom = "une halle", loin = -0.5 },
	tour = { zone = "chantier", nom = "une tour", loin = -0.5 },
	marche = { zone = "chantier", nom = "un marché", loin = -1 },
	entrepot = { zone = "chantier", nom = "un entrepôt", loin = 0.2 },
	jardin = { zone = "chantier", nom = "un jardin" },
	atelier = { zone = "atelier", nom = "un atelier à machines", loin = 0.3, minimum = "moyenne", plat = true },
	gare = { zone = "couloir", nom = "la gare", bord = true, plat = true, mesures = { 28, 16 } },
	entree_mine = { zone = "mine", nom = "l'entrée de la mine", bord = true, pente = 12, mesures = { 15, 15 } },
	ferme = { zone = "ferme", nom = "une ferme", bord = true, loin = 0.3, minimum = "moyenne", plat = true },
	station_telesiege = { zone = "telesiege", nom = "une station de télésiège", bord = true, plat = true,
		mesures = { 20, 16 } },
	-- ouvertes par le compilateur, jamais demandées par le modèle
	place = { zone = "chantier", nom = "la place", voirie = true },
	rue = { zone = "route", nom = "une rue", voirie = true },
}
M.CHOIX = { "maison", "halle", "tour", "marche", "entrepot", "jardin", "atelier", "gare", "entree_mine", "ferme",
	"station_telesiege" }

-- Façade × profondeur, abords compris ; l'indice de la parcelle choisit : deux voisines n'ont pas la même. Une petite
-- maison d'Archi (cheminée, avant-toit, chemin, lanternes) en demande déjà 13 à 15.
local MESURES = {
	petite = { { 13, 15 }, { 14, 14 }, { 13, 14 }, { 15, 14 }, { 14, 15 } },
	moyenne = { { 18, 17 }, { 20, 18 }, { 17, 20 }, { 19, 17 }, { 22, 18 } },
	grande = { { 26, 24 }, { 25, 26 }, { 28, 23 }, { 24, 27 } },
}
local COTE_PLACE = { petite = 13, moyenne = 19, grande = 25 }

-- Rues : de vraies rues de streets, asphalte, marquages et lampadaires (demande de l'administratrice, 2026-12-24 : des
-- véhicules y roulent) ; cinq blocs de chaussée partout, le trottoir plus large dans la Grand-Rue.
M.RUES = {
	grande = { demi = 2, trottoir = 2, axe = "axe" },
	rue = { demi = 2, trottoir = 1, axe = "axe" },
}
function M.bord(type_) return M.RUES[type_].demi + M.RUES[type_].trottoir end

-- Programme : arguments typés, comme un outil. cat : catalogue de matériaux ; ambiances : celles que connaît Archi ;
-- choix (facultatif) : les fonctions possibles sur ce serveur (ville.lua) ; les autres ne se demandent même pas.
function M.defs(cat, ambiances, choix)
	choix = choix or M.CHOIX
	local function si(fonction) -- un « oui » ou « non », seulement si elle est possible
		for _, f in ipairs(choix) do if f == fonction then return { type = "bool" } end end
	end
	local sol = {}
	for _, role in ipairs({ "pavage", "bordure" }) do
		if #(cat.toits or {}) > 0 then sol[role] = { type = "enum", valeurs = cat.toits } end
	end
	return {
		nom = { type = "string", max = 40, requis = true }, caractere = { type = "string", max = 200, requis = true },
		trace = { type = "enum", valeurs = M.TRACES, requis = true },
		materiaux_place = { type = "objet", champs = sol }, -- la place se marche ; les rues, elles, sont d'asphalte
		quartiers = { type = "objets", max = M.QUARTIERS_MAX, requis = true, element = {
			nom = { type = "string", max = 30, requis = true }, ambiance = { type = "string", max = 160 },
			style = { type = "enum", valeurs = ambiances },
			parcelles = { type = "objets", max = 10, requis = true, element = {
				fonction = { type = "enum", valeurs = choix, requis = true },
				nombre = { type = "number", min = 1, max = 12 }, taille = { type = "enum", valeurs = M.TAILLES },
				style = { type = "string", max = 24 } } } } },
		place = { type = "objet", champs = { taille = { type = "enum", valeurs = M.TAILLES },
			centre = { type = "enum", valeurs = M.CENTRES } } },
		gare = si("gare"), entree_mine = si("entree_mine"),
	}
end
M.catalogue = catalogue

-- Le programme sans ce que ce serveur ne sait pas faire (choix : ville.lua) : la parcelle s'en va, pas la ville.
function M.possible(prog, choix)
	local oui = {}
	for _, f in ipairs(choix) do oui[f] = true end
	for _, q in ipairs(prog.quartiers) do
		for i = #q.parcelles, 1, -1 do if not oui[q.parcelles[i].fonction] then table.remove(q.parcelles, i) end end
	end
	prog.gare, prog.entree_mine = prog.gare and oui.gare, prog.entree_mine and oui.entree_mine
	return prog
end

-- Les demandes du programme, à plat : { fonction, taille, style, quartier, w, d }. dues : fonctions que la ville doit
-- avoir pour que chaque métier présent y ait sa part ; elles vont au dernier quartier. Un village (moins de 88 de côté)
-- n'en a pas la place : elles y chasseraient les maisons.
function M.demandes(prog, dues, cote)
	local village = (cote or 128) < VILLAGE
	if village then dues = nil end
	local t, vues = {}, {}
	local function ajouter(q, fonction, taille, style)
		if #t >= M.PARCELLES_MAX then return end
		local f, i = M.FONCTIONS[fonction], #t + 1
		if f.minimum and (taille or "petite") == "petite" then taille = f.minimum end
		taille = taille or "petite"
		local liste = MESURES[taille]
		local m = f.mesures or liste[(i * 3 + q) % #liste + 1]
		local premiere = not village and not vues[fonction] or nil
		vues[fonction] = true
		t[i] = { premiere = premiere, fonction = fonction, taille = f.mesures and "imposee" or taille,
			style = style, quartier = q, w = m[1],
			d = m[2], rang = i }
	end
	for q, quartier in ipairs(prog.quartiers) do
		for _, p in ipairs(quartier.parcelles) do
			-- une gare, une entrée de mine, une station : une seule par ville
			local n = M.FONCTIONS[p.fonction].mesures and (vues[p.fonction] and 0 or 1) or p.nombre or 1
			for _ = 1, n do ajouter(q, p.fonction, p.taille, p.style) end
		end
	end
	local voulues = {}
	local function vouloir(f)
		for _, x in ipairs(voulues) do if x == f then return end end
		if not vues[f] then voulues[#voulues + 1] = f end
	end
	if prog.gare then vouloir("gare") end
	if prog.entree_mine then vouloir("entree_mine") end
	for _, f in ipairs(dues or {}) do vouloir(f) end
	for i = #t, 1, -1 do -- trop de demandes : les dernières maisons laissent la place aux métiers
		if #t + #voulues <= M.PARCELLES_MAX then break end
		if M.FONCTIONS[t[i].fonction].zone == "chantier" then table.remove(t, i) end
	end
	for _, f in ipairs(voulues) do ajouter(#prog.quartiers, f) end
	return t
end

-- Le terrain vu d'en haut : sommes cumulées de l'eau (et des colonnes sans sol), hauteurs. t : { cote, sol(x, z) -> y
-- ou nil, eau(x, z) -> vrai }.
local function relever(t)
	local L, h, eau, bas, haut = t.cote, {}, {}, nil, nil
	for x = 0, L do eau[x] = 0 end
	for z = 0, L - 1 do
		local ligne = 0
		eau[(z + 1) * (L + 1)] = 0
		for x = 0, L - 1 do
			local y = t.sol(x, z)
			h[z * L + x] = y or false
			if y then bas, haut = min(bas or y, y), max(haut or y, y) end
			if not y or t.eau(x, z) then ligne = ligne + 1 end
			eau[(z + 1) * (L + 1) + x + 1] = eau[z * (L + 1) + x + 1] + ligne
		end
	end
	local r = { L = L, bas = bas or 0, haut = haut or 0 }
	function r.y(x, z) return x >= 0 and z >= 0 and x < L and z < L and h[z * L + x] or nil end
	function r.mouille(x0, z0, x1, z1) -- colonnes en eau d'un rectangle
		x0, z0, x1, z1 = max(0, x0), max(0, z0), min(L - 1, x1), min(L - 1, z1)
		if x1 < x0 or z1 < z0 then return 0 end
		local W = L + 1
		return eau[(z1 + 1) * W + x1 + 1] - eau[z0 * W + x1 + 1] - eau[(z1 + 1) * W + x0] + eau[z0 * W + x0]
	end
	local vus = {}
	function r.relief(x0, z0, x1, z1) -- plus bas, plus haut, milieu : une colonne sur trois, bords compris
		local k = ((x0 * L + z0) * 64 + x1 - x0) * 64 + z1 - z0
		local v = vus[k]
		if not v then
			local l = {}
			for x = x0, x1 + 2, 3 do for z = z0, z1 + 2, 3 do
				l[#l + 1] = r.y(min(x, x1), min(z, z1)) or nil
			end end
			table.sort(l)
			v = #l > 0 and { l[1], l[#l], l[floor((#l + 1) / 2)], l } or { 0, 99, 0, {} }
			vus[k] = v
		end
		return v[1], v[2], v[3], v[4]
	end
	return r
end

local function touche(a, b, g)
	g = g or 0
	return a.x0 - g <= b.x1 and b.x0 <= a.x1 + g and a.z0 - g <= b.z1 and b.z0 <= a.z1 + g
end
M.touche = touche

-- Rues ----------------------------------------------------------------------------------------------------------------
-- Une rue : { nom, axe, c, u0, n, type } comme une route de plans/routes.lua (s de 1 à n ; case du monde : u0 + s).
local function rect_rue(r, de, a)
	local b, u1, u2 = M.bord(r.type), r.u0 + (de or 1), r.u0 + (a or r.n)
	if r.axe == "x" then return { x0 = u1, x1 = u2, z0 = r.c - b, z1 = r.c + b } end
	return { x0 = r.c - b, x1 = r.c + b, z0 = u1, z1 = u2 }
end
M.rect_rue = rect_rue

local function point(axe, u, c) if axe == "x" then return u, c end return c, u end

-- Prix d'une bande de terrain : l'eau, les marches, le dénivelé, ce qui est déjà pris.
local function prix(R, pris, axe, c, u0, u1, b)
	local p, avant, bas, haut = 0, nil, math.huge, -math.huge
	for u = u0, u1, 2 do
		local x, z = point(axe, u, c)
		local y = R.y(x, z)
		if not y then p = p + 12 else
			if avant then p = p + 2 * abs(y - avant) end
			avant, bas, haut = y, min(bas, y), max(haut, y)
		end
	end
	local x0, z0 = point(axe, u0, c - b)
	local x1, z1 = point(axe, u1, c + b)
	if pris(x0, z0, x1, z1) then p = p + 400 end
	return p + 6 * R.mouille(x0, z0, x1, z1) + (haut > bas and haut - bas or 0)
end

-- La meilleure ligne autour de celle qu'on voulait.
local function choisir_ligne(R, pris, axe, voulu, jeu, u0, u1, b)
	local mieux, note
	for k = 0, jeu do
		for _, c in ipairs(k == 0 and { voulu } or { voulu - k, voulu + k }) do
			if c - b >= 1 and c + b <= R.L - 2 then
				local n = prix(R, pris, axe, c, u0, u1, b) + 0.8 * k
				if not note or n < note then mieux, note = c, n end
			end
		end
	end
	return mieux, note
end

-- Raccourcit une rue à ce qui est au sec et libre autour du point où elle doit passer (s ou bout d'attache).
local function au_sec(R, pris, r, attache)
	local bon = {}
	for s = 1, r.n do
		local a = rect_rue(r, s, s)
		bon[s] = R.mouille(a.x0, a.z0, a.x1, a.z1) == 0 and not pris(a.x0, a.z0, a.x1, a.z1)
	end
	local de, a, meilleur = nil, nil, 0
	local debut
	for s = 1, r.n + 1 do
		if bon[s] then debut = debut or s
		elseif debut then
			local long = s - debut
			if attache and attache >= debut and attache < s then de, a = debut, s - 1 break end
			if not attache and long > meilleur then de, a, meilleur = debut, s - 1, long end
			debut = nil
		end
	end
	if not de then return nil end
	r.u0, r.n = r.u0 + de - 1, a - de + 1
	return r
end

-- Carrefours d'une rue avec les autres : { { s, demi, cote, avec (indice) } … }. cote : un T, l'autre rue n'est que de
-- ce côté (repère de routes.lua : x > 0 à droite de qui avance).
local function carrefours(rues, i)
	local r, t = rues[i], {}
	for j, a in ipairs(rues) do
		if j ~= i and a.axe ~= r.axe then
			local s, sa = a.c - r.u0, r.c - a.u0
			local w, wa = M.RUES[r.type].demi, M.RUES[a.type].demi
			-- une rue en T commence au trottoir de l'autre, un pas après sa chaussée : elle la croise quand même (sans quoi
			-- elle partait un bloc plus haut ou plus bas : J10b)
			if s >= -wa and s <= r.n + wa + 1 and sa >= -w and sa <= a.n + w + 1 then
				local avant, apres = sa > w + 1, sa < a.n - w
				local cote
				if avant ~= apres then
					-- l'autre rue s'étend vers les u croissants (apres) ou décroissants : de quel côté est-ce ?
					cote = (apres and 1 or -1) * (r.axe == "z" and 1 or -1)
				end
				t[#t + 1] = { s = s, demi = wa, cote = cote, avec = j }
			end
		end
	end
	table.sort(t, function(x, y) return x.s < y.s end)
	return t
end
M.carrefours = carrefours

-- Les vrais croisements, où quatre rues se rencontrent (pas les T) et où des feux tiennent : { { rue, avec, s, demi,
-- y } }. rues : avec leurs croix (compiler).
function M.grands_carrefours(rues)
	local t = {}
	for i, r in ipairs(rues) do
		for _, c in ipairs(r.croix or {}) do
			local a = rues[c.avec]
			if c.avec > i and not c.cote then
				local w, retour = M.RUES[r.type].demi, nil
				for _, x in ipairs(a.croix or {}) do if x.avec == i and not x.cote then retour = x end end
				if retour and c.s - c.demi - 2 >= 1 and c.s + c.demi + 2 <= r.n and retour.s - w - 2 >= 1
						and retour.s + w + 2 <= a.n then
					t[#t + 1] = { rue = i, avec = c.avec, s = c.s, demi = c.demi, y = r.niveaux[c.s] }
				end
			end
		end
	end
	return t
end

-- Poteaux et boîtiers des carrefours de la rue i, dans son repère : les deux rues les mettent aux mêmes endroits, la
-- seconde pavée ne défait pas la première. Archi les pose en pavant ; les feux viennent après (Treuil).
function M.poteaux(rues, i)
	local t = {}
	for _, g in ipairs(M.grands_carrefours(rues)) do
		if g.rue == i or g.avec == i then
			local r = rues[g.rue]
			for _, n in ipairs(routes.carrefour(g.s, g.y, M.RUES[r.type].demi, g.demi).noeuds) do
				local p = routes.monde(r, n[1], n[2], n[3])
				local x, s = routes.local_(rues[i], p)
				t[#t + 1] = { x, n[2], s, n[4], 0 }
			end
		end
	end
	return t
end

-- Niveaux d'une rue : le relief en douceur, à la hauteur des rues déjà faites et de la place ; et à plat là où une
-- autre la croisera plus tard, trottoirs compris (constaté au J10b : en montant dès le bord du carrefour, elle y était
-- creusée d'un bloc par la suivante). Trop de relief : elle est raccourcie du bout le plus loin de son attache. rues :
-- toutes, dans l'ordre où elles se nivellent. Renvoie vrai, ou nil.
local function niveler(R, rues, i, place)
	local r = rues[i]
	local function a_plat(sol, fixes, croix)
		local L = routes.niveaux(sol, fixes)
		local plus_tard = {}
		for _, c in ipairs(croix) do if c.avec > i then plus_tard[#plus_tard + 1] = c end end
		if not L or not plus_tard[1] then return L end
		for _, marge in ipairs({ routes.LIBRE, 0 }) do
			local f = {}
			for s, y in pairs(fixes) do f[s] = y end
			for _, c in ipairs(plus_tard) do
				local b = M.bord(rues[c.avec].type) + marge
				local y = f[c.s] or L[max(1, min(r.n, c.s))]
				for s = max(1, c.s - b), min(r.n, c.s + b) do f[s] = f[s] or y end
			end
			local plat = routes.niveaux(sol, f)
			if plat then return plat end
		end
	end
	while r.n >= 12 do
		local sol, fixes, croix = {}, {}, carrefours(rues, i)
		for s = 1, r.n do
			local v = {}
			for x = -1, 1 do
				local a, b = point(r.axe, r.u0 + s, r.c + x * M.RUES[r.type].demi)
				v[#v + 1] = R.y(a, b)
			end
			table.sort(v)
			sol[s] = v[2] or v[1]
		end
		local attache
		for _, c in ipairs(croix) do
			local a = rues[c.avec]
			if a.niveaux then
				local y = a.niveaux[max(1, min(a.n, r.c - a.u0))]
				attache = attache or c.s
				local plat = c.demi + 2 * routes.LIBRE
				for s = max(1, c.s - plat), min(r.n, c.s + plat) do fixes[s] = y end
			end
		end
		if place then
			local q = rect_rue(r)
			local bute = touche(q, place, 1)
			for s = 1, bute and r.n or 0 do
				if touche(rect_rue(r, s, s), place, 1 + routes.LIBRE) then
					fixes[s] = fixes[s] or place.niveau
					attache = attache or s
				end
			end
		end
		r.niveaux = a_plat(sol, fixes, croix)
		if r.niveaux then return true end
		attache = attache or floor(r.n / 2)
		if attache > r.n / 2 then r.u0 = r.u0 + 6 end
		r.n = r.n - 6
	end
end

-- Tracés : la liste des rues voulues. Chacune : { axe, c, jeu, u0, u1, type, sur (indice de la rue où elle commence) }.
local function part(a, b, k, n) return floor(a + (b - a) * k / n + 0.5) end

local function rives(R, principal, b) -- rues perpendiculaires en quinconce, de part et d'autre de la rue principale
	local L, t = R.L, {}
	local n = max(1, floor((L - 16) / 40))
	local autre = principal.axe == "x" and "z" or "x"
	for _, cote in ipairs({ -1, 1 }) do
		for k = 1, n do
			local c = part(6, L - 7, (k - (cote < 0 and 0.68 or 0.32)), n)
			local u0, u1 = cote < 0 and 1 or principal.c + b, cote < 0 and principal.c - b or L - 2
			t[#t + 1] = { axe = autre, c = c, jeu = 6, u0 = u0, u1 = u1, type = "rue" }
		end
	end
	return t
end

local function cote_de_leau(R)
	local L, m, mieux, combien = R.L, floor(R.L / 3), nil, 0
	for _, b in ipairs({ { "z", 0, 0, m, L - 1, 1 }, { "z", L - 1 - m, 0, L - 1, L - 1, -1 }, { "x", 0, 0, L - 1, m, 1 },
			{ "x", 0, L - 1 - m, L - 1, L - 1, -1 } }) do
		local n = R.mouille(b[2], b[3], b[4], b[5])
		if n > combien then mieux, combien = b, n end
	end
	if mieux and combien > 0.06 * L * m then return mieux[1], mieux[6] end
end

local function tracer(R, pris, prog, P)
	local L, milieu = R.L, floor(R.L / 2)
	local G, b = "grande", M.RUES.grande.demi + 1
	local cx, notex = choisir_ligne(R, pris, "x", milieu, floor(L / 8), 1, L - 2, M.bord(G))
	local cz, notez = choisir_ligne(R, pris, "z", milieu, floor(L / 8), 1, L - 2, M.bord(G))
	local axe = notex <= notez and "x" or "z"
	local long, travers = axe == "x" and cx or cz, axe == "x" and "z" or "x"
	local principale = { axe = axe, c = long, jeu = 0, u0 = 1, u1 = L - 2, type = G }
	local trace, remarque = prog.trace, nil
	if trace == "rive" then
		local quai, sens = cote_de_leau(R)
		if quai then
			-- le quai : la première ligne au sec depuis l'eau, puis des rues qui s'en éloignent
			local c, B = nil, M.bord(G)
			for k = B + 1, L - B - 2 do
				local q = sens > 0 and k or L - 1 - k
				local x0, z0 = point(quai, 1, q - B - 1)
				local x1, z1 = point(quai, L - 2, q + B + 1)
				if R.mouille(x0, z0, x1, z1) <= 0.03 * L * (2 * B + 3) and not pris(x0, z0, x1, z1) then c = q break end
			end
			if c and (sens > 0 and L - c or c) > L / 3 then
				local t = { { axe = quai, c = c, jeu = 0, u0 = 1, u1 = L - 2, type = G, nom = "le Quai" } }
				local n, autre = max(1, floor((L - 12) / 34)), quai == "x" and "z" or "x"
				for k = 1, n do
					t[#t + 1] = { axe = autre, c = part(5, L - 6, k - 0.5, n), jeu = 6, u0 = sens > 0 and c + b or 1,
						u1 = sens > 0 and L - 2 or c - b, type = "rue" }
				end
				local fond = c + sens * 42
				if fond > 14 and fond < L - 14 then
					t[#t + 1] = { axe = quai, c = fond, jeu = 5, u0 = 1, u1 = L - 2, type = "rue" }
				end
				return t
			end
		end
		trace, remarque = "rue_principale", "pas de rive ici : une rue principale à la place"
	end
	if trace == "grille" then
		local n, t = L >= 88 and 2 or 1, { principale }
		principale.c = nil
		for k = 1, n do
			t[k == 1 and 1 or #t + 1] = { axe = axe, c = part(0, L - 1, k, n + 1), jeu = 8, u0 = 1, u1 = L - 2,
				type = k == 1 and G or "rue" }
		end
		for k = 1, n do
			t[#t + 1] = { axe = travers, c = part(0, L - 1, k, n + 1), jeu = 8, u0 = 1, u1 = L - 2, type = "rue" }
		end
		return t, remarque
	end
	if trace == "place_centrale" then
		-- la place au milieu, encadrée de quatre rues qui traversent la ville : on en fait le tour en véhicule sans quitter
		-- l'asphalte, et les façades d'en face la ferment sur ses quatre côtés
		local r, B, e = floor(P / 2), M.bord(G), M.bord("rue")
		local px, pz, note = milieu, milieu, nil
		for dx = -12, 12, 4 do for dz = -12, 12, 4 do
			local x, z = milieu + dx, milieu + dz
			local t = r + 2 * B + 1 -- la place et ses rues : un seul niveau
			local bas, haut = R.relief(x - t, z - t, x + t, z + t)
			local n = 3 * (haut - bas) + 5 * R.mouille(x - t, z - t, x + t, z + t) + 0.3 * (abs(dx) + abs(dz))
				+ (pris(x - t, z - t, x + t, z + t) and 500 or 0)
			if not note or n < note then px, pz, note = x, z, n end
		end end
		local t = { place = { x0 = px - r, z0 = pz - r, x1 = px + r, z1 = pz + r } }
		for i, v in ipairs({ { "x", pz - r - B - 1, G }, { "z", px - r - e - 1, "rue" }, { "z", px + r + e + 1, "rue" },
				{ "x", pz + r + e + 1, "rue" } }) do
			-- un village n'a pas la place de quatre rues : deux, et des façades ferment les deux autres côtés
			if i <= 2 or L >= VILLAGE then
				t[i] = { axe = v[1], c = v[2], jeu = 0, u0 = 1, u1 = L - 2, type = v[3] }
			end
		end
		return t, remarque
	end
	local t = { principale }
	for _, r in ipairs(rives(R, principale, b)) do t[#t + 1] = r end
	return t, remarque
end

-- La place, le long de la rue principale : près du milieu, sur le plus plat, de préférence à l'angle d'un carrefour
-- (deux rues la bordent, des façades ferment le reste : plus bas, placer).
local ANGLE = 14
local RECUL = 18 -- de quoi loger une parcelle derrière elle
local function poser_place(R, pris, rue, autres, P)
	local b, mieux, note = M.bord(rue.type), nil, nil
	local milieu = rue.u0 + floor(rue.n / 2)
	local departs = {}
	for du = -floor(R.L / 4), floor(R.L / 4), 2 do departs[#departs + 1] = { milieu + du - floor(P / 2), 0 } end
	for _, a in ipairs(autres) do
		if a.axe ~= rue.axe then
			departs[#departs + 1] = { a.c + M.bord(a.type) + 1, ANGLE }
			departs[#departs + 1] = { a.c - M.bord(a.type) - P, ANGLE }
		end
	end
	for _, cote in ipairs({ 1, -1 }) do
		for _, depart in ipairs(departs) do
			local u0 = depart[1]
			local du = u0 + floor(P / 2) - milieu
			local v0 = cote > 0 and rue.c + b + 1 or rue.c - b - P
			local x0, z0 = point(rue.axe, u0, v0)
			local r = { x0 = x0, z0 = z0, x1 = x0 + P - 1, z1 = z0 + P - 1 }
			local libre = x0 >= 1 and z0 >= 1 and r.x1 <= R.L - 2 and r.z1 <= R.L - 2 and u0 > rue.u0
				and u0 + P <= rue.u0 + rue.n and R.mouille(r.x0, r.z0, r.x1, r.z1) == 0
				and not pris(r.x0, r.z0, r.x1, r.z1)
			for _, a in ipairs(autres) do libre = libre and not touche(r, rect_rue(a)) end
			if libre then
				local bas, haut = R.relief(r.x0, r.z0, r.x1, r.z1)
				-- trop près du bord de la ville, rien ne pourrait la fermer de ce côté
				local bord = min(r.x0, r.z0, R.L - 1 - r.x1, R.L - 1 - r.z1)
				local n = 5 * (haut - bas) + 0.4 * abs(du) - depart[2] + 3 * max(0, RECUL - bord)
				if not note or n < note then mieux, note = r, n end
			end
		end
	end
	return mieux
end

-- Parcelles -----------------------------------------------------------------------------------------------------------
-- Points d'ancrage des quartiers : le premier autour de la place, les autres loin des précédents, au sec.
local function ancrages(R, place, n)
	local L, t = R.L, { place }
	while #t < n do
		local mieux, note
		for _, x in ipairs({ 0.22, 0.5, 0.78 }) do for _, z in ipairs({ 0.22, 0.5, 0.78 }) do
			local p = { x = floor(L * x), z = floor(L * z) }
			local d = math.huge
			for _, a in ipairs(t) do d = min(d, abs(a.x - p.x) + abs(a.z - p.z)) end
			local r = floor(L / 7)
			d = d - 0.4 * R.mouille(p.x - r, p.z - r, p.x + r, p.z + r)
			if not note or d > note then mieux, note = p, d end
		end end
		t[#t + 1] = mieux
	end
	return t
end

local FACADES = { x = { [1] = "sud", [-1] = "nord" }, z = { [1] = "ouest", [-1] = "est" } }
local OPPOSEE = { nord = "sud", sud = "nord", est = "ouest", ouest = "est" }
local SUR_LA_PLACE, EN_FACE = 25, 15 -- ce que vaut une façade sur la place, ou de l'autre côté de la rue
local DEHORS = { { "ouest", "x0", -1 }, { "est", "x1", 1 }, { "sud", "z0", -1 }, { "nord", "z1", 1 } }

-- Terre à remuer pour mettre la parcelle à ce niveau, estimée.
local function terre(l, niveau, surface)
	local s = 0
	for _, y in ipairs(l) do s = s + abs(y - niveau) end
	return #l > 0 and s * surface / #l or math.huge
end

local function placer(R, pris, rues, place, demandes, ancres, souffler)
	local L, faites, retirees = R.L, {}, {}
	local rects = { place }
	for _, r in ipairs(rues) do rects[#rects + 1] = rect_rue(r) end
	local centre = { x = (place.x0 + place.x1) / 2, z = (place.z0 + place.z1) / 2 }
	for _, d in ipairs(demandes) do
		souffler()
		local f, a = M.FONCTIONS[d.fonction], ancres[d.quartier]
		local ecart = d.fonction == "maison" and 1 or 2
		local mieux, note
		local function essayer(r, y, facade, sortie, prime)
			for _, q in ipairs(rects) do if touche(r, q) then return end end
			for _, q in ipairs(faites) do
				if touche(r, q, d.fonction == "maison" and q.fonction == "maison" and 1 or ecart) then return end
			end
			if R.mouille(r.x0, r.z0, r.x1, r.z1) > 0 or pris(r.x0, r.z0, r.x1, r.z1) then return end
			local bas, haut, milieu, l = R.relief(r.x0, r.z0, r.x1, r.z1)
			if haut - bas > (f.pente or 9) or abs(milieu - y) > 5 then return end
			local surface = (r.x1 - r.x0 + 1) * (r.z1 - r.z0 + 1)
			local remue = terre(l, y, surface)
			if remue > TERRE_MAX and not f.pente then return end
			local x, z = (r.x0 + r.x1) / 2, (r.z0 + r.z1) / 2
			local bord = min(r.x0, r.z0, L - 1 - r.x1, L - 1 - r.z1)
			local n = (f.bord and 0.25 or 1) * (abs(x - a.x) + abs(z - a.z)) + 3 * (haut - bas) + remue / 60
				+ (f.bord and 5 * bord or 0) + (f.loin and -f.loin * (abs(x - centre.x) + abs(z - centre.z)) or 0)
			if f.plat then n = n + 10 * max(0, haut - bas - 2) end
			n = n - (prime or 0)
			if d.fonction == "maison" then -- une rue se tient : les maisons se serrent, façade contre façade
				for _, q in ipairs(faites) do
					if q.facade == facade and touche(r, q, 2) and q.fonction == "maison" then n = n - 7 break end
				end
			end
			if not note or n < note - 1e-6 then
				note = n
				mieux = { x0 = r.x0, z0 = r.z0, x1 = r.x1, z1 = r.z1, niveau = y, facade = facade, bas = bas, haut = haut,
					sortie = sortie }
			end
		end
		-- la place d'abord : là où aucune rue ne la borde, une façade la ferme
		local civile = f.zone == "chantier" and d.fonction ~= "entrepot"
		for _, e in ipairs(civile and DEHORS or {}) do
			local lx, lz = point(e[1] == "sud" or e[1] == "nord" and "x" or "z", d.w, d.d)
			local cote = e[1] == "ouest" and { place.x0 - lx } or e[1] == "est" and { place.x1 + 1 } or nil
			for k = -3, (cote and place.z1 - place.z0 - lz or place.x1 - place.x0 - lx) + 4 do
				local x0 = cote and cote[1] or place.x0 + k
				local z0 = cote and place.z0 + k or e[1] == "sud" and place.z0 - lz or e[1] == "nord" and place.z1 + 1
				local q = { x0 = x0, z0 = z0, x1 = x0 + lx - 1, z1 = z0 + lz - 1 }
				if q.x0 >= 1 and q.z0 >= 1 and q.x1 <= L - 2 and q.z1 <= L - 2 then
					essayer(q, place.niveau, OPPOSEE[e[1]], nil, SUR_LA_PLACE)
				end
			end
		end
		for _, r in ipairs(rues) do
			local b = M.bord(r.type)
			local mesures = { { d.w, d.d } }
			if f.bord and d.w ~= d.d then mesures[2] = { d.d, d.w } end
			for _, m in ipairs(mesures) do
				local w, p = m[1], m[2]
				for _, cote in ipairs({ 1, -1 }) do
					local v0 = cote > 0 and r.c + b + 1 or r.c - b - p
					local function ici(u)
						local x0, z0 = point(r.axe, u, v0)
						local lx, lz = point(r.axe, w, p)
						local q = { x0 = x0, z0 = z0, x1 = x0 + lx - 1, z1 = z0 + lz - 1 }
						if q.x0 < 1 or q.z0 < 1 or q.x1 > L - 2 or q.z1 > L - 2 then return end
						local sortie
						if f.bord then -- au ras de la ville, le grand côté vers le dehors (une gare : ses voies en sortent)
							local d0
							for _, e in ipairs(DEHORS) do
								local dist = e[3] < 0 and q[e[2]] or L - 1 - q[e[2]]
								local axe_long = (e[1] == "est" or e[1] == "ouest") and lx or lz
								if (not f.mesures or axe_long == max(lx, lz)) and (not d0 or dist < d0) then sortie, d0 = e[1], dist end
							end
							if f.mesures and (not d0 or d0 > 6) then return end
						end
						local y = r.niveaux[max(1, min(r.n, u + floor(w / 2) - r.u0))]
						-- de l'autre côté de la rue, face à la place : elle la ferme aussi
						local face = { x0 = q.x0, z0 = q.z0, x1 = q.x1, z1 = q.z1 }
						local bout = (r.axe == "x" and "z" or "x") .. (cote > 0 and "0" or "1")
						face[bout] = face[bout] - cote * (2 * b + 2)
						essayer(q, y, FACADES[r.axe][cote], sortie, civile and touche(face, place) and EN_FACE or nil)
					end
					for u = r.u0 + 1, r.u0 + r.n - w + 1, 2 do ici(u) end
					ici(r.u0 + r.n - w + 1) -- jusqu'au bout de la rue
				end
			end
		end
		if mieux then
			mieux.fonction, mieux.taille, mieux.style, mieux.quartier, mieux.rang = d.fonction, d.taille, d.style,
				d.quartier, d.rang
			faites[#faites + 1] = mieux
		else
			retirees[#retirees + 1] = d
		end
	end
	return faites, retirees
end

-- Une rue s'arrête où la ville s'arrête : un peu après sa dernière parcelle, son dernier carrefour ou la place. La
-- première traverse toute l'emprise : c'est par elle qu'on arrive.
local APRES = 3
local function ecourter(rues, i, faites, place, L)
	local r = rues[i]
	local de, a = r.n, 1
	local function garder(q, marge)
		local bout = rect_rue(r)
		if not touche(bout, q, 1) then return end
		local u0, u1 = q.x0, q.x1
		if r.axe == "z" then u0, u1 = q.z0, q.z1 end
		de, a = min(de, max(1, u0 - r.u0 - marge)), max(a, min(r.n, u1 - r.u0 + marge))
	end
	for _, p in ipairs(faites) do garder(p, APRES) end
	garder(place, routes.LIBRE)
	for j, autre in ipairs(rues) do if j ~= i then garder(rect_rue(autre), routes.LIBRE + 2) end end
	-- le bout est à plat : pas de rampe contre le trottoir qui ferme la rue
	local function plat(s, pas) return r.niveaux[s] == r.niveaux[s + pas] and r.niveaux[s] == r.niveaux[s + 2 * pas] end
	while de > 1 and not plat(de, 1) do de = de - 1 end
	while a < r.n and not plat(a, -1) do a = a + 1 end
	if a - de + 1 < 12 or de <= 4 and a >= r.n - 3 then return end
	if de <= 4 then de = 1 end
	if a >= r.n - 3 then a = r.n end
	local niveaux = {}
	for s = de, a do niveaux[#niveaux + 1] = r.niveaux[s] end
	r.u0, r.n, r.niveaux = r.u0 + de - 1, a - de + 1, niveaux
end

-- Bouts d'une rue en cul-de-sac : un trottoir les ferme (routes.compiler). Ni au bord de la ville, où la route pourra
-- continuer, ni contre une autre rue ou la place.
local function fermer(rues, i, L)
	local r = rues[i]
	r.bouts = {}
	for quoi, s in pairs({ debut = 1, fin = r.n }) do
		local u, libre = r.u0 + s, true
		for j, a in ipairs(rues) do if j ~= i then libre = libre and not touche(rect_rue(r, s, s), rect_rue(a), 1) end end
		if libre and u > 3 and u < L - 4 then r.bouts[quoi] = true end
	end
end

-- D'abord ce qui veut le bord de la ville, puis la première parcelle de chaque autre métier (les maisons d'Archi
-- prendraient tout), puis le reste. Un village garde sa place aux maisons.
local function priorite(d)
	local f = M.FONCTIONS[d.fonction]
	return f.bord and 1 or f.zone ~= "chantier" and d.premiere and 2 or 3
end

local RANG_TAILLE = { imposee = 0, grande = 1, moyenne = 2, petite = 3 }

-- Compile le programme sur ce terrain. t : { cote, sol, eau, pris(x0, z0, x1, z1) -> vrai (déjà à quelqu'un), dues,
-- souffler() (appelé entre deux morceaux de calcul : le jeu y rend la main) }.
-- Renvoie le plan { nom, caractere, trace, cote, rues, parcelles, quartiers, retirees, remarques, sol }, ou nil,
-- raison. Parcelles : la place et les rues d'un quartier d'abord, puis ce qu'on y bâtit ; numérotées dans cet ordre.
function M.compiler(prog, t)
	local R = relever(t)
	local pris, L = t.pris or function() return false end, t.cote
	local souffler = t.souffler or function() end
	souffler()
	if R.mouille(0, 0, L - 1, L - 1) > 0.5 * L * L then return nil, "trop d'eau : cherche un terrain plus sec" end
	local place_voulue = prog.place or {}
	local P = min(COTE_PLACE[place_voulue.taille or "moyenne"], L < 72 and 13 or 25)
	local voulues, remarque = tracer(R, pris, prog, P)
	local remarques = { remarque }
	local place, rues = voulues.place, {}
	for i, v in ipairs(voulues) do
		souffler()
		local b = M.bord(v.type)
		local c = v.jeu == 0 and v.c or choisir_ligne(R, pris, v.axe, v.c, v.jeu, v.u0, v.u1, b)
		if c then
			local r = { nom = v.nom, axe = v.axe, c = c, u0 = v.u0 - 1, n = v.u1 - v.u0 + 1, type = v.type }
			-- elle s'attache à sa rue ou à la place : le bout qui la touche
			local attache
			if i > 1 and v.u0 > 1 then attache = 1 elseif i > 1 and v.u1 < L - 2 then attache = r.n end
			local proche = false -- deux rues parallèles trop voisines
			for _, a in ipairs(rues) do
				if a.axe == r.axe and touche(rect_rue(r), rect_rue(a), 8) then proche = true end
			end
			r = not proche and r.n >= 12 and au_sec(R, pris, r, attache)
			if r and r.n >= 12 then rues[#rues + 1] = r end
		end
	end
	if not rues[1] then return nil, "aucune rue ne passe : trop d'eau, ou trop de zones déjà ouvertes" end
	if place and (R.mouille(place.x0, place.z0, place.x1, place.z1) > 0 or pris(place.x0, place.z0, place.x1, place.z1))
		then return nil, "le milieu est déjà pris, ou en eau : un autre tracé, ou un autre lieu" end
	if not place then
		local autres = {}
		for i = 2, #rues do autres[#autres + 1] = rues[i] end
		place = poser_place(R, pris, rues[1], autres, P) or poser_place(R, pris, rues[1], autres, COTE_PLACE.petite)
		if not place then return nil, "pas de quoi faire une place le long de la rue principale" end
	end
	place.niveau = select(3, R.relief(place.x0, place.z0, place.x1, place.z1))
	local bas, haut = R.relief(place.x0, place.z0, place.x1, place.z1)
	if haut - bas > 10 then return nil, "trop de relief pour une place : un terrain plus doux" end
	place.bas, place.haut = bas, haut
	local suivante = 1
	while rues[suivante] do
		if niveler(R, rues, suivante, place) then suivante = suivante + 1 else table.remove(rues, suivante) end
	end
	if not rues[1] then return nil, "trop de relief pour y tracer des rues" end
	local centre = { x = floor((place.x0 + place.x1) / 2), z = floor((place.z0 + place.z1) / 2) }
	local ancres = ancrages(R, centre, #prog.quartiers)
	-- par priorité, puis quartier par quartier, du plus grand au plus petit
	local demandes = M.demandes(prog, t.dues, L)
	local faites, retirees, ecartees = nil, nil, {}
	for _ = 1, 8 do
		table.sort(demandes, function(a, b)
			local ra, rb = priorite(a), priorite(b)
			if ra ~= rb then return ra < rb end
			if a.quartier ~= b.quartier then return a.quartier < b.quartier end
			if RANG_TAILLE[a.taille] ~= RANG_TAILLE[b.taille] then return RANG_TAILLE[a.taille] < RANG_TAILLE[b.taille] end
			return a.rang < b.rang
		end)
		faites, retirees = placer(R, pris, rues, place, demandes, ancres, souffler)
		-- plusieurs petites sans place alors qu'une grande en a une : la grande s'en va, on recommence ; pour une ou deux,
		-- elle reste (une ville sans halle ni repère n'est qu'un lotissement)
		local grande
		for i, d in ipairs(demandes) do
			if d.taille == "grande" and not M.FONCTIONS[d.fonction].bord then grande = i end
		end
		local petites = 0
		for _, d in ipairs(retirees) do if d.taille ~= "grande" then petites = petites + 1 end end
		if petites < GRANDE_VAUT or not grande then break end
		ecartees[#ecartees + 1] = table.remove(demandes, grande)
	end
	for _, d in ipairs(ecartees) do retirees[#retirees + 1] = d end
	if #faites < 4 then return nil, "presque rien ne tient ici : un terrain plus plat, plus sec, ou plus grand" end
	for i = 2, #rues do ecourter(rues, i, faites, place, L) end
	for i, r in ipairs(rues) do fermer(rues, i, L) end
	-- chaque rue au quartier dont elle est la plus proche ; la première, au premier
	local parcelles, quartiers = {}, {}
	local rang = {}
	for i, r in ipairs(rues) do
		local q, mieux = 1, nil
		if i > 1 then
			local e = rect_rue(r)
			for k, a in ipairs(ancres) do
				local d = max(0, e.x0 - a.x, a.x - e.x1) + max(0, e.z0 - a.z, a.z - e.z1)
				if not mieux or d < mieux then q, mieux = k, d end
			end
		end
		rang[#rang + 1] = { quartier = q, ordre = i, rue = r }
	end
	for q, v in ipairs(prog.quartiers) do
		quartiers[q] = { nom = v.nom, ambiance = v.ambiance, style = v.style }
		for _, x in ipairs(rang) do
			if x.quartier == q then
				local e = rect_rue(x.rue)
				local nom = x.rue.nom or x.ordre == 1 and "la Grand-Rue" or ("la rue n° %d"):format(x.ordre)
				x.rue.nom = nom
				parcelles[#parcelles + 1] = { fonction = "rue", quartier = q, x0 = e.x0, z0 = e.z0, x1 = e.x1, z1 = e.z1,
					rue = x.ordre, nom = nom, niveau = x.rue.niveaux[1], bas = min(unpack(x.rue.niveaux)),
					haut = max(unpack(x.rue.niveaux)) }
			end
		end
		if q == 1 then
			place.fonction, place.quartier, place.centre = "place", 1, place_voulue.centre or "fontaine"
			table.insert(parcelles, min(2, #parcelles + 1), place)
		end
		local l = {}
		for _, p in ipairs(faites) do if p.quartier == q then l[#l + 1] = p end end
		table.sort(l, function(a, b) return a.rang < b.rang end)
		for _, p in ipairs(l) do parcelles[#parcelles + 1] = p end
	end
	for i, p in ipairs(parcelles) do p.id, p.rang = i, nil end
	for i, r in ipairs(rues) do r.croix = carrefours(rues, i) end
	return { nom = prog.nom, caractere = prog.caractere, trace = prog.trace, cote = L, rues = rues, parcelles = parcelles,
		quartiers = quartiers, retirees = retirees, remarques = remarques, sol = M.releve(R), bas = R.bas, haut = R.haut }
end

-- Le plan posé dans le monde, coin sud-ouest en (x0, z0). Le relevé du sol reste local.
function M.poser(plan, x0, z0)
	plan.x0, plan.z0 = x0, z0
	for _, p in ipairs(plan.parcelles) do
		p.x0, p.x1, p.z0, p.z1 = p.x0 + x0, p.x1 + x0, p.z0 + z0, p.z1 + z0
	end
	for _, r in ipairs(plan.rues) do
		local c, u = r.axe == "x" and z0 or x0, r.axe == "x" and x0 or z0
		r.c, r.u0 = r.c + c, r.u0 + u
	end
	return plan
end

-- Relevé du sol, le plus bas de chaque carré de 8 : ce sous quoi un mineur doit rester (M.dessous).
function M.releve(R)
	local t, n = {}, math.ceil(R.L / M.CASE)
	for k = 0, n - 1 do for i = 0, n - 1 do
		local y
		for x = i * M.CASE, min(R.L, (i + 1) * M.CASE) - 1, 2 do for z = k * M.CASE, min(R.L, (k + 1) * M.CASE) - 1, 2 do
			local s = R.y(x, z)
			if s then y = min(y or s, s) end
		end end
		t[#t + 1] = y or -31000
	end end
	return t
end

-- Hauteur que ne dépasse pas un travail sous la ville en (x, z) (repère local) ; nil hors de la ville.
function M.dessous(plan, x, z)
	local n = math.ceil(plan.cote / M.CASE)
	local i, k = floor(x / M.CASE), floor(z / M.CASE)
	if i < 0 or k < 0 or i >= n or k >= n then return nil end
	local y = math.huge
	for a = max(0, i - 1), min(n - 1, i + 1) do for b = max(0, k - 1), min(n - 1, k + 1) do
		y = min(y, plan.sol[b * n + a + 1])
	end end
	return y - M.SOUS
end

-- La place, comme une route très large : pavage en étoile, anneau, lampadaires et massifs aux coins ; au milieu, le
-- terrain nu de son édifice (creux : demi-largeur laissée libre). demi : demi-largeur. Même format que routes.compiler.
function M.paver_place(demi, creux)
	local noeuds, vides = {}, {}
	local function poser(x, y, s, role) noeuds[#noeuds + 1] = { x, y, s, role, 0 } end
	local n, m = 2 * demi + 1, demi + 1
	local coin = demi - 1
	for s = 1, n do
		for x = -demi, demi do
			local z = s - m
			local r, d = max(abs(x), abs(z)), abs(x) + abs(z)
			for h = 1, 14 do vides[#vides + 1] = { x, h, s } end
			local role = "pavage"
			if r <= creux then role = "gazon"
			elseif r == demi or r == creux + 1 then role = "bordure"
			elseif x == 0 or z == 0 or abs(x) == abs(z) or d % 6 == 0 then role = "motif" end
			poser(x, 0, s, role)
			if abs(x) == coin and abs(z) == coin then
				for h = 1, 3 do poser(x, h, s, "poteau") end
				poser(x, 4, s, "lanterne")
			elseif demi - creux >= 4 and r == coin and min(abs(x), abs(z)) >= coin - 2 then
				poser(x, 1, s, "haie") -- un massif de part et d'autre de chaque lampadaire
			end
		end
	end
	return { noeuds = noeuds, vides = vides }
end

-- Ce qui habille une parcelle bâtie : une clôture sur les côtés et au fond (la façade reste ouverte sur la rue), et
-- l'allée menée jusqu'au trottoir. Un quartier a des clôtures, le suivant des haies. pris : colonnes « x,z » du
-- bâtiment et de ses abords ; allee : celles de son allée. Renvoie { { x, z, rôle } … } ; "chemin" se pose dans le sol.
M.ENCLOS = { maison = true, jardin = true, entrepot = true }
function M.habiller(p, pris, allee)
	local t = {}
	if not M.ENCLOS[p.fonction] or not p.facade then return t end
	local role = (p.fonction == "jardin" or p.quartier % 2 == 0) and "haie" or "cloture"
	for x = p.x0, p.x1 do for z = p.z0, p.z1 do
		local bords = { ouest = x == p.x0, est = x == p.x1, sud = z == p.z0, nord = z == p.z1 }
		local devant = bords[p.facade]
		bords[p.facade] = nil
		local k = x .. "," .. z
		if devant then
			-- la dernière case, entre l'allée du bâtiment et le trottoir
			local d = ({ ouest = { 1, 0 }, est = { -1, 0 }, sud = { 0, 1 }, nord = { 0, -1 } })[p.facade]
			if not pris[k] and allee[(x + d[1]) .. "," .. (z + d[2])] then t[#t + 1] = { x, z, "chemin" } end
		elseif not pris[k] and (bords.ouest or bords.est or bords.sud or bords.nord) then
			t[#t + 1] = { x, z, role }
		end
	end end
	return t
end

-- Où poser un plan sur sa parcelle : façade sur rue (à un bloc), au milieu de la largeur, le jardin derrière.
-- tourner : plans/orienter.lua. Renvoie le lieu (x, z) à donner au chantier, ou nil, raison.
function M.implanter(p, plan, orientation, tourner)
	local e, x0, z0, x1, z1 = plan.emprise, math.huge, math.huge, -math.huge, -math.huge
	for _, c in ipairs({ { e.x0, e.z0 }, { e.x1, e.z0 }, { e.x0, e.z1 }, { e.x1, e.z1 } }) do
		local x, z = tourner(orientation, c[1], c[2])
		x0, z0, x1, z1 = min(x0, x), min(z0, z), max(x1, x), max(z1, z)
	end
	local lx, lz = p.x1 - p.x0 + 1, p.z1 - p.z0 + 1
	if x1 - x0 + 1 > lx or z1 - z0 + 1 > lz then
		return nil, ("trop grand pour la parcelle : %d × %d avec ses abords, elle fait %d × %d"):format(x1 - x0 + 1,
			z1 - z0 + 1, lx, lz)
	end
	-- place libre de chaque côté : partagée en deux dans la largeur ; un seul bloc devant, le reste derrière
	local fx, fz = lx - (x1 - x0 + 1), lz - (z1 - z0 + 1)
	local dx, dz = floor(fx / 2), floor(fz / 2)
	if orientation == "ouest" then dx = min(1, fx) elseif orientation == "est" then dx = fx - min(1, fx)
	elseif orientation == "sud" then dz = min(1, fz) else dz = fz - min(1, fz) end
	local ax = plan.ancre and plan.ancre.x or (plan.largeur - 1) / 2
	local az = plan.ancre and plan.ancre.z or (plan.profondeur - 1) / 2
	local cx, cz = tourner(orientation, ax, az)
	return { x = p.x0 + dx - x0 + cx, z = p.z0 + dz - z0 + cz }
end

return M
