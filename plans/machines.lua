-- Catalogue des machines d'Inge (docs/OUTILS.md §6 ; jalon J9) : logique pure, testable sans moteur. Un rôle -> le nœud
-- réel, ce qu'il produit ou consomme, ce qu'on peut y régler. Lu dans les sources de technic, mesecons, digilines et
-- pipeworks ; un rôle n'est proposé que si son nœud existe sur ce serveur (corps/machines.lua).
-- Techage a son fichier, plans/techage.lua, fusionné ici : autre courant, autres câbles (une « filière » à part).
-- Absent exprès : tout ce qui change le monde de lui-même, sans passer par garde.lua — piston, bloc mobile, déployeur,
-- casse-blocs, carrière, champ de force, et la lampe LV de technic, qui remplit 147 cases de lumière invisible ; et le
-- réacteur nucléaire (sa fusion produit du corium, exclu par l'administratrice).
local M = {}

-- noeud ; nom (en clair) ; lourd : compte dans le plafond de machines de la zone (amebots_max_machines_zone) ;
-- pose : « sol » (défaut), « mural » (nœud wallmounted : sol, mur ou plafond), « cable » (sur un câble) ;
-- eu : + produit, − consomme (EU par seconde, technic) ; soleil : seulement le jour ;
-- recette : type de recette de technic ; cases : objets d'entrée ; vitesse ; feu : liste du combustible, s'il en faut ;
-- charge : la case où l'on recharge un outil ; canal : canal digiline par défaut ; programme : contrôleur Lua.
M.CATALOGUE = {
	four_alliage_charbon = { noeud = "technic:coal_alloy_furnace", nom = "four à alliage au charbon", lourd = true,
		recette = "alloy", cases = 2, vitesse = 1, feu = "fuel" },
	generateur = { noeud = "technic:lv_generator", nom = "générateur LV", lourd = true, eu = 200, feu = "src" },
	panneau_solaire = { noeud = "technic:solar_panel", nom = "petit panneau solaire", lourd = true, eu = 200, pente = 3,
		soleil = true },
	centrale_solaire = { noeud = "technic:solar_array_lv", nom = "grand panneau solaire LV", lourd = true, eu = 500,
		pente = 10, soleil = true },
	poste_commutation = { noeud = "technic:switching_station", nom = "poste de commutation", lourd = true,
		pose = "cable" },
	batterie = { noeud = "technic:lv_battery_box0", nom = "boîte à batteries LV", lourd = true, charge = "src",
		reserve = 40000 },
	four_electrique = { noeud = "technic:lv_electric_furnace", nom = "four électrique LV", lourd = true, eu = -300,
		recette = "cooking", cases = 1, vitesse = 2 },
	broyeur = { noeud = "technic:lv_grinder", nom = "broyeur LV", lourd = true, eu = -200, recette = "grinding",
		cases = 1, vitesse = 1 },
	four_alliage = { noeud = "technic:lv_alloy_furnace", nom = "four à alliage LV", lourd = true, eu = -300,
		recette = "alloy", cases = 2, vitesse = 1 },
	extracteur = { noeud = "technic:lv_extractor", nom = "extracteur LV", lourd = true, eu = -300, recette = "extracting",
		cases = 1, vitesse = 1 },
	compresseur = { noeud = "technic:lv_compressor", nom = "compresseur LV", lourd = true, eu = -300,
		recette = "compressing", cases = 1, vitesse = 1 },
	led = { noeud = "technic:lv_led", nom = "LED LV", eu = -5, lumiere = 9 },

	interrupteur = { noeud = "mesecons_switch:mesecon_switch_off", nom = "interrupteur", sortie = true },
	plaque_pression = { noeud = "mesecons_pressureplates:pressure_plate_stone_off", nom = "plaque de pression",
		sortie = true },
	detecteur_joueur = { noeud = "mesecons_detector:object_detector_off", nom = "détecteur de joueur", lourd = true,
		sortie = true },
	cellule_solaire = { noeud = "mesecons_solarpanel:solar_panel_off", nom = "cellule solaire (signal le jour)",
		pose = "mural", sortie = true, lumiere_vue = true },
	inverseur = { noeud = "mesecons_gates:not_off", nom = "inverseur", sortie = true, entree = true, porte = true },
	porte_et = { noeud = "mesecons_gates:and_off", nom = "porte ET", sortie = true, entree = true, porte = true },
	porte_ou = { noeud = "mesecons_gates:or_off", nom = "porte OU", sortie = true, entree = true, porte = true },
	lampe = { noeud = "mesecons_lamp:lamp_off", nom = "lampe à signal", pose = "mural", entree = true, lumiere = 14 },
	controleur = { noeud = "mesecons_luacontroller:luacontroller0000", nom = "contrôleur", lourd = true, sortie = true,
		entree = true, programme = true },

	ecran = { noeud = "digilines:lcd", nom = "écran", pose = "mural", mur = true, canal = "ecran" },
	horloge = { noeud = "digilines:rtc", nom = "horloge", canal = "horloge" },
	capteur_lumiere = { noeud = "digilines:lightsensor", nom = "capteur de lumière", canal = "lumiere",
		lumiere_vue = true },

	coffre = { noeud = "default:chest", nom = "coffre", contenant = true },
	injecteur = { noeud = "pipeworks:filter", nom = "injecteur (un objet par signal)", lourd = true, entree = true,
		injecte = true },
	-- son contrôleur : toute la machinerie vient d'un modèle (modeles/ascenseur.lua, outil installer_ascenseur)
	ascenseur = { noeud = "celevator:controller", nom = "ascenseur", lourd = true, a_part = true },
	-- ceux d'un télésiège (J9b, Treuil) : posés par motoriser, jamais proposés à Inge, qui les raccorde
	moteur_telesiege = { noeud = "power_generators:electric_engine_400", nom = "moteur de télésiège", lourd = true,
		eu = -400, a_part = true, filiere = "telesiege" },
	gros_moteur_telesiege = { noeud = "power_generators:electric_engine_800", nom = "gros moteur de télésiège",
		lourd = true, eu = -800, a_part = true, filiere = "telesiege" },
	ordinateur = { noeud = "laptop:cube_off", nom = "ordinateur", eu = -150 },
}

-- Types de liaison : l'objet posé, et les voisins qu'un tronçon relie. Le fil de mesecons et celui de digilines montent
-- et descendent en escalier (mesecons/presets.lua, digilines/presetrules.lua), jamais à la verticale ; câble et tube
-- relient leurs six faces.
local SIX = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }
local DOUZE = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 1, 1, 0 }, { 1, -1, 0 }, { -1, 1, 0 },
	{ -1, -1, 0 }, { 0, 1, 1 }, { 0, -1, 1 }, { 0, 1, -1 }, { 0, -1, -1 } }
M.LIAISONS = {
	cable_lv = { objet = "technic:lv_cable", nom = "câble LV", voisins = SIX, contact = false },
	tube = { objet = "pipeworks:tube_1", nom = "tube", voisins = SIX, contact = true },
	fil_mesecons = { objet = "mesecons:wire_00000000_off", nom = "fil de mese", voisins = DOUZE, contact = true },
	fil_digiline = { objet = "digilines:wire_std_00000000", nom = "fil digiline", voisins = DOUZE, contact = true },
}

-- Un nœud qui change de nom sans changer de nature (allumé, relié, en marche, à moitié chargé) : le nom de sa famille,
-- ou le sien. Sert à reconnaître ce qu'un bot a posé (annulation.lua) et ce qui est déjà en place (corps/taches.lua).
local FAMILLES = {
	{ "^mesecons:wire_%d+_o[fn]f?$", "mesecons:wire" },
	{ "^digilines:wire_std_%d+$", "digilines:wire_std" },
	{ "^mesecons_luacontroller:luacontroller[%d_]+b?u?r?n?t?$", "mesecons_luacontroller:luacontroller" },
	{ "^(mesecons_[%w_]+:[%w_]-)_off_?%d*$", "%1" },
	{ "^(mesecons_[%w_]+:[%w_]-)_on_?%d*$", "%1" },
	{ "^(technic:%l+_battery_box)%d$", "%1" },
	{ "^(technic:%l+_cable_plate)_%d$", "%1" },
	{ "^(technic:[%w_]-)_active$", "%1" },
	{ "^(pipeworks:[%l_]*tube)_%d+$", "%1" },
	{ "^celevator:controller_top[%l_]*$", "celevator:controller_top" },
	{ "^celevator:controller_open$", "celevator:controller" },
	{ "^(celevator:callbutton_%l-)_[ud][po]w?n?on[%l_]*$", "%1" },
	{ "^(laptop:%l+)_o[nf]+$", "%1" },
	{ "^(streets:light_%l+)_o[nf]+$", "%1" }, -- un lampadaire, de nuit ou de jour
	{ "^(power_generators:[%w_]-)_active$", "%1" },
	{ "^(chair_lift:wheel_powered_rope)_active$", "%1" },
	{ "^(advtrains:[%l_]*signal[%l_]*)_o[nf]+$", "%1" }, -- un signal au rouge ou au vert, une croix qui clignote (J10)
	{ "^(advtrains:across)_o[nf]+$", "%1" },
	{ "^(advtrains:dtrack_sw[lr])[sc][tr]$", "%1" }, -- un aiguillage, dans ses deux positions
	{ "^(default:chest[%l_]*)_open$", "%1" },
	{ "^(default:furnace)_active$", "%1" },
}

local techage = dofile(amebots.modpath .. "/plans/techage.lua")
for role, d in pairs(techage.CATALOGUE) do
	d.filiere = "techage"
	M.CATALOGUE[role] = d
end
for type, l in pairs(techage.LIAISONS) do
	l.filiere = "techage"
	M.LIAISONS[type] = l
end
for _, f in ipairs(techage.FAMILLES) do FAMILLES[#FAMILLES + 1] = f end
M.FILIERES = { "technic", "techage" }

-- Une machine ou une liaison sert-elle dans cette filière ? Le coffre de minetest_game sert dans les deux.
function M.dans_filiere(x, filiere)
	return (x.filiere or "technic") == filiere or x.contenant == true
end

local familles = {} -- [nom] = famille : un tracé de fil la demande des milliers de fois
function M.famille(nom)
	local f = familles[nom]
	if f then return f end
	f = nom
	for _, r in ipairs(FAMILLES) do
		if nom:find(r[1]) then f = nom:gsub(r[1], r[2]); break end
	end
	familles[nom] = f
	return f
end

function M.meme(a, b) return a == b or M.famille(a) == M.famille(b) end

local par_famille
-- Rôle d'un nœud ou d'un objet (« technic:lv_grinder_active » -> « broyeur »), et sa définition ; ou nil. Un assemblage
-- se reconnaît à sa première pièce.
function M.role(nom)
	if not par_famille then
		par_famille = {}
		for role, d in pairs(M.CATALOGUE) do
			par_famille[M.famille(d.pieces and d.pieces[d.nomme or 1][1] or d.noeud)] = role
		end
	end
	local r = nom and par_famille[M.famille(nom)]
	return r, r and M.CATALOGUE[r]
end

-- Est-ce une pièce d'assemblage (la chaudière d'une machine à vapeur) ? Seule la première est au registre.
local pieces
function M.est_piece(nom)
	if not pieces then
		pieces = {}
		for _, d in pairs(M.CATALOGUE) do
			for _, p in ipairs(d.pieces or {}) do -- (la terre et le pavé d'une maçonnerie ne sont pas des machines)
				if p[1]:find("^techage:") then pieces[M.famille(p[1])] = true end
			end
		end
	end
	return pieces[M.famille(nom)] == true
end

-- D'où travailler sur la pièce i d'un assemblage, cases relatives à sa première pièce, la meilleure d'abord ; jamais
-- dedans : Inge s'enfermait dans les tuyaux de sa centrale (constaté le 2026-12-23), et une flamme brûle au sommet du
-- haut fourneau. D'une seule épaisseur, comme un mur : au sol, deux blocs devant ou derrière. Une maçonnerie : du
-- milieu d'un côté, à la hauteur de la pièce, toujours de devant quand on y arrive (sinon elle changeait de place à
-- chaque bloc). Vide : un assemblage qu'on approche comme on veut.
local HAUTEUR_YEUX, BRAS = 1.5, 3.95
function M.postes(def, i)
	local x, t = def.pieces and def.pieces[i or 1], {}
	if not x then return t end
	if def.rayon then
		local r, y = def.rayon + 1, math.max(0, x[3] - 1)
		for _, p in ipairs({ { 0, y, -r }, { 0, y, r }, { -r, y, 0 }, { r, y, 0 } }) do
			local d = (p[1] - x[2]) ^ 2 + (p[2] + HAUTEUR_YEUX - x[3]) ^ 2 + (p[3] - x[4]) ^ 2
			if d <= BRAS * BRAS then t[#t + 1] = p end
		end
		return t
	end
	for _, p in ipairs(def.pieces) do if p[4] ~= 0 then return t end end
	return #def.pieces > 2 and { { x[2], 0, -2 }, { x[2], 0, 2 } } or t
end

-- Type de liaison d'un tronçon ou d'une jonction posés (« mesecons:wire_10100000_on » -> « fil_mesecons »), ou nil.
local liaisons -- [famille] = type
function M.liaison_de(nom)
	if not liaisons then
		liaisons = {}
		for type, l in pairs(M.LIAISONS) do
			if l.objet then liaisons[M.famille(l.objet)] = type end
			if l.jonction then liaisons[M.famille(l.jonction)] = type end
		end
	end
	return liaisons[M.famille(nom)]
end

-- Une case (ou une direction) d'un assemblage dessiné pour param2 = 0, tournée comme lui (facedir).
function M.tourner(v, param2)
	local x, z = v[1], v[3]
	for _ = 1, param2 % 4 do x, z = z, -x end
	return { x, v[2], z }
end

-- Ce que produit une machine à cette hauteur, en plein jour (technic : les panneaux donnent plus en altitude, et rien
-- sous le niveau zéro).
function M.production(def, y)
	if not def.eu or def.eu <= 0 then return 0 end
	if not def.soleil then return def.eu end
	if y <= 0 then return 0 end
	return math.max(0, math.min(def.eu, (15 + y) * def.pente))
end

-- Liaisons qui portent de l'énergie : l'unité du mod, et ce qui en donne.
M.ENERGIES = {
	cable_lv = { unite = "EU", source = "un générateur ou un panneau solaire" },
	axe = { unite = "ku", source = "une machine à vapeur" },
	cable_ta = { unite = "ku", source = "une centrale au charbon, un champ solaire ou un alternateur" },
}

-- Cette machine se branche-t-elle à ce courant-là ?
function M.sur(def, type)
	if type == "cable_lv" then
		return not def.ku and (def.eu ~= nil or def.reserve ~= nil or def.pose == "cable")
	end
	return def.ku ~= nil and def.ku[type] ~= nil
end

-- Ce qu'elle y donne (+) ou y prend (−), en plein jour. chaleur : celle du lieu (les panneaux de techage donnent
-- d'autant plus qu'il fait chaud).
function M.energie(def, type, y, chaleur)
	if type == "cable_lv" then
		return (def.eu or 0) > 0 and M.production(def, y) or def.eu or 0
	end
	local ku = (def.ku or {})[type] or 0
	return def.chaleur and ku * math.max(0, math.min(100, chaleur or 50)) / 100 or ku
end

-- Bilan d'un réseau : liste = { { def, y } }. Renvoie { jour, nuit, demande, reserve }.
function M.bilan(liste, type, chaleur)
	local b = { jour = 0, nuit = 0, demande = 0, reserve = 0 }
	for _, e in ipairs(liste) do
		local p = M.energie(e.def, type or "cable_lv", e.y, chaleur)
		b.jour = b.jour + math.max(0, p)
		if not e.def.soleil then b.nuit = b.nuit + math.max(0, p) end
		b.demande = b.demande + math.max(0, -p)
		b.reserve = b.reserve + (e.def.reserve or 0)
	end
	return b
end

function M.roles(filiere)
	local t = {}
	for r, d in pairs(M.CATALOGUE) do
		if not d.a_part and (not filiere or M.dans_filiere(d, filiere)) then t[#t + 1] = r end
	end
	table.sort(t)
	return t
end

return M
