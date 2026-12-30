-- Abattre des arbres (docs/OUTILS.md §4, docs/SPEC.md §7.9 ; demande de l'administratrice, 2026-12-23 : « ils
-- peuvent abattre les arbres s'ils le veulent »). Commun à tous les bots. Seulement des arbres sauvages
-- (plans/bois.lua), jamais chez un humain ni chez un autre bot ; hors de ses zones, une zone « bois » s'ouvre autour
-- des arbres choisis (une par bot, la précédente se ferme), où garde.lua ne laisse prendre que troncs et feuilles, et
-- planter que des pousses. Comme un joueur : le meilleur outil du sac, en vrai temps, et pour atteindre la cime
-- il grimpe sur des blocs qu'il pose sous lui (terre, pavé, ou les troncs qu'il vient de couper), puis redescend en les
-- reprenant (idée de l'administratrice). Ou bien, d'un seul geste, la tronçonneuse (corps/tronconneuse.lua), s'il sait
-- s'en servir. Les feuilles qui restent tombent d'elles-mêmes ; il en secoue quelques-unes pour trouver une pousse, et
-- replante.
local bois = dofile(amebots.modpath .. "/plans/bois.lua")
local communs = dofile(amebots.modpath .. "/outils/communs.lua")

local M = {}
local S = core.get_translator("amebots")

local RAYON, FEUILLES_MAX = 20, 8
local LOIN = 120        -- pas d'arbre à RAYON blocs : il en cherche jusque-là, puis il y va à pied
local VIERGES_MAX = 8   -- carrés jamais vus, créés pour cette recherche (en tâche de fond)
local CHEMINS_MAX = 4   -- arbres essayés, s'il n'y a pas de chemin
local TIGES = {}
for n in pairs(bois.TIGES) do TIGES[#TIGES + 1] = n end
table.sort(TIGES)
local PORTEE = 4.3 -- un peu sous les 4,5 des actions : il n'arrive pas toujours pile
local GRIMPE = 24  -- plus haut, il ne monte pas

local aides = amebots.aides
local texte, refus, nom_de = aides.texte, aides.refus, aides.nom_de
local function groupe(nom, g) return core.get_item_group(nom, g) > 0 end

local function lire(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	if n then return n.name, n.param2 end
end
local EST = { feuille = function(n) return groupe(n, "leaves") end, terre = function(n) return groupe(n, "soil") end }

-- Compte du jour (réel) : { jour, bots = { [bot] = n } }.
local function compte()
	local c, jour = amebots.aides.lire("arbres") or {}, os.date("%Y-%m-%d")
	if c.jour ~= jour then c = { jour = jour } end
	c.bots = c.bots or {}
	return c
end

local function oeil(place) return { x = place.x, y = place.y + 1, z = place.z } end

-- Où se tenir pour couper le pied : à un ou deux pas, ou nil.
local function place_au_pied(arbre, ici)
	local base = arbre.base
	for r = 1, 2 do
		for _, q in ipairs(amebots.approche.autour(base, ici, r)) do
			for _, dy in ipairs({ 0, -1, 1 }) do
				local p = { x = q.x, y = base.y + dy, z = q.z }
				if amebots.deplacement.libre(p) and not amebots.deplacement.libre({ x = p.x, y = p.y - 1, z = p.z })
						and vector.distance(oeil(p), { x = base.x, y = base.y + 1, z = base.z }) <= 3 then
					return p
				end
			end
		end
	end
end

local function est_la(p, place)
	return math.abs(p.x - place.x) <= 0.8 and math.abs(p.z - place.z) <= 0.8 and math.abs(p.y + 0.5 - place.y) <= 1.2
end

-- Le geste : couper ce bloc avec le meilleur outil du sac, en vrai temps. Mêmes réponses qu'une étape.
local function trancher(bot, t, pos)
	local nom = core.get_node(pos).name
	local outil, besoin = amebots.actions.meilleur_outil(bot, nom)
	if not outil then return "arret", S("il te faut au moins @1 pour @2", nom_de(besoin or "?"), nom_de(nom)) end
	local maintenant = core.get_us_time() / 1e6
	local cle = bois.cle(pos.x, pos.y, pos.z)
	if not t.coupe or t.coupe.cle ~= cle then
		if not amebots.taches.quota(bot, 1) then return "arret", S("assez creusé pour cette heure") end
		t.coupe = { cle = cle, fin = maintenant + outil.temps }
	end
	if maintenant < t.coupe.fin then return "patienter" end
	t.coupe = nil
	local ok, raison = amebots.actions.creuser(bot, pos, outil.index)
	if not ok then return "echec", raison end
	return "suivante", nom
end

local function compter(t, nom, n)
	if not groupe(nom, "tree") and not bois.TIGES[nom] then return end
	t.troncs = t.troncs or {}
	t.troncs[nom] = (t.troncs[nom] or 0) + (n or 1)
end

local function vegetal(pos)
	local nom = core.get_node(pos).name
	return groupe(nom, "tree") or groupe(nom, "leaves")
end

-- Étape : couper un tronc, ou secouer une feuille (seulement à portée).
local function couper(bot, t, e)
	if not vegetal(e.pos) then return "suivante" end -- déjà tombée
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if e.depuis and not est_la(p, e.depuis) then return "approcher" end
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > 4.4 then
		if e.feuille then return "suivante" end
		return "approcher"
	end
	local quoi, nom = trancher(bot, t, e.pos)
	if quoi == "suivante" then compter(t, nom) end
	return quoi, nom
end

-- Étape : couper une tige au pied ; ce qui est au-dessus vient avec (corps/actions.lua, colonne).
local function faucher(bot, t, e)
	if core.get_node(e.pos).name ~= e.tige then return "suivante" end
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	if not est_la(o:get_pos(), e.depuis) then return "approcher" end
	core.load_area(e.pos, { x = e.pos.x, y = e.pos.y + e.haut + 1, z = e.pos.z })
	local quoi, nom = trancher(bot, t, e.pos)
	if quoi ~= "suivante" then return quoi, nom end
	local debout = 0
	for y = e.pos.y, e.pos.y + e.haut - 1 do
		if core.get_node({ x = e.pos.x, y = y, z = e.pos.z }).name == e.tige then debout = debout + 1 end
	end
	compter(t, e.tige, e.haut - debout)
	return "suivante"
end

-- Perche : les blocs posés sous lui, gardés en mémoire du mod. Une coupe interrompue en l'air (/stop, redémarrage)
-- n'est jamais laissée ainsi : dès qu'il est libre, il redescend en les reprenant (M.reprendre).
local function perche(bot)
	return amebots.aides.lire("perche:" .. bot) or {}
end
local function noter_perche(bot, blocs)
	amebots.aides.ecrire("perche:" .. bot, #blocs > 0 and blocs or nil)
end

-- De quoi grimper : de la terre, du pavé ou de la pierre, sinon un tronc.
local function marche_pied(bot)
	local mieux, rang
	for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		local n = pile:get_name()
		local d = not pile:is_empty() and core.registered_nodes[n]
		local k = d and d.walkable ~= false
			and (groupe(n, "soil") and 1 or groupe(n, "stone") and 2 or groupe(n, "tree") and 3)
		if k and (not rang or k < rang or (k == rang and n < mieux)) then mieux, rang = n, k end
	end
	return mieux
end

-- Étape : debout à la place du tronc, couper ce qui est à portée, monter d'un bloc, recommencer jusqu'à la cime.
-- e : { pos (le pied), depuis (le pied), troncs }.
local function grimper(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if math.abs(p.x - e.pos.x) > 0.8 or math.abs(p.z - e.pos.z) > 0.8 then return "approcher" end
	local place = { x = e.pos.x, y = e.saut and e.saut.y or amebots.presence.entite.noeud(p).y, z = e.pos.z }
	if not e.charge then
		e.charge = true
		core.load_area(e.pos, { x = e.pos.x, y = e.troncs[1].y + 2, z = e.pos.z })
	end
	if e.saut then -- en l'air : le bloc se pose sous lui dès que ses pieds sont au-dessus
		if p.y >= place.y + 0.52 then
			local nom = marche_pied(bot)
			local ok, raison = false, S("plus rien pour grimper")
			if nom then ok, raison = amebots.actions.placer(bot, place, nom, 0) end
			e.saut = nil
			if not ok then return "arret", raison end
			local blocs = perche(bot)
			blocs[#blocs + 1] = place
			noter_perche(bot, blocs)
			return "attendre"
		end
		if core.get_us_time() / 1e6 > e.saut.fin then
			e.saut, e.rates = nil, (e.rates or 0) + 1
			if e.rates > 3 then return "suivante" end
		end
		return "patienter"
	end
	if not e.centre then -- au milieu de la place du tronc, pas au bord du trou
		e.centre = true
		o:set_pos({ x = place.x, y = p.y, z = place.z })
		return "patienter"
	end
	if math.abs(o:get_velocity().y) > 0.1 then return "patienter" end -- il retombe sur ses pieds
	local sous_lui = {} -- sa perche est à la place du tronc : ce ne sont pas des troncs à couper
	for _, b in ipairs(perche(bot)) do sous_lui[bois.cle(b.x, b.y, b.z)] = true end
	local yeux, reste, bas = { x = p.x, y = p.y + 1.5, z = p.z }, false, nil
	for _, q in ipairs(e.troncs) do
		local k = bois.cle(q.x, q.y, q.z)
		if groupe(core.get_node(q).name, "tree") and not e.laisses[k] and not sous_lui[k] then
			if vector.distance(yeux, q) <= PORTEE then
				if not bas or q.y < bas.y then bas = q end
			elseif q.y > place.y then
				reste = true
			end
		end
	end
	if bas then
		local quoi, nom = trancher(bot, t, bas)
		if quoi == "suivante" then compter(t, nom); return "attendre" end
		if quoi == "echec" then e.laisses[bois.cle(bas.x, bas.y, bas.z)] = true; return "attendre" end
		return quoi, nom
	end
	if not reste or place.y - e.pos.y >= GRIMPE then return "suivante" end
	for h = 1, 3 do -- la place de monter : des feuilles, une branche
		local q = { x = place.x, y = place.y + h, z = place.z }
		if vegetal(q) then
			local quoi, nom = trancher(bot, t, q)
			if quoi == "suivante" then compter(t, nom); return "attendre" end
			return quoi, nom
		end
	end
	if not marche_pied(bot) then return "suivante" end
	e.saut = { y = place.y, fin = core.get_us_time() / 1e6 + 1.5 }
	o:set_pos({ x = place.x, y = p.y, z = place.z })
	o:set_velocity({ x = 0, y = 6.5, z = 0 })
	return "patienter"
end

-- Étape : redescendre, en reprenant un à un les blocs sous ses pieds.
local function descendre(bot, t)
	local blocs = perche(bot)
	local b = blocs[#blocs]
	if not b then return "suivante" end
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	if math.abs(o:get_velocity().y) > 0.1 then return "patienter" end
	core.load_area(b)
	if amebots.annulation.pose_par(bot, b) then
		local p = o:get_pos()
		if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, b) > 4.4 then
			if t.sautees > 0 then noter_perche(bot, {}) end -- inaccessible : on n'insiste pas
			t.etapes[t.i].pos, t.etapes[t.i].depuis = b, nil
			return "approcher"
		end
		local quoi, raison = trancher(bot, t, b)
		if quoi ~= "suivante" then return quoi, raison end
	end
	blocs[#blocs] = nil
	noter_perche(bot, blocs)
	return "attendre"
end

-- Chaque seconde, pour un bot libre (esprit.lua) : redescendre d'une perche laissée par une coupe interrompue.
function M.reprendre(bot)
	if amebots.stockage:get_string("perche:" .. bot) == "" or amebots.taches.en_cours[bot]
			or amebots.deplacement.en_cours[bot] then return end
	amebots.taches.lancer(bot, "descendre", { { op = "descendre", pos = perche(bot)[1], faire = descendre } }, nil)
end

local function pousse(bot)
	local noms = {}
	for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		if not pile:is_empty() and groupe(pile:get_name(), "sapling") then noms[#noms + 1] = pile:get_name() end
	end
	table.sort(noms)
	return noms[1]
end

-- Étape : replanter à la place du pied, s'il a une pousse.
local function replanter(bot, t, e)
	if core.get_node(e.pos).name ~= "air" then return "suivante" end -- le pied est resté : pas abattu
	if not e.compte and not e.deja_compte then e.compte, t.abattus = true, (t.abattus or 0) + 1 end
	local nom, o = pousse(bot), amebots.presence.entite.objet(bot)
	if not nom or not o then return "suivante" end
	local p = o:get_pos()
	if e.depuis and not est_la(p, e.depuis) or vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > 4 then
		return "approcher"
	end
	if amebots.actions.placer(bot, e.pos, nom, nil, nil, true) then t.plantes = (t.plantes or 0) + 1 end
	return "suivante"
end

-- Boîte de ces arbres, avec une marge au sol (4 par défaut : de quoi se tenir autour).
local function boite(arbres, marge)
	marge = marge or 4
	local p1, p2
	for _, a in ipairs(arbres) do
		for _, p in ipairs(a.troncs) do
			p1 = p1 and { x = math.min(p1.x, p.x), y = math.min(p1.y, p.y), z = math.min(p1.z, p.z) } or p
			p2 = p2 and { x = math.max(p2.x, p.x), y = math.max(p2.y, p.y), z = math.max(p2.z, p.z) } or p
		end
	end
	return { x = p1.x - marge, y = p1.y - 3, z = p1.z - marge }, { x = p2.x + marge, y = p2.y + 4, z = p2.z + marge }
end

-- Tout l'arbre est-il dans une zone où ce bot travaille déjà ? (une ancienne zone de coupe ne compte pas : elle ferme)
local function chez_lui(bot, arbre)
	for _, p in ipairs(arbre.troncs) do
		local z = amebots.zones.zone_de_travail(bot, p)
		if not z or z.type == "bois" or z.type == "cueillette" then return false end
	end
	return true
end

local function plus_proche(c, pied)
	return function(a, b)
		local pa, pb = pied(a), pied(b)
		local da, db = vector.distance(pa, c), vector.distance(pb, c)
		if da ~= db then return da < db end
		if pa.x ~= pb.x then return pa.x < pb.x end
		return pa.z < pb.z
	end
end

-- Troncs autour de c, groupés, du plus proche au plus lointain ; les tiges de bambou, de même ; et les blocs posés par
-- un bot. haut (facultatif) : de c, combien de blocs regarder vers le bas et vers le haut (relief, au loin).
local function autour(c, bas, haut)
	local p1 = { x = c.x - RAYON, y = c.y - (bas or 10), z = c.z - RAYON }
	local p2 = { x = c.x + RAYON, y = c.y + (haut or 16), z = c.z + RAYON }
	core.load_area(p1, p2)
	local groupes = bois.groupes(core.find_nodes_in_area(p1, p2, { "group:tree" }))
	table.sort(groupes, plus_proche(c, bois.pied))
	local poses = amebots.annulation.poses_dans({ x = p1.x - 28, y = p1.y, z = p1.z - 28 },
		{ x = p2.x + 28, y = p2.y + 60, z = p2.z + 28 })
	local tiges = core.registered_nodes[TIGES[1]]
		and bois.tiges(core.find_nodes_in_area(p1, p2, TIGES), lire, EST, poses) or {}
	table.sort(tiges, plus_proche(c, function(a) return a.base end))
	return groupes, poses, tiges
end

local function aucun(rayon) return S("pas d'arbre sauvage à @1 blocs de là", rayon or RAYON) end

-- Trop haut même en grimpant : ce qu'il peut faire dépend de lui (SPEC §7.9). Un débrouillard pense à l'outil qu'il
-- porte ; un autre, à demander de l'aide.
local function conseil(bot)
	local f = amebots.fiches.par_nom[bot]
	local scie = amebots.tronconneuse
	if scie.case(bot) and (f.debrouillardise >= 4 or amebots.carnet.sait(bot, scie.ID)) then
		return (" ; tu as une %s dans ton sac (abattre, avec)"):format(nom_de(scie.ID))
	end
	return " ; un collègue pourrait t'aider (commander, type aide)"
end

-- Arbres à abattre à la hache près de c, sinon des bambous. Renvoie la liste (n au plus), ou {}, raison, trop hauts
-- (vrai : c'est cela). bas, haut (facultatifs) : comme autour().
function M.choisir(bot, c, n, bas, haut)
	local groupes, poses, tiges = autour(c, bas, haut)
	local fiche = amebots.fiches.par_nom[bot]
	local t, raison, hauts = {}, nil, 0
	local candidats = {}
	for i, g in ipairs(groupes) do candidats[i] = g end
	for _, tige in ipairs(tiges) do candidats[#candidats + 1] = tige end
	for _, g in ipairs(candidats) do
		if #t >= n or g.tige and t[1] and not t[1].tige then break end -- du bambou, s'il n'y a pas mieux
		local a = g.tige and g or bois.arbre(g, lire, EST, poses)
		if a and not a.tige and a.haut > GRIMPE then
			hauts = hauts + 1
		elseif a then
			a.place = place_au_pied(a, c)
			if not a.place then
				raison = raison or S("pas de place au pied de l'arbre")
			elseif chez_lui(bot, a) then
				t[#t + 1] = a
			else
				local essai = { a }
				for _, x in ipairs(t) do essai[#essai + 1] = x end
				local b1, b2 = boite(essai)
				local non = amebots.zones.refus_ouverture(fiche, "bois", b1, b2)
				if non then raison = raison or non else t[#t + 1] = a end
			end
		end
	end
	if #t == 0 and hauts > 0 then
		return t, S("@1 arbre(s) par ici, trop hauts pour toi", hauts), true
	end
	return t, #t == 0 and (raison or aucun()) or nil
end

-- Pas d'arbre ici : le plus proche où aller à pied, jusqu'à LOIN blocs (administratrice, 2026-12-30 : « il pouvait
-- marcher et trouver une forêt »). Un carré de carte à la fois, du plus près au plus loin, pour ne pas figer le
-- serveur ; puis, s'il n'y a rien, ceux que personne n'a encore vus. suite(arbres), ou suite(nil, raison).
local BAS, HAUT = 24, 32
function M.chercher(bot, c, n, suite)
	local lance, cote = amebots.esprit.generation(bot), 2 * RAYON
	local carres, vierges, essais = {}, {}, 0
	for dx = -math.floor(LOIN / cote), math.floor(LOIN / cote) do
		for dz = -math.floor(LOIN / cote), math.floor(LOIN / cote) do
			local q = { x = c.x + dx * cote, y = c.y, z = c.z + dz * cote }
			if (dx ~= 0 or dz ~= 0) and amebots.presence.dans_territoire(q) then carres[#carres + 1] = q end
		end
	end
	table.sort(carres, plus_proche(c, function(q) return q end))
	local suivant
	local function regarder(q)
		local arbres = M.choisir(bot, q, n, BAS, HAUT)
		if #arbres == 0 then return suivant() end
		essais = essais + 1
		local ici = amebots.aides.pieds(bot)
		if not ici then return suite(nil, S("tu n'es pas là")) end
		amebots.deplacement.eveiller(ici, arbres[1].place, "marche", function()
			if amebots.esprit.generation(bot) ~= lance then return suite(nil, S("interrompu")) end
			-- et de quoi revenir : une descente de quatre blocs ne se remonte pas (essai dans le moteur)
			local la, depl = arbres[1].place, amebots.deplacement
			if depl.chemin(bot, ici, la, "marche") and depl.chemin(bot, la, ici, "marche") then return suite(arbres) end
			if essais >= CHEMINS_MAX then
				return suite(nil, S("il y a des arbres plus loin, mais pas de chemin à pied"))
			end
			suivant()
		end)
	end
	local i, creer = 0, false
	function suivant()
		core.after(0.2, function()
			if amebots.esprit.generation(bot) ~= lance then return suite(nil, S("interrompu")) end
			if not amebots.charge.calme() then return suivant() end -- le serveur peine : on attend
			i = i + 1
			if not creer and i > #carres then i, creer = 1, true end
			local q = creer and vierges[i] or carres[i]
			if creer and (not vierges[i] or i > VIERGES_MAX) then return suite(nil, aucun(LOIN)) end
			core.load_area(q)
			if not creer and not core.get_node_or_nil(q) then vierges[#vierges + 1] = q; return suivant() end
			local fait -- la carte se lit en tâche de fond
			core.emerge_area({ x = q.x - RAYON, y = q.y - BAS, z = q.z - RAYON },
				{ x = q.x + RAYON, y = q.y + HAUT, z = q.z + RAYON }, function(_, _, reste)
					if reste == 0 and not fait then fait = true; regarder(q) end
				end)
		end)
	end
	suivant()
end

-- L'arbre à couper à la tronçonneuse près de c, et ce qu'elle prendra. reste : arbres permis aujourd'hui.
local CANDIDATS = 6
function M.choisir_coupe(bot, c, reste)
	local groupes, poses = autour(c)
	local raison, essais = nil, 0
	for _, g in ipairs(groupes) do
		if essais >= CANDIDATS then break end
		local a = bois.arbre(g, lire, EST, poses)
		local place = a and place_au_pied(a, c)
		if place then
			essais = essais + 1
			local coupe, non = amebots.tronconneuse.prevoir(bot, a, poses)
			if coupe and #coupe.arbres > reste then
				coupe, non = nil, S("elle prendrait @1 arbres d'un coup", #coupe.arbres)
			end
			if coupe then
				local tout = { place }
				for i, p in ipairs(coupe.positions) do tout[i + 1] = p end
				local b1, b2 = boite({ { troncs = tout } }, 1)
				non = amebots.zones.refus_ouverture(amebots.fiches.par_nom[bot], "bois", b1, b2)
				if not non then return { arbre = a, place = place, coupe = coupe, p1 = b1, p2 = b2 } end
			end
			raison = raison or non
		end
	end
	return nil, raison or aucun()
end

-- Bilan d'une tâche de coupe : compte du jour, bois, pousses.
local function bilan(bot, fini)
	return function(ok, pourquoi, t)
		local l, noms = {}, {}
		for n in pairs(t and t.troncs or {}) do noms[#noms + 1] = n end
		table.sort(noms)
		for i, n in ipairs(noms) do l[i] = ("%d × %s"):format(t.troncs[n], nom_de(n)) end
		local cc = compte()
		cc.bots[bot] = (cc.bots[bot] or 0) + (t and t.abattus or 0)
		amebots.aides.ecrire("arbres", cc)
		if #l == 0 then return fini(false, texte(tostring(pourquoi or (t and t.derniere) or "rien n'a été coupé"))) end
		fini(ok, ("%d %s : %s%s%s%s"):format(t.abattus or 0, t.bambou and "bambou(s) coupé(s)" or "arbre(s) abattu(s)",
			table.concat(l, ", "), t.la_bas and (" ; c'était en %s"):format(core.pos_to_string(t.la_bas)) or "",
			(t.plantes or 0) > 0 and (" ; %d pousse(s) replantée(s)"):format(t.plantes)
				or t.bambou and " ; ça fait du bois : fabriquer s'en sert" or " ; pas de pousse à replanter",
			ok and "" or (" ; arrêté : " .. texte(tostring(pourquoi)))))
	end
end

local function a_la_tronconneuse(bot, c, reste, fini)
	local scie = amebots.tronconneuse
	if not amebots.carnet.sait(bot, scie.ID) then
		if scie.charge(bot) <= 0 then return refus("elle ne démarre pas : à plat, ou alors tu t'y prends mal") end
		local compris, n = amebots.carnet.essayer(bot, scie.ID)
		if not compris then
			return refus(("essai n° %d : elle tousse et cale, tu ne comprends pas comment elle marche ; réessaie plus tard, "
				.. "ou demande à un collègue de te montrer (commander, type aide, objet %s)"):format(n, nom_de(scie.ID)))
		end
	end
	local x, non = M.choisir_coupe(bot, c, reste)
	if not x then return refus(non) end
	amebots.zones.ouvrir_bois(amebots.fiches.par_nom[bot], x.p1, x.p2)
	local etapes = { { op = "tronconneuse", pos = x.arbre.base, depuis = x.place, faire = scie.etape, coupe = x.coupe } }
	for _, pied in ipairs(x.coupe.arbres) do
		etapes[#etapes + 1] = { op = "abattre", pos = pied, faire = replanter, deja_compte = true }
	end
	amebots.taches.lancer(bot, "abattre", etapes, bilan(bot, fini))
	return { ok = true, resume = ("à la tronçonneuse : %d arbre(s)"):format(#x.coupe.arbres), duree = "tache" }
end

-- La coupe elle-même, à la hache. la_bas : il a fallu aller loin, il retiendra où.
local function a_la_hache(bot, arbres, fini, la_bas)
	local dehors = {}
	for _, a in ipairs(arbres) do if not chez_lui(bot, a) then dehors[#dehors + 1] = a end end
	if #dehors > 0 then
		local b1, b2 = boite(dehors)
		amebots.zones.ouvrir_bois(amebots.fiches.par_nom[bot], b1, b2)
	end
	local etapes = {}
	for _, a in ipairs(arbres) do
		if a.tige then
			etapes[#etapes + 1] = { op = "abattre", pos = a.base, depuis = a.place, tige = a.tige, haut = a.haut,
				faire = faucher }
		else
			for _, p in ipairs(a.troncs) do -- le pied d'abord, d'à côté ; puis il prend sa place, et monte
				if p.y <= a.base.y + 1 then
					etapes[#etapes + 1] = { op = "abattre", pos = p, depuis = a.place, faire = couper }
				end
			end
			etapes[#etapes + 1] = { op = "grimper", pos = a.base, depuis = a.base, troncs = a.troncs, laisses = {},
				faire = grimper }
			etapes[#etapes + 1] = { op = "descendre", pos = a.base, faire = descendre }
			for i = 1, pousse(bot) and 0 or math.min(FEUILLES_MAX, #a.feuilles) do
				etapes[#etapes + 1] = { op = "abattre", pos = a.feuilles[i], feuille = true, faire = couper }
			end
		end
		etapes[#etapes + 1] = { op = "abattre", pos = a.base, depuis = a.place, faire = replanter }
	end
	-- pied et cime restent chargés : une cime dans un bloc de carte endormi se lisait comme du vide (constaté au J8)
	local tenir = {}
	for _, a in ipairs(arbres) do
		tenir[#tenir + 1] = { x = a.base.x, y = a.base.y + a.haut + 2, z = a.base.z }
		tenir[#tenir + 1] = a.base
	end
	local t = amebots.taches.lancer(bot, "abattre", etapes, bilan(bot, fini))
	t.tenir, t.bambou, t.la_bas = tenir, arbres[1].tige ~= nil, la_bas
end

M.liste = { "abattre" }

M.defs = {
	abattre = {
		args = { lieu = { type = "lieu" }, arbres = { type = "number", min = 1, max = 4 },
			avec = { type = "string", max = 80 } },
		ligne = "abattre(lieu, arbres 1–4, avec) — couper arbres ou bambous, même loin",
		executer = function(bot, args, fini)
			local c, inconnu = communs.lieu(bot, args.lieu or "ici")
			if not c then return refus(inconnu) end
			c = vector.round(c)
			if not amebots.presence.dans_territoire(c) then return refus("hors du territoire des AmeBots") end
			local reste = amebots.cfg.arbres_jour - (compte().bots[bot] or 0)
			if reste <= 0 then return refus("assez d'arbres pour aujourd'hui : laisse la forêt repousser") end
			-- avec quoi : ce qu'il nomme ; sinon la tronçonneuse s'il sait s'en servir et qu'elle est chargée, ou sa hache
			local scie, avec = amebots.tronconneuse, nil
			if (args.avec or "") ~= "" then
				local err
				avec, err = communs.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.avec)
				if not avec then return refus(err) end
			end
			if avec == scie.ID or (not avec and amebots.carnet.sait(bot, scie.ID) and scie.charge(bot) > 0) then
				return a_la_tronconneuse(bot, c, reste, fini)
			end
			local n = math.min(reste, math.floor(args.arbres or 1))
			local arbres, non, hauts = M.choisir(bot, c, n)
			if #arbres > 0 then
				a_la_hache(bot, arbres, fini)
				return { ok = true, resume = ("%d %s à couper"):format(#arbres, arbres[1].tige and "bambou(s)" or "arbre(s)"),
					duree = "tache" }
			end
			if hauts then return refus(texte(non) .. conseil(bot)) end
			M.chercher(bot, c, n, function(trouves, raison)
				if not trouves then return fini(false, texte(raison)) end
				a_la_hache(bot, trouves, fini, trouves[1].base)
			end)
			return { ok = true, resume = texte(non) .. " : tu en cherches plus loin, à pied", duree = "tache" }
		end,
	},
}

function M.disponible() return amebots.cfg.arbres_jour > 0 end

return M
