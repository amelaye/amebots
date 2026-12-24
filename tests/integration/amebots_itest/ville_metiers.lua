-- Partie 14 : les métiers à machines dans la ville (J10b), avec les vrais advtrains, chair_lift et technic. Le Chef
-- trace sa ligne depuis la gare, Treuil son télésiège depuis la station, Inge monte ses machines dans l'atelier et
-- Archi les entoure d'une usine : chacun depuis sa parcelle, sans toucher à celle d'un autre. Chaque étape ne demande
-- que « ville : fonder » (AMEBOTS_ITEST_PARTIE=14 AMEBOTS_ITEST_SEUL="ville : fonder,métiers : la gare"). h : les
-- aides de init.lua ; o : celles de ville.lua.
local h, o = ...
local check, step, tape, faire = h.check, h.step, h.tape, h.faire
local ARCHI, INGE, CHEF, TREUIL = h.ARCHI, h.INGE, "AmeBot-Cheminot1", "AmeBot-Inge2"
local inv = amebots.actions.inventaire

local VERS = { nord = { x = 0, z = 1 }, sud = { x = 0, z = -1 }, est = { x = 1, z = 0 }, ouest = { x = -1, z = 0 } }

local function garnir(bot, besoins)
	inv.get(bot):set_size("main", 64) -- une voie entière tient mal dans un sac : ce n'est pas ce qu'on vérifie
	for n, k in pairs(besoins) do
		while k > 0 do
			inv.get(bot):add_item("main", ItemStack(n .. " " .. math.min(k, 99)))
			k = k - 99
		end
	end
	inv.sauver(bot)
end

local function degager(a, b)
	core.load_area(a, b)
	for _, q in ipairs(core.find_nodes_in_area(a, b, { "group:tree", "group:leaves", "group:flora", "default:snow",
		"default:apple" })) do core.remove_node(q) end
end

-- De la parcelle p, `loin` blocs vers le dehors : le but, et la bande où passera la voie ou le câble, dégagée et
-- éveillée.
local function dehors(p, loin, suite)
	local c, d = amebots.ville.centre(p), VERS[p.sortie]
	local but = { x = c.x + d.x * loin, y = c.y, z = c.z + d.z * loin }
	local a = { x = math.min(c.x, but.x) - 14, y = -8, z = math.min(c.z, but.z) - 14 }
	local b = { x = math.max(c.x, but.x) + 14, y = 40, z = math.max(c.z, but.z) + 14 }
	core.emerge_area(a, b, function(_, _, reste)
		if reste > 0 then return end
		core.after(0, function()
			degager({ x = a.x, y = 9, z = a.z }, b)
			for k = 0, loin, 16 do
				core.forceload_block({ x = c.x + d.x * k, y = c.y, z = c.z + d.z * k }, true)
			end
			suite(but)
		end)
	end)
end

-- Ce que ce bot a changé en ville : combien de blocs, et combien sur la rue, la place ou la parcelle d'un autre.
local function chez_les_autres(bot, depuis)
	local v, j, n, faute = o.ville(), amebots.annulation.entrees[bot], 0, 0
	for i = math.max(j.debut, depuis), j.fin do
		local e = j[i]
		if e and not e.annulee then
			for _, q in ipairs(v.parcelles) do
				if e.pos.x >= q.x0 and e.pos.x <= q.x1 and e.pos.z >= q.z0 and e.pos.z <= q.z1 then
					if q.bot == bot then n = n + 1 else faute = faute + 1 end
				end
			end
		end
	end
	return n, faute
end

-- Les zones ouvertes par une ligne ne touchent que sa propre parcelle.
local function zones_sages(bot, ids)
	local ville = amebots.zones.zones()[tostring(o.ville().zone)]
	for _, id in ipairs(ids) do
		local z = amebots.zones.zones()[tostring(id)]
		local gene = z and amebots.ville.gene(ville, bot, z.p1, z.p2)
		if gene then return false, gene end
	end
	return true, ""
end

local function prendre(bot, fonction, suite, next_step)
	tape("itest_admin", "/amebots reprendre " .. bot)
	local p = o.trouver(fonction)
	check(p ~= nil, "la ville a prévu : " .. fonction)
	if not p then return next_step() end
	faire(bot, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
		check(ok, "prise (" .. dit .. ")")
		if not ok then return next_step() end
		suite(p)
	end)
end

step("métiers : la gare", function(next_step)
	prendre(CHEF, "gare", function(p)
		dehors(p, 72, function(but)
			h.poser_corps(CHEF, amebots.ville.centre(p))
			local depuis = o.journal(CHEF)
			core.after(3, function()
			faire(CHEF, "tracer_ligne", { depart = "parcelle:" .. p.id, arrivee = but, nom = "Ligne de la ville" }, 90,
				function(ok, dit)
				check(ok, "tracée, vers le dehors, " .. tostring(p.sortie) .. " (" .. dit .. ")")
				local l = amebots.voie.lignes(CHEF)[1]
				if not l then return next_step() end
				local plan = amebots.voie.plan(l)
				local g, dehors_ = plan.gares[1], 0
				for i = g.de, g.a do
					local r = plan.rails[i]
					if r.x < p.x0 or r.x > p.x1 or r.z < p.z0 or r.z > p.z1 then dehors_ = dehors_ + 1 end
				end
				check(g.a - g.de >= 12 and dehors_ == 0, ("la gare de départ tient sur sa parcelle : rails %d à %d, %d dehors")
					:format(g.de, g.a, dehors_))
				local sage, gene = zones_sages(CHEF, l.zones)
				check(sage, "son couloir ne touche à rien d'autre " .. gene)
				faire(CHEF, "ville", { operation = "terminer", parcelle = p.id }, 5, function(tot, d0)
					check(not tot and d0:find("n'est pas finie", 1, true) ~= nil, "sans voie, la gare n'est pas finie (" .. d0 .. ")")
					garnir(CHEF, plan.besoins)
					garnir(CHEF, { ["default:pick_diamond"] = 1, ["default:shovel_steel"] = 1 })
					local function poser(k)
						faire(CHEF, "poser_voie", { ligne = l.id }, 200, function(ok2, dit2)
							local _, manque = amebots.voie.verifier(l)
							if manque and ok2 and k < 3 then return poser(k + 1) end
							check(ok2 and not manque, ("voie de %d rails posée en %d fois (%s)"):format(#plan.rails, k, dit2))
							faire(CHEF, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok3, d3)
								check(ok3 and p.etat == "finie", "gare finie (" .. d3 .. ")")
								local n, faute = chez_les_autres(CHEF, depuis)
								check(n > 10 and faute == 0, ("%d blocs sur sa parcelle, %d chez les autres"):format(n, faute))
								check(amebots.zones.zone_de_travail(CHEF, amebots.ville.centre(p)) ~= nil, "il pourra l'équiper encore")
								h.exporter("ville_gare", { x = p.x0 - 12, y = p.bas - 2, z = p.z0 - 12 }, { x = p.x1 + 12,
									y = p.haut + 10, z = p.z1 + 12 })
								o.sain("la gare")
								next_step()
							end)
						end)
					end
					poser(1)
				end)
			end)
			end)
		end)
	end, next_step)
end)

step("métiers : la station de télésiège", function(next_step)
	prendre(TREUIL, "station_telesiege", function(p)
		dehors(p, 44, function(but)
			h.poser_corps(TREUIL, amebots.ville.centre(p))
			local depuis = o.journal(TREUIL)
			core.after(3, function()
				local r = h.outils_de(TREUIL).tracer_telesiege.executer(TREUIL, { depart = "parcelle:" .. p.id, arrivee = but,
					nom = "Le Belvédère" }, function() end)
				check(r.ok, "tracé, vers le dehors, " .. tostring(p.sortie) .. " (" .. h.plain(tostring(r.resume)) .. ")")
				local l = amebots.telesiege.lignes(TREUIL)[1]
				if not l then return next_step() end
				local plan = amebots.telesiege.plan(l)
				local m = plan.montee
				check(m.x >= p.x0 and m.x <= p.x1 and m.z >= p.z0 and m.z <= p.z1, "on monte sur la parcelle : "
					.. core.pos_to_string(m))
				local sage, gene = zones_sages(TREUIL, l.zones)
				check(sage, "son couloir ne touche à rien d'autre " .. gene)
				local tot, d0 = false, ""
				faire(TREUIL, "ville", { operation = "terminer", parcelle = p.id }, 5, function(x, y) tot, d0 = x, y end)
				check(not tot and p.etat ~= "finie", "sans câble bouclé, la station n'est pas finie (" .. d0 .. ")")
				garnir(TREUIL, plan.besoins)
				faire(TREUIL, "construire_telesiege", { telesiege = l.id }, 260, function(ok, dit)
					check(ok, "câble bouclé (" .. dit .. ")")
					faire(TREUIL, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok2, d2)
						check(ok2 and p.etat == "finie", "station finie (" .. d2 .. ")")
						local n, faute = chez_les_autres(TREUIL, depuis)
						check(n > 3 and faute == 0, ("%d blocs sur sa parcelle, %d chez les autres"):format(n, faute))
						h.exporter("ville_station", { x = p.x0 - 12, y = p.bas - 2, z = p.z0 - 12 }, { x = p.x1 + 12,
							y = p.haut + 14, z = p.z1 + 12 })
						o.sain("la station")
						next_step()
					end)
				end)
			end)
		end)
	end, next_step)
end)

step("métiers : l'atelier et son usine", function(next_step)
	prendre(INGE, "atelier", function(p)
		tape("itest_admin", "/amebots reprendre Archi")
		degager({ x = p.x0 - 3, y = p.bas, z = p.z0 - 3 }, { x = p.x1 + 3, y = p.haut + 30, z = p.z1 + 3 })
		local c = amebots.ville.centre(p)
		h.poser_corps(INGE, c)
		inv.get(INGE):set_list("main", {})
		garnir(INGE, { ["technic:lv_generator"] = 2, ["technic:lv_electric_furnace"] = 1, ["technic:lv_battery_box0"] = 1,
			["technic:switching_station"] = 1, ["technic:lv_cable"] = 60 })
		local cn = amebots.esprit.ateliers.carnet(INGE)
		cn.suivant, cn.liste["1"] = 2, { id = 1, nom = "Forge de la ville", lieu = c, programme = { nom = "Forge de la ville",
			elements = { { id = "g1", machine = "generateur", x = -2, z = -1 }, { id = "g2", machine = "generateur", x = -2,
				z = 2 }, { id = "four", machine = "four_electrique", x = 2, z = -1 }, { id = "bat", machine = "batterie", x = 2,
				z = 2 } },
			liaisons = { { de = "g1", a = "four", type = "cable_lv" }, { de = "g2", a = "four", type = "cable_lv" },
				{ de = "g1", a = "bat", type = "cable_lv" } } } }
		amebots.stockage:set_string("installations:" .. INGE, core.write_json(cn))
		local n0, a0 = o.journal(INGE), o.journal(ARCHI)
		core.after(3, function()
		faire(INGE, "ville", { operation = "terminer", parcelle = p.id }, 5, function(tot, d0)
			check(not tot, "sans machine, l'atelier n'est pas fini (" .. d0 .. ")")
			faire(INGE, "construire_installation", { installation = 1 }, 120, function(ok, dit)
				check(ok and dit:find("demandé à Archi", 1, true) ~= nil, "machines montées, murs commandés (" .. dit .. ")")
				faire(INGE, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok2, d2)
					check(ok2 and p.etat == "finie", "atelier fini (" .. d2 .. ")")
					local n, faute = chez_les_autres(INGE, n0)
					check(n > 5 and faute == 0, ("Inge : %d blocs sur sa parcelle, %d chez les autres"):format(n, faute))
					local cmd
					for _, x in ipairs(amebots.collab.tableau().liste) do if x.pour == ARCHI and x.de == INGE then cmd = x end end
					if not cmd then check(false, "commande de travaux à Archi") return next_step() end
					faire(ARCHI, "repondre_commande", { id = cmd.id, accepte = true }, 5, function(ok3, d3)
						check(ok3, "Archi accepte : la voilà invitée dans l'atelier (" .. d3 .. ")")
						h.poser_corps(ARCHI, { x = c.x, y = c.y + 8, z = c.z })
						local debut = os.time()
						faire(ARCHI, "batir_enceinte", { lieu = "installation:1", modele = "manufacture" }, 400, function(ok4, d4)
							check(ok4, ("usine bâtie en %d s (%s)"):format(os.time() - debut, d4))
							local dedans, dehors_ = 0, 0
							local j = amebots.annulation.entrees[ARCHI]
							for i = math.max(j.debut, a0), j.fin do
								local e = j[i]
								if e and not e.annulee then
									local ici = e.pos.x >= p.x0 and e.pos.x <= p.x1 and e.pos.z >= p.z0 and e.pos.z <= p.z1
									if ici then dedans = dedans + 1 else dehors_ = dehors_ + 1 end
								end
							end
							check(dedans > 200 and dehors_ == 0, ("%d blocs dans la parcelle d'Inge, %d au-delà"):format(dedans, dehors_))
							check(amebots.zones.zone_de_travail(ARCHI, c) == nil, "murs livrés : son invitation est finie")
							h.exporter("ville_atelier", { x = p.x0 - 2, y = p.bas - 2, z = p.z0 - 2 }, { x = p.x1 + 2,
								y = p.haut + 28, z = p.z1 + 2 })
							o.sain("l'atelier")
							next_step()
						end)
					end)
				end)
			end)
		end)
		end)
	end, next_step)
end)
