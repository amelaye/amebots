-- Partie 12 : le nouvel Archi dans le vrai moteur (2026-12-24), avec les mods de décor et ceux d'Inge
-- (tools/mods_deco.sh, tools/mods_inge.sh) : un bâtiment taillé dans moreblocks, le regard sur l'ouvrage, une usine
-- autour de vraies machines, un voyage. h : les aides de init.lua.
local h = ...
local check, step, wait_for, tape, faire = h.check, h.step, h.wait_for, h.tape, h.faire
local ARCHI, INGE = h.ARCHI, h.INGE
local CHANTIER = { x = -31, y = 9, z = -31 }
local ATELIER = { x = 25, y = 9, z = -30 }

-- Terrain nu : le test a sa clairière (arbres et neige retirés).
local function clairiere(c, r)
	core.load_area(vector.subtract(c, { x = r, y = 0, z = r }), vector.add(c, { x = r, y = 26, z = r }))
	for x = c.x - r, c.x + r do for z = c.z - r, c.z + r do for y = 9, 34 do
		if core.get_node({ x = x, y = y, z = z }).name ~= "air" then core.remove_node({ x = x, y = y, z = z }) end
	end end end
end

local PROGRAMME = { nom = "Maison ITEST", ambiance = "steampunk", interieur = "un atelier d'essai",
	volumes = { { largeur = 11, profondeur = 9, etages = 2, facade = "travees", fenetres = "arc",
		toit = { type = "croupe", debord = 1 }, ouvertures = { { facade = "sud", type = "porte" } } },
		{ x = 0, z = -7, largeur = 5, profondeur = 5, etages = 1, facade = "travees",
			toit = { type = "deux_pans", sens = "z", debord = 1 }, ouvertures = { { facade = "sud", type = "fenetres" } } } },
	ornements = { { type = "lucarnes", facade = "nord" }, { type = "cheminee", facade = "est" } },
	abords = { { type = "lanternes", cote = "sud" } } }

step("archi : place nette et zones", function(next_step)
	for _, z in pairs(table.copy(amebots.zones.zones())) do
		if z.type ~= "base" then amebots.zones.fermer(z.id) end
	end
	tape("itest_admin", "/amebots pause tous")
	tape("itest_admin", "/amebots reprendre Archi")
	tape("itest_admin", "/amebots reprendre Inge")
	clairiere(CHANTIER, 14)
	clairiere(ATELIER, 15)
	check(tape("itest_admin", "/amebots zone ouvrir Archi chantier -46,5,-46 -15,36,-15"):find("ouverte", 1, true) ~= nil,
		"chantier d'Archi")
	check(tape("itest_admin", "/amebots zone ouvrir Inge atelier 10,5,-46 41,36,-15"):find("ouverte", 1, true) ~= nil,
		"atelier d'Inge, haut comme un chantier")
	core.after(1, next_step)
end)

-- Rien ne fige le serveur : le premier catalogue (tout le registre) et la première photo se comptent en millisecondes.
step("archi : place nette, sans à-coup", function(next_step)
	local function duree(f)
		local t = core.get_us_time()
		local r = f()
		return (core.get_us_time() - t) / 1000, r
	end
	local ms = duree(function() return amebots.esprit.conception.disponible() end)
	check(ms < 400, ("catalogue de tout le registre : %d ms"):format(ms))
	local noeuds
	ms, noeuds = duree(function()
		return amebots.oeil.lire_zone({ x = -20, y = 0, z = -20 }, { x = 20, y = 30, z = 20 })
	end)
	check(ms < 200, ("lire 40 × 30 × 40 : %d ms"):format(ms))
	local pire, n, pas = 0, 0, amebots.oeil.pas
	amebots.oeil.pas = function()
		local d = duree(pas)
		pire, n = math.max(pire, d), n + 1
	end
	amebots.oeil.photographier(noeuds, { azimut = 38, hauteur = 24 }, function(png)
		amebots.oeil.pas = pas
		check(png ~= nil, ("une photo en %d pas"):format(n))
		core.after(0, function()
			check(pire < 400, ("le plus long pas de la photo : %d ms"):format(pire))
			next_step()
		end)
	end)
end)

step("archi : bâtiment taillé dans moreblocks", function(next_step)
	h.poser_corps(ARCHI, { x = CHANTIER.x, y = 9.5, z = CHANTIER.z })
	local c = amebots.esprit.conception.carnet(ARCHI)
	c.conceptions["900"] = { id = 900, nom = PROGRAMME.nom, brief = "essai", programme = PROGRAMME, note = 10,
		largeur = 13, profondeur = 17, t = os.time() }
	amebots.stockage:set_string("carnet:" .. ARCHI, core.write_json(c))
	local debut = os.time()
	faire(ARCHI, "construire_conception", { conception = 900, lieu = CHANTIER, orientation = "est" }, 420,
		function(ok, dit)
		check(ok and dit:find("0 sautés", 1, true) ~= nil, ("bâti en %d s (%s)"):format(os.time() - debut, dit))
		local liste = (core.parse_json(amebots.stockage:get_string("chantiers")) or {}).liste or {}
		local ch
		for _, x in pairs(liste) do if x.style == PROGRAMME.nom then ch = x end end
		if not ch then check(false, "chantier enregistré") return next_step() end
		-- chaque coupe est la bonne, dans le bon sens ; plus une motte de terre ; rien sous l'avant-toit
		local plan, palette = amebots.esprit.conception.plan_et_palette(ch)
		local orienter = dofile(amebots.modpath .. "/plans/orienter.lua")
		local poses, faux, tailles, colonnes = orienter.compiler(plan, palette, ch.origine, "est"), 0, 0, {}
		for _, n in ipairs(poses) do
			local la = core.get_node(n.pos)
			if n.role:find("@", 1, true) then
				tailles = tailles + 1
				if la.name ~= n.nom or la.param2 ~= n.param2 then faux = faux + 1 end
			end
			local k = n.pos.x .. "," .. n.pos.z
			colonnes[k] = math.min(colonnes[k] or 99, n.pos.y)
		end
		check(tailles > 300 and faux == 0, ("%d coupes de moreblocks, %d de travers"):format(tailles, faux))
		local mottes, murs = 0, 0
		for k, bas in pairs(colonnes) do
			local x, z = k:match("(-?%d+),(-?%d+)")
			for y = ch.origine.y, 34 do
				if core.get_node({ x = x, y = y, z = z }).name == "default:dirt" then mottes = mottes + 1 end
			end
			if bas > ch.origine.y then
				for y = ch.origine.y, bas - 1 do
					if core.get_node({ x = x, y = y, z = z }).name ~= "air" then murs = murs + 1 end
				end
			end
		end
		check(mottes == 0, ("étais de terre tous repris (%d restent)"):format(mottes))
		check(murs == 0, ("rien ne monte sous l'avant-toit (%d blocs)"):format(murs))
		h.exporter("maison_archi", vector.subtract(ch.emprise[1], { x = 1, y = 1, z = 1 }), vector.add(ch.emprise[2], 1))
		next_step()
	end)
end)

step("archi : le regard sur son ouvrage", function(next_step)
	-- la photo du moteur, gardée pour qu'on la voie
	local o = amebots.oeil
	o.photographier(o.lire_zone(vector.subtract(CHANTIER, { x = 12, y = 2, z = 12 }), vector.add(CHANTIER,
		{ x = 12, y = 22, z = 12 })), { azimut = 128, hauteur = 26 }, function(png, raison)
			check(png ~= nil and png:sub(2, 4) == "PNG", "photo prise dans le moteur (" .. tostring(raison) .. ")")
			local f = png and io.open(core.get_worldpath() .. "/photo_archi.png", "wb")
			if f then f:write(png) f:close() end
		end)
	check(o.couleur("default:brick") ~= nil,
		"textures des mods lisibles : la brique est " .. tostring(o.couleur("default:brick")))
	wait_for(function()
		local c = amebots.esprit.conception.carnet(ARCHI).conceptions["900"]
		return #o.travaux == 0 and c and c.note ~= 10
	end, 40, function(ok)
		local c = amebots.esprit.conception.carnet(ARCHI).conceptions["900"] or {}
		check(ok and c.note == 13, ("le recul après le chantier a noté la conception (%s/20)"):format(tostring(c.note)))
		local vu
		for _, e in ipairs(amebots.journal.derniers(ARCHI, 10)) do if e.sorte == "regard" then vu = e end end
		check(vu ~= nil and vu.images == 1, "un regard au journal, avec son image")
		-- Inge, dont le modèle ne lit pas les images, voit par un autre
		faire(INGE, "regarder", { lieu = CHANTIER, question = "la maison d'Archi" }, 30, function(ok2, dit)
			check(ok2 and dit:find("ITEST une maison", 1, true) ~= nil, "Inge regarde par l'œil commun (" .. dit .. ")")
			next_step()
		end)
	end)
end)

step("archi : une usine autour des machines d'Inge", function(next_step)
	h.poser_corps(INGE, { x = ATELIER.x, y = 9.5, z = ATELIER.z })
	local inv = amebots.actions.inventaire.get(INGE)
	inv:set_list("main", {})
	for _, o in ipairs({ "technic:lv_generator 2", "technic:lv_electric_furnace", "technic:lv_battery_box0",
			"technic:switching_station", "technic:lv_cable 60" }) do inv:add_item("main", ItemStack(o)) end
	amebots.actions.inventaire.sauver(INGE)
	local c = amebots.esprit.ateliers.carnet(INGE)
	c.suivant, c.liste["1"] = 2, { id = 1, nom = "Forge ITEST", lieu = ATELIER, programme = { nom = "Forge ITEST",
		elements = { { id = "g1", machine = "generateur", x = -4, z = 0 }, { id = "g2", machine = "generateur", x = -4,
			z = 4 },
			{ id = "four", machine = "four_electrique", x = 1, z = 0 }, { id = "bat", machine = "batterie", x = 4, z = 4 } },
		liaisons = { { de = "g1", a = "four", type = "cable_lv" }, { de = "g2", a = "four", type = "cable_lv" },
			{ de = "g1", a = "bat", type = "cable_lv" } } } }
	amebots.stockage:set_string("installations:" .. INGE, core.write_json(c))
	faire(INGE, "construire_installation", { installation = 1 }, 90, function(ok, dit)
		check(ok and dit:find("demandé à Archi", 1, true) ~= nil, "installation montée, murs commandés (" .. dit .. ")")
		local cmd
		for _, x in ipairs(amebots.collab.tableau().liste) do if x.pour == ARCHI and x.de == INGE then cmd = x end end
		if not cmd then check(false, "commande de travaux à Archi") return next_step() end
		local function machines()
			local t = {}
			for _, m in ipairs(amebots.machines.dans(vector.subtract(ATELIER, 16), vector.add(ATELIER, 16), INGE)) do
				t[#t + 1] = m.role .. core.pos_to_string(m.pos)
			end
			local cables = core.find_nodes_in_area(vector.subtract(ATELIER, 16), vector.add(ATELIER, 16), { "technic:lv_cable" })
			return table.concat(t, " ") .. " " .. #cables
		end
		local avant = machines()
		faire(ARCHI, "batir_enceinte", { lieu = "installation:1", modele = "steampunk" }, 5, function(sans)
			check(not sans, "sans avoir accepté, elle n'est pas chez elle : refus")
			faire(ARCHI, "repondre_commande", { id = cmd.id, accepte = true }, 5, function(ok2, dit2)
				check(ok2, "Archi accepte (" .. dit2 .. ")")
				h.poser_corps(ARCHI, { x = ATELIER.x, y = 14, z = ATELIER.z - 12 })
				local debut = os.time()
				faire(ARCHI, "batir_enceinte", { lieu = "installation:1", modele = "steampunk", portail = "sud" }, 480,
					function(ok3, dit3)
						check(ok3, ("usine bâtie en %d s (%s)"):format(os.time() - debut, dit3))
						check(machines() == avant, "les machines et les câbles d'Inge n'ont pas bougé")
						check(amebots.collab.commande(cmd.id).statut == "livree", "la commande est finie avec les murs")
						check(amebots.deplacement.chemin(INGE, { x = ATELIER.x, y = 9.5, z = -44 }, { x = ATELIER.x, y = 9,
							z = ATELIER.z - 3 },
							"marche") ~= nil, "Inge entre à pied par le portail")
						h.exporter("usine_archi", { x = 10, y = 8, z = -46 }, { x = 41, y = 36, z = -15 })
						check((amebots.e.bots[ARCHI] or {}).quarantaine == nil, "la sentinelle n'a rien à redire")
						next_step()
					end)
			end)
		end)
	end)
end)

-- Deux routes qui se croisent (streets), puis les feux du carrefour par Inge (ltc4000e).
step("archi : routes, carrefour et feux", function(next_step)
	core.emerge_area({ x = -14, y = 0, z = -106 }, { x = 46, y = 40, z = -72 }, function(_, _, reste)
	if reste > 0 then return end
	for _, z in pairs(table.copy(amebots.zones.zones())) do if z.type ~= "base" then amebots.zones.fermer(z.id) end end
	for x = -14, 46 do for z = -106, -72 do for y = 9, 30 do
		if core.get_node({ x = x, y = y, z = z }).name ~= "air" then core.remove_node({ x = x, y = y, z = z }) end
	end end end
	-- une butte à franchir
	for x = 26, 40 do for z = -106, -72 do core.set_node({ x = x, y = 9, z = z }, { name = "default:dirt_with_grass" })
		end end
	h.poser_corps(ARCHI, { x = 0, y = 12, z = -94 })
	faire(ARCHI, "tracer_route", { nom = "Grand-Rue", de = { x = -8, y = 9, z = -90 }, vers = { x = 42, y = 9, z = -90 },
		type = "rue" }, 300, function(ok, dit)
		check(ok and not dit:find("sautées", 1, true), "la Grand-Rue (" .. dit .. ")")
		check(core.get_node({ x = 0, y = 8, z = -90 }).name == "streets:mark_dashed_white_center_line_on_asphalt"
			and core.get_node({ x = 0, y = 8, z = -90 }).param2 == 1, "un axe pointillé, dans le sens de la route")
		local rampes = core.find_nodes_in_area({ x = -8, y = 8, z = -92 }, { x = 42, y = 12, z = -88 }, { "group:asphalt" })
		local pentes, tailles, n = 0, {}, 0
		for _, p in ipairs(rampes) do
			local nom = core.get_node(p).name
			if nom:find("slope", 1, true) then pentes = pentes + 1 end
			local taille = nom:match("^streets:slab_.*asphalt(_?%w*)$")
			if taille and not tailles[taille] then tailles[taille], n = true, n + 1 end
		end
		check(pentes == 0 and n >= 5, ("elle monte la butte en dalles de %d épaisseurs, sans une pente (%d)"):format(n,
			pentes))
		faire(ARCHI, "tracer_route", { nom = "Rue du Puits", de = { x = 12, y = 9, z = -102 }, vers = { x = 12, y = 9,
			z = -78 },
			type = "rue" }, 300, function(ok2, dit2)
			check(ok2 and dit2:find("feux du carrefour 1 commandés", 1, true) ~= nil, "la seconde croise, et commande les feux ("
				.. dit2 .. ")")
			check(core.get_node({ x = 12, y = 8, z = -90 }).name == "streets:asphalt", "au milieu du carrefour, chaussée nue")
			local cmd
			for _, x in ipairs(amebots.collab.tableau().liste) do
				if x.pour == INGE and x.lieu == "carrefour:1" then cmd = x end
			end
			local inv = amebots.actions.inventaire.get(INGE)
			inv:set_list("main", {})
			inv:add_item("main", "streets:trafficlight_top_off 4")
			inv:add_item("main", "ltc4000e:polemount")
			faire(INGE, "repondre_commande", { id = cmd and cmd.id or 0, accepte = true }, 5, function()
				h.poser_corps(INGE, { x = 12, y = 9.5, z = -96 })
				faire(INGE, "poser_feux", { carrefour = 1 }, 60, function(ok3, dit3)
					check(ok3, "Inge monte les feux (" .. dit3 .. ")")
					local function etat()
						local t = {}
						for _, p in ipairs(core.find_nodes_in_area({ x = 4, y = 8, z = -98 }, { x = 20, y = 16, z = -82 },
								{ "group:cracky" })) do
							local nom = core.get_node(p).name:match("^streets:trafficlight_top_(%a+)$")
							if nom then t[#t + 1] = core.get_meta(p):get_string("channel") .. "=" .. nom end
						end
						table.sort(t)
						return table.concat(t, " ")
					end
					-- un contrôleur ne compte que dans un bloc de carte éveillé : en jeu, par qui attend au feu ; ici, par nous
					-- (Inge, sa commande livrée, est déjà rentré chez lui : constaté le 2026-12-24)
					core.forceload_block({ x = 15, y = 10, z = -94 }, true)
					local vus, k = {}, 0
					wait_for(function()
						local e = etat()
						if not vus[e] then vus[e], k = true, k + 1 end
						return vus["a=green b=red c=green d=red"] and vus["a=red b=green c=red d=green"]
					end, 60, function(ok4)
						local t = {}
						for e in pairs(vus) do t[#t + 1] = e end
						check(ok4, "les feux passent d'un axe à l'autre (" .. table.concat(t, " | ") .. ")")
						check((amebots.collab.commande(cmd and cmd.id or 0) or {}).statut == "livree", "commande d'Archi finie")
						h.exporter("routes_archi", { x = -10, y = 7, z = -102 }, { x = 44, y = 16, z = -78 })
						next_step()
					end)
				end)
			end)
		end)
	end)
	end)
end)

-- Un terrain aplani à deux : Pioche creuse la bosse, Archi comble le creux.
step("archi : terrassement à plusieurs", function(next_step)
	for _, z in pairs(table.copy(amebots.zones.zones())) do if z.type ~= "base" then amebots.zones.fermer(z.id) end end
	local P = { x0 = -46, z0 = -106, x1 = -23, z1 = -95 }
	tape("itest_admin", "/amebots reprendre Pioche")
	core.after(3, core.emerge_area, { x = -48, y = 0, z = -110 }, { x = -18, y = 40, z = -90 }, function(_, _, reste)
		if reste > 0 then return end
		for x = P.x0 - 2, P.x1 + 2 do for z = P.z0 - 2, P.z1 + 2 do for y = 7, 30 do
			local sol = x < -34 and x >= P.x0 and z >= P.z0 and z <= P.z1 and 10 or x >= -34 and x <= P.x1 and z >= P.z0
				and z <= P.z1 and 7 or 8
			core.set_node({ x = x, y = y, z = z }, { name = y <= sol and "default:dirt" or "air" })
		end end end
		local dit = tape("itest_admin", "/amebots zone ouvrir Archi chantier -47,3,-107 -20,30,-92")
		check(dit:find("ouverte", 1, true) ~= nil, "terrain ouvert à Archi")
		local zone
		for _, z in pairs(amebots.zones.zones()) do if z.type == "chantier" then zone = z end end
		local t = amebots.esprit.terrassement
		check(h.outils_de(h.PIOCHE).pelleter == nil, "pas de terrain commun : pas d'outil pelleter")
		t.ouvrir({ nom = "l'essai", x0 = P.x0, z0 = P.z0, x1 = P.x1, z1 = P.z1, cible = 8, zone = zone.id, bot = ARCHI })
		local venus = table.concat(t.appeler(ARCHI, { zone = zone.id, nom = "l'essai" }), ", ")
		check(venus:find("Pioche", 1, true) ~= nil, "Pioche est appelé (" .. venus .. ")")
		amebots.actions.inventaire.get(h.PIOCHE):set_list("main", {})
		h.poser_corps(h.PIOCHE, { x = -36, y = 11.5, z = -100 })
		h.poser_corps(ARCHI, { x = -28, y = 12, z = -100 })
		local a, b
		faire(h.PIOCHE, "pelleter", {}, 240, function(...) a = { ... } end)
		faire(ARCHI, "pelleter", {}, 240, function(...) b = { ... } end)
		wait_for(function() return a and b end, 250, function()
			local function une(r) return r and r[1] and r[2]:find("1 parcelle", 1, true) ~= nil end
			check(une(a), "Pioche a creusé la bosse (" .. tostring(a and a[2]) .. ")")
			check(une(b), "Archi a comblé le creux (" .. tostring(b and b[2]) .. ")")
			local faux = 0
			core.load_area({ x = P.x0, y = 6, z = P.z0 }, { x = P.x1, y = 12, z = P.z1 })
			for x = P.x0, P.x1 do for z = P.z0, P.z1 do
				if core.get_node({ x = x, y = 8, z = z }).name == "air" or core.get_node({ x = x, y = 9, z = z }).name ~= "air" then
					faux = faux + 1
				end
			end end
			check(faux == 0 and t.reste() == nil, ("tout est plat (%d colonnes de travers)"):format(faux))
			next_step()
		end)
	end)
end)

-- Archi donne le ton d'un quartier : son bâtiment en prend les matériaux ; l'enclos de Sillon jure, elle le sait.
step("archi : cheffe de chantier", function(next_step)
	local SILLON, charte = h.SILLON, amebots.charte
	for _, z in pairs(table.copy(amebots.zones.zones())) do if z.type ~= "base" then amebots.zones.fermer(z.id) end end
	tape("itest_admin", "/amebots reprendre Sillon")
	core.after(3, function() -- le temps qu'il reprenne corps
	clairiere(CHANTIER, 14)
	clairiere(ATELIER, 12)
	h.poser_corps(ARCHI, { x = CHANTIER.x, y = 12, z = CHANTIER.z - 12 })
	h.poser_corps(SILLON, { x = ATELIER.x, y = 9.5, z = ATELIER.z })
	local o = h.outils_de(ARCHI)
	local r = o.donner_le_ton.executer(ARCHI, { nom = "Faubourg ITEST", lieu = { x = 0, y = 9, z = -30 }, rayon = 48,
		ambiance = "steampunk", intention = "des forges et des jardins" })
	check(r.ok, "Archi donne le ton (" .. h.plain(r.resume) .. ")")
	local c = charte.ici(CHANTIER)
	check(c ~= nil and core.registered_nodes[c.materiaux.base] ~= nil and core.registered_nodes[c.materiaux.cloture]
		~= nil, "la charte n'a que des blocs du serveur : " .. core.write_json(c and c.materiaux or {}))
	check(amebots.esprit.etat_texte(SILLON):find("Faubourg ITEST", 1, true) ~= nil, "Sillon la lit dans son état")
	tape("itest_admin", "/amebots zone ouvrir Archi chantier -46,5,-46 -15,36,-15")
	tape("itest_admin", "/amebots zone ouvrir Sillon ferme 12,5,-42 38,20,-18")
	faire(ARCHI, "construire_plan", { plan = "maison", style = "rustique", largeur = 7, profondeur = 7, etages = 1,
		lieu = CHANTIER, orientation = "sud" }, 200, function(ok, dit)
		check(ok, "une maison rustique dans le quartier (" .. dit .. ")")
		local a, b = vector.subtract(CHANTIER, { x = 8, y = 3, z = 8 }), vector.add(CHANTIER, { x = 8, y = 12, z = 8 })
		local function compte(n) return #core.find_nodes_in_area(a, b, { n }) end
		local pied, chaume = compte(c.materiaux.base), compte("farming:straw") + compte("moreblocks:slope_straw")
		check(pied > 8 and chaume > 8,
			("pied de mur du quartier (%d), et son toit de chaume à elle (%d)"):format(pied, chaume))
		local inv = amebots.actions.inventaire.get(SILLON)
		inv:set_list("main", {})
		inv:add_item("main", "default:fence_pine_wood 60")
		inv:add_item("main", "doors:gate_wood_closed")
		faire(SILLON, "construire_enclos", { lieu = ATELIER, largeur = 8, profondeur = 8, espece = "mouton" }, 90,
			function(ok2, dit2)
			check(ok2, "l'enclos de Sillon, avec ce qu'il a (" .. dit2 .. ")")
			local s
			wait_for(function()
				s = charte.suivi()[#charte.suivi()]
				return s and s.bot == SILLON and s.jure
			end, 40, function(ok3)
				check(ok3, "ses clôtures jurent, c'est noté (" .. tostring(s and s.jure) .. ")")
				local r2 = o.diriger.executer(ARCHI, { a = "Sillon", lieu = ATELIER,
					consigne = "remplace tes clôtures par celles du quartier" })
				local cmd = amebots.collab.tableau().liste[#amebots.collab.tableau().liste]
				check(r2.ok and cmd.chef and cmd.statut == "acceptee",
					"ordre accepté d'office (" .. h.plain(r2.resume) .. ")")
				local tour = o.tour_de_chantier.executer(ARCHI, { lieu = ATELIER })
				check(tour.ok and tour.resume:find("au lieu de", 1, true) ~= nil, "le tour de chantier : " .. tour.resume)
				wait_for(function()
					for _, e in ipairs(amebots.journal.derniers(ARCHI, 10)) do
						if (e.utilisateur or ""):find("et ça jure", 1, true) then return true end
					end
				end, 30, function(ok4)
					check(ok4, "Archi est appelée : l'événement est dans son prompt")
					inv:add_item("main", c.materiaux.cloture .. " 40")
					faire(SILLON, "construire_enclos", { lieu = "enclos:1", largeur = 8, profondeur = 8, espece = "mouton" }, 120,
						function(ok5, dit5)
						local jure = charte.ecarts(charte.compter(vector.subtract(ATELIER, 12), vector.add(ATELIER, 12)),
							c.materiaux, core.get_item_group)
						check(ok5 and #jure == 0, "Sillon refait sa clôture : plus rien ne jure (" .. dit5 .. ")")
						faire(SILLON, "livrer", { id = cmd.id }, 10, function(ok6, dit6)
							check(ok6 and cmd.statut == "livree", "l'ordre est fini (" .. dit6 .. ")")
							h.exporter("quartier_archi", { x = -44, y = 7, z = -44 }, { x = 38, y = 24, z = -16 })
							next_step()
						end)
					end)
				end)
			end)
		end)
	end)
	end)
end)

-- Une petite ville hors du territoire : une maison de l'administratrice, une de bob.
step("archi : voyage en ville", function(next_step)
	local V = { x = 200, y = 9, z = 0 }
	core.emerge_area({ x = 150, y = 0, z = -50 }, { x = 250, y = 40, z = 50 }, function(_, _, reste)
		if reste > 0 then return end
		amebots.cfg.lag_max = 60 -- bâtir la ville d'essai fige le serveur : la soupape de charge ferait attendre le regard
		for x = 165, 235 do for z = -35, 35 do for y = 9, 30 do
			if core.get_node({ x = x, y = y, z = z }).name ~= "air" then core.remove_node({ x = x, y = y, z = z }) end
		end end end
		local function maison(x0, z0, mur, toit)
			for x = x0, x0 + 9 do for z = z0, z0 + 9 do
				local bord = x == x0 or x == x0 + 9 or z == z0 or z == z0 + 9
				for y = 9, 15 do
					if bord then core.set_node({ x = x, y = y, z = z }, { name = y == 9 and "default:stonebrick" or y == 12
						and "default:glass" or mur }) end
				end
				core.set_node({ x = x, y = 16, z = z }, { name = toit })
			end end
		end
		maison(212, 6, "default:brick", "moreblocks:slope_junglewood")
		maison(178, 10, "default:sandstone_block", "default:copperblock")
		areas:add("itest_admin", "ville", { x = 190, y = 0, z = -30 }, { x = 235, y = 60, z = 35 }, nil)
		areas:add("bob", "chez bob", { x = 170, y = 0, z = 0 }, { x = 189, y = 60, z = 30 }, nil)
		areas:save()
		check(h.outils_de(INGE).voyager == nil, "Inge ne voyage pas")
		h.poser_corps(ARCHI, { x = 0, y = 9.5, z = 0 })
		local seule = h.outils_de(ARCHI).voyager.executer(ARCHI, { destination = "Ville ITEST" }, function() end,
			{ meta = {} })
		check(not seule.ok and amebots.voyage.visite(ARCHI) == nil,
			"d'elle-même, elle ne part pas : " .. h.plain(seule.resume))
		faire(ARCHI, "voyager", { destination = "Ville ITEST" }, 30, function(ok, dit)
			local p = h.pos_de(ARCHI)
			check(ok and vector.distance(p, V) < 12, ("téléportée (%s) en %s"):format(dit, core.pos_to_string(vector.round(p))))
			local ici = { x = math.floor(p.x) + 1, y = 10, z = math.floor(p.z) }
			local okg = amebots.garde.verifier(ARCHI, "placer", ici, "default:brick")
			check(okg == false and core.get_node(ici).name == "air", "là-bas, garde.lua refuse le moindre bloc")
			check(amebots.deplacement.mode(ARCHI, "noclip") == "noclip" and not amebots.deplacement.chemin(ARCHI, p,
				{ x = 183, y = 9, z = 4 }, "marche"), "elle n'entre pas chez bob")
			faire(ARCHI, "se_promener", {}, 60, function(ok2, dit2)
				local q = h.pos_de(ARCHI)
				check(ok2 and dit2:find("tu as étudié", 1, true) ~= nil, "une maison étudiée (" .. dit2:sub(1, 200) .. ")")
				check(vector.distance(q, p) > 3 and q.y < 12, "elle y est allée à pied : " .. core.pos_to_string(vector.round(q)))
				local cn = amebots.esprit.conception.carnet(ARCHI)
				local st = cn.styles["Ville ITEST 1"]
				check(st ~= nil and st.materiaux.mur == "default:brick" and st.materiaux.toit == "default:junglewood"
					and st.materiaux.base == "default:stonebrick",
						"son ambiance est au carnet : brique, toit de jungle, pied de pierre ("
					.. core.write_json(st and st.materiaux or {}) .. ")")
				faire(ARCHI, "rentrer", {}, 10, function(ok3)
					local r = h.pos_de(ARCHI)
					check(ok3 and amebots.presence.dans_territoire(r) and amebots.voyage.visite(ARCHI) == nil,
						"de retour à la base : " .. core.pos_to_string(vector.round(r)))
					next_step()
				end)
			end)
		end, { meta = { statut = "ADMIN" } })
	end)
end)
