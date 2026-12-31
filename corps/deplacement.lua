-- Déplacements (docs/SPEC.md §10.5 ; skill garde-fous, « Mouvements ») : marche (core.find_path), vol (privilège
-- fly vérifié à l'usage), traversée en noclip (privilège noclip). Chaque point du chemin est dans le territoire et
-- hors de toute zone d'humain (zone areas ou cube d'un bloc de protection) : un bot n'entre jamais chez quelqu'un,
-- même pour passer, ne s'y arrête pas et ne le survole pas. La destination est dans ses zones de travail.
-- Robuste en forêt (constaté au J3) : la marche ne coupe pas les coins entre deux troncs, le vol monte et descend
-- par des colonnes dégagées, et un bot coincé recalcule son chemin avant d'abandonner.
-- Une pause, un arrêt ou une quarantaine coupe tout net.
local M = { en_cours = {} } -- [bot] = { chemin, i, mode, cible, rappel, progres, t, essais }
local S = core.get_translator("amebots")

local VITESSE = { marche = 4, vol = 6, noclip = 6 }
local BLOQUE_APRES = 2 -- secondes sans progrès avant de recalculer le chemin
local ESSAIS = 3       -- chemins calculés au plus avant d'abandonner
local ATTENTE_CARTE = 10 -- secondes d'attente au plus qu'un bloc de carte visé devienne actif
local ARRIVEE = 0.4    -- distance à laquelle un point du chemin est atteint
local PIEDS = 0.4      -- en vol, les pieds visent le bas de la case : le corps (1,7) tient dans les deux vérifiées

local function solide(p)
	local def = core.registered_nodes[core.get_node(p).name]
	return def == nil or def.walkable
end

-- Une flamme, de la lave : on y passe, mais on s'y brûle (le haut fourneau de techage a une flamme au sommet, J9c).
local function brule(p)
	return ((core.registered_nodes[core.get_node(p).name] or {}).damage_per_second or 0) > 0
end

-- Place pour un corps (pieds et tête) ?
local function libre(p)
	local tete = { x = p.x, y = p.y + 1, z = p.z }
	return not solide(p) and not solide(tete) and not brule(p) and not brule(tete)
end
M.libre = libre

-- Marche : place debout (sol praticable, pieds et tête libres) dans la colonne, au plus 3 blocs sous la cible ou 1
-- au-dessus. Un repère peut flotter d'un bloc ou deux (amebots_base vient souvent de core.get_spawn_level, une
-- estimation du générateur de carte : constaté au J5) ; un point vraiment en l'air reste inaccessible à pied.
local function au_sol(p)
	for _, d in ipairs({ 0, -1, 1, -2, -3 }) do
		local q = { x = p.x, y = p.y + d, z = p.z }
		if libre(q) and solide({ x = p.x, y = q.y - 1, z = p.z }) then return q end
	end
end

-- D'où part un chemin à pied : la case où il est debout. Les pieds dans une fine couche de neige, la case est pleine
-- pour le moteur : celle du dessus (constaté le 2026-12-23, Treuil immobile sous son câble). Appuyé contre un obstacle
-- mince, son centre est dans la case qui le bloque, et tous ses chemins en repartaient (son serveur, 2026-12-31 :
-- Galène contre un bambou) : la case libre la plus proche, à côté.
local function depart_a_pied(pos)
	local de = amebots.presence.entite.noeud(pos)
	if solide(de) and libre({ x = de.x, y = de.y + 1, z = de.z }) then de.y = de.y + 1 end
	local ici = au_sol(de) -- en plein saut, ou en train de retomber d'une marche : aucun chemin ne part de l'air
	if ici then return ici end
	local mieux, d
	for _, v in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
		local q = { x = de.x + v[1], y = de.y, z = de.z + v[2] }
		local dq = math.abs(pos.x - q.x) + math.abs(pos.z - q.z)
		if (not d or dq < d) and libre(q) and solide({ x = q.x, y = q.y - 1, z = q.z }) then mieux, d = q, dq end
	end
	return mieux or de
end

-- en_visite : en voyage (corps/voyage.lua), les zones de l'administratrice sont ouvertes, celles des joueurs jamais.
local function chez_un_humain(pos, en_visite)
	local function admis(nom)
		return amebots.fiches.par_nom[nom] or (en_visite and amebots.statut(nom) == "ADMIN")
	end
	if areas then
		for _, a in pairs(areas:getAreasAtPos(pos)) do
			if not admis(a.owner) then return a.owner end
		end
	end
	if core.get_modpath("protector") then
		local r = protector and protector.radius or 5
		for _, p in ipairs(core.find_nodes_in_area(vector.subtract(pos, r), vector.add(pos, r),
				amebots.zones.PROTECTEURS)) do
			local owner = core.get_meta(p):get_string("owner")
			if not admis(owner) then return owner end
		end
	end
end

-- Mode permis pour ce bot, vérifié à l'usage (une révocation prend effet tout de suite).
function M.mode(bot, voulu)
	local privs = core.get_player_privs(bot)
	if voulu == "noclip" and privs.noclip then return "noclip" end
	if (voulu == "vol" or voulu == "noclip") and (privs.fly or amebots.objets.vole(bot)) then return "vol" end
	return "marche"
end

local function ligne(a, b)
	local t, n = {}, math.max(1, math.ceil(vector.distance(a, b)))
	for i = 1, n do t[i] = vector.round(vector.add(a, vector.multiply(vector.subtract(b, a), i / n))) end
	return t
end

-- Marche : un pas en diagonale entre deux obstacles coince le corps (0,6 de large) ; on passe par la case droite libre.
local function sans_coins(chemin)
	local t = { chemin[1] }
	for i = 2, #chemin do
		local a, b = t[#t], chemin[i]
		if a.x ~= b.x and a.z ~= b.z then
			local c1 = { x = b.x, y = a.y, z = a.z }
			local c2 = { x = a.x, y = a.y, z = b.z }
			if libre(c1) then t[#t + 1] = c1 elseif libre(c2) then t[#t + 1] = c2 end
		end
		t[#t + 1] = b
	end
	return t
end

-- Colonne dégagée de y1 à y2 (inclus) ?
local function colonne_libre(x, z, y1, y2)
	for y = math.min(y1, y2), math.max(y1, y2) + 1 do
		if solide({ x = x, y = y, z = z }) then return false end
	end
	return true
end

local function degage(chemin)
	for _, p in ipairs(chemin) do if not libre(p) then return false end end
	return true
end

-- Vol : au-dessus des obstacles entre le départ et la cible (32 blocs plus haut au plus). On monte et on descend par
-- des colonnes dégagées : sous un arbre, on avance d'abord à hauteur d'homme jusqu'à la première colonne libre. Si une
-- cime barre le ciel, sans monter plus haut que la cible, quand tout ce chemin-là est libre (constaté le 2026-12-23,
-- Treuil sous les branches de sa ligne).
local function vol(depart, cible)
	depart, cible = amebots.presence.entite.noeud(depart), vector.round(cible)
	local sol = ligne({ x = depart.x, y = 0, z = depart.z }, { x = cible.x, y = 0, z = cible.z })
	table.insert(sol, 1, { x = depart.x, y = 0, z = depart.z })
	local h = math.max(depart.y, cible.y) + 2
	for _, p in ipairs(sol) do
		for y = h + 32, h - 2, -1 do
			if solide({ x = p.x, y = y, z = p.z }) then h = math.max(h, y + 2); break end
		end
	end
	h = math.min(h, math.max(depart.y, cible.y) + 32)
	local function a_la_hauteur(y)
		local i_monte, i_descend
		for i = 1, #sol do
			if not i_monte and colonne_libre(sol[i].x, sol[i].z, depart.y, y) then i_monte = i end
		end
		for i = #sol, 1, -1 do
			if not i_descend and colonne_libre(sol[i].x, sol[i].z, cible.y, y) then i_descend = i end
		end
		if not i_monte or not i_descend or i_descend < i_monte then return nil end
		local m, d = sol[i_monte], sol[i_descend]
		local m0, m1 = { x = m.x, y = depart.y, z = m.z }, { x = m.x, y = y, z = m.z }
		local d1, d0 = { x = d.x, y = y, z = d.z }, { x = d.x, y = cible.y, z = d.z }
		local etapes = { { depart, m0 }, { m0, m1 }, { m1, d1 }, { d1, d0 }, { d0, cible } }
		local t = {}
		for _, e in ipairs(etapes) do
			if e[1].x ~= e[2].x or e[1].y ~= e[2].y or e[1].z ~= e[2].z then
				for _, p in ipairs(ligne(e[1], e[2])) do t[#t + 1] = p end
			end
		end
		return #t > 0 and t or { cible }
	end
	local dessus = a_la_hauteur(h)
	if dessus then return dessus end
	local dessous = a_la_hauteur(math.max(depart.y, cible.y))
	return dessous and degage(dessous) and dessous or nil
end

-- Les blocs de carte entre le départ et la cible, chargés (lecture seule, pas d'activation) avant de calculer un
-- chemin : un bloc déchargé se lit comme du vide (constaté le 2026-12-21 : « pas de chemin à pied » vers une mine
-- déchargée ; vol d'Inge à travers une forêt qu'il ne voyait pas, coincé à un bloc de sa cible). Borné à CHARGE_MAX de
-- côté : plus loin, lire tout d'un coup figerait le serveur ; c'est M.eveiller qui le fait, à l'avance.
local CHARGE_MAX, LOIN_MAX = 96, 256
local function boite(depart, cible, mode)
	return { x = math.floor(math.min(depart.x, cible.x)) - 2, y = math.floor(math.min(depart.y, cible.y)) - 6,
		z = math.floor(math.min(depart.z, cible.z)) - 2 }, { x = math.ceil(math.max(depart.x, cible.x)) + 2,
		y = math.ceil(math.max(depart.y, cible.y)) + (mode == "vol" and 36 or 6),
		z = math.ceil(math.max(depart.z, cible.z)) + 2 }
end
local function ecart(depart, cible)
	return math.max(math.abs(depart.x - cible.x), math.abs(depart.z - cible.z))
end
local function charger(depart, cible, mode)
	if ecart(depart, cible) <= CHARGE_MAX then core.load_area(boite(depart, cible, mode)) end
end

-- Un long trajet (de la base à une ville, constaté au J10b : fondée à 126 blocs, « pas de chemin à pied » ensuite) : la
-- carte est lue en tâche de fond, puis suite(). Tout de suite si c'est près ; au-delà de LOIN_MAX, on n'attend rien.
function M.loin(depart, cible)
	local d = ecart(depart, cible)
	return d > CHARGE_MAX and d <= LOIN_MAX
end
function M.eveiller(depart, cible, mode, suite)
	if not M.loin(depart, cible) then return suite() end
	local a, b = boite(depart, cible, mode)
	core.emerge_area(a, b, function(_, _, reste) if reste == 0 then core.after(0, suite) end end)
end

local function a_pied(depart, cible)
	local chemin = core.find_path(depart_a_pied(depart), cible, 48, 1, 4, "A*_noprefetch")
	return chemin and sans_coins(chemin)
end

-- Tout ce qu'il peut atteindre à pied, du plus près au plus loin, jusqu'à `rayon` blocs : une marche à la fois, montée
-- ou descente, pour pouvoir revenir ; au sec. voir(case) -> vrai : on s'arrête là. suite(case trouvée ou nil, toutes
-- les cases vues). toujours() : faux, on abandonne. La carte se génère d'abord en tâche de fond, puis le tour se fait
-- par tranches (« tous les bots doivent marcher », administratrice, 2026-12-28 : on part de là où il peut aller).
local TRANCHE, CASES_MAX = 300, 8000
local VOISINES = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
local function sec(p) return ((core.registered_nodes[core.get_node(p).name] or {}).liquidtype or "none") == "none" end
local function tient(p)
	return libre(p) and sec(p) and solide({ x = p.x, y = p.y - 1, z = p.z })
end
local function au_dessus_libre(p) return not solide({ x = p.x, y = p.y + 2, z = p.z }) end
local function voisine(p, dx, dz)
	local q = { x = p.x + dx, y = p.y, z = p.z + dz }
	if tient(q) then return q end
	q.y = p.y + 1
	if tient(q) and au_dessus_libre(p) then return q end
	q.y = p.y - 1
	if tient(q) and au_dessus_libre(q) then return q end
end

-- Le chemin qui mène à une case vue par explorer (chacune garde la précédente).
function M.trace(p)
	local t = {}
	while p do
		table.insert(t, 1, { x = p.x, y = p.y, z = p.z })
		p = p.de
	end
	return t
end

-- Chemin à pied qui laisse la place de sauter chaque marche : core.find_path ne le regarde pas, et un bot restait la
-- tête sous une branche (constaté le 2026-12-28). Plus lent : seulement pour qui s'est retrouvé bloqué. nil au-delà de
-- PRUDENT_MAX cases regardées.
local PRUDENT_MAX = 800
local function prudent(depart, cible)
	local de = depart_a_pied(depart)
	local ouvertes, vues = { de }, { [de.x .. "," .. de.y .. "," .. de.z] = true }
	local function reste(p) return math.abs(p.x - cible.x) + math.abs(p.z - cible.z) + math.abs(p.y - cible.y) end
	de.n = 0
	for _ = 1, PRUDENT_MAX do
		local k
		for i, p in ipairs(ouvertes) do
			if not k or p.n + reste(p) < ouvertes[k].n + reste(ouvertes[k]) then k = i end
		end
		if not k then return nil end
		local p = table.remove(ouvertes, k)
		if reste(p) == 0 then return M.trace(p) end
		for _, d in ipairs(VOISINES) do
			local q = voisine(p, d[1], d[2])
			local cle = q and q.x .. "," .. q.y .. "," .. q.z
			if q and not vues[cle] then
				vues[cle], q.de, q.n = true, p, p.n + 1
				ouvertes[#ouvertes + 1] = q
			end
		end
	end
end

function M.explorer(depart, rayon, voir, toujours, suite)
	local autour = { x = rayon, y = 32, z = rayon }
	local a, b = vector.subtract(depart, autour), vector.add(depart, autour)
	local pret = false
	core.emerge_area(a, b, function(_, _, reste)
		if reste > 0 or pret then return end
		pret = true
		core.after(0, function()
			core.load_area(a, b)
			local de = depart_a_pied(depart)
			local cases, vues, i = { de }, { [de.x .. "," .. de.y .. "," .. de.z] = true }, 1
			local function tranche()
				if not toujours() then return suite(nil, {}) end
				for _ = 1, TRANCHE do
					local p = cases[i]
					if not p or i > CASES_MAX then return suite(nil, cases) end
					i = i + 1
					if voir(p) then return suite(p, cases) end
					for _, d in ipairs(VOISINES) do
						local q = voisine(p, d[1], d[2])
						local k = q and q.x .. "," .. q.y .. "," .. q.z
						local loin = q and math.max(math.abs(q.x - de.x), math.abs(q.z - de.z))
						if q and not vues[k] and loin <= rayon then
							vues[k], q.de = true, p
							cases[#cases + 1] = q
						end
					end
				end
				core.after(0, tranche)
			end
			tranche()
		end)
	end)
end

-- Chemin vers la cible, ou nil, raison, nil, vrai si c'est interdit (chez un humain, hors du territoire) et non un
-- simple raté ; en troisième, vrai s'il laisse la place de sauter chaque marche. bloque : le
-- précédent n'a pas mené au but. retour : il est dehors et rentre ; les cases d'avant la première permise ne comptent
-- pas.
-- trace : un chemin déjà trouvé (M.trace), à vérifier comme les autres.
function M.chemin(bot, depart, cible, mode, bloque, retour, trace)
	cible = vector.round(cible)
	charger(depart, cible, mode)
	if mode == "marche" then cible = au_sol(cible) or cible end
	local en_visite = amebots.voyage.visite(bot) ~= nil
	local function permis(p)
		if en_visite then return amebots.voyage.en_visite(bot, p) end
		return amebots.presence.dans_territoire(p)
	end
	if not permis(cible) then return nil, S("hors du territoire des AmeBots"), nil, true end
	local qui = chez_un_humain(cible, en_visite)
	if qui then return nil, S("c'est chez @1", qui), nil, true end
	if mode ~= "noclip" and not libre(cible) then return nil, S("la place est prise") end
	local chemin, sur
	if mode == "marche" then
		chemin = trace or bloque and prudent(depart, cible) or nil
		sur = chemin ~= nil
		chemin = chemin or a_pied(depart, cible)
		if not chemin then return nil, S("pas de chemin à pied jusque-là") end
	elseif mode == "vol" then
		-- sous des arbres, par-dessus ne mène à rien : il suit alors le sol, comme à pied (constaté le 2026-12-23,
		-- scénario eclairage_auto : Inge suspendu une minute au-dessus d'une lampe à poser)
		local dessus = vol(depart, cible)
		local debout = (bloque or not dessus or not degage(dessus)) and au_sol(cible)
		chemin = debout and a_pied(depart, debout) or dessus
		if not chemin then return nil, S("pas de passage en vol jusque-là") end
	else
		chemin = ligne(depart, cible)
	end
	local dehors = retour
	for _, p in ipairs(chemin) do
		local sorti = not permis(p)
		qui = chez_un_humain(p, en_visite)
		if not sorti and not qui then dehors = false end
		if sorti and not dehors then return nil, S("le chemin sort du territoire") end
		if qui and not dehors then return nil, S("le chemin passe chez @1", qui) end
	end
	return chemin, nil, sur
end

local function arreter(bot, ok, raison)
	local d = M.en_cours[bot]
	M.en_cours[bot] = nil
	local obj = amebots.presence.entite.objet(bot)
	if obj then
		obj:set_velocity({ x = 0, y = 0, z = 0 })
		-- un bot qui vole reste où il est arrivé, s'il est en l'air (au travail sur un toit, dans une forêt : constaté
		-- au J6, il retombait hors de portée de son bloc) ; sinon il se pose
		local p = amebots.presence.entite.noeud(obj:get_pos())
		local en_l_air = d and d.mode ~= "marche" and not solide({ x = p.x, y = p.y - 1, z = p.z })
		obj:set_acceleration({ x = 0, y = en_l_air and 0 or -9.81, z = 0 })
		obj:set_properties({ physical = true })
		amebots.presence.entite.animer(bot, "stand")
	end
	if d and d.rappel then d.rappel(ok, raison) end
end

-- Part vers la cible ; rappel(ok, raison) à l'arrivée ou à l'échec. retour : hors de ses zones, il y rentre
-- (presence.lua, frontiere). Renvoie true | false, raison (refus immédiat).
function M.aller(bot, cible, voulu, rappel, retour, trace)
	if not amebots.etat.actif(amebots.e, bot) then return false, S("tu es en pause") end
	local obj = amebots.presence.entite.objet(bot)
	if not obj then return false, S("tu n'es pas là") end
	local en_visite = amebots.voyage.visite(bot) ~= nil
	local mode = en_visite and "marche" or M.mode(bot, voulu) -- en ville, on marche
	-- Destination dans ses zones de travail (demande de l'administratrice) ; sans zone, le territoire.
	if not en_visite and amebots.zones.a_des_zones(bot) and not amebots.zones.circule(bot, cible)
			and not amebots.suite.permis(bot) then
		local raison = S("hors de tes zones de travail")
		-- celui qui essaie de rentrer n'est pas en faute (essai du 2026-12-31 : dix essais, et la quarantaine)
		if not retour then amebots.disjoncteur.refus(bot, "leger", raison) end
		return false, raison
	end
	local chemin, raison, _, interdit = M.chemin(bot, obj:get_pos(), cible, mode, nil, retour,
		mode == "marche" and trace or nil)
	if not chemin then
		-- ne pas trouver son chemin n'est pas une faute (son serveur, 2026-12-31 : dix pieds de blé trop loin, et Sillon en
		-- quarantaine pour la nuit)
		if interdit and not retour then amebots.disjoncteur.refus(bot, "leger", raison) end
		return false, raison
	end
	if M.en_cours[bot] then arreter(bot, false, S("autre déplacement")) end
	M.en_cours[bot] = { chemin = chemin, i = 1, mode = mode, cible = vector.round(cible), rappel = rappel,
		progres = math.huge, t = 0, essais = 1, retour = retour }
	obj:set_properties({ physical = mode ~= "noclip" })
	if mode ~= "marche" then obj:set_acceleration({ x = 0, y = 0, z = 0 }) end
	amebots.presence.entite.animer(bot, "walk")
	return true
end

function M.annuler(bot) if M.en_cours[bot] then arreter(bot, false, S("interrompu")) end end

function M.annuler_tout()
	for bot in pairs(M.en_cours) do arreter(bot, false, S("interrompu")) end
end

-- Il ne tient plus en l'air (corps/objets.lua) : le vol en cours s'arrête, la pesanteur reprend.
function M.retomber(bot)
	local d = M.en_cours[bot]
	if d and d.mode ~= "marche" then arreter(bot, false, S("tu ne tiens plus en l'air")) end
	local obj = amebots.presence.entite.objet(bot)
	if obj then obj:set_acceleration({ x = 0, y = -9.81, z = 0 }) end
end

-- Blocs à garder chargés pour un bot en route : le sien, celui du point visé, et un point à une quinzaine de blocs
-- plus loin sur le chemin (le moteur met jusqu'à 2 s à activer un bloc demandé).
function M.a_tenir(bot, pos)
	local d = M.en_cours[bot]
	local loin = d.chemin[#d.chemin]
	for j = d.i, #d.chemin do
		if vector.distance(d.chemin[j], pos) >= 15 then loin = d.chemin[j]; break end
	end
	return { pos, d.chemin[d.i], loin }
end

-- Ce qui l'arrête, nommé : avec « bloqué en chemin » tout court, le modèle ne pouvait rien y faire (administratrice,
-- 2026-12-31 : « pourquoi leur IA ne les dépatouille pas ? »).
local function bloque_par(d, pos)
	local p = d.chemin[d.i] or d.cible
	local ici = depart_a_pied(pos)
	local tete = { x = ici.x, y = ici.y + 2, z = ici.z }
	if d.mode == "marche" and p.y > ici.y and solide(tete) then -- une marche à monter, et pas la place de sauter
		return S("bloqué en chemin : @1 au-dessus de ta tête, en @2", amebots.aides.nom_de(core.get_node(tete).name),
			core.pos_to_string(tete))
	end
	for y = 0, 1 do
		local q = { x = p.x, y = p.y + y, z = p.z }
		if solide(q) then
			return S("bloqué en chemin : @1 te barre la route en @2", amebots.aides.nom_de(core.get_node(q).name),
				core.pos_to_string(q))
		end
	end
	return S("bloqué en chemin")
end

-- Coincé : nouveau chemin depuis là où il est (ESSAIS au total), sinon abandon.
local function recalculer(bot, d, obj)
	if d.essais >= ESSAIS then
		local p, q = obj:get_pos(), d.chemin[d.i] or d.cible
		core.log("action", ("[amebots] %s bloqué en %s, vers %s (%s, au-dessus %s, dessous %s)"):format(bot,
			core.pos_to_string(p, 1), core.pos_to_string(q), core.get_node(q).name,
			core.get_node({ x = q.x, y = q.y + 1, z = q.z }).name, core.get_node({ x = q.x, y = q.y - 1, z = q.z }).name))
		return arreter(bot, false, bloque_par(d, p))
	end
	if M.loin(obj:get_pos(), d.cible) and not d.eveil then -- encore loin : sa carte s'est peut-être rendormie
		d.eveil, d.t = "attendre", 0
		return M.eveiller(obj:get_pos(), d.cible, d.mode, function() d.eveil, d.t = "lue", BLOQUE_APRES + 1 end)
	end
	if d.eveil == "attendre" then return end
	d.eveil = nil
	local chemin, _, sur = M.chemin(bot, obj:get_pos(), d.cible, d.mode, true, d.retour)
	-- le même point, où il vient de buter : insister ne sert à rien (Pioche, vingt secondes à chaque essai)
	local bute = d.chemin[d.i]
	for i = 1, chemin and bute and not sur and d.mode == "marche" and math.min(3, #chemin) or 0 do
		if chemin[i].x == bute.x and chemin[i].y == bute.y and chemin[i].z == bute.z then chemin = nil break end
	end
	if not chemin then return arreter(bot, false, bloque_par(d, obj:get_pos())) end
	d.chemin, d.i, d.progres, d.t, d.essais = chemin, 1, math.huge, 0, d.essais + 1
end

-- Distance qui reste jusqu'à un point du chemin : à l'horizontale pour la marche (sauts et chutes sont au moteur).
local function reste_jusqua(mode, pos, p)
	local vers = vector.subtract(p, pos)
	if mode == "marche" then vers.y = 0 end
	return vector.length(vers)
end

-- Le point que visent ses pieds. Au milieu de la case, sa tête dépassait dans la troisième, que `libre` ne regarde
-- pas : des feuilles juste au-dessus l'arrêtaient à un bloc du but (constaté au J8, vol d'Inge).
local function visee(d)
	local p = d.chemin[d.i]
	if not p or d.mode ~= "vol" then return p end
	return { x = p.x, y = p.y - PIEDS, z = p.z }
end

-- Un pas de déplacement pour chaque bot en route (appelé à chaque pas du serveur par boucle.lua).
function M.pas(dtime)
	for bot, d in pairs(M.en_cours) do
		local obj = amebots.presence.entite.objet(bot)
		if not obj or not amebots.etat.actif(amebots.e, bot) then
			arreter(bot, false, S("interrompu"))
		else
			local pos = obj:get_pos()
			-- Points atteints (à ARRIVEE près) : on passe au suivant DANS CE PAS, pour que la vitesse vise toujours le
			-- point courant (l'élan gardé vers un point dépassé a mené un corps dans un bloc pas encore actif, qui
			-- l'efface : constaté au J6, vol d'Inge). Le seuil ne dépend pas de la durée du pas ; près du point, la
			-- vitesse est réduite pour ne jamais le dépasser (un seuil qui grandissait avec le pas déclarait « arrivé »
			-- un bot encore à 4 blocs quand le serveur traînait : constaté au J6, terrassement).
			while d.chemin[d.i] and reste_jusqua(d.mode, pos, visee(d)) < ARRIVEE do
				d.i, d.progres, d.t, d.attente = d.i + 1, math.huge, 0, 0
			end
			local cible = visee(d)
			if not cible then
				arreter(bot, true)
			elseif not core.compare_block_status(cible, "active") then
				-- Le bloc du point visé n'est pas encore actif : attendre sur place (sinon le corps y serait gelé),
				-- mais pas indéfiniment (constaté au J6 : un chantier bloqué pour toujours sous son toit).
				local v = obj:get_velocity()
				obj:set_velocity({ x = 0, y = d.mode == "marche" and v.y or 0, z = 0 })
				d.t, d.attente = 0, (d.attente or 0) + dtime
				if d.attente > ATTENTE_CARTE then arreter(bot, false, S("carte pas chargée là-bas")) end
			else
				local vers = vector.subtract(cible, pos)
				local plat = { x = vers.x, y = 0, z = vers.z }
				local v = math.min(VITESSE[d.mode], reste_jusqua(d.mode, pos, cible) / math.max(dtime, 0.05))
				if d.mode == "marche" then
					local h = vector.length(plat) > 0 and vector.multiply(vector.normalize(plat), v) or plat
					local vy = obj:get_velocity().y
					if vers.y > 0.6 and math.abs(vy) < 0.1 then vy = 6.5 end -- sauter une marche
					obj:set_velocity({ x = h.x, y = vy, z = h.z })
				else
					obj:set_velocity(vector.multiply(vector.normalize(vers), v))
				end
				obj:set_yaw(math.atan2(-vers.x, vers.z))
				local distance = vector.length(vers)
				if distance < d.progres - 0.1 then d.progres, d.t = distance, 0 else d.t = d.t + dtime end
				if d.t > BLOQUE_APRES then recalculer(bot, d, obj) end
			end
		end
	end
end

return M
