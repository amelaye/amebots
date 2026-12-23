-- Compilateur des installations d'Inge (docs/OUTILS.md §6, docs/SPEC.md §4.4 ; jalon J9) : logique pure, testable
-- sans moteur. Le modèle (ou l'outil `relier`) dit QUOI relier à QUOI ; ici se décident les cases exactes : machines
-- posées au sol, injecteur collé à son coffre, portes logiques tournées dans le bon sens, poste de commutation ajouté,
-- câbles et fils tracés sans qu'un réseau en touche un autre. Techage : une machine à vapeur ou une centrale est un
-- assemblage de pièces, posé d'un bloc ; ses axes, câbles et tuyaux se branchent par des jonctions, et les ordres à
-- distance (« commande ») ne posent rien. Le bilan d'énergie et le plafond de machines sont
-- vérifiés avant la première pose. Rien n'est posé ici : corps/taches.lua le fait, bloc par bloc, par garde.lua.
--
-- compiler(programme, monde) -> { poses, fils, reglages, programmes, commandes, besoins, lourdes, remarques } ou nil,
-- erreur.
-- programme = { elements = { { id, machine, x, y, z, orientation } | { id, existant = pos, noeud, param2 } },
--   liaisons = { { de, a, type, borne } }, reglages = { { element, champ, valeur } },
--   programmes = { { element, modele, … } }, sans_courant = vrai pour une machine posée seule }
-- monde = { lieu, orientation, lire(p) -> nom ou nil, vide(nom), solide(nom), permis(p), noeud(role) -> nom ou nil,
--   bornes(type, nom, param2, role) -> { { sens, nom, nature, voisins = { {dx,dy,dz}… } } }, touche(type, nom),
--   place_machines, a_lui(p) -> posé par ce bot, ciel(p) -> le ciel est-il dégagé au-dessus, chaleur -> celle du lieu,
--   terre(nom) -> de la terre, matiere(groupe) -> le bloc de ce groupe à employer }
local mp = amebots.modpath
local machines = dofile(mp .. "/plans/machines.lua")
local reseaux = dofile(mp .. "/plans/reseaux.lua")
local orienter = dofile(mp .. "/plans/orienter.lua")

local M = { machines = machines, reseaux = reseaux, ELEMENTS_MAX = 12, LIAISONS_MAX = 16, PORTEE = 16 }
local cle, plus = reseaux.cle, reseaux.plus

M.TYPES = {}
for t in pairs(machines.LIAISONS) do M.TYPES[#M.TYPES + 1] = t end
table.sort(M.TYPES)

local HAUTEUR_SOL = 4 -- le sol est cherché à tant de blocs au-dessus et au-dessous du lieu
local ECART = 3       -- une place prise : la plus proche libre, à tant de blocs au plus
local ECART_ASSEMBLAGE = 6 -- pour un assemblage, qui a besoin de plus de place
local SUIVRE_MAX = 400 -- tronçons déjà posés que l'on suit
local ECART_LUMIERE = 4 -- une lampe plus près d'une cellule solaire l'éclairerait : l'installation clignoterait
local PORTE_VERS = {} -- facedir -> sa droite
for p2 = 0, 3 do PORTE_VERS[p2] = machines.tourner({ 1, 0, 0 }, p2) end
local MURAL = { { 0, -1, 0, 1 }, { 1, 0, 0, 2 }, { -1, 0, 0, 3 }, { 0, 0, 1, 4 }, { 0, 0, -1, 5 }, { 0, 1, 0, 0 } }

local function distance(a, b) return math.abs(a.x - b.x) + math.abs(a.y - b.y) + math.abs(a.z - b.z) end

-- Élément et réseaux -------------------------------------------------------------------------------------------------
-- État de compilation : e.occupe[clé] = élément ; e.prises[type][clé] = { [borne] = true } : les cases où un tronçon
-- toucherait cette borne ; e.fils[type][clé] = réseau du tronçon prévu ; e.par_case[clé] = ce tronçon (techage).
local function nouvel_etat(monde)
	local e = { monde = monde, occupe = {}, prises = {}, fils = {}, par_case = {}, poses_fils = {}, remarques = {},
		bilans = {} }
	for t in pairs(machines.LIAISONS) do e.prises[t], e.fils[t] = {}, {} end
	return e
end

local function libre(e, p)
	if e.occupe[cle(p)] then return false end
	for t in pairs(machines.LIAISONS) do if e.fils[t][cle(p)] then return false end end
	local n = e.monde.lire(p)
	return n ~= nil and e.monde.vide(n) and e.monde.permis(p)
end

local function porte(e, p) -- quelque chose de plein sous cette case (le monde, ou une machine prévue)
	local d = { x = p.x, y = p.y - 1, z = p.z }
	if e.occupe[cle(d)] then return true end
	local n = e.monde.lire(d)
	return n ~= nil and e.monde.solide(n)
end

-- Hauteur du sol d'une colonne, la plus proche du lieu : une case vide sur du plein.
local function sol(e, x, z)
	for d = 0, HAUTEUR_SOL do
		for _, dy in ipairs(d == 0 and { 0 } or { d, -d }) do
			local p = { x = x, y = e.monde.lieu.y + dy, z = z }
			local n = e.monde.lire(p)
			if n and e.monde.vide(n) and porte(e, p) then return p.y end
		end
	end
end

-- Autour d'une colonne, les colonnes de la plus proche à la plus lointaine, toujours dans le même ordre.
local function autour(ecart)
	local t = {}
	for dx = -ecart, ecart do for dz = -ecart, ecart do t[#t + 1] = { dx, dz } end end
	table.sort(t, function(a, b)
		local da, db = math.abs(a[1]) + math.abs(a[2]), math.abs(b[1]) + math.abs(b[2])
		if da ~= db then return da < db end
		if a[1] ~= b[1] then return a[1] < b[1] end
		return a[2] < b[2]
	end)
	return t
end
local AUTOUR, AUTOUR_ASSEMBLAGE = autour(ECART), autour(ECART_ASSEMBLAGE)

-- Une machine laisse une case libre autour d'elle, pour ses fils, quand il y a la place.
local function serre(e, p)
	for dx = -1, 1 do
		for dz = -1, 1 do
			if e.occupe[cle({ x = p.x + dx, y = p.y, z = p.z + dz })] then return true end
		end
	end
	return false
end

-- Une machine neuve à côté d'un circuit déjà là s'y brancherait toute seule.
local function brancherait(e, el, p)
	for t in pairs(machines.LIAISONS) do
		for _, b in ipairs(e.monde.bornes(t, el.noeud, el.param2 or 0, el.role) or {}) do
			for _, v in ipairs(b.voisins) do
				local n = not e.occupe[cle(plus(p, v))] and e.monde.lire(plus(p, v))
				if n and (machines.liaison_de(n) == t or machines.LIAISONS[t].contact and e.monde.touche(t, n)) then
					return true
				end
			end
		end
	end
	return false
end

-- Place d'un élément neuf : au sol de sa colonne (hauteur 0), ou accroché à un mur ou un plafond plus haut.
local function placer(e, el, dx, dy, dz)
	local x0, z0 = e.monde.lieu.x + dx, e.monde.lieu.z + dz
	for _, tolere in ipairs({ false, true }) do
		for _, a in ipairs(AUTOUR) do
			local x, z = x0 + a[1], z0 + a[2]
			local y = sol(e, x, z)
			local p = y and { x = x, y = y + dy, z = z }
			if p and libre(e, p) and (tolere or not serre(e, p)) and not brancherait(e, el, p) then
				if el.def.pose == "cable" then
					local q = { x = x, y = y + 1, z = z } -- le poste au-dessus de son câble
					if libre(e, q) then return q end
				elseif el.def.pose == "mural" then
					for _, m in ipairs(MURAL) do
						local n = e.monde.lire(plus(p, m))
						if n and e.monde.solide(n) and not (el.def.mur and m[2] ~= 0) then return p, m[4] end
					end
				elseif dy == 0 then
					return p
				end
			end
		end
	end
	if el.def.mur then return nil, ("aucun mur pour y accrocher %s"):format(el.id) end
	if dy > 0 then return nil, ("rien pour porter %s à cette hauteur : mets y = 0"):format(el.id) end
	return nil, ("pas de place libre pour %s (sol, dans ta zone)"):format(el.id)
end

-- Les nœuds d'un élément : lui seul, ou les pièces de son assemblage : { { pos, noeud, param2, cases } }.
local function pieces_de(el, pos, param2)
	pos, param2 = pos or el.pos, param2 or el.param2 or 0
	if el.existant or not (el.def and el.def.pieces) then return { { pos = pos, noeud = el.noeud, param2 = param2 } } end
	local t = {}
	for i, x in ipairs(el.def.pieces) do
		local p = { pos = plus(pos, machines.tourner({ x[2], x[3], x[4] }, param2)), noeud = el.matieres[x[1]] or x[1],
			param2 = x[5] and (x[5] + param2) % 4 or nil, cases = {}, vides = {}, apres = x.apres }
		for j, c in ipairs(x.vides or {}) do p.vides[j] = plus(pos, machines.tourner(c, param2)) end
		for j, c in ipairs(x.cases or {}) do
			p.cases[j] = plus(pos, machines.tourner({ x[2] + c[1], x[3] + c[2], x[4] + c[3] }, param2))
		end
		t[i] = p
	end
	return t
end

local function occuper(e, el)
	for _, x in ipairs(pieces_de(el)) do
		e.occupe[cle(x.pos)] = el
		for _, c in ipairs(x.cases or {}) do e.occupe[cle(c)] = el end
		for _, c in ipairs(x.vides or {}) do e.occupe[cle(c)] = el end -- rien n'y passera
	end
end

-- Un assemblage : toutes ses cases libres, sa base sur du plein, le sens qui rapproche sa sortie de ce qu'il alimente.
-- vises : positions voulues de ce qui lui est relié.
local function placer_assemblage(e, el, vises, sens)
	local x0, z0 = e.monde.lieu.x + el.voulu[1], e.monde.lieu.z + el.voulu[3]
	local sorties = pieces_de(el, { x = 0, y = 0, z = 0 }, 0)[el.def.moteur or 1].pos
	local tours = {}
	for p2 = 0, 3 do
		local d = plus({ x = x0, y = 0, z = z0 }, machines.tourner({ sorties.x + 1, 0, sorties.z }, p2))
		local n = 0
		for _, v in ipairs(vises) do n = n + math.abs(d.x - v.x) + math.abs(d.z - v.z) end
		if not sens or sens == p2 then tours[#tours + 1] = { p2 = p2, n = n } end
	end
	table.sort(tours, function(a, b) return a.n < b.n or (a.n == b.n and a.p2 < b.p2) end)
	local sombre, sans_terre
	local function tient(pos, p2, tolere)
		for i, x in ipairs(pieces_de(el, pos, p2)) do
			if not libre(e, x.pos) or (not tolere and serre(e, x.pos)) then return false end
			if x.pos.y == pos.y and not porte(e, x.pos) then return false end
			for _, c in ipairs(x.cases or {}) do if not libre(e, c) then return false end end
			for _, c in ipairs(x.vides or {}) do if not libre(e, c) then return false end end
			if el.def.sol and x.pos.y == pos.y and not e.monde.terre(e.monde.lire({ x = x.pos.x, y = pos.y - 1,
					z = x.pos.z })) then
				sans_terre = true
				return false
			end
			if el.def.ciel and i > 1 and not e.monde.ciel(x.pos) then sombre = true; return false end
		end
		return true
	end
	for _, tolere in ipairs({ false, true }) do
		for _, a in ipairs(AUTOUR_ASSEMBLAGE) do
			local x, z = x0 + a[1], z0 + a[2]
			local y = sol(e, x, z)
			for _, t in ipairs(y and tours or {}) do
				local pos = { x = x, y = y, z = z }
				if tient(pos, t.p2, tolere) then return pos, t.p2 end
			end
		end
	end
	if sombre then return nil, ("%s a besoin de voir le ciel : rien au-dessus de ses panneaux"):format(el.id) end
	if sans_terre then return nil, ("%s se bâtit sur de la terre, bien à plat"):format(el.id) end
	return nil, ("pas de place à plat pour %s : %d pièces d'un seul tenant, dans ta zone"):format(el.id,
		#el.def.pieces)
end

-- Bornes d'un élément pour un type de liaison, une fois sa place et son sens connus.
local function bornes(e, el, type)
	el.bornes = el.bornes or {}
	if not el.bornes[type] then
		el.bornes[type] = {}
		for _, x in ipairs(pieces_de(el)) do
			for _, b in ipairs(e.monde.bornes(type, x.noeud, x.param2 or 0, el.role) or {}) do
				b.element, b.type, b.pos = el, type, x.pos
				el.bornes[type][#el.bornes[type] + 1] = b
				for _, v in ipairs(b.voisins) do
					local k = cle(plus(x.pos, v))
					e.prises[type][k] = e.prises[type][k] or {}
					e.prises[type][k][b] = true
				end
			end
		end
	end
	return el.bornes[type]
end

-- Réseaux : ensembles de bornes réunies (union-find).
local function racine(b)
	while b.pere do b = b.pere end
	return b
end
local function unir(a, b)
	a, b = racine(a), racine(b)
	if a ~= b then b.pere = a end
	return a
end

-- La borne d'une liaison : celle qu'on nomme (contrôleur : a, b, c, d), sinon la première du bon sens encore libre.
local function choisir_borne(e, el, type, sens, nommee)
	local secours
	for _, b in ipairs(bornes(e, el, type)) do
		if nommee and b.nom == nommee then return b end
		if not b.sens or b.sens == sens then
			if not b.prise and not nommee then
				b.prise = b.nom ~= nil -- une borne nommée ne sert qu'une fois ; une borne ordinaire, autant qu'on veut
				return b
			end
			secours = secours or b
		end
	end
	return secours
end

-- Orientation des portes logiques et des injecteurs -----------------------------------------------------------------
local function vers(liaisons, elements, el, sens, type)
	local t = {}
	for _, l in ipairs(liaisons) do
		local autre = elements[sens == "sortie" and l.a or l.de]
		if l.type == type and (sens == "sortie" and l.de or l.a) == el.id and autre and autre.pos then
			t[#t + 1] = autre.pos
		end
	end
	return t
end

-- Le sens (facedir) qui rapproche le plus les sorties de leurs destinataires, et les entrées de leurs sources. Une
-- borne sans sens (du courant) regarde tout ce qui lui est relié. Rien de relié : elle garde l'orientation demandée.
local function tourner_porte(e, el, liaisons, elements)
	local mieux, note, relie
	for p2 = 0, 3 do
		local n = 0
		for _, type in ipairs(el.def.tourne or { "fil_mesecons" }) do
			for _, b in ipairs(e.monde.bornes(type, el.noeud, p2, el.role) or {}) do
				for _, sens in ipairs(b.sens and { b.sens } or { "sortie", "entree" }) do
					for _, q in ipairs(vers(liaisons, elements, el, sens, type)) do
						n, relie = n + distance(plus(el.pos, b.voisins[1]), q), true
					end
				end
			end
		end
		if not note or n < note then mieux, note = p2, n end
	end
	if relie then el.param2 = mieux end
end

-- L'injecteur se colle au coffre où il prend, tourné vers celui où il envoie ; la liaison coffre -> injecteur
-- devient ce contact, sans tube. Renvoie les liaisons qui restent, ou nil, erreur.
local function coller_injecteur(e, el, liaisons, elements)
	local source, reste, cible = nil, {}, nil
	for _, l in ipairs(liaisons) do
		if l.type == "tube" and l.a == el.id then source = elements[l.de]
		else
			reste[#reste + 1] = l
			if l.type == "tube" and l.de == el.id then cible = elements[l.a] end
		end
	end
	if not source or not source.pos then
		return nil, ("%s doit prendre dans un coffre : liaison tube du coffre à %s"):format(el.id, el.id)
	end
	if not cible or not cible.pos then return nil, ("%s n'envoie nulle part : liaison tube de %s à un coffre")
		:format(el.id, el.id) end
	local choix, note
	for p2 = 0, 3 do
		local v = PORTE_VERS[p2]
		local p = plus(source.pos, v)
		local n = distance(p, cible.pos)
		if libre(e, p) and porte(e, p) and libre(e, plus(p, v)) and (not note or n < note) then
			choix, note = p2, n
		end
	end
	if not choix then return nil, ("pas de place pour %s à côté de son coffre"):format(el.id) end
	el.param2, el.pos = choix, plus(source.pos, PORTE_VERS[choix])
	return reste
end

-- Tracé d'une liaison -----------------------------------------------------------------------------------------------
local function trancon_permis(e, type, reseau, p)
	if not libre(e, p) then return false end
	for b in pairs(e.prises[type][cle(p)] or {}) do if racine(b) ~= reseau then return false end end
	for _, v in ipairs(machines.LIAISONS[type].voisins) do
		local q = plus(p, v)
		local r = e.fils[type][cle(q)]
		if r and racine(r) ~= reseau then return false end
		-- ce qui est déjà bâti là, et qui n'est pas de cette installation
		local n = not e.occupe[cle(q)] and not reseau.la[cle(q)] and e.monde.lire(q)
		if n and e.monde.touche(type, n) then return false end
	end
	return true
end

local function touche(b, p)
	for _, v in ipairs(b.voisins) do
		local q = plus(b.pos, v)
		if q.x == p.x and q.y == p.y and q.z == p.z then return true end
	end
	return false
end

-- Tronçons (prévus, ou déjà dans le monde) qui tiennent à cette borne : { [clé] = position }.
local function relies(e, type, b, reseau)
	local depart = {}
	for _, v in ipairs(b.voisins) do depart[#depart + 1] = plus(b.pos, v) end
	return reseaux.suivre(depart, machines.LIAISONS[type].voisins, function(q)
		return e.fils[type][cle(q)] ~= nil or reseau.la[cle(q)] ~= nil
	end, SUIVRE_MAX)
end

local function trier(positions)
	local t = {}
	for _, p in pairs(positions) do t[#t + 1] = p end
	table.sort(t, function(p, q)
		if p.x ~= q.x then return p.x < q.x end
		if p.y ~= q.y then return p.y < q.y end
		return p.z < q.z
	end)
	return t
end

local function sol_sous(e, p)
	local n = e.monde.lire({ x = p.x, y = p.y - 1, z = p.z })
	return n ~= nil and e.monde.solide(n)
end

local function a_plat(p, q, r) return p.x - q.x == q.x - r.x and p.y - q.y == q.y - r.y and p.z - q.z == q.z - r.z end

-- Lignes de techage (tubelib2) : un tronçon se branche de lui-même sur ce qu'il touche, et n'a que deux bouts. Une
-- ligne neuve ne frôle donc rien, pas même son propre réseau, sauf là où elle s'y joint : cette case-là devient une
-- jonction. Un axe veut une jonction à chaque coude, et tous les neuf tronçons.
local function tracer_ligne(e, l, bde, ba)
	local type, liaison, reseau = l.type, machines.LIAISONS[l.type], racine(bde)
	if touche(bde, ba.pos) and touche(ba, bde.pos) and (not bde.nature or bde.nature ~= ba.nature) then return true end
	local cote_de, cote_a = {}, {}
	if liaison.jonction then
		cote_de, cote_a = relies(e, type, bde, reseau), relies(e, type, ba, reseau)
		for k in pairs(cote_de) do if cote_a[k] then return true end end -- déjà joints
	end
	local depart_ligne, arrivee_ligne = next(cote_de) ~= nil, next(cote_a) ~= nil
	-- ce que touche une case : un tronçon du côté du départ, un du côté de l'arrivée, ou rien d'autre
	local function bords(p)
		local d, a
		for _, v in ipairs(liaison.voisins) do
			local q = plus(p, v)
			local k = cle(q)
			if cote_de[k] then
				if d then return false end
				d = q
			elseif cote_a[k] then
				if a then return false end
				a = q
			elseif e.fils[type][k] or reseau.la[k] then
				return false
			else
				local n = not e.occupe[k] and e.monde.lire(q)
				if n and e.monde.touche(type, n) then return false end
			end
		end
		return true, d, a
	end
	local function permise(p)
		if not libre(e, p) then return false end
		for b in pairs(e.prises[type][cle(p)] or {}) do
			if not (b == bde and not depart_ligne) and not (b == ba and not arrivee_ligne) then return false end
		end
		return (bords(p))
	end
	local depuis = {}
	if depart_ligne then
		for _, q in ipairs(trier(cote_de)) do
			for _, v in ipairs(liaison.voisins) do depuis[#depuis + 1] = plus(q, v) end
		end
	else
		for _, v in ipairs(bde.voisins) do depuis[#depuis + 1] = plus(bde.pos, v) end
	end
	local trace, raison = reseaux.chemin({ depuis = depuis, voisins = liaison.voisins, vers = ba.pos,
		virage = liaison.virage, libre = permise, sol = function(p) return sol_sous(e, p) end,
		but = function(p)
			if not arrivee_ligne then return touche(ba, p) end
			local _, _, a = bords(p)
			return a ~= nil
		end })
	if not trace then
		return nil, ("impossible de relier %s à %s (%s) : %s"):format(bde.element.id, ba.element.id, liaison.nom, raison)
	end
	-- les deux bouts, au-delà du tracé : une borne, ou le tronçon que l'on rejoint (qui devient une jonction)
	local function joindre(q)
		if not q then return end
		local k = cle(q)
		if e.par_case[k] then e.par_case[k].jonction = true
		elseif not e.monde.jonction(type, e.monde.lire(q)) then -- déjà posé : à remplacer
			local f = { type = type, pos = q, jonction = true, remplace = true }
			e.par_case[k], e.poses_fils[#e.poses_fils + 1] = f, f
		end
	end
	local _, avant = bords(trace[1])
	local _, _, apres = bords(trace[#trace])
	joindre(avant)
	joindre(apres)
	local d, droit = avant or bde.pos, 0
	for i, p in ipairs(trace) do
		local f = { type = type, pos = p }
		droit = droit + 1
		if liaison.coude and (not a_plat(d, p, trace[i + 1] or apres or ba.pos) or droit > liaison.droit) then
			f.jonction, droit = true, 0
		end
		d, e.fils[type][cle(p)], e.par_case[cle(p)] = p, bde, f
		reseau.fils[#reseau.fils + 1] = p
		e.poses_fils[#e.poses_fils + 1] = f
	end
	return true
end

-- Les réseaux sont déjà réunis (toutes les liaisons) : il reste à poser de quoi joindre ces deux bornes.
local function tracer(e, l, bde, ba)
	local type, de, a = l.type, bde.element, ba.element
	local liaison, reseau = machines.LIAISONS[type], racine(bde)
	if liaison.ligne then return tracer_ligne(e, l, bde, ba) end
	if liaison.contact and touche(bde, a.pos) and touche(ba, de.pos) then return true end -- côte à côte
	local cote_de, cote_a = relies(e, type, bde, reseau), relies(e, type, ba, reseau)
	for k in pairs(cote_de) do if cote_a[k] then return true end end -- déjà joints
	local depuis, deja = trier(cote_de), {}
	for k in pairs(cote_de) do deja[k] = true end
	if #depuis == 0 then
		for _, v in ipairs(bde.voisins) do depuis[#depuis + 1] = plus(de.pos, v) end
	end
	local trace, raison = reseaux.chemin({ depuis = depuis, deja = deja, voisins = liaison.voisins, vers = a.pos,
		libre = function(p) return trancon_permis(e, type, reseau, p) end,
		sol = function(p) return sol_sous(e, p) end,
		but = function(p)
			if touche(ba, p) then return true end
			for _, v in ipairs(liaison.voisins) do if cote_a[cle(plus(p, v))] then return true end end
			return false
		end })
	if not trace then
		return nil, ("impossible de relier %s à %s (%s) : %s"):format(de.id, a.id, liaison.nom, raison)
	end
	for _, p in ipairs(trace) do
		e.fils[type][cle(p)] = bde
		reseau.fils[#reseau.fils + 1] = p
		e.poses_fils[#e.poses_fils + 1] = { type = type, pos = p }
	end
	return true
end

-- Énergie -----------------------------------------------------------------------------------------------------------
-- Le poste de commutation d'un réseau LV neuf : ajouté s'il manque, au-dessus d'un câble.
local function ajouter_poste(e, reseau, elements, ordre)
	local nom, mieux = e.monde.noeud("poste_commutation"), nil
	for _, p in ipairs(reseau.fils or {}) do
		local q = { x = p.x, y = p.y + 1, z = p.z }
		if not mieux and libre(e, q) then mieux = q end
	end
	if not nom or not mieux then return nil, "pas de place pour le poste de commutation, au-dessus d'un câble" end
	local el = { id = "poste", role = "poste_commutation", def = machines.CATALOGUE.poste_commutation, noeud = nom,
		pos = mieux }
	elements.poste, ordre[#ordre + 1] = el, "poste"
	occuper(e, el)
	return true
end

-- Les réseaux d'un type de courant : { { reseau, elements, postes, existant } } ; ou nil, erreur.
local function reseaux_de(elements, ordre, type)
	local par_reseau, liste = {}, {}
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if el.def and machines.sur(el.def, type) then
			local r
			for _, b in ipairs(el.bornes and el.bornes[type] or {}) do if b.reliee then r = racine(b) end end
			if not r then
				if not el.existant then
					return nil, ("%s n'est relié à aucun courant : liaison %s"):format(id, type)
				end
			else
				if not par_reseau[r] then
					par_reseau[r] = { reseau = r, elements = {}, postes = 0 }
					liste[#liste + 1] = par_reseau[r]
				end
				local x = par_reseau[r]
				x.existant = x.existant or el.existant ~= nil
				if el.def.pose == "cable" then x.postes = x.postes + 1
				else x.elements[#x.elements + 1] = { def = el.def, y = el.pos.y } end
			end
		end
	end
	return liste
end

-- Chaque réseau neuf : de quoi produire, assez pour tout le monde (engrenages compris : chacun freine un peu).
local function verifier_courant(e, elements, ordre)
	for _, type in ipairs({ "cable_lv", "axe", "cable_ta" }) do
		local energie, liaison = machines.ENERGIES[type], machines.LIAISONS[type]
		local liste, err = reseaux_de(elements, ordre, type)
		if not liste then return nil, err end
		for _, x in ipairs(liste) do
			if x.postes > 1 then return nil, "un seul poste de commutation par réseau : deux se coupent l'un l'autre" end
			if not x.existant then
				local b = machines.bilan(x.elements, type, e.monde.chaleur)
				for _, p in ipairs(liaison.perte and x.reseau.fils or {}) do
					if e.par_case[cle(p)].jonction then b.demande = b.demande + liaison.perte end
				end
				if b.jour == 0 then return nil, ("rien ne produit de courant : ajoute %s"):format(energie.source) end
				if b.demande > b.jour then
					return nil, ("pas assez de courant : %g %s produits, %g demandés (tout marche ou rien) ; ajoute un "
						.. "générateur ou retire une machine"):format(b.jour, energie.unite, b.demande)
				end
				if b.demande > b.nuit and b.reserve == 0 then
					e.remarques[#e.remarques + 1] = ("la nuit, %g %s pour %g demandés, sans batterie"):format(b.nuit,
						energie.unite, b.demande)
				end
				b.unite = energie.unite
				e.bilans[#e.bilans + 1] = b
				if type == "cable_lv" and x.postes == 0 then
					local ok, err2 = ajouter_poste(e, x.reseau, elements, ordre)
					if not ok then return nil, err2 end
				end
			end
		end
	end
	return true
end

-- Compilation -------------------------------------------------------------------------------------------------------
-- La pièce qui reçoit les ordres d'un élément (le haut d'un four industriel).
local function cible(el)
	local pieces = el.def.pieces
	local x = pieces and pieces[el.def.moteur or 1]
	if not x then return el.pos end
	local tour = el.existant and (el.param2 - (pieces[1][5] or 0)) % 4 or el.param2
	return plus(el.pos, machines.tourner({ x[2], x[3], x[4] }, tour))
end

-- D'où poser la pièce i d'un assemblage : les postes où rien n'est prévu.
local function postes_de(e, el, i)
	local t = {}
	for _, c in ipairs(machines.postes(el.def, i)) do
		local p = plus(el.pos, machines.tourner(c, el.param2))
		if libre(e, p) and libre(e, { x = p.x, y = p.y + 1, z = p.z }) then t[#t + 1] = p end
	end
	return t
end

-- Les tubes de techage ne poussent rien : entre deux machines, ou entre un coffre et une machine, il faut un pousseur.
local function verifier_tubes(elements, liaisons)
	for _, l in ipairs(liaisons) do
		if l.type == "tube_ta" then
			local de, a = elements[l.de].def or {}, elements[l.a].def or {}
			if not de.pousse and not a.pousse then
				return ("rien n'avancerait de %s à %s : mets un pousseur entre les deux (tube_ta de %s au pousseur, puis du "
					.. "pousseur à %s)"):format(l.de, l.a, l.de, l.a)
			end
		end
	end
end

local function lire_elements(e, prog, monde)
	local elements, ordre = {}, {}
	for _, x in ipairs(prog.elements) do
		local id = x.id
		if not id or id == "" or elements[id] or id == "poste" and x.machine ~= "poste_commutation" then
			return nil, "chaque élément a son propre id : " .. tostring(id)
		end
		local el = { id = id, existant = x.existant }
		if x.existant then
			el.pos, el.noeud, el.param2 = x.existant, x.noeud, x.param2
			el.role, el.def = machines.role(x.noeud)
			occuper(e, el)
		else
			el.role, el.def = x.machine, machines.CATALOGUE[x.machine]
			el.noeud = el.def and monde.noeud(x.machine)
			if not el.noeud then return nil, ("pas de « %s » sur ce serveur"):format(tostring(x.machine)) end
			local dx, dz = orienter.tourner(monde.orientation or "sud", x.x or 0, x.z or 0)
			if math.max(math.abs(dx), math.abs(dz)) > M.PORTEE then
				return nil, ("%s est trop loin du lieu (%d blocs au plus)"):format(id, M.PORTEE)
			end
			el.voulu = { dx, math.max(0, x.y or 0), dz }
			el.matieres = {} -- « group:wood » : les planches qu'il a
			for _, p in ipairs(el.def.pieces or {}) do
				if p[1]:find("^group:") then el.matieres[p[1]] = monde.matiere(p[1]) end
			end
			el.sens = ({ nord = 0, est = 1, sud = 2, ouest = 3 })[x.orientation or ""]
			el.param2 = el.sens or 0
		end
		elements[id], ordre[#ordre + 1] = el, id
	end
	return elements, ordre
end

-- Un pousseur sans arrivée ou sans départ jetterait ses objets par terre ; des portes logiques en boucle s'emballent,
-- chauffent et tombent.
local function verifier_flux(elements, ordre, liaisons)
	local suite = {}
	for _, id in ipairs(ordre) do
		local el, entre, sort = elements[id], false, false
		suite[id] = {}
		for _, l in ipairs(liaisons) do
			if l.type == "tube_ta" then entre, sort = entre or l.a == id, sort or l.de == id end
			if l.type == "fil_mesecons" and l.de == id and (elements[l.a].def or {}).porte then
				table.insert(suite[id], l.a)
			end
		end
		if not el.existant and el.def.pousse and not (entre and sort) then
			return ("%s doit prendre quelque part et rendre ailleurs : un tube_ta y arrive, un autre en part"):format(id)
		end
	end
	local vus = {} -- [id] = 1 en cours de visite, 2 fini
	local function boucle(id)
		if vus[id] then return vus[id] == 1 end
		vus[id] = 1
		for _, s in ipairs(suite[id]) do if boucle(s) then return true end end
		vus[id] = 2
		return false
	end
	for _, id in ipairs(ordre) do
		if (elements[id].def or {}).porte and boucle(id) then
			return "des portes logiques en boucle s'emballeraient : un signal ne revient jamais à son départ"
		end
	end
end

function M.compiler(prog, monde)
	local e = nouvel_etat(monde)
	if #prog.elements > M.ELEMENTS_MAX then return nil, ("%d éléments au plus"):format(M.ELEMENTS_MAX) end
	if #(prog.liaisons or {}) > M.LIAISONS_MAX then return nil, ("%d liaisons au plus"):format(M.LIAISONS_MAX) end
	local elements, ordre = lire_elements(e, prog, monde)
	if not elements then return nil, ordre end
	local liaisons, commandes = {}, {}
	for _, l in ipairs(prog.liaisons or {}) do
		if not machines.LIAISONS[l.type] then return nil, "liaison inconnue : " .. tostring(l.type) end
		if not elements[l.de] or not elements[l.a] or l.de == l.a then
			return nil, ("liaison entre deux éléments de la liste, s'il te plaît : %s -> %s"):format(tostring(l.de),
				tostring(l.a))
		end
		if machines.LIAISONS[l.type].radio then
			local de, a = elements[l.de], elements[l.a]
			if not (de.def and de.def.commande) then de, a = a, de end -- écrite à l'envers
			if not (de.def and de.def.commande and a.def and a.def.numero) then
				return nil, ("un ordre part d'un bouton ou d'un détecteur, vers une machine TA3, TA4 ou un témoin : %s -> %s")
					:format(l.de, l.a)
			end
			commandes[#commandes + 1] = { de = de, a = a }
		else
			liaisons[#liaisons + 1] = l
		end
	end
	local err_flux = verifier_tubes(elements, liaisons)
		or not prog.sans_courant and verifier_flux(elements, ordre, liaisons)
	if err_flux then return nil, err_flux end
	-- 1. les places : les assemblages, puis tout ce qui a la sienne, puis les injecteurs contre leur coffre, puis le sens
	-- des portes et des machines
	local lourdes = 0
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if not el.existant and el.def.pieces then
			local vises = {}
			for _, l in ipairs(liaisons) do
				local autre = elements[l.de == id and l.a or l.a == id and l.de or ""]
				if autre then
					vises[#vises + 1] = autre.pos or { x = monde.lieu.x + autre.voulu[1], z = monde.lieu.z + autre.voulu[3] }
				end
			end
			local pos, p2 = placer_assemblage(e, el, vises, #vises == 0 and el.sens or nil)
			if not pos then return nil, p2 end
			el.pos, el.param2 = pos, p2
			occuper(e, el)
		end
	end
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if not el.existant and not el.def.injecte and not el.def.pieces then
			local pos, p2 = placer(e, el, el.voulu[1], el.voulu[2], el.voulu[3])
			if not pos then return nil, p2 end
			el.pos, el.param2 = pos, p2 or el.param2
			occuper(e, el)
		end
	end
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if not el.existant and el.def.injecte then
			local reste, err = coller_injecteur(e, el, liaisons, elements)
			if not reste then return nil, err end
			liaisons = reste
			occuper(e, el)
		end
	end
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if not el.existant and not el.def.pieces and (el.def.porte or el.def.tourne) then
			tourner_porte(e, el, liaisons, elements)
		end
	end
	-- 2. une lampe trop près d'une cellule solaire la rallumerait
	for _, id in ipairs(ordre) do
		local c = elements[id]
		for _, id2 in ipairs(ordre) do
			local l = elements[id2]
			if c.def and l.def and c.def.lumiere_vue and l.def.lumiere
					and distance(c.pos, l.pos) < ECART_LUMIERE then
				return nil, ("%s éclairerait %s, et l'installation clignoterait : %d blocs d'écart au moins"):format(id2, id,
					ECART_LUMIERE)
			end
		end
	end
	-- 3. les bornes de tous, avant tout tracé : un fil ne frôle jamais une machine d'un autre réseau
	for _, id in ipairs(ordre) do
		for t in pairs(machines.LIAISONS) do bornes(e, elements[id], t) end
	end
	-- les fils des bornes nommées d'abord (portes logiques, contrôleur) : leur case est la seule possible
	local rang = { fil_mesecons = 1, tube = 2, fil_digiline = 3, cable_lv = 4, axe = 5, tube_ta = 6, tuyau_ta = 7,
		cable_ta = 8 }
	local paires = {}
	for i, l in ipairs(liaisons) do
		local bde = choisir_borne(e, elements[l.de], l.type, "sortie", l.borne)
		local ba = choisir_borne(e, elements[l.a], l.type, "entree", l.borne_a)
		if not bde and not ba then -- écrite à l'envers (« la lampe, de l'interrupteur »)
			l = { de = l.a, a = l.de, type = l.type }
			bde = choisir_borne(e, elements[l.de], l.type, "sortie")
			ba = choisir_borne(e, elements[l.a], l.type, "entree")
		end
		local nom = machines.LIAISONS[l.type].nom
		if not bde then return nil, ("%s ne donne rien par un %s"):format(l.de, nom) end
		if not ba then return nil, ("%s ne reçoit rien par un %s"):format(l.a, nom) end
		bde.reliee, ba.reliee = true, true
		unir(bde, ba)
		paires[i] = { l = l, de = bde, a = ba, rang = rang[l.type] * 100 + i }
	end
	table.sort(paires, function(x, y) return x.rang < y.rang end)
	-- ce qui tient déjà, dans le monde, aux machines déjà posées : du même réseau, donc libre d'accès
	for _, x in ipairs(paires) do
		local r = racine(x.de)
		r.la, r.fils = r.la or {}, r.fils or {}
		for _, b in ipairs({ x.de, x.a }) do
			if b.element.existant then
				local depart = {}
				for _, v in ipairs(b.voisins) do depart[#depart + 1] = plus(b.pos, v) end
				for k, p in pairs(reseaux.suivre(depart, machines.LIAISONS[x.l.type].voisins, function(q)
					return machines.liaison_de(monde.lire(q) or "") == x.l.type and monde.a_lui(q) end, SUIVRE_MAX)) do r.la[k] = p end
			end
		end
	end
	for _, x in ipairs(paires) do
		local ok, err = tracer(e, x.l, x.de, x.a)
		if not ok then return nil, err end
	end
	-- 4. le courant
	if not prog.sans_courant then
		local ok, err = verifier_courant(e, elements, ordre)
		if not ok then return nil, err end
	end
	-- 5. réglages et programmes
	local reglages, programmes = {}, {}
	for _, r in ipairs(prog.reglages or {}) do
		local el = elements[r.element]
		if not el or not el.def or not el.def.canal or r.champ ~= "canal" then
			return nil, ("rien à régler de ce nom : %s de %s"):format(tostring(r.champ), tostring(r.element))
		end
		el.canal = r.valeur
	end
	local a_programme = {}
	for _, p in ipairs(prog.programmes or {}) do
		local el = elements[p.element]
		if not el or not el.def or not el.def.programme then
			return nil, ("%s n'est pas un contrôleur"):format(tostring(p.element))
		end
		a_programme[p.element] = true
		programmes[#programmes + 1] = { pos = el.pos, programme = p }
	end
	-- 6. ce qu'il faut poser, compté
	local poses, besoins, marches = {}, {}, {}
	local function compter(nom) besoins[nom] = (besoins[nom] or 0) + 1 end
	for _, id in ipairs(ordre) do
		local el = elements[id]
		if not el.existant then
			if el.def.programme and not a_programme[id] then return nil, ("%s n'a pas de programme"):format(id) end
			if el.def.lourd then lourdes = lourdes + 1 end
			local allume = false
			for i, x in ipairs(pieces_de(el)) do -- les pièces d'un assemblage se posent dans l'ordre de leur liste
				poses[#poses + 1] = { id = id, role = i == (el.def.nomme or 1) and el.role or nil, nom = x.noeud, pos = x.pos,
					param2 = x.param2, cases = x.cases, rang = i, postes = postes_de(e, el, i),
					allumer = x.apres and not allume and el.pos or nil }
				allume = allume or x.apres
				compter(x.noeud)
			end
			if el.def.allume then besoins["fire:flint_and_steel"] = 1 end -- l'outil, qui ressert
			if el.def.marche and el.def.marche ~= "vapeur" then
				local n = pieces_de(el)[el.def.nomme or 1]
				marches[#marches + 1] = { pos = n.pos, def = el.def }
			end
			if el.def.canal then
				reglages[#reglages + 1] = { pos = el.pos, champ = "canal", valeur = el.canal or el.def.canal }
			end
		elseif el.canal then
			reglages[#reglages + 1] = { pos = el.pos, champ = "canal", valeur = el.canal }
		end
	end
	if lourdes > (monde.place_machines or math.huge) then
		return nil, ("trop de machines dans cette zone : %d de plus, il reste %d place(s)"):format(lourdes,
			math.max(0, monde.place_machines))
	end
	for _, f in ipairs(e.poses_fils) do
		f.nom = machines.LIAISONS[f.type][f.jonction and "jonction" or "objet"]
		compter(f.nom)
	end
	-- le poste de commutation passe après ses câbles : seul, il se déclarerait sans réseau
	table.sort(poses, function(a, b)
		local pa, pb = a.role == "poste_commutation" and 1 or 0, b.role == "poste_commutation" and 1 or 0
		if pa ~= pb then return pa < pb end
		if a.id ~= b.id then return a.id < b.id end
		return a.rang < b.rang
	end)
	-- le courant d'abord, puis ce qui en prend, puis les lampes (elles ne s'allument que s'il est là)
	local ORDRE = { foyer = 1, menu = 2, clic = 3, lampe = 4 }
	local function tour(m) return (m.def.reserve or (m.def.ku or {}).cable_ta or 0) > 0 and 1 or ORDRE[m.def.marche] end
	table.sort(marches, function(a, b)
		if tour(a) ~= tour(b) then return tour(a) < tour(b) end
		return cle(a.pos) < cle(b.pos)
	end)
	local ordres = {}
	for _, c in ipairs(commandes) do
		local k = cle(c.de.pos)
		if not ordres[k] then
			ordres[k] = { pos = c.de.pos, cibles = {} }
			ordres[#ordres + 1] = ordres[k]
		end
		table.insert(ordres[k].cibles, cible(c.a))
	end
	return { poses = poses, fils = e.poses_fils, reglages = reglages, programmes = programmes, besoins = besoins,
		marches = marches, commandes = ordres, lourdes = lourdes, remarques = e.remarques, bilans = e.bilans }
end

return M
