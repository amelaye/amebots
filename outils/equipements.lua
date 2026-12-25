-- Équipements de la ville (docs/OUTILS.md §10.2, docs/SPEC.md §7.5 ; décision de l'administratrice, 2026-12-24) :
-- `equiper_ville`, l'outil de Treuil. Le modèle donne un numéro ; plans/equipements.lua choisit les cases exactes ;
-- la zone ouverte le temps du travail ne permet que celles-là (zones.lua, type `equipement`). Les machines, leurs
-- réglages et leurs programmes passent par le code d'Inge (outils/machines.lua) ; les feux, par celui des carrefours
-- (outils/routes.lua). Le carnet est celui de la ville : v.equipements.
local mp = amebots.modpath
local plans = dofile(mp .. "/plans/equipements.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local M = { plans = plans }
local machines = amebots.machines
local C = machines.catalogue
local ECHECS_MAX = 3 -- travaux manqués avant de laisser tomber un équipement

local ateliers, routes
function M.init(a, r, telesieges)
	ateliers, routes = a, r
	telesieges.a_lui_le_courant = M.a_lui_le_courant
	return M
end

local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function fait(r) return { ok = true, resume = texte(r), duree = "instant" } end

local function lire(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	return n and n.name ~= "ignore" and n.name or nil
end
local MONDE = { lire = lire, def = function(n) return core.registered_nodes[n] end, naturel = terrain.naturel,
	touche_tube = function(n) return machines.touche("tube", n) end }

-- Ce que chaque type demande au serveur, et son nom.
local TYPES = {
	tableau = { roles = { "ecran", "horloge", "controleur" }, nom = "le tableau de la place (accueil et heure)" },
	feux = { nom = "les feux d'un carrefour", present = function() return routes.feux.disponible() end },
	portes = { roles = { "plaque_pression" }, nom = "les portes automatiques" },
	tubes = { roles = { "coffre", "injecteur", "interrupteur" }, liaison = "tube",
		nom = "le tube de l'entrepôt au marché" },
	courant = { roles = { "centrale_solaire", "batterie", "poste_commutation" }, liaison = "cable_lv",
		nom = "le courant du télésiège (panneaux solaires, batteries)" },
}
local function possible(type)
	local t = TYPES[type]
	if t.present then return t.present() end
	for _, r in ipairs(t.roles) do if not machines.noeud(r) then return false end end
	return not t.liaison or rawget(core.registered_nodes, C.LIAISONS[t.liaison].objet) ~= nil
end

local function peut(fiche)
	for _, o in ipairs(fiche.outils) do if o == "equiper_ville" then return true end end
	return false
end

-- Le carnet : la liste se déduit du plan, une fois. Une ville d'avant n'a pas les poteaux des feux (v.feux).
local function liste(v)
	if not v.equipements then
		v.equipements = plans.liste(v)
		amebots.ville.sauver()
	end
	return v.equipements
end

-- Sa ligne de télésiège qui part de cette parcelle, ou nil.
local function ligne_de(bot, p)
	for _, l in ipairs(amebots.telesiege.disponible() and amebots.telesiege.lignes(bot) or {}) do
		local m = amebots.telesiege.plan(l).montee
		if m.x >= p.x0 and m.x <= p.x1 and m.z >= p.z0 and m.z <= p.z1 then return l end
	end
end

-- Peut-on s'y mettre ? Les parcelles qu'il touche sont finies ; pour le courant, le moteur est posé.
local function pret(bot, v, e)
	if e.etat ~= "a_faire" or not possible(e.type) then return false end
	for _, id in ipairs(plans.apres(v, e)) do if v.parcelles[id].etat ~= "finie" then return false end end
	if e.type == "courant" then
		local l = ligne_de(bot, v.parcelles[e.parcelle])
		return l ~= nil and l.motorisee == true
	end
	return true
end

local function dire(v, e)
	local n = TYPES[e.type].nom
	if e.type == "portes" then return ("%s de la parcelle %d, %s"):format(n, e.parcelle,
		amebots.ville.dire(v.parcelles[e.parcelle])) end
	if e.type == "feux" then return ("%s : %s et %s"):format(n, amebots.ville.dire(v.parcelles[e.parcelle]),
		amebots.ville.dire(v.parcelles[e.parcelle2])) end
	return n
end

local function ville_ouverte()
	local v = amebots.ville.habitee()
	return v and v.etat ~= "suspendue" and v or nil
end

-- Le premier équipement qui l'attend, ou nil ; et la ville.
local function prochain(bot)
	local v = ville_ouverte()
	if not v or not peut(amebots.fiches.par_nom[bot]) then return nil end
	for _, e in ipairs(liste(v)) do if pret(bot, v, e) then return e, v end end
end

-- Pour les prompts (ville.lua, invitation et état).
function amebots.ville.A_EQUIPER(bot)
	local e, v = prochain(bot)
	return e and ("%s : equiper_ville(%d)"):format(dire(v, e), e.id), v, e and e.id
end

-- Le courant de cette ligne est-il pour lui ? (motoriser ne le commande alors pas à Inge)
function M.a_lui_le_courant(bot, l)
	local v = ville_ouverte()
	if not v or not peut(amebots.fiches.par_nom[bot]) or not possible("courant") then return nil end
	for _, e in ipairs(liste(v)) do
		if e.type == "courant" and e.etat == "a_faire" and ligne_de(bot, v.parcelles[e.parcelle]) == l then return e.id end
	end
end

-- Plans ---------------------------------------------------------------------------------------------------------------
-- PLAN[type](bot, v, e) -> { etapes, cases, besoins, coffres, dit } ; ou nil, raison, vrai si c'est sans espoir. Ce qui
-- est choisi d'après le terrain est gardé dans e.plan : interrompu, le travail reprend aux mêmes cases (recalculé, le
-- plan buterait sur ce qui est déjà posé).
local PLAN = {}

-- Arrivé en sautant une marche, il est encore en l'air : on attend qu'il se pose, sinon ses trois approches se perdent
-- avant qu'il ait touché le sol (constaté dans le moteur, 2026-12-24 ; sa vitesse ne le dit pas : l'arrivée la remet à
-- zéro). trouver(bot, e) -> le poste, ou nil, raison.
local CHUTE = 2 -- secondes d'attente, au plus
local function une_fois_pose(trouver)
	return function(bot, e)
		local o, ici = amebots.presence.entite.objet(bot), core.get_us_time() / 1e6
		local p = o and o:get_pos()
		local dessous = p and lire(math.floor(p.x + 0.5), math.floor(p.y + 0.3), math.floor(p.z + 0.5))
		if dessous and (core.registered_nodes[dessous] or {}).walkable == false then
			e.chute = e.chute or ici + CHUTE
			if ici < e.chute then return nil, nil, true end
		end
		e.chute = nil
		return trouver(bot, e)
	end
end

-- Des poses de plans/equipements.lua (rôles) aux étapes ; besoins comptés sans ce qui est déjà en place.
local function depuis_poses(poses)
	local r = { etapes = {}, cases = {}, besoins = {}, coffres = {} }
	for i, x in ipairs(poses) do
		local nom = x.nom or x.liaison and C.LIAISONS[x.liaison].objet or machines.noeud(x.role)
		r.etapes[i] = { op = "placer", pos = x.pos, nom = nom, param2 = x.param2, portee = x.poste and 4.4 or nil,
			poste = x.poste and une_fois_pose(function() return x.poste end) or nil }
		r.cases[i] = x.pos
		if not C.meme(lire(x.pos.x, x.pos.y, x.pos.z) or "", nom) then r.besoins[nom] = (r.besoins[nom] or 0) + 1 end
		if x.role == "coffre" then r.coffres[#r.coffres + 1] = { pos = x.pos, nom = nom } end
	end
	return r
end

local function regler(r, pos, agir)
	r.etapes[#r.etapes + 1] = { op = "regler", pos = pos, faire = function(bot, _, e)
		local q = amebots.presence.entite.objet(bot):get_pos()
		if vector.distance({ x = q.x, y = q.y + 1.5, z = q.z }, e.pos) > 4 then return "approcher" end
		local ok, raison = agir(bot, e.pos)
		return ok and "suivante" or "echec", raison
	end }
end

local function charger(v, ids)
	for _, id in ipairs(ids) do
		local p = v.parcelles[id]
		core.load_area({ x = p.x0 - 2, y = p.bas - 8, z = p.z0 - 2 }, { x = p.x1 + 2, y = p.haut + 12, z = p.z1 + 2 })
	end
end

function PLAN.tableau(_, v, e)
	local p = v.parcelles[e.parcelle]
	local bloc = (v.materiaux or {}).bordure
	if not bloc or not core.registered_nodes[bloc] or not amebots.garde.posable(bloc) then bloc = "default:stonebrick" end
	local t, non = e.plan, nil
	if not t then t, non = plans.tableau(v, p, MONDE, bloc) end
	if not t then return nil, non, true end
	e.plan = t
	local r = depuis_poses(t.poses)
	-- le nom vient du modèle : sans accents ni signes (modeles.titre), et jamais une phrase d'humain sur un écran public
	local titre = {}
	for c in v.nom:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		titre[#titre + 1] = #c > 1 and amebots.normaliser(c) or c
	end
	titre = machines.modeles.titre(table.concat(titre))
	if titre == "" or amebots.dialogue.pretend_humain(v.nom) or amebots.dialogue.pretend_humain(titre) then
		titre = "la ville"
	end
	-- un canal par ville : aucun autre écran ne répond
	local canal, ecran = "horloge-ville" .. v.id, "ecran-ville" .. v.id
	regler(r, t.horloge, function(b, pos) return machines.regler_canal(b, pos, canal) end)
	regler(r, t.ecran, function(b, pos) return machines.regler_canal(b, pos, ecran) end)
	regler(r, t.programme, function(b, pos)
		return machines.programmer(b, pos, "accueil_ville", { canal = canal, canal_ecran = ecran, titre = titre })
	end)
	r.dit = "le tableau de la place accueille et donne l'heure"
	return r
end

-- D'où travailler en hauteur sans voler : debout dans la rue, le plus près possible sous le bloc.
local BAS = 3.6 -- des yeux au bloc : il s'arrête à une demi-case près
local function du_sol(niveau)
	return une_fois_pose(function(_, e)
		local mieux, note
		for x = -3, 3 do for z = -3, 3 do
			local p = { x = e.pos.x + x, y = niveau + 1, z = e.pos.z + z }
			local loin = vector.distance({ x = p.x, y = p.y + 1, z = p.z }, e.pos)
			if loin <= BAS and (not note or loin < note) and amebots.deplacement.libre(p)
					and (lire(p.x, niveau, p.z) or "air") ~= "air" then
				mieux, note = p, loin
			end
		end end
		return mieux, not mieux and "nulle part où te tenir dessous" or nil
	end)
end

function PLAN.feux(_, v, e)
	local villes = amebots.ville.plans
	local g = villes.grands_carrefours(v.rues)[e.carrefour]
	if not g then return nil, "ce carrefour n'est plus au plan", true end
	local rue = v.rues[g.rue]
	local eq = routes.plans.carrefour(g.s, g.y, villes.RUES[rue.type].demi, g.demi)
	for _, n in ipairs(eq.noeuds) do
		local p = routes.plans.monde(rue, n[1], n[2], n[3])
		if n[4] == "poteau" and lire(p.x, p.y, p.z) ~= "streets:bigpole" then
			return nil, "les poteaux de ce carrefour ne sont pas debout : c'est Archi qui les pose, en pavant"
		end
	end
	local c = routes.places_des_feux(rue, eq)
	local r = { etapes = routes.etapes_feux(c), cases = { c.controleur.pos }, besoins = {}, coffres = {} }
	for _, f in ipairs(c.feux) do r.cases[#r.cases + 1] = f.pos end
	for _, x in ipairs(r.etapes) do
		x.poste = du_sol(g.y)
		if x.op == "placer" and not C.meme(lire(x.pos.x, x.pos.y, x.pos.z) or "", x.nom) then
			r.besoins[x.nom] = (r.besoins[x.nom] or 0) + 1
		end
	end
	r.dit = "les quatre feux sont en marche"
	return r
end

function PLAN.portes(_, v, e)
	local p = v.parcelles[e.parcelle]
	local l, t, non = {}, e.plan, nil
	for _, q in ipairs(core.find_nodes_in_area({ x = p.x0, y = p.niveau - 1, z = p.z0 },
			{ x = p.x1, y = p.niveau + 6, z = p.z1 }, "group:door")) do
		local n = core.get_node(q).name
		-- le bas d'une porte (pas une trappe), qui n'est à personne
		if n:find("_[abcd]$") and (core.registered_nodes[n].mesecons or {}).effector
				and core.get_meta(q):get_string("owner") == "" then l[#l + 1] = q end
	end
	if not l[1] then return nil, "ce bâtiment n'a pas de porte à équiper", true end
	if not t then t, non = plans.portes(l, p.facade, MONDE) end
	if not t then return nil, non, true end
	e.plan = t
	local r = depuis_poses(t.poses)
	r.dit = ("%d porte(s) s'ouvrent devant qui arrive"):format(t.portes)
	return r
end

function PLAN.tubes(_, v, e)
	local t, non = e.plan, nil
	if not t then
		t, non = plans.tubes(v, v.parcelles[e.parcelle], v.parcelles[e.parcelle2], MONDE, function(p2)
			return C.tourner({ 1, 0, 0 }, p2)
		end)
	end
	if not t then return nil, non, true end
	e.plan = t
	local r = depuis_poses(t.poses)
	r.dit = ("%d tronçons sous la rue : ce qu'on met dans le coffre de l'entrepôt arrive au marché, un objet par coup "
		.. "d'interrupteur"):format(t.tubes)
	return r
end

-- Le courant se monte dans la zone de sa ligne, autour du moteur : le compilateur d'Inge fait tout, câbles compris.
local function monter_courant(c)
	local besoins = {}
	for _, l in ipairs({ c.poses, c.fils }) do
		for _, x in ipairs(l) do
			if not C.meme(lire(x.pos.x, x.pos.y, x.pos.z) or "", x.nom) then besoins[x.nom] = (besoins[x.nom] or 0) + 1 end
		end
	end
	-- jamais là où sera une machine ou un câble, et plutôt du dehors : posté sur la case du poste de commutation, il s'y
	-- enfermait (constaté dans le moteur, 2026-12-24 ; Inge, lui, vole)
	local prises, mx, mz, n = {}, 0, 0, 0
	for _, l in ipairs({ c.poses, c.fils }) do
		for _, x in ipairs(l) do prises[x.pos.x .. "," .. x.pos.z], mx, mz, n = true, mx + x.pos.x, mz + x.pos.z, n + 1 end
	end
	local dehors = une_fois_pose(function(_, e)
		local mieux, note
		for x = -3, 3 do for y = -2, 1 do for z = -3, 3 do
			local p = { x = e.pos.x + x, y = e.pos.y + y, z = e.pos.z + z }
			local sol = lire(p.x, p.y - 1, p.z)
			if not prises[p.x .. "," .. p.z] and vector.distance({ x = p.x, y = p.y + 1, z = p.z }, e.pos) <= BAS
					and amebots.deplacement.libre(p) and sol and (core.registered_nodes[sol] or {}).walkable ~= false then
				local loin = (p.x - mx / n) ^ 2 + (p.z - mz / n) ^ 2
				if not note or loin > note then mieux, note = p, loin end
			end
		end end end
		return mieux, not mieux and "nulle part où te tenir à côté" or nil
	end)
	local etapes = ateliers.etapes_de({ poses = c.poses, fils = c.fils, reglages = {}, programmes = {} })
	for _, e in ipairs(etapes) do e.poste = dehors end
	return { etapes = etapes, besoins = besoins, coffres = {}, sans_zone = true,
		dit = ("%d panneaux et %d batterie(s) pour un moteur de %d EU : la ligne tourne le jour, et un peu après le coucher "
			.. "du soleil (piloter_telesiege marche)"):format(c.panneaux, c.batteries, c.eu) }
end

function PLAN.courant(bot, v, e)
	local l = ligne_de(bot, v.parcelles[e.parcelle])
	if not l then return nil, "ta ligne ne part pas de cette station" end
	local pos = amebots.telesiege.plan(l).moteur_pos
	core.load_area(vector.subtract(pos, 16), vector.add(pos, 16))
	local n = core.get_node(pos)
	local role, def = C.role(n.name)
	if not role or not def.eu or not machines.a_lui(bot, pos) then return nil, "le moteur n'est pas là (motoriser)" end
	if e.plan then return monter_courant(e.plan) end
	local m, non = ateliers.monde(bot, pos)
	if not m then return nil, texte(non) end
	local donne = C.production(C.CATALOGUE.centrale_solaire, pos.y)
	if donne <= 0 then return nil, "sous terre ou trop bas, un panneau solaire ne donne rien ici", true end
	local besoin, raison, zone = -def.eu, nil, amebots.zones.zone_de_travail(bot, pos)
	-- le double de ce qu'il faut : de quoi remplir les batteries pendant que la ligne tourne ; à défaut, juste assez
	local juste = math.ceil(besoin / donne)
	for k = math.min(2 * juste, plans.SOURCES_MAX - 1), juste, -1 do
		for batteries = 2, 1, -1 do
			if k + batteries <= plans.SOURCES_MAX then
				local prog = plans.courant({ pos = pos, noeud = n.name, param2 = n.param2 }, k, batteries, zone)
				local c, err
				if prog then c, err = ateliers.installations.compiler(prog, m) end
				raison = raison or err
				if c then
					local g = { poses = {}, fils = {}, panneaux = k, batteries = batteries, eu = besoin }
					for i, x in ipairs(c.poses) do g.poses[i] = { pos = x.pos, nom = x.nom, param2 = x.param2, role = x.role } end
					for i, x in ipairs(c.fils) do g.fils[i] = { pos = x.pos, nom = x.nom } end
					e.plan = g
					return monter_courant(g)
				end
			end
		end
	end
	return nil, ("pas la place autour du moteur : %s"):format(texte(raison or "il faudrait trop de panneaux")), true
end

-- Travailler ----------------------------------------------------------------------------------------------------------
local function abandonner(v, e, raison)
	e.etat, e.raison, e.plan = "sans", raison, nil
	amebots.ville.sauver()
	core.log("action", ("[amebots] ville %d : équipement %d (%s) laissé : %s"):format(v.id, e.id, e.type, raison))
end

-- La zone du travail : la boîte des cases, et ces cases seulement.
local function ouvrir(bot, cases)
	local a, b = cases[1], cases[1]
	local permises = {}
	for _, p in ipairs(cases) do
		a = { x = math.min(a.x, p.x), y = math.min(a.y, p.y), z = math.min(a.z, p.z) }
		b = { x = math.max(b.x, p.x), y = math.max(b.y, p.y), z = math.max(b.z, p.z) }
		permises[amebots.zones.cle(p)] = true
	end
	local fiche = amebots.fiches.par_nom[bot]
	local non = amebots.zones.refus_ouverture(fiche, "equipement", a, b)
	if non then return nil, non end
	local z = amebots.zones.ouvrir(fiche, "equipement", a, b, {}, bot)
	z.cases = permises
	amebots.zones.sauver()
	return z.id
end

local function voir(bot, v)
	local faits, n, t = 0, 0, {}
	for _, e in ipairs(liste(v)) do
		if e.etat ~= "sans" and possible(e.type) then n = n + 1 end
		if e.etat == "fait" then faits = faits + 1 end
		if pret(bot, v, e) and #t < 4 then t[#t + 1] = ("%d, %s"):format(e.id, dire(v, e)) end
	end
	return fait(("%s : %d équipement(s) sur %d en place. %s"):format(v.nom, faits, n, t[1] and "À poser : "
		.. table.concat(t, " ; ") or "Rien à poser pour l'instant : il faut d'abord que les rues et les bâtiments soient "
		.. "finis"))
end

local function equiper(bot, args, fini)
	local v = amebots.ville.habitee()
	if not v then return refus("il n'y a pas de ville") end
	if not args.equipement then return voir(bot, v) end
	if v.etat == "suspendue" then return refus("la Reine a suspendu la ville : rien de neuf pour l'instant") end
	local e = liste(v)[math.floor(args.equipement)]
	if not e then
		return refus(("pas d'équipement n° %d (equiper_ville sans numéro les donne)"):format(args.equipement))
	end
	if not possible(e.type) then return refus("il manque un mod pour ça sur ce serveur") end
	if e.etat == "fait" then return refus("c'est déjà fait : au suivant") end
	if e.etat == "sans" then return refus("ça ne se peut pas ici : " .. tostring(e.raison)) end
	local ids = plans.apres(v, e)
	for _, id in ipairs(ids) do
		if v.parcelles[id].etat ~= "finie" then
			return refus(("d'abord finir la parcelle %d, %s"):format(id, amebots.ville.dire(v.parcelles[id])))
		end
	end
	charger(v, ids)
	local r, non, sans_espoir = PLAN[e.type](bot, v, e)
	if not r then
		if sans_espoir then abandonner(v, e, non) end
		return refus(non)
	end
	local absent = ateliers.manque(bot, r.besoins)
	if absent then return refus("il te manque " .. absent .. " : fabrique-les, ou commande-les") end
	local zone
	if not r.sans_zone then
		zone, non = ouvrir(bot, r.cases)
		if not zone then return refus(non) end
	end
	amebots.ville.sauver()
	local t = amebots.taches.lancer(bot, "equiper_ville", r.etapes, function(ok, raison, t)
		for _, c in ipairs(r.coffres) do
			if amebots.annulation.pose_par(bot, c.pos) then machines.noter(bot, c.pos, c.nom, true) end
		end
		if zone then amebots.zones.fermer(zone) end
		if ok and t.sautees > 0 then ok, raison = false, t.derniere end
		if ok then
			e.etat, e.t, e.plan = "fait", os.time(), nil
			amebots.ville.sauver()
			core.log("action", ("[amebots] ville %d : %s a posé l'équipement %d (%s)"):format(v.id, bot, e.id, e.type))
			local suite = prochain(bot)
			return fini(true, ("équipement %d en place : %s.%s"):format(e.id, r.dit, suite
				and (" Au suivant : %s (equiper_ville, %d)"):format(dire(v, suite), suite.id) or ""))
		end
		-- une pause n'est pas un échec : seulement ce qui a été refusé en route
		if t.faites == 0 then e.plan = nil end
		if t.sautees > 0 then
			e.echecs = (e.echecs or 0) + 1
			if e.echecs >= ECHECS_MAX then abandonner(v, e, texte(raison)) end
		end
		amebots.ville.sauver()
		fini(false, texte(raison))
	end)
	t.quoi = dire(v, e)
	return { ok = true, resume = ("au travail : %s, %d gestes"):format(dire(v, e), #r.etapes), duree = "tache" }
end

M.liste = { "equiper_ville" }
M.defs = { equiper_ville = {
	args = { equipement = { type = "number", min = 1, max = 100 } },
	ligne = "equiper_ville(equipement) — poser un équipement de la ville ; sans numéro, la liste",
	executer = equiper,
} }
function M.disponible() return amebots.ville.habitee() ~= nil end
M.PLAN = PLAN

return M
