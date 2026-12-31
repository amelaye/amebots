-- Outils des mineurs, Pioche et Galène (docs/OUTILS.md §8, docs/SPEC.md §10.6 ; jalon J7) : descendre,
-- creuser_galerie, prospecter, extraire_filon, eclairer, securiser, remonter. La géométrie vient de plans/mine.lua
-- (logique pure) ; chaque bloc est miné par corps/taches.lua comme par un joueur : vrai outil, vrai temps, lave et eau
-- bouchées avant, et tout passe par garde.lua. Les mineurs ne voient que ce qui est exposé à l'air : jamais à
-- travers la roche. Tout se fait dans une zone de type mine du bot (elle descend jusqu'au fond du monde).
local mp = amebots.modpath
local mine = dofile(mp .. "/plans/mine.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = {}
local S = core.get_translator("amebots")
local DIRECTIONS = { "nord", "est", "sud", "ouest" }
local FILON_MAX = 64 -- blocs de minerai suivis au plus

local aides = amebots.aides
local texte, nom_de = aides.texte, aides.nom_de

local pieds = aides.pieds

local function lire(p)
	local n = core.get_node_or_nil(p)
	return n and n.name
end

-- La zone de mine du bot qui contient pos (la sienne, ou une où il est invité), ou nil ; triées par numéro.
local function mine_de(bot, pos)
	local ids = {}
	for id, z in pairs(amebots.zones.zones()) do
		if z.type == "mine" and (z.bot == bot or (z.invites or {})[bot]) and amebots.zones.dedans(pos, z.p1, z.p2) then
			ids[#ids + 1] = tonumber(id)
		end
	end
	table.sort(ids)
	return ids[1] and amebots.zones.zones()[tostring(ids[1])]
end

-- Toutes les étapes dans la même mine ? Sinon la raison.
local function hors_mine(bot, etapes)
	for _, e in ipairs(etapes) do
		local z = mine_de(bot, e.pos)
		if not z then return S("ça sortirait de ta mine (@1)", core.pos_to_string(e.pos)) end
		local dessous = amebots.ville.refus_mine(e.pos, z)
		if dessous then return dessous end
	end
end

-- Chemin de la mine (pour remonter) : entrée et marches, en mod storage.
local function cle(bot) return "mine:" .. bot end
local function lire_chemin(bot)
	return amebots.aides.lire(cle(bot))
end
local function ecrire_chemin(bot, c) amebots.aides.ecrire(cle(bot), c) end

-- Rejoindre sa mine : c'est de la routine, le modèle n'y pense pas (vrai Ollama, J11 : Pioche prospectait sans fin à la
-- base, sans jamais ouvrir de mine). Il va à la sienne, à pied ; s'il n'en a pas, il s'éloigne de la base et en ouvre
-- une au premier bon endroit où ses jambes le mènent.
local COTE = 32                 -- celui d'une mine : droit ou en colimaçon, l'escalier y tient
local ECART, ECART_MIN = 20, 6  -- blocs entre la base et l'entrée ; à défaut (une corniche), au moins ceci
local RAYON = 46                -- jusqu'où il cherche : au-delà, le moteur ne trouve plus de chemin pour revenir
local CHEMINS_MAX = 6
local AU_SEC = 10               -- blocs sans eau ni lave autour de l'entrée

-- La dernière mine où il peut travailler : la sienne d'abord, sinon celle où il est invité.
local function sa_mine(bot)
	local mieux
	for _, z in pairs(amebots.zones.zones()) do
		local a_lui = z.bot == bot
		if z.type == "mine" and (a_lui or (z.invites or {})[bot]) and (not mieux
				or a_lui and mieux.bot ~= bot or a_lui == (mieux.bot == bot) and z.id > mieux.id) then mieux = z end
	end
	return mieux
end

-- trouve(entrée, milieu de la mine), ou trouve(nil).
-- Loin de la base, c'est là où il se tient : s'il y est allé, c'est qu'il le voulait.
local function chercher_mine(bot, depart, toujours, trouve)
	local fiche, vus, chemins, refus_vus = amebots.fiches.par_nom[bot], {}, 0, {}
	local base = amebots.zones.reperes().base or amebots.presence.centre()
	local function loin(p) return math.max(math.abs(p.x - base.x), math.abs(p.z - base.z)) end
	-- la mine s'étend à l'opposé de la base ; renvoie son milieu, ou nil
	local function milieu(p)
		local d = terrain.naturel(core.registered_nodes[core.get_node({ x = p.x, y = p.y - 1, z = p.z }).name])
		local carre = math.floor(p.x / 4) .. "," .. math.floor(p.z / 4)
		if not d or vus[carre] or chemins >= CHEMINS_MAX then return nil end
		vus[carre] = true
		-- ni lac ni lave à côté : l'escalier s'y noierait (vrai moteur, 2026-12-28 : il s'y est noyé)
		if #core.find_nodes_in_area({ x = p.x - AU_SEC, y = p.y - 20, z = p.z - AU_SEC },
				{ x = p.x + AU_SEC, y = p.y + 2, z = p.z + AU_SEC }, { "group:water", "group:lava" }) > 0 then
			refus_vus["trop près de l'eau"] = true
			return nil
		end
		local dx, dz = p.x - base.x, p.z - base.z
		local m = { x = p.x, y = p.y, z = p.z }
		if math.abs(dx) >= math.abs(dz) then
			m.x = p.x + (dx < 0 and -12 or 12)
		else
			m.z = p.z + (dz < 0 and -12 or 12)
		end
		local x0, z0 = m.x - math.floor((COTE - 1) / 2), m.z - math.floor((COTE - 1) / 2)
		local non = amebots.zones.refus_ouverture(fiche, "mine", { x = x0, y = p.y - 4, z = z0 },
			{ x = x0 + COTE - 1, y = p.y + 8, z = z0 + COTE - 1 })
		if non then refus_vus[texte(non)] = true return nil end
		chemins = chemins + 1
		return amebots.deplacement.chemin(bot, depart, p, "marche", nil, nil, amebots.deplacement.trace(p)) and m or nil
	end
	local ici
	amebots.deplacement.explorer(depart, RAYON, function(p)
		if loin(p) < ECART then return false end
		ici = milieu(p)
		return ici ~= nil
	end, toujours, function(p, cases)
		if p then return trouve(p, ici) end
		-- tout ce qu'il atteint est près de la base : le plus loin possible
		table.sort(cases, function(a, b)
			if loin(a) ~= loin(b) then return loin(a) > loin(b) end
			if a.x ~= b.x then return a.x < b.x end
			return a.z < b.z
		end)
		vus, chemins = {}, 0
		for _, q in ipairs(cases) do
			if loin(q) < ECART_MIN then break end
			ici = milieu(q)
			if ici then return trouve(q, ici) end
		end
		local raisons = {}
		for r in pairs(refus_vus) do raisons[#raisons + 1] = r end
		table.sort(raisons)
		core.log("action", ("[amebots] %s : pas d'endroit pour une mine à portée de marche (%d cases vues%s)"):format(bot,
			#cases, #raisons > 0 and " ; " .. table.concat(raisons, " ; ") or ""))
		trouve(nil)
	end)
end

-- Une mine à lui, centrée sur `milieu` : du fond du monde à 8 blocs au-dessus du sol. Renvoie la mine, ou nil, raison.
function M.ouvrir(bot, milieu, entree)
	local m = vector.round(milieu)
	local x0, z0 = m.x - math.floor((COTE - 1) / 2), m.z - math.floor((COTE - 1) / 2)
	return amebots.zones.reserver(bot, "mine", { x0 = x0, z0 = z0, x1 = x0 + COTE - 1, z1 = z0 + COTE - 1 }, m.y - 4,
		m.y + 8, entree)
end

-- suite(ok, raison) une fois, quand il est dans sa mine. Un arrêt en route : suite(false).
local function rejoindre(bot, suite)
	local lance = amebots.esprit.generation(bot)
	local function toujours() return amebots.etat.actif(amebots.e, bot) and amebots.esprit.generation(bot) == lance end
	local function aller(ou, trace)
		if not ou then return suite(false, S("tu ne sais plus où est l'entrée de ta mine")) end
		local ok, raison = amebots.deplacement.aller(bot, ou, nil, function(arrive, pourquoi)
			suite(arrive and toujours(), pourquoi)
		end, nil, trace)
		if not ok then suite(false, raison) end
	end
	local z = sa_mine(bot)
	if z then
		local c = lire_chemin(bot)
		return aller(c and amebots.zones.dedans(c.entree, z.p1, z.p2) and c.entree
			or amebots.zones.reperes()["mine:" .. z.id])
	end
	chercher_mine(bot, pieds(bot), toujours, function(entree, milieu)
		if not toujours() then return suite(false) end
		if not entree then return suite(false, S("pas de bon endroit pour une mine où tu puisses aller à pied")) end
		local non
		z, non = M.ouvrir(bot, milieu, entree)
		if not z then return suite(false, non) end
		aller(entree, amebots.deplacement.trace(entree))
	end)
end

-- Ce qu'il a ramassé est dit : un fait, plutôt qu'un « j'ai du charbon » qu'il n'a pas (vrai Groq, 2026-12-28).
local TRONCONS_MAX = 4
local BUTIN_MAX = 5
local function butin(bot, avant)
	local gagne, t = amebots.actions.inventaire.depuis_photo(bot, avant), {}
	for objet, n in pairs(gagne or {}) do t[#t + 1] = { nom = nom_de(objet), n = n } end
	table.sort(t, function(a, b)
		if a.n ~= b.n then return a.n < b.n end -- le rare d'abord : le minerai avant le pavé
		return a.nom < b.nom
	end)
	for i, x in ipairs(t) do t[i] = ("%d × %s"):format(x.n, x.nom) end
	for i = #t, BUTIN_MAX + 1, -1 do t[i] = nil end
	return #t > 0 and " ; tu as ramassé : " .. table.concat(t, ", ") or ""
end

-- Lance une tâche de mine ; à la fin, le compte rendu (blocs, étapes sautées, torches qui manquaient).
local function lancer(bot, nom, etapes, fini, debut)
	local avant = amebots.actions.inventaire.photo(bot)
	amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		local bilan = t and ("%d étape(s) faite(s)"):format(t.faites) .. butin(bot, avant) or ""
		if t and t.sautees > 0 then bilan = bilan .. " ; dernière sautée : " .. texte(tostring(t.derniere)) end
		if t and t.manques then bilan = bilan .. " ; " .. texte(tostring(t.manques)) .. " (torche)" end
		fini(ok, ok and (nom .. " fini : " .. bilan) or (texte(tostring(raison)) .. (bilan ~= "" and (" ; " .. bilan)
			or "")))
	end)
	return { ok = true, resume = debut, duree = "tache" }
end

local refus = aides.refus

-- Minerais du générateur (ce que core.registered_ores fait apparaître) : un nœud de minerai se reconnaît ainsi.
local function minerais()
	local t = {}
	for _, o in pairs(core.registered_ores or {}) do
		if type(o.ore) == "string" and not (o.ore_type == "stratum" or o.ore_type == "sheet" or o.ore_type == "puff"
				or o.ore_type == "blob") then
			t[o.ore] = true
		end
	end
	return t
end

-- Minerais que le savoir dit présents à cette hauteur (registre du générateur, pas la roche alentour).
local function attendus(y)
	local vus, t = {}, {}
	for _, o in pairs(core.registered_ores or {}) do
		local a, b = o.y_min or o.height_min or -31000, o.y_max or o.height_max or 31000
		if type(o.ore) == "string" and y >= a and y <= b and o.ore_type ~= "blob" and o.ore_type ~= "sheet"
				and o.ore_type ~= "stratum" and o.ore_type ~= "puff" and not vus[o.ore] then
			vus[o.ore] = true
			t[#t + 1] = nom_de(o.ore)
		end
	end
	table.sort(t)
	return t
end

local function traversable(p)
	local n = core.get_node_or_nil(p)
	local d = n and core.registered_nodes[n.name]
	return d ~= nil and d.walkable == false
end

-- Ses pieds, ou là où il va retomber : il quitte souvent une marche quand la tâche suivante se calcule, et tout son
-- escalier partait un bloc trop haut (vrai Ollama, 2026-12-28 : Galène coincée au-dessus de son charbon).
local function au_sol(bot)
	local p = pieds(bot)
	for k = 1, p and 3 or 0 do
		if not traversable({ x = p.x, y = p.y - k, z = p.z }) then return { x = p.x, y = p.y - k + 1, z = p.z } end
	end
	return p
end

-- « tu vois : Minerai de charbon ×3 (le plus proche à 2 blocs, en (7,-9,25)) », ou nil.
local function en_vue(p, rayon)
	local ores, l = minerais(), {}
	local vus = mine.visibles({ x = p.x, y = p.y + 1, z = p.z }, rayon or 6, lire, function(n) return ores[n] end,
		traversable)
	for i = 1, math.min(6, #vus) do
		local e = vus[i]
		l[i] = ("%s ×%d (le plus proche à %d blocs, en %s)"):format(nom_de(e.nom), e.n, math.floor(e.distance + 0.5),
			core.pos_to_string(e.plus_proche))
	end
	return #l > 0 and "tu vois : " .. table.concat(l, " ; ") or nil
end

-- Son escalier est coupé, ou il n'en a pas : il s'en creuse un vers le haut, jusqu'à la hauteur de l'entrée de sa mine,
-- en tournant au bord. À chaque tronçon, la direction où il monte le plus haut sans sortir de sa mine, sans revenir sur
-- ses pas (vrai Groq, 2026-12-28 : tout droit, il ne partait pas). Renvoie le résultat de l'outil.
local MONTEES_MAX = 12
local INVERSE = { nord = "sud", sud = "nord", est = "ouest", ouest = "est" }
local function percer(bot, fini, troncon, venu)
	local p = pieds(bot)
	local z = p and mine_de(bot, p)
	if not z then return refus(S("tu ne sais plus où est l'entrée de ta mine")) end
	-- une mine ouverte par l'administratrice n'a pas ce repère : elle dépasse de 8 blocs du sol
	local haut = amebots.zones.reperes()["mine:" .. z.id] or { y = z.p2.y - 8 }
	local choix, vers
	for _, d in ipairs(DIRECTIONS) do
		local v, n = mine.DIRECTIONS[d], 0
		while d ~= INVERSE[venu] and n < haut.y - p.y
				and mine_de(bot, { x = p.x + (n + 1) * v[1], y = p.y, z = p.z + (n + 1) * v[2] }) do n = n + 1 end
		local plan = n > 0 and mine.montee(p, d, p.y + n)
		if plan and (not choix or plan.haut.y > choix.haut.y) then choix, vers = plan, d end
	end
	if not choix then return refus(S("tu es déjà en haut de ta mine")) end
	return lancer(bot, "remonter", choix.etapes, function(ok, dit)
		if ok and choix.haut.y < haut.y and troncon < MONTEES_MAX and amebots.etat.actif(amebots.e, bot) then
			local r = percer(bot, fini, troncon + 1, vers)
			if r.ok then return end
		end
		fini(ok, ok and ("tu es remonté à y = %d par un nouvel escalier ; %s"):format(choix.haut.y, dit) or dit)
	end, "ton escalier est coupé : tu en creuses un vers le haut")
end

M.liste = { "descendre", "creuser_galerie", "prospecter", "extraire_filon", "eclairer", "securiser", "remonter" }


-- Un fait pour choisir : combien de blocs de galerie tiennent dans sa mine, dans chaque direction.
local function place_autour(bot, p)
	local t = {}
	for _, d in ipairs(DIRECTIONS) do
		local v, n = mine.DIRECTIONS[d], 0
		while n < mine.LONGUEUR_MAX and mine_de(bot, { x = p.x + (n + 1) * v[1], y = p.y, z = p.z + (n + 1) * v[2] }) do
			n = n + 1
		end
		if n > 0 then t[#t + 1] = ("%s %d"):format(d, n) end
	end
	return #t > 0 and "d'ici, il y a la place vers : " .. table.concat(t, ", ") or "ta mine s'arrête là"
end

-- Le bout de son escalier le plus proche de lui (une descente coupée n'est pas allée au bout de son plan).
local function plus_proche(chemin, p)
	local mieux, d = 1, math.huge
	for i, q in ipairs(chemin) do
		local dq = vector.distance(q, p)
		if dq < d then mieux, d = i, dq end
	end
	return mieux
end

-- Creuse son escalier vers y = cible, d'où il est, un tronçon après l'autre (MARCHES_MAX chacun) : la fin d'un tronçon
-- n'est pas une question à poser au modèle. Renvoie le résultat de l'outil.
local function escalier(bot, cible, args, fini, troncon)
	local p = au_sol(bot)
	if not p then return refus(S("tu n'es pas là")) end
	-- « profondeur 20 » dit d'en haut : vingt blocs plus bas
	if cible >= p.y and cible > 0 then cible = p.y - cible end
	-- la direction demandée, sinon la première où tout l'escalier reste dans la mine ; à défaut, en colimaçon
	local plan, raison
	for _, type in ipairs(args.type == "colimacon" and { "colimacon" } or { "escalier_droit", "colimacon" }) do
		for _, d in ipairs({ args.direction or DIRECTIONS[1], unpack(DIRECTIONS) }) do -- la sienne d'abord
			plan, raison = mine.escalier(p, d, cible, type)
			raison = plan and hors_mine(bot, plan.etapes) or raison
			if plan and not raison then break end
			plan = nil
		end
		if plan then break end
	end
	if not plan then return refus(raison) end
	-- la suite de son escalier, par la galerie où il est ; un nouveau s'il repart de la surface, ou d'une autre mine
	local c = lire_chemin(bot)
	local z = c and mine_de(bot, c.entree)
	if z and z == mine_de(bot, p) and p.y < c.entree.y then
		for i = #c.chemin, plus_proche(c.chemin, p) + 1, -1 do c.chemin[i] = nil end
		c.chemin[#c.chemin + 1] = p
	else
		c = { entree = p, chemin = { p } }
	end
	for i = 2, #plan.chemin do c.chemin[#c.chemin + 1] = plan.chemin[i] end
	ecrire_chemin(bot, c)
	local bas = plan.chemin[#plan.chemin]
	return lancer(bot, "descendre", plan.etapes, function(ok, dit)
		if ok and bas.y > cible and troncon < TRONCONS_MAX and amebots.etat.actif(amebots.e, bot) then
			local r = escalier(bot, cible, { type = args.type }, fini, troncon + 1)
			if r.ok then return end
		end
		fini(ok, ok and ("tu es à y = %d ; %s"):format(bas.y, dit) or dit)
	end, ("escalier de %d marches, jusqu'à y = %d"):format(#plan.chemin - 1, bas.y))
end

-- Ce qu'un mineur désœuvré s'entend proposer (esprit.lua) : le choix reste au modèle.
function M.invitation(bot)
	local p = pieds(bot)
	local z = p and mine_de(bot, p)
	local c = z and lire_chemin(bot)
	if c and #c.chemin > 1 and p.y < c.entree.y - 3 then
		return "Tu es au fond de ta mine : creuser_galerie, prospecter, extraire_filon, eclairer, descendre plus bas ; le "
			.. "sac plein, coffre(deposer) sans objet remonte et range tout."
	end
	return "Ta mine t'attend : descendre(profondeur) t'y emmène" .. (sa_mine(bot) and "." or ", et en ouvre une.")
		.. " À toi de choisir jusqu'où, selon le minerai que tu cherches."
end

M.defs = {
	descendre = {
		args = { profondeur = { type = "number", min = -31000, max = 31000, requis = true },
			type = { type = "enum", valeurs = { "escalier_droit", "colimacon" } },
			direction = { type = "enum", valeurs = DIRECTIONS } },
		ligne = "descendre(profondeur = y visé, type escalier_droit|colimacon, direction nord|est|sud|ouest) — aller à ta "
			.. "mine (elle s'ouvre au besoin) et creuser un escalier",
		executer = function(bot, args, fini)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local cible = math.floor(args.profondeur)
			if mine_de(bot, p) then return escalier(bot, cible, args, fini, 1) end
			rejoindre(bot, function(la, raison)
				if not la then return fini(false, raison or S("interrompu")) end
				local r = escalier(bot, cible, args, fini, 1)
				if not r.ok then fini(false, r.resume) end
			end)
			return { ok = true, resume = "tu vas à ta mine, puis tu descends", duree = "tache" }
		end,
	},
	creuser_galerie = {
		args = { direction = { type = "enum", valeurs = DIRECTIONS, requis = true },
			longueur = { type = "number", min = 1, max = mine.LONGUEUR_MAX, requis = true },
			section = { type = "enum", valeurs = { "1x2", "2x2", "2x3", "3x3" } } },
		ligne = "creuser_galerie(direction, longueur 1–32, section 1x2|2x2|2x3|3x3) — galerie éclairée",
		executer = function(bot, args, fini)
			local p = au_sol(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local plan, raison = mine.galerie(p, args.direction, args.longueur, args.section or "1x2")
			if not plan then return refus(raison) end
			raison = hors_mine(bot, plan.etapes)
			if raison then return refus(texte(raison) .. " ; " .. place_autour(bot, p)) end
			return lancer(bot, "galerie", plan.etapes, fini, ("galerie de %d vers le %s, section %s"):format(
				math.floor(args.longueur), args.direction, args.section or "1x2"))
		end,
	},
	prospecter = {
		args = { rayon = { type = "number", min = 4, max = 8 } },
		ligne = "prospecter(rayon 4–8) — minerais visibles autour, et ceux qu'on trouve à cette profondeur",
		executer = function(bot, args)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local savoir = attendus(p.y)
			local phrase = (en_vue(p, args.rayon) or "aucun minerai visible : la roche les cache, une galerie en découvre")
				.. (" ; à y = %d, on trouve d'ordinaire : %s"):format(p.y, #savoir > 0 and table.concat(savoir, ", ")
				or "rien") .. (mine_de(bot, p) and "" or " ; ici, ce n'est pas une mine : descendre t'y emmène")
			return { ok = true, resume = phrase, duree = "instant" }
		end,
	},
	extraire_filon = {
		args = { lieu = { type = "lieu", requis = true } },
		ligne = "extraire_filon(lieu d'un minerai visible) — suivre le filon jusqu'au bout",
		executer = function(bot, args, fini)
			local lieu = communs.lieu(bot, args.lieu)
			if not lieu then return refus(S("lieu inconnu")) end
			lieu = vector.round(lieu)
			local nom = lire(lieu)
			if not nom or not minerais()[nom] then -- où il y en a : il visait l'entrepôt (vrai Ollama, 2026-12-28)
				local p = pieds(bot)
				local vu = p and en_vue(p)
				return refus(texte(S("pas de minerai à cet endroit")) .. (vu and " ; " .. vu .. " : donne ce x, y, z" or ""))
			end
			if not mine.expose(lieu, traversable) then
				return refus(S("ce minerai n'est pas visible : creuse jusqu'à lui d'abord"))
			end
			if not mine_de(bot, lieu) then return refus(S("ce filon est hors de ta mine")) end
			local vus, n = { [lieu.x .. "," .. lieu.y .. "," .. lieu.z] = true }, 1
			-- après chaque bloc, ses voisins deviennent visibles : ceux du même minerai, dans la mine, s'ajoutent
			local function suivre(b, t, e, quoi)
				for _, f in ipairs(mine.FACES) do
					local q = { x = e.pos.x + f[1], y = e.pos.y + f[2], z = e.pos.z + f[3] }
					local k = q.x .. "," .. q.y .. "," .. q.z
					if not vus[k] and n < FILON_MAX and lire(q) == quoi and mine_de(b, q) then
						vus[k], n = true, n + 1
						t.etapes[#t.etapes + 1] = { op = "miner", pos = q, apres = suivre }
					end
				end
			end
			return lancer(bot, "filon", { { op = "miner", pos = lieu, apres = suivre } }, fini,
				("je suis le filon de %s"):format(nom_de(nom)))
		end,
	},
	eclairer = {
		args = {},
		ligne = "eclairer() — poser des torches là où il fait sombre autour de toi",
		executer = function(bot, _, fini)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local inv = amebots.actions.inventaire.get(bot)
			if not inv:contains_item("main", mine.TORCHE) then return refus(S("tu n'as pas de torches")) end
			local places = mine.eclairage(p, lire, function(q)
				local n = core.get_node_or_nil(q)
				local d = n and core.registered_nodes[n.name]
				return d ~= nil and d.walkable ~= false and (d.drawtype == nil or d.drawtype == "normal")
			end, function(q) return core.get_node_light(q) end, 6)
			local etapes = {}
			for _, q in ipairs(places) do
				if amebots.zones.permis(bot, q) then
					etapes[#etapes + 1] = { op = "placer", pos = q, nom = mine.TORCHE, param2 = mine.SOL }
				end
			end
			if #etapes == 0 then return { ok = true, resume = "il fait assez clair ici", duree = "instant" } end
			return lancer(bot, "eclairer", etapes, fini, ("%d torche(s) à poser"):format(#etapes))
		end,
	},
	securiser = {
		args = {},
		ligne = "securiser() — boucher lave et eau autour de toi",
		executer = function(bot, _, fini)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local etapes, gravier = {}, 0
			local b = amebots.taches.bouchon(bot)
			for x = p.x - 4, p.x + 4 do
				for y = p.y - 3, p.y + 5 do
					for z = p.z - 4, p.z + 4 do
						local q = { x = x, y = y, z = z }
						local n = lire(q)
						local d = n and core.registered_nodes[n]
						if d and (d.liquidtype or "none") ~= "none" and mine.expose(q, function(r) return lire(r) == "air" end)
								and #etapes < 32 and mine_de(bot, q) then
							etapes[#etapes + 1] = { op = "placer", pos = q, nom = b or "default:cobble" }
						elseif d and ((d.groups or {}).falling_node or 0) > 0 and lire({ x = x, y = y - 1, z = z }) == "air" then
							gravier = gravier + 1
						end
					end
				end
			end
			local note = gravier > 0 and (" ; %d bloc(s) de gravier ou de sable au-dessus du vide : ils tomberont si "
				.. "on les creuse"):format(gravier) or ""
			if #etapes == 0 then return { ok = true, resume = "ni lave ni eau à boucher ici" .. note, duree = "instant" } end
			if not b then return refus(S("lave ou eau à boucher, mais il te faut de la pierre")) end
			return lancer(bot, "securiser", etapes, fini, ("%d liquide(s) à boucher%s"):format(#etapes, note))
		end,
	},
	remonter = {
		args = {},
		ligne = "remonter() — revenir en surface par ton escalier",
		executer = function(bot, _, fini)
			local p = pieds(bot)
			local c = lire_chemin(bot)
			if not p then return refus(S("tu n'es pas là")) end
			if not c or #c.chemin < 2 then
				if mine_de(bot, p) then return percer(bot, fini, 1) end
				return refus(S("tu ne connais pas de chemin : descends d'abord par un escalier"))
			end
			local etapes = {}
			for i = plus_proche(c.chemin, p), 1, -2 do
				etapes[#etapes + 1] = { op = "passer", pos = c.chemin[i], depuis = c.chemin[i] }
			end
			etapes[#etapes + 1] = { op = "passer", pos = c.entree, depuis = c.entree }
			local debut = p.y
			return lancer(bot, "remonter", etapes, function(ok, dit)
				local ici = pieds(bot)
				-- coupé : il en creuse un autre, d'où il est arrivé (vrai Groq, 2026-12-28 : « toujours le même passage »)
				if not ok and ici and ici.y < c.entree.y - 1 and amebots.etat.actif(amebots.e, bot)
						and mine_de(bot, ici) and ici.y >= debut - 1 then
					local r = percer(bot, fini, 1)
					if r.ok then return end
				end
				fini(ok, dit)
			end, ("je remonte (%d marches)"):format(plus_proche(c.chemin, p) - 1))
		end,
	},
}

-- Pour outils/digtron.lua (même zone de mine, mêmes comptes rendus).
M.hors_mine, M.lancer, M.pieds, M.DIRECTIONS = hors_mine, lancer, pieds, mine.DIRECTIONS
-- Est-il au fond de sa mine, sous l'entrée de son escalier ? vers (facultatif) : où il veut aller ; plus bas dans la
-- même mine, il n'a pas à remonter.
function M.au_fond(bot, vers)
	local p, c = pieds(bot), lire_chemin(bot)
	local z = p and c and #c.chemin > 1 and mine_de(bot, p)
	if not z or p.y >= c.entree.y - 1 then return false end
	return not (vers and vers.y < c.entree.y - 1 and mine_de(bot, vers) == z)
end

-- Il remonte par son escalier s'il est au fond. suite() une fois, dehors ou non.
function M.sortir(bot, suite, vers)
	if not M.au_fond(bot, vers) then return suite() end
	local r = M.defs.remonter.executer(bot, {}, function() suite() end)
	if not r.ok then suite() end
end
M.chemin = lire_chemin -- { entree, chemin } de sa dernière mine (outils/ville.lua)

return M
