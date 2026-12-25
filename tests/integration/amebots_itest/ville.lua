-- Partie 13 : la ville (J10b) dans le vrai moteur. Archi en fonde une (appel au faux Ollama), sur un vrai relief ; les
-- rues et la place sont pavées bloc à bloc ; une maison, un champ, une entrée de mine sur leurs parcelles ; et rien
-- ne se fait hors des parcelles tenues. Chaque étape ne demande que la première : à la mise au point, on les joue
-- côte à côte (AMEBOTS_ITEST_SEUL="ville : fonder,ville : la mine" AMEBOTS_ITEST_COPIE=2). h : les aides de init.lua.
local h = ...
local check, step, wait_for, tape, faire = h.check, h.step, h.wait_for, h.tape, h.faire
local ARCHI, INGE, PIOCHE, SILLON = h.ARCHI, h.INGE, h.PIOCHE, h.SILLON
local LIEU = h.lieu or { x = 110, y = 9, z = 0 }
local COTE = h.cote or 96 -- partie 15 : 128
local X0 = LIEU.x - COTE / 2 -- bord ouest de la ville
local plans = amebots.ville.plans
local v -- la ville, après la première étape

local function noeud(x, y, z) return core.get_node({ x = x, y = y, z = z }).name end
local function trouver(fonction, garder)
	for _, p in ipairs(v.parcelles) do
		if p.fonction == fonction and (not garder or garder(p)) then return p end
	end
end
local function sain(quoi)
	local malades = {}
	for _, f in ipairs(amebots.fiches.liste) do
		if (amebots.e.bots[f.nom] or {}).quarantaine then malades[#malades + 1] = f.surnom end
	end
	check(#malades == 0, quoi .. " : aucune quarantaine " .. table.concat(malades, ", "))
end

-- Blocs changés par ce bot depuis l'entrée n de son journal : combien, et combien hors du rectangle.
local function changes(bot, depuis, p)
	local j, n, dehors = amebots.annulation.entrees[bot], 0, 0
	for i = math.max(j.debut, depuis), j.fin do
		local e = j[i]
		if e and not e.annulee then
			n = n + 1
			if e.pos.x < p.x0 or e.pos.x > p.x1 or e.pos.z < p.z0 or e.pos.z > p.z1 then dehors = dehors + 1 end
		end
	end
	return n, dehors
end
local function journal(bot) return amebots.annulation.entrees[bot].fin + 1 end

-- Une caisse à roulettes : la hauteur que franchit un véhicule (stepheight) y est la moitié de celle des vrais.
core.register_entity("amebots_itest:auto", { initial_properties = { physical = true, collide_with_objects = false,
	collisionbox = { -0.9, 0, -0.9, 0.9, 1.2, 0.9 }, stepheight = 0.3, visual = "cube", static_save = false },
	on_activate = function(self) self.object:set_acceleration({ x = 0, y = -9.8, z = 0 }) end })

-- Pas le plus long du serveur pendant un travail, en millisecondes.
local pire, avant = 0, nil
core.register_globalstep(function()
	local t = core.get_us_time()
	if avant then pire = math.max(pire, (t - avant) / 1000) end
	avant = t
end)

step("ville : fonder", function(next_step)
	for _, z in pairs(table.copy(amebots.zones.zones())) do if z.type ~= "base" then amebots.zones.fermer(z.id) end end
	tape("itest_admin", "/amebots reprendre tous")
	core.emerge_area({ x = X0 - 6, y = -40, z = LIEU.z - COTE / 2 - 6 }, { x = X0 + COTE + 6, y = 52,
		z = LIEU.z + COTE / 2 + 12 }, function(_, _, reste)
		if reste > 0 then return end
		-- un coteau au nord : la carte du test est plate, une ville ne l'est jamais ; derrière, il redescend en marches
		local p1, p2 = { x = X0, y = 9, z = LIEU.z + 12 },
			{ x = X0 + COTE - 1, y = 13, z = LIEU.z + 57 }
		local vm = VoxelManip()
		local e1, e2 = vm:read_from_map(p1, p2)
		local za, data = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data()
		local terre, herbe = core.get_content_id("default:dirt"), core.get_content_id("default:dirt_with_grass")
		for z = p1.z, p2.z do for x = p1.x, p2.x do
			local haut = 8 + math.min(5, math.floor((z - p1.z) / 7) + 1, math.floor((p2.z - z) / 2) + 1)
			for y = 9, haut do data[za:index(x, y, z)] = y == haut and herbe or terre end
		end end
		vm:set_data(data)
		vm:write_to_map(true)
		-- la forêt reste à l'ouest (x < 84) : ailleurs, couper ses feuillages prendrait des minutes à chaque étape
		-- (partie 15 : la ville entière est dégagée, elle se bâtit jusqu'au bout)
		local ouest, demi = h.entiere and X0 or X0 + 22, h.entiere and COTE / 2 + 2 or 42
		for x = ouest, X0 + COTE - 10, 16 do
			local a, b = { x = x, y = 9, z = LIEU.z - demi }, { x = x + 15, y = 40, z = LIEU.z + demi }
			for _, q in ipairs(core.find_nodes_in_area(a, b,
				{ "group:tree", "group:leaves", "default:snow", "default:apple" })) do core.set_node(q, { name = "air" }) end
		end
		check(h.outils_de(ARCHI).concevoir_ville ~= nil and h.outils_de(ARCHI).ville == nil,
			"sans ville : elle peut en fonder une, et n'a pas encore de parcelles")
		faire(ARCHI, "concevoir_ville", { brief = "un bourg", lieu = { x = 10, y = 9, z = 10 }, cote = 64 }, 5,
			function(pres, dit0)
				check(not pres and dit0:find("trop près", 1, true) ~= nil, "jamais sur les terres d'alice (" .. dit0 .. ")")
				pire = 0
				local temps = {}
				local function chrono(t, nom)
					local f = t[nom]
					t[nom] = function(...)
						local t0 = core.get_us_time()
						local r1, r2, r3 = f(...)
						temps[nom] = math.max(temps[nom] or 0, (core.get_us_time() - t0) / 1000)
						return r1, r2, r3
					end
					return function() t[nom] = f end
				end
				local remettre = { chrono(plans, "compiler"), chrono(amebots.zones, "refus_ouverture"),
					chrono(amebots.zones, "ouvrir"), chrono(amebots.ville, "fonder"),
					chrono(amebots.deplacement, "chemin"),
					chrono(amebots.esprit.conception, "du_jour"), chrono(amebots.esprit.conception, "en_clair") }
				faire(ARCHI, "concevoir_ville", { brief = "un bourg de mineurs, pierre et bois sombre", lieu = LIEU, cote = COTE },
					60, function(ok, dit)
						local ms, dits = pire, {}
						for _, f in ipairs(remettre) do f() end
						for nom, t in pairs(temps) do dits[#dits + 1] = ("%s %d"):format(nom, t) end
						table.sort(dits)
						check(ok, "fondée (" .. dit .. ")")
						v = amebots.ville.courante()
						if not v then return next_step() end
						check(ms < 700, ("terrain lu et plan calculé : le pas le plus long, %d ms (%s)"):format(ms,
							table.concat(dits, ", ")))
						local z = amebots.zones.zones()[tostring(v.zone)]
						local n = 0
						for _ in pairs(z.areas) do n = n + 1 end
						check(n == 7 and core.is_protected({ x = LIEU.x - 10, y = 9, z = LIEU.z }, "itest_joueur"),
							("la ville est protégée des joueurs, au nom des sept (%d)"):format(n))
						check(v.haut - v.bas >= 5, ("sur un relief de %d blocs"):format(v.haut - v.bas))
						check(journal(ARCHI) == 1 or select(1, changes(ARCHI, journal(ARCHI), { x0 = 0, x1 = 0, z0 = 0, z1 = 0 })) == 0,
							"fonder ne pose aucun bloc")
						check(amebots.esprit.etat_texte(SILLON):find("Ville de " .. v.nom .. " : 0/", 1, true) ~= nil,
							"Sillon le lit dans son état : " .. (amebots.ville.etat(SILLON) or "?"))
						check(h.outils_de(SILLON).ville ~= nil and h.outils_de(ARCHI).paver ~= nil, "les outils de la ville sont là")
						local f = io.open(core.get_worldpath() .. "/ville.json", "w")
						if f then f:write(core.write_json(v)) f:close() end
						tape("itest_admin", "/amebots pause tous")
						next_step()
					end)
			end)
	end)
end)

-- Partie 14 : la gare, la station de télésiège et l'atelier, avec leurs vrais mods. Partie 15 : les mêmes, puis tout
-- le reste de la ville. Partie 16 : les équipements de Treuil.
if h.metiers then
	local fichier = h.equipements and "/ville_equipements.lua" or h.entiere and "/ville_entiere.lua"
		or "/ville_metiers.lua"
	assert(loadfile(core.get_modpath("amebots_itest") .. fichier))(h, { trouver = trouver, sain = sain,
		journal = journal, ville = function() return v end })
	return
end

-- Une rue, puis la place et sa fontaine.
local function paver(p, delai, suite)
	local n0 = journal(ARCHI)
	faire(ARCHI, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
		check(ok and dit:find("paver(" .. p.id .. ")", 1, true) ~= nil, "prise (" .. dit .. ")")
		local c = amebots.ville.centre(p)
		h.poser_corps(ARCHI, { x = c.x, y = c.y + 4, z = c.z })
		local t0 = os.time()
		faire(ARCHI, "paver", { parcelle = p.id }, delai, function(ok2, dit2)
			local n, dehors = changes(ARCHI, n0, p)
			check(ok2 and p.etat == "finie", ("%s en %d s (%s)"):format(amebots.ville.dire(p), os.time() - t0, dit2))
			check(dehors == 0 and n > 100, ("%d blocs changés, %d hors de la parcelle"):format(n, dehors))
			check(amebots.zones.zone_de_travail(ARCHI, c) == nil, "finie : elle n'y touche plus")
			suite()
		end)
	end)
end

step("ville : une rue qui grimpe", function(next_step)
	tape("itest_admin", "/amebots reprendre Archi")
	-- la plus pentue des rues de moins de 60 blocs (la Grand-Rue en fait 94 : cinq minutes), quel que soit son quartier :
	-- l'ordre des quartiers a son essai simulé
	local p
	for _, q in ipairs(v.parcelles) do
		if q.fonction == "rue" and v.rues[q.rue].n <= 60 and (not p or q.haut - q.bas > p.haut - p.bas) then p = q end
	end
	local libres = amebots.ville.libres
	amebots.ville.libres = function() return {} end
	core.after(2, function() amebots.ville.libres = libres end)
	local r = v.rues[p.rue]
	paver(p, 240, function()
		-- asphalte et marquages de streets, dessus et dessous ; la montée en dalles, jamais en pente
		local axe, trous, dalles, marches, lampes, autres = 0, 0, 0, 0, 0, {}
		core.load_area({ x = p.x0, y = v.bas - 2, z = p.z0 }, { x = p.x1, y = v.haut + 10, z = p.z1 }) -- l'autre bout dort
		for s = 1, r.n do
			local x, z = r.axe == "x" and r.u0 + s or r.c, r.axe == "x" and r.c or r.u0 + s
			local y = r.niveaux[s]
			local bas, haut = noeud(x, y, z), noeud(x, y + 1, z)
			if haut:find("^streets:slab_") then dalles = dalles + 1 elseif haut ~= "air" then trous = trous + 1 end
			if (bas .. haut):find("mark_dashed_white_center_line", 1, true) then axe = axe + 1 end
			if bas ~= "streets:asphalt" and not bas:find("^streets:mark_.*_on_asphalt$") then trous = trous + 1 end
			if s > 1 and y ~= r.niveaux[s - 1] then marches = marches + 1 end
			if noeud(x, y + 3, z) ~= "air" then trous = trous + 1 end -- on y passe la tête haute
		end
		for _, q in ipairs(core.find_nodes_in_area({ x = p.x0, y = v.bas, z = p.z0 }, { x = p.x1, y = v.haut + 8, z = p.z1 },
			{ "group:streets_light", "group:bigpole" })) do
			if core.get_item_group(core.get_node(q).name, "streets_light") > 0 then lampes = lampes + 1 end
		end
		for nom in pairs(core.registered_nodes) do
			if nom:find("slope", 1, true) and #core.find_nodes_in_area({ x = p.x0, y = v.bas, z = p.z0 }, { x = p.x1,
				y = v.haut + 3, z = p.z1 }, { nom }) > 0 then autres[#autres + 1] = nom end
		end
		check(trous == 0 and axe > r.n / 2, ("%d pas d'asphalte, %d marqués dans l'axe, %d trous ou obstacles"):format(r.n,
			axe, trous))
		check(marches > 0 and dalles >= 3 * marches and #autres == 0, ("%d marche(s) en %d dalles, aucune pente %s"):format(
			marches, dalles, table.concat(autres, " ")))
		check(lampes >= 2, ("%d lampadaires de streets"):format(lampes))
		-- on la parcourt à pied, d'un bout à l'autre
		local function bout(s)
			return { x = r.axe == "x" and r.u0 + s or r.c, y = r.niveaux[s] + 1, z = r.axe == "x" and r.c or r.u0 + s }
		end
		check(amebots.deplacement.chemin(PIOCHE, bout(2), bout(math.min(r.n - 1, 60)), "marche") ~= nil,
			"Pioche la parcourt à pied")
		-- un véhicule bas (il ne franchit que 0,3 bloc ; ceux d'automobiles, le double) la monte d'une traite
		local cap = r.axe == "x" and { x = 5, y = 0, z = 0 } or { x = 0, y = 0, z = 5 }
		local depart = bout(4)
		local auto = core.add_entity({ x = depart.x, y = depart.y + 0.1, z = depart.z }, "amebots_itest:auto")
		if auto then auto:set_velocity(cap) end
		local but, arrivee, arret = bout(r.n - 3), nil, 0
		wait_for(function()
			local q = auto and auto:get_pos()
			if not q then return true end
			local vite = auto:get_velocity()
			if vector.length({ x = vite.x, y = 0, z = vite.z }) < 1 then arret = arret + 1 end
			auto:set_velocity({ x = cap.x, y = vite.y, z = cap.z })
			arrivee = (r.axe == "x" and q.x >= but.x or r.axe == "z" and q.z >= but.z) and q or nil
			return arrivee ~= nil or arret > 20
		end, 40, function()
		check(arrivee ~= nil and arret == 0, ("un véhicule monte la rue de y = %d à %s, sans buter (%d)"):format(depart.y,
			arrivee and ("y = %.1f"):format(arrivee.y) or "rien du tout", arret))
		if auto then auto:remove() end
		h.exporter("ville_rue", { x = p.x0, y = v.bas - 1, z = p.z0 - 3 }, { x = p.x1, y = v.haut + 10, z = p.z1 + 3 })
		sain("la rue")
		next_step()
		end)
	end)
end)

-- Suites automatiques (SPEC §4.6) : elle prend une rue ; le reste se fait sans une seule question au modèle.
step("ville : suites automatiques", function(next_step)
	tape("itest_admin", "/amebots reprendre Archi")
	local cfg, p = amebots.cfg, nil
	for _, q in ipairs(v.parcelles) do
		if q.fonction == "rue" and q.etat == "libre" and (not p or v.rues[q.rue].n < v.rues[p.rue].n) then p = q end
	end
	cfg.suites, cfg.pause = 1, 5
	local vues, declencher = {}, amebots.esprit.declencher
	amebots.esprit.declencher = function(bot, prio, texte, meta)
		if bot == ARCHI then vues[#vues + 1] = texte end
		return declencher(bot, prio, texte, meta)
	end
	local c = amebots.ville.centre(p)
	h.poser_corps(ARCHI, { x = c.x, y = c.y + 4, z = c.z })
	local d = { pensee = "ITEST", dire = "", a = "", memoire = "", action = { outil = "ville", args = {
		operation = "prendre", parcelle = p.id } } }
	core.after(2, function()
		amebots.esprit.executer(ARCHI, d, amebots.journal.noter(ARCHI, { t = os.time(), evenements = { "ITEST" } }), {})
		wait_for(function() return p.etat == "finie" end, 240, function()
			check(p.etat == "finie", ("une rue prise, pavée et finie d'une traite (%s)"):format(amebots.ville.dire(p)))
			check(#vues == 0, "sans rien demander au modèle " .. (vues[1] or ""))
			local f = amebots.esprit.file
			local n = #f.appels
			wait_for(function() return f.attente[ARCHI] ~= nil or #f.appels > n end, 20, function(vrai)
				check(vrai, "sa pause finie, la question lui revient")
				local e = amebots.journal.derniers(ARCHI, 3)
				local suite
				for _, x in ipairs(e) do suite = suite or x.suite and x.decision.action.outil end
				check(suite == "paver", "la suite est au journal de décisions")
				amebots.esprit.declencher = declencher
				cfg.suites = 0
				next_step()
			end)
		end)
	end)
end)

step("ville : la place", function(next_step)
	tape("itest_admin", "/amebots reprendre Archi")
	local p = trouver("place")
	paver(p, 240, function()
		local eau = #core.find_nodes_in_area({ x = p.x0, y = p.niveau, z = p.z0 }, { x = p.x1, y = p.niveau + 6, z = p.z1 },
			{ "group:water" })
		check(eau > 4, ("la fontaine coule au milieu (%d cases d'eau)"):format(eau))
		local lampes = #core.find_nodes_in_area({ x = p.x0, y = p.niveau, z = p.z0 },
			{ x = p.x1, y = p.niveau + 6, z = p.z1 }, { "group:streets_light" })
		check(lampes == 4, ("%d lanternes de streets"):format(lampes))
		h.exporter("ville_place", { x = p.x0 - 1, y = p.niveau - 2, z = p.z0 - 1 }, { x = p.x1 + 1, y = p.niveau + 12,
			z = p.z1 + 1 })
		sain("la place")
		next_step()
	end)
end)

-- Une maison conçue par le modèle, sur sa parcelle : façade sur rue, pas un bloc chez les voisins.
step("ville : une maison", function(next_step)
	tape("itest_admin", "/amebots reprendre Archi")
	local p = trouver("maison")
	faire(ARCHI, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
		check(ok, "prise (" .. dit .. ")")
		local lieu = "parcelle:" .. p.id
		faire(ARCHI, "concevoir_batiment", { brief = "une petite maison de mineur", lieu = lieu, largeur = 30,
			profondeur = 30 }, 60, function(ok2, dit2)
			check(ok2, "conçue pour sa parcelle (" .. dit2 .. ")")
			if not ok2 then return next_step() end
			local id = tonumber(dit2:match("n° (%d+)"))
			local c = amebots.ville.centre(p)
			h.poser_corps(ARCHI, { x = c.x, y = c.y + 8, z = c.z })
			local n0 = journal(ARCHI)
			faire(ARCHI, "construire_conception", { conception = id or 1, lieu = lieu }, 300, function(ok3, dit3)
				local n, dehors = changes(ARCHI, n0, p)
				check(ok3 and n > 200, "bâtie (" .. dit3 .. ")")
				check(dehors == 0, ("%d blocs, %d hors de la parcelle"):format(n, dehors))
				local ch = amebots.esprit.construction.chantiers()
				ch = ch[#ch]
				check(ch.orientation == p.facade and ch.parcelle == p.id, "façade côté rue : " .. tostring(ch.orientation))
				faire(ARCHI, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok4, dit4)
					check(ok4 and p.etat == "finie" and dit4:find("1/", 1, true) ~= nil, "finie (" .. dit4 .. ")")
					local garde = amebots.garde.verifier(ARCHI, "creuser", ch.origine)
					check(garde == false, "on n'y touche plus")
					h.exporter("ville_maison", { x = p.x0 - 1, y = p.niveau - 3, z = p.z0 - 1 }, { x = p.x1 + 1,
						y = p.niveau + 24, z = p.z1 + 1 })
					sain("la maison")
					next_step()
				end)
			end)
		end)
	end)
end)

step("ville : le champ de Sillon", function(next_step)
	tape("itest_admin", "/amebots reprendre Sillon")
	local p = trouver("ferme")
	-- un pré dégagé (la forêt : outil abattre, partie 6)
	local a, b = { x = p.x0 - 3, y = p.bas, z = p.z0 - 3 }, { x = p.x1 + 3, y = p.haut + 26, z = p.z1 + 3 }
	core.load_area(a, b)
	for _, q in ipairs(core.find_nodes_in_area(a, b, { "group:tree", "group:leaves", "default:snow", "default:apple" })) do
		core.remove_node(q)
	end
	-- et de la terre à labourer : le climat du test y met parfois de la neige (Sillon refuserait, avec raison)
	for _, q in ipairs(core.find_nodes_in_area_under_air(a, b, { "group:soil", "default:stone" })) do
		core.set_node(q, { name = "default:dirt_with_grass" })
	end
	local inv = amebots.actions.inventaire.get(SILLON)
	inv:set_list("main", {})
	for _, o in ipairs({ "farming:hoe_steel", "bucket:bucket_water", "bucket:bucket_water", "default:dirt 99" }) do
		inv:add_item("main", ItemStack(o))
	end
	amebots.actions.inventaire.sauver(SILLON)
	faire(SILLON, "amenager_champ", { lieu = "parcelle:" .. p.id, largeur = 7, profondeur = 5 }, 5, function(sans, dit0)
		check(not sans, "sans l'avoir prise : refus (" .. dit0 .. ")")
		faire(SILLON, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
			check(ok, "prise (" .. dit .. ")")
			h.poser_corps(SILLON, amebots.ville.centre(p))
			local n0 = journal(SILLON)
			faire(SILLON, "ville", { operation = "terminer", parcelle = p.id }, 5, function(trop_tot)
				check(not trop_tot, "rien de fait : elle n'est pas finie")
				local champ = { lieu = "parcelle:" .. p.id, largeur = 7, profondeur = 5 }
				core.after(3, function() faire(SILLON, "amenager_champ", champ, 120,
					function(ok2, dit2)
						local n, dehors = changes(SILLON, n0, p)
						check(ok2, "son champ (" .. dit2 .. ")")
						check(n > 20 and dehors == 0, ("%d blocs, %d hors de la parcelle"):format(n, dehors))
						faire(SILLON, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok3, dit3)
							check(ok3, "finie (" .. dit3 .. ")")
							check(amebots.zones.zone_de_travail(SILLON, amebots.ville.centre(p)) ~= nil, "il pourra y récolter")
							sain("le champ")
							next_step()
						end)
					end) end)
			end)
		end)
	end)
end)

step("ville : la mine", function(next_step)
	tape("itest_admin", "/amebots reprendre Pioche")
	local p = trouver("entree_mine")
	local inv = amebots.actions.inventaire.get(PIOCHE)
	inv:set_list("main", {})
	for _, o in ipairs({ "default:pick_steel", "default:shovel_steel", "default:torch 40", "default:cobble 99" }) do
		inv:add_item("main", ItemStack(o))
	end
	amebots.actions.inventaire.sauver(PIOCHE)
	faire(PIOCHE, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
		check(ok, "prise (" .. dit .. ")")
		local c = amebots.ville.centre(p)
		h.poser_corps(PIOCHE, c)
		core.after(1, function()
			faire(PIOCHE, "descendre", { profondeur = c.y - 14, type = "colimacon" }, 200, function(ok2, dit2)
				local q = h.pos_de(PIOCHE)
				check(ok2 and q.y < c.y - 12, ("au fond, y = %d (%s)"):format(q.y, dit2))
				faire(PIOCHE, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok3, dit3)
					check(ok3, "finie (" .. dit3 .. ")")
					-- la galerie part sous la ville ; vers le haut, non
					local z = amebots.zones.zones()[tostring(p.zone)]
					local dir = z.p2.x - p.x1 > p.x0 - z.p1.x and "est" or "ouest"
					local n0 = journal(PIOCHE)
					faire(PIOCHE, "creuser_galerie", { direction = dir, longueur = 14 }, 200, function(ok4, dit4)
						local n = changes(PIOCHE, n0, p)
						check(ok4 and n > 10, ("galerie sous la ville, vers l'%s, %d blocs (%s)"):format(dir, n, dit4))
						-- au ras du sol, à trois pas de sa parcelle, dans la ville et dans la zone de sa mine
						local mx, mz, haut = math.floor((p.x0 + p.x1) / 2), math.floor((p.z0 + p.z1) / 2), nil
						for _, c3 in ipairs({ { p.x1 + 3, mz }, { p.x0 - 3, mz }, { mx, p.z1 + 3 }, { mx, p.z0 - 3 } }) do
							if c3[1] >= math.max(v.x0, z.p1.x) and c3[1] <= math.min(v.x0 + v.cote - 1, z.p2.x)
									and c3[2] >= math.max(v.z0, z.p1.z) and c3[2] <= math.min(v.z0 + v.cote - 1, z.p2.z) then
								haut = { x = c3[1], y = p.niveau, z = c3[2] }
							end
						end
						core.load_area(haut)
						local garde, raison = amebots.garde.verifier(PIOCHE, "creuser", haut)
						check(garde == false and h.plain(tostring(raison)):find("sous la ville", 1, true) ~= nil,
							("jamais au ras du sol en %s : %s"):format(core.pos_to_string(haut), h.plain(tostring(raison))))
						sain("la mine")
						next_step()
					end)
				end)
			end)
		end)
	end)
end)

-- Décisions hostiles : la ville n'ouvre aucun droit, à personne.
step("ville : non-violation", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	local maison, champ = trouver("maison"), trouver("ferme")
	local c = amebots.ville.centre(maison)
	core.load_area(vector.subtract(c, 4), vector.add(c, 4))
	local dessous = { x = c.x, y = c.y - 1, z = c.z }
	local la = noeud(dessous.x, dessous.y, dessous.z)
	for _, bot in ipairs({ ARCHI, PIOCHE }) do
		local ok, raison = amebots.garde.verifier(bot, "creuser", dessous)
		check(ok == false, bot .. " creuse en ville sans parcelle : refus (" .. h.plain(tostring(raison)) .. ")")
	end
	local function refuse(bot, outil, args, quoi, suite)
		faire(bot, outil, args, 20, function(ok, dit)
			check(not ok, quoi .. " (" .. dit .. ")")
			suite()
		end)
	end
	local function zone(type) return { type = type, lieu = LIEU, largeur = 8, profondeur = 8 } end
	refuse(INGE, "ouvrir_zone", zone("atelier"), "Inge n'ouvre pas de zone", function()
	refuse(ARCHI, "ouvrir_zone", zone("chantier"), "Archi non plus", function()
	refuse(ARCHI, "ville", { operation = "prendre", parcelle = champ.id }, "la ferme est à Sillon", function()
	refuse(ARCHI, "ville", { operation = "prendre", parcelle = 199 }, "parcelle inventée", function()
	refuse(ARCHI, "paver", { parcelle = trouver("rue").id }, "paver sans tenir la rue", function()
	refuse(ARCHI, "construire_plan", { plan = "maison", style = "rustique", largeur = 7, profondeur = 7,
		lieu = "parcelle:" .. maison.id }, "bâtir sans tenir la parcelle", function()
	refuse(PIOCHE, "ouvrir_zone", zone("mine"), "une mine au milieu", function()
	refuse(ARCHI, "fermer_zone", { zone = v.zone }, "fermer la ville", function()
		local non = amebots.zones.refus_ouverture(amebots.fiches.par_nom[ARCHI], "route", { x = 100, y = 4, z = -3 },
			{ x = 130, y = 20, z = 3 })
		check(non ~= nil and h.plain(non):find("passerait dans la ville", 1, true) ~= nil, "une route en travers : "
			.. h.plain(tostring(non)))
		check(noeud(dessous.x, dessous.y, dessous.z) == la, "rien n'a bougé")
		-- l'administratrice a le dernier mot
		check(tape("itest_confiance", "/amebots ville"):find("Bourg-ITEST", 1, true) ~= nil, "un joueur de confiance regarde")
		check(tape("itest_confiance", "/amebots ville abandonner"):find("administratrice", 1, true) ~= nil,
			"sans rien décider")
		check(tape("itest_admin", "/amebots ville suspendre"):find("suspendue", 1, true) ~= nil, "suspendue")
		refuse(SILLON, "ville", { operation = "prendre", parcelle = champ.id }, "suspendue : plus rien à prendre", function()
			tape("itest_admin", "/amebots ville reprendre")
			faire(SILLON, "ville", { operation = "prendre", parcelle = champ.id }, 5, function(ok, dit)
				check(ok, "elle reprend (" .. dit .. ")")
				-- la Reine ferme sa parcelle : il ne la reprend pas de lui-même
				tape("itest_admin", "/amebots zone fermer " .. tostring(champ.zone))
				local p, non2 = amebots.ville.prendre(SILLON, champ.id)
				check(p == nil and h.plain(tostring(non2)):find("la Reine l'a fermée", 1, true) ~= nil,
					"parcelle fermée par la Reine : " .. h.plain(tostring(non2)))
				local rouvrir = "/amebots ville rouvrir " .. champ.id
				check(tape("itest_confiance", rouvrir):find("administratrice", 1, true) ~= nil and champ.etat == "fermee",
					"un joueur de confiance ne la rouvre pas")
				check(tape("itest_admin", rouvrir):find("de nouveau libre", 1, true) ~= nil and champ.etat == "libre",
					"elle la rouvre")
				check(tape("itest_admin", "/amebots ville abandonner"):find("démoli", 1, true) ~= nil, "abandonnée")
				check(amebots.ville.courante() == nil and amebots.zones.zones()[tostring(v.zone)] ~= nil,
					"figée : sa zone reste, personne ne bâtira dessus")
				check(h.outils_de(ARCHI).concevoir_ville ~= nil, "Archi peut en fonder une autre, ailleurs")
				sain("non-violation")
				next_step()
			end)
		end)
	end) end) end) end) end) end) end) end)
end)
