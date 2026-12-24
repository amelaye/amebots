-- Partie 16 : les équipements de la ville, posés par Treuil (docs/OUTILS.md §10.2), avec les vrais streets, digilines,
-- mesecons, pipeworks et technic. Archi pave les rues (et leurs poteaux) et bâtit le marché, l'entrepôt et une maison ;
-- les autres parcelles sont dites finies. Puis chaque équipement doit MARCHER : l'écran accueille, les feux changent,
-- la porte s'ouvre devant quelqu'un, l'objet arrive au marché, le télésiège tourne au soleil. h : les aides de
-- init.lua ; o : celles de ville.lua.
local h, o = ...
local check, step, wait_for, tape, faire = h.check, h.step, h.wait_for, h.tape, h.faire
local ARCHI, TREUIL = h.ARCHI, "AmeBot-Inge2"
local inv = amebots.actions.inventaire
local aides = assert(loadfile(core.get_modpath("amebots_itest") .. "/ville_aides.lua"))(h)
local E = amebots.esprit.equipements
local VERS = E.plans.VERS

local function noeud(p) return core.get_node(p).name end
local function garnir(bot, besoins)
	inv.get(bot):set_size("main", 64)
	for n, k in pairs(besoins) do
		while k > 0 do
			inv.get(bot):add_item("main", ItemStack(n .. " " .. math.min(k, 99)))
			k = k - 99
		end
	end
	inv.sauver(bot)
end
local function boite() -- de toute la ville
	local v = o.ville()
	return { x = v.x0, y = v.bas - 6, z = v.z0 }, { x = v.x0 + v.cote - 1, y = v.haut + 12, z = v.z0 + v.cote - 1 }
end
local function chaussee()
	local a, b = boite()
	core.load_area(a, b)
	local _, n = core.find_nodes_in_area(a, b, { "group:asphalt", "streets:asphalt", "streets:sidewalk" })
	local t = 0
	for _, k in pairs(n) do t = t + k end
	return t
end
local function equipement(type, garder)
	for _, e in ipairs(o.ville().equipements or {}) do
		if e.type == type and (not garder or garder(e)) then return e end
	end
end

-- Treuil pose l'équipement e, avec tout juste ce qu'il faut ; suite(vrai si c'est fait, le plan gardé avant la fin).
local function equiper(e, suite)
	local v = o.ville()
	inv.get(TREUIL):set_list("main", {})
	inv.sauver(TREUIL)
	faire(TREUIL, "equiper_ville", { equipement = e.id }, 5, function(ok0, dit0)
		check(not ok0 and dit0:find("il te manque", 1, true) ~= nil, e.type .. " : pas sans le matériel (" .. dit0 .. ")")
		if e.etat == "sans" then return suite(false) end
		local r = E.PLAN[e.type](TREUIL, v, e) -- le même, gardé au carnet
		if not r then check(false, e.type .. " : plus de plan") return suite(false) end
		local plan = e.plan and table.copy(e.plan)
		garnir(TREUIL, r.besoins)
		local t0 = core.get_us_time()
		faire(TREUIL, "equiper_ville", { equipement = e.id }, 260, function(ok, dit)
			check(ok and e.etat == "fait", ("%s : posé en %d s (%s)"):format(e.type, (core.get_us_time() - t0) / 1e6, dit))
			local reste = 0
			for _, z in pairs(amebots.zones.zones()) do if z.type == "equipement" then reste = reste + 1 end end
			check(reste == 0, e.type .. " : sa zone est refermée")
			suite(ok, plan)
		end)
	end)
end

step("équipements : rues, poteaux, marché et entrepôt", function(next_step)
	local v = o.ville()
	tape("itest_admin", "/amebots reprendre Archi")
	local l, maison = {}, nil
	for _, p in ipairs(v.parcelles) do
		if p.fonction == "maison" and not maison then maison = p end
		if p.fonction == "rue" or p.fonction == "place" or p.fonction == "marche" or p.fonction == "entrepot" or p == maison
			then l[#l + 1] = p elseif p.fonction ~= "station_telesiege" then p.etat, p.bot = "finie", ARCHI end
	end
	local function suivante(i)
		local p = l[i]
		if not p then
			local g = amebots.ville.plans.grands_carrefours(v.rues)
			chaussee() -- (charge la carte)
			local _, n = core.find_nodes_in_area(boite(), select(2, boite()), { "streets:bigpole",
				"streets:digiline_distributor" })
			check(#g >= 1 and (n["streets:digiline_distributor"] or 0) >= 15 * #g, ("%d croisements, avec leurs poteaux et %d "
				.. "boîtiers sous la chaussée"):format(#g, n["streets:digiline_distributor"] or 0))
			tape("itest_admin", "/amebots pause tous")
			return next_step()
		end
		faire(ARCHI, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
			if not ok then check(false, "prendre " .. p.id .. " : " .. dit) return next_step() end
			local faite = p.fonction == "rue" or p.fonction == "place"
			;(faite and aides.paver or aides.batir)(ARCHI, p, function(ok2, dit2)
				if ok2 and p.etat ~= "finie" then amebots.ville.terminer(ARCHI, p.id) end
				check(ok2 and p.etat == "finie", ("Archi : parcelle %d, %s (%s)"):format(p.id, amebots.ville.dire(p), dit2))
				core.after(0.5, suivante, i + 1)
			end)
		end)
	end
	suivante(1)
end)

step("équipements : la station et son moteur", function(next_step)
	local v = o.ville()
	local p = o.trouver("station_telesiege")
	tape("itest_admin", "/amebots reprendre Treuil")
	if not p then check(false, "pas de station") return next_step() end
	amebots.ville.prendre(TREUIL, p.id)
	local c, d = amebots.ville.centre(p), VERS[p.sortie]
	local but = { x = c.x + d[1] * 44, y = c.y, z = c.z + d[2] * 44 }
	local a = { x = math.min(c.x, but.x) - 14, y = -8, z = math.min(c.z, but.z) - 14 }
	local b = { x = math.max(c.x, but.x) + 14, y = 40, z = math.max(c.z, but.z) + 14 }
	core.emerge_area(a, b, function(_, _, reste)
		if reste > 0 then return end
		core.after(0, function()
			for _, q in ipairs(core.find_nodes_in_area({ x = a.x, y = 9, z = a.z }, b, { "group:tree", "group:leaves",
				"group:flora", "default:snow", "default:apple" })) do core.remove_node(q) end
			for k = 0, 44, 16 do core.forceload_block({ x = c.x + d[1] * k, y = c.y, z = c.z + d[2] * k }, true) end
			h.poser_corps(TREUIL, c)
			core.after(3, function()
				local r = h.outils_de(TREUIL).tracer_telesiege.executer(TREUIL, { depart = "parcelle:" .. p.id, arrivee = but,
					nom = "Le Belvédère" }, function() end)
				local l = amebots.telesiege.lignes(TREUIL)[1]
				check(l ~= nil, "tracé (" .. h.plain(tostring(r.resume)) .. ")")
				if not l then return next_step() end
				local plan = amebots.telesiege.plan(l)
				garnir(TREUIL, plan.besoins)
				garnir(TREUIL, plan.besoins_moteur)
				faire(TREUIL, "construire_telesiege", { telesiege = l.id }, 260, function(ok, dit)
					check(ok, "câble bouclé (" .. dit .. ")")
					amebots.ville.terminer(TREUIL, p.id)
					faire(TREUIL, "motoriser", { telesiege = l.id }, 60, function(ok2, dit2)
						check(ok2 and dit2:find("equiper_ville", 1, true) ~= nil and not dit2:find("commande n°", 1, true),
							"moteur posé ; le courant est pour lui, pas pour Inge (" .. dit2 .. ")")
						check(v.etat == "finie", "la ville est finie : " .. v.etat)
						local dit3 = amebots.ville.invitation(TREUIL) or ""
						check(dit3:find("equiper_ville", 1, true) ~= nil, "même finie, elle l'attend : " .. dit3)
						next_step()
					end)
				end)
			end)
		end)
	end)
end)

step("équipements : le tableau de la place", function(next_step)
	local v = o.ville()
	h.outils_de(TREUIL).equiper_ville.executer(TREUIL, {}, function() end) -- le carnet se remplit
	local e, p = equipement("tableau"), o.trouver("place")
	h.poser_corps(TREUIL, amebots.ville.devant(p))
	core.after(2, function()
		equiper(e, function(ok, plan)
			if not ok then return next_step() end
			local texte
			wait_for(function()
				texte = core.get_meta(plan.ecran):get_string("text")
				return texte:find("Bienvenue", 1, true) ~= nil
			end, 40, function(oui)
				check(oui and texte:find("%d%d h %d%d") ~= nil, "l'écran accueille et donne l'heure : « " .. texte .. " »")
				h.exporter("ville_tableau", { x = p.x0, y = p.niveau, z = p.z0 }, { x = p.x1, y = p.niveau + 14, z = p.z1 })
				check(v.equipements[1].etat == "fait", "noté au carnet")
				next_step()
			end)
		end)
	end)
end)

step("équipements : les feux d'un carrefour", function(next_step)
	local v = o.ville()
	local e = equipement("feux")
	if not e then check(false, "aucun carrefour à équiper") return next_step() end
	local avant = chaussee()
	local g = amebots.ville.plans.grands_carrefours(v.rues)[e.carrefour]
	local milieu = dofile(amebots.modpath .. "/plans/routes.lua").monde(v.rues[g.rue], 0,
		g.y, g.s)
	core.forceload_block(milieu, true)
	h.poser_corps(TREUIL, { x = milieu.x, y = milieu.y + 1, z = milieu.z })
	core.after(2, function()
		equiper(e, function(ok)
			if not ok then return next_step() end
			local vus, nb, places = {}, 0, E.PLAN.feux(TREUIL, v, e).cases
			wait_for(function()
				for i = 2, #places do -- (la première est celle du contrôleur)
					local n = noeud(places[i])
					if not vus[n] then vus[n], nb = true, nb + 1 end
				end
				return nb >= 3
			end, 60, function()
				local noms = {}
				for n in pairs(vus) do noms[#noms + 1] = n:gsub("streets:trafficlight_top_", "") end
				check(nb >= 3, "les feux changent : " .. table.concat(noms, ", "))
				check(chaussee() == avant, "la chaussée n'a pas perdu un bloc")
				h.exporter("ville_carrefour", vector.subtract(milieu, { x = 10, y = 3, z = 10 }), vector.add(milieu,
					{ x = 10, y = 8, z = 10 }))
				next_step()
			end)
		end)
	end)
end)

step("équipements : des portes automatiques", function(next_step)
	local v = o.ville()
	local e = equipement("portes", function(x) return v.parcelles[x.parcelle].fonction == "maison" end)
	local p = e and v.parcelles[e.parcelle]
	if not e then check(false, "pas de maison") return next_step() end
	h.poser_corps(TREUIL, amebots.ville.devant(p))
	core.after(2, function()
		equiper(e, function(ok, plan)
			if not ok then return next_step() end
			local dedans, dehors = plan.poses[1].pos, plan.poses[2].pos
			local porte = rawget(_G, "doors").get(vector.divide(vector.add(dedans, dehors), 2))
			check(porte and not porte:state(), "la porte est fermée")
			if not porte then return next_step() end
			h.poser_corps(TREUIL, vector.add(plan.poses[1].poste, { x = 0, y = 0, z = 0 }))
			local objet = core.add_item(dehors, "default:dirt")
			wait_for(function() return porte:state() end, 8, function(ouverte)
				check(ouverte, "elle s'ouvre dès qu'on est devant")
				if objet then objet:remove() end
				wait_for(function() return not porte:state() end, 8, function(fermee)
					check(fermee, "et se referme derrière")
					objet = core.add_item(dedans, "default:dirt")
					wait_for(function() return porte:state() end, 8, function(o2)
						check(o2, "du dedans aussi")
						if objet then objet:remove() end
						next_step()
					end)
				end)
			end)
		end)
	end)
end)

step("équipements : le tube de l'entrepôt au marché", function(next_step)
	local e, avant = equipement("tubes"), chaussee()
	h.poser_corps(TREUIL, amebots.ville.devant(o.trouver("entrepot")))
	core.after(2, function()
		local t0 = core.get_us_time()
		E.PLAN.tubes(TREUIL, o.ville(), e)
		check(core.get_us_time() - t0 < 700000, ("tracé calculé en %d ms"):format((core.get_us_time() - t0) / 1000))
		equiper(e, function(ok, plan)
			if not ok then return next_step() end
			check(chaussee() == avant, ("%d tronçons sous la ville, la chaussée intacte"):format(plan.tubes))
			local n = plan.tubes
			local marche, entrepot, inter = plan.poses[n + 1].pos, plan.poses[n + 2].pos, plan.poses[n + 4].pos
			for i = 1, n, 8 do core.forceload_block(plan.poses[i].pos, true) end
			core.forceload_block(entrepot, true)
			core.get_meta(entrepot):get_inventory():add_item("main", "default:mese_crystal 5")
			core.after(3, function()
				local nd = core.get_node(inter)
				core.registered_nodes[nd.name].on_rightclick(inter, nd, fakelib.create_player({ name = "alice" }))
				local arrive = core.get_meta(marche):get_inventory()
				wait_for(function() return arrive:contains_item("main", "default:mese_crystal") end, 150, function(oui)
					check(oui, ("un coup d'interrupteur, et l'objet arrive au marché ; il en reste %s à l'entrepôt"):format(
						core.get_meta(entrepot):get_inventory():get_stack("main", 1):to_string()))
					local p = o.trouver("entrepot")
					h.exporter("ville_guichet", { x = p.x0 - 4, y = p.bas - 1, z = p.z0 - 4 }, { x = p.x1 + 4, y = p.haut + 20,
						z = p.z1 + 4 })
					next_step()
				end)
			end)
		end)
	end)
end)

step("équipements : le courant du télésiège", function(next_step)
	local e, l = equipement("courant"), amebots.telesiege.lignes(TREUIL)[1]
	if not l or not l.motorisee then check(false, "pas de moteur") return next_step() end
	local m = amebots.telesiege.plan(l).moteur_pos
	core.set_timeofday(0.45)
	h.poser_corps(TREUIL, { x = m.x + 2, y = m.y + 1, z = m.z + 2 })
	core.after(2, function()
		equiper(e, function(ok)
			if not ok then return next_step() end
			faire(TREUIL, "piloter_telesiege", { telesiege = l.id, operation = "marche" }, 90, function(ok2, dit2)
				check(ok2, "au soleil, le télésiège tourne (" .. dit2 .. ")")
				h.exporter("ville_solaire", vector.subtract(m, { x = 12, y = 4, z = 12 }), vector.add(m, { x = 12, y = 10,
					z = 12 }))
				faire(TREUIL, "piloter_telesiege", { telesiege = l.id, operation = "arret" }, 60, function()
					-- rien n'a été cassé en chemin : il n'a creusé que de la terre
					local j, fautes, ou = amebots.annulation.entrees[TREUIL], 0, ""
					for i = j.debut, j.fin do
						local x = j[i]
						local def = x and x.op == "creuser" and core.registered_nodes[x.ancien.name]
						if def and not amebots.taches.naturel(x.ancien.name) then fautes, ou = fautes + 1, x.ancien.name end
					end
					check(fautes == 0, "Treuil n'a creusé que du terrain naturel " .. ou)
					o.sain("les équipements")
					tape("itest_admin", "/amebots pause tous")
					next_step()
				end)
			end)
		end)
	end)
end)
