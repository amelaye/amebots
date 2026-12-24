-- Routes, carrefours et feux (docs/OUTILS.md §5.8 et §6 ; docs/SPEC.md §7.1) : tracer_route (Archi, mod streets) et
-- poser_feux (Inge, feux de streets et contrôleur ltc4000e). Archi trace, terrasse, pave, et prépare chaque carrefour ;
-- elle en commande les feux à Inge, qui les pose et règle le contrôleur en cycle automatique. Le carnet des routes est
-- commun (mod storage) : une route qui en croise une autre s'y raccorde à la bonne hauteur.
local mp = amebots.modpath
local routes = dofile(mp .. "/plans/routes.lua")
local coupes = dofile(mp .. "/plans/coupes.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local communs = dofile(mp .. "/outils/communs.lua")
local M = { plans = routes }
local S = core.get_translator("amebots")
local construction
function M.init(c) construction = c return M end

local CLE = "routes"
local TRONCON = 10 -- pas le long de la route, travaillés d'un seul tenant
local ROUTES_MAX = 24 -- au-delà, la Reine en oublie ou en ferme : un réseau, pas un quadrillage
function M.carnet()
	local lu = amebots.stockage:get_string(CLE)
	local d = lu ~= "" and core.parse_json(lu) or {}
	d.suivant, d.liste, d.carrefours = d.suivant or 1, d.liste or {}, d.carrefours or {}
	return d
end
local function ecrire(d) amebots.stockage:set_string(CLE, core.write_json(d)) end

local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function lire(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	return n and n.name
end
local function def(nom) return core.registered_nodes[nom] end

-- Palette des routes, taillée dans moreblocks ; un marquage sans pente laisse la chaussée nue sur la rampe.
local palette
function M.palette()
	if palette then return palette end
	local p = {}
	for role, l in pairs(routes.PALETTE) do
		for _, n in ipairs(l) do p[role] = p[role] or construction.reel(n) end
	end
	palette = coupes.palette(p, construction.reel, construction.scie)
	return palette
end
-- Nœud d'un rôle dans une palette ; un marquage qui n'a pas cette dalle laisse l'asphalte nu.
function M.noeud_de(p)
	return function(role)
		local base, forme = coupes.role(role)
		local n = p[role]
		if forme and p[base] ~= p.chaussee and p.chaussee and n == p[base] and base ~= "trottoir" then
			n = p["chaussee@" .. forme]
		end
		return type(n) == "string" and n or nil
	end
end
local function noeud(role) return M.noeud_de(M.palette())(role) end
local function pareil(a, b) return amebots.machines.catalogue.meme(a, b) end -- une lampe allumée est la même lampe

-- Carrefours de la nouvelle route r avec celles qui existent : { { s, demi, y, autre } … }, ou nil, raison.
local function croisements(d, r, n)
	local t = {}
	local ids = {}
	for k in pairs(d.liste) do ids[#ids + 1] = tonumber(k) end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local a = d.liste[tostring(id)]
		local w2 = routes.TYPES[a.type].demi
		if a.axe ~= r.axe then
			-- le point de rencontre des deux axes, vu de chacune
			local p = r.axe == "z" and { x = r.c, z = a.c } or { x = a.c, z = r.c }
			local _, s = routes.local_(r, p)
			local _, sa = routes.local_(a, p)
			if s >= 1 - w2 and s <= n + w2 and sa >= 1 - r.demi and sa <= #a.niveaux + r.demi then
				local y = a.niveaux[math.max(1, math.min(#a.niveaux, sa))]
				-- on ne coupe pas une côte : le carrefour et ses passages piétons sont à plat, sur les deux routes
				local cote = routes.dalles(a.niveaux, function() return true end)
				for k = math.max(1, sa - r.demi - routes.LIBRE), math.min(#cote, sa + r.demi + routes.LIBRE) do
					if cote[k] > 0 or a.niveaux[k] ~= y then
						return nil, ("elle couperait « %s » dans une côte : croise-la plus loin, sur du plat"):format(a.nom)
					end
				end
				t[#t + 1] = { s = s, demi = w2, y = y, autre = a, sa = sa }
			end
		elseif math.abs(a.c - r.c) <= r.demi + w2 + 4 then
			local s1, s2 = a.u0 + 1, a.u0 + #a.niveaux
			if s1 <= r.u0 + n and s2 >= r.u0 + 1 then
				return nil, ("elle longerait la route %d « %s » de trop près"):format(a.id, a.nom)
			end
		end
	end
	return t
end

-- Lampadaires de ses autres routes trop près du nouveau carrefour : { [clé] = position }. Ils gênent le passage et les
-- feux (constaté dans le moteur, 2026-12-24) ; on ne reprend que ce que ce bot a posé.
local function lampadaires(bot, r, croix)
	local t = {}
	for _, c in ipairs(croix) do
		local a = c.autre
		local w = routes.TYPES[a.type].demi
		local bord = w + routes.TYPES[a.type].trottoir
		local pieces = { noeud("poteau"), noeud("coude"), noeud("lampe") }
		for s = math.max(1, c.sa - r.demi - 5), math.min(#a.niveaux, c.sa + r.demi + 5) do
			for x = -bord, bord do
				for h = 1, math.abs(x) >= w and routes.HAUT_LAMPE or 0 do -- le poteau, et sa crosse au-dessus de la rive
					local p = routes.monde(a, x, a.niveaux[s] + h, s)
					local la = lire(p.x, p.y, p.z)
					for _, n in ipairs(pieces) do
						if la and pareil(la, n) and amebots.annulation.pose_par(bot, p) then t[p.x .. "," .. p.y .. "," .. p.z] = p end
					end
				end
			end
		end
	end
	return t
end

-- Étapes : dégager, remblayer, puis paver ; ce qui est déjà le bon bloc reste. lampes : à reprendre (lampadaires).
-- voulu_de(rôle) -> nœud (facultatif) : les matériaux d'une autre voirie, les rues d'une ville (outils/ville.lua).
-- siens (facultatif) : ce que ce bot a posé là ; si le plan veut la case, il peut y toucher, sinon elle reste.
local function etapes_de(r, plan, sol, lampes, voulu_de, siens)
	lampes, siens = lampes or {}, siens or {}
	local vers = voulu_de or noeud
	local creuser, poser, vus = {}, {}, {}
	local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
	local voulu = {}
	for _, n in ipairs(plan.noeuds) do
		local nom = vers(n[4])
		if nom and amebots.garde.posable(nom) then
			local p, p2 = routes.monde(r, n[1], n[2], n[3], n[5])
			voulu[cle(p)] = { p, nom, p2 } -- le dernier posé gagne (carrefour par-dessus la route)
		end
	end
	local function enlever(p)
		local k = cle(p)
		local la = lire(p.x, p.y, p.z)
		if vus[k] or not la or la == "air" then return end
		local v = voulu[k]
		local dd = def(la) or {}
		if v and pareil(la, v[2]) or dd.buildable_to and (dd.liquidtype or "none") == "none" then return end
		if v and terrain.naturel(dd) then return end -- la pose s'en charge
		if not terrain.naturel(dd) and not la:find("^streets:") and not lampes[k] and not siens[k] then return la end
		vus[k] = true
		creuser[#creuser + 1] = { op = "creuser", pos = p, rang = 1 }
		if la:find("^streets:mark_") then -- gratter un marquage laisse l'asphalte dessous : encore un coup de pioche
			creuser[#creuser + 1] = { op = "creuser", pos = p, rang = 2 }
		end
	end
	for _, p in pairs(lampes) do if not voulu[cle(p)] then enlever(p) end end -- (l'ordre se fait plus bas)
	for _, v in ipairs(plan.vides) do
		local p = routes.monde(r, v[1], v[2], v[3])
		if not voulu[cle(p)] then
			local gene = enlever(p)
			if gene then return nil, ("quelque chose est bâti sur le passage : %s en %s"):format(construction.lisible(gene),
				core.pos_to_string(p)) end
		end
	end
	local remblai = vers("remblai")
	local liste = {}
	for _, v in pairs(voulu) do liste[#liste + 1] = v end
	for _, n in ipairs(plan.noeuds) do -- sous la chaussée, jusqu'au sol
		if n[2] == r.niveaux[n[3]] and sol[n[3]] then
			local p = routes.monde(r, n[1], n[2], n[3])
			for y = p.y - 1, p.y - routes.ECART_MAX - 4, -1 do
				local la = lire(p.x, y, p.z)
				local dd = la and def(la)
				if not dd or dd.walkable ~= false then break end
				local q = { x = p.x, y = y, z = p.z }
				if not voulu[cle(q)] then
					local e = { q, remblai, 0 }
					voulu[cle(q)], liste[#liste + 1] = e, e
				end
			end
		end
	end
	for _, v in ipairs(liste) do
		local gene = enlever(v[1])
		if gene then return nil, ("quelque chose est bâti sur le passage : %s"):format(construction.lisible(gene)) end
		local la = lire(v[1].x, v[1].y, v[1].z)
		if not (la and la ~= v[2] and pareil(la, v[2])) then -- (de nuit, une lampe déjà posée est allumée)
			poser[#poser + 1] = { op = "placer", pos = v[1], nom = v[2], param2 = v[3], rang = 1 }
		end
	end
	-- par tronçons de dix pas, chacun dégagé puis pavé : rangée par rangée sur toute la longueur, Archi refaisait la rue
	-- d'un bout à l'autre pour chaque hauteur (cinq blocs par seconde au lieu de vingt, mesuré dans le moteur au J10b)
	local troncons, ordre = {}, {}
	for _, l in ipairs({ creuser, poser }) do
		for _, e in ipairs(l) do
			local _, s = routes.local_(r, e.pos)
			local k = math.floor((s - 1) / TRONCON)
			if not troncons[k] then troncons[k] = {}; ordre[#ordre + 1] = k end
			table.insert(troncons[k], e)
		end
	end
	table.sort(ordre)
	local t = {}
	for _, k in ipairs(ordre) do
		table.sort(troncons[k], function(a, b) -- déblai du haut vers le bas, puis poses du bas vers le haut
			if a.op ~= b.op then return a.op == "creuser" end
			if a.pos.y ~= b.pos.y then return (a.pos.y > b.pos.y) == (a.op == "creuser") end
			if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
			if a.pos.z ~= b.pos.z then return a.pos.z < b.pos.z end
			return a.rang < b.rang
		end)
		for _, e in ipairs(construction.ranger(troncons[k])) do t[#t + 1] = e end
	end
	return t
end
M.etapes_de = etapes_de

-- Le terrain le long de l'axe : hauteurs, ou nil, raison.
local function profil(r, n, y0)
	local sol, eau = {}, 0
	for s = 1, n do
		local h = {}
		for _, x in ipairs({ -r.demi, 0, r.demi }) do
			local p = routes.monde(r, x, 0, s)
			local y = terrain.surface(lire, def, p.x, p.z, y0 + 24, y0 - 24)
			if not y then return nil, S("carte pas chargée là-bas") end
			if terrain.liquide(def(lire(p.x, y + 1, p.z) or "air") or {}) then eau = eau + 1 end
			h[#h + 1] = y
		end
		table.sort(h)
		sol[s] = h[2]
	end
	if eau > 6 then return nil, "de l'eau en travers : une route ne traverse pas un lac" end
	return sol
end
M.profil = profil

local function commander_feux(bot, c)
	local inge
	for _, f in ipairs(amebots.fiches.liste) do
		for _, o in ipairs(f.outils) do if o == "poser_feux" then inge = f end end
	end
	if not inge or not amebots.presence.entite.objet(inge.nom) or not amebots.etat.actif(amebots.e, inge.nom) then
		return nil end
	return amebots.collab.commander({ de = bot, pour = inge.nom, type = "travaux", pos = c.controleur.pos,
		lieu = "carrefour:" .. c.id, travaux = ("poser et régler les feux du carrefour %d (poser_feux, carrefour %d)"):format(
			c.id, c.id), raison = "" })
end

local TYPES = {}
for k in pairs(routes.TYPES) do TYPES[#TYPES + 1] = k end
table.sort(TYPES)

M.liste = { "tracer_route" }
M.defs = {
	tracer_route = {
		args = { nom = { type = "string", max = 30, requis = true }, de = { type = "lieu", requis = true },
			vers = { type = "lieu", requis = true }, type = { type = "enum", valeurs = TYPES, requis = true } },
		ligne = "tracer_route(nom, de, vers, type rue|avenue|chemin) — une route droite (96) ; croisée, un carrefour",
		executer = function(bot, args, fini)
			local a, ra = communs.lieu(bot, args.de)
			local b, rb = communs.lieu(bot, args.vers)
			if not a or not b then return refus(ra or rb) end
			a, b = vector.round(a), vector.round(b)
			local axe = math.abs(b.x - a.x) >= math.abs(b.z - a.z) and "x" or "z"
			if a[axe] > b[axe] then a, b = b, a end
			local n = math.min(routes.LONGUEUR_MAX, b[axe] - a[axe] + 1)
			if n < 8 then return refus("trop court : 8 blocs au moins") end
			local ty = routes.TYPES[args.type]
			local r = { axe = axe, c = axe == "x" and a.z or a.x, u0 = a[axe] - 1, demi = ty.demi, type = args.type, bot = bot,
				nom = amebots.normaliser(args.nom) ~= "" and args.nom or "route" }
			local bord = ty.demi + ty.trottoir
			local p1, p2 = routes.monde(r, -bord - 1, a.y - 26, 0), routes.monde(r, bord + 1, a.y + 26, n + 1)
			p1, p2 = amebots.zones.trier(p1, p2)
			core.load_area(p1, p2)
			local sol, non = profil(r, n, a.y)
			if not sol then return refus(non) end
			local d = M.carnet()
			local n_routes = 0
			for id, x in pairs(d.liste) do -- une route dont la zone a été fermée n'est plus la sienne
				if amebots.zones.zones()[tostring(x.zone)] then n_routes = n_routes + 1 else d.liste[id] = nil end
			end
			if n_routes >= ROUTES_MAX then return refus(("déjà %d routes : c'est assez"):format(n_routes)) end
			local croix, pourquoi = croisements(d, r, n)
			if not croix then return refus(pourquoi) end
			local fixes, bas, haut = {}, math.huge, -math.huge
			for _, c in ipairs(croix) do
				-- à plat jusqu'au passage piéton, et trois pas de plus pour la rampe
				local plat = c.demi + 2 * routes.LIBRE
				for s = math.max(1, c.s - plat), math.min(n, c.s + plat) do fixes[s] = c.y end
			end
			local L, relief = routes.niveaux(sol, fixes)
			if not L then return refus(relief) end
			for _, y in ipairs(L) do bas, haut = math.min(bas, y), math.max(haut, y) end
			r.niveaux = L
			local z1, z2 = { x = p1.x, y = bas - 8, z = p1.z }, { x = p2.x, y = haut + 10, z = p2.z }
			local fiche = amebots.fiches.par_nom[bot]
			local interdit = amebots.zones.refus_ouverture(fiche, "route", z1, z2)
			if interdit then return refus(interdit) end
			local plan = routes.compiler(L, args.type, croix)
			local neufs = {}
			for _, c in ipairs(croix) do
				if c.s >= 1 and c.s <= n and ty.trottoir > 0 and routes.TYPES[c.autre.type].trottoir > 0 then
					local eq = routes.carrefour(c.s, c.y, ty.demi, c.demi)
					for _, x in ipairs(eq.noeuds) do plan.noeuds[#plan.noeuds + 1] = x end
					-- les passages piétons de l'autre route
					for _, cote in ipairs({ -1, 1 }) do
						for x = -c.demi, c.demi do
							plan.noeuds[#plan.noeuds + 1] = { cote * (ty.demi + 3), c.y, c.s + x, "bande", 0 }
						end
					end
					local places = M.places_des_feux(r, eq)
					places.autre = c.autre.id
					neufs[#neufs + 1] = places
				end
			end
			local etapes, gene = etapes_de(r, plan, sol, lampadaires(bot, r, croix))
			if not etapes then return refus(gene) end
			r.zone = amebots.zones.ouvrir(fiche, "route", z1, z2, {}, bot).id
			r.id, d.suivant = d.suivant, d.suivant + 1
			d.liste[tostring(r.id)] = r
			for _, c in ipairs(neufs) do
				local id = 1
				while d.carrefours[tostring(id)] do id = id + 1 end
				c.id, c.routes = id, { r.id, c.autre }
				d.carrefours[tostring(id)] = c
				amebots.zones.repere("carrefour:" .. id, c.controleur.pos)
			end
			ecrire(d)
			core.log("action", ("[amebots] %s : route %d « %s », %d blocs, %d étapes, %d carrefour(s)"):format(bot, r.id, r.nom,
				n, #etapes, #neufs))
			local t = amebots.taches.lancer(bot, "tracer_route", etapes, function(ok, raison, t)
				local dit = {}
				if ok then
					for _, c in ipairs(neufs) do
						if commander_feux(bot, c) then dit[#dit + 1] = ("feux du carrefour %d commandés à Inge"):format(c.id) end
					end
				end
				fini(ok, ok and ("route n° %d « %s » finie : %d blocs de long%s%s"):format(r.id, r.nom, n, t.sautees > 0
					and (", %d étapes sautées"):format(t.sautees) or "", #dit > 0 and " ; " .. table.concat(dit, ", ") or "")
						or raison)
			end, function(b_, objet, q) return construction.fournir(b_, objet, q, true) end)
			t.quoi = ("ta route « %s », avec ses trottoirs et ses marquages"):format(r.nom)
			return { ok = true, resume = ("route n° %d : %d blocs, de y = %d à y = %d%s"):format(r.id, n, L[1], L[n],
				#neufs > 0 and (", %d carrefour(s)"):format(#neufs) or ""), duree = "tache" }
		end,
	},
}

-- Feux (Inge) --------------------------------------------------------------------------------------------------------
local FEU, CONTROLEUR = "streets:trafficlight_top_off", "ltc4000e:polemount"
-- Les quatre feux et le contrôleur d'un carrefour (plans/routes.lua, carrefour) dans le monde.
function M.places_des_feux(r, eq)
	local function monde(q)
		local p, p2 = routes.monde(r, q[1], q[2], q[3], q[4])
		return { pos = p, param2 = p2, canal = q[5] }
	end
	local f = {}
	for i, x in ipairs(eq.feux) do f[i] = monde(x) end
	return { feux = f, controleur = monde(eq.controleur) }
end

-- Étapes : monter les feux, les régler, puis le contrôleur en minuterie. c : { feux, controleur }.
function M.etapes_feux(c)
	local etapes = {}
	local function regler(pos, suite)
		etapes[#etapes + 1] = { op = "regler", pos = pos, faire = function(b, _, e)
			local moi = amebots.presence.entite.objet(b):get_pos()
			if vector.distance({ x = moi.x, y = moi.y + 1.5, z = moi.z }, e.pos) > 4 then return "approcher" end
			for _, champs in ipairs(suite) do
				local ok, raison = amebots.machines.saisir(b, e.pos, champs)
				if not ok then return "echec", raison end
			end
			return "suivante"
		end }
	end
	for _, f in ipairs(c.feux) do
		etapes[#etapes + 1] = { op = "placer", pos = f.pos, nom = FEU, param2 = f.param2 }
		regler(f.pos, { { channel = f.canal } })
	end
	etapes[#etapes + 1] = { op = "placer", pos = c.controleur.pos, nom = CONTROLEUR, param2 = c.controleur.param2 }
	-- le menu du contrôleur (fw.lua) : menu principal, mode, cycle à minuterie
	regler(c.controleur.pos, { { menu = "Menu" }, { mode = "Mode" }, { normalmode = "Timer", schedmode = "Phase Lock",
		schedstart = "0", schedend = "0", save = "Save" }, { exit = "Exit" } })
	return etapes
end

M.feux = { liste = { "poser_feux" } }
M.feux.defs = {
	poser_feux = {
		args = { carrefour = { type = "number", min = 1, max = 1000, requis = true } },
		ligne = "poser_feux(carrefour) — monter les quatre feux d'un carrefour d'Archi et régler leur contrôleur",
		executer = function(bot, args, fini)
			local c = M.carnet().carrefours[tostring(args.carrefour)]
			if not c then return refus(("pas de carrefour n° %d"):format(args.carrefour)) end
			if not amebots.zones.zone_de_travail(bot, c.controleur.pos) then
				return refus("ce carrefour n'est pas dans tes zones : accepte d'abord la commande d'Archi")
			end
			core.load_area(vector.subtract(c.controleur.pos, 20), vector.add(c.controleur.pos, 20))
			local manque = {}
			local inv = amebots.actions.inventaire
			if inv.porte(bot, FEU) < #c.feux then manque[#manque + 1] = ("%d × %s"):format(#c.feux - inv.porte(bot, FEU),
				construction.lisible(FEU)) end
			if inv.porte(bot, CONTROLEUR) < 1 then manque[#manque + 1] = "1 × " .. construction.lisible(CONTROLEUR) end
			if #manque > 0 then return refus("il te manque " .. table.concat(manque, " et ")
				.. " : fabrique-les (chercher_recette), ou commande-les") end
			amebots.taches.lancer(bot, "poser_feux", M.etapes_feux(c), function(ok, raison, t)
				if ok and t.sautees > 0 then ok, raison = false, t.derniere end
				if ok then
					for _, x in ipairs(amebots.collab.tableau().liste) do
						if x.pour == bot and x.type == "travaux" and amebots.collab.ouverte(x) and x.lieu == "carrefour:" .. c.id then
							amebots.collab.livree(x.id, 0, false)
						end
					end
				end
				fini(ok, ok and ("feux du carrefour %d posés et en marche"):format(c.id) or raison)
			end)
			return { ok = true, resume = "tu montes les feux", duree = "tache" }
		end,
	},
}
function M.disponible() return core.registered_nodes["streets:asphalt"] ~= nil end
function M.feux.disponible()
	return core.registered_nodes[FEU] ~= nil and core.registered_nodes[CONTROLEUR] ~= nil
end

return M
