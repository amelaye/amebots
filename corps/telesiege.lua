-- Télésièges de Treuil dans le monde (docs/OUTILS.md §10, docs/SPEC.md §10.6 ; jalon J9b) : le carnet des lignes, les
-- étapes de leur construction, le moteur, les sièges, et la veille d'une ligne en marche. Les plans viennent de
-- telesieges.lua (logique pure). Tout ce qui change le monde passe par corps/actions.lua, donc par garde.lua ; un
-- siège, par garde.verifier_siege. Seules les lignes du carnet sont touchées : celle d'un humain n'y est jamais.
local plans = dofile(amebots.modpath .. "/telesieges.lua")
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

local M = { plans = plans }
local S = core.get_translator("amebots")

local PORTEE = 4.4       -- juste sous celle des actions (4,5) : il travaille du sol, sous le câble
local CHOIX = 4.2        -- et celle du poste choisi : il s'arrête à une demi-case près
local ROULE = 0.3        -- blocs par seconde : en dessous, la ligne ne tourne pas vraiment
local ATTENTE_ELAN = 40  -- secondes laissées au câble pour prendre de la vitesse
local ATTENTE_COURANT = 10
local ATTENTE_ARRET = 40
local ATTENTE_PASSAGERS = 90
local CHEMINS_MAX = 5    -- postes essayés pour une même case
local DEVANT = 20        -- cases gardées chargées devant un siège à l'essai (le moteur met 2 s à activer un bloc)
local REGARD_BOUT, PAR_BOUT = 3, 4 -- pour regarder toute la ligne : secondes, blocs de carte à la fois
local LOIN = 100         -- au-delà, personne ne voit la ligne : sa carte peut s'endormir

local maintenant = amebots.aides.maintenant
local function objet(bot) return amebots.presence.entite.objet(bot) end

function M.disponible()
	return core.get_modpath("chair_lift") ~= nil and core.get_modpath("power_generators") ~= nil
		and rawget(core.registered_nodes, plans.ROUE) ~= nil and rawget(core.registered_nodes, plans.MOTEURS[1]) ~= nil
end

function M.regles(nom)
	local d = core.registered_nodes[nom]
	if d and d._steel_rope then return d._steel_rope, d._steel_rope_place, d._friction end
end

-- Carnet --------------------------------------------------------------------------------------------------------------
-- « telesieges » : { suivant, liste = { ["id"] = { id, bot, nom, zones, batie, motorisee, essayee, marche, chutes } } }
-- et « telesiege:<id> » : le plan, écrit une fois.
local stockage, carnet
local lus = {} -- [id] = plan
function M.init(st)
	stockage = st
	local lu = stockage:get_string("telesieges")
	carnet = lu ~= "" and core.parse_json(lu) or {}
	carnet.suivant, carnet.liste = carnet.suivant or 1, carnet.liste or {}
	core.after(0, function() -- le serveur s'est arrêté pendant un tour, ou un essai : plus d'invité, moteur coupé
		for _, l in ipairs(M.lignes()) do
			local restes = {}
			for bot in pairs(l.invites or {}) do restes[#restes + 1] = bot end
			for _, bot in ipairs(restes) do M.desinviter(l, bot) end
			if l.marche and not l.essayee then
				core.load_area(M.plan(l).moteur_pos)
				M.eteindre(l)
			end
		end
	end)
end

function M.sauver() stockage:set_string("telesieges", core.write_json(carnet)) end

function M.plan(l)
	if not lus[l.id] then lus[l.id] = core.parse_json(stockage:get_string("telesiege:" .. l.id)) end
	return lus[l.id]
end

function M.lignes(bot)
	local t = {}
	for _, l in pairs(carnet.liste) do if not bot or l.bot == bot then t[#t + 1] = l end end
	table.sort(t, function(a, b) return a.id < b.id end)
	return t
end

-- La ligne n° id de ce bot, ou sa seule ligne ; sinon nil, raison.
function M.ligne(bot, id)
	local l = id and carnet.liste[tostring(id)]
	if l and l.bot == bot then return l end
	local t = M.lignes(bot)
	if #t == 0 then return nil, S("tu n'as pas encore de télésiège : trace-en un (tracer_telesiege)") end
	return nil, S("tu n'as pas de télésiège n° @1", tostring(id))
end

function M.noter(bot, nom, plan, zones)
	local l = { id = carnet.suivant, bot = bot, nom = nom, zones = zones, chutes = 0 }
	carnet.suivant = carnet.suivant + 1
	carnet.liste[tostring(l.id)] = l
	stockage:set_string("telesiege:" .. l.id, core.write_json(plan))
	lus[l.id] = plan
	M.sauver()
	return l
end

local function repere(l, suite) return ("telesiege:%d%s"):format(l.id, suite or "") end
M.repere = repere

function M.oublier(l)
	carnet.liste[tostring(l.id)] = nil
	stockage:set_string("telesiege:" .. l.id, "")
	lus[l.id] = nil
	for _, s in ipairs({ "", ":arrivee", ":moteur" }) do amebots.zones.repere(repere(l, s), nil) end
	M.sauver()
end

-- Pour /amebots carnet.
function M.registre(bot)
	local t = {}
	for _, l in ipairs(M.lignes(bot)) do
		t[#t + 1] = ("T%d télésiège « %s » : %s"):format(l.id, l.nom, l.marche and "en marche" or l.essayee and "essayé, à "
			.. "l'arrêt" or l.motorisee and "motorisé" or l.batie and "bâti, sans moteur" or "tracé")
	end
	return t
end

-- Le monde vu par le compilateur --------------------------------------------------------------------------------------
function M.monde(depart, arrivee)
	local haut, bas = math.max(depart.y, arrivee.y) + 24, math.min(depart.y, arrivee.y) - 32
	-- seulement les blocs de carte que la ligne traverse : tout le rectangle entre les stations ferait une saccade
	local vus = {}
	local function lire(p)
		local n = core.get_node_or_nil(p)
		if not n then
			local k = math.floor(p.x / 16) .. "," .. math.floor(p.y / 16) .. "," .. math.floor(p.z / 16)
			if vus[k] then return nil end
			vus[k] = true
			core.load_area(p)
			n = core.get_node_or_nil(p)
		end
		return n and n.name ~= "ignore" and n.name or nil
	end
	local function lire3(x, y, z) return lire({ x = x, y = y, z = z }) end
	local function def(nom) return core.registered_nodes[nom] end
	local sols = {}
	return { regles = M.regles, lire = lire, longueur_max = amebots.cfg.telesiege_longueur_max,
		-- le sol (ou le dessus de l'eau), et vrai si rien ne peut s'y dresser : de l'eau, un toit, un dallage
		sol = function(x, z)
			local k = x .. "," .. z
			if sols[k] == nil then
				local y = terrain.surface(lire3, def, x, z, haut, bas)
				local fond = y
				while y and terrain.liquide(def(lire3(x, y + 1, z) or "")) do y = y + 1 end
				sols[k] = y and { y, y > fond or not terrain.naturel(def(lire3(x, fond, z))) } or false
			end
			local s = sols[k]
			if s then return s[1], s[2] end
		end,
		vide = function(nom)
			local d = def(nom)
			return d ~= nil and d.buildable_to == true and not terrain.liquide(d)
		end,
		plein = function(nom)
			local d = def(nom)
			return d == nil or d.walkable ~= false
		end,
		coupable = function(nom)
			local g = (def(nom) or {}).groups or {}
			return terrain.plante(def(nom)) or (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.leafdecay_drop or 0) > 0
		end }
end

-- Où se tenir ---------------------------------------------------------------------------------------------------------
-- Autour d'un point à atteindre, du plus proche au plus loin : ni sous un poteau à dresser, ni trop loin des yeux.
local AUTOUR = {}
for dx = -3, 3 do for dz = -3, 3 do if dx ~= 0 or dz ~= 0 then AUTOUR[#AUTOUR + 1] = { dx, dz } end end end
table.sort(AUTOUR, function(a, b)
	local da, db = a[1] ^ 2 + a[2] ^ 2, b[1] ^ 2 + b[2] ^ 2
	if da ~= db then return da < db end
	if a[1] ~= b[1] then return a[1] < b[1] end
	return a[2] < b[2]
end)

local function a_portee(p, cible) return vector.distance({ x = p.x, y = p.y + 1, z = p.z }, cible) <= CHOIX end

-- pris : cases du plan, où il ne se met pas. Renvoie une position ; ou nil, raison ; ou nil, nil, vrai (la recherche
-- continue au pas suivant) ou "repos" (il volera bientôt de nouveau).
local function place(bot, cible, pris, recherche)
	local d = amebots.deplacement
	local function bonne(p)
		return a_portee(p, cible) and d.libre(p) and not pris[plans.cle(p)] and not pris[p.x .. "," .. p.z]
			and not pris[plans.cle({ x = p.x, y = p.y + 1, z = p.z })] and amebots.zones.circule(bot, p)
	end
	-- au sol, le premier endroit où il peut aller à pied (le plus proche est parfois au sommet d'une souche), et d'où
	-- il peut revenir : on descend quatre blocs d'un coup, on n'en remonte qu'un (constaté : enfermé dans un creux).
	-- Un chemin se calcule cher : un seul par pas du serveur, la suite au pas suivant (recherche : { liste, i, non }).
	local ici = amebots.presence.entite.objet(bot):get_pos()
	if not recherche.liste then
		recherche.liste, recherche.i = {}, 1
		for _, a in ipairs(AUTOUR) do
			for y = cible.y, cible.y - 6, -1 do
				local q = { x = cible.x + a[1], y = y, z = cible.z + a[2] }
				if #recherche.liste < CHEMINS_MAX and bonne(q) and not d.libre({ x = q.x, y = y - 1, z = q.z }) then
					recherche.liste[#recherche.liste + 1] = q
				end
			end
		end
	end
	local but = recherche.liste[recherche.i]
	if but and recherche.aller then -- il sait y aller ; peut-il en revenir ?
		recherche.aller, recherche.i = nil, recherche.i + 1
		if d.chemin(bot, but, ici, "marche") then return but end
		return nil, nil, true
	elseif but then
		local chemin, non = d.chemin(bot, ici, but, "marche")
		if chemin and but.y >= ici.y - 1 then return but end
		if chemin then recherche.aller = true
		else recherche.i, recherche.non = recherche.i + 1, non end
		return nil, nil, true
	end
	local sans_chemin = recherche.non
	local en_l_air = d.mode(bot, "vol") == "vol" or amebots.objets.reprendre_vol(bot)
	if en_l_air == "attendre" then return nil, nil, "repos" end
	for _, a in ipairs(en_l_air and AUTOUR or {}) do
		for y = cible.y, cible.y - 3, -1 do
			local p = { x = cible.x + a[1], y = y, z = cible.z + a[2] }
			if bonne(p) then return p end
		end
	end
	if sans_chemin then return nil, sans_chemin end
	local eau, appui
	for y = cible.y - 1, cible.y - 5, -1 do
		local n = core.get_node_or_nil({ x = cible.x, y = y, z = cible.z })
		local d_ = n and core.registered_nodes[n.name] or {}
		eau, appui = eau or terrain.liquide(d_), appui or d_.walkable
	end
	if eau then return nil, S("bloqué en @1 : c'est au-dessus de l'eau, hors de portée", plans.cle(cible)) end
	return nil, appui and S("pas de place pour s'approcher de @1", plans.cle(cible))
		or S("bloqué en @1 : trop haut, tu ne voles pas", plans.cle(cible))
end

-- sous_le_cable : ces colonnes-là aussi (la ligne tourne : un corps debout y arrêterait les sièges).
local function cases_du_plan(plan, sous_le_cable)
	local t = {}
	for _, p in ipairs(sous_le_cable and plan.anneau or {}) do t[p.x .. "," .. p.z] = true end
	for _, liste in ipairs({ plan.pieces, plan.moteur }) do
		for _, x in ipairs(liste) do t[plans.cle(x.pos)] = true end
	end
	return t
end

-- Complète une étape : d'où la faire, et ne pas la faire de dedans.
local function poste(plan, e, sous_le_cable)
	local pris = cases_du_plan(plan, sous_le_cable)
	e.portee = PORTEE
	e.poste = function(bot, x)
		if x.repos and maintenant() < x.repos then return nil, nil, true end
		x.recherche = x.recherche or {}
		local p, raison, attendre = place(bot, x.pos, pris, x.recherche)
		if attendre ~= true then x.recherche = nil end -- trouvé, impossible, ou à reprendre plus tard
		if attendre == "repos" then x.repos, attendre = maintenant() + 1, true end
		return p, raison, attendre
	end
	return e
end

-- Pour une étape à nous (« faire ») : il n'est pas à portée -> la réponse à rendre ; sinon nil.
local function trop_loin(bot, t, pos)
	if (t.sautees or 0) > 0 then return "arret", t.derniere end
	local o = objet(bot)
	if not o then return "arret", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, pos) > PORTEE then return "approcher" end
end

-- Construire ----------------------------------------------------------------------------------------------------------
local function en_place(pos, nom, param2)
	core.load_area(pos)
	local n = core.get_node(pos)
	return amebots.machines.catalogue.meme(n.name, nom) and (not param2 or n.param2 == param2)
end
M.en_place = en_place

-- Quelqu'un l'a lancée pendant les travaux (un coup de poing sur le moteur suffit) : on s'arrête.
local function tourne(l)
	local plan = M.plan(l)
	return core.get_meta(plan.roue):get_float("lift_speed") > 0
		or core.get_meta(plan.moteur_pos):get_int("punch_control") ~= 0
end

local function etape_piece(bot, t, e)
	if tourne(e.ligne) then return "arret", S("quelqu'un a lancé la ligne : on ne travaille pas dessus") end
	-- un bout de bras ou une roue déjà raccordés sont en place aussi
	if en_place(e.pos, e.nom, e.param2) or e.ensuite and en_place(e.pos, e.ensuite, e.param2) then return "suivante" end
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	local ici = amebots.presence.entite.noeud(objet(bot):get_pos())
	if ici.x == e.pos.x and ici.z == e.pos.z and (ici.y == e.pos.y or ici.y == e.pos.y - 1) then return "approcher" end
	local ok, non = amebots.actions.placer(bot, e.pos, e.nom, e.param2)
	return ok and "suivante" or "arret", non
end

local function etape_cable(bot, t, e)
	if tourne(e.ligne) then return "arret", S("quelqu'un a lancé la ligne : on ne travaille pas dessus") end
	if en_place(e.pos, e.c.nom, e.c.param2) then return "suivante" end
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	-- le bout d'où part le câble est parfois dans le bloc de carte voisin, endormi faute de joueur : on y lirait
	-- « ignore » (constaté au J10b, en haut d'un pylône à cheval sur y = 16)
	core.load_area(vector.subtract(e.pos, 1), vector.add(e.pos, 1))
	if e.c.sur then e.c.face = vector.add(e.c.sur, plans.face(e.c.cote, core.get_node(e.c.sur).param2)) end
	local ok, non = amebots.actions.tendre(bot, e.c, plans.CABLE)
	return ok and "suivante" or "arret", non
end

function M.etapes_construire(l)
	local plan = M.plan(l)
	-- la : ce que le plan met dans chaque case, pour vérifier d'où part chaque segment
	local t, raccord, la = {}, {}, {}
	for _, x in ipairs(plan.raccords) do raccord[plans.cle(x.pos)] = x.nom end
	for _, p in ipairs(plan.couper or {}) do t[#t + 1] = poste(plan, { op = "miner", pos = p }) end
	for _, x in ipairs(plan.pieces) do
		local avec_cable = raccord[plans.cle(x.pos)]
		la[plans.cle(x.pos)] = { nom = avec_cable or x.nom, param2 = x.param2 }
		t[#t + 1] = poste(plan, { op = "monter", pos = x.pos, nom = x.nom, param2 = x.param2, ligne = l,
			ensuite = avec_cable, faire = etape_piece })
		if avec_cable then -- aussitôt en place, un câble dessus
			t[#t + 1] = poste(plan, { op = "raccorder", pos = x.pos, faire = etape_cable, ligne = l,
				c = { pos = x.pos, nom = avec_cable } })
		end
	end
	for _, x in ipairs(plan.cables) do la[plans.cle(x.pos)] = { nom = x.nom, param2 = x.param2 } end
	for _, x in ipairs(plan.cables) do
		t[#t + 1] = poste(plan, { op = "tendre", pos = x.pos, faire = etape_cable, ligne = l, c = { sur = x.sur,
			cote = x.face, vers = x.vers, pos = x.pos, nom = x.nom, param2 = x.param2, depart = la[plans.cle(x.sur)] } })
	end
	return t
end

-- moteur : celui de son sac (plus fort que prévu, au besoin).
function M.etapes_moteur(l, moteur)
	local plan, t = M.plan(l), {}
	for _, x in ipairs(plan.moteur) do
		local nom = vector.equals(x.pos, plan.moteur_pos) and moteur or x.nom
		t[#t + 1] = poste(plan, { op = "monter", pos = x.pos, nom = nom, param2 = x.param2, ligne = l,
			faire = etape_piece })
	end
	return t
end

-- Ce qu'il reste à poser : { [objet] = nombre }.
function M.besoins(plan)
	local b = {}
	local function un(nom) b[nom] = (b[nom] or 0) + 1 end
	for _, x in ipairs(plan.pieces) do
		if not en_place(x.pos, x.nom) and not en_place(x.pos, x.nom .. "_rope") then un(x.nom) end
	end
	for _, x in ipairs(plan.raccords) do if not en_place(x.pos, x.nom) then un(plans.CABLE) end end
	for _, x in ipairs(plan.cables) do if not en_place(x.pos, x.nom) then un(plans.CABLE) end end
	return b
end

-- Lire une ligne ------------------------------------------------------------------------------------------------------
-- Charge ce que traverse la ligne (lecture : la carte s'endort au bout d'une demi-minute sans personne).
local blocs = {} -- [id] = positions, une par bloc de carte
function M.blocs(l)
	if not blocs[l.id] then
		local plan = M.plan(l)
		local vus, t = {}, {}
		for _, p in ipairs(plan.anneau) do
			for _, q in ipairs({ p, { x = p.x, y = p.y - 3, z = p.z } }) do
				local k = math.floor(q.x / 16) .. "," .. math.floor(q.y / 16) .. "," .. math.floor(q.z / 16)
				if not vus[k] then vus[k], t[#t + 1] = true, q end
			end
		end
		t[#t + 1] = plan.moteur_pos
		blocs[l.id] = t
	end
	return blocs[l.id]
end
local function charger(l)
	for _, p in ipairs(M.blocs(l)) do if not core.get_node_or_nil(p) then core.load_area(p) end end
end

function M.boucle(l)
	charger(l)
	return plans.suivre(M.plan(l).roue, core.get_node_or_nil, M.regles)
end

local function tours(pos)
	local m = core.get_meta(pos)
	return m:get_int("L") / math.max(1, m:get_int("Isum"))
end

-- État du moteur et de la roue. eu, demande : courant basse tension reçu et voulu (technic).
function M.etat(l)
	charger(l)
	local plan = M.plan(l)
	local r, m = core.get_meta(plan.roue), core.get_meta(plan.moteur_pos)
	local moteur = amebots.machines.catalogue.role(core.get_node(plan.moteur_pos).name)
	local d = moteur and amebots.machines.catalogue.CATALOGUE[moteur]
	local present = d ~= nil and moteur:find("moteur_telesiege") ~= nil
	return { vitesse = r:get_float("lift_speed"), tours = tours(plan.roue), moteur = present,
		tours_moteur = tours(plan.moteur_pos), ouvert = present and m:get_int("punch_control") ~= 0,
		eu = m:get_int("LV_EU_input"),
		demande = present and -d.eu or 0 }
end

-- Qui est assis là : un joueur ou un bot vraiment accroché au siège, ou nil. Le mod ne rend pas un siège dont le joueur
-- s'est déconnecté : il resterait « occupé », la ligne ne s'arrêterait plus et personne n'y monterait (trouvé en
-- relisant, 2026-12-23) ; on le libère.
local function passager(o, le)
	if not le.driver then return nil end
	local qui = amebots.fiches.par_nom[le.driver] and objet(le.driver) or core.get_player_by_name(le.driver)
	if qui and qui:get_attach() == o then return le.driver end
	le.driver = nil
end

-- Un siège ne dit pas à qui il est, et n'importe quel joueur peut en accrocher un sur le câble d'un bot. Ceux de la
-- ligne sont donc notés un par un, d'après l'identifiant que le moteur donne à chaque entité et qui survit au
-- déchargement de la carte (get_guid, vérifié dans le moteur 5.15.1) : { [guid] = vrai }. Sans lui, aucun n'est à nous.
local function guid(o) return o.get_guid and o:get_guid() or nil end
local function siens(l)
	if type(l.sieges) ~= "table" then l.sieges = {} end
	return l.sieges
end

-- Sièges de cette ligne présents dans la partie active de la carte, triés : { { o, le, pos, passager, tombe, guid,
-- a_nous (posé par le bot de la ligne) } }.
function M.sieges(l)
	local plan, t = M.plan(l), {}
	local vus = {}
	for _, z in ipairs(plan.zones) do
		for _, o in ipairs(core.get_objects_in_area(z[1], z[2])) do
			local le = o:get_luaentity()
			if le and le.name == plans.SIEGE and not vus[o] and le.powered_wheel
					and vector.equals(le.powered_wheel, plan.roue) then
				vus[o] = true
				t[#t + 1] = { o = o, le = le, pos = o:get_pos(), passager = passager(o, le),
					tombe = le.fall, guid = guid(o), a_nous = siens(l)[guid(o) or ""] == true }
			end
		end
	end
	table.sort(t, function(a, b)
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		return a.pos.z < b.pos.z
	end)
	return t
end

function M.passagers(l)
	local t = {}
	for _, s in ipairs(M.sieges(l)) do if s.passager then t[#t + 1] = s.passager end end
	return t
end

-- Marche et arrêt -----------------------------------------------------------------------------------------------------
-- Coupe le moteur de cette ligne, sans attendre personne ni passer par le modèle (veille, démarrage ou essai laissé en
-- plan). Seule écriture hors de garde.lua, et elle ne sait qu'arrêter : aucun nœud ne change, seulement son moteur.
function M.eteindre(l)
	local pos = M.plan(l).moteur_pos
	if amebots.machines.a_lui(l.bot, pos) then core.get_meta(pos):set_int("punch_control", 0) end
	l.marche = nil
	M.sauver()
end

-- Un coup de poing sur un nœud à lui (le moteur : marche ou arrêt).
local function coup(bot, pos)
	local ok, raison = amebots.garde.verifier(bot, "regler", pos)
	if not ok then return false, raison end
	local n = core.get_node(pos)
	local joueur = amebots.machines.joueur(bot, pos)
	core.registered_nodes[n.name].on_punch(pos, n, joueur, { type = "node", under = pos, above = pos })
	return true
end

-- Étape : mettre en marche, et attendre que le câble file.
function M.etape_marche(bot, t, e)
	local s, ici = M.etat(e.ligne), maintenant()
	if not s.moteur then return "arret", S("le moteur n'est plus là") end
	if not s.ouvert then
		if e.depart then return "arret", S("le moteur s'est coupé") end
		local quoi, raison = trop_loin(bot, t, e.pos)
		if quoi then return quoi, raison end
		local ok, non = coup(bot, e.pos)
		if not ok then return "arret", non end
		e.ligne.marche = true -- dès maintenant : un /stop pendant l'élan ne laisse pas une ligne sans veille
		M.sauver()
	end
	e.depart = e.depart or ici
	if s.vitesse >= ROULE and s.tours_moteur > 0 then
		e.ligne.marche = true
		M.sauver()
		t.lancee = true
		return "suivante"
	end
	local sans_courant = s.tours_moteur == 0 and ici - e.depart > ATTENTE_COURANT
	if sans_courant or ici - e.depart > ATTENTE_ELAN then
		M.eteindre(e.ligne) -- on ne laisse pas une ligne prête à partir toute seule
		return "arret", sans_courant and S("pas assez de courant au moteur : @1 EU reçus pour @2", s.eu, s.demande)
			or S("le câble ne prend pas de vitesse : moteur trop faible, ou à graisser")
	end
	return "patienter"
end

-- Étape : arrêter ; jamais avec quelqu'un en l'air.
function M.etape_arret(bot, t, e)
	local s, ici = M.etat(e.ligne), maintenant()
	e.debut = e.debut or ici
	if s.ouvert then
		local assis = M.passagers(e.ligne)
		if #assis > 0 then
			if ici - e.debut < ATTENTE_PASSAGERS then return "patienter" end
			return "arret", S("@1 est encore assis : la ligne continue de tourner", assis[1])
		end
		local quoi, raison = trop_loin(bot, t, e.pos)
		if quoi then return quoi, raison end
		local ok, non = coup(bot, e.pos)
		if not ok then return "arret", non end
		e.debut = ici
	end
	if s.vitesse == 0 and s.tours < 1 then
		e.ligne.marche = nil
		M.sauver()
		return "suivante"
	end
	return ici - e.debut > ATTENTE_ARRET and "arret" or "patienter", S("la roue ne s'arrête pas")
end

-- Sièges --------------------------------------------------------------------------------------------------------------
-- La case du câble où il accroche un siège : près de la station de départ, atteinte du sol.
function M.case_embarquement(plan) return plan.anneau[5] end

local SOUS_LE_CABLE = 2.3125 -- blocs (chair_lift_entity.lua, chair_pos_offset)

-- Sièges, quels qu'ils soient, à cet endroit du câble : { [ObjectRef] = luaentity }.
local function accroches(pos)
	local t = {}
	for _, o in ipairs(core.get_objects_inside_radius({ x = pos.x, y = pos.y - SOUS_LE_CABLE, z = pos.z }, 2)) do
		local le = o:get_luaentity()
		if le and le.name == plans.SIEGE then t[o] = le end
	end
	return t
end

-- Renvoie le siège posé ; ou nil, raison.
local function poser_siege(bot, l, pos)
	local inv = amebots.actions.inventaire
	local case = inv.case_de(bot, plans.SIEGE)
	if not case then return nil, S("tu n'as plus de siège") end
	local ok, raison = amebots.garde.verifier_siege(bot, "poser", { pos = pos, roue = M.plan(l).roue })
	if not ok then return nil, raison end
	local avant = accroches(pos)
	local pile = inv.get(bot):get_stack("main", case)
	local reste = core.registered_items[plans.SIEGE].on_place(pile, amebots.machines.joueur(bot, pos),
		{ type = "node", under = pos, above = { x = pos.x, y = pos.y - 1, z = pos.z } })
	if reste then inv.get(bot):set_stack("main", case, reste) end
	for o, le in pairs(accroches(pos)) do
		if not avant[o] then
			if le.powered_wheel and vector.equals(le.powered_wheel, M.plan(l).roue) and guid(o) then
				siens(l)[guid(o)] = true
				M.sauver()
				inv.sauver(bot)
				return { o = o, le = le, pos = o:get_pos(), guid = guid(o), a_nous = true }
			end
			o:remove() -- accroché, mais il ne trouve pas sa roue : il resterait là pour toujours
			inv.get(bot):add_item("main", plans.SIEGE)
		end
	end
	inv.sauver(bot)
	return nil, S("le siège n'a pas tenu")
end

local rang = {} -- [id] = { [cle] = rang dans l'anneau }
local function rang_de(l, pos)
	if not rang[l.id] then
		rang[l.id] = {}
		for i, p in ipairs(M.plan(l).anneau) do rang[l.id][plans.cle(p)] = i end
	end
	return rang[l.id][plans.cle(vector.round({ x = pos.x, y = pos.y + SOUS_LE_CABLE, z = pos.z }))]
end

-- Où en est ce siège de son tour : e.avance cases parcourues ; faux s'il n'a pas bougé depuis `patience` secondes.
-- Garde chargés la roue, le moteur, le siège, et ce qui l'attend.
local function suivre_siege(t, e, pos, patience)
	local plan, ici = M.plan(e.ligne), maintenant()
	local n, r = #plan.anneau, rang_de(e.ligne, pos)
	e.avance, e.debut, e.vu = e.avance or 0, e.debut or ici, e.vu or ici
	if r and r ~= e.rang then
		if e.rang then
			local pas = (r - e.rang) % n
			if not e.sens then e.sens = pas < n / 2 and 1 or -1 end
			pas = e.sens == 1 and pas or (e.rang - r) % n
			if pas < n / 2 then e.avance = e.avance + pas end
		end
		e.rang, e.vu = r, ici
	end
	local devant = plan.anneau[((e.rang or 1) - 1 + (e.sens or 1) * math.min(DEVANT, n - 1)) % n + 1]
	t.tenir = { plan.moteur_pos, plan.roue, pos, devant }
	return ici - e.vu <= patience
end

-- Étape : le siège d'essai, que personne ne peut prendre, fait un tour complet sans tomber.
function M.etape_essai(bot, t, e)
	local plan, ici = M.plan(e.ligne), maintenant()
	if not e.siege then
		local quoi, raison = trop_loin(bot, t, e.pos)
		if quoi then return quoi, raison end
		local s, non = poser_siege(bot, e.ligne, e.pos)
		if not s then return "arret", non end
		s.le.on_rightclick = function(_, qui)
			core.chat_send_player(qui:get_player_name(),
				S("Siège à l'essai : personne ne monte avant qu'il ait fait le tour."))
		end
		e.siege = s
	end
	local pos = e.siege.o:get_pos()
	if not pos then return "arret", S("le siège d'essai a disparu") end
	if e.siege.le.fall then
		e.siege.le._compte = true
		e.ligne.chutes = e.ligne.chutes + 1
		M.eteindre(e.ligne)
		return "arret", S("le siège d'essai est tombé en @1", plans.cle(vector.round(pos)))
	end
	if not suivre_siege(t, e, pos, 20) then
		return "arret", S("le siège d'essai ne bouge plus, en @1", plans.cle(vector.round(pos)))
	end
	if e.avance < #plan.anneau then return "patienter" end
	e.siege.le.on_rightclick = nil -- il redevient un siège comme les autres
	e.ligne.essayee = true
	M.sauver()
	core.log("action", ("[amebots] télésiège %d : siège d'essai revenu en %d s"):format(e.ligne.id, ici - e.debut))
	t.tour = ici - e.debut
	return "suivante"
end

-- Étape : un siège de plus, `attente` secondes après le précédent.
function M.etape_siege(bot, t, e)
	local ici = maintenant()
	if ici < (t.prochain or 0) then return "patienter" end
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	local s, non = poser_siege(bot, e.ligne, e.pos)
	if not s then return "arret", non end
	t.poses, t.prochain = (t.poses or 0) + 1, ici + (t.attente or 0)
	return "suivante"
end

-- Un collègue à bord -------------------------------------------------------------------------------------------------
-- Le siège vide a fait son tour ; la vraie preuve, c'est quelqu'un dessus. Le bot de la ligne le demande à un collègue
-- (commande d'aide au lieu « telesiege:<n> », outils/collab.lua ; idée de l'administratrice, 2026-12-23). Comme un
-- joueur : accroché au siège, qui le porte ; le mod voit son nom, et personne d'autre ne prend sa place.
local assis = {} -- [bot] = { o, le, ligne }

-- Son siège, ou nil (il en est descendu, le siège a disparu ou est tombé).
function M.assis(bot)
	local a = assis[bot]
	return a and a.o:get_pos() and a.ligne or nil
end

local function s_asseoir(bot, l, s)
	local ok, raison = amebots.garde.verifier_siege(bot, "monter", { pos = s.pos, roue = M.plan(l).roue, hote = l.bot,
		passager = s.passager })
	if not ok then return false, raison end
	s.le.driver = bot
	objet(bot):set_attach(s.o, "", { x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 0 })
	amebots.presence.entite.animer(bot, "sit")
	assis[bot] = { o = s.o, le = s.le, ligne = l }
	core.log("action", ("[amebots] %s s'assoit sur le télésiège %d de %s"):format(bot, l.id, l.bot))
	return true
end

-- Il descend, où qu'il en soit : à côté du siège si la place est libre, sinon juste dessous.
function M.descendre(bot)
	local a, o = assis[bot], objet(bot)
	assis[bot] = nil
	if a and a.o:get_pos() and a.le.driver == bot then a.le.driver = nil end
	if not o or not o:get_attach() then return end
	local p = o:get_pos()
	o:set_detach()
	local but = vector.round(p)
	for _, d in ipairs({ { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }) do
		local q = { x = but.x + d[1], y = but.y, z = but.z + d[2] }
		if amebots.deplacement.libre(q) then but = q; break end
	end
	o:set_pos({ x = but.x, y = but.y - 0.4, z = but.z })
	-- il retombe : sa pesanteur pouvait être coupée depuis un vol ou un travail en l'air, et il flottait là, sans plus
	-- pouvoir marcher nulle part (moteur, 2026-12-31)
	o:set_velocity({ x = 0, y = 0, z = 0 })
	o:set_acceleration({ x = 0, y = -9.81, z = 0 })
	amebots.presence.entite.animer(bot, "stand")
end

local ATTENTE_SIEGE = 150 -- secondes à attendre qu'un siège libre passe

-- Étape : à la station, prendre le premier siège libre qui passe. Sans joueur dans les parages, les sièges s'endorment
-- avec la carte à l'autre bout (constaté le 2026-12-23, scénario `telesiege`) : il en suit un des yeux, ce qui garde
-- la carte éveillée autour et devant lui, jusqu'à ce qu'il arrive ; s'il n'en voit aucun, il regarde un bout après
-- l'autre.
function M.etape_monter(bot, t, e)
	local o, ici = objet(bot), maintenant()
	if not o then return "arret", S("tu n'es pas là") end
	if vector.distance(o:get_pos(), e.depuis) > 1.5 then return "approcher" end
	if M.etat(e.ligne).vitesse < ROULE then return "arret", S("la ligne ne tourne pas") end
	e.debut = e.debut or ici
	local suivi
	for _, s in ipairs(M.sieges(e.ligne)) do
		if not s.passager and not s.tombe then
			if a_portee(o:get_pos(), s.pos) then
				local ok, raison = s_asseoir(bot, e.ligne, s)
				return ok and "suivante" or "arret", raison
			end
			if not suivi or e.suivi and s.o == e.suivi.o then suivi = s end
		end
	end
	if suivi and (not e.suivi or e.suivi.o ~= suivi.o) then e.suivi = { o = suivi.o, ligne = e.ligne } end
	if suivi and suivre_siege(t, e.suivi, suivi.pos, 10) then
		return ici - e.debut < ATTENTE_SIEGE and "patienter" or "arret", S("aucun siège libre n'est passé")
	end
	e.suivi = nil
	local liste = M.blocs(e.ligne)
	local k = math.floor((ici - e.debut) / REGARD_BOUT) * PAR_BOUT
	t.tenir = {}
	for i = 1, PAR_BOUT do t.tenir[i] = liste[(k + i - 1) % #liste + 1] end
	return ici - e.debut < ATTENTE_SIEGE and "patienter" or "arret", S("aucun siège libre n'est passé")
end

-- Étape : assis, un tour complet, puis il descend à la station.
function M.etape_tour(bot, t, e)
	local a, o = assis[bot], objet(bot)
	local pos = a and a.o:get_pos()
	if not pos or not o or o:get_attach() ~= a.o then return "arret", S("tu as perdu ton siège") end
	if a.le.fall then return "arret", S("ton siège est tombé, et toi avec") end
	if not suivre_siege(t, e, pos, 20) then return "arret", S("la ligne s'est arrêtée avec toi dessus") end
	if e.avance < #M.plan(e.ligne).anneau then return "patienter" end
	M.descendre(bot)
	t.tour = maintenant() - e.debut
	e.ligne.essayee_par = bot
	M.sauver()
	core.log("action", ("[amebots] télésiège %d : %s a fait le tour en %d s"):format(e.ligne.id, bot, t.tour))
	if e.apres then e.apres() end
	return "suivante"
end

-- Le collègue est chez l'autre le temps du tour, et seulement là où il ne l'était pas déjà (des travaux en cours). Noté
-- au carnet : un serveur arrêté pendant le tour ne laisse pas une invitation derrière lui (M.init).
function M.inviter(l, bot)
	l.invites = l.invites or {}
	local ids = {}
	for _, id in ipairs(l.zones) do
		local z = amebots.zones.zones()[tostring(id)]
		if z and not (z.invites or {})[bot] and amebots.zones.inviter(id, bot) then ids[#ids + 1] = id end
	end
	l.invites[bot] = #ids > 0 and ids or nil
	M.sauver()
end

function M.desinviter(l, bot)
	for _, id in ipairs((l.invites or {})[bot] or {}) do amebots.zones.desinviter(id, bot) end
	if l.invites then l.invites[bot] = nil end
	M.sauver()
end

-- La ligne que nomme ce lieu (« telesiege:3 »), si elle est à ce bot.
function M.du_lieu(bot, lieu)
	local id = type(lieu) == "string" and amebots.normaliser(lieu):match("^telesiege:(%d+)$")
	return id and M.ligne(bot, id) or nil
end

-- Étape : regarder toute la ligne, un bout après l'autre. Les sièges ne se voient que là où la carte est éveillée, et
-- il faut deux secondes au moteur pour la réveiller. À la fin, un siège noté qu'on n'a vu nulle part n'existe plus (un
-- joueur l'a pris) : oublié. e.ensuite(bot, t, vus) : vus = { [guid] = siège } ; sa réponse est celle de l'étape.
function M.etape_regarder(bot, t, e)
	charger(e.ligne)
	local liste, ici = M.blocs(e.ligne), maintenant()
	e.i, e.vus, e.fin = e.i or 1, e.vus or {}, e.fin or ici + REGARD_BOUT
	t.tenir = {}
	for k = e.i, math.min(#liste, e.i + PAR_BOUT - 1) do t.tenir[#t.tenir + 1] = liste[k] end
	for _, s in ipairs(M.sieges(e.ligne)) do if s.guid then e.vus[s.guid] = s end end
	if ici < e.fin then return "patienter" end
	e.i, e.fin = e.i + PAR_BOUT, nil
	if e.i <= #liste then return "patienter" end
	for g in pairs(siens(e.ligne)) do if not e.vus[g] then siens(e.ligne)[g] = nil end end
	M.sauver()
	return e.ensuite(bot, t, e.vus)
end

-- Étape : reprendre un siège vide à lui, là où il s'est arrêté (ou est tombé). e : { pos, guid }.
function M.etape_reprendre(bot, t, e)
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	local o = core.objects_by_guid and core.objects_by_guid[e.guid]
	local pos = o and o:get_pos()
	if not pos then -- la carte s'éveille autour de lui ; passé ce délai, quelqu'un l'a pris
		e.debut = e.debut or maintenant()
		if maintenant() - e.debut < REGARD_BOUT then return "patienter" end
		siens(e.ligne)[e.guid] = nil
		M.sauver()
		return "suivante"
	end
	local le, inv = o:get_luaentity(), amebots.actions.inventaire
	local assis_la = passager(o, le)
	if assis_la then
		t.occupes = (t.occupes or 0) + 1
		return "suivante"
	end
	if not siens(e.ligne)[e.guid] then return "suivante" end
	if not inv.get(bot):room_for_item("main", plans.SIEGE) then return "arret", S("ton sac est plein") end
	local ok, non = amebots.garde.verifier_siege(bot, "reprendre", { pos = pos, roue = le.powered_wheel })
	if not ok then return "arret", non end
	le:on_punch(amebots.machines.joueur(bot, pos))
	siens(e.ligne)[e.guid] = nil
	M.sauver()
	inv.sauver(bot)
	t.repris = (t.repris or 0) + 1
	return "suivante"
end

-- D'où atteindre un point de la ligne (moteur, câble, siège) : étape complétée.
function M.etape(l, e)
	e.ligne = l
	return poste(M.plan(l), e, true)
end

-- Graisser ------------------------------------------------------------------------------------------------------------
-- Ce qui se graisse sur la ligne : { { pos, reste } }, la roue d'abord.
function M.a_graisser(l)
	charger(l)
	local plan, t = M.plan(l), {}
	local liste = { plan.roue }
	for _, x in ipairs(plan.moteur) do liste[#liste + 1] = x.pos end
	for _, p in ipairs(liste) do
		if core.get_item_group(core.get_node(p).name, "greasable") > 0 then
			t[#t + 1] = { pos = p, reste = core.get_meta(p):get_float("agrease") }
		end
	end
	return t
end

-- De la graisse dans son sac, d'après ce que l'objet en dit (power_generators), ou nil.
function M.graisse(bot)
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		local d = not p:is_empty() and core.registered_items[p:get_name()]
		if d and d._agrease and d.on_use then return p:get_name() end
	end
end

function M.etape_graisser(bot, t, e)
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	local nom = M.graisse(bot)
	if not nom then return "arret", S("tu n'as plus de graisse") end
	local ok, non = amebots.garde.verifier(bot, "regler", e.pos)
	if not ok then return "arret", non end
	local inv = amebots.actions.inventaire
	local case = inv.case_de(bot, nom)
	local reste = core.registered_items[nom].on_use(inv.get(bot):get_stack("main", case),
		inv.faux_joueur(bot, objet(bot):get_pos(), nil, case), { type = "node", under = e.pos, above = e.pos })
	if reste then
		inv.get(bot):set_stack("main", case, reste)
		t.graisses = (t.graisses or 0) + 1
	end
	inv.sauver(bot)
	return "suivante"
end

-- Veille --------------------------------------------------------------------------------------------------------------
-- Coupe le moteur d'une ligne sans attendre personne : un câble rompu, un siège tombé. C'est une soupape : elle ne
-- passe pas par le modèle, ne change aucun nœud, et marche même si son bot est en pause.
local function couper(l, pourquoi)
	l.essayee, l.essayee_par = nil, nil
	M.eteindre(l)
	core.log("action", ("[amebots] télésiège %d arrêté : %s"):format(l.id, pourquoi))
	amebots.disjoncteur.incident(l.bot, ("télésiège %d arrêté : %s"):format(l.id, pourquoi))
	amebots.esprit.declencher(l.bot, 3, ("Ton télésiège n° %d « %s » s'est arrêté : %s. À toi de voir "
		.. "(inspecter_telesiege)."):format(l.id, l.nom, pourquoi))
end

local function quelqu_un(plan)
	for _, z in ipairs(plan.zones) do
		local a, b = vector.subtract(z[1], LOIN), vector.add(z[2], LOIN)
		for _, j in ipairs(core.get_connected_players()) do
			if amebots.zones.dedans(j:get_pos(), a, b) then return true end
		end
		for _, f in ipairs(amebots.fiches.liste) do
			local o = objet(f.nom)
			if o and amebots.zones.dedans(o:get_pos(), a, b) then return true end
		end
	end
	return false
end

-- Un siège qui lit une case de câble non chargée tombe, et le moteur décharge un bloc de carte que personne ne regarde
-- au bout d'une demi-minute. Toutes les 0,5 s ne suffisait pas : un siège passait dans l'intervalle (constaté le
-- 2026-12-23, une chute en deux minutes). M.pas, à chaque pas du serveur, relit donc la ligne avant que ses sièges
-- n'avancent : une dizaine de lectures, et un chargement seulement quand un bloc vient de partir.
local eveillees = {} -- [id] = ligne qui tourne (même sur son élan), avec quelqu'un dans les parages
function M.pas()
	for _, l in pairs(eveillees) do charger(l) end
end

-- Toutes les 0,5 s (boucle.lua) : quelles lignes tournent ? Toutes les 5 s : leur boucle est-elle entière, un siège
-- est-il tombé ?
local REGARD = 5
local prochain = {}
function M.veiller()
	for _, l in ipairs(M.lignes()) do
		local file = l.marche or core.get_meta(M.plan(l).roue):get_float("lift_speed") > 0
		eveillees[l.id] = file and quelqu_un(M.plan(l)) and l or nil
		if l.marche and eveillees[l.id] and maintenant() >= (prochain[l.id] or 0) then
			prochain[l.id] = maintenant() + REGARD
			local b = M.boucle(l)
			local tombe
			for _, s in ipairs(M.sieges(l)) do tombe = tombe or s.tombe and not s.le._compte and s end
			if not b.ferme and not b.absente then
				couper(l, "câble rompu en " .. plans.cle(b.rupture))
			elseif tombe then
				tombe.le._compte = true
				l.chutes = l.chutes + 1
				couper(l, "un siège est tombé en " .. plans.cle(vector.round(tombe.pos)))
			end
		end
	end
end

-- Annulation (annulation.lua) d'une pièce en pos : les sièges de la ligne d'abord, rendus à son bot ; faux si quelqu'un
-- est assis, ou si son sac est plein (la pièce reste, et reste annulable). Seulement une pièce du plan : le générateur
-- qu'Inge a posé à côté n'arrête pas la ligne.
local pieces = {} -- [id] = { [cle] = vrai }
local function du_plan(l, pos)
	if not pieces[l.id] then
		pieces[l.id] = cases_du_plan(M.plan(l))
		for _, p in ipairs(M.plan(l).anneau) do pieces[l.id][plans.cle(p)] = true end
	end
	return pieces[l.id][plans.cle(pos)] == true
end

function M.avant_annulation(pos)
	local nom = core.get_node(pos).name
	if not nom:find("^chair_lift:") and not nom:find("^power_generators:") then return true end
	for _, l in ipairs(M.lignes()) do
		if (l.batie or l.motorisee) and du_plan(l, pos) then
			if #M.passagers(l) > 0 then return false end
			local sac = amebots.actions.inventaire
			for _, s in ipairs(M.sieges(l)) do
				if s.a_nous then
					if not sac.get(l.bot):room_for_item("main", plans.SIEGE) then return false end
					sac.get(l.bot):add_item("main", plans.SIEGE)
					siens(l)[s.guid] = nil
					s.o:remove()
				end
			end
			sac.sauver(l.bot)
			l.batie, l.motorisee, l.essayee, l.essayee_par = nil, nil, nil, nil
			M.eteindre(l)
		end
	end
	return true
end

return M
