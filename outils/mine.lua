-- Outils des mineurs, Pioche et Galène (docs/OUTILS.md §8, docs/SPEC.md §10.6 ; jalon J7) : descendre,
-- creuser_galerie, prospecter, extraire_filon, eclairer, securiser, remonter. La géométrie vient de plans/mine.lua
-- (logique pure) ; chaque bloc est miné par corps/taches.lua comme par un joueur : vrai outil, vrai temps, lave et eau
-- bouchées avant, et tout passe par garde.lua. Les mineurs ne voient que ce qui est exposé à l'air : jamais à
-- travers la roche. Tout se fait dans une zone de type mine du bot (elle descend jusqu'au fond du monde).
local mp = amebots.modpath
local mine = dofile(mp .. "/plans/mine.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = {}
local S = core.get_translator("amebots")
local FILON_MAX = 64 -- blocs de minerai suivis au plus

local function texte(s) return core.get_translated_string("fr", s or "") end
local function nom_de(n) return amebots.savoir and amebots.savoir().nom(n) or n end

local function pieds(bot)
	local o = amebots.presence.entite.objet(bot)
	return o and amebots.presence.entite.noeud(o:get_pos())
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
	local lu = amebots.stockage:get_string(cle(bot))
	return lu ~= "" and core.parse_json(lu) or nil
end
local function ecrire_chemin(bot, c) amebots.stockage:set_string(cle(bot), core.write_json(c)) end

-- Lance une tâche de mine ; à la fin, le compte rendu (blocs, étapes sautées, torches qui manquaient).
local function lancer(bot, nom, etapes, fini, debut)
	amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		local bilan = t and ("%d étape(s) faite(s)"):format(t.faites) or ""
		if t and t.sautees > 0 then bilan = bilan .. " ; dernière sautée : " .. texte(tostring(t.derniere)) end
		if t and t.manques then bilan = bilan .. " ; " .. texte(tostring(t.manques)) .. " (torche)" end
		fini(ok, ok and (nom .. " fini : " .. bilan) or (texte(tostring(raison)) .. (bilan ~= "" and (" ; " .. bilan)
			or "")))
	end)
	return { ok = true, resume = debut, duree = "tache" }
end

local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end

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

local function lire(p)
	local n = core.get_node_or_nil(p)
	return n and n.name
end

M.liste = { "descendre", "creuser_galerie", "prospecter", "extraire_filon", "eclairer", "securiser", "remonter" }

local DIRECTIONS = { "nord", "est", "sud", "ouest" }

M.defs = {
	descendre = {
		args = { profondeur = { type = "number", min = -31000, max = 31000, requis = true },
			type = { type = "enum", valeurs = { "escalier_droit", "colimacon" } },
			direction = { type = "enum", valeurs = DIRECTIONS } },
		ligne = "descendre(profondeur = y visé, type escalier_droit|colimacon, direction) — creuser un escalier",
		executer = function(bot, args, fini)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			if not mine_de(bot, p) then return refus(S("tu n'es pas dans ta mine : ouvre une zone de mine d'abord")) end
			-- la direction demandée, sinon la première où tout l'escalier reste dans la mine
			local essais = args.direction and { args.direction } or DIRECTIONS
			local plan, raison
			for _, d in ipairs(essais) do
				plan, raison = mine.escalier(p, d, math.floor(args.profondeur), args.type or "escalier_droit")
				if plan then
					raison = hors_mine(bot, plan.etapes)
					if not raison then break end
					plan = nil
				end
			end
			if not plan then return refus(raison) end
			local c = lire_chemin(bot)
			if not c or vector.distance(c.chemin[#c.chemin], p) > 1.5 then c = { entree = p, chemin = { p } } end
			for i = 2, #plan.chemin do c.chemin[#c.chemin + 1] = plan.chemin[i] end
			ecrire_chemin(bot, c)
			local bas = plan.chemin[#plan.chemin]
			return lancer(bot, "descendre", plan.etapes, fini, ("escalier de %d marches, jusqu'à y = %d"):format(
				#plan.chemin - 1, bas.y))
		end,
	},
	creuser_galerie = {
		args = { direction = { type = "enum", valeurs = DIRECTIONS, requis = true },
			longueur = { type = "number", min = 1, max = mine.LONGUEUR_MAX, requis = true },
			section = { type = "enum", valeurs = { "1x2", "2x2", "2x3", "3x3" } } },
		ligne = "creuser_galerie(direction, longueur 1–32, section 1x2|2x2|2x3|3x3) — galerie éclairée",
		executer = function(bot, args, fini)
			local p = pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			local plan, raison = mine.galerie(p, args.direction, args.longueur, args.section or "1x2")
			if not plan then return refus(raison) end
			raison = hors_mine(bot, plan.etapes)
			if raison then return refus(raison) end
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
			local oeil = { x = p.x, y = p.y + 1, z = p.z }
			local ores = minerais()
			local vus = mine.visibles(oeil, args.rayon or 6, lire, function(n) return ores[n] end, traversable)
			local l = {}
			for i = 1, math.min(6, #vus) do
				local e = vus[i]
				l[i] = ("%s ×%d (le plus proche à %d blocs, en %s)"):format(nom_de(e.nom), e.n, math.floor(e.distance + 0.5),
					core.pos_to_string(e.plus_proche))
			end
			local savoir = attendus(p.y)
			local phrase = (#l > 0 and ("tu vois : " .. table.concat(l, " ; ")) or "aucun minerai visible")
				.. (" ; à y = %d, on trouve d'ordinaire : %s"):format(p.y, #savoir > 0 and table.concat(savoir, ", ")
				or "rien")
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
			if not nom or not minerais()[nom] then return refus(S("pas de minerai à cet endroit")) end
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
				if mine_de(bot, q) or amebots.zones.zone_de_travail(bot, q) then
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
			if not c or #c.chemin < 2 then return refus(S("tu ne connais pas de chemin : descends d'abord par un escalier"))
			end
			local etapes = {}
			for i = #c.chemin, 1, -2 do
				etapes[#etapes + 1] = { op = "passer", pos = c.chemin[i], depuis = c.chemin[i] }
			end
			etapes[#etapes + 1] = { op = "passer", pos = c.entree, depuis = c.entree }
			return lancer(bot, "remonter", etapes, fini, ("je remonte (%d marches)"):format(#c.chemin - 1))
		end,
	},
}

-- Pour outils/digtron.lua (même zone de mine, mêmes comptes rendus).
M.hors_mine, M.lancer, M.pieds, M.DIRECTIONS = hors_mine, lancer, pieds, mine.DIRECTIONS
M.chemin = lire_chemin -- { entree, chemin } de sa dernière mine (outils/ville.lua)

return M
