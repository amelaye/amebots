-- Vadrouiller (docs/OUTILS.md §4, docs/SPEC.md §7.9 ; administratrice, 2026-12-30 : « en vadrouillant, le bois, il
-- pouvait le trouver »). Commun à tous les bots : partir à pied dans une direction, même hors de ses zones, jamais hors
-- du territoire ni chez un joueur, et dire ce qu'on a vu : arbres, bambous, plantes, eau, avec leur place. Rien n'est
-- touché. Ensuite il a un moment pour s'y mettre (corps/suite.lua) ; sinon il rentre à pied.
local bois = dofile(amebots.modpath .. "/plans/bois.lua")
local M = {}
local S = core.get_translator("amebots")

local ETAPE = 28       -- blocs entre deux haltes
local VUE = 24         -- blocs regardés autour de chaque halte
local ECARTS = { 0, 8, -8, 16, -16 } -- un obstacle : un peu de côté
local BORD = 6         -- blocs gardés avec la frontière
local ESPECES = 5      -- citées, par sorte
local DIRECTIONS = { nord = { 0, 1 }, sud = { 0, -1 }, est = { 1, 0 }, ouest = { -1, 0 } }

local aides = amebots.aides
local texte, nom_de = aides.texte, aides.nom_de

local ferme
function M.init(f) ferme = f return M end -- outils/ferme.lua : ce qui se cueille

local function groupe(nom, g) return core.get_item_group(nom, g) > 0 end

-- Le sol où se tenir en (x, z), au plus près de cette hauteur ; ou nil : de l'eau, une falaise.
local function sol(x, y, z)
	local libre = amebots.deplacement.libre
	for d = 0, 24 do
		for _, dy in ipairs(d == 0 and { 0 } or { d, -d }) do
			local p, sous = { x = x, y = y + dy, z = z }, { x = x, y = y + dy - 1, z = z }
			if libre(p) and not libre(sous) and not groupe(core.get_node(sous).name, "leaves") then return p end
		end
	end
end

-- Ce qui se voit autour de p, ajouté à vu : [nom] = { n, pos (la plus proche du départ), sorte }.
local function regarder(p, vu)
	local a, b = { x = p.x - VUE, y = p.y - 12, z = p.z - VUE }, { x = p.x + VUE, y = p.y + 14, z = p.z + VUE }
	local function noter(id, pos, sorte) -- « Herbe » se dit une fois, quelle que soit sa taille
		local nom = sorte == "eau" and id or nom_de(id)
		local v = vu[nom]
		if not v then vu[nom] = { n = 1, pos = pos, sorte = sorte } else v.n = v.n + 1 end
	end
	local quoi = { "group:tree" }
	for n in pairs(bois.TIGES) do if core.registered_nodes[n] then quoi[#quoi + 1] = n end end
	for _, q in ipairs(core.find_nodes_in_area(a, b, quoi)) do -- un arbre se compte à son pied
		local sous = core.get_node({ x = q.x, y = q.y - 1, z = q.z }).name
		if groupe(sous, "soil") then noter(core.get_node(q).name, q, "bois") end
	end
	for _, x in ipairs(ferme.disponible() and ferme.sauvages(p, VUE, "tout") or {}) do noter(x.nom, x.pos, "plantes") end
	local eau = core.find_node_near(p, 16, { "group:water" })
	if eau then noter("eau", eau, "eau") end
end

function M.dire(vu)
	local t = {}
	for _, sorte in ipairs({ "bois", "plantes" }) do
		local l = {}
		for nom, v in pairs(vu) do if v.sorte == sorte then l[#l + 1] = { nom = nom, v = v } end end
		table.sort(l, function(x, y) if x.v.n ~= y.v.n then return x.v.n > y.v.n end return x.nom < y.nom end)
		for i = 1, math.min(ESPECES, #l) do
			t[#t + 1] = ("%s ×%d (en %s)"):format(l[i].nom, l[i].v.n, core.pos_to_string(l[i].v.pos))
		end
	end
	if vu.eau then t[#t + 1] = "de l'eau (en " .. core.pos_to_string(vu.eau.pos) .. ")" end
	return #t > 0 and "tu as vu : " .. table.concat(t, ", ") or "tu n'as rien vu d'utile de ce côté"
end

local function partir(bot, dir, distance, fini)
	local lance, depart, vu = amebots.esprit.generation(bot), aides.pieds(bot), {}
	local fait = 0
	if not depart then return fini(false, S("tu n'es pas là")) end
	amebots.suite.autoriser(bot)
	local function fin(pourquoi)
		local ici = aides.pieds(bot)
		if not ici then return fini(false, texte(S("interrompu"))) end
		fini(fait > 0, (fait > 0 and ("tu es allé jusqu'en %s"):format(core.pos_to_string(vector.round(ici))) or "")
			.. (pourquoi and (fait > 0 and ", " or "") .. pourquoi or "") .. " ; " .. M.dire(vu))
	end
	local avancer
	function avancer()
		local ici = aides.pieds(bot)
		if amebots.esprit.generation(bot) ~= lance or not ici then return fini(false, texte(S("interrompu"))) end
		amebots.suite.autoriser(bot)
		if fait >= distance then
			regarder(vector.round(ici), vu)
			return fin()
		end
		local pas = math.min(ETAPE, distance - fait)
		local but = { x = math.floor(depart.x + dir[1] * (fait + pas)), y = math.floor(ici.y + 0.5),
			z = math.floor(depart.z + dir[2] * (fait + pas)) }
		if not amebots.presence.dans_territoire({ x = but.x + dir[1] * BORD, y = but.y, z = but.z + dir[2] * BORD }) then
			return fin("au bord de votre territoire")
		end
		local x1, x2, z1, z2 = math.min(ici.x, but.x), math.max(ici.x, but.x), math.min(ici.z, but.z), math.max(ici.z, but.z)
		local lu
		-- la carte d'abord, en tâche de fond : personne n'est peut-être encore passé par là
		core.emerge_area({ x = x1 - VUE, y = but.y - 26, z = z1 - VUE }, { x = x2 + VUE, y = but.y + 26, z = z2 + VUE },
			function(_, _, reste)
				if reste > 0 or lu then return end
				lu = true
				if amebots.esprit.generation(bot) ~= lance then return fini(false, texte(S("interrompu"))) end
				regarder(vector.round(ici), vu)
				for _, e in ipairs(ECARTS) do
					local p = sol(but.x + dir[2] * e, but.y, but.z + dir[1] * e)
					local depl = amebots.deplacement
					-- et de quoi revenir : une descente de quatre blocs ne se remonte pas
					local chemin = p and depl.chemin(bot, ici, p, "marche")
					if chemin and depl.chemin(bot, p, ici, "marche")
							and depl.aller(bot, p, "marche", function(ok)
								if not ok then return fin("quelque chose t'a arrêté") end
								fait = fait + pas
								avancer()
							end, nil, chemin) then
						return
					end
				end
				fin("le chemin s'arrête là : essaie une autre direction")
			end)
	end
	avancer()
end

M.liste = { "explorer" }
M.defs = {
	explorer = {
		args = { direction = { type = "enum", valeurs = { "nord", "est", "sud", "ouest" }, requis = true },
			distance = { type = "number", min = 20, max = 160, serrer = true } },
		ligne = "explorer(direction, distance 20–160) — partir voir ce qu'il y a",
		executer = function(bot, args, fini)
			local ici = aides.pieds(bot)
			if not ici then return aides.refus(S("tu n'es pas là")) end
			local lance = amebots.esprit.generation(bot)
			amebots.esprit.mine.sortir(bot, function() -- du fond de sa mine, par l'escalier
				if amebots.esprit.generation(bot) ~= lance then return fini(false, texte(S("interrompu"))) end
				partir(bot, DIRECTIONS[args.direction], math.floor(args.distance or 60), fini)
			end, { x = ici.x, y = 31000, z = ici.z })
			return { ok = true, resume = "tu pars vers " .. (args.direction == "est" and "l'est" or args.direction == "ouest"
				and "l'ouest" or "le " .. args.direction), duree = "tache" }
		end,
	},
}

return M
