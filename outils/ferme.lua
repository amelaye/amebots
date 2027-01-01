-- Outils de Sillon pour la terre (docs/OUTILS.md §9, docs/SPEC.md §7.6 et §10.6 ; jalon J7b) : cueillir,
-- amenager_champ, semer, recolter, soigner, inspecter_ferme. Le tracé vient de plans/ferme.lua (logique pure) ; chaque
-- bloc passe par corps/taches.lua, donc par garde.lua : vraie houe, vraies graines, vrai seau (farming redo, bucket).
-- L'élevage est dans outils/elevage.lua ; ses enclos et ces champs sont dans le même carnet (mod storage « ferme:… »).
local mp = amebots.modpath
local ferme = dofile(mp .. "/plans/ferme.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = { ferme = ferme }
local S = core.get_translator("amebots")
local CUEILLETTE_MAX = 48  -- plantes par appel
local EAU = { "default:water_source" }

local aides = amebots.aides
local texte, nom_de, refus = aides.texte, aides.nom_de, aides.refus
local function def_de(nom) return core.registered_nodes[nom] end
local function groupe(nom, g) return core.get_item_group(nom, g) end
M.texte, M.nom_de, M.refus = texte, nom_de, refus

M.pieds = aides.pieds

-- Nœud en (x, y, z), ou nil si la carte n'est pas là.
local function lire(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	return n and n.name ~= "ignore" and n.name or nil
end
M.lire = lire

-- Hauteurs du sol d'un rectangle (et d'une case autour), lues une seule fois : sol(x, z) -> y ou nil.
function M.sols(r, y)
	core.load_area({ x = r.x0 - 2, y = y - 14, z = r.z0 - 2 }, { x = r.x1 + 2, y = y + 18, z = r.z1 + 2 })
	local lus = {}
	return function(x, z)
		local k = x .. "," .. z
		if lus[k] == nil then lus[k] = terrain.surface(lire, def_de, x, z, y + 8, y - 8) or false end
		return lus[k] or nil
	end
end

-- Carnet de la ferme ------------------------------------------------------------------------------------------
local function cle(bot) return "ferme:" .. bot end

function M.carnet(bot)
	local c = amebots.aides.lire(cle(bot)) or {}
	c.suivant, c.champs, c.enclos = c.suivant or 1, c.champs or {}, c.enclos or {}
	return c
end

function M.noter(bot, quoi, fiche)
	local c = M.carnet(bot)
	fiche.id, fiche.t = c.suivant, os.time()
	c.suivant = c.suivant + 1
	c[quoi][tostring(fiche.id)] = fiche
	amebots.aides.ecrire(cle(bot), c)
	return fiche.id
end

-- Fiches triées par numéro.
function M.fiches(bot, quoi)
	local t = {}
	for _, f in pairs(M.carnet(bot)[quoi]) do t[#t + 1] = f end
	table.sort(t, function(a, b) return a.id < b.id end)
	return t
end

function M.fiche(bot, quoi, id) return M.carnet(bot)[quoi][tostring(math.floor(id))] end

-- Sa ferme (l'emplacement noté, ou sa parcelle) qui contient tout le rectangle, hauteurs y1 à y2 ; ou nil.
function M.zone_ferme(bot, r, y1, y2)
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "ferme" and (z.bot == bot or (z.invites or {})[bot])
				and amebots.zones.dedans({ x = r.x0, y = y1, z = r.z0 }, z.p1, z.p2)
				and amebots.zones.dedans({ x = r.x1, y = y2, z = r.z1 }, z.p1, z.p2) then
			return z
		end
	end
end

function M.agrandir(r, n) return { x0 = r.x0 - n, z0 = r.z0 - n, x1 = r.x1 + n, z1 = r.z1 + n } end
local function touche(a, b) return a.x0 <= b.x1 and b.x0 <= a.x1 and a.z0 <= b.z1 and b.z0 <= a.z1 end

-- Le rectangle empiète-t-il sur un champ ou un enclos déjà fait ? Sa description, ou nil.
function M.occupe(bot, r)
	for _, f in ipairs(M.fiches(bot, "champs")) do if touche(r, f.r) then return "ton champ n° " .. f.id end end
	for _, f in ipairs(M.fiches(bot, "enclos")) do if touche(r, f.r) then return "ton enclos n° " .. f.id end end
end

-- Sac ---------------------------------------------------------------------------------------------------------
function M.sac(bot) return amebots.actions.inventaire.photo(bot) end

-- Ce que le sac a gagné depuis `avant`, en clair (le plus nombreux d'abord), ou nil.
function M.gagne(bot, avant)
	local l = {}
	for nom, n in pairs(M.sac(bot)) do
		local d = n - (avant[nom] or 0)
		if d > 0 then l[#l + 1] = { nom = nom, n = d } end
	end
	table.sort(l, function(a, b)
		if a.n ~= b.n then return a.n > b.n end
		return a.nom < b.nom
	end)
	for i, x in ipairs(l) do l[i] = ("%d × %s"):format(x.n, nom_de(x.nom)) end
	return #l > 0 and table.concat(l, ", ", 1, math.min(8, #l)) or nil
end

-- L'objet du sac le plus fourni dont le nom est accepté par f(nom), et son nombre.
function M.choisir(bot, f)
	local mieux, sac = nil, M.sac(bot)
	for nom, n in pairs(sac) do
		if f(nom) and (not mieux or n > sac[mieux] or (n == sac[mieux] and nom < mieux)) then mieux = nom end
	end
	return mieux, mieux and sac[mieux] or 0
end

function M.est_cloture(nom)
	return groupe(nom, "fence") > 0 and nom:find("fence", 1, true) ~= nil and not nom:find("rail", 1, true)
		and not nom:find("gate", 1, true)
end
-- La clôture que veut la charte d'Archi ici (charte.lua), et sa mention pour un message ; ou nil, "".
function M.cloture_voulue(lieu)
	local nom = amebots.charte and amebots.charte.voulu(lieu, "cloture")
	if not nom or not M.est_cloture(nom) then return nil, "" end
	return nom, (" ; dans ce quartier, Archi veut : %s"):format(nom_de(nom))
end
-- Celle de la charte s'il y en a assez dans le sac, sinon la plus fournie.
function M.choisir_cloture(bot, lieu, besoin)
	local voulue = M.cloture_voulue(lieu)
	local n = voulue and M.sac(bot)[voulue] or 0
	if voulue and n >= besoin then return voulue, n end
	return M.choisir(bot, M.est_cloture)
end
function M.est_portillon(nom) return nom:find("^doors:gate_.*_closed$") ~= nil end

-- Compte rendu de fin d'une tâche de ferme : la phrase, plus la dernière étape sautée.
function M.fin(fini, phrase)
	return function(ok, raison, t)
		local s = phrase(ok, t) or ""
		if t and t.sautees > 0 then
			s = s .. ("%s%d étape(s) sautée(s), dernière : %s"):format(s ~= "" and " ; " or "", t.sautees,
				texte(tostring(t.derniere)))
		end
		if not ok then s = texte(tostring(raison)) .. (s ~= "" and (" ; " .. s) or "") end
		fini(ok, s)
	end
end

-- Eau ---------------------------------------------------------------------------------------------------------
local SEAU_VIDE, SEAU_PLEIN = "bucket:bucket_empty", "bucket:bucket_water"

-- La source d'eau à l'air libre la plus proche de `vers`, dans un carré autour de centre, et d'où la prendre ; hors des
-- rigoles, jamais près de chez quelqu'un.
local EAU_LOIN = 48
local function source_proche(bot, centre, rayon, vers)
	local mieux, d, champs = nil, nil, M.fiches(bot, "champs")
	local a = { x = centre.x - rayon, y = centre.y - 16, z = centre.z - rayon }
	local b = { x = centre.x + rayon, y = centre.y + 16, z = centre.z + rayon }
	core.load_area(a, b)
	for _, p in ipairs(core.find_nodes_in_area_under_air(a, b, EAU)) do
		local dq = vector.distance(vers, p)
		if not d or dq < d then
			local pris = not amebots.zones.permis(bot, p)
			for _, c in ipairs(champs) do pris = pris or touche({ x0 = p.x, x1 = p.x, z0 = p.z, z1 = p.z }, c.r) end
			if not pris then mieux, d = p, dq end
		end
	end
	if not mieux then return nil end
	for ecart = 1, 2 do
		for dx = -ecart, ecart do
			for dz = -ecart, ecart do
				for dy = 1, 0, -1 do
					local q = { x = mieux.x + dx, y = mieux.y + dy, z = mieux.z + dz }
					local dessous = def_de(lire(q.x, q.y - 1, q.z) or "")
					if amebots.deplacement.libre(q) and not terrain.liquide(def_de(lire(q.x, q.y, q.z) or ""))
							and dessous and dessous.walkable then
						return mieux, q
					end
				end
			end
		end
	end
end

-- Pas d'eau tout près : la mare qu'il connaît (repère « mare »), sinon les huit carrés de carte d'à côté, l'un après
-- l'autre, la carte d'abord. suite(source, d'où la prendre), ou suite(nil).
local function chercher_une_mare(bot, c, toujours, suite)
	local connue, carres = amebots.zones.reperes().mare, {}
	if connue and vector.distance(connue, c) <= 4 * EAU_LOIN then carres[1] = { m = connue, r = 6, d = 0 } end
	for i = -1, 1 do for j = -1, 1 do
		local m = { x = c.x + 2 * EAU_LOIN * i, y = c.y, z = c.z + 2 * EAU_LOIN * j }
		if (i ~= 0 or j ~= 0) and amebots.presence.dans_territoire(m) then
			carres[#carres + 1] = { m = m, r = EAU_LOIN, d = math.abs(i) + math.abs(j) }
		end
	end end
	table.sort(carres, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.m.x ~= b.m.x then return a.m.x < b.m.x end
		return a.m.z < b.m.z
	end)
	local function essayer(k)
		local e = carres[k]
		if not e or not toujours() then return suite(nil) end
		core.emerge_area(vector.offset(e.m, -e.r, -16, -e.r), vector.offset(e.m, e.r, 16, e.r), function(_, _, reste)
			if reste > 0 then return end
			core.after(0, function()
				local source, bord = source_proche(bot, e.m, e.r, c)
				if not source then return essayer(k + 1) end
				amebots.zones.repere("mare", bord)
				suite(source, bord)
			end)
		end)
	end
	essayer(1)
end

-- Étape « puiser » : remplir un seau vide, sauf s'il en a déjà un plein.
local function puiser(bot, _, e)
	local inv = amebots.actions.inventaire
	if inv.case_de(bot, SEAU_PLEIN) then return "suivante" end
	if not inv.case_de(bot, SEAU_VIDE) then return "arret", S("il te faut un seau") end
	local o = amebots.presence.entite.objet(bot)
	if not o or vector.distance(o:get_pos(), e.pos) > 3.5 then return "approcher" end
	local ok, raison = amebots.actions.puiser(bot, e.pos, inv.case_de(bot, SEAU_VIDE))
	return ok and "suivante" or "arret", raison
end

-- Champs ------------------------------------------------------------------------------------------------------
local cultures
local function toutes_les_cultures()
	cultures = cultures or ferme.cultures(rawget(_G, "farming") and farming.registered_plants,
		function(n) return core.registered_nodes[n] ~= nil end)
	return cultures
end
M.cultures = toutes_les_cultures

function M.disponible()
	local f = rawget(_G, "farming")
	return f ~= nil and f.mod == "redo" and f.registered_plants ~= nil
end

-- Cases d'un champ du carnet (le tracé est recalculé : il est déterministe).
local function cases(f) return ferme.champ(f.r, f.y, { epouvantail = f.epouvantail }).cases end

local function trouver_champ(bot, id)
	local f = id and M.fiche(bot, "champs", id)
	if f then
		core.load_area({ x = f.r.x0, y = f.y - 1, z = f.r.z0 }, { x = f.r.x1, y = f.y + 2, z = f.r.z1 })
		return f
	end
	local l = {}
	for _, c in ipairs(M.fiches(bot, "champs")) do l[#l + 1] = "n° " .. c.id end
	return nil, #l > 0 and ("pas de champ de ce numéro ; tes champs : " .. table.concat(l, ", "))
		or "tu n'as pas encore de champ : amenager_champ"
end

-- Hauteur la plus fréquente du rectangle, écart, et un arbre au-dessus s'il y en a un.
local function relief(r, sol)
	local compte, min, max, manque = {}, nil, nil, false
	for x = r.x0, r.x1 do
		for z = r.z0, r.z1 do
			local s = sol(x, z)
			if s then
				compte[s], min, max = (compte[s] or 0) + 1, math.min(min or s, s), math.max(max or s, s)
			else
				manque = true
			end
		end
	end
	local y
	for s, n in pairs(compte) do if not y or n > compte[y] or (n == compte[y] and s < y) then y = s end end
	return y, min, max, manque
end

-- Un arbre : un tronc, ou des feuilles plus hautes qu'un buisson. Un buisson, lui, s'enlève en aplanissant
-- (administratrice, 2027-01-01) : il faisait refuser le pré.
local BUISSON = 2
local function arbre_au_dessus(r, y)
	for x = r.x0, r.x1 do
		for z = r.z0, r.z1 do
			for h = y - 1, y + terrain.HAUT do
				local n = lire(x, h, z)
				if n and (groupe(n, "tree") > 0 or groupe(n, "leaves") > 0 and h > y + BUISSON) then return true end
			end
		end
	end
	return false
end

-- Peut-on faire un champ dans r ? Renvoie y, étapes de terrassement ; ou nil, raison.
local function preparer(r, sol)
	local y, min, max, manque = relief(r, sol)
	if not y or manque then return nil, "carte pas chargée, ou pas de sol, sur une partie du champ" end
	if max - y > ferme.PENTE_CHAMP or y - min > ferme.PENTE_CHAMP then
		return nil, ("terrain trop en pente (%d blocs d'écart) : terrasser l'aplanit, ou choisis plus petit"):format(max - min)
	end
	if arbre_au_dessus(r, y) then return nil, "un arbre pousse là : terrasser l'enlève et aplanit" end
	local etapes, quoi, ou = terrain.terrasser(lire, def_de, r, y, "default:dirt")
	if not etapes then
		return nil, quoi == "liquide" and "il y a de l'eau à cet endroit" or ("pas du terrain naturel (%s)"):format(
			ou and ou.nom and nom_de(ou.nom) or "?")
	end
	for x = r.x0, r.x1 do
		for z = r.z0, r.z1 do
			local d = def_de(lire(x, y, z) or "") -- la terre enneigée est de la terre, mais la houe n'y peut rien
			if sol(x, z) >= y and (not d or not d.soil or (d.groups or {}).soil ~= 1) then
				return nil, ("ça ne se laboure pas ici (%s)"):format(nom_de(lire(x, y, z) or "?"))
			end
		end
	end
	return y, etapes, quoi.remblais - quoi.creuses
end

-- L'eau tiendra-t-elle dans les rigoles ? (bords et fond pleins)
local function etanche(r, y)
	local function plein(x, h, z)
		local d = def_de(lire(x, h, z) or "")
		return d ~= nil and d.walkable == true
	end
	for _, i in ipairs(ferme.rigoles(r.z1 - r.z0 + 1)) do
		local z = r.z0 + i
		if not plein(r.x0 - 1, y, z) or not plein(r.x1 + 1, y, z) then return false end
		for x = r.x0, r.x1 do if not plein(x, y - 1, z) then return false end end
	end
	return true
end

-- Semis d'une case : l'herbe folle s'enlève, une terre redevenue sèche se relaboure, la graine se pose.
local function semis(x, y, z, c, houe, etapes)
	local dessus, dessous = lire(x, y + 1, z), lire(x, y, z)
	if not dessus or not dessous then return false end
	local pos = { x = x, y = y + 1, z = z }
	local soil = groupe(dessous, "soil")
	if soil < 1 or (soil < 2 and not houe) then return false end
	if dessus ~= "air" then
		if ferme.culture(toutes_les_cultures(), dessus) or not terrain.plante(def_de(dessus)) then return false end
		etapes[#etapes + 1] = { op = "creuser", pos = pos }
	end
	if soil < 2 then etapes[#etapes + 1] = { op = "labourer", pos = { x = x, y = y, z = z } } end
	etapes[#etapes + 1] = { op = "placer", pos = pos, nom = c.seed, attendu = c.jeune, sur = true }
	return true
end

-- Cueillette : ce que donne une plante ------------------------------------------------------------------------
local function donne_des_graines(d)
	local drop = d and d.drop
	for _, x in ipairs(type(drop) == "table" and drop.items or {}) do
		for _, objet in ipairs(x.items or {}) do
			if type(objet) == "string" and groupe(objet:match("^%S+"), "seed") == 1 then return true end
		end
	end
	return false
end

local QUOI = {
	graines = function(nom, d)
		return groupe(nom, "growing") == 0 and groupe(nom, "plant") == 0 and donne_des_graines(d)
	end,
	legumes = function(nom)
		local c = ferme.culture(toutes_les_cultures(), nom)
		return (c ~= nil and nom ~= c.jeune) or groupe(nom, "mushroom") > 0
	end,
	fleurs = function(nom) return groupe(nom, "flower") > 0 end,
}
function QUOI.tout(nom, d) return QUOI.graines(nom, d) or QUOI.legumes(nom) or QUOI.fleurs(nom) end

-- Ce qui se cueille à `r` blocs autour de c, le plus proche d'abord : { pos, nom, d }. Une plante sur une terre
-- labourée est la culture de quelqu'un : jamais comptée.
local function sauvages(c, r, quoi)
	local p1, p2 = { x = c.x - r, y = c.y - 8, z = c.z - r }, { x = c.x + r, y = c.y + 8, z = c.z + r }
	core.load_area(p1, p2)
	local t = {}
	for _, p in ipairs(core.find_nodes_in_area(p1, p2, { "group:flora", "group:grass", "group:dry_grass",
		"group:junglegrass", "group:plant", "group:flower", "group:mushroom" })) do
		local nom = lire(p.x, p.y, p.z)
		if terrain.plante(def_de(nom)) and groupe(lire(p.x, p.y - 1, p.z) or "", "soil") < 2
				and QUOI[quoi](nom, def_de(nom)) then
			t[#t + 1] = { pos = p, nom = nom, d = vector.distance(c, p) }
		end
	end
	table.sort(t, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		return a.pos.z < b.pos.z
	end)
	return t
end

M.sauvages = sauvages -- outils/explorer.lua

-- « Carotte ×6 (en (12,9,40)), Herbe ×31 (en (3,9,22)) » : ce qui pousse plus loin, un fait pour choisir où aller.
local LOIN, ESPECES_DITES = 32, 5
local function plus_loin(c, quoi, dites)
	local vus, l = {}, {}
	for _, p in ipairs(sauvages(c, LOIN, quoi)) do
		local nom = nom_de(p.nom)
		if not vus[nom] then
			vus[nom] = { nom = nom, n = 0, pos = p.pos }
			l[#l + 1] = vus[nom]
		end
		vus[nom].n = vus[nom].n + 1
	end
	for i, v in ipairs(l) do l[i] = ("%s ×%d (en %s)"):format(v.nom, v.n, core.pos_to_string(v.pos)) end
	return #l > 0 and table.concat(l, ", ", 1, math.min(#l, dites or ESPECES_DITES)) or nil
end

-- Rien vu autour de c ; un terrain que le serveur n'a pas encore créé ne se voit pas : le dire.
local function rien_en_vue(c)
	for _, d in ipairs({ { -LOIN, -LOIN }, { -LOIN, LOIN }, { LOIN, -LOIN }, { LOIN, LOIN } }) do
		if not lire(c.x + d[1], c.y, c.z + d[2]) then return " (plus loin, personne n'est encore allé voir)" end
	end
	return ""
end

-- Ce qui pousse autour de lui, pour son état. Relu s'il a bougé, ou au bout d'une minute.
local VU_DUREE, VU_ECART, vus = 60, 4, {}
function M.autour(bot, p)
	local v, t = vus[bot], os.time()
	if not v or t - v.t >= VU_DUREE or vector.distance(v.p, p) > VU_ECART then
		local l = plus_loin(p, "tout", 3)
		v = { t = t, p = vector.new(p), dit = l and ("À cueillir à %d blocs autour de toi : %s."):format(LOIN, l)
			or ("Rien à cueillir à %d blocs autour de toi%s."):format(LOIN, rien_en_vue(p)) }
		vus[bot] = v
	end
	return v.dit
end

-- « Graine de blé ×4 », « Carotte ×2 »… : ce qui se sème ; combien(graine) : ce qu'il y en a.
local function semences(combien)
	local l = {}
	for _, k in ipairs(toutes_les_cultures()) do
		local n = combien(k.seed)
		if n > 0 then l[#l + 1] = ("%s ×%d"):format(nom_de(k.seed), n) end
	end
	return l
end

-- Ce qu'il porte et peut semer, ou nil.
local function semables(bot)
	local sac = M.sac(bot)
	local l = semences(function(graine) return sac[graine] or 0 end)
	return #l > 0 and "tu peux semer : " .. table.concat(l, ", ") or nil
end

-- Ce que ce bot a ramassé et que `autre` pourrait semer, ou nil : ni fournitures, ni promis, ni cadeau refusé.
function M.a_lui_laisser(bot, autre)
	local l = semences(function(graine)
		return amebots.collab.cadeau_refuse(bot, autre, graine) and 0 or amebots.carnet.a_donner(bot, graine)
	end)
	return #l > 0 and table.concat(l, ", ", 1, math.min(#l, ESPECES_DITES)) or nil
end

-- Le sol d'une colonne s'il se laboure et que rien ne pousse au-dessus, ou faux. Chaque colonne n'est lue qu'une fois,
-- et les arbres d'un seul coup : la recherche arrêtait le serveur 0,2 s (moteur, 2026-12-29). Un buisson ne compte pas.
local function colonnes(sol, r, y)
	local lues, arbre = {}, {}
	for g, plus in pairs({ ["group:tree"] = BUISSON, ["group:leaves"] = 0 }) do -- un tronc compte même bas
		for _, p in ipairs(core.find_nodes_in_area({ x = r.x0, y = y - 8, z = r.z0 }, { x = r.x1,
			y = y + 8 + terrain.HAUT, z = r.z1 }, { g })) do
			local k = p.x * 65536 + p.z
			arbre[k] = math.max(arbre[k] or p.y + plus, p.y + plus)
		end
	end
	return function(x, z)
		local k = x * 65536 + z
		if lues[k] == nil then
			local s = sol(x, z)
			local d = s and (arbre[k] or s) <= s + BUISSON and def_de(lire(x, s, z) or "")
			lues[k] = d and d.soil and (d.groups or {}).soil == 1 and s or false
		end
		return lues[k]
	end
end

-- Un champ de cette taille tiendrait-il là ? { r, tour, y, etapes }, ou nil et la raison. sol : hauteurs déjà lues.
local function essai(bot, c, larg, prof, sol)
	local r = terrain.rectangle(c.x, c.z, larg, prof)
	local tour = M.agrandir(r, 1)
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "base" and touche(tour, { x0 = z.p1.x, x1 = z.p2.x, z0 = z.p1.z, z1 = z.p2.z }) then
			return nil, "c'est la base : un champ y gênerait tout le monde"
		end
	end
	local y, etapes, manque = preparer(r, sol or M.sols(tour, c.y))
	if not y then return nil, etapes end
	local deja = M.occupe(bot, tour)
	if deja then return nil, "ça empiète sur " .. deja end
	if not etanche(r, y) then return nil, "l'eau s'échapperait par le bord" end
	local terre = M.sac(bot)["default:dirt"] or 0
	if manque > terre then
		return nil, ("il te manque %d × %s pour aplanir"):format(manque - terre, nom_de("default:dirt"))
	end
	local chez_lui = M.zone_ferme(bot, tour, y - 1, y + 2)
	if chez_lui then
		for _, s in ipairs(ferme.champ(r, y, {}).sources) do
			if amebots.garde.source_eau_au_bord("water_source", s, chez_lui) then
				return nil, "l'eau serait trop près du bord de ta ferme"
			end
		end
	else
		local la, non = amebots.zones.essayer(bot, "ferme", M.agrandir(tour, 1), y - 3, y + 12)
		if not la and non then return nil, texte(non) end
	end
	return { r = r, tour = tour, y = y, etapes = etapes }
end

-- Pas là : le pré le plus proche où ça tient, sinon un champ plus petit. C'est de la routine, le modèle n'y pense pas
-- (ses vraies décisions, 2026-12-31 : quarante-six demandes de zone, pas un champ). La carte d'abord, à part ;
-- puis quelques millisecondes de recherche par pas du serveur. En ville : sur sa parcelle seulement.
-- suite(place, c, larg, prof), ou suite(nil).
-- Blocs autour ; tout près, chaque case est essayée, plus loin une sur deux ; microsecondes par pas du serveur.
local PLACE, PRES, BUDGET = 40, 12, 8000
local function chercher_un_pre(bot, c, larg, prof, toujours, suite)
	local pre = terrain.rectangle(c.x, c.z, 2 * PLACE + larg + 4, 2 * PLACE + prof + 4)
	local parcelle = amebots.zones.zone_de_travail(bot, c)
	parcelle = parcelle and parcelle.parcelle and parcelle
	local tailles, l, p = {}, larg, prof
	while true do
		tailles[#tailles + 1] = { l, p }
		if l <= 3 and p <= 3 then break end
		l, p = math.max(3, l - 1), math.max(3, p - 1)
	end
	local places = {}
	for dx = -PLACE, PLACE do for dz = -PLACE, PLACE do
		local q, loin = { x = c.x + dx, y = c.y, z = c.z + dz }, math.max(math.abs(dx), math.abs(dz)) > PRES
		if not (loin and (dx % 2 == 1 or dz % 2 == 1))
				and (not parcelle or amebots.zones.dedans(q, parcelle.p1, parcelle.p2)) then
			places[#places + 1] = { q = q, d = dx * dx + dz * dz }
		end
	end end
	table.sort(places, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.q.x ~= b.q.x then return a.q.x < b.q.x end
		return a.q.z < b.q.z
	end)
	local sol, bon
	-- d'abord le moins cher : le sol se laboure-t-il partout, sans arbre, à peu près plat ?
	local function plat(q, lg, pr)
		local r, bas, haut = terrain.rectangle(q.x, q.z, lg, pr), nil, nil
		for _, k in ipairs({ { r.x0, r.z0 }, { r.x1, r.z1 }, { r.x0, r.z1 }, { r.x1, r.z0 } }) do
			if not bon(k[1], k[2]) then return nil end
		end
		for x = r.x0, r.x1 do for z = r.z0, r.z1 do
			local s = bon(x, z)
			if not s then return nil end
			bas, haut = math.min(bas or s, s), math.max(haut or s, s)
			if haut - bas > ferme.PENTE_CHAMP then return nil end
		end end
		return bas
	end
	local t, i = 1, 0
	local function chercher()
		if not toujours() then return suite(nil) end
		if not sol then
			sol = M.sols(pre, c.y)
			bon = colonnes(sol, pre, c.y)
		end
		local fin = core.get_us_time() + BUDGET
		while core.get_us_time() < fin do
			i = i + 1
			if not places[i] then t, i = t + 1, 1 end
			local taille = tailles[t]
			if not taille or not places[i] then return suite(nil) end
			local q = places[i].q
			if plat(q, taille[1], taille[2]) then
				local ici = essai(bot, q, taille[1], taille[2], sol)
				if ici then return suite(ici, { x = q.x, y = ici.y + 1, z = q.z }, taille[1], taille[2]) end
			end
		end
		core.after(0, chercher)
	end
	core.emerge_area({ x = pre.x0 - 2, y = c.y - 14, z = pre.z0 - 2 }, { x = pre.x1 + 2, y = c.y + 18, z = pre.z1 + 2 },
		function(_, _, reste) if reste == 0 then core.after(0, chercher) end end)
end

-- Le champ lui-même : aplanir, labourer, amener l'eau, clôturer si le sac a de quoi. source, bord : l'eau, s'il a fallu
-- la chercher. Renvoie le résultat de l'outil.
local amenager
function amenager(bot, c, ici, fini, source, bord)
	local r, tour, y, etapes = ici.r, ici.tour, ici.y, ici.etapes
	local sol, sac = M.sols(tour, c.y), M.sac(bot)
	local epouvantail = (sac["farming:scarecrow_bottom"] or 0) > 0
	local plan = ferme.champ(r, y, { epouvantail = epouvantail })
	-- l'eau : un seau plein par rigole, sinon un seau vide rempli à la source la plus proche
	local pleins = sac[SEAU_PLEIN] or 0
	if pleins < #plan.sources and not source then
		if (sac[SEAU_VIDE] or 0) + pleins == 0 then return refus("il te faut un seau (pour l'eau des rigoles)") end
		source, bord = source_proche(bot, c, EAU_LOIN, c)
		if not source then
			local lance = amebots.esprit.generation(bot)
			local function toujours() return amebots.etat.actif(amebots.e, bot) and amebots.esprit.generation(bot) == lance end
			chercher_une_mare(bot, c, toujours, function(s, b)
				if not toujours() then return fini(false, texte(S("interrompu"))) end
				if not s then
					return fini(false, ("pas d'eau à puiser à %d blocs autour : il te faut %d seau(x) d'eau"):format(
						3 * EAU_LOIN, #plan.sources))
				end
				local r2 = amenager(bot, c, ici, fini, s, b)
				if not r2.ok then fini(false, r2.resume) end
			end)
			return { ok = true, duree = "tache",
				resume = "la place est bonne, mais il n'y a pas d'eau tout près : tu cherches une mare" }
		end
	end
	if not M.zone_ferme(bot, tour, y - 1, y + 2) then -- sa place est notée : personne n'y vient bâtir
		local la, non = amebots.zones.reserver(bot, "ferme", M.agrandir(tour, 1), y - 3, y + 12,
			{ x = c.x, y = y + 1, z = c.z })
		if not la then return refus(texte(non)) end
	end
	for _, e in ipairs(plan.etapes) do
		if e.nom == SEAU_PLEIN and source then
			etapes[#etapes + 1] = { op = "puiser", pos = source, depuis = bord, faire = puiser }
		end
		etapes[#etapes + 1] = e
	end
	-- la clôture, si le sac a de quoi la faire toute (contre les bêtes ; un champ sans clôture pousse aussi)
	local note = ""
	local porte = M.choisir(bot, M.est_portillon)
	local function aplani(x, z) -- le sol une fois aplani
		if x >= r.x0 and x <= r.x1 and z >= r.z0 and z <= r.z1 then return y end
		return sol(x, z)
	end
	local bois, nb = M.choisir_cloture(bot, c, (ferme.cloture(tour, aplani) or { clotures = 0 }).clotures)
	local cl, pente = ferme.cloture(tour, aplani, bois, porte)
	if cl and bois and porte and nb >= cl.clotures then
		for _, e in ipairs(cl.etapes) do etapes[#etapes + 1] = e end
	else
		note = cl and (" ; sans clôture : il faudrait %d clôtures et un portillon"):format(cl.clotures)
			.. select(2, M.cloture_voulue(c))
			or (" ; sans clôture : " .. tostring(pente))
	end
	amebots.taches.lancer(bot, "champ", etapes, M.fin(fini, function(ok, t)
		local labourees = 0
		for _, k in ipairs(plan.cases) do
			if groupe(lire(k.x, y, k.z) or "", "soil") >= 2 then labourees = labourees + 1 end
		end
		if labourees == 0 then return t and "rien de labouré" end
		local id = M.noter(bot, "champs", { r = r, y = y, epouvantail = epouvantail or nil })
		amebots.zones.repere("champ:" .. id, { x = c.x, y = y + 1, z = c.z })
		return ("champ n° %d%s : %d case(s) labourée(s) sur %d, %d rigole(s)%s ; sème vite"):format(id,
			ok and "" or " (inachevé)", labourees, #plan.cases, #plan.sources, note)
	end))
	return { ok = true, duree = "tache", resume = ("champ de %d × %d : %d cases à labourer, %d rigole(s)"):format(
		r.x1 - r.x0 + 1, r.z1 - r.z0 + 1, #plan.cases, #plan.sources) }
end

local BOTS = {}
for _, f in ipairs(amebots.fiches.liste) do BOTS[#BOTS + 1] = f.surnom end

M.liste = { "cueillir", "amenager_champ", "semer", "recolter", "soigner", "inspecter_ferme" }

M.defs = {
	cueillir = {
		args = { lieu = { type = "lieu", requis = true }, rayon = { type = "number", min = 4, max = 16 },
			quoi = { type = "enum", valeurs = { "tout", "graines", "legumes", "fleurs" }, requis = true } },
		ligne = "cueillir(lieu, rayon 4–16, quoi tout|graines|legumes|fleurs) — ramasser ce qui pousse",
		executer = function(bot, args, fini)
			local c, raison = communs.lieu(bot, args.lieu)
			if not c then return refus(raison) end
			c = vector.round(c)
			local plantes, presque = {}, nil
			for _, r in ipairs({ args.rayon or 8, LOIN }) do -- rien tout près : il va là où ça pousse
				for _, p in ipairs(#plantes == 0 and sauvages(c, r, args.quoi) or {}) do
					if #plantes >= CUEILLETTE_MAX then break end
					if amebots.zones.permis(bot, p.pos) and not amebots.zones.chez_un_autre(bot, p.pos) then
						plantes[#plantes + 1] = { op = "creuser", pos = p.pos }
					else
						presque = true
					end
				end
			end
			if #plantes == 0 then
				return refus(presque and "ce qui pousse par ici est à quelqu'un, ou en ville : va voir plus loin"
					or ("rien de tel à %d blocs autour%s : va voir plus loin"):format(LOIN, rien_en_vue(c)))
			end
			local avant = M.sac(bot)
			amebots.taches.lancer(bot, "cueillir", plantes, M.fin(fini, function()
				local semer = semables(bot)
				return "cueilli : " .. (M.gagne(bot, avant) or "rien") .. (semer and " ; " .. semer or "")
			end))
			return { ok = true, duree = "tache", resume = ("%d plante(s) à cueillir, la première en %s"):format(#plantes,
				core.pos_to_string(plantes[1].pos)) }
		end,
	},
	amenager_champ = {
		args = { lieu = { type = "lieu", requis = true },
			largeur = { type = "number", min = 3, max = ferme.COTE_MAX, requis = true },
			profondeur = { type = "number", min = 3, max = ferme.COTE_MAX, requis = true } },
		ligne = "amenager_champ(lieu, largeur, profondeur 3–16) — labourer, amener l'eau, clôturer",
		executer = function(bot, args, fini)
			local c, raison = communs.lieu(bot, args.lieu)
			if not c then return refus(raison) end
			if not amebots.actions.houe(bot) then return refus("il te faut une binette") end
			c = vector.round(c)
			local larg, prof = math.floor(args.largeur), math.floor(args.profondeur)
			local ici, motif = essai(bot, c, larg, prof)
			if ici then return amenager(bot, c, ici, fini) end
			local lance = amebots.esprit.generation(bot)
			local function toujours() return amebots.etat.actif(amebots.e, bot) and amebots.esprit.generation(bot) == lance end
			chercher_un_pre(bot, c, larg, prof, toujours, function(place, ou, l, p)
				if not toujours() then return fini(false, texte(S("interrompu"))) end
				if not place then
					return fini(false, ("%s ; et aucun pré à %d blocs autour : dégage la place (terrasser), puis redemande, ou va "
						.. "voir plus loin"):format(motif, PLACE))
				end
				core.log("action", ("[amebots] %s : champ de %d × %d en %s (%s)"):format(bot, l, p, core.pos_to_string(ou),
					motif))
				local r = amenager(bot, ou, place, function(ok, dit)
					fini(ok, ("%s ; il est en %s, %d × %d (%s)"):format(dit, core.pos_to_string(ou), l, p, motif))
				end)
				if not r.ok then fini(false, r.resume) end
			end)
			return { ok = true, duree = "tache", resume = motif .. " ; tu cherches le pré le plus proche" }
		end,
	},
	semer = {
		args = { champ = { type = "number", min = 1, max = 1000000, requis = true },
			culture = { type = "string", max = 80, requis = true } },
		ligne = "semer(champ, culture) — semer ou planter ce que tu portes",
		executer = function(bot, args, fini)
			local f, err = trouver_champ(bot, args.champ)
			if not f then return refus(err) end
			local sac = M.sac(bot)
			local id = amebots.savoir().resoudre(args.culture)
			local c = id and ferme.culture(toutes_les_cultures(), id)
			if not c or not sac[c.seed] then
				return refus((c and ("tu n'as pas de %s"):format(nom_de(c.seed)) or ("« %s » ne se sème pas"):format(
					args.culture)) .. " ; " .. (semables(bot) or "tu n'as aucune graine : cueillir"))
			end
			local etapes, n, houe = {}, 0, amebots.actions.houe(bot) ~= nil
			for _, k in ipairs(cases(f)) do
				if n < sac[c.seed] and semis(k.x, f.y, k.z, c, houe, etapes) then n = n + 1 end
			end
			if n == 0 then return refus("aucune case libre et labourée dans ce champ") end
			amebots.taches.lancer(bot, "semer", etapes, M.fin(fini, function()
				local semees = 0
				for _, k in ipairs(cases(f)) do
					if ferme.culture({ c }, lire(k.x, f.y + 1, k.z) or "") then semees = semees + 1 end
				end
				return ("champ n° %d : %d case(s) de %s"):format(f.id, semees, nom_de(c.crop))
			end))
			return { ok = true, resume = ("%d case(s) à semer : %s"):format(n, nom_de(c.seed)), duree = "tache" }
		end,
	},
	recolter = {
		args = { champ = { type = "number", min = 1, max = 1000000, requis = true } },
		ligne = "recolter(champ) — récolter ce qui est mûr et replanter",
		executer = function(bot, args, fini)
			local f, err = trouver_champ(bot, args.champ)
			if not f then return refus(err) end
			local etapes, mures, vertes = {}, 0, 0
			for _, k in ipairs(cases(f)) do
				local nom = lire(k.x, f.y + 1, k.z)
				local c = nom and ferme.culture(toutes_les_cultures(), nom)
				local pos = { x = k.x, y = f.y + 1, z = k.z }
				if c and nom == c.mure then
					mures = mures + 1
					etapes[#etapes + 1] = { op = "creuser", pos = pos }
					etapes[#etapes + 1] = { op = "placer", pos = pos, nom = c.seed, attendu = c.jeune, sur = true,
						facultatif = true }
				elseif c then
					vertes = vertes + 1
				elseif nom == "farming:weed" then
					etapes[#etapes + 1] = { op = "creuser", pos = pos }
				end
			end
			if mures == 0 then
				return refus(vertes > 0 and ("rien de mûr encore : %d case(s) poussent"):format(vertes) or
					"rien ne pousse dans ce champ : semer")
			end
			local avant = M.sac(bot)
			amebots.taches.lancer(bot, "recolter", etapes, M.fin(fini, function(_, t)
				return ("récolté et replanté : %s%s"):format(M.gagne(bot, avant) or "rien",
					t and t.manques and " (pas assez de graines pour tout replanter)" or "")
			end))
			return { ok = true, resume = ("%d case(s) mûres à récolter"):format(mures), duree = "tache" }
		end,
	},
	soigner = {
		args = { a = { type = "enum", valeurs = BOTS, requis = true } },
		ligne = "soigner(a) — porter à manger à un collègue blessé",
		executer = function(bot, args, fini)
			local qui = amebots.trouver(args.a)
			local cible = qui and qui.nom ~= bot and M.pieds(qui.nom)
			if not cible then return refus(qui and qui.nom == bot and "c'est toi : tu manges tout seul" or "il n'est pas là") end
			local pv = amebots.sante.pv(qui.nom)
			if pv >= 20 then return refus(("%s n'est pas blessé"):format(qui.surnom)) end
			if not amebots.sante.repas(bot) then return refus("tu n'as rien à manger dans ton sac") end
			if not amebots.zones.circule(bot, cible) then
				return refus(("%s (%d/20) est hors du territoire : garnis le garde-manger, il y mangera en rentrant"):format(
					qui.surnom, pv))
			end
			local donnes = 0
			local function faire(b, t, e)
				local moi, lui = amebots.presence.entite.objet(b), amebots.presence.entite.objet(qui.nom)
				if not moi or not lui then return "arret", S("il n'est plus là") end
				if vector.distance(moi:get_pos(), lui:get_pos()) > 3 then
					e.pos = amebots.presence.entite.noeud(lui:get_pos())
					return "approcher"
				end
				t.approches = 0
				if amebots.sante.pv(qui.nom) >= 20 then return "suivante" end
				local nom = amebots.sante.repas(b)
				if not nom then return donnes > 0 and "suivante" or "arret", S("tu n'as plus rien à manger") end
				amebots.sante.nourrir(b, qui.nom, nom)
				donnes = donnes + 1
				return "attendre"
			end
			amebots.taches.lancer(bot, "soigner", { { op = "soigner", pos = cible, faire = faire } }, M.fin(fini, function()
				return ("%s a mangé %d portion(s) : %d/20"):format(qui.surnom, donnes, amebots.sante.pv(qui.nom))
			end))
			return { ok = true, resume = ("tu portes à manger à %s (%d/20)"):format(qui.surnom, pv), duree = "tache" }
		end,
	},
	inspecter_ferme = {
		args = {},
		ligne = "inspecter_ferme() — champs, bêtes, garde-manger, blessés",
		executer = function(bot)
			local t = {}
			for _, f in ipairs(M.fiches(bot, "champs")) do
				trouver_champ(bot, f.id)
				local mures, vertes, libres = 0, 0, 0
				for _, k in ipairs(cases(f)) do
					local nom = lire(k.x, f.y + 1, k.z) or ""
					local c = ferme.culture(toutes_les_cultures(), nom)
					if c and nom == c.mure then mures = mures + 1 elseif c then vertes = vertes + 1 else libres = libres + 1 end
				end
				t[#t + 1] = ("champ n° %d : %d mûre(s), %d en croissance, %d libre(s)"):format(f.id, mures, vertes, libres)
			end
			local compte = amebots.betes.compte(bot)
			for _, f in ipairs(M.fiches(bot, "enclos")) do
				local l = {}
				local x = (compte["enclos:" .. f.id] or {}).especes or {}
				for _, espece in ipairs(ferme.ESPECES) do
					if x[espece] then
						l[#l + 1] = ("%d %s%s"):format(x[espece].n, espece, x[espece].petits > 0 and
							(" dont %d petit(s)"):format(x[espece].petits) or "")
					end
				end
				t[#t + 1] = ("enclos n° %d : %s"):format(f.id, #l > 0 and table.concat(l, ", ") or "aucune bête à toi")
			end
			if #t == 0 then t[1] = "ni champ ni enclos encore" end
			local v = {}
			for i, x in ipairs(amebots.coffre.vivres()) do if i <= 4 then v[i] = ("%d × %s"):format(x.n, nom_de(x.nom)) end end
			t[#t + 1] = "garde-manger : " .. (#v > 0 and table.concat(v, ", ")
				or (amebots.coffre.position() and "vide" or "pas encore posé (coffre)"))
			local blesses = {}
			for _, f in ipairs(amebots.fiches.liste) do
				if f.nom ~= bot and amebots.presence.entite.objet(f.nom) and amebots.sante.pv(f.nom) < 20 then
					blesses[#blesses + 1] = ("%s %d/20"):format(f.surnom, amebots.sante.pv(f.nom))
				end
			end
			t[#t + 1] = "blessés : " .. (#blesses > 0 and table.concat(blesses, ", ") or "aucun")
			return { ok = true, resume = table.concat(t, " ; "), duree = "instant" }
		end,
	},
}

return M
