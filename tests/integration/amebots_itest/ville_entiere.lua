-- Partie 15 : une ville de 128 blocs de côté, bâtie jusqu'à sa dernière parcelle (J10b). Après la gare, la station et
-- l'atelier (ville_metiers.lua), les autres bots prennent, bâtissent et finissent tout ce que la ville leur propose,
-- en même temps, dans l'ordre où elle le propose. Un premier bilan quand un quartier entier est fini, un second à la
-- fin : aucun bloc chez un autre, rues entières, bâtiments intacts, chaque parcelle atteinte à pied.
-- Le temps est pressé (étape « presser le temps »), seulement ici : les trajets d'Archi en noclip sautent au but une
-- fois son chemin accepté, les budgets de blocs sont larges, l'horloge des quotas horaires va dix fois plus vite.
-- Les garde-fous, eux, sont les vrais. h : les aides de init.lua ; o : celles de ville.lua.
local h, o = ...
local check, step, wait_for, tape, faire = h.check, h.step, h.wait_for, h.tape, h.faire
local ARCHI, PIOCHE, SILLON = h.ARCHI, h.PIOCHE, h.SILLON
local BATISSEURS = { ARCHI, SILLON, PIOCHE }
local ECHECS_MAX = 3   -- parcelles manquées par un bot avant d'arrêter là pour lui
local FIN = 1300       -- secondes : au-delà, on dit où elle en est
local inv = amebots.actions.inventaire
local tenues = {}      -- [bot .. parcelle] = vrai : ce que chacun a pris
local sauts = 0        -- trajets d'Archi pressés
local depuis = {}      -- [bot] = première entrée du journal d'annulation à regarder

local function secondes() return core.get_us_time() / 1e6 end

step("ville : presser le temps", function(next_step)
	amebots.cfg.blocs_par_seconde = 1000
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
			e.i, sauts = #e.chemin, sauts + 1
		end
		if ok and e and e.mode == "noclip" and but and obj then sauter() end
		return ok, raison
	end
	next_step()
end)

-- La gare, la station et l'atelier : comme en partie 14, dans une ville plus grande.
assert(loadfile(core.get_modpath("amebots_itest") .. "/ville_metiers.lua"))(h, o)

-- Un métier au travail sur sa parcelle : TRAVAUX[fonction](bot, p, suite(ok, texte)).
local TRAVAUX = {}
local function paver(bot, p, suite) faire(bot, "paver", { parcelle = p.id }, 400, suite) end
TRAVAUX.rue, TRAVAUX.place = paver, paver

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
for _, f in ipairs({ "maison", "halle", "tour", "marche", "entrepot", "jardin" }) do TRAVAUX[f] = batir end

-- À pied depuis la base, comme en vrai ; s'il n'y arrive pas, c'est un échec, et on l'y pose pour voir la suite.
local function a_pied(bot, p, suite)
	faire(bot, "aller", { cible = "parcelle:" .. p.id }, 150, function(ok, dit)
		check(ok, ("%s va à pied à la parcelle %d (%s)"):format(bot, p.id, dit))
		if not ok then h.poser_corps(bot, amebots.ville.centre(p)) end
		core.after(2, suite)
	end)
end

function TRAVAUX.ferme(bot, p, suite)
	-- le climat du test met parfois de la neige : de la terre à labourer
	local a, b = { x = p.x0, y = p.bas - 1, z = p.z0 }, { x = p.x1, y = p.haut + 3, z = p.z1 }
	core.load_area(a, b)
	for _, q in ipairs(core.find_nodes_in_area(a, b, { "default:snow" })) do core.remove_node(q) end
	for _, q in ipairs(core.find_nodes_in_area_under_air(a, b, { "group:soil", "default:stone" })) do
		core.set_node(q, { name = "default:dirt_with_grass" })
	end
	inv.get(bot):set_list("main", {})
	for _, x in ipairs({ "farming:hoe_steel", "bucket:bucket_water", "bucket:bucket_water", "default:dirt 99" }) do
		inv.get(bot):add_item("main", ItemStack(x))
	end
	inv.sauver(bot)
	a_pied(bot, p, function()
		faire(bot, "amenager_champ", { lieu = "parcelle:" .. p.id, largeur = 7, profondeur = 5 }, 150, suite)
	end)
end

function TRAVAUX.entree_mine(bot, p, suite)
	inv.get(bot):set_list("main", {})
	for _, x in ipairs({ "default:pick_steel", "default:shovel_steel", "default:torch 40", "default:cobble 99" }) do
		inv.get(bot):add_item("main", ItemStack(x))
	end
	inv.sauver(bot)
	a_pied(bot, p, function()
		faire(bot, "descendre", { profondeur = amebots.ville.centre(p).y - 14, type = "colimacon" }, 250, suite)
	end)
end

local function quartier_fini(v, q)
	local n = 0
	for _, p in ipairs(v.parcelles) do
		if p.quartier == q then
			if p.etat ~= "finie" then return nil end
			n = n + 1
		end
	end
	return n
end

local function emprise(v, q) -- d'un quartier, sans ses rues (elles traversent la ville)
	local a, b = { x = 1e5, y = v.bas - 1, z = 1e5 }, { x = -1e5, y = v.haut + 30, z = -1e5 }
	for _, p in ipairs(v.parcelles) do
		if p.quartier == q and p.fonction ~= "rue" then
			a.x, a.z, b.x, b.z = math.min(a.x, p.x0), math.min(a.z, p.z0), math.max(b.x, p.x1), math.max(b.z, p.z1)
		end
	end
	return { x = a.x - 6, y = a.y, z = a.z - 6 }, { x = b.x + 6, y = b.y, z = b.z + 6 }
end

-- Blocs de ce bot sur une parcelle qui n'est pas à lui, ou hors de toutes les siennes. L'usine d'Archi chez Inge est
-- jugée à son étape (ville_metiers.lua), avant celle-ci.
local function ailleurs(v, bot)
	local j, n, fautes, ou = amebots.annulation.entrees[bot], 0, 0, ""
	for i = math.max(j.debut, depuis[bot]), j.fin do
		local e = j[i]
		if e and not e.annulee then
			n = n + 1
			local bien = false
			for _, p in ipairs(v.parcelles) do
				bien = bien or tenues[bot .. p.id] and e.pos.x >= p.x0 and e.pos.x <= p.x1 and e.pos.z >= p.z0 and e.pos.z <= p.z1
			end
			if not bien then fautes, ou = fautes + 1, core.pos_to_string(e.pos) .. " " .. e.op end
		end
	end
	return n, fautes, ou
end

-- Une rue finie : de l'asphalte sur tout son axe, et de quoi passer debout ; un trottoir ferme les culs-de-sac.
local function trous(v, p)
	local r, n, ou = v.rues[p.rue], 0, ""
	core.load_area({ x = p.x0, y = v.bas - 2, z = p.z0 }, { x = p.x1, y = v.haut + 10, z = p.z1 })
	for s = r.bouts.debut and 2 or 1, r.bouts.fin and r.n - 1 or r.n do
		local x, z = r.axe == "x" and r.u0 + s or r.c, r.axe == "x" and r.c or r.u0 + s
		local function nom(y) return core.get_node({ x = x, y = r.niveaux[s] + y, z = z }).name end
		local function gene(y) return (core.registered_nodes[nom(y)] or { walkable = true }).walkable end
		local bas = nom(0)
		if bas ~= "streets:asphalt" and not bas:find("^streets:mark_.*_on_asphalt$")
				or gene(1) and not nom(1):find("^streets:slab_") or gene(2) or gene(3) then
			n, ou = n + 1, ("(%d, %d, %d) %s, %s"):format(x, r.niveaux[s], z, bas, nom(1))
		end
	end
	return n, r.n, ou
end

-- Chaque chantier de la ville, mesuré par l'outil du bot : part des blocs du plan qui y sont encore.
local function abimes(v)
	local n, mauvais = 0, {}
	for _, c in ipairs(amebots.esprit.construction.chantiers()) do
		if c.ville == v.id then
			n = n + 1
			local r = h.outils_de(ARCHI).inspecter_chantier.executer(ARCHI, { chantier = c.id })
			local d = r.donnees or { faits = 0, total = 1 }
			if d.faits < (c.plan == "fontaine" and 0.7 or 0.98) * d.total then -- l'eau d'une fontaine coule
				mauvais[#mauvais + 1] = ("n° %d, parcelle %s : %d/%d"):format(c.id, tostring(c.parcelle), d.faits, d.total)
			end
		end
	end
	return n, mauvais
end

local function exporter_ville(v)
	local f = io.open(core.get_worldpath() .. "/ville.json", "w")
	if f then f:write(core.write_json(v)) f:close() end
	h.exporter("ville_entiere", { x = v.x0, y = v.bas - 1, z = v.z0 }, { x = v.x0 + v.cote - 1, y = v.haut + 30,
		z = v.z0 + v.cote - 1 })
end

step("ville : jusqu'au bout", function(next_step)
	local v = o.ville()
	tape("itest_admin", "/amebots reprendre tous")
	for _, f in ipairs(amebots.fiches.liste) do depuis[f.nom] = o.journal(f.nom) end
	local t0, actifs, vus, premier = secondes(), 0, {}, nil
	local case_max = 0

	local function bilan_quartiers()
		for q = 1, #v.quartiers do
			local n = not vus[q] and quartier_fini(v, q)
			if n then
				vus[q] = true
				check(true, ("quartier entier : « %s », %d parcelles finies, à %d s"):format(v.quartiers[q].nom, n,
					secondes() - t0))
				if not premier then
					premier = q
					local n2, mauvais = abimes(v)
					check(#mauvais <= 1, ("%d chantiers à ce moment, en travaux ou abîmés : %s"):format(n2,
						table.concat(mauvais, " ; "))) -- un seul peut être en cours
					h.exporter("ville_quartier", emprise(v, q))
				end
			end
		end
	end

	local function boucler(bot, echecs)
		local fiche = amebots.fiches.par_nom[bot]
		local p
		for _, x in ipairs(amebots.ville.libres(v, fiche)) do
			if TRAVAUX[x.fonction] and not x.itest_manquee then p = x break end
		end
		if not p or v.etat ~= "active" or echecs >= ECHECS_MAX or secondes() - t0 > FIN then
			actifs = actifs - 1
			return
		end
		faire(bot, "ville", { operation = "prendre", parcelle = p.id }, 5, function(ok, dit)
			if not ok then
				check(false, ("%s prend la parcelle %d : %s"):format(bot, p.id, dit))
				p.itest_manquee = true
				return core.after(1, boucler, bot, echecs + 1)
			end
			tenues[bot .. p.id] = true
			local t1 = secondes()
			local function fini(bien, quoi)
				for i, pile in ipairs(inv.get(bot):get_list("main")) do
					if bot == ARCHI and not pile:is_empty() then case_max = math.max(case_max, i) end
				end
				check(bien and p.etat == "finie", ("%s : parcelle %d, %s, en %d s (%s) [%d sauts]"):format(bot,
					p.id, amebots.ville.dire(p), secondes() - t1, quoi, sauts))
				if p.etat ~= "finie" then
					p.itest_manquee = true
					amebots.ville.rendre(bot, p.id)
				end
				bilan_quartiers()
				core.after(0.5, boucler, bot, bien and echecs or echecs + 1)
			end
			TRAVAUX[p.fonction](bot, p, function(ok2, dit2)
				if not ok2 or p.etat == "finie" then return fini(ok2, dit2) end
				faire(bot, "ville", { operation = "terminer", parcelle = p.id }, 5, function(ok3, dit3)
					fini(ok3, dit2 .. " ; " .. dit3)
				end)
			end)
		end)
	end
	actifs = #BATISSEURS
	for _, bot in ipairs(BATISSEURS) do -- le temps que leur corps revienne après la pause
		wait_for(function() return amebots.presence.entite.objet(bot) end, 20, function() boucler(bot, 0) end)
	end

	wait_for(function() return actifs == 0 end, FIN + 420, function()
		local faites, n = amebots.ville.compter(v)
		local reste = {}
		for _, p in ipairs(v.parcelles) do
			if p.etat ~= "finie" then reste[#reste + 1] = ("%d %s (%s)"):format(p.id, p.fonction, p.etat) end
		end
		check(faites == n and v.etat == "finie", ("la ville est finie : %d/%d parcelles en %d s, état « %s » %s"):format(
			faites, n, secondes() - t0, v.etat, table.concat(reste, ", ")))
		check(premier ~= nil, "au moins un quartier entier")
		for _, bot in ipairs(BATISSEURS) do
			local k, fautes, ou = ailleurs(v, bot)
			-- les galeries de Pioche passent sous la ville ; ici, son puits seulement
			check(k > 0 and fautes == 0, ("%s : %d blocs changés, %d hors de ses parcelles %s"):format(bot, k, fautes, ou))
		end
		check(case_max < inv.get(ARCHI):get_size("main"), ("le sac d'Archi n'a jamais débordé : case %d sur %d"):format(
			case_max, inv.get(ARCHI):get_size("main")))
		for _, p in ipairs(v.parcelles) do
			if p.fonction == "rue" and p.etat == "finie" then
				local k, long, ou = trous(v, p)
				check(k == 0, ("%s : %d pas d'asphalte, %d trous ou obstacles à la fin %s"):format(p.nom, long, k, ou))
			end
		end
		local k, mauvais = abimes(v)
		check(#mauvais == 0, ("%d chantiers debout, abîmés : %s"):format(k, table.concat(mauvais, " ; ")))
		o.sain("la ville entière")

		-- On y vit : à pied de la base à la place, puis de la place devant chaque façade.
		local base = amebots.presence.place_base(PIOCHE) or amebots.presence.centre()
		local depl, coin = amebots.deplacement, amebots.ville.lieu("ville")
		local perdues, i = {}, 0
		local function suivante()
			i = i + 1
			local p = v.parcelles[i]
			if not p then
				check(#perdues == 0, "de la place, on va à pied devant chaque parcelle " .. table.concat(perdues, ", "))
				exporter_ville(v)
				tape("itest_admin", "/amebots pause tous")
				return next_step()
			end
			if not p.facade then return suivante() end
			local but = amebots.ville.devant(p)
			depl.eveiller(coin, but, "marche", function()
				if not depl.chemin(PIOCHE, coin, but, "marche") then
					perdues[#perdues + 1] = ("%d %s %s"):format(p.id, p.fonction, core.pos_to_string(but))
				end
				core.after(0, suivante)
			end)
		end
		depl.eveiller(base, coin, "marche", function()
			check(depl.chemin(PIOCHE, base, coin, "marche") ~= nil, "de la base à la place, à pied "
				.. core.pos_to_string(coin))
			suivante()
		end)
	end)
end)
