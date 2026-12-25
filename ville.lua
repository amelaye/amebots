-- La ville des AmeBots (docs/SPEC.md §7.5 ; jalon J10b) : son plan en mod storage, qui tient quelle parcelle, ce qui
-- est fini. C'est la mémoire à long terme que les modèles n'ont pas : un bot lit sa parcelle, il ne se souvient pas
-- de la ville. Une ville n'ouvre de droit à personne : prendre une parcelle ouvre une zone ordinaire du type de son
-- métier (zones.lua), où tous ses outils marchent comme ailleurs, sous garde.lua ; la finir la referme, sauf ce qui
-- vit (ferme, atelier, mine, gare, télésiège). Le plan est calculé par plans/ville.lua ; les outils sont dans
-- outils/ville.lua.
local mp = amebots.modpath
local plans = dofile(mp .. "/plans/ville.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local M = { plans = plans }
local S = core.get_translator("amebots")

local CLE = "villes"
local SANS_NOUVELLE = 3 * 86400   -- une parcelle où il ne se passe rien pendant trois jours retourne à la ville
local ANCIENNES_MAX = 4
local FOND = -31000
-- Zones qui restent ouvertes une fois la parcelle finie : on y travaille encore, on y soigne, on y entretient.
local VIVANTE = { ferme = true, atelier = true, mine = true, couloir = true, telesiege = true }

local d
local function donnees()
	if not d then
		local lu = amebots.stockage:get_string(CLE)
		d = lu ~= "" and core.parse_json(lu) or {}
		d.suivant, d.liste = d.suivant or 1, d.liste or {}
		for _, v in ipairs(d.liste) do -- le moteur écrit une liste vide en null
			v.materiaux = v.materiaux or {}
			for _, r in ipairs(v.rues) do r.croix, r.bouts = r.croix or {}, r.bouts or {} end
		end
	end
	return d
end
local function sauver() amebots.stockage:set_string(CLE, core.write_json(donnees())) end
M.sauver = sauver

local function surnom(bot) return (amebots.fiches.par_nom[bot] or { surnom = bot }).surnom end
local function zone_ouverte(id) return id and amebots.zones.zones()[tostring(id)] or nil end
local function type_de(p) return plans.FONCTIONS[p.fonction].zone end
M.type_de = type_de

function M.toutes() return donnees().liste end

-- La ville en cours (active ou suspendue), ou nil. L'administratrice a fermé sa zone : c'est qu'elle n'en veut plus.
function M.courante()
	for _, v in ipairs(donnees().liste) do
		if v.etat == "active" or v.etat == "suspendue" then
			if zone_ouverte(v.zone) then return v end
			v.etat = "abandonnee"
			sauver()
			core.log("action", ("[amebots] ville %d « %s » : sa zone a été fermée, elle est abandonnée"):format(v.id, v.nom))
		end
	end
end

-- La ville où l'on va : celle en cours, sinon la dernière finie. On n'y bâtit plus, on y habite : « ville » et
-- « parcelle:12 » y restent des lieux.
function M.habitee()
	local v = M.courante()
	if v then return v end
	local l = donnees().liste
	for i = #l, 1, -1 do if l[i].etat == "finie" and zone_ouverte(l[i].zone) then return l[i] end end
end

function M.parcelle(id, v)
	v = v or M.courante()
	return v and v.parcelles[math.floor(tonumber(id) or 0)] or nil, v
end

-- « parcelle:12 » (ou « parcelle 12 ») -> la parcelle, la ville ; ou nil.
function M.parcelle_de(lieu)
	if type(lieu) ~= "string" then return nil end
	local id = amebots.normaliser(lieu):match("^parcelle%D*(%d+)$")
	if id then return M.parcelle(id, M.habitee()) end
end

-- Une rue ou la place : elle se pave, et rien d'autre.
function M.voirie(p) return plans.FONCTIONS[p.fonction].voirie == true end

function M.dire(p)
	if p.fonction == "rue" then return p.nom or "une rue" end
	return plans.FONCTIONS[p.fonction].nom
end

function M.mesures(p) -- façade × profondeur
	local lx, lz = p.x1 - p.x0 + 1, p.z1 - p.z0 + 1
	if p.facade == "est" or p.facade == "ouest" then return lz, lx end
	return lx, lz
end

-- Milieu d'une parcelle, sur son sol : là où l'on va, et où l'on bâtit.
function M.centre(p)
	local x, z = math.floor((p.x0 + p.x1) / 2), math.floor((p.z0 + p.z1) / 2)
	-- relue si la carte dort : sinon on prenait le niveau prévu, parfois sous terre (constaté au J10b, Pioche)
	core.load_area({ x = x, y = p.niveau - 14, z = z }, { x = x, y = p.niveau + 14, z = z })
	local y = terrain.surface(function(i, j, k)
		local n = core.get_node_or_nil({ x = i, y = j, z = k })
		return n and n.name
	end, function(n) return core.registered_nodes[n] end, x, z, p.niveau + 14, p.niveau - 14)
	return { x = x, y = (y or p.niveau) + 1, z = z }
end

-- Où commence la voie d'une gare de la ville : au fond de sa parcelle, à `marge` blocs du bord ; ses rails droits y
-- tiennent alors tout entiers (plans/ville.lua, mesures de la gare). nil si ce lieu n'est pas une gare.
function M.fond_de_gare(lieu, marge)
	local p = M.parcelle_de(lieu)
	if not p or type_de(p) ~= "couloir" or not p.sortie then return nil end
	local c = M.centre(p)
	if p.sortie == "est" then c.x = p.x0 + marge elseif p.sortie == "ouest" then c.x = p.x1 - marge
	elseif p.sortie == "nord" then c.z = p.z0 + marge else c.z = p.z1 - marge end
	return c
end

-- Où l'on arrive quand une parcelle est finie : devant sa façade, un pas dans la rue ; sur la place, au bord. Son
-- milieu est alors un toit, ou le haut de la fontaine (constaté au J10b : on ne pouvait plus « aller à la ville »).
function M.devant(p)
	local x, z = math.floor((p.x0 + p.x1) / 2), math.floor((p.z0 + p.z1) / 2)
	if p.fonction == "place" then z = p.z0 + 1
	elseif p.facade == "sud" then z = p.z0 - 1 elseif p.facade == "nord" then z = p.z1 + 1
	elseif p.facade == "ouest" then x = p.x0 - 1 elseif p.facade == "est" then x = p.x1 + 1
	else return M.centre(p) end
	-- la rue monte peut-être devant : la première case où l'on tient debout, trottoir et dalles compris
	core.load_area({ x = x, y = p.niveau - 2, z = z }, { x = x, y = p.niveau + 6, z = z })
	local function plein(y)
		return (core.registered_nodes[core.get_node({ x = x, y = y, z = z }).name] or {}).walkable
	end
	for y = p.niveau - 1, p.niveau + 4 do
		if plein(y - 1) and not plein(y) and not plein(y + 1) then return { x = x, y = y, z = z } end
	end
	return { x = x, y = p.niveau + 1, z = z }
end

-- Lieu nommé par un bot : « parcelle:12 », ou « ville » (sa place). nil sinon.
function M.lieu(texte)
	local v = M.habitee()
	if not v then return nil end
	local p = M.parcelle_de(texte)
	if texte == "ville" then
		for _, q in ipairs(v.parcelles) do if q.fonction == "place" then p = q end end
	end
	if not p then return nil end
	local batie = p.etat == "finie" and not VIVANTE[type_de(p)] or p.fonction == "place" and p.dalle
	return batie and M.devant(p) or M.centre(p)
end

-- Métiers -------------------------------------------------------------------------------------------------------------
function M.peut(fiche, p) return amebots.zones.types_du_bot(fiche)[type_de(p)] == true end

function M.tenues(v, bot)
	local t = {}
	for _, p in ipairs(v.parcelles) do if p.etat == "prise" and p.bot == bot then t[#t + 1] = p end end
	return t
end

-- Ce qu'il peut prendre : les parcelles libres de son métier, dans le premier quartier où il en reste. Un quartier se
-- remplit avant qu'on en ouvre un autre ; mais personne n'attend un collègue absent.
function M.libres(v, fiche)
	local t, q = {}, nil
	for _, p in ipairs(v.parcelles) do
		if p.etat == "libre" and (not p.entame or p.entame == fiche.nom) and M.peut(fiche, p) then
			q = q or p.quartier
			if p.quartier == q then t[#t + 1] = p end
		end
	end
	return t
end

function M.compter(v)
	local n, faites = 0, 0
	for _, p in ipairs(v.parcelles) do
		if p.etat ~= "fermee" then n = n + 1 end -- celles que la Reine a fermées ne manquent pas à la ville
		if p.etat == "finie" then faites = faites + 1 end
	end
	return faites, n
end

-- L'outil sans lequel une parcelle ne se finirait jamais : sans advtrains, pas de gare ; sans chair_lift, pas de
-- station.
local OUTIL = { ferme = "amenager_champ", atelier = "poser_machine", station_telesiege = "tracer_telesiege",
	gare = "tracer_ligne", entree_mine = "creuser_galerie" }
local function sait_faire(fiche, fonction)
	return not OUTIL[fonction] or amebots.esprit.outils(fiche).defs[OUTIL[fonction]] ~= nil
end

-- Ce que cette ville peut contenir sur ce serveur (énumération du programme urbain).
function M.choix()
	local t = {}
	for _, fonction in ipairs(plans.CHOIX) do
		local possible = not OUTIL[fonction]
		for _, f in ipairs(amebots.fiches.liste) do possible = possible or sait_faire(f, fonction) end
		if possible then t[#t + 1] = fonction end
	end
	return t
end

-- Fonctions que la ville doit avoir pour que chaque métier présent y ait sa part (plans/ville.lua, dues).
function M.dues()
	local t = {}
	for _, fonction in ipairs(plans.CHOIX) do
		local due = false
		for _, f in ipairs(OUTIL[fonction] and amebots.fiches.liste or {}) do
			due = due or amebots.presence.entite.objet(f.nom) ~= nil and sait_faire(f, fonction)
		end
		if due then t[#t + 1] = fonction end
	end
	return t
end

-- Garde-fous (garde.lua, zones.lua) ----------------------------------------------------------------------------------
local function de_la_zone(z)
	for _, v in ipairs(donnees().liste) do if v.zone == z.id then return v end end
end

-- Ce rectangle touche-t-il une rue, la place, ou une parcelle qui n'est pas à ce bot ? Sa description, ou nil.
local function occupe(v, bot, p1, p2)
	local r = { x0 = p1.x, z0 = p1.z, x1 = p2.x, z1 = p2.z }
	for _, p in ipairs(v.parcelles) do
		-- sur la sienne, tant qu'elle n'est pas finie ; ensuite, seulement ce qui y vit (sa gare, sa station)
		local sienne = p.bot == bot and (p.etat == "prise" or p.etat == "finie" and VIVANTE[type_de(p)])
		if plans.touche(r, p) and not sienne then
			return ("parcelle %d, %s"):format(p.id, M.dire(p))
		end
	end
end
function M.gene(z, bot, p1, p2)
	local v = de_la_zone(z)
	return v and occupe(v, bot, p1, p2) or nil
end

-- Une zone ordinaire qui toucherait la ville : seulement ce qui ne fait que passer (une voie, un câble, une route) là
-- où il n'y a ni rue ni parcelle d'un autre, et une mine dont l'entrée est dehors (elle passera dessous). nil si ça
-- va.
local PASSE = { couloir = true, telesiege = true, route = true }
function M.refus_zone(z, bot, type, p1, p2)
	local v = de_la_zone(z)
	if not v then return S("c'est une ancienne ville : va ailleurs") end
	if type == "mine" then
		local x, x2 = (p1.x + p2.x) / 2, (p1.z + p2.z) / 2
		if x < z.p1.x or x > z.p2.x or x2 < z.p1.z or x2 > z.p2.z then return nil end
	elseif PASSE[type] then
		local quoi = occupe(v, bot, p1, p2)
		return quoi and S("ça passerait dans la ville (@1)", quoi) or nil
	end
	return S("c'est la ville : prends une parcelle (ville)")
end

-- Contrôle 3, « sous la ville » : le travail d'une mine y reste à 8 blocs au moins sous le sol, sauf sur la parcelle de
-- son entrée. Une mine plus ancienne que la ville ne la touche pas (ses parcelles l'ont contournée).
function M.refus_mine(pos, zone)
	for _, v in ipairs(donnees().liste) do
		if zone.id > v.zone then
			local p = zone.parcelle and zone.ville == v.id and v.parcelles[zone.parcelle]
			if not (p and pos.x >= p.x0 and pos.x <= p.x1 and pos.z >= p.z0 and pos.z <= p.z1) then
				local y = plans.dessous(v, pos.x - v.x0, pos.z - v.z0)
				if y and pos.y > y then return S("sous la ville : reste à y = @1 ou plus bas", y) end
			end
		end
	end
end

-- La ville ferme elle-même la zone d'une parcelle (rendue, finie) : elle l'oublie d'abord (voir M.zone_fermee).
local function fermer_la_zone(p)
	local id = p.zone
	p.zone = nil
	if zone_ouverte(id) then amebots.zones.fermer(id) end
end

-- Les chantiers en cours s'arrêtent, ce qui vit continue.
local function figer(v)
	v.etat = "abandonnee"
	for _, p in ipairs(v.parcelles) do
		if p.etat == "prise" and not VIVANTE[type_de(p)] then
			if amebots.taches.en_cours[p.bot] then amebots.taches.annuler(p.bot, S("la ville est abandonnée")) end
			fermer_la_zone(p)
		end
	end
	sauver()
	core.log("action", ("[amebots] ville %d « %s » : abandonnée"):format(v.id, v.nom))
end

-- Fonder --------------------------------------------------------------------------------------------------------------
function M.boite(x0, z0, cote, bas, haut)
	return { x = x0, y = bas - 16, z = z0 }, { x = x0 + cote - 1, y = math.min(haut + 48, bas + 143), z = z0 + cote - 1 }
end

-- Le plan est accepté : la zone s'ouvre au nom de sa fondatrice, les autres y circulent. Renvoie la ville, ou nil,
-- raison.
function M.fonder(bot, plan, materiaux)
	if M.courante() then return nil, S("il y a déjà une ville") end
	local fiche = amebots.fiches.par_nom[bot]
	local p1, p2 = M.boite(plan.x0, plan.z0, plan.cote, plan.bas, plan.haut)
	local non = amebots.zones.refus_ouverture(fiche, "ville", p1, p2)
	if non then return nil, non end
	local autres = {}
	for _, f in ipairs(amebots.fiches.liste) do if f.nom ~= bot then autres[#autres + 1] = f.nom end end
	local base = donnees()
	local v = plan
	v.id, base.suivant = base.suivant, base.suivant + 1
	v.zone = amebots.zones.ouvrir(fiche, "ville", p1, p2, autres, bot).id
	v.bot, v.etat, v.t, v.materiaux, v.retirees, v.remarques = bot, "active", os.time(), materiaux, nil, nil
	for _, p in ipairs(v.parcelles) do p.etat = "libre" end
	v.feux = true -- ses carrefours sont pavés avec leurs poteaux (plans/ville.lua, poteaux)
	base.liste[#base.liste + 1] = v
	-- une ancienne ville dont la zone est encore là garde son plan : c'est lui qui la protège des mines (refus_mine)
	for i = #base.liste - 1, 1, -1 do
		if #base.liste > ANCIENNES_MAX and not zone_ouverte(base.liste[i].zone) then table.remove(base.liste, i) end
	end
	sauver()
	core.log("action", ("[amebots] ville %d « %s » fondée par %s en (%d, %d), %d × %d, %d parcelles"):format(v.id, v.nom,
		bot, v.x0, v.z0, v.cote, v.cote, #v.parcelles))
	return v
end

-- Parcelles ----------------------------------------------------------------------------------------------------------
-- Une mine passe sous la ville : aussi large que permis, tant qu'elle n'approche de personne ; au pire, sa parcelle.
local function large_mine(p, fiche)
	local t = amebots.cfg.territoire
	for marge = 16, 0, -4 do
		local a = { x = math.max(t.x1, p.x0 - marge), y = FOND, z = math.max(t.z1, p.z0 - marge) }
		local b = { x = math.min(t.x2, p.x1 + marge), y = p.haut + 8, z = math.min(t.z2, p.z1 + marge) }
		if marge == 0 or not amebots.zones.refus_ouverture(fiche, "mine", a, b, false, p) then return a, b end
	end
end

local function boite_parcelle(p, fiche)
	local type = type_de(p)
	if type == "mine" then return large_mine(p, fiche) end
	local bas = math.min(p.bas or p.niveau, p.niveau) - 5
	local haut = type == "route" and math.min(bas + 47, p.haut + 10) or bas + amebots.zones.TYPES[type].hauteur - 1
	return { x = p.x0, y = bas, z = p.z0 }, { x = p.x1, y = haut, z = p.z1 }
end

local function liberer(p, etat) -- etat : "libre" si on ne dit rien
	p.entame = p.entame or next(amebots.annulation.poses_dans({ x = p.x0, y = p.niveau - 20, z = p.z0 },
		{ x = p.x1, y = p.niveau + 60, z = p.z1 })) and p.bot or nil
	fermer_la_zone(p)
	p.etat, p.bot, p.t = etat or "libre", nil, nil
end

-- Toutes ses parcelles sont-elles finies ? Alors la ville l'est, et sa fondatrice l'apprend.
local function achever(v)
	local faites, n = M.compter(v)
	if faites < n or v.etat ~= "active" and v.etat ~= "suspendue" then return end
	v.etat = "finie"
	core.log("action", ("[amebots] ville %d « %s » : finie"):format(v.id, v.nom))
	amebots.esprit.declencher(v.bot, 3, ("TA VILLE « %s » est finie, jusqu'à la dernière parcelle. Dis-le à tous !")
		:format(v.nom))
end

-- Une zone vient d'être fermée (zones.fermer), et pas par la ville elle-même : c'est l'administratrice. Celle de la
-- ville : elle n'en veut plus. Celle d'une parcelle : plus personne ne la prend, jusqu'à « /amebots ville rouvrir ».
function M.zone_fermee(z)
	for _, v in ipairs(donnees().liste) do
		if v.zone == z.id then
			if v.etat ~= "abandonnee" then figer(v) end
		elseif z.parcelle and z.ville == v.id and v.parcelles[z.parcelle].zone == z.id then
			local p = v.parcelles[z.parcelle]
			p.zone = nil
			if p.etat == "prise" then
				if amebots.taches.en_cours[p.bot] then amebots.taches.annuler(p.bot, S("ta parcelle est fermée")) end
				liberer(p, "fermee")
				achever(v)
			end
			sauver()
		end
	end
end

-- L'administratrice rend une parcelle qu'elle avait fermée. Renvoie la parcelle, ou nil.
function M.rouvrir(id)
	local p = M.parcelle(id)
	if not p or p.etat ~= "fermee" then return nil end
	p.etat = "libre"
	sauver()
	return p
end

-- Parcelles laissées sans nouvelle (ou dont la zone a disparu) : elles redeviennent libres.
function M.menage()
	local restes = {} -- une zone d'équipement ne dure que le temps du travail (le serveur a pu s'arrêter au milieu)
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "equipement" and not amebots.taches.en_cours[z.bot] then restes[#restes + 1] = z.id end
	end
	table.sort(restes)
	for _, id in ipairs(restes) do amebots.zones.fermer(id) end
	local v = M.courante()
	if not v then return end
	local change = false
	for _, p in ipairs(v.parcelles) do
		if p.etat == "prise" then
			local dort = os.time() - (p.t or 0) > SANS_NOUVELLE
			if dort and amebots.annulation.a_travaille(p.bot, M.centre(p), 24, os.time() - SANS_NOUVELLE) then
				p.t, dort, change = os.time(), false, true
			end
			if dort and amebots.taches.en_cours[p.bot] then dort = false end
			if dort or not zone_ouverte(p.zone) then
				core.log("action", ("[amebots] ville : parcelle %d rendue (%s, %s)"):format(p.id, p.bot, dort
					and "sans nouvelle" or "zone fermée"))
				liberer(p)
				change = true
			end
		end
	end
	if change then sauver() end
end

-- Renvoie la parcelle, ou nil, raison.
function M.prendre(bot, id)
	M.menage()
	local p, v = M.parcelle(id)
	if not v then return nil, S("il n'y a pas de ville") end
	if v.etat == "suspendue" then
		return nil, S("la Reine a suspendu la ville : finis ce que tu tiens, sans rien prendre")
	end
	if not p then return nil, S("pas de parcelle n° @1", tostring(id)) end
	local fiche = amebots.fiches.par_nom[bot]
	if p.etat == "prise" then
		return nil, p.bot == bot and S("tu la tiens déjà : au travail") or S("@1 la tient déjà", surnom(p.bot))
	end
	if p.etat == "finie" then return nil, S("elle est finie : on n'y touche plus") end
	if p.etat == "fermee" then return nil, S("la Reine l'a fermée : prends-en une autre") end
	if not M.peut(fiche, p) then return nil, S("ce n'est pas ton métier (@1)", M.dire(p)) end
	if p.entame and p.entame ~= bot then
		return nil, S("@1 l'a commencée : c'est à lui de la reprendre", surnom(p.entame))
	end
	local miennes = M.tenues(v, bot)
	if #miennes >= amebots.cfg.ville_parcelles_bot then
		return nil, S("tu en tiens déjà @1 : finis la parcelle @2 d'abord", #miennes, miennes[1].id)
	end
	local ouvertes = M.libres(v, fiche)
	if ouvertes[1] and ouvertes[1].quartier ~= p.quartier then
		return nil, S("d'abord le quartier « @1 » : parcelle @2", v.quartiers[ouvertes[1].quartier].nom, ouvertes[1].id)
	end
	local type = type_de(p)
	local p1, p2 = boite_parcelle(p, fiche)
	local non = amebots.zones.refus_ouverture(fiche, type, p1, p2, false, p)
	if non then return nil, non end
	local z = amebots.zones.ouvrir(fiche, type, p1, p2, {}, bot, p.id)
	z.ville = v.id
	p.etat, p.bot, p.zone, p.t = "prise", bot, z.id, os.time()
	amebots.zones.sauver()
	sauver()
	core.log("action", ("[amebots] ville : %s prend la parcelle %d (%s)"):format(bot, p.id, p.fonction))
	return p
end

function M.rendre(bot, id)
	local p = M.parcelle(id)
	if not p or p.etat ~= "prise" or p.bot ~= bot then return nil, S("tu ne tiens pas cette parcelle") end
	if amebots.taches.en_cours[bot] then return nil, S("finis d'abord ta tâche en cours") end
	liberer(p)
	sauver()
	core.log("action", ("[amebots] ville : %s rend la parcelle %d"):format(bot, p.id))
	return p
end

-- Vérifications d'un travail fini, par type de zone : fonction(bot, p, centre) -> vrai, ou nil, ce qui manque. Le
-- métier de chaque outil les donne (outils/ville.lua) ; la voirie se coche elle-même quand elle est pavée.
M.VERIFIER = {}

function M.verifier(p)
	if M.voirie(p) then
		if p.pave then return true end
		return nil, S("elle n'est pas encore pavée (paver)")
	end
	return M.VERIFIER[type_de(p)](p.bot, p)
end

function M.terminer(bot, id)
	local p, v = M.parcelle(id)
	if not p or p.etat ~= "prise" or p.bot ~= bot then return nil, S("tu ne tiens pas cette parcelle") end
	local ok, manque = M.verifier(p)
	if not ok then return nil, manque end
	p.etat, p.t, p.entame = "finie", os.time(), nil
	if not VIVANTE[type_de(p)] then fermer_la_zone(p) end
	local faites, n = M.compter(v)
	core.log("action", ("[amebots] ville : %s a fini la parcelle %d (%s), %d/%d"):format(bot, p.id, p.fonction, faites, n))
	achever(v)
	sauver()
	return p, v
end

-- Dans les prompts ----------------------------------------------------------------------------------------------------
local VERS = { sud = "au sud", nord = "au nord", est = "à l'est", ouest = "à l'ouest" }
function M.decrire(p, v)
	local w, prof = M.mesures(p)
	local t = { ("parcelle %d, %s"):format(p.id, M.dire(p)) }
	if p.fonction ~= "rue" then
		t[#t + 1] = p.facade and ("façade de %d %s, %d de profondeur"):format(w, VERS[p.facade], prof)
			or ("%d × %d"):format(w, prof)
	end
	local q = v.quartiers[p.quartier]
	return table.concat(t, ", ") .. (" (quartier %s)"):format(q.nom)
end

-- Équipements de la ville (outils/equipements.lua) : fonction(bot) -> ce qui l'attend, en clair, la ville,
-- son numéro ; ou nil.
function M.A_EQUIPER() return nil end

-- Ligne d'état : où en est la ville, ce qu'il y tient, ou ce qui l'y attend. nil s'il n'y a pas de ville.
function M.etat(bot)
	local v = M.courante()
	local poser, ou = M.A_EQUIPER(bot)
	if not v then return poser and ("Ville de %s, finie ; à équiper par toi : %s."):format(ou.nom, poser) or nil end
	local faites, n = M.compter(v)
	local dit = ("Ville de %s : %d/%d parcelles finies"):format(v.nom, faites, n)
	local miennes = M.tenues(v, bot)
	if miennes[1] then
		local t = {}
		for i, p in ipairs(miennes) do t[i] = M.decrire(p, v) end
		return dit .. " ; tu tiens : " .. table.concat(t, " ; ") .. "."
	end
	if v.etat == "suspendue" then return dit .. " ; suspendue par la Reine." end
	local l = M.libres(v, amebots.fiches.par_nom[bot])
	if not l[1] then return dit .. (poser and " ; à équiper par toi : " .. poser or "") .. "." end
	return ("%s ; pour toi : %s (ville prendre)."):format(dit, M.decrire(l[1], v))
end

-- Ce qui l'attend en ville quand il n'a rien de prévu, ou nil.
local COMMENT = {
	chantier = "concevoir_batiment puis construire_conception, lieu « parcelle:%d »", route = "paver(%d)",
	atelier = "concevoir_installation, lieu « parcelle:%d »",
	ferme = "amenager_champ ou construire_enclos, lieu « parcelle:%d »",
	mine = "aller à « parcelle:%d », puis descendre en colimaçon : tes galeries passeront sous la ville",
	couloir = "tracer_ligne au départ de « parcelle:%d »", telesiege = "tracer_telesiege au départ de « parcelle:%d »" }
function M.comment(p)
	if p.fonction == "place" then return ("paver(%d)"):format(p.id) end
	local s = COMMENT[type_de(p)]:format(p.id)
	return p.sortie and (type_de(p) == "couloir" or type_de(p) == "telesiege") and s .. (", vers le dehors, %s"):format(
		VERS[p.sortie]) or s
end

function M.invitation(bot)
	local v = M.courante()
	local poser, ou = M.A_EQUIPER(bot)
	local equiper = poser and ("La ville de %s attend ses équipements, et c'est ton affaire : %s."):format(ou.nom, poser)
	if not v then return equiper or nil end
	local p = M.tenues(v, bot)[1]
	if p and M.verifier(p) then
		return ("Ta parcelle est prête à %s : %s. Déclare-la finie : ville(terminer, %d)."):format(v.nom, M.decrire(p, v),
			p.id)
	end
	if p then
		return ("Ta parcelle t'attend à %s : %s. Travaille-la (%s) ; quand elle est finie : ville(terminer, %d)."):format(
			v.nom, M.decrire(p, v), M.comment(p), p.id)
	end
	p = v.etat == "active" and M.libres(v, amebots.fiches.par_nom[bot])[1]
	return p and ("La ville de %s a une place pour toi : %s. Prends-la : ville(prendre, %d)."):format(v.nom,
		M.decrire(p, v), p.id) or equiper or nil
end

-- Lieux qu'il peut nommer : ses parcelles, et la première qui l'attend ; dans une ville finie aussi.
function M.lieux(bot)
	local v, t = M.habitee(), {}
	if not v then return t end
	t[1] = "ville"
	for _, p in ipairs(v.parcelles) do
		if p.bot == bot and p.etat ~= "libre" then t[#t + 1] = "parcelle:" .. p.id end
	end
	local l = M.libres(v, amebots.fiches.par_nom[bot])
	if l[1] then t[#t + 1] = "parcelle:" .. l[1].id end
	while #t > 9 do table.remove(t, 2) end -- les plus anciennes finies d'abord
	return t
end

-- Administratrice (admin.lua) -----------------------------------------------------------------------------------------
function M.registre()
	local v = M.courante() or donnees().liste[#donnees().liste]
	if not v then return {} end
	local faites, n = M.compter(v)
	local t = { ("%s, %s : %d/%d parcelles finies, en (%d, %d), %d × %d"):format(v.nom, ({ active = "en cours",
		suspendue = "suspendue", finie = "finie", abandonnee = "abandonnée" })[v.etat], faites, n, v.x0, v.z0, v.cote,
		v.cote) }
	for q, quartier in ipairs(v.quartiers) do
		local l = {}
		for _, p in ipairs(v.parcelles) do
			if p.quartier == q then
				l[#l + 1] = ("%d %s %s"):format(p.id, p.fonction:gsub("_", " "), p.etat == "libre" and "libre"
					or p.etat == "fermee" and "fermée" or p.etat == "prise" and ("(%s y travaille)"):format(surnom(p.bot))
					or ("finie (%s)"):format(surnom(p.bot)))
			end
		end
		t[#t + 1] = ("%s : %s"):format(quartier.nom, table.concat(l, ", "))
	end
	return t
end

function M.suspendre(oui)
	local v = M.courante()
	if not v then return nil end
	v.etat = oui and "suspendue" or "active"
	sauver()
	return v
end

-- La ville est figée, rien n'est démoli : les chantiers en cours s'arrêtent, ce qui vit continue. Sa zone reste :
-- personne ne bâtira dessus.
function M.abandonner()
	local v = M.courante()
	if v then figer(v) end
	return v
end

return M
