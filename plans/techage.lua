-- Techage dans le catalogue d'Inge (docs/OUTILS.md §6 ; jalon J9c) : logique pure, testable sans moteur. Lu dans les
-- sources de techage, tubelib2 et networks. Fusionné dans plans/machines.lua, qui dit le sens des champs communs.
-- Absent exprès :
--   tout ce qui change le monde de lui-même (garde.lua, AUTONOMES) : carrière, derrick, blocs mobiles, et donc la
--     filière du pétrole ; les blocs qui prennent du code libre (contrôleurs ICTA et Lua, terminaux) ;
--   l'éolienne, qui veut 41 × 41 blocs d'océan ; le moulin à eau ; le TA5 (collisionneur, fusion, téléporteurs).
-- Le premier âge fond le fer et l'acier sur de vraies flammes : permis depuis le 2026-12-23 (décision de
-- l'administratrice : sur son serveur, le feu ne se propage pas).
local M = {}

-- ku : par type de liaison, + produit, − consomme (techage compte en ku) ; tourne : les liaisons vers lesquelles la
-- machine se tourne ; pieces : un assemblage, { noeud, x (droite), y, z (fond), rotation, cases = { case que le mod
-- remplit lui-même } }, la première est celle qu'on désigne ; foyer, chaudiere, moteur : numéros de pièces ;
-- marche : comment on la met en route (« menu », « clic », « lampe », « vapeur », « foyer ») ; atelier : comment on
-- l'alimente (« tri » : un objet, ce qu'elle en fait ; « produit » : on nomme ce qu'on veut ; « creuset » : à fondre) ;
-- commande : envoie des ordres à distance ; numero : en reçoit ; ciel : ses panneaux doivent voir
-- le ciel ; pousse : pousse les objets dans les tubes.
M.CATALOGUE = {
	machine_vapeur = { noeud = "techage:firebox", nom = "machine à vapeur", lourd = true, ku = { axe = 25 },
		tourne = { "axe" }, marche = "vapeur", foyer = 1, chaudiere = 3, moteur = 5, pieces = {
			{ "techage:firebox", 0, 0, 0, 0 }, { "techage:boiler1", 0, 1, 0, 0 }, { "techage:boiler2", 0, 2, 0, 0 },
			{ "techage:cylinder", 3, 0, 0, 0 }, { "techage:flywheel", 4, 0, 0, 0 },
			{ "techage:steam_pipeS", 0, 3, 0 }, { "techage:steam_pipeS", 1, 3, 0 }, { "techage:steam_pipeS", 2, 3, 0 },
			{ "techage:steam_pipeS", 2, 2, 0 }, { "techage:steam_pipeS", 2, 1, 0 }, { "techage:steam_pipeS", 2, 0, 0 } } },
	alternateur = { noeud = "techage:ta2_generator_off", nom = "alternateur (axe → électricité)", lourd = true,
		ku = { axe = -20, cable_ta = 16 }, tourne = { "axe", "cable_ta" } },
	-- la chaudière du haut et celle du bas tournent leurs trous l'une vers la turbine, l'autre vers le retour d'eau
	centrale_charbon = { noeud = "techage:coalfirebox", nom = "centrale au charbon", lourd = true,
		ku = { cable_ta = 80 }, tourne = { "cable_ta" }, marche = "vapeur", foyer = 1, chaudiere = 3, moteur = 5, pieces = {
			{ "techage:coalfirebox", 0, 0, 0, 0, cases = { { 0, 0, -1 } } }, { "techage:coalboiler_base", 0, 1, 0, 1 },
			{ "techage:coalboiler_top", 0, 2, 0, 3 }, { "techage:turbine", 3, 0, 0, 0 },
			{ "techage:generator", 4, 0, 0, 0 }, { "techage:cooler", 4, 2, 0, 0 },
			{ "techage:steam_pipeS", 1, 2, 0 }, { "techage:steam_pipeS", 2, 2, 0 }, { "techage:steam_pipeS", 2, 1, 0 },
			{ "techage:steam_pipeS", 2, 0, 0 }, { "techage:steam_pipeS", 3, 1, 0 }, { "techage:steam_pipeS", 3, 2, 0 },
			{ "techage:steam_pipeS", 5, 2, 0 }, { "techage:steam_pipeS", 5, 3, 0 }, { "techage:steam_pipeS", 4, 3, 0 },
			{ "techage:steam_pipeS", 3, 3, 0 }, { "techage:steam_pipeS", 2, 3, 0 }, { "techage:steam_pipeS", 1, 3, 0 },
			{ "techage:steam_pipeS", 0, 3, 0 }, { "techage:steam_pipeS", -1, 3, 0 }, { "techage:steam_pipeS", -1, 2, 0 },
			{ "techage:steam_pipeS", -1, 1, 0 } } },
	champ_solaire = { noeud = "techage:ta4_solar_inverter", nom = "champ solaire et son onduleur", lourd = true,
		ku = { cable_ta = 15 }, chaleur = true, soleil = true, tourne = { "cable_ta" }, marche = "menu", ciel = true,
		pieces = { { "techage:ta4_solar_inverter", 0, 0, 0, 1 } } },
	accumulateur = { noeud = "techage:ta3_akku", nom = "accumulateur", lourd = true, ku = { cable_ta = 0 },
		reserve = 2000, tourne = { "cable_ta" }, marche = "menu", numero = true },
	four_industriel = { noeud = "techage:ta3_furnace_pas", nom = "four industriel électrique", lourd = true,
		ku = { cable_ta = -14 }, tourne = { "tube_ta" }, marche = "menu", atelier = "tri", numero = true, moteur = 2,
		pieces = { { "techage:furnace_heater", 0, 0, 0, 0 }, { "techage:ta3_furnace_pas", 0, 1, 0, 0 } } },
	lampe_ta = { noeud = "techage:simplelamp_off", nom = "lampe électrique techage", ku = { cable_ta = -0.5 },
		lumiere = 14, marche = "lampe" },
	electrolyseur = { noeud = "techage:ta4_electrolyzer", nom = "électrolyseur (courant → hydrogène)", lourd = true,
		ku = { cable_ta = -35 }, tourne = { "cable_ta", "tuyau_ta" }, marche = "menu", numero = true },
	pile_hydrogene = { noeud = "techage:ta4_fuelcell", nom = "pile à hydrogène", lourd = true, ku = { cable_ta = 34 },
		tourne = { "tuyau_ta", "cable_ta" }, marche = "menu", numero = true },
	reservoir_ta = { noeud = "techage:ta4_tank", nom = "réservoir", lourd = true, numero = true },
	pompe_ta = { noeud = "techage:t4_pump", nom = "pompe", lourd = true, tourne = { "tuyau_ta" }, marche = "clic",
		numero = true },

	bouton_ta = { noeud = "techage:ta3_button_off", nom = "bouton (marche / arrêt à distance)", commande = true },
	detecteur_joueur_ta = { noeud = "techage:ta3_playerdetector_off", nom = "détecteur de joueur techage", lourd = true,
		commande = true },
	detecteur_lumiere_ta = { noeud = "techage:ta3_lightdetector_off",
		nom = "détecteur de lumière (marche s'il fait clair)", lourd = true, commande = true, lumiere_vue = true },
	temoin_ta = { noeud = "techage:color_lamp_off", nom = "lampe témoin (s'allume sur ordre)", numero = true,
		lumiere = 10 },
	ecran_ta = { noeud = "techage:ta4_display", nom = "écran techage", pose = "mural", mur = true },
}

-- Le premier âge : deux maçonneries autour d'un allumeur, que l'on enflamme au briquet. rayon : leur emprise autour du
-- centre ; nomme : la pièce qui les désigne au registre ; explicite : inscrites seulement une fois montées (un
-- allumeur posé seul n'est pas une meule) ; sol : ce qu'il leur faut dessous ; devient : ce que le mod fait de la
-- première pièce ; apres : pièces posées une fois le feu pris ; vides : cases à laisser libres (la flamme).
-- La meule (charcoalpile.lua) : 26 planches autour de l'allumeur, une couche de terre partout. On l'allume par une
-- ouverture, que l'on referme dans les vingt secondes ; vingt minutes après, neuf blocs de charbon de bois.
local function meule()
	local pieces, fin = { { "techage:lighter", 0, 0, 0 } }, {}
	for _, cote in ipairs({ { 1, 2 }, { -2, 0 } }) do -- la moitié du fond, de derrière ; puis celle de devant
		for y = 0, 3 do
			for x = -2, 2 do
				for z = cote[1], cote[2] do
					local dedans = y < 3 and math.max(math.abs(x), math.abs(z)) < 2
					local p = { dedans and "group:wood" or "default:dirt", x, y, z }
					if x == 0 and y == 0 and z < 0 then
						p.apres = true
						table.insert(fin, 1, p) -- la planche, puis la terre
					elseif not (x == 0 and y == 0 and z == 0) then
						pieces[#pieces + 1] = p
					end
				end
			end
		end
	end
	for _, p in ipairs(fin) do pieces[#pieces + 1] = p end
	return pieces
end
M.CATALOGUE.meule = { noeud = "techage:lighter", nom = "meule à charbon de bois (20 minutes)", lourd = true,
	rayon = 2, sol = "terre", explicite = true, allume = true, devient = "techage:charcoal", brule = 1200,
	pieces = meule() }

-- Le haut fourneau (coalburner.lua) : une cheminée de pavé pleine de charbon de bois, une flamme au sommet, le creuset
-- au-dessus. Sept de haut : assez chaud pour le fer (5) et pour l'acier (7). Il brûle vingt minutes.
local CHAUFFE = 7
local function fourneau()
	local pieces = { { "techage:lighter", 0, 0, 0 } }
	for y = 0, CHAUFFE do
		if y > 0 then pieces[#pieces + 1] = { "techage:charcoal", 0, y, 0 } end
		for x = -1, 1 do
			for z = -1, 1 do -- en bas, devant : la prise d'air, qui reste ouverte
				if not (x == 0 and z == 0) and not (x == 0 and y == 0 and z == -1) then
					pieces[#pieces + 1] = { "default:cobble", x, y, z }
				end
			end
		end
	end
	pieces[#pieces + 1] = { "techage:meltingpot", 0, CHAUFFE + 2, 0,
		vides = { { 0, CHAUFFE + 1, 0 }, { 0, 0, -1 } } }
	return pieces
end
M.CATALOGUE.haut_fourneau = { noeud = "techage:meltingpot", nom = "haut fourneau au charbon de bois", lourd = true,
	rayon = 1, allume = true, marche = "foyer", moteur = 1, atelier = "creuset", pieces = fourneau() }
M.CATALOGUE.haut_fourneau.nomme = #M.CATALOGUE.haut_fourneau.pieces

-- Le champ solaire : quatre rangées de panneaux derrière l'onduleur (12 blocs d'étendue au plus : ils doivent rester
-- chargés ensemble).
for i = 1, 5 do
	local p = M.CATALOGUE.champ_solaire.pieces
	p[#p + 1] = { "techage:ta4_solar_carrier", 0, 0, i, 0 }
	p[#p + 1] = { "techage:ta4_solar_module", -1, 0, i, 1 }
	p[#p + 1] = { "techage:ta4_solar_module", 1, 0, i, 3 }
end

-- Les mêmes machines existent en plusieurs âges : au TA2 elles tournent sur un axe, ensuite au courant.
local AGES = {
	{ role = "broyeur", noeud = "grinder", nom = "broyeur", ku = { 4, 6, 9 }, atelier = "tri" },
	{ role = "tamis", noeud = "gravelsieve", nom = "tamis à gravier", ku = { 3, 4, 5 }, atelier = "tri" },
	{ role = "electronique", noeud = "electronic_fab", nom = "usine d'électronique", ku = { 8, 12, 12 },
		atelier = "produit" },
	{ role = "pousseur", noeud = "pusher", nom = "pousseur (fait avancer les objets dans les tubes)", pousse = true },
}
for _, a in ipairs(AGES) do
	for age = 2, 4 do
		local d = { noeud = ("techage:ta%d_%s_pas"):format(age, a.noeud), nom = ("%s TA%d"):format(a.nom, age), lourd = true,
			tourne = { "tube_ta" }, atelier = a.atelier, pousse = a.pousse, numero = age > 2,
			marche = (a.pousse and age < 4) and "clic" or "menu" }
		if a.ku then d.ku = { [age == 2 and "axe" or "cable_ta"] = -a.ku[age - 1] } end
		M.CATALOGUE[a.role .. "_ta" .. age] = d
	end
end

-- Liaisons de tubelib2 : chaque tronçon n'a que deux bouts. Un branchement veut une jonction ; un axe en veut une
-- aussi à chaque coude, et n'en admet pas plus de dix d'affilée. ligne : le réseau du mod (techage.<ligne>).
local SIX = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }
M.LIAISONS = {
	axe = { objet = "techage:axle", nom = "axe", voisins = SIX, contact = true, ligne = "Axle",
		jonction = "techage:gearbox", coude = true, droit = 9, perte = 1, virage = 1.5 },
	cable_ta = { objet = "techage:electric_cableS", nom = "câble techage", voisins = SIX, contact = true,
		ligne = "ElectricCable", jonction = "techage:electric_junction0", virage = 0.4 },
	tube_ta = { objet = "techage:tubeS", nom = "tube techage", voisins = SIX, contact = true, ligne = "Tube",
		virage = 0.4 },
	tuyau_ta = { objet = "techage:ta3_pipeS", nom = "tuyau", voisins = SIX, contact = true, ligne = "LiquidPipe",
		jonction = "techage:ta3_junctionpipe25", virage = 0.4 },
	-- un ordre à distance, par numéro : rien à poser
	commande = { nom = "ordre à distance", voisins = {}, contact = false, radio = true },
}

-- Familles de nœuds (plans/machines.lua) : droit ou coudé, en marche ou non, jonction selon ses voisins.
M.FAMILLES = {
	{ "^(techage:[%w_]*cable)[SA]$", "%1" },
	{ "^(techage:[%w_]*tube)[SA]$", "%1" },
	{ "^(techage:[%w_]*pipe)[SA]$", "%1" },
	{ "^(techage:electric_junction)%d+$", "%1" },
	{ "^(techage:ta3_junctionpipe)%d+$", "%1" },
	{ "^(techage:ta%d_[%l_]-)_pas$", "%1" },
	{ "^techage:coal_lighter_burn$", "techage:lighter" }, -- le feu du premier âge, de l'allumeur aux cendres
	{ "^techage:lighter_burn$", "techage:lighter" },
	{ "^techage:ash$", "techage:lighter" },
	{ "^techage:charcoal_burn$", "techage:charcoal" },
	{ "^(techage:meltingpot)_active$", "%1" },
	{ "^(techage:ta%d_[%l_]-)_act$", "%1" },
	{ "^(techage:[%w_]-)_off$", "%1" },
	{ "^(techage:[%w_]-)_on$", "%1" },
}

return M
