-- Partie 17 : le lag (charge.lua) et les pauses (esprit/pause.lua) dans le vrai moteur. Sept bots bâtissent en même
-- temps : le temps de calcul que cela coûte, sans et avec débit commun ; un serveur ralenti exprès ; puis un repas au
-- garde-manger, où l'on va à pied. h : les aides de init.lua.
local h = ...
local check, step, wait_for, tape = h.check, h.step, h.wait_for, h.tape
local BOTS = {}
for _, f in ipairs(amebots.fiches.liste) do BOTS[#BOTS + 1] = f end
local MESURE = 12 -- secondes par réglage

local taches, passe = {}, { us = 0, max = 0 }
local pas = amebots.taches.pas
amebots.taches.pas = function(dt)
	local t0 = core.get_us_time()
	pas(dt)
	local us = core.get_us_time() - t0
	passe.us, passe.max = passe.us + us, math.max(passe.max, us)
end
local function poses()
	local n = 0
	for _, t in pairs(taches) do n = n + t.faites end
	return n
end

-- Ce que coûte le mod entier, sa boucle comprise : au repos, puis sept bots au travail au débit par défaut.
local boucle = { us = 0 }
for i, f in ipairs(core.registered_globalsteps) do
	if (core.callback_origins[f] or {}).mod == "amebots" then
		core.registered_globalsteps[i] = function(dt)
			local t0 = core.get_us_time()
			f(dt)
			boucle.us = boucle.us + core.get_us_time() - t0
		end
	end
end
local function cout(nom, suite)
	boucle.us = 0
	core.after(10, function()
		core.log("action", ("[amebots_itest] OK mod entier, %s : %.1f ms de calcul par seconde"):format(nom, boucle.us / 1e4))
		suite()
	end)
end
step("charge : au repos", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	cout("sept bots au repos", next_step)
end)

step("charge : sept bots au travail", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	local cfg = amebots.cfg
	cfg.vue = false
	local echecs = 0
	for i, f in ipairs(BOTS) do
		-- debout au milieu de sa dalle, il pose un anneau de pavés autour de lui, le reprend, et recommence
		local x, z = 70 + i * 10, 0
		local p1, p2 = { x = x - 3, y = 5, z = z - 3 }, { x = x + 3, y = 14, z = z + 3 }
		core.load_area(p1, p2)
		for dx = -3, 3 do for dz = -3, 3 do for y = 5, 14 do
			core.set_node({ x = x + dx, y = y, z = z + dz }, { name = y <= 8 and "default:dirt" or "air" })
		end end end
		amebots.zones.ouvrir(f, "chantier", p1, p2, {}, "itest")
		h.poser_corps(f.nom, { x = x, y = 8.5, z = z })
		local etapes = {}
		for _ = 1, 200 do for _, op in ipairs({ "placer", "creuser" }) do
			for dx = -1, 1 do for dz = -1, 1 do
				if dx ~= 0 or dz ~= 0 then
					etapes[#etapes + 1] = { op = op, pos = { x = x + dx, y = 9, z = z + dz }, nom = "default:cobble" }
				end
			end end
		end end
		taches[f.nom] = amebots.taches.lancer(f.nom, "bâtir ITEST", etapes, function() echecs = echecs + 1 end,
			function(bot, objet, n)
				amebots.actions.inventaire.get(bot):add_item("main", objet .. " " .. math.min(n, 99))
				return true
			end)
	end
	local mesures = {}
	local function mesurer(nom, total, suite)
		cfg.blocs_par_seconde, cfg.blocs_total = 8, total
		core.after(3, function() -- le réglage d'avant s'oublie
			passe.us, passe.max = 0, 0
			local n0, t0 = poses(), core.get_us_time()
			core.after(MESURE, function()
				local s = (core.get_us_time() - t0) / 1e6
				local m = { debit = (poses() - n0) / s, ms = passe.us / 1000 / s, max = passe.max / 1000 }
				mesures[nom] = m
				core.log("action", ("[amebots_itest] OK mesure « %s » : %.1f blocs/s, %.1f ms de calcul par seconde, pas le "
					.. "plus long %.1f ms"):format(nom, m.debit, m.ms, m.max))
				suite()
			end)
		end)
	end
	mesurer("sans plafond commun", 350, function()
		mesurer("20 blocs par seconde", 20, function()
			mesurer("10 blocs par seconde", 10, function() cfg.blocs_total = 4; cout("sept bots, 4 blocs par seconde", function()
				check(mesures["sans plafond commun"].debit > 25, "sept bots travaillent vraiment")
				check(mesures["20 blocs par seconde"].debit <= 21, "débit commun tenu : 20")
				check(mesures["10 blocs par seconde"].debit <= 11 and mesures["10 blocs par seconde"].debit > 6,
					"débit commun tenu : 10")
				check(mesures["10 blocs par seconde"].ms < mesures["sans plafond commun"].ms, "et le serveur calcule moins")
				-- Un serveur qui rame : chaque pas dure 0,7 s de plus pendant 14 s
				cfg.blocs_total, cfg.lag_frein, cfg.lag_max = 350, 0.2, 0.5
				local rame, apres = true, nil
				core.register_globalstep(function()
					local t0 = core.get_us_time()
					while rame and core.get_us_time() - t0 < 700000 do end -- luacheck: ignore
				end)
				core.after(8, function() apres = poses() end)
				core.after(14, function()
					local n = poses()
					check(amebots.charge.frein() == 0 and n == apres, ("serveur à 0,7 s par pas : plus un bloc (%d, %d)"):format(
						apres, n))
					check(tape("itest_admin", "/amebots status"):find("travail à l'arrêt", 1, true) ~= nil, "/amebots status le dit")
					rame = false
					wait_for(function() return poses() > n + 30 end, 25, function(reprise)
						check(reprise == true and echecs == 0, ("il respire : ils reprennent où ils en étaient (%d échec(s))")
							:format(echecs))
						for _, f in ipairs(BOTS) do amebots.taches.annuler(f.nom) end
						cfg.lag_frein, cfg.lag_max = 5, 5
						next_step()
					end)
				end)
			end) end)
		end)
	end)
end)

step("pause : à table", function(next_step)
	local inv = amebots.actions.inventaire
	local base
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "base" then base = { x = (z.p1.x + z.p2.x) / 2, y = 9, z = (z.p1.z + z.p2.z) / 2 } end
	end
	base = vector.round(base)
	local coffre = { x = base.x + 3, y = base.y, z = base.z + 3 }
	core.load_area(vector.subtract(coffre, 12), vector.add(coffre, 12))
	for x = -6, 6 do for z = -6, 6 do for y = -1, 3 do
		core.set_node({ x = coffre.x + x, y = coffre.y + y, z = coffre.z + z },
			{ name = y < 0 and "default:dirt_with_grass" or "air" })
	end end end
	core.set_node(coffre, { name = "default:chest" })
	core.get_meta(coffre):get_inventory():add_item("main", "farming:bread 20")
	amebots.zones.repere(amebots.coffre.REPERE, coffre)
	amebots.zones.repere(amebots.coffre.GARDE_MANGER, coffre)
	check(amebots.coffre.position() ~= nil, "un garde-manger garni de 20 pains à la base")
	local venus = 0
	for i, f in ipairs(BOTS) do
		inv.get(f.nom):set_list("main", {})
		-- trois à table, à quelques pas ; les autres absents
		if i <= 3 then
			h.poser_corps(f.nom, { x = coffre.x - 5 + i, y = coffre.y + 0.5, z = coffre.z - 5 })
			amebots.etat.bot(amebots.e, f.nom).pv = 18
		else
			tape("itest_admin", "/amebots pause " .. f.surnom)
		end
	end
	core.after(2, function()
		amebots.esprit.pause.reinitialiser()
		local duree = amebots.esprit.pause.commencer(BOTS[1].nom)
		check(duree == amebots.esprit.pause.DUREE_REPAS, "un repas s'organise")
		wait_for(function() return (amebots.coffre.contenu()["farming:bread"] or 0) <= 17 end, 70, function()
			for i = 1, 3 do
				if amebots.sante.pv(BOTS[i].nom) == 20 then venus = venus + 1 end
			end
			local reste = amebots.coffre.contenu()["farming:bread"]
			check(venus == 3 and reste == 17, ("trois convives, venus à pied, une portion chacun (%d, reste %s)"):format(venus,
				tostring(reste)))
			local fache = 0
			for i = 1, 3 do if not amebots.etat.actif(amebots.e, BOTS[i].nom) then fache = fache + 1 end end
			check(fache == 0, "sans refus ni quarantaine")
			next_step()
		end)
	end)
end)
