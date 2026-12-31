-- Outils d'Inge (docs/OUTILS.md §6 ; jalon J9) : poser, retirer, relier, régler, programmer, alimenter et inspecter des
-- machines, concevoir et construire des installations. Le modèle dit quoi et vers où ; installations.lua calcule les
-- cases et refuse avant la première pose ; corps/taches.lua pose bloc par bloc, par garde.lua ; corps/machines.lua
-- agit sur les machines. Aucun programme ne vient du modèle : seulement un nom de modeles/ et des paramètres bornés.
local mp = amebots.modpath
local installations = dofile(mp .. "/installations.lua")
local orienter = dofile(mp .. "/plans/orienter.lua")
local decision = dofile(mp .. "/esprit/decision.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = { installations = installations }
local S = core.get_translator("amebots")
local machines = amebots.machines
local C, ta = machines.catalogue, machines.techage
local GARDEES_MAX = 20 -- installations dans le carnet d'Inge

local aides = amebots.aides
local texte, refus, fait, nom_de, en_clair = aides.texte, aides.refus, aides.fait, aides.nom_de, aides.en_clair

-- Carnet : { suivant, liste = { ["id"] = { id, nom, but, programme, lieu, orientation, etat } } }
local function cle(bot) return "installations:" .. bot end
function M.carnet(bot)
	local c = amebots.aides.lire(cle(bot)) or {}
	c.suivant, c.liste = c.suivant or 1, c.liste or {}
	return c
end
local function ecrire(bot, c) amebots.aides.ecrire(cle(bot), c) end

local function garder(bot, fiche)
	local c = M.carnet(bot)
	fiche.id = c.suivant
	c.suivant = c.suivant + 1
	c.liste[tostring(fiche.id)] = fiche
	local n, vieille = 0, nil
	for _, f in pairs(c.liste) do
		n = n + 1
		if f.id ~= fiche.id and (not vieille or f.id < vieille) then vieille = f.id end
	end
	if n > GARDEES_MAX then c.liste[tostring(vieille)] = nil end
	ecrire(bot, c)
	return fiche.id
end

-- Pour /amebots carnet.
function M.registre(bot)
	local ids, t = {}, {}
	for _, f in pairs(M.carnet(bot).liste) do ids[#ids + 1] = f end
	table.sort(ids, function(a, b) return a.id < b.id end)
	for _, f in ipairs(ids) do t[#t + 1] = ("I%d installation « %s » : %s"):format(f.id, f.nom, f.etat or "conçue") end
	return t
end

-- Oublier un schéma ; ce qui est déjà monté reste en place.
function M.effacer(bot, id)
	local c = M.carnet(bot)
	if not c.liste[tostring(id)] then return false end
	c.liste[tostring(id)] = nil
	ecrire(bot, c)
	return true
end

-- Le monde vu par le compilateur, autour d'un lieu ; ou nil, raison.
local function monde(bot, lieu, orientation)
	lieu = vector.round(lieu)
	local zone = amebots.zones.zone_de_travail(bot, lieu)
	if not zone then return nil, S("pas ici : hors du territoire, ou en ville sans parcelle") end
	local r = installations.PORTEE + 8
	core.load_area(vector.subtract(lieu, r), vector.add(lieu, r))
	local vus, permis = {}, {} -- le même bloc est relu des centaines de fois pendant un tracé
	local climat = core.get_biome_data and core.get_biome_data(lieu)
	local siens -- ce que ce bot a posé autour, relu une fois
	local terres = {}
	for _, n in ipairs(ta.present() and techage.aAnyKindOfDirtBlocks or {}) do terres[n] = true end
	return { lieu = lieu, orientation = orientation or "sud", noeud = machines.noeud, bornes = machines.bornes,
		touche = machines.touche, place_machines = amebots.cfg.max_machines_zone - machines.compter(zone),
		jonction = ta.jonction, chaleur = climat and climat.heat or 50,
		ciel = function(p) -- à midi, le soleil arrive-t-il jusque-là ? (techage veut 14 au-dessus de ses panneaux)
			return (core.get_node_light({ x = p.x, y = p.y + 1, z = p.z }, 0.5) or 0) >= 14
		end,
		lire = function(p)
			local k = installations.reseaux.cle(p)
			if vus[k] == nil then
				local n = core.get_node_or_nil(p)
				vus[k] = n and n.name ~= "ignore" and n.name or false
			end
			return vus[k] or nil
		end,
		vide = function(n)
			local d = core.registered_nodes[n]
			return d ~= nil and d.buildable_to == true and (d.liquidtype or "none") == "none"
		end,
		solide = function(n)
			local d = core.registered_nodes[n]
			return d ~= nil and d.walkable ~= false and C.liaison_de(n) == nil
		end,
		terre = function(n) return n ~= nil and terres[n] == true end,
		matiere = function(groupe) -- le bloc de ce groupe dont il a le plus
			local g, choix, combien = groupe:match("^group:(.+)$"), nil, 0
			for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
				local n = p:get_name()
				local k = core.registered_nodes[n] and core.get_item_group(n, g) > 0
					and amebots.actions.inventaire.porte(bot, n) or 0
				if k > combien then choix, combien = n, k end
			end
			return choix or "default:" .. g
		end,
		a_lui = function(p)
			siens = siens or amebots.annulation.siens(bot, vector.subtract(lieu, r), vector.add(lieu, r),
				installations.reseaux.cle)
			return siens[installations.reseaux.cle(p)] == true
		end,
		permis = function(p)
			local k = installations.reseaux.cle(p)
			if permis[k] == nil then permis[k] = amebots.zones.permis(bot, p) end
			return permis[k]
		end }
end

-- L'atelier se note quand on y pose quelque chose : personne ne vient bâtir ou semer entre les machines. Renvoie la
-- raison si la place est à un autre.
local ATELIER = 8
local function noter_atelier(bot, lieu)
	if amebots.zones.zone_de_travail(bot, lieu).id > 0 then return nil end
	lieu = vector.round(lieu)
	return select(2, amebots.zones.reserver(bot, "atelier", { x0 = lieu.x - ATELIER, z0 = lieu.z - ATELIER,
		x1 = lieu.x + ATELIER, z1 = lieu.z + ATELIER }, lieu.y - 4, lieu.y + 24, lieu))
end

-- Ce qui manque dans le sac pour ces besoins : « 3 × Câble LV, … », ou nil.
local function manque(bot, besoins)
	local t, noms = {}, {}
	for nom in pairs(besoins) do noms[#noms + 1] = nom end
	table.sort(noms)
	for _, nom in ipairs(noms) do
		local n = besoins[nom] - amebots.actions.inventaire.porte(bot, nom)
		if n > 0 then t[#t + 1] = ("%d × %s"):format(n, nom_de(nom)) end
	end
	return #t > 0 and table.concat(t, ", ") or nil
end

M.monde, M.manque = monde, manque

local function orientable(nom)
	local p = (core.registered_nodes[nom] or {}).paramtype2
	return p == "facedir" or p == "4dir" or p == "wallmounted"
end

-- Une pièce qui remplit elle-même d'autres cases (la bouche d'une chaudière) : toutes contrôlées avant la pose.
local function etape_groupe(p, param2)
	local cases = { p.pos }
	for i, c in ipairs(p.cases) do cases[i + 1] = c end
	local function est(n) return n:find("^" .. p.nom:match("^[%w_]+:%l+")) ~= nil or n:find("firehole", 1, true) ~= nil end
	return { op = "poser", pos = p.pos, nom = p.nom, faire = function(bot, _, e)
		local n = core.get_node_or_nil(e.pos)
		if n and n.name == p.nom then return "suivante" end
		local q = amebots.presence.entite.objet(bot):get_pos()
		if vector.distance({ x = q.x, y = q.y + 1.5, z = q.z }, e.pos) > 4 then return "approcher" end
		local ok, raison = amebots.actions.placer_groupe(bot, p.nom, param2, cases, est)
		return ok and "suivante" or "echec", raison
	end }
end

-- Les étapes d'une installation compilée : machines, fils, poste de commutation (sur son câble), réglages, programmes ;
-- pour techage, les ordres à distance, puis la mise en marche.
local function etapes_de(r)
	local t, postes, meules = {}, {}, {}
	for i, p in ipairs(r.poses) do
		local param2 = orientable(p.nom) and p.param2 or nil
		local e = p.cases and p.cases[1] and etape_groupe(p, param2)
			or { op = "placer", pos = p.pos, nom = p.nom, param2 = param2 }
		for _, d in ipairs(p.postes or {}) do
			if not e.depuis and amebots.deplacement.libre(d) then e.depuis = d end
		end
		if p.allumer then -- la meule s'allume par son ouverture, puis se referme
			t[#t + 1] = { op = "allumer", pos = p.allumer, depuis = e.depuis, faire = ta.etape_allumer }
			meules[#meules + 1] = { op = "verifier", pos = p.allumer, faire = ta.etape_meule }
		end
		if p.role == "poste_commutation" then postes[#postes + 1] = e else t[#t + 1] = e end
		if meules[1] and (r.poses[i + 1] or {}).id ~= p.id then t[#t + 1] = table.remove(meules) end
	end
	for _, f in ipairs(r.fils) do
		if f.remplace then t[#t + 1] = { op = "creuser", pos = f.pos } end
		t[#t + 1] = { op = "placer", pos = f.pos, nom = f.nom }
	end
	for _, e in ipairs(postes) do t[#t + 1] = e end
	for _, x in ipairs(r.reglages) do
		t[#t + 1] = { op = "regler", pos = x.pos, faire = function(bot, _, e)
			local ok, raison = machines.regler_canal(bot, e.pos, x.valeur)
			return ok and "suivante" or "echec", raison
		end }
	end
	for _, x in ipairs(r.programmes) do
		t[#t + 1] = { op = "programmer", pos = x.pos, faire = function(bot, _, e)
			local ok, raison = machines.programmer(bot, e.pos, x.programme.modele, x.programme)
			return ok and "suivante" or "echec", raison
		end }
	end
	for _, c in ipairs(r.commandes or {}) do
		t[#t + 1] = { op = "relier", pos = c.pos, cibles = c.cibles, faire = ta.etape_commande }
	end
	for _, m in ipairs(r.marches or {}) do
		t[#t + 1] = ta.marche(m.pos, m.def)
	end
	return t
end

M.etapes_de = etapes_de

-- Ce qui n'a pas voulu démarrer, pour la phrase de fin.
local function a_lancer(t)
	if not t.a_lancer then return "" end
	return " ; pas encore en marche : " .. table.concat(t.a_lancer, ", ", 1, math.min(4, #t.a_lancer))
end

-- Lance la pose ; bilan(t) -> phrase de fin.
local function lancer(bot, nom, r, fini, bilan)
	local absent = manque(bot, r.besoins)
	if absent then return refus("il te manque " .. absent) end
	local etapes = etapes_de(r)
	if #etapes == 0 then return fait("c'est déjà relié : rien à poser") end
	amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		for _, p in ipairs(r.poses) do -- un coffre, un allumeur ne sont des machines que dans une installation
			local d = p.role and C.CATALOGUE[p.role] or {}
			if (d.contenant or d.explicite) and amebots.annulation.pose_par(bot, p.pos) then
				machines.noter(bot, p.pos, p.nom, true)
			end
		end
		if ok and t.sautees > 0 then
			return fini(false, ("%d bloc(s) non posé(s) : %s"):format(t.sautees, texte(t.derniere)))
		end
		fini(ok, ok and bilan(t) or texte(raison))
	end)
	return { ok = true, resume = "commencé", duree = "tache" }
end

-- La machine de ce bot la plus proche d'un lieu (3 blocs au plus ; 6 pour un assemblage, que l'on désigne souvent par
-- un autre bout), ou nil, raison. garder(role, def) : filtre.
local function la_machine(bot, lieu, garder_si)
	local pos, raison = communs.lieu(bot, lieu)
	if not pos then return nil, raison end
	pos = vector.round(pos)
	local choix
	for _, m in ipairs(machines.dans(vector.subtract(pos, 6), vector.add(pos, 6), bot)) do
		local def, loin = C.CATALOGUE[m.role], vector.subtract(m.pos, pos)
		local pres = math.max(math.abs(loin.x), math.abs(loin.y), math.abs(loin.z)) <= 3
		if (pres or def.pieces) and (not garder_si or garder_si(m.role, def)) then
			local d = vector.distance(m.pos, pos) + (pres and 0 or 10)
			if not choix or d < choix.d then choix = { pos = m.pos, role = m.role, def = def, d = d } end
		end
	end
	if not choix then return nil, S("aucune machine à toi de ce genre à cet endroit (inspecter_machine les liste)") end
	return choix
end

-- Ce qu'il a le droit de relier : ses machines, ce qu'il a posé, une porte, ou la machine de qui l'a invité. Jamais la
-- machine ni le coffre d'un autre (il les commanderait, ou les viderait par un tube), ni l'entrepôt commun.
local function branchable(bot, p, nom)
	if amebots.coffre.est_entrepot(p) then return false end
	-- le moteur de télésiège d'un collègue, dans la zone où celui-ci l'a invité pour des travaux (J9b) ; rien d'autre
	local f, z = machines.fiche(p), amebots.zones.zone_de_travail(bot, p)
	if f and z and f.bot == z.bot and (z.invites or {})[bot] and C.CATALOGUE[f.role].filiere == "telesiege" then
		return true
	end
	return machines.a_lui(bot, p) or core.get_item_group(nom, "door") > 0 or nom:find("trapdoor", 1, true) ~= nil
		or amebots.annulation.pose_par(bot, p) ~= nil
end

-- Un bout de liaison : sa machine, sinon ce qui se branche là dans sa zone (une porte).
local function bout(bot, id, lieu, type)
	if C.LIAISONS[type].radio then
		local x, non = la_machine(bot, lieu, function(_, d) return id == "de" and d.commande or id == "a" and d.numero end)
		if not x then return nil, non end
		local n = core.get_node(x.pos)
		return { id = id, existant = x.pos, noeud = n.name, param2 = n.param2 }
	end
	local pos, raison = communs.lieu(bot, lieu)
	if not pos then return nil, raison end
	pos = vector.round(pos)
	-- un assemblage se branche par une seule de ses pièces : le bout d'axe de la machine à vapeur, le générateur de la
	-- centrale
	local function assemblage()
		local x = la_machine(bot, pos, function(_, d) return d.pieces ~= nil end)
		local p = x and ta.piece(x.pos, x.def, x.def.moteur)
		local n = p and core.get_node(p)
		return n and #machines.bornes(type, n.name, n.param2) > 0 and { id = id, existant = p, noeud = n.name,
			param2 = n.param2 } or nil
	end
	local fiche = machines.fiche(pos)
	local ici = fiche and C.CATALOGUE[fiche.role].pieces and assemblage()
	if ici then return ici end
	local choix
	for dx = -2, 2 do for dy = -2, 2 do for dz = -2, 2 do
		local p = { x = pos.x + dx, y = pos.y + dy, z = pos.z + dz }
		local n = core.get_node_or_nil(p)
		local b = n and amebots.zones.zone_de_travail(bot, p)
			and machines.bornes(type, n.name, n.param2, (C.role(n.name))) or {}
		if #b > 0 and branchable(bot, p, n.name) then
			local d = vector.distance(p, pos) + (machines.a_lui(bot, p) and 0 or 0.5)
			if not choix or d < choix.d then
				choix = { id = id, existant = p, noeud = n.name, param2 = n.param2, d = d }
			end
		end
	end end end
	choix = choix or assemblage()
	if not choix then return nil, S("rien à relier par un @1 à cet endroit", C.LIAISONS[type].nom) end
	return choix
end

-- Programme écrit par le modèle -> programme du compilateur ----------------------------------------------------------
local LISTES = { "elements", "liaisons", "programmes", "reglages" }

-- Bornes d'un contrôleur : celles de son programme, jamais celles que le modèle imagine.
local function preparer(brut)
	local prog = { elements = brut.elements, liaisons = {}, reglages = {}, programmes = brut.programmes }
	local bornes = {}
	for _, p in ipairs(brut.programmes or {}) do
		local m = machines.modeles.MODELES[p.modele]
		if m then bornes[p.element] = { sorties = m.sorties, entrees = m.entrees, s = 0, e = 0 } end
	end
	for _, l in ipairs(brut.liaisons or {}) do
		local n = { de = l.de, a = l.a, type = l.type }
		if l.type == "fil_mesecons" then
			local b = bornes[l.de]
			if b and #b.sorties > 0 then b.s = b.s % #b.sorties + 1; n.borne = b.sorties[b.s] end
			b = bornes[l.a]
			if b and #b.entrees > 0 then b.e = b.e % #b.entrees + 1; n.borne_a = b.entrees[b.e] end
		end
		prog.liaisons[#prog.liaisons + 1] = n
	end
	for _, r in ipairs(brut.reglages or {}) do
		prog.reglages[#prog.reglages + 1] = { element = r.element, champ = "canal", valeur = r.canal }
	end
	return prog
end
M.preparer = preparer

local PARAMETRES = { canal = { type = "string", max = 24 }, canal_ecran = { type = "string", max = 24 },
	secondes = { type = "number", min = 2, max = 600 }, seuil = { type = "number", min = 1, max = 14 } }

-- Schéma de l'appel de conception ; machines et liaisons : celles de ce serveur, dans une filière.
function M.defs_installation(filiere)
	local id = { type = "string", max = 16, requis = true }
	local programme = { element = id, modele = { type = "enum", valeurs = machines.modeles.noms(), requis = true } }
	for k, v in pairs(PARAMETRES) do programme[k] = v end
	return {
		nom = { type = "string", max = 40, requis = true }, but = { type = "string", max = 120 },
		elements = { type = "objets", max = installations.ELEMENTS_MAX, requis = true, element = { id = id,
			machine = { type = "enum", valeurs = machines.roles(filiere), requis = true },
			x = { type = "number", min = -12, max = 12, requis = true },
			z = { type = "number", min = -12, max = 12, requis = true }, y = { type = "number", min = 0, max = 8 },
			orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } } },
		liaisons = { type = "objets", max = installations.LIAISONS_MAX, element = { de = id, a = id,
			type = { type = "enum", valeurs = machines.liaisons(filiere), requis = true } } },
		programmes = filiere ~= "techage" and { type = "objets", max = 3, element = programme } or nil,
		reglages = filiere ~= "techage" and { type = "objets", max = 8, element = { element = id,
			canal = { type = "string", max = 24, requis = true } } } or nil,
	}
end

local function lire_prompt(nom)
	local f = io.open(mp .. "/bots/generatif/" .. nom .. ".md")
	if not f then return "" end
	local t = f:read("*a")
	f:close()
	return (t:gsub("^%-%-%-.-\n%-%-%-\n", ""))
end
local PROMPT = { technic = lire_prompt("installation"), techage = lire_prompt("installation_techage") }

-- Par quoi une machine se relie, et combien elle donne ou prend.
local function liaisons_de(role, d, types)
	local l = {}
	for _, type in ipairs(types) do
		local n = type == "tube" and d.injecte and 1 or 0
		if C.LIAISONS[type].radio then n = (d.commande or d.numero) and 1 or 0 end
		for _, x in ipairs(d.pieces or { { d.noeud, nil, nil, nil, 0 } }) do
			for _, b in ipairs(machines.bornes(type, x[1], x[5] or 0, role)) do if b.sens ~= "mur" then n = n + 1 end end
		end
		if n > 0 then l[#l + 1] = type end
	end
	return l
end

local function energie_texte(d)
	local t = {}
	if (d.eu or 0) > 0 then t[1] = ("produit %d EU"):format(d.eu)
	elseif d.eu then t[1] = ("consomme %d EU"):format(-d.eu) end
	for _, type in ipairs({ "axe", "cable_ta" }) do
		local ku = (d.ku or {})[type]
		if ku and ku ~= 0 then
			t[#t + 1] = ("%s %g ku (%s)"):format(ku > 0 and "produit" or "consomme", math.abs(ku), type)
		end
	end
	if #t == 0 then return "" end
	return ", " .. table.concat(t, " et ") .. (d.soleil and " au mieux, le jour" or "")
end

-- Catalogue pour le prompt : ce qui existe ici, ce que ça produit ou consomme, par quoi ça se relie.
local function catalogue_texte(filiere)
	local t, types = { "Machines :" }, machines.liaisons(filiere)
	for _, r in ipairs(machines.roles(filiere)) do
		local d = C.CATALOGUE[r]
		local l = liaisons_de(r, d, types)
		t[#t + 1] = ("- %s : %s%s ; se relie par %s"):format(r, d.nom, energie_texte(d),
			#l > 0 and table.concat(l, " ou ") or "rien")
	end
	if filiere == "techage" then return table.concat(t, "\n") end
	t[#t + 1] = "Programmes du contrôleur :"
	for _, n in ipairs(machines.modeles.noms()) do
		t[#t + 1] = ("- %s : %s"):format(n, machines.modeles.MODELES[n].ligne)
	end
	return table.concat(t, "\n")
end
M.catalogue_texte = catalogue_texte

local function resume_compile(bot, r)
	local lourd, n = r.lourdes, 0
	for _, p in ipairs(r.poses) do if p.rang == 1 or not p.rang then n = n + 1 end end
	local t = { ("%d élément(s) dont %d machine(s), %d tronçon(s) de fil ou de câble"):format(n, lourd, #r.fils) }
	for _, b in ipairs(r.bilans) do
		t[#t + 1] = ("%g %s produits pour %g demandés"):format(b.jour, b.unite, b.demande)
	end
	for _, x in ipairs(r.remarques) do t[#t + 1] = x end
	local absent = manque(bot, r.besoins)
	t[#t + 1] = absent and ("il te manque " .. absent) or "tu as tout ce qu'il faut"
	return table.concat(t, " ; ")
end

-- Après la pose d'un réseau électrique : le courant passe-t-il ? (le poste compte une fois par seconde)
local function bilan_courant(r)
	for _, p in ipairs(r.poses) do
		if p.role and C.CATALOGUE[p.role].chaudiere then
			return (" ; donne maintenant un seau d'eau et du charbon à ta %s (alimenter, lieu %s)"):format(
				C.CATALOGUE[p.role].nom, en_clair(p.pos))
		end
		if p.role == "poste_commutation" then
			return " ; regarde dans quelques secondes si le courant passe (inspecter_machine)"
		end
	end
	return ""
end

-- Ascenseur ---------------------------------------------------------------------------------------------------------
local ascenseur = dofile(mp .. "/modeles/ascenseur.lua")
local ATTENTE_ASCENSEUR = 90 -- secondes laissées à la cabine pour se caler, puis pour son voyage d'essai

local function est_piece(role)
	if role == "cabine" then return function(n) return core.get_item_group(n, "_celevator_car") > 0 end end
	local motif = role == "porte" and "^celevator:hwdoor_" or role == "controleur" and "^celevator:controller"
		or "^celevator:"
	return function(n) return n:find(motif) ~= nil end
end

-- Étapes de l'ascenseur : la gaine, les murs, la machinerie ; puis les numéros, la saisie, le voyage d'essai.
local function etapes_ascenseur(bot, plan, monde_de, mur, etages, hauteur)
	local t, controleur, treuil, boutons = {}, nil, nil, {}
	local function depuis(postes) -- le premier poste libre, là où il a le droit d'aller
		for _, c in ipairs(postes) do
			local p = monde_de(c)
			if amebots.zones.circule(bot, p) and amebots.deplacement.libre(p) then return p end
		end
	end
	local function poser(p)
		local cases = {}
		for i, c in ipairs(p.cases) do cases[i] = monde_de(c) end
		local pos, param2 = monde_de({ p.x, p.y, p.z }, p.param2)
		if p.role == "controleur" then controleur = pos elseif p.role == "treuil" then treuil = pos
		elseif p.role == "bouton" then boutons[p.palier] = pos end
		-- la case de l'objet d'abord : c'est elle que le moteur annonce
		table.sort(cases, function(a, b) return vector.equals(a, pos) and not vector.equals(b, pos) end)
		if #cases == 1 then
			t[#t + 1] = { op = "placer", pos = pos, nom = p.nom, param2 = param2, facultatif = p.facultatif,
				depuis = depuis(p.postes) }
		else
			t[#t + 1] = { op = "poser", pos = pos, nom = p.nom, depuis = depuis(p.postes), faire = function(_, _, e)
				local n = core.get_node_or_nil(e.pos)
				if n and est_piece(p.role)(n.name) then return "suivante" end
				local q = amebots.presence.entite.objet(bot):get_pos()
				if vector.distance({ x = q.x, y = q.y + 1.5, z = q.z }, e.pos) > 4 then return "approcher" end
				local ok, raison = amebots.actions.placer_groupe(bot, p.nom, param2, cases, est_piece(p.role))
				return ok and "suivante" or "echec", raison
			end }
		end
	end
	for _, p in ipairs(plan.pieces) do if p.role ~= "bouton" and p.y < plan.haut - 1 then poser(p) end end
	for _, m in ipairs(plan.murs) do
		t[#t + 1] = { op = "placer", pos = monde_de(m), nom = mur, depuis = depuis(m.postes) }
	end
	for _, p in ipairs(plan.pieces) do if p.role == "bouton" or p.y >= plan.haut - 1 then poser(p) end end
	local function saisir(pos, champs)
		t[#t + 1] = { op = "regler", pos = pos, faire = function(_, _, e)
			-- une pièce sautée ou reprise : s'arrêter ici, sans refus grave
			if not machines.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
			local ici = core.get_us_time() / 1e6
			e.fin = e.fin or ici + ATTENTE_ASCENSEUR
			if machines.ascenseur_occupe(controleur) then
				if ici > e.fin then return "arret", S("le contrôleur de l'ascenseur est en défaut") end
				return "patienter"
			end
			local ok, raison = machines.saisir(bot, e.pos, type(champs) == "function" and champs() or champs)
			return ok and "suivante" or "arret", raison
		end }
	end
	saisir(treuil, function() return { carid = tostring(machines.numero_ascenseur(controleur)) } end)
	for palier, pos in ipairs(boutons) do
		saisir(pos, function()
			return { carid = tostring(machines.numero_ascenseur(controleur)), landing = tostring(palier) }
		end)
	end
	for _, champs in ipairs(ascenseur.saisie(etages, hauteur)) do saisir(controleur, champs) end
	t[#t + 1] = { op = "essayer", pos = controleur, faire = function(_, tache, e)
		local ici = core.get_us_time() / 1e6
		if ici < (tache.regard or 0) then return "patienter" end
		tache.regard = ici + 1
		tache.essai = tache.essai or { fin = ici + ATTENTE_ASCENSEUR }
		local mode, h, panne, arretee = machines.etat_ascenseur(e.pos)
		if panne then return "arret", S("le contrôleur de l'ascenseur est en défaut") end
		if ici > tache.essai.fin then return "arret", S("la cabine n'a pas répondu à temps") end
		if mode ~= "normal" then return "patienter" end
		if not tache.essai.parti then
			tache.essai = { parti = true, fin = ici + ATTENTE_ASCENSEUR }
			machines.appeler_ascenseur(e.pos, etages, "down")
		end
		return arretee and math.abs(h - (etages - 1) * hauteur) < 0.1 and "suivante" or "patienter"
	end }
	return t, controleur
end

local function installer_ascenseur(bot, args, fini)
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return refus(raison) end
	lieu = vector.round(lieu)
	local m, non = monde(bot, lieu)
	if not m then return refus(non) end
	if m.place_machines < 1 then
		return refus(S("trop de machines dans cette zone (@1 au plus)", amebots.cfg.max_machines_zone))
	end
	local mur, err = communs.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.mur)
	if not mur then return refus(err) end
	local d = core.registered_nodes[mur]
	if not d or d.walkable == false or (d.drawtype or "normal") ~= "normal" or (d.groups or {}).falling_node
			or amebots.garde.imposable(mur) then
		return refus(("%s ne fait pas un mur : il faut un bloc plein"):format(nom_de(mur)))
	end
	local etages, hauteur = args.etages, args.hauteur or ascenseur.HAUTEUR_DEFAUT
	local orientation = args.orientation or "sud"
	local plan = ascenseur.generer(etages, hauteur, args.cabine or "standard", args.portes or "verre")
	-- le lieu est devant la porte du bas : la cabine est deux blocs derrière
	local function monde_de(c, p2)
		local x, z = orienter.tourner(orientation, c[1], c[3] + 2)
		return { x = lieu.x + x, y = lieu.y + c[2], z = lieu.z + z },
			p2 and (p2 + ascenseur.ORIENTATION[orientation]) % 4
	end
	core.load_area(vector.subtract(lieu, 8), vector.add(lieu, { x = 8, y = plan.haut + 2, z = 8 }))
	local besoins, a_batir = {}, {}
	local function verifier(p, bati)
		if not m.permis(p) then
			return S("l'ascenseur déborde sur la ville ou hors du territoire (il monte à @1 blocs)", plan.haut)
		end
		local n = m.lire(p)
		if not n then return S("carte pas chargée là-bas") end
		if not m.vide(n) and not bati then return S("la gaine n'est pas libre : @1 en @2", nom_de(n), en_clair(p)) end
	end
	for _, p in ipairs(plan.pieces) do
		for _, c in ipairs(p.cases) do
			local r = verifier(monde_de(c))
			if r then return refus(r) end
		end
		if not p.facultatif then besoins[p.nom] = (besoins[p.nom] or 0) + 1 end
	end
	for _, c in ipairs(plan.murs) do -- un mur déjà bâti reste
		local p = monde_de(c)
		local r = verifier(p, true)
		if r then return refus(r) end
		if m.vide(m.lire(p)) then
			a_batir[#a_batir + 1] = c
			besoins[mur] = (besoins[mur] or 0) + 1
		end
	end
	plan.murs = a_batir
	local absent = manque(bot, besoins)
	if absent then return refus("il te manque " .. absent) end
	non = noter_atelier(bot, lieu)
	if non then return refus(non) end
	local etapes, controleur = etapes_ascenseur(bot, plan, monde_de, mur, etages, hauteur)
	local t = amebots.taches.lancer(bot, "installer_ascenseur", etapes, function(ok, r, t)
		if ok and t.sautees > 0 then ok, r = false, t.derniere end
		fini(ok, ok and ("ascenseur monté et essayé : %d paliers, la cabine est allée tout en haut"):format(etages)
			or texte(r))
	end)
	t.tenir = { controleur, lieu, vector.add(lieu, { x = 0, y = plan.dernier, z = 0 }) }
	return { ok = true, duree = "tache", resume = ("ascenseur de %d paliers, %d blocs à poser"):format(etages, #etapes) }
end

-- Outils ------------------------------------------------------------------------------------------------------------
-- Lampes de techage de ce bot, éteintes, à portée de son installation : elles ne se rallument pas d'elles-mêmes.
local function rallumer(bot, pos, etapes)
	for _, m in ipairs(machines.dans(vector.subtract(pos, 16), vector.add(pos, 16), bot)) do
		local d = C.CATALOGUE[m.role]
		if d.marche == "lampe" and not ta.en_marche(m.pos, d) then
			etapes[#etapes + 1] = ta.marche(m.pos, d, true, 15)
		end
	end
end

-- De l'eau, ou du charbon là où rien ne s'en sert : c'est pour la machine à vapeur ou la centrale, à 16 blocs au plus
-- (constaté le 2026-12-23, scénario « vapeur » : le charbon partait dans le broyeur d'à côté). Renvoie sa fiche.
local function chaudiere_pour(bot, x, args)
	local id = communs.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.objet)
	local autre = x and (x.def.foyer or x.def.recette or x.def.feu or x.def.charge or x.def.pieces)
	if not id or not (ta.est_eau(id) or ta.est_combustible(id) and not autre) then return nil end
	local pos = communs.lieu(bot, args.lieu)
	local choix
	for _, m in ipairs(pos and machines.dans(vector.subtract(pos, 16), vector.add(pos, 16), bot) or {}) do
		local def, d = C.CATALOGUE[m.role], vector.distance(m.pos, pos)
		if def.foyer and (not choix or d < choix.d) then choix = { pos = m.pos, role = m.role, def = def, d = d } end
	end
	return choix
end

-- Eau et charbon d'une machine à vapeur ou d'une centrale ; quand elle a les deux, elle chauffe et démarre.
local function alimenter_vapeur(bot, x, objets, fini)
	local etapes = {}
	local function a(i) return { pos = ta.piece(x.pos, x.def, i), depuis = ta.poste(x.pos, x.def, i) } end
	for _, o in ipairs(objets) do
		if ta.est_eau(o.nom) then
			local e = a(x.def.chaudiere)
			e.op, e.n, e.faire = "eau", o.n, ta.etape_eau
			table.insert(etapes, 1, e)
		else
			local e = a(x.def.foyer)
			e.op, e.objet, e.faire = "foyer", o, ta.etape_foyer
			etapes[#etapes + 1] = e
		end
	end
	local depart = ta.marche(x.pos, x.def, true, 90)
	depart.faire = function(b, t, e)
		t.manque = ta.manque_vapeur(x.pos, x.def)
		if t.manque and not ta.en_marche(x.pos, x.def) then return "suivante" end
		return ta.etape_marche(b, t, e)
	end
	etapes[#etapes + 1] = depart
	rallumer(bot, x.pos, etapes)
	local t = amebots.taches.lancer(bot, "alimenter", etapes, function(ok, r, t)
		if ok and t.sautees > 0 then ok, r = false, t.derniere end
		if not ok then return fini(false, texte(r)) end
		if t.manque and not ta.en_marche(x.pos, x.def) then
			return fini(true, ("c'est rempli ; il lui faut encore %s"):format(t.manque == "eau"
				and "de l'eau (un seau d'eau)" or "du charbon"))
		end
		fini(true, ("%s : %s%s"):format(x.def.nom, ta.etat(x.pos, x.def), a_lancer(t)))
	end)
	t.tenir = { x.pos, ta.piece(x.pos, x.def, x.def.moteur) }
	return { ok = true, duree = "tache", resume = "tu t'en occupes : la chaudière met une minute à chauffer" }
end

-- Les ingrédients d'une usine d'électronique pour n objets, pris dans le sac ; ou nil, raison.
local function ingredients(bot, x, voulu, n)
	local id, raison = amebots.savoir().resoudre(voulu)
	if not id then return nil, raison or ("je ne connais pas « %s »"):format(tostring(voulu)) end
	local r = ta.recette(bot, core.get_node(x.pos).name, id)
	if not r then return nil, ("%s ne fabrique pas %s"):format(x.def.nom, nom_de(id)) end
	local fois, besoins, objets = math.ceil(n / math.max(1, r.recette.output.num)), {}, {}
	for _, i in ipairs(r.recette.input) do
		if i.name ~= "" and i.num > 0 then
			objets[#objets + 1] = { nom = i.name, n = i.num * fois }
			besoins[i.name] = (besoins[i.name] or 0) + i.num * fois
		end
	end
	local absent = manque(bot, besoins)
	if absent then return nil, ("pour %d × %s, il te manque %s"):format(n, nom_de(id), absent) end
	return objets, r.rang, fois
end

-- La fin d'un travail d'atelier : ce qui a été fait, d'où ça venait (l'entrepôt : commun), et ce qui n'a pas servi.
local function fin_atelier(bot, x, objets, fini)
	local inv, commun = amebots.actions.inventaire, false
	for _, o in ipairs(objets) do commun = commun or inv.propres(bot, o.nom) < inv.porte(bot, o.nom) end
	return function(ok, r, t)
		local noms, dit = {}, {}
		for nom in pairs(t.produit or {}) do noms[#noms + 1] = nom end
		table.sort(noms)
		for i, nom in ipairs(noms) do
			dit[i] = ("%d × %s"):format(t.produit[nom], nom_de(nom))
			if commun then inv.noter_commun(bot, nom, t.produit[nom]) end
		end
		if #noms > 0 then
			amebots.esprit.memoire.ajouter(bot, ("J'ai fait %s avec : %s."):format(dit[1], x.def.nom))
		end
		local bilan = "tu as fait " .. table.concat(dit, ", ", 1, math.min(6, #dit))
		if not ok then return fini(false, texte(r) .. (#noms > 0 and " ; " .. bilan or "")) end
		fini(true, bilan .. (t.reserve and " ; " .. texte(t.reserve) or ""))
	end
end

-- Broyeur, tamis, four industriel, usine d'électronique (techage) : charger, attendre, reprendre.
local function alimenter_atelier(bot, x, args, objets, fini)
	local pos, rang, fois = ta.piece(x.pos, x.def, x.def.moteur), nil, 0
	if x.def.atelier == "produit" then
		local liste, r, f = ingredients(bot, x, args.objet, args.quantite or 1)
		if not liste then return refus(r) end
		objets, rang, fois = liste, r, f
	else
		for _, o in ipairs(objets) do fois = fois + o.n end
	end
	local duree, cycle = ta.rythme(pos, fois)
	local t = amebots.taches.lancer(bot, "alimenter", { { op = "alimenter", pos = pos, def = x.def, objets = objets,
		rang = rang, duree = duree, cycle = cycle, faire = ta.etape_atelier } }, fin_atelier(bot, x, objets, fini))
	t.tenir = { pos }
	return { ok = true, duree = "tache", resume = ("%s : environ %d s de travail"):format(x.def.nom, duree) }
end

-- Rallumer un haut fourneau : les cendres enlevées, un allumeur neuf, la cheminée regarnie, un coup de briquet.
local function rallumer_foyer(bot, x, fini)
	local minutes = ta.reste_a_bruler(x.pos, x.def)
	if minutes then return fait(("%s : brûle encore %d minute(s)"):format(x.def.nom, minutes)) end
	local etapes, besoins = {}, { ["fire:flint_and_steel"] = 1 }
	for i, piece in ipairs(x.def.pieces) do
		local pos = ta.piece(x.pos, x.def, i)
		local nom, depuis = core.get_node(pos).name, ta.poste(x.pos, x.def, i)
		if nom ~= piece[1] and i ~= x.def.nomme then
			-- (allumeur et cendres sont de la même famille : il faut d'abord enlever les cendres)
			if nom ~= "air" then etapes[#etapes + 1] = { op = "creuser", pos = pos, depuis = depuis } end
			etapes[#etapes + 1] = { op = "placer", pos = pos, nom = piece[1], depuis = depuis }
			besoins[piece[1]] = (besoins[piece[1]] or 0) + 1
		end
	end
	local absent = manque(bot, besoins)
	if absent then return refus("pour l'allumer, il te manque " .. absent) end
	etapes[#etapes + 1] = ta.marche(x.pos, x.def, true, 10)
	amebots.taches.lancer(bot, "alimenter", etapes, function(ok, r, t)
		if ok and t.sautees > 0 then ok, r = false, t.derniere end
		local va = ok and ta.en_marche(x.pos, x.def)
		fini(va, not ok and texte(r) or va and ("%s : %s ; tu peux y fondre du minerai (alimenter)"):format(x.def.nom,
			ta.etat(x.pos, x.def)) or ("il ne prend pas" .. a_lancer(t)))
	end)
	return { ok = true, duree = "tache", resume = "tu garnis la cheminée et tu l'allumes" }
end

-- L'éteindre : l'allumeur ôté, techage retire la flamme et ce qui brûlait.
local function eteindre_foyer(bot, x, fini)
	if not ta.en_marche(x.pos, x.def) then return fait(x.def.nom .. " est déjà éteint") end
	amebots.taches.lancer(bot, "configurer", { { op = "creuser", pos = ta.piece(x.pos, x.def, 1),
		depuis = ta.poste(x.pos, x.def, 1) } }, function(ok, r, t)
		if ok and t.sautees > 0 then ok, r = false, t.derniere end
		fini(ok, ok and x.def.nom .. " éteint" or texte(r))
	end)
	return { ok = true, duree = "tache", resume = "tu éteins le foyer" }
end

-- Fondre dans le creuset d'un haut fourneau allumé ; du charbon de bois l'allume.
local function alimenter_creuset(bot, x, objets, fini)
	if objets[1].nom == "techage:charcoal" then return rallumer_foyer(bot, x, fini) end
	if not ta.en_marche(x.pos, x.def) then
		return refus("il est éteint : donne-lui d'abord du charbon de bois (alimenter), un allumeur et un briquet")
	end
	local n = 0
	for _, o in ipairs(objets) do n = n + o.n end
	local t = amebots.taches.lancer(bot, "alimenter", { { op = "alimenter", pos = x.pos, objets = objets, duree = 8 * n,
		depuis = ta.poste(x.pos, x.def, x.def.nomme), faire = ta.etape_creuset } }, fin_atelier(bot, x, objets, fini))
	t.tenir = { x.pos, ta.piece(x.pos, x.def, 1) }
	return { ok = true, duree = "tache", resume = ("%s : quelques secondes par lingot"):format(x.def.nom) }
end

-- Démonter une maçonnerie (meule, haut fourneau), de haut en bas : ses blocs, et le charbon de bois qui s'y trouve.
local function demonter(bot, x, fini)
	local minutes = ta.reste_a_bruler(x.pos, x.def)
	if minutes then
		return refus(("%s brûle encore %d minute(s) : %s"):format(x.def.nom, minutes,
			x.def.marche and "éteins-le d'abord (configurer, marche = arret)" or "reviens quand ce sera fini"))
	end
	local r = x.def.rayon + 10
	local cle_de = installations.reseaux.cle
	local siens = amebots.annulation.siens(bot, vector.subtract(x.pos, r), vector.add(x.pos, r), cle_de)
	local etapes = {}
	if x.def.atelier then
		etapes[1] = { op = "vider", pos = x.pos, depuis = ta.poste(x.pos, x.def, x.def.nomme), faire = machines.etape_vider }
	end
	for i = #x.def.pieces, 1, -1 do
		local pos = ta.piece(x.pos, x.def, i)
		local nom = core.get_node(pos).name
		if nom ~= "air" and (siens[cle_de(pos)] or nom == "techage:charcoal") then
			etapes[#etapes + 1] = { op = "creuser", pos = pos, depuis = ta.poste(x.pos, x.def, i) }
		end
	end
	local avant = amebots.actions.inventaire.porte(bot, "techage:charcoal")
	amebots.taches.lancer(bot, "retirer_machine", etapes, function(ok, raison, t)
		if ok and t.sautees > 0 then ok, raison = false, t.derniere end
		local n = amebots.actions.inventaire.porte(bot, "techage:charcoal") - avant
		fini(ok, ok and ("%s démonté%s%s"):format(x.def.nom, x.def.marche and "" or "e",
			n > 0 and (", %d × %s dans ton sac"):format(n, nom_de("techage:charcoal")) or "") or texte(raison))
	end)
	return { ok = true, duree = "tache", resume = ("tu démontes %s, %d blocs"):format(x.def.nom, #etapes) }
end

M.liste = { "poser_machine", "retirer_machine", "relier", "configurer", "programmer", "afficher", "alimenter",
	"inspecter_machine", "concevoir_installation", "construire_installation", "installer_ascenseur" }

local LIEU = { type = "lieu", requis = true }
local OBJET = { type = "string", max = 80 }
local QUANTITE = { type = "number", min = 1, max = 99 }

M.defs = {
	poser_machine = {
		args = { machine = { type = "enum", valeurs = {}, requis = true }, lieu = LIEU,
			orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } },
		ligne = "poser_machine(machine, lieu, orientation) — poser une machine de ton sac",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return refus(raison) end
			local m, non = monde(bot, lieu)
			if not m then return refus(non) end
			local r, err = installations.compiler({ sans_courant = true, elements = { { id = args.machine,
				machine = args.machine, x = 0, z = 0, orientation = args.orientation } }, liaisons = {},
				programmes = C.CATALOGUE[args.machine] and C.CATALOGUE[args.machine].programme
					and { { element = args.machine } } or nil }, m)
			if not r then return refus(err) end
			non = noter_atelier(bot, lieu)
			if non then return refus(non) end
			r.programmes = {} -- un contrôleur posé seul se programme ensuite (programmer)
			local nom, ou = C.CATALOGUE[args.machine].nom, en_clair(r.poses[1].pos)
			return lancer(bot, "poser_machine", r, fini, function() return ("posé : %s, en %s"):format(nom, ou) end)
		end,
	},
	retirer_machine = {
		args = { lieu = LIEU, fils = { type = "bool" } },
		ligne = "retirer_machine(lieu, fils) — reprendre une de tes machines, et ses fils",
		executer = function(bot, args, fini)
			local x, raison = la_machine(bot, args.lieu)
			if not x then return refus(raison) end
			if x.def.rayon then return demonter(bot, x, fini) end
			if x.def.a_part or x.def.pieces then
				return refus(("%s ne se démonte pas à la main : demande à la Reine"):format(x.def.nom))
			end
			local etapes = {}
			if x.def.marche and ta.en_marche(x.pos, x.def) then -- en marche, techage ne la laisse pas démonter
				etapes[1] = ta.marche(x.pos, x.def, false)
			end
			if not x.def.contenant or next(machines.contenu(x.pos)) then
				etapes[#etapes + 1] = { op = "vider", pos = x.pos, faire = machines.etape_vider }
			end
			etapes[#etapes + 1] = { op = "creuser", pos = x.pos }
			if args.fils then
				local node = core.get_node(x.pos)
				for _, type in ipairs(installations.TYPES) do
					local l, depart = C.LIAISONS[type], {}
					for _, b in ipairs(machines.bornes(type, node.name, node.param2, x.role)) do
						for _, v in ipairs(b.voisins) do depart[#depart + 1] = installations.reseaux.plus(x.pos, v) end
					end
					local suite, cles = installations.reseaux.suivre(depart, l.voisins, function(p)
						local n = core.get_node_or_nil(p)
						return n ~= nil and C.liaison_de(n.name) == type and amebots.annulation.pose_par(bot, p) ~= nil
					end, 100), {}
					for k in pairs(suite) do cles[#cles + 1] = k end
					table.sort(cles)
					for _, k in ipairs(cles) do
						if type == "axe" and core.get_node(suite[k]).name:find("_on$") then
							return refus("l'axe tourne encore : arrête d'abord ta machine à vapeur (configurer, marche = arret)")
						end
						etapes[#etapes + 1] = { op = "creuser", pos = suite[k] }
					end
				end
			end
			amebots.taches.lancer(bot, "retirer_machine", etapes, function(ok, r, t)
				if ok and t.sautees > 0 then ok, r = false, t.derniere end
				fini(ok, ok and ("%s repris, dans ton sac"):format(x.def.nom) or texte(r))
			end)
			return { ok = true, resume = "tu reprends " .. x.def.nom, duree = "tache" }
		end,
	},
	relier = {
		args = { liaison = { type = "enum", valeurs = {}, requis = true }, de = LIEU, a = LIEU },
		ligne = "relier(liaison, de, a) — tirer un câble, un fil ou un tube entre deux machines (48 blocs au plus)",
		executer = function(bot, args, fini)
			local de, r1 = bout(bot, "de", args.de, args.liaison)
			if not de then return refus(r1) end
			local a, r2 = bout(bot, "a", args.a, args.liaison)
			if not a then return refus(r2) end
			if vector.equals(de.existant, a.existant) then return refus(S("ce sont les mêmes machines")) end
			local m, non = monde(bot, de.existant)
			if not m then return refus(non) end
			local r, err = installations.compiler({ sans_courant = true, elements = { de, a },
				liaisons = { { de = "de", a = "a", type = args.liaison } } }, m)
			if not r then return refus(err) end
			return lancer(bot, "relier", r, fini, function()
				if C.LIAISONS[args.liaison].radio then return "relié : les ordres passent" end
				return ("relié : %d tronçon(s) de %s"):format(#r.fils, C.LIAISONS[args.liaison].nom)
			end)
		end,
	},
	configurer = {
		args = { lieu = LIEU, canal = { type = "string", max = 24 },
			marche = { type = "enum", valeurs = { "marche", "arret" } } },
		ligne = "configurer(lieu, canal, marche) — canal d'un écran ou capteur ; marche ou arret d'une machine techage",
		executer = function(bot, args, fini)
			if args.marche then
				local x, raison = la_machine(bot, args.lieu, function(_, d) return d.marche ~= nil end)
				if not x then return refus(raison) end
				local allumer = args.marche == "marche"
				if x.def.marche == "foyer" then
					return (allumer and rallumer_foyer or eteindre_foyer)(bot, x, fini)
				end
				local manquant = allumer and x.def.chaudiere and ta.manque_vapeur(x.pos, x.def)
				if manquant then
					return refus(("il lui faut d'abord %s (alimenter)"):format(manquant == "eau" and "un seau d'eau" or "du charbon"))
				end
				local etapes = { ta.marche(x.pos, x.def, allumer, x.def.chaudiere and allumer and 90 or 6) }
				if allumer and x.def.ku and x.def.marche ~= "lampe" then rallumer(bot, x.pos, etapes) end
				local t = amebots.taches.lancer(bot, "configurer", etapes, function(ok, r, t)
					if ok and t.sautees > 0 then ok, r = false, t.derniere end
					local va = ok and ta.en_marche(x.pos, x.def) == allumer
					fini(va, not ok and texte(r) or va and ("%s : %s"):format(x.def.nom, ta.etat(x.pos, x.def))
						or ("rien n'a changé" .. a_lancer(t)))
				end)
				t.tenir = { x.pos }
				return { ok = true, duree = "tache", resume = "tu t'en occupes" }
			end
			if (args.canal or "") == "" then return refus("que veux-tu régler ? canal, ou marche (marche, arret)") end
			local x, raison = la_machine(bot, args.lieu, function(_, d) return d.canal ~= nil end)
			if not x then return refus(raison) end
			local ok, r = machines.regler_canal(bot, x.pos, args.canal)
			if not ok then return refus(r) end
			return fait(("%s réglé sur le canal « %s »"):format(x.def.nom, machines.modeles.canal(args.canal)))
		end,
	},
	programmer = {
		args = { lieu = LIEU, modele = { type = "enum", valeurs = machines.modeles.noms(), requis = true },
			canal = PARAMETRES.canal, canal_ecran = PARAMETRES.canal_ecran, secondes = PARAMETRES.secondes,
			seuil = PARAMETRES.seuil },
		ligne = "programmer(lieu, modele, canal, canal_ecran, secondes, seuil) — charger un programme tout prêt",
		executer = function(bot, args)
			local x, raison = la_machine(bot, args.lieu, function(_, d) return d.programme end)
			if not x then return refus(raison) end
			local ok, r = machines.programmer(bot, x.pos, args.modele, args)
			if not ok then return refus(r) end
			local m = machines.modeles.MODELES[args.modele]
			return fait(("contrôleur programmé : %s"):format(m.ligne))
		end,
	},
	afficher = {
		args = { lieu = LIEU, texte = { type = "string", max = 80, requis = true } },
		ligne = "afficher(lieu, texte ≤ 60) — écrire sur un de tes écrans",
		executer = function(bot, args)
			local x, raison = la_machine(bot, args.lieu, function(r) return r == "ecran" or r == "ecran_ta" end)
			if not x then return refus(raison) end
			local ok, r = machines.afficher(bot, x.pos, decision.nettoyer(amebots.dialogue.nettoyer_sortie(args.texte), 80))
			if not ok then return refus(r) end
			return fait("l'écran affiche ton texte")
		end,
	},
	alimenter = {
		args = { lieu = LIEU, objet = { type = "string", max = 80, requis = true }, quantite = QUANTITE, objet2 = OBJET,
			quantite2 = QUANTITE },
		ligne = "alimenter(lieu, objet, quantite, objet2, quantite2) — faire travailler ta machine, remplir un générateur, "
			.. "recharger un outil (usine : objet = le produit voulu)",
		executer = function(bot, args, fini)
			local x, raison = la_machine(bot, args.lieu, function(_, d)
				return d.recette or d.feu or d.charge or d.foyer or d.atelier
			end)
			if not (x and x.def.foyer) then x = chaudiere_pour(bot, x, args) or x end
			if not x then return refus(raison) end
			if x.def.atelier == "produit" then return alimenter_atelier(bot, x, args, nil, fini) end
			local inv, objets = amebots.actions.inventaire, {}
			for _, o in ipairs({ { args.objet, args.quantite }, { args.objet2, args.quantite2 } }) do
				if o[1] and o[1] ~= "" then
					local id, err = communs.dans_le_sac(inv.get(bot):get_list("main"), o[1])
					core.load_area(x.pos)
					-- un travail coupé par /stop : c'est resté dedans
					local dedans = machines.contenu(x.pos)
					if not id and not x.def.pieces and next(dedans) then
						amebots.taches.lancer(bot, "alimenter", { { op = "vider", pos = x.pos, faire = machines.etape_vider } },
							function(ok, r)
								-- d'où venaient ces objets, on ne le sait plus : ils restent communs, jamais donnés (SPEC §10.6)
								if ok then for n, k in pairs(dedans) do inv.noter_commun(bot, n, k) end end
								fini(ok, ok and "tu as repris ce qui restait dans la machine" or texte(r))
							end)
						return { ok = true, duree = "tache", resume = "tu n'en as pas, mais la machine n'est pas vide : tu reprends "
							.. "d'abord ce qui y reste" }
					elseif not id then
						return refus(err)
					end
					objets[#objets + 1] = { nom = id, n = math.min(o[2] or 1, inv.porte(bot, id), 99) }
				end
			end
			if x.def.foyer then return alimenter_vapeur(bot, x, objets, fini) end
			if x.def.atelier == "creuset" then return alimenter_creuset(bot, x, objets, fini) end
			if x.def.atelier then return alimenter_atelier(bot, x, args, objets, fini) end
			local e = { op = "alimenter", pos = x.pos, faire = machines.etape_alimenter, objets = objets }
			if x.def.charge then
				local pile = inv.get(bot):get_stack("main", inv.case_de(bot, objets[1].nom))
				local charge, max = technic.get_charge(pile)
				if max == 0 then return refus(("%s ne se recharge pas"):format(nom_de(objets[1].nom))) end
				if charge >= max then return fait(("%s est déjà plein"):format(nom_de(objets[1].nom))) end
				e.objets, e.duree = { objets[1] }, 900
			elseif x.def.recette then
				if #objets > x.def.cases then return refus("cette machine ne prend qu'un objet à la fois") end
				e.prevu = machines.prevoir(x.def, objets)
				if not e.prevu then
					return refus(("%s ne fait rien de ça : cherche la recette (chercher_recette), et les bonnes quantités")
						:format(x.def.nom))
				end
			elseif amebots.four.temps_brule(objets[1].nom) <= 0 then
				return refus(("%s ne brûle pas"):format(nom_de(objets[1].nom)))
			end
			local commun = false
			for _, o in ipairs(e.objets) do commun = commun or inv.propres(bot, o.nom) < inv.porte(bot, o.nom) end
			local t = amebots.taches.lancer(bot, "alimenter", { e }, function(ok, r, t)
				local s = e.prevu and e.prevu.sortie
				local n = s and (t.produit or {})[s.nom] or 0
				if n > 0 then
					if commun then inv.noter_commun(bot, s.nom, n) end
					amebots.esprit.memoire.ajouter(bot, ("J'ai fait %s (%s) avec : %s."):format(nom_de(s.nom), s.nom, x.def.nom))
				end
				local bilan = n > 0 and ("tu as fait %d × %s"):format(n, nom_de(s.nom))
					or (x.def.charge and "ton outil est rechargé" or "c'est rempli")
				fini(ok, ok and bilan or (texte(r) .. (n > 0 and " ; " .. bilan or "")))
			end)
			t.tenir = { x.pos } -- la machine ne tourne que dans un bloc de carte actif
			return { ok = true, duree = "tache", resume = e.prevu and ("%s : %d × %s, environ %d s"):format(x.def.nom,
				e.prevu.sortie.n, nom_de(e.prevu.sortie.nom), math.ceil(e.prevu.temps)) or "tu t'en occupes" }
		end,
	},
	inspecter_machine = {
		args = { lieu = LIEU },
		ligne = "inspecter_machine(lieu) — tes machines autour : position, état, courant, contenu",
		executer = function(bot, args)
			local pos, raison = communs.lieu(bot, args.lieu)
			if not pos then return refus(raison) end
			pos = vector.round(pos)
			local l = machines.dans(vector.subtract(pos, 16), vector.add(pos, 16), bot)
			if #l == 0 then return fait("aucune machine à toi à moins de 16 blocs") end
			table.sort(l, function(a, b)
				local da, db = vector.distance(a.pos, pos), vector.distance(b.pos, pos)
				if da ~= db then return da < db end
				return en_clair(a.pos) < en_clair(b.pos)
			end)
			local t = {}
			for i = 1, math.min(8, #l) do t[i] = ("%s : %s"):format(en_clair(l[i].pos), machines.etat(l[i].pos) or "?") end
			return fait(table.concat(t, " | ") .. (#l > 8 and (" | et %d autre(s)"):format(#l - 8) or ""))
		end,
	},
	concevoir_installation = {
		args = { brief = { type = "string", max = 300, requis = true }, lieu = LIEU,
			filiere = { type = "enum", valeurs = {} } },
		ligne = "concevoir_installation(brief, lieu, filiere) — inventer une installation technic ou techage (long)",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return refus(raison) end
			lieu = vector.round(lieu)
			local m, non = monde(bot, lieu)
			if not m then return refus(non) end
			local filieres = machines.filieres()
			local filiere = args.filiere or filieres[1]
			local defs = M.defs_installation(filiere)
			local systeme = PROMPT[filiere] .. "\n\n# Catalogue\n" .. catalogue_texte(filiere)
			local utilisateur = table.concat({ "# Brief\n" .. decision.nettoyer(args.brief, 300),
				"# Place\n" .. ("%d machine(s) encore permise(s) ici"):format(math.max(0, m.place_machines)),
				"# Ton sac\n" .. communs.defs.inventaire.executer(bot).resume,
				"Réponds par l'installation en JSON, seule." }, "\n\n")
			amebots.esprit.generatif.demander(bot, "installation", systeme, utilisateur, decision.schema_de(defs),
				function(ok, contenu)
					if not ok then return fini(false, "conception impossible : " .. tostring(contenu)) end
					local lu_ok, brut = pcall(core.parse_json, contenu)
					brut = lu_ok and type(brut) == "table" and brut or nil
					for _, k in ipairs(brut and LISTES or {}) do -- une liste vide vaut une liste absente
						if type(brut[k]) == "table" and #brut[k] == 0 then brut[k] = nil end
					end
					local prog, err = decision.valider_args(defs, brut)
					if not prog then return fini(false, "installation refusée : " .. tostring(err)) end
					local r, err2 = installations.compiler(preparer(prog), monde(bot, lieu))
					if not r then return fini(false, ("« %s » ne marcherait pas : %s"):format(prog.nom, err2)) end
					local id = garder(bot, { nom = prog.nom, but = prog.but, programme = prog, lieu = lieu, t = os.time() })
					core.log("action", ("[amebots] %s : installation %d « %s » conçue en %s"):format(bot, id, prog.nom,
						core.pos_to_string(lieu)))
					fini(true, ("installation n° %d « %s » : %s ; construire_installation pour la monter"):format(id, prog.nom,
						resume_compile(bot, r)))
				end)
			return { ok = true, resume = "je dessine mon schéma (plusieurs minutes)", duree = "tache" }
		end,
	},
	construire_installation = {
		args = { installation = { type = "number", min = 1, max = 100000, requis = true },
			orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } },
		ligne = "construire_installation(installation, orientation) — monter une installation que tu as conçue",
		executer = function(bot, args, fini)
			local f = M.carnet(bot).liste[tostring(args.installation)]
			if not f then return refus(("pas d'installation n° %d"):format(args.installation)) end
			if f.etat == "montée" then return refus(("l'installation n° %d est déjà montée"):format(f.id)) end
			local m, non = monde(bot, f.lieu, args.orientation)
			if not m then return refus(non) end
			local r, err = installations.compiler(preparer(f.programme), m)
			if not r then return refus(err) end
			non = noter_atelier(bot, f.lieu)
			if non then return refus(non) end
			local function finir(ok, raison)
				local c = M.carnet(bot)
				local x = c.liste[tostring(f.id)]
				if x then
					x.etat = ok and "montée" or "à finir"
					ecrire(bot, c)
				end
				local ou = r.poses[1].pos -- le repère : ce qu'il faut alimenter, s'il y en a un
				for _, p in ipairs(r.poses) do if p.role and C.CATALOGUE[p.role].foyer then ou = p.pos end end
				if ok then amebots.zones.repere("installation:" .. f.id, ou) end
				local murs = ok and r.lourdes >= 2 and amebots.esprit.enceinte.commander(bot, f, ou)
				fini(ok, murs and (texte(raison) .. " ; tu as demandé à Archi de bâtir les murs autour") or raison)
			end
			return lancer(bot, "construire_installation", r, finir, function(t)
				return ("installation n° %d « %s » montée%s%s"):format(f.id, f.nom, bilan_courant(r), a_lancer(t))
			end)
		end,
	},
}

M.defs.installer_ascenseur = {
	args = { lieu = LIEU, etages = { type = "number", min = 2, max = 8, requis = true },
		mur = { type = "string", max = 80, requis = true }, hauteur = { type = "number", min = 4, max = 6 },
		cabine = { type = "enum", valeurs = { "standard", "dos_vitre", "metal", "metal_verre" } },
		portes = { type = "enum", valeurs = { "verre", "acier" } },
		orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } },
	ligne = "installer_ascenseur(lieu devant la porte du bas, etages 2–8, mur, hauteur 4–6, cabine, portes, orientation)",
	executer = installer_ascenseur,
}

function M.disponible() return machines.disponible() end

-- Machines et liaisons de ce serveur, données au premier usage (les autres mods sont alors chargés).
function M.preparer_defs()
	M.defs.poser_machine.args.machine.valeurs = machines.roles()
	M.defs.relier.args.liaison.valeurs = machines.liaisons()
	M.defs.concevoir_installation.args.filiere.valeurs = machines.filieres()
end

return M
