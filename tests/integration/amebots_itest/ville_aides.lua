-- Parties 15 et 16 : une ville bâtie vite. Le temps pressé (première étape), et comment un bot pave ou bâtit une
-- parcelle. h : les aides de init.lua. Renvoie { paver, batir, sauts (trajets d'Archi pressés) }.
local h = ...
local step, faire = h.step, h.faire
local A = { sauts = 0 }

step("ville : presser le temps", function(next_step)
	amebots.cfg.blocs_par_seconde, amebots.cfg.blocs_total = 1000, 10000
	local vraie, t0 = os.time, os.time()
	os.time = function(...) -- luacheck: ignore
		if select("#", ...) > 0 then return vraie(...) end
		return t0 + (vraie() - t0) * 10
	end
	local d = amebots.deplacement
	local aller = d.aller
	d.aller = function(bot, cible, voulu, rappel)
		local ok, raison = aller(bot, cible, voulu, rappel)
		local e = d.en_cours[bot]
		local but, obj = e and e.chemin[#e.chemin], amebots.presence.entite.objet(bot)
		local function sauter() -- dès que le bloc de carte du but est éveillé
			if d.en_cours[bot] ~= e then return end
			if not core.compare_block_status(but, "active") then return core.after(0.05, sauter) end
			obj:set_pos(but)
			e.i, A.sauts = #e.chemin, A.sauts + 1
		end
		if ok and e and e.mode == "noclip" and but and obj then sauter() end
		return ok, raison
	end
	next_step()
end)

local function paver(bot, p, suite) faire(bot, "paver", { parcelle = p.id }, 400, suite) end

local function batir(bot, p, suite)
	local lieu = "parcelle:" .. p.id
	local brief = ("%s pour la ville"):format(amebots.ville.dire(p))
	faire(bot, "concevoir_batiment", { brief = brief, lieu = lieu, largeur = 32, profondeur = 32 }, 60, function(ok, dit)
		if not ok then return suite(false, "conception : " .. dit) end
		local n = tonumber(dit:match("n° (%d+)"))
		local function construire(encore)
			faire(bot, "construire_conception", { conception = n, lieu = lieu }, 400, function(ok2, dit2)
				if ok2 or not encore or not dit2:find("terrasser", 1, true) then return suite(ok2, dit2) end
				-- ce que dit le refus : aplanir d'abord, toute la parcelle (les mesures données en la prenant)
				local a = { lieu = lieu, largeur = p.x1 - p.x0 + 1, profondeur = p.z1 - p.z0 + 1 }
				faire(bot, "terrasser", a, 200, function(ok3, dit3)
					if not ok3 then return suite(false, "terrassement : " .. dit3) end
					construire(false)
				end)
			end)
		end
		construire(true)
	end)
end

A.paver, A.batir = paver, batir
return A
