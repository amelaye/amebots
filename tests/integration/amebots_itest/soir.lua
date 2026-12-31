-- Partie 17, suite : le journal du soir dans le vrai moteur (soir.lua, page_soir.lua), avec le vrai unified_inventory.
-- Trois portraits : dehors sous les arbres, dans une galerie, sous un toit. Les images sont gardées dans le monde.
-- h : les aides de init.lua.
local h = ...
local check, step, wait_for, tape = h.check, h.step, h.wait_for, h.tape
local function bot(s) return amebots.trouver(s).nom end
local PIOCHE, GALENE, SILLON, ARCHI = bot("Pioche"), bot("Galène"), bot("Sillon"), bot("Archi")
local soir = amebots.soir

local function boite(p1, p2, nom)
	for x = p1[1], p2[1] do for y = p1[2], p2[2] do for z = p1[3], p2[3] do
		core.set_node({ x = x, y = y, z = z }, { name = nom })
	end end end
end

step("journal du soir : les pages", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	core.load_area({ x = 60, y = -12, z = 20 }, { x = 130, y = 30, z = 50 })
	-- dehors : un pré, un arbre, une clôture
	boite({ 60, 5, 20 }, { 84, 8, 44 }, "default:dirt_with_grass")
	boite({ 60, 9, 20 }, { 84, 24, 44 }, "air")
	core.place_schematic({ x = 66, y = 8, z = 34 }, core.get_modpath("default") .. "/schematics/apple_tree.mts", "0", nil, -- luacheck: ignore
		false)
	for x = 68, 78 do core.set_node({ x = x, y = 9, z = 26 }, { name = "default:fence_wood" }) end
	core.set_node({ x = 74, y = 9, z = 34 }, { name = "flowers:rose" })
	core.set_node({ x = 70, y = 9, z = 30 }, { name = "farming:straw" })
	-- une galerie, avec son filon
	boite({ 90, -12, 20 }, { 110, 4, 44 }, "default:stone")
	boite({ 94, -8, 31 }, { 106, -7, 33 }, "air")
	core.set_node({ x = 101, y = -8, z = 34 }, { name = "default:stone_with_iron" })
	core.set_node({ x = 102, y = -7, z = 34 }, { name = "default:stone_with_iron" })
	core.set_node({ x = 98, y = -7, z = 33 }, { name = "default:torch_wall", param2 = 4 })
	-- une pièce sous un toit
	boite({ 114, 5, 20 }, { 130, 8, 44 }, "default:dirt_with_grass")
	boite({ 114, 9, 20 }, { 130, 24, 44 }, "air")
	boite({ 118, 9, 28 }, { 126, 12, 36 }, "default:wood")
	boite({ 119, 9, 29 }, { 125, 11, 35 }, "air")
	core.set_node({ x = 120, y = 9, z = 30 }, { name = "default:bookshelf" })
	core.set_node({ x = 124, y = 9, z = 34 }, { name = "default:chest" })
	-- chacun sa zone : un bot qui n'est pas chez lui rentre à la base
	for b, z in pairs({ [SILLON] = { "chantier", { 60, 5, 20 }, { 84, 24, 44 } },
		[PIOCHE] = { "mine", { 90, -12, 20 }, { 110, 4, 44 } },
		[ARCHI] = { "chantier", { 114, 5, 20 }, { 130, 24, 44 } } }) do
		local ok, r = amebots.zones.ouvrir(amebots.fiches.par_nom[b], z[1], { x = z[2][1], y = z[2][2], z = z[2][3] },
			{ x = z[3][1], y = z[3][2], z = z[3][3] }, { GALENE }, "itest")
		check(ok, "zone de " .. b .. " (" .. tostring(r) .. ")")
	end
	h.poser_corps(SILLON, { x = 72, y = 8.5, z = 32 })
	h.poser_corps(PIOCHE, { x = 99, y = -8.5, z = 32 })
	h.poser_corps(GALENE, { x = 102, y = -8.5, z = 32 })
	h.poser_corps(ARCHI, { x = 122, y = 8.5, z = 32 })
	amebots.cfg.soir_heure = 23
	soir.travail(PIOCHE, "creuser_galerie", true, "douze blocs de pierre")
	soir.travail(PIOCHE, "creuser_galerie", true, "un filon de fer au bout")
	soir.travail(PIOCHE, "remonter", false, "le passage est bouché")
	amebots.cfg.soir_heure = -1
	amebots.esprit.memoire.ajouter(PIOCHE, "Galène m'a trouvé une géode.")
	local pire, pas = 0, amebots.oeil.pas
	amebots.oeil.pas = function()
		local t0 = core.get_us_time()
		pas()
		pire = math.max(pire, (core.get_us_time() - t0) / 1000)
	end
	tape("itest_admin", "/amebots soir tous")
	local function prete(b)
		local c = soir.lire(b)
		local p = c.pages[1] and soir.page(b, c.pages[1].n)
		return p and p.image and p.texte and p
	end
	local function toutes() return (prete(PIOCHE) and prete(SILLON) and prete(ARCHI) and prete(GALENE)) ~= nil end
	wait_for(toutes, 90, function(fini)
		amebots.oeil.pas = pas
		check(fini == true, "quatre pages écrites, avec récit et image")
		if not fini then return next_step() end
		local total = 0
		for _, b in ipairs({ PIOCHE, SILLON, ARCHI, GALENE }) do
			local png = soir.image(b, 1)
			total = total + #png
			check(png:sub(2, 4) == "PNG", ("portrait de %s : %d ko"):format(b, #png / 1024))
			local f = io.open(core.get_worldpath() .. "/soir_" .. b .. ".png", "wb")
			f:write(png)
			f:close()
		end
		check(total / 4 < 400 * 1024, "un portrait pèse moins de 400 ko")
		check(pire < 400, ("le plus long pas de dessin : %d ms"):format(pire))
		local p = prete(PIOCHE)
		check(p.travaux[1] == "creuser galerie : réussi 2 fois (un filon de fer au bout)" and #p.travaux == 2,
			"ses travaux, comptés par le mod")
		check(p.texte:find("ITEST", 1, true) ~= nil, "le récit du modèle : " .. p.texte)
		next_step()
	end)
end)

step("journal du soir : dans unified_inventory", function(next_step)
	local ui = unified_inventory -- luacheck: ignore
	local bouton
	for _, b in ipairs(ui.buttons) do if b.name == "amebots_soir" then bouton = b end end
	check(bouton ~= nil and ui.pages.amebots_soir ~= nil, "le bouton et la page sont enregistrés")
	local function joueur(nom) return { get_player_name = function() return nom end } end
	check(bouton.condition(joueur("itest_admin")) and bouton.type == "image", "l'administratrice a le bouton")
	for _, nom in ipairs({ "itest_confiance", "alice" }) do
		check(not bouton.condition(joueur(nom)) and bouton.type ~= "image", nom .. " : aucun bouton, même grisé")
		check(ui.pages.amebots_soir.get_formspec(joueur(nom), ui.style_full).formspec == "", nom .. " : page vide")
	end
	-- l'inventaire entier, comme unified_inventory le dessine : le picto livre pour elle, rien pour les autres
	local rang
	for i, b in ipairs(ui.buttons) do if b == bouton then rang = i end end
	local reglage = ui.get_setting -- (nos joueurs d'essai ne sont pas connectés : réglages par défaut)
	ui.get_setting = function() return nil end
	local LIVRE = "image_button%[[^%]]*default_book_written%.png;amebots_soir;"
	check(ui.get_formspec(joueur("itest_admin"), "amebots_soir"):find(LIVRE) ~= nil,
		("le picto livre se dessine pour l'administratrice (bouton %d sur %d)"):format(rang, #ui.buttons))
	for _, nom in ipairs({ "itest_confiance", "alice" }) do
		check(not ui.get_formspec(joueur(nom), "amebots_soir"):find("default_book_written", 1, true),
			nom .. " : pas de livre")
	end
	ui.get_setting = reglage
	for _, style in ipairs({ "style_full", "style_lite" }) do
		local s = table.copy(ui[style])
		s.is_lite_mode = style == "style_lite"
		amebots.page_soir.clic("itest_admin", { amebots_soir_1 = "x" })
		local fs = ui.pages.amebots_soir.get_formspec(joueur("itest_admin"), s).formspec
		check(fs:find("hypertext[", 1, true) ~= nil and fs:find("Pioche", 1, true) ~= nil, "la page se dessine : " .. style)
	end
	next_step()
end)

step("journal du soir : au lit", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	local sommeil, lit = amebots.sommeil, amebots.lit
	local INGE = bot("Inge")
	local place = amebots.presence.place_base(GALENE)
	core.load_area(vector.subtract(place, 20), vector.add(place, 20))
	-- la base : un pré plat, et sa zone, que l'administratrice ouvre
	boite({ place.x - 14, place.y - 3, place.z - 14 }, { place.x + 14, place.y - 1, place.z + 14 },
		"default:dirt_with_grass")
	boite({ place.x - 14, place.y, place.z - 14 }, { place.x + 14, place.y + 20, place.z + 14 }, "air")
	-- une branche enneigée au-dessus de la place de Sillon : ce n'est pas le sol
	local la = amebots.presence.place_base(SILLON)
	core.set_node({ x = la.x, y = place.y + 11, z = la.z }, { name = "default:pine_needles" })
	core.set_node({ x = la.x, y = place.y + 12, z = la.z }, { name = "default:snow" })
	for _, z in pairs(amebots.zones.zones()) do if z.type == "base" then amebots.zones.fermer(z.id) end end
	amebots.zones.ouvrir(amebots.fiches.par_nom[ARCHI], "base", vector.subtract(place, 13), vector.add(place, 13), {},
		"itest")
	local inv = amebots.actions.inventaire
	-- Pioche : le sac plein ; Galène : de la laine à elle
	for i = 1, 32 do inv.get(PIOCHE):set_stack("main", i, ItemStack("default:cobble 99")) end
	inv.get(GALENE):set_list("main", {})
	inv.get(GALENE):add_item("main", ItemStack("wool:white 3"))
	local corps, prets = amebots.presence.entite, 0
	local quatre = { PIOCHE, GALENE, SILLON, INGE }
	-- dans le pré, pas au fond de la galerie murée des portraits : ils rentrent à pied, jamais d'un coup
	for i, b in ipairs(quatre) do h.poser_corps(b, { x = place.x - 10 + 4 * i, y = place.y + 0.5, z = place.z + 9 }) end
	for _, b in ipairs(quatre) do sommeil.preparer(b, function() prets = prets + 1 end) end
	wait_for(function() return prets == 4 or nil end, 90, function(faits)
		check(faits == true, "quatre bots se sont fait un lit (" .. prets .. ")")
		local places = {}
		for _, b in ipairs(quatre) do
			local p = lit.position(b)
			local n = p and core.get_node(p)
			local tete = p and vector.add(p, core.facedir_to_dir(n.param2))
			check(p ~= nil and core.get_node(tete).name == "beds:bed_top" and not places[core.pos_to_string(p)],
				b .. " a le sien, pied et tête : " .. (p and core.pos_to_string(p) or "aucun"))
			if p then places[core.pos_to_string(p)] = true end
			check(p ~= nil and p.y == place.y, b .. " : posé au sol")
			check(inv.porte(b, "beds:bed_bottom") == 0 and inv.porte(b, "wool:white") == 0,
				b .. " : rien de trop dans son sac")
			check(amebots.esprit.outils(amebots.fiches.par_nom[b]).defs.faire_lit == nil, b .. " : l'outil n'est plus proposé")
		end
		check(inv.porte(PIOCHE, "default:cobble") == 32 * 99, "le sac plein de Pioche : rien de perdu")
		local fabrique = {}
		for _, b in ipairs(quatre) do for _, s in ipairs(amebots.esprit.memoire.liste(b)) do
			if s.texte == "Je me suis fait un lit, à la base." then fabrique[b] = true end
		end end
		check(fabrique[PIOCHE] and fabrique[GALENE] and fabrique[SILLON] and fabrique[INGE], "chacun s'en souvient")
		-- la recette laisse une planche (un tronc en donne quatre) ; Inge a reçu le sien tout fait
		check(inv.porte(GALENE, "default:wood") == 1 and inv.porte(SILLON, "default:wood") == 1
			and inv.porte(INGE, "default:wood") == 0, "ils l'ont fabriqué à l'établi, sauf Inge, qui l'a reçu")
		check(not amebots.e.bots[PIOCHE].quarantaine and not amebots.e.bots[INGE].quarantaine,
			"la sentinelle n'a rien à redire")
		for _, b in ipairs(quatre) do sommeil.coucher(b) end
		local function au_lit(b)
			local o, p = corps.objet(b), lit.position(b)
			return o and p and vector.distance(o:get_pos(), p) < 0.8
		end
		wait_for(function()
			return au_lit(PIOCHE) and au_lit(GALENE) and au_lit(SILLON) and au_lit(INGE) and true or nil
		end, 40, function(couches)
			check(couches == true, "chacun dans son lit")
			core.after(3, function()
				check(au_lit(PIOCHE) and au_lit(GALENE) and au_lit(INGE) and sommeil.dort(INGE), "et ils y restent")
				check(tape("itest_admin", "/amebots status"):find("au lit", 1, true) ~= nil, "/amebots status le dit")
				local anim = corps.objet(GALENE):get_animation()
				local lay = player_api.registered_models["character.b3d"].animations.lay -- luacheck: ignore
				check(anim.x == lay.x and anim.y == lay.y, "allongée")
				amebots.oeil.photographier(amebots.oeil.lire_zone(vector.subtract(place, 7), vector.add(place, 7)),
					{ azimut = 38, hauteur = 40, ciel = amebots.oeil.rendu.SOIR }, function(png)
					local f = png and io.open(core.get_worldpath() .. "/soir_lits.png", "wb")
					if f then f:write(png); f:close() end
					-- le lit s'annule comme n'importe quel bloc posé
					tape("itest_admin", "/amebots annuler Galène 5")
					check(lit.position(GALENE) == nil and lit.position(PIOCHE) ~= nil,
						"le lit de Galène annulé, pas celui de Pioche")
					for _, b in ipairs(quatre) do sommeil.reveiller(b) end
					next_step()
				end)
			end)
		end)
	end)
end)

-- L'entrepôt par rayons (administratrice, 2026-12-31) : Pioche, le sac plein, range tout ; ce qui traînait dans le
-- premier coffre rejoint son rayon ; rien ne se perd, et la roche ne se jette pas.
local function entrepot(suite)
	local inv, coffre = amebots.actions.inventaire, amebots.coffre
	local defs = amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs
	local sac, premier = inv.get(PIOCHE), coffre.position()
	local un = core.get_meta(premier):get_inventory()
	for _, p in ipairs({ "default:cobble 60", "default:gravel 20", "default:coal_lump 5", "default:apple 4" }) do
		un:add_item("main", p)
	end
	for _, p in ipairs({ "default:cobble 495", "default:dirt 50", "default:coal_lump 30", "default:iron_lump 20",
		"default:tree 10", "default:apple 9" }) do
		sac:add_item("main", p)
	end
	local function total(nom)
		return (coffre.contenu()[nom] or 0) + inv.porte(PIOCHE, nom)
	end
	local avant = {}
	for _, nom in ipairs({ "default:cobble", "default:gravel", "default:dirt", "default:coal_lump", "default:iron_lump",
		"default:apple", "default:pick_stone" }) do avant[nom] = total(nom) end -- (le bois, lui, sert aux coffres)
	check(not defs.jeter.executer(PIOCHE, { objet = "default:cobble" }).ok, "le pavé ne se jette pas")
	local fin, dit
	local r = defs.coffre.executer(PIOCHE, { operation = "deposer" }, function(ok, d) fin, dit = ok, d end)
	check(r.ok, "Pioche va tout ranger (" .. tostring(r.resume) .. ")")
	wait_for(function() return fin ~= nil end, 90, function()
		check(fin == true, "tout est rangé (" .. tostring(dit) .. ")")
		local rayons, melange = {}, {}
		for _, c in ipairs(coffre.tous()) do
			rayons[#rayons + 1] = c.rayon .. " " .. core.pos_to_string(c.pos)
			for nom in pairs(coffre.contenu(c.pos)) do
				if coffre.rayon_de(nom) ~= c.rayon then melange[#melange + 1] = nom .. " dans " .. c.rayon end
			end
			local noms, triees = {}, true
			for _, p in ipairs(core.get_meta(c.pos):get_inventory():get_list("main")) do noms[#noms + 1] = p:get_name() end
			for i = 2, #noms do triees = triees and (noms[i] == "" or noms[i - 1] ~= "" and noms[i - 1] <= noms[i]) end
			check(triees, "coffre en ordre : " .. c.rayon)
		end
		check(#rayons == 4, "quatre rayons (" .. table.concat(rayons, ", ") .. ")")
		check(#melange == 0, "chaque chose à sa place " .. table.concat(melange, ", "))
		for nom, n in pairs(avant) do check(total(nom) == n, ("rien de perdu : %d × %s"):format(n, nom)) end
		check(inv.porte(PIOCHE, "default:cobble") == 40 and inv.porte(PIOCHE, "default:pick_stone") >= 1,
			("il garde ses outils et un peu de pavé (%d)"):format(inv.porte(PIOCHE, "default:cobble")))
		check(not (amebots.e.bots[PIOCHE] or {}).quarantaine, "sans quarantaine")
		local pris
		local g = amebots.esprit.outils(amebots.fiches.par_nom[GALENE]).defs.coffre.executer(GALENE,
			{ operation = "prendre", objet = "default:coal_lump", quantite = 10 }, function(ok, d) pris, dit = ok, d end)
		if not g.ok then pris, dit = false, g.resume end
		wait_for(function() return pris ~= nil end, 40, function()
			check(pris == true and inv.porte(GALENE, "default:coal_lump") >= 10,
				"Galène y prend dix charbons (" .. tostring(dit) .. ")")
			suite()
		end)
	end)
end

-- Comme au premier démarrage du mod : rien à la base, rien dans les sacs, aucune zone, et personne n'intervient.
step("installation : la base et de quoi vivre", function(next_step)
	tape("itest_admin", "/amebots reprendre tous")
	local ins, zones, inv = amebots.installation, amebots.zones, amebots.actions.inventaire
	local place = amebots.presence.place_base(ARCHI)
	core.load_area(vector.subtract(place, 24), vector.add(place, 24))
	-- un pré ; amebots_itest_sauvage : la forêt telle qu'elle est (AMEBOTS_ITEST_SAUVAGE=1)
	if not core.settings:get_bool("amebots_itest_sauvage", false) then
		boite({ place.x - 18, place.y - 3, place.z - 18 }, { place.x + 18, place.y - 1, place.z + 18 },
			"default:dirt_with_grass")
		boite({ place.x - 18, place.y, place.z - 18 }, { place.x + 18, place.y + 14, place.z + 18 }, "air")
	end
	for _, z in pairs(table.copy(zones.zones())) do zones.fermer(z.id) end
	zones.reperes().entrepot, zones.reperes()["garde-manger"] = nil, nil
	for _, f in ipairs(amebots.fiches.liste) do
		amebots.stockage:set_string("lit:" .. f.nom, "")
		amebots.stockage:set_string("four:" .. f.nom, "")
		inv.get(f.nom):set_list("main", {})
		h.poser_corps(f.nom, vector.add(amebots.presence.place_base(f.nom), { x = 0, y = -0.5, z = 0 }))
	end
	ins.oublier()
	amebots.cfg.installation = true
	check(ins.attend(PIOCHE), "la prise de poste attend")
	local t0 = core.get_us_time()
	wait_for(function()
		for _, f in ipairs(amebots.fiches.liste) do if not ins.fini(f.nom) then return nil end end
		return true
	end, 100, function(installes)
		amebots.cfg.installation = false
		check(installes == true, ("les sept sont installés en %d s"):format((core.get_us_time() - t0) / 1e6))
		local bases, base = 0, nil
		for _, z in pairs(zones.zones()) do if z.type == "base" then bases, base = bases + 1, z end end
		check(bases == 1 and base.ouverte_par == "installation" and base.p2.x - base.p1.x == 31,
			"la base s'est ouverte seule")
		check(amebots.coffre.position() ~= nil, "un entrepôt pour tous")
		local coffres = #core.find_nodes_in_area(base.p1, base.p2, { "default:chest", "default:chest_locked" })
		check(coffres == 1, "un seul coffre (" .. coffres .. ")")
		for _, f in ipairs(amebots.fiches.liste) do
			local b, il_manque = f.nom, {}
			for _, o in ipairs({ "default:pick_stone", "default:axe_stone", "default:shovel_stone", "default:torch" }) do
				if inv.porte(b, o) < 1 then il_manque[#il_manque + 1] = o end
			end
			local four = amebots.four.position(b)
			if not four or not amebots.four.FOURS[core.get_node(four).name] then il_manque[#il_manque + 1] = "four" end
			if not amebots.lit.position(b) then il_manque[#il_manque + 1] = "lit" end
			check(#il_manque == 0, f.surnom .. " a ses outils, ses torches, son four et son lit "
				.. table.concat(il_manque, ", "))
			check(not (amebots.e.bots[b] or {}).quarantaine and not ins.attend(b), f.surnom .. " : libre de prendre son poste")
		end
		-- la première arrivée sur un serveur qui donne des objets de départ : le vrai mod, sa vraie liste
		local avant = core.settings:get("give_initial_stuff")
		core.settings:set_bool("give_initial_stuff", true)
		amebots.stockage:set_string("installe:" .. GALENE, "")
		inv.get(GALENE):set_list("main", {})
		local recu = ins.depart(GALENE) or {}
		check(#recu >= 3 and inv.porte(GALENE, "default:pick_steel") == 1 and ins.depart(GALENE) == nil,
			"objets de départ, une seule fois : " .. table.concat(recu, ", "))
		if avant then core.settings:set("give_initial_stuff", avant) else core.settings:remove("give_initial_stuff") end
		entrepot(function()
			-- l'administratrice ferme la base : elle ne se rouvre pas dans son dos
			zones.fermer(base.id)
			amebots.cfg.installation = true
			core.after(4, function()
				amebots.cfg.installation = false
				local encore = false
				for _, z in pairs(zones.zones()) do encore = encore or z.type == "base" end
				check(not encore, "fermée par l'administratrice, la base le reste")
				amebots.oeil.photographier(amebots.oeil.lire_zone(vector.subtract(place, { x = 9, y = 1, z = 9 }),
					vector.add(place, { x = 13, y = 4, z = 11 })), { azimut = 38, hauteur = 42, ciel = amebots.oeil.rendu.SOIR },
					function(png)
						local f = png and io.open(core.get_worldpath() .. "/soir_base.png", "wb")
						if f then f:write(png); f:close() end
						next_step()
					end)
			end)
		end)
	end)
end)
