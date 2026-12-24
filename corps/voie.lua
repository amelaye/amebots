-- Lignes de train du Chef dans le monde (docs/OUTILS.md §7, docs/SPEC.md §10.6 ; jalon J10) : le carnet des lignes, les
-- étapes de leur construction, les trains, et la veille d'un train en marche. Les tracés viennent de lignes.lua
-- (logique pure). Tout bloc posé ou creusé passe par corps/actions.lua, donc par garde.lua ; un train, par
-- garde.verifier_train. Seules les lignes du carnet sont touchées : le train ou la voie d'un humain n'y sont jamais.
-- Les rails se posent un par un, le bon nœud dans le bon sens (actions.poser_noeud) : l'objet du mod choisit lui-même
-- la courbe, retouche les rails voisins, et chercherait un joueur connecté pour un heurtoir ou un rail LuaATC (il
-- arrêterait le serveur : advtrains 2.5, trackplacer.lua, track_place_node).
local plans = dofile(amebots.modpath .. "/lignes.lua")
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

local M = { plans = plans }
local S = core.get_translator("amebots")

local PORTEE = 4.4      -- juste sous celle des actions (4,5)
local CHOIX = 4.3         -- et celle du poste choisi
local CHEMINS_MAX = 6   -- postes essayés pour une même case
local DEGAGE = 2        -- secondes sans personne devant avant de repartir
local URGENCE = 10      -- freinage d'urgence d'advtrains, blocs par seconde, chaque seconde
local ENV = "amebots"   -- environnement LuaATC des modèles

local function maintenant() return core.get_us_time() / 1e6 end
local function objet(bot) return amebots.presence.entite.objet(bot) end
local function def_de(nom) return core.registered_nodes[nom] or {} end

function M.disponible()
	return rawget(_G, "advtrains") ~= nil and rawget(core.registered_nodes, "advtrains:dtrack_st") ~= nil
		and rawget(core.registered_items, plans.POSEUR) ~= nil
end

-- Un nœud d'advtrains suivi par sa base de données (rail, signal, croix) ?
local function suivi(nom) return (def_de(nom).groups or {}).save_in_at_nodedb ~= nil end
local function est_rail(nom) return ((def_de(nom).groups or {}).advtrains_track or 0) > 0 end
M.est_rail = est_rail

-- Éléments : l'objet à avoir, et le nœud (un rail : son préfixe ; sinon le nœud lui-même).
M.ELEMENTS = {
	heurtoir = { objet = "advtrains:dtrack_bumper_placer", rail = "advtrains:dtrack_bumper" },
	rail_atc = { objet = "advtrains:dtrack_atc_placer", rail = "advtrains:dtrack_atc" },
	rail_luaatc = { objet = "advtrains_luaautomation:dtrack_placer", rail = "advtrains_luaautomation:dtrack" },
	quai = {},
	signal = { objet = "advtrains:signal_off", noeud = "advtrains:signal_off" },
	passage_niveau = { objet = "advtrains:across_off", noeud = "advtrains:across_off" },
}

-- Carnet ------------------------------------------------------------------------------------------
-- « lignes » : { suivant, liste = { ["id"] = { id, bot, nom, zones, batie, trains = { { wagons = { id… }, parti,
-- retenu } }, voyages } } } et « ligne:<id> » : le plan, écrit une fois.
local stockage, carnet
local lus = {} -- [id] = plan
function M.init(st)
	stockage = st
	local lu = stockage:get_string("lignes")
	carnet = lu ~= "" and core.parse_json(lu) or {}
	carnet.suivant, carnet.liste = carnet.suivant or 1, carnet.liste or {}
	for _, l in pairs(carnet.liste) do l.trains = l.trains or {} end
end

function M.sauver() stockage:set_string("lignes", core.write_json(carnet)) end

function M.plan(l)
	if not lus[l.id] then lus[l.id] = core.parse_json(stockage:get_string("ligne:" .. l.id)) end
	return lus[l.id]
end

function M.lignes(bot)
	local t = {}
	for _, l in pairs(carnet.liste) do if not bot or l.bot == bot then t[#t + 1] = l end end
	table.sort(t, function(a, b) return a.id < b.id end)
	return t
end

function M.ligne(bot, id)
	local l = id and carnet.liste[tostring(math.floor(id))]
	if l and l.bot == bot then return l end
	if #M.lignes(bot) == 0 then return nil, S("tu n'as pas encore de ligne : trace-en une (tracer_ligne)") end
	return nil, S("tu n'as pas de ligne n° @1", tostring(id))
end

local function repere(l, suite) return ("ligne:%d%s"):format(l.id, suite or "") end
M.repere = repere

function M.noter(bot, nom, plan, zones)
	local l = { id = carnet.suivant, bot = bot, nom = nom, zones = zones, trains = {}, voyages = 0 }
	carnet.suivant = carnet.suivant + 1
	carnet.liste[tostring(l.id)] = l
	stockage:set_string("ligne:" .. l.id, core.write_json(plan))
	lus[l.id] = plan
	for _, g in ipairs(plan.gares) do
		local r = plan.rails[math.floor((g.de + g.a) / 2)]
		amebots.zones.repere(repere(l, ":" .. g.nom), { x = r.x, y = r.y, z = r.z })
	end
	M.sauver()
	return l
end

function M.oublier(l)
	for _, g in ipairs(M.plan(l).gares) do amebots.zones.repere(repere(l, ":" .. g.nom), nil) end
	carnet.liste[tostring(l.id)] = nil
	stockage:set_string("ligne:" .. l.id, "")
	lus[l.id] = nil
	M.sauver()
end

function M.de_la_zone(id)
	for _, l in ipairs(M.lignes()) do
		for _, z in ipairs(l.zones) do if z == id then return l end end
	end
end

local function zones_ouvertes(l)
	for _, id in ipairs(l.zones) do if not amebots.zones.zones()[tostring(id)] then return false end end
	return true
end
M.zones_ouvertes = zones_ouvertes

function M.gare(plan, nom)
	for _, g in ipairs(plan.gares) do if g.nom == nom then return g end end
end

-- Pour /amebots carnet.
function M.registre(bot)
	local t = {}
	for _, l in ipairs(M.lignes(bot)) do
		t[#t + 1] = ("V%d ligne « %s », %d rails : %s"):format(l.id, l.nom, #M.plan(l).rails, #l.trains > 0
			and ("%d train(s), %d arrivée(s)"):format(#l.trains, l.voyages) or l.batie and "voie posée" or "tracée")
	end
	return t
end

-- Le monde vu par le compilateur ------------------------------------------------------------------
function M.hauteurs(a, b) return math.min(a.y, b.y) - 40, math.max(a.y, b.y) + 48 end -- où l'on cherche le sol

function M.monde(depart, arrivee)
	local bas, haut = M.hauteurs(depart, arrivee)
	local vus, sols, m = {}, {}, {}
	function m.lire(x, y, z)
		local p = { x = x, y = y, z = z }
		local n = core.get_node_or_nil(p)
		if not n then
			local k = math.floor(x / 16) .. "," .. math.floor(y / 16) .. "," .. math.floor(z / 16)
			if vus[k] then return nil end
			vus[k] = true
			core.load_area(p)
			n = core.get_node_or_nil(p)
		end
		return n and n.name ~= "ignore" and n.name or nil
	end
	local function def(nom) return core.registered_nodes[nom] end
	function m.sol(x, z)
		local k = x .. "," .. z
		if sols[k] == nil then
			local y = terrain.surface(m.lire, def, x, z, haut, bas)
			local fond, bati = y, false
			while y and terrain.liquide(def(m.lire(x, y + 1, z) or "")) do y = y + 1 end
			if y then
				bati = not terrain.naturel(def(m.lire(x, fond, z)))
				local dessus = m.lire(x, y + 1, z)
				bati = bati or (dessus ~= nil and est_rail(dessus))
			end
			sols[k] = y and { y, y > fond, bati } or false
		end
		local s = sols[k]
		if s then return s[1], s[2], s[3] end
	end
	function m.vide(nom)
		local d = def(nom)
		return d ~= nil and d.buildable_to == true and not terrain.liquide(d)
	end
	function m.naturel(nom) return not terrain.liquide(def(nom)) and terrain.naturel(def(nom)) end
	function m.plein(nom)
		local d = def(nom)
		return d == nil or d.walkable ~= false
	end
	return m
end

-- Lire un nœud, même là où la carte dort.
local function noeud(pos)
	local n = core.get_node_or_nil(pos)
	if not n then
		core.load_area(pos)
		n = core.get_node(pos)
	end
	return n
end

local function en_place(pos, nom, param2)
	local n = noeud(pos)
	return amebots.machines.catalogue.meme(n.name, nom) and (not param2 or n.param2 == param2)
end

M.en_place = en_place

-- Voie d'un seul tenant depuis le départ : rails parcourus, et celui qui manque (ou nil).
local function connexions(nom, param2)
	return est_rail(nom) and (advtrains.get_track_connections(nom, param2)) or nil
end
function M.suivre(l) return plans.suivre(M.plan(l), noeud, connexions) end

-- Ce qui manque à la voie de croisement (une position), ou nil : elle est entière, ou il n'y en a pas de prévue. Un
-- aiguillage compte quel que soit son état.
function M.manque_croisement(l)
	local plan = M.plan(l)
	for _, r in ipairs(plan.evitement and plan.evitement.rails or {}) do
		if not en_place(r, r.nom, r.param2) then return r end
	end
	for _, a in ipairs(plans.aiguillages(plan)) do
		if not en_place(plan.rails[a.i], a.nom, a.param2) then return plan.rails[a.i] end
	end
end

-- Où se tenir -------------------------------------------------------------------------------------
local AUTOUR = {}
for dx = -3, 3 do for dz = -3, 3 do if dx ~= 0 or dz ~= 0 then AUTOUR[#AUTOUR + 1] = { dx, dz } end end end

-- Au bord d'un vide (un tablier en chantier) : il s'arrête à une demi-case près, et tomberait à l'eau (constaté le
-- 2026-12-23, premier pont essayé).
local function au_bord(p)
	for _, a in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
		local vide = true
		for y = p.y, p.y - 3, -1 do
			if def_de(noeud({ x = p.x + a[1], y = y, z = p.z + a[2] }).name).walkable then vide = false end
		end
		if vide then return true end
	end
	return false
end

-- D'ici, l'atteindra-t-il ? Il s'arrête à une demi-case près, parfois encore sur la marche d'au-dessus (constaté dans
-- une rampe : trop loin de vingt centimètres) : le pire des deux.
local function atteint(p, cible, pile)
	local h = math.sqrt((p.x - cible.x) ^ 2 + (p.z - cible.z) ^ 2) + 0.4
	local bas = p.y + 1 - cible.y
	local v = math.max(math.abs(bas), pile and 0 or math.abs(bas + 1))
	return h * h + v * v <= CHOIX * CHOIX
end

-- Les endroits d'où atteindre `cible`, du préféré au dernier recours : la voie déjà posée d'abord, puis le sol autour.
-- pile : posée d'en haut, debout sur la voie, quitte à être juste au-dessus.
-- a_l_ecart : jamais sur la voie ni tout près, le train va passer (constaté : il lui bloquait lui-même le départ).
local ECART = 2.6
local function pres_de_la_voie(plan, p, i)
	for j = math.max(1, i - 8), math.min(#plan.rails, i + 8) do
		local r = plan.rails[j]
		if (r.x - p.x) ^ 2 + (r.z - p.z) ^ 2 < ECART * ECART and math.abs(r.y - p.y) < 4 then return true end
	end
	return false
end

local function endroits(bot, plan, cible, i, pile, a_l_ecart)
	local d, liste = amebots.deplacement, {}
	local ici = objet(bot):get_pos()
	local function essayer(p, sur_la_voie)
		if terrain.liquide(def_de(noeud(p).name)) then return end -- au fond d'un étang, il n'en remonterait pas
		if not atteint(p, cible, pile) or not d.libre(p) or a_l_ecart and pres_de_la_voie(plan, p, i)
				or d.libre({ x = p.x, y = p.y - 1, z = p.z }) or not amebots.zones.circule(bot, p)
				or p.x == cible.x and p.z == cible.z and not (pile and p.y > cible.y + 1) or au_bord(p) then
			return
		end
		liste[#liste + 1] = { p = p, note = vector.distance(p, ici) + (sur_la_voie and 0 or 8) }
	end
	for j = math.max(1, i - 4), math.min(#plan.rails, i + 4) do
		local r = plan.rails[j]
		if est_rail(noeud(r).name) then essayer({ x = r.x, y = r.y, z = r.z }, true) end
	end
	for _, a in ipairs(AUTOUR) do
		for y = cible.y + 1, cible.y - 5, -1 do essayer({ x = cible.x + a[1], y = y, z = cible.z + a[2] }) end
	end
	table.sort(liste, function(a, b)
		if a.note ~= b.note then return a.note < b.note end
		if a.p.x ~= b.p.x then return a.p.x < b.p.x end
		if a.p.z ~= b.p.z then return a.p.z < b.p.z end
		return a.p.y < b.p.y
	end)
	return liste
end

-- Complète une étape : d'où la faire. i : le rail le plus proche. Un chemin se calcule cher : un seul par pas du
-- serveur.
local function poste(plan, i, e)
	e.portee, e.plan, e.rang_rail = PORTEE, plan, i
	e.poste = function(bot, x)
		x.endroits = x.endroits or endroits(bot, plan, x.pos, i, x.facultatif, x.a_l_ecart)
		x.essayes = x.essayes or {} -- il y est allé, et ce n'était pas assez près : un autre
		x.rang = (x.rang or 0) + 1
		local lieu = x.rang <= CHEMINS_MAX and x.endroits[x.rang]
		if not lieu then
			x.endroits, x.rang = nil, nil
			if x.facultatif then -- le pied d'une pile au fond d'un ravin : il s'en passe, et le dit
				x.saute = true
				return nil, nil, true
			end
			-- que des détours : le plus court, plutôt que d'abandonner (constaté le 2026-12-24 : au pied du remblai, à deux
			-- blocs de la voie, la seule montée était au bout de la gare)
			local detour = x.detour
			if detour then
				x.detour, x.essayes[plans.cle(detour.p)] = nil, true
				return detour.p
			end
			return nil, S("pas de place pour s'approcher de @1", plans.cle(x.pos))
		end
		if x.essayes[plans.cle(lieu.p)] then return nil, nil, true end
		local ici = objet(bot):get_pos()
		local chemin = amebots.deplacement.chemin(bot, ici, lieu.p, "marche")
		if chemin and #chemin <= 3 * vector.distance(ici, lieu.p) + 12 then -- pas le tour du lac pour un bloc
			x.endroits, x.rang = nil, nil
			x.essayes[plans.cle(lieu.p)], x.detour = true, nil
			return lieu.p
		end
		if chemin and (not x.detour or #chemin < x.detour.pas) then x.detour = { p = lieu.p, pas = #chemin } end
		return nil, nil, true
	end
	return e
end

M.sur_la_voie = function(l, i, e) return poste(M.plan(l), i, e) end

local function trop_loin(bot, t, pos, e)
	if (t.sautees or 0) > 0 then return "arret", t.derniere end
	local o = objet(bot)
	if not o then return "arret", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, pos) > PORTEE then return "approcher" end
	if e and e.a_l_ecart and pres_de_la_voie(e.plan, p, e.rang_rail) then return "approcher" end
end

-- Poser -------------------------------------------------------------------------------------------
-- advtrains garde sa propre carte des rails, qu'il ne met à jour qu'avec son objet à lui : on la lui fait relire.
local function relire(pos)
	advtrains.ndb.update(pos)
	advtrains.invalidate_all_paths(pos)
end

local function sous_ses_pieds(bot, pos)
	local ici = amebots.presence.entite.noeud(objet(bot):get_pos())
	return ici.x == pos.x and ici.z == pos.z and (ici.y == pos.y or ici.y == pos.y - 1)
end

-- e : pos, nom, param2 ; objet : ce qu'il prend dans son sac, si le nœud n'a pas le même nom (un rail).
local function etape_poser(bot, t, e)
	if e.saute then return "facultatif", S("hors de portée en @1", plans.cle(e.pos)) end
	if en_place(e.pos, e.nom, e.param2) then return "suivante" end
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi == "approcher" and e.facultatif then
		e.tours = (e.tours or 0) + 1
		if e.tours > 2 then return "facultatif", S("hors de portée en @1", plans.cle(e.pos)) end
	end
	if quoi then return quoi, raison end
	if def_de(e.nom).walkable ~= false and sous_ses_pieds(bot, e.pos) then return "approcher" end
	if not def_de(noeud(e.pos).name).buildable_to then
		return "arret", S("la place est prise (@1)", noeud(e.pos).name)
	end
	local ok, non
	if e.objet then ok, non = amebots.actions.poser_noeud(bot, e.pos, e.objet, e.nom, e.param2)
	else ok, non = amebots.actions.placer(bot, e.pos, e.nom, e.param2) end
	if not ok then return "arret", non end
	if suivi(e.nom) then relire(e.pos) end
	return "suivante"
end

-- Remplacer un rail par un autre de même direction (heurtoir, rail ATC) : l'ancien revient au sac. On attend qu'aucun
-- train n'arrive dessus.
local function etape_remplacer(bot, t, e)
	if en_place(e.pos, e.nom, e.param2) then return "suivante" end
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	for id in pairs(advtrains.occ.reverse_lookup_quick(e.pos) or {}) do
		local tr = advtrains.trains[id]
		if tr and (tr.velocity > 0 or advtrains.get_train_at_pos(e.pos)) then
			e.patience = e.patience or maintenant() + 120
			if maintenant() > e.patience then return "arret", S("un train reste sur ce rail") end
			return "patienter"
		end
	end
	local la = noeud(e.pos).name
	if est_rail(la) then
		if amebots.actions.inventaire.porte(bot, e.objet) == 0 then return "arret", S("tu n'as pas de @1", e.objet) end
		local ok, non = amebots.actions.creuser(bot, e.pos)
		if not ok then return "arret", non end
		relire(e.pos)
		return "attendre"
	end
	return etape_poser(bot, t, e)
end

-- Ce qu'il reste à faire des rails `de` à `a` : étapes, et objets qu'elles demandent. Rail par rail, debout sur la voie
-- déjà posée : dégager de haut en bas, porter (deux niveaux), le rail, puis d'en haut ce qui descend plus bas (piles,
-- pied d'un pont). Par paquets, il partait travailler sur l'autre rive de l'étang (constaté le 2026-12-23).
-- plan : celui de la ligne, ou sa voie de croisement ; autre : le second, dont on ne creuse pas les ouvrages.
local function etapes_de(plan, autre, de, a)
	local etapes, besoins = {}, {}
	local prevu, creuser, porter, dessous = {}, {}, {}, {}
	for _, x in ipairs({ plan, autre }) do
		for _, p in ipairs(x.poser) do prevu[p[2] .. "," .. p[3] .. "," .. p[4]] = p[5] end
	end
	for i = de, a do creuser[i], porter[i], dessous[i] = {}, {}, {} end
	for _, c in ipairs(plan.creuser) do
		for y = c[5], creuser[c[1]] and c[4] or c[5] + 1, -1 do
			local pos = { x = c[2], y = y, z = c[3] }
			local nom = noeud(pos).name
			local d = def_de(nom)
			-- ni ce que le plan y a déjà mis, ni ce qui laisse la place
			if nom ~= prevu[plans.cle(pos)] and not suivi(nom) and (not d.buildable_to or terrain.liquide(d)) then
				table.insert(creuser[c[1]], poste(plan, c[1], { op = "miner", pos = pos }))
			end
		end
	end
	for _, p in ipairs(plan.poser) do
		local pos = { x = p[2], y = p[3], z = p[4] }
		if porter[p[1]] and not en_place(pos, p[5]) then
			local bas = pos.y < plan.rails[p[1]].y - 2 or nil
			table.insert((bas and dessous or porter)[p[1]], poste(plan, p[1], { op = "porter", pos = pos, nom = p[5],
				faire = etape_poser, facultatif = bas }))
			besoins[p[5]] = (besoins[p[5]] or 0) + 1
		end
	end
	local function ranger(liste, sens) -- de haut en bas (-1), ou de bas en haut (1)
		table.sort(liste, function(x, y)
			if x.pos.y ~= y.pos.y then return (x.pos.y - y.pos.y) * sens < 0 end
			if x.pos.x ~= y.pos.x then return x.pos.x < y.pos.x end
			return x.pos.z < y.pos.z
		end)
		for _, e in ipairs(liste) do etapes[#etapes + 1] = e end
	end
	for i = de, a do
		ranger(creuser[i], -1)
		ranger(porter[i], 1)
		local r = plan.rails[i]
		if not est_rail(noeud(r).name) then
			local o = r.pente and plans.POSEUR_PENTE or plans.POSEUR
			besoins[o] = (besoins[o] or 0) + 1
			etapes[#etapes + 1] = poste(plan, i, { op = "rail", pos = { x = r.x, y = r.y, z = r.z }, nom = r.nom,
				param2 = r.param2, objet = o, faire = etape_poser })
		end
		ranger(dessous[i], -1)
	end
	return etapes, besoins
end

function M.etapes_voie(l, de, a)
	local plan = M.plan(l)
	return etapes_de(plan, plan.evitement, de, a)
end

-- La voie de croisement, puis ses deux aiguillages : ils remplacent un rail de la ligne, une fois l'autre voie prête.
function M.etapes_croisement(l)
	local plan = M.plan(l)
	local etapes, besoins = etapes_de(plan.evitement, plan, 1, #plan.evitement.rails)
	local reserve = 0 -- un seul rail d'avance : celui qu'un aiguillage remplace revient au sac
	for _, a in ipairs(plans.aiguillages(plan)) do
		local r = plan.rails[a.i]
		if not en_place(r, a.nom, a.param2) then
			reserve = 1
			etapes[#etapes + 1] = poste(plan, a.i, { op = "remplacer", pos = { x = r.x, y = r.y, z = r.z }, nom = a.nom,
				param2 = a.param2, objet = plans.POSEUR, faire = etape_remplacer })
		end
	end
	if reserve > 0 then besoins[plans.POSEUR] = (besoins[plans.POSEUR] or 0) + reserve end
	return etapes, besoins
end

-- Le rail i, changé pour un élément tourné vers cap (ou, sans préfixe, remis en rail ordinaire).
function M.etape_rail(l, i, objet_, prefixe, cap)
	local plan = M.plan(l)
	local r = plan.rails[i]
	local nom, param2 = r.nom, r.param2
	if prefixe then nom, param2 = plans.droit(prefixe, cap) end
	return poste(plan, i, { op = "remplacer", pos = { x = r.x, y = r.y, z = r.z }, nom = nom, param2 = param2,
		objet = objet_, faire = etape_remplacer })
end

-- Reprendre un signal ou une croix à lui.
function M.etape_reprendre(l, i, pos)
	return poste(M.plan(l), i, { op = "creuser", pos = pos })
end

-- Un signal passe au vert, comme d'un clic : personne d'autre que lui ne le ferait.
local function etape_vert(bot, t, e)
	local quoi, raison = trop_loin(bot, t, e.pos)
	if quoi then return quoi, raison end
	-- mesecons éteint au pas suivant ce qu'on vient de poser : au vert trop tôt, il repassait au rouge
	e.apres = e.apres or maintenant() + 1
	if maintenant() < e.apres then return "patienter" end
	local n = noeud(e.pos)
	if n.name ~= "advtrains:signal_off" then return "suivante" end
	local ok, non = amebots.garde.verifier(bot, "regler", e.pos)
	if not ok then return "arret", non end
	def_de(n.name).on_rightclick(e.pos, n, amebots.actions.inventaire.faux_joueur(bot, e.pos))
	if noeud(e.pos).name == n.name then return "arret", S("le signal reste au rouge") end
	return "suivante"
end

-- À côté du rail i (à gauche de la voie : le quai est à droite), un signal ou une croix, sur un support.
function M.etapes_a_cote(l, i, element)
	local plan, t = M.plan(l), {}
	local r = plan.rails[i]
	local pos = plans.a_cote(r, -2)
	local appui = { x = pos.x, y = pos.y - 1, z = pos.z }
	if def_de(noeud(appui).name).walkable == false then
		t[1] = poste(plan, i, { op = "porter", pos = appui, nom = plans.DALLAGE, faire = etape_poser })
	end
	t[#t + 1] = poste(plan, i, { op = "poser", pos = pos, nom = element.noeud, param2 = math.floor(r.a / 4),
		objet = element.objet, faire = etape_poser })
	if element.noeud == "advtrains:signal_off" then
		t[#t + 1] = poste(plan, i, { op = "regler", pos = pos, faire = etape_vert })
	end
	return t
end

function M.etapes_quai(l, gare)
	local plan, t = M.plan(l), {}
	local r = plan.rails[gare.de]
	local creuser, poser = plans.quai(plan.rails, gare, M.monde(r, r))
	if not creuser then return nil, poser end
	local function proche(pos)
		local mieux, d = gare.de, math.huge
		for i = gare.de, gare.a do
			local e = vector.distance(plan.rails[i], pos)
			if e < d then mieux, d = i, e end
		end
		return mieux
	end
	for _, pos in ipairs(creuser) do t[#t + 1] = poste(plan, proche(pos), { op = "miner", pos = pos }) end
	for _, p in ipairs(poser) do
		t[#t + 1] = poste(plan, proche(p.pos), { op = "poser", pos = p.pos, nom = p.nom, param2 = p.param2,
			faire = etape_poser })
	end
	return t
end

-- Programmer --------------------------------------------------------------------------------------
-- e.champs : ce qu'il écrirait dans le menu du rail ; e.lu() : vrai si le mod l'a bien pris.
local function etape_programmer(bot, t, e)
	local quoi, raison = trop_loin(bot, t, e.pos, e)
	if quoi then return quoi, raison end
	local ok, non = amebots.garde.verifier(bot, "regler", e.pos)
	if not ok then return "arret", non end
	local d = def_de(noeud(e.pos).name)
	if not d.on_receive_fields then return "arret", S("ce rail ne se programme pas") end
	d.on_receive_fields(e.pos, "", e.champs, amebots.actions.inventaire.faux_joueur(bot, e.pos))
	if not e.lu() then return "arret", S("le rail n'a pas gardé sa commande") end
	return "suivante"
end

function M.etape_atc(l, i, commande)
	local r = M.plan(l).rails[i]
	local pos = { x = r.x, y = r.y, z = r.z }
	return poste(M.plan(l), i, { op = "programmer", pos = pos, faire = etape_programmer,
		a_l_ecart = true, champs = { command = commande, save = "oui" }, lu = function()
			local c = advtrains.atc.controllers[core.pos_to_string(pos)]
			return c ~= nil and c.command == commande
		end })
end

-- code : un programme de modeles/luaatc.lua, jamais autre chose (docs/SPEC.md §10.6).
function M.etape_luaatc(l, i, code)
	local r = M.plan(l).rails[i]
	local pos = { x = r.x, y = r.y, z = r.z }
	if not atlatc.envs[ENV] then atlatc.envs[ENV] = atlatc.env_new(ENV) end
	return poste(M.plan(l), i, { op = "programmer", pos = pos, faire = etape_programmer,
		a_l_ecart = true, champs = { env = ENV, code = code, save = "oui" }, lu = function()
			local n = atlatc.active.nodes[core.pos_to_string(pos)]
			return n ~= nil and n.code == code and n.env == ENV and not n.err
		end })
end

-- Ce rail dit-il à un train qui arrive quoi faire ? « atc », « luaatc », ou nil.
function M.programme(l, i)
	local r = M.plan(l).rails[i]
	local cle = core.pos_to_string({ x = r.x, y = r.y, z = r.z })
	local nom = noeud(r).name
	local c = nom:find("^advtrains:dtrack_atc") and advtrains.atc.controllers[cle]
	if c and (c.command or "") ~= "" then return "atc" end
	local n = nom:find("^advtrains_luaautomation:dtrack") and rawget(_G, "atlatc") and atlatc.active.nodes[cle]
	return n and (n.code or "") ~= "" and "luaatc" or nil
end

-- Les deux bouts de la ligne arrêtent-ils les trains ?
function M.bouts_prets(l)
	local plan = M.plan(l)
	for _, nom in ipairs({ "depart", "arrivee" }) do
		if not M.programme(l, M.gare(plan, nom).arrets[1].i) then return false, nom end
	end
	return true
end

-- Trains ------------------------------------------------------------------------------------------
-- Le train d'une fiche de la ligne, tel qu'advtrains le connaît : id, train ; ou nil s'il n'existe plus.
local function vivant(f)
	for _, w in ipairs(f.wagons) do
		local d = advtrains.wagons[w]
		if d and d.train_id and advtrains.trains[d.train_id] then return d.train_id, advtrains.trains[d.train_id] end
	end
end
M.vivant = vivant

local rangs = {} -- [id de ligne] = { ["x,y,z"] = rang du rail }
local function rang(l, pos)
	if not rangs[l.id] then
		rangs[l.id] = {}
		for i, r in ipairs(M.plan(l).rails) do rangs[l.id][plans.cle(r)] = i end
	end
	return rangs[l.id][plans.cle(pos)]
end

-- Ce rail est-il de cette ligne (sa voie, ou sa voie de croisement) ?
local function sur_la_ligne(l, pos)
	if rang(l, pos) then return true end
	local autre = M.plan(l).evitement
	for _, r in ipairs(autre and autre.rails or {}) do
		if r.x == pos.x and r.y == pos.y and r.z == pos.z then return true end
	end
	return false
end

function M.compter_trains(bot)
	local n = 0
	for _, l in ipairs(M.lignes(bot)) do n = n + #l.trains end
	return n
end

-- Où est l'avant du train : rang du rail, ou nil.
function M.rang_du_train(l, train)
	if not train.path then return nil end
	return rang(l, advtrains.round_vector_floor_y(advtrains.path_get(train, math.floor(train.index))))
end

local function passagers(f)
	for _, w in ipairs(f.wagons) do
		if next((advtrains.wagons[w] or {}).seatp or {}) then return true end
	end
	return false
end

-- Un wagon du registre d'advtrains : sa longueur en rails, et s'il tire. Sinon nil.
function M.wagon(nom)
	local p = M.disponible() and rawget(advtrains.wagon_prototypes, nom)
	return p and { longueur = 2 * (p.wagon_span or 1), moteur = p.is_locomotive == true, vitesse = p.max_speed or 10 }
end

-- Donne le départ à un train à quai que personne n'a encore lancé.
local function partir(l, f)
	local id, train = vivant(f)
	if not id or f.parti or not M.bouts_prets(l) then return false end
	local ok = amebots.garde.verifier_train(l.bot, "commander", { ligne = l, train = f })
	if not ok then return false end
	advtrains.atc.train_set_command(train, "S" .. M.plan(l).vitesse, true)
	f.parti, f.reste = true, nil
	M.sauver()
	core.log("action", ("[amebots] %s donne le départ sur la ligne %d « %s »"):format(l.bot, l.id, l.nom))
	return true
end
function M.donner_le_depart(l)
	local n = 0
	for _, f in ipairs(l.trains) do if partir(l, f) then n = n + 1 end end
	return n
end

local depart_libre -- (plus bas, avec la voie de croisement)

-- Étape : le train, à quai au départ, tourné vers la ligne. e.wagons : objets, la locomotive en tête.
function M.etape_train(bot, t, e)
	local quoi, raison = trop_loin(bot, t, e.pos, e)
	if quoi then return quoi, raison end
	local l, plan, sac = e.ligne, M.plan(e.ligne), amebots.actions.inventaire
	if #l.trains > 0 and not depart_libre(l) then -- le second : une fois le premier passé de l'autre côté
		e.patience = e.patience or maintenant() + 180
		if maintenant() > e.patience then return "arret", S("l'autre train n'a pas quitté la gare de départ") end
		return "patienter"
	end
	local cases = {}
	for i = 1, e.avant do cases[i] = plan.rails[i] end
	local ok, non = amebots.garde.verifier_train(bot, "creer", { ligne = l, cases = cases })
	if not ok then return "arret", non end
	local _, conns = advtrains.get_rail_info_at(plan.rails[e.avant])
	local bout
	for c, conn in ipairs(conns or {}) do if conn.c == plan.rails[e.avant].b then bout = c end end
	if not bout then return "arret", S("la voie est coupée à la gare de départ") end
	for _, w in ipairs(e.wagons) do
		if not sac.case_de(bot, w) then return "arret", S("tu n'as pas de @1", w) end
	end
	local f = { wagons = {}, objets = e.wagons, bout = "depart" }
	for i, w in ipairs(e.wagons) do
		sac.get(bot):remove_item("main", ItemStack(w))
		f.wagons[i] = advtrains.create_wagon(w, bot)
	end
	local r = plan.rails[e.avant]
	local id = advtrains.create_new_train_at({ x = r.x, y = r.y, z = r.z }, bout, 0, table.copy(f.wagons))
	if not id then
		for i, w in ipairs(e.wagons) do
			advtrains.wagons[f.wagons[i]] = nil
			sac.get(bot):add_item("main", ItemStack(w))
		end
		sac.sauver(bot)
		return "arret", S("le train ne tient pas sur la voie")
	end
	sac.sauver(bot)
	l.trains[#l.trains + 1] = f
	M.sauver()
	core.log("action", ("[amebots] %s met un train de %d wagon(s) en service, ligne %d « %s »"):format(bot, #f.wagons,
		l.id, l.nom))
	return "suivante"
end

-- Retire un train vide de sa ligne : tous ses wagons au sac. Renvoie vrai, ou nil, raison.
function M.retirer_train(l, f, sans_garde)
	local sac, id = amebots.actions.inventaire, vivant(f)
	if passagers(f) then return nil, S("quelqu'un est assis dedans") end
	for _, w in ipairs(id and advtrains.trains[id].trainparts or {}) do -- (contrôlé ici aussi : une annulation)
		local d = advtrains.wagons[w]
		if d and d.owner ~= l.bot then return nil, S("le wagon de @1 y est attelé", tostring(d.owner)) end
	end
	for _, w in ipairs(f.wagons) do -- une marchandise chargée par un humain ne se perd pas
		local inv = core.get_inventory({ type = "detached", name = "advtrains_wgn_" .. w })
		local plein = false
		for liste in pairs(inv and inv:get_lists() or {}) do plein = plein or not inv:is_empty(liste) end
		-- wagon que personne n'a vu depuis le démarrage : advtrains garde son contenu en texte
		local range = not inv and (advtrains.wagons[w] or {}).ser_inv
		for _, liste in pairs(range and core.deserialize(range) or {}) do plein = plein or next(liste) ~= nil end
		if plein then return nil, S("il y a des marchandises dans un wagon") end
	end
	if not sans_garde then
		local ok, non = amebots.garde.verifier_train(l.bot, "retirer", { ligne = l, train = f })
		if not ok then return nil, non end
	end
	local libres = 0
	for _, pile in ipairs(sac.get(l.bot):get_list("main")) do if pile:is_empty() then libres = libres + 1 end end
	if libres < #f.wagons then return nil, S("ton sac est plein") end
	if id then advtrains.remove_train(id) end
	for i, w in ipairs(f.wagons) do
		if advtrains.wagons[w] then
			local o = advtrains.wagon_objects[w]
			if o and o:get_pos() then o:remove() end
			advtrains.wagon_objects[w], advtrains.wagons[w] = nil, nil
			sac.get(l.bot):add_item("main", ItemStack(f.objets[i]))
		end
	end
	sac.sauver(l.bot)
	for i, g in ipairs(l.trains) do if g == f then table.remove(l.trains, i) break end end
	M.sauver()
	core.log("action", ("[amebots] train retiré de la ligne %d « %s »"):format(l.id, l.nom))
	return true
end

-- Veille ------------------------------------------------------------------------------------------
-- advtrains écrase tout ce qui est sur la voie : les bêtes meurent, un joueur aussi au-dessus de 3 blocs par seconde
-- (trainlogic.lua, train_step_c). Le Chef regarde donc devant ses trains : quelqu'un sur la voie, freinage d'urgence,
-- et le train attend que la place soit libre. Il s'arrête aussi quand le Chef est arrêté, en pause ou en quarantaine.
local CHAMPS = { "atc_command", "atc_delay", "atc_brake_target", "atc_wait_finish", "atc_arrow", "tarvelocity" }

local function retenir(f, train, pourquoi)
	if f.retenu then
		f.retenu.pourquoi = pourquoi
		return
	end
	f.retenu = { pourquoi = pourquoi }
	for _, c in ipairs(CHAMPS) do f.retenu[c] = train[c] end
	advtrains.atc.train_set_command(train, "BB", train.atc_arrow)
	M.sauver()
end

local function relacher(f, train)
	advtrains.atc.train_reset_command(train)
	for _, c in ipairs(CHAMPS) do train[c] = f.retenu[c] end
	f.retenu, f.libre = nil, nil
	M.sauver()
end

-- Voie de croisement -------------------------------------------------------------------------------
-- Deux trains sur une ligne : un tronçon n'en porte jamais qu'un. Chacun attend, sur sa voie, que l'autre ait libéré le
-- tronçon d'après (lignes.lua, attentes). On suit le vrai chemin du train, donc l'état réel des aiguillages.
local troncons = {} -- [id de ligne] = { ["x,y,z"] = tronçon }
local ATTENTE = 15  -- blocs regardés devant un train retenu : arrêté un peu avant la limite, il la voit encore

local function troncon(l, train, index)
	troncons[l.id] = troncons[l.id] or plans.troncons(M.plan(l))
	return troncons[l.id][plans.cle(advtrains.round_vector_floor_y(advtrains.path_get(train, math.floor(index))))]
end

-- Où est ce train, et où va-t-il entrer ?
local function occupation(l, f, train)
	local x = { touche = {}, f = f }
	for i = math.floor(train.end_index), math.ceil(train.index) do
		local b = troncon(l, train, i)
		if b then x.touche[b] = true end
	end
	local ici, v = troncon(l, train, train.index), train.velocity
	local vue = v * v / (2 * URGENCE) + 0.6 * v + 2
	if f.retenu then vue = math.max(vue, ATTENTE) end
	for d = 1, vue do
		local b = troncon(l, train, advtrains.path_get_index_by_offset(train, train.index, d))
		if b and b ~= ici then
			x.vers = b
			break
		end
	end
	return x
end

-- Les trains de la ligne qui doivent attendre : { [fiche du train] = vrai }.
local function attendent(l)
	local liste, t = {}, {}
	if not M.plan(l).evitement or #l.trains < 2 then return t end
	for _, f in ipairs(l.trains) do
		local _, train = vivant(f)
		if not train or not train.path or train.dirty then -- il se recalcule : personne n'avance sans savoir où il est
			for _, g in ipairs(l.trains) do t[g] = g ~= f or nil end
			return t
		end
		liste[#liste + 1] = occupation(l, f, train)
	end
	for k in pairs(plans.attentes(liste)) do t[liste[k].f] = true end
	return t
end

-- La gare de départ et la voie qui en part sont-elles libres pour un second train ?
function depart_libre(l)
	for _, f in ipairs(l.trains) do
		local _, train = vivant(f)
		if train then
			if not train.path or train.dirty then return false end
			local x = occupation(l, f, train)
			if x.touche.depart or x.vers == "depart" or x.touche.droite then return false end
		end
	end
	return true
end

-- Un passant a basculé un aiguillage (un clic suffit), ou mesecons, dès sa pose : le remettre, sinon deux trains
-- prendraient la même voie.
local function redresser(l)
	local plan = M.plan(l)
	for _, a in ipairs(l.batie and plans.aiguillages(plan) or {}) do
		local r = plan.rails[a.i]
		local pos = { x = r.x, y = r.y, z = r.z }
		local etat = advtrains.getstate(pos)
		if etat and etat ~= a.etat and est_rail(noeud(pos).name) and amebots.garde.verifier(l.bot, "regler", pos)
				and advtrains.setstate(pos, a.etat) then
			core.log("action", ("[amebots] ligne %d : aiguillage remis en place en %s"):format(l.id, plans.cle(r)))
		end
	end
end

-- Vivant, et qu'un train blesserait : un joueur, une bête, un bot.
local function fragile(o)
	if o:is_player() then return o:get_attach() == nil end
	local le = o:get_luaentity()
	if not le or le.is_wagon or o:get_attach() then return false end
	return le.name == "amebots:corps" or (o:get_armor_groups().fleshy or 0) > 0 and not le.name:find("^__builtin:")
end

local function quelqu_un_devant(train)
	local vue = train.velocity * train.velocity / (2 * URGENCE) + train.velocity + 3
	local vus = {}
	for d = 0, vue + 1.5, 1.5 do
		local pos = advtrains.path_get(train, math.floor(advtrains.path_get_index_by_offset(train, train.index, d)))
		local k = plans.cle(vector.round(pos))
		if not vus[k] and advtrains.is_node_loaded(advtrains.round_vector_floor_y(pos)) then
			vus[k] = true
			for _, o in ipairs(core.get_objects_inside_radius(pos, 2.2)) do
				if fragile(o) then return o end
			end
		end
	end
end

-- L'arrivée d'un train à un bout de la ligne, comptée une fois : preuve qu'elle marche.
local function compter(l, f, train)
	if train.velocity > 0 then return end
	local i = M.rang_du_train(l, train)
	local bout = i and (i <= plans.GARE and "depart" or i > #M.plan(l).rails - plans.GARE and "arrivee")
	if not bout or f.bout == bout then return end
	f.bout = bout
	l.voyages = l.voyages + 1
	M.sauver()
	core.log("action", ("[amebots] ligne %d « %s » : train arrivé (%s), %d arrivée(s)"):format(l.id, l.nom, bout,
		l.voyages))
	if l.voyages == 2 then -- premier aller-retour
		amebots.esprit.memoire.ajouter(l.bot, ("Le train de ma ligne « %s » a fait son premier aller-retour."):format(l.nom))
	end
end

function M.veiller()
	if not M.disponible() then return end
	for _, l in ipairs(M.lignes()) do
		local pret = amebots.etat.actif(amebots.e, l.bot) and zones_ouvertes(l)
		if pret then redresser(l) end
		local attend = pret and attendent(l) or {}
		for _, f in ipairs(l.trains) do
			local _, train = vivant(f)
			if train and train.path and not train.dirty then
				local devant = pret and (train.velocity > 0 or f.retenu) and quelqu_un_devant(train)
				if not pret then
					if not f.retenu then core.log("action", ("[amebots] ligne %d : train arrêté"):format(l.id)) end
					retenir(f, train, "service")
				elseif devant then
					if not f.retenu then
						core.log("action", ("[amebots] ligne %d : quelqu'un sur la voie, le train freine"):format(l.id))
					end
					retenir(f, train, "voie")
					f.libre = nil
				elseif attend[f] then
					retenir(f, train, "croisement")
					f.libre = nil
				elseif f.retenu then
					f.libre = f.libre or maintenant() + DEGAGE
					if maintenant() >= f.libre and train.velocity == 0 then relacher(f, train) end
				elseif train.off_track and not f.deraille then
					f.deraille = true
					amebots.disjoncteur.incident(l.bot, ("train sorti de la voie, ligne %d"):format(l.id))
				end
				compter(l, f, train)
			end
		end
	end
end

-- Annulation (annulation.lua) ---------------------------------------------------------------------
-- Un rail d'une ligne : tous ses trains d'abord, au sac, où qu'ils soient. Dès le premier rail ôté, advtrains ne sait
-- plus où ils sont (invalidate_path), et ils resteraient sans voie (constaté le 2026-12-24, avec deux trains). Faux si
-- quelqu'un y est assis, si le sac est plein, ou si le train d'un autre est là (le rail reste, et reste annulable).
function M.avant_annulation(pos)
	if not M.disponible() or not est_rail(core.get_node(pos).name) then return true end
	for _, l in ipairs(M.lignes()) do
		if #l.trains > 0 and sur_la_ligne(l, pos) then
			for k = #l.trains, 1, -1 do
				if not M.retirer_train(l, l.trains[k], true) then return false end
			end
		end
	end
	local autres = advtrains.occ.get_trains_at(pos) -- (deux valeurs : la première seule)
	return next(autres) == nil
end

-- Le nœud a été remis sans passer par la pioche : advtrains doit oublier ce qu'il savait du rail, du heurtoir ou du
-- programme qui étaient là, sinon ses trains rouleraient sur une voie qui n'existe plus.
function M.apres_annulation(bot, pos, node, meta)
	if not M.disponible() then return end
	local d = def_de(node.name)
	if suivi(node.name) then
		if d.after_dig_node then
			d.after_dig_node(pos, node, meta, amebots.actions.inventaire.faux_joueur(bot, pos))
		end
	elseif not suivi(core.get_node(pos).name) then
		return
	end
	relire(pos)
end

-- Du travail refait : une ligne dont un rail a disparu n'est plus bâtie.
function M.verifier(l)
	local n, manque = M.suivre(l)
	manque = manque or M.manque_croisement(l)
	if (manque == nil) ~= (l.batie == true) then
		l.batie = manque == nil or nil
		M.sauver()
	end
	return n, manque
end

return M
