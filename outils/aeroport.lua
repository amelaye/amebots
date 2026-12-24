-- Aéroport (docs/OUTILS.md §5.9 ; demande de l'administratrice du 2026-12-24) : amenager_aeroport. Archi cherche le
-- terrain le plus plat, le propose à la Reine (validations.lua : c'est bien plus de 32 blocs de côté), puis bâtit étape
-- par étape une fois d'accord (plans/aeroport.lua, TAILLES : l'international à trois terminaux, ou l'aérodrome quand
-- le terrain manque). Chaque étape est un chantier ordinaire
-- (outils/construction.lua), au même niveau. Un seul aéroport.
local mp = amebots.modpath
local plans = dofile(mp .. "/plans/aeroport.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local coupes = dofile(mp .. "/plans/coupes.lua")
local communs = dofile(mp .. "/outils/communs.lua")
local M = { plans = plans }
local CLE, RAYON, MAILLE, ECART_MAX = "aeroport", 320, 16, 14

local construction, conception, routes, terrassement
function M.init(c, o, r, t) construction, conception, routes, terrassement = c, o, r, t return M end

local function lire() local s = amebots.stockage:get_string(CLE) return s ~= "" and core.parse_json(s) or nil end
local function ecrire(a) amebots.stockage:set_string(CLE, a and core.write_json(a) or "") end
M.lire = lire
local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end

-- Un point de l'aéroport (x le long de la piste, z vers les bâtiments) dans le monde, et l'orientation de ses plans.
local function monde(a, x, z)
	if a.axe == "x" then return { x = a.x0 + x, y = a.niveau, z = a.z0 + z }, "sud" end
	return { x = a.x0 + z, y = a.niveau, z = a.z0 + plans.TAILLES[a.taille].long - 1 - x }, "ouest"
end
M.monde = monde

local function emprise(s)
	local T = plans.TAILLES[s.taille]
	local l, p = s.axe == "x" and T.long or T.large, s.axe == "x" and T.large or T.long
	return { x = s.x0 - 3, y = s.niveau - 14, z = s.z0 - 3 }, { x = s.x0 + l + 2, y = s.niveau + 45, z = s.z0 + p + 2 }
end

-- Le vrai terrain d'une place : son niveau (le milieu), ou nil, raison.
local function verifier(s)
	local a, b = emprise(s)
	local h = {}
	for x = a.x, b.x, 6 do for z = a.z, b.z, 6 do
		local function noeud(i, j, k) local n = core.get_node_or_nil({ x = i, y = j, z = k }) return n and n.name end
		local y = terrain.surface(noeud, function(n) return core.registered_nodes[n] end, x, z, s.niveau + 24, s.niveau - 20)
		if not y then return nil, "carte pas chargée là-bas" end
		if not terrain.naturel(core.registered_nodes[noeud(x, y, z)]) then return nil, "déjà bâti" end
		if terrain.liquide(core.registered_nodes[noeud(x, y + 1, z) or "air"] or {}) then return nil, "de l'eau" end
		h[#h + 1] = y
	end end
	table.sort(h)
	local milieu = h[math.floor(#h / 2) + 1]
	if h[#h] - milieu > ECART_MAX or milieu - h[1] > ECART_MAX then return nil, "trop de relief" end
	return milieu + 1
end

local function proposer(bot, args, fini)
	local la = lire()
	if la then return refus("il y a déjà un projet d'aéroport : amenager_aeroport(voir)") end
	local t = amebots.cfg.territoire
	local centre = args.lieu and communs.lieu(bot, args.lieu) or amebots.presence.centre()
	local b = { x0 = math.max(t.x1 + 6, centre.x - RAYON), x1 = math.min(t.x2 - 6, centre.x + RAYON),
		z0 = math.max(t.z1 + 6, centre.z - RAYON), z1 = math.min(t.z2 - 6, centre.z + RAYON) }
	local taille = args.taille or "international"
	local T = plans.TAILLES[taille]
	local sites = plans.sites(function(x, z) return core.get_spawn_level(x, z) end, b, MAILLE, taille)
	for _, s in ipairs(sites) do s.taille = taille end
	local fiche, i = amebots.fiches.par_nom[bot], 0
	local dernier = ("aucun terrain assez plat ici (il faut %d × %d blocs)"):format(T.long, T.large)
		.. (taille == "international" and " ; essaie ailleurs, ou la taille aerodrome" or "")
	local function essayer()
		i = i + 1
		local s = sites[i]
		if not s then return fini(false, dernier) end
		local p1, p2 = emprise(s)
		local non = amebots.zones.refus_ouverture(fiche, "aeroport", p1, p2)
		if non then dernier = texte(non) return essayer() end
		core.emerge_area(p1, p2, function(_, _, reste)
			if reste > 0 or s.vu then return end
			s.vu = true
			local niveau, pourquoi = verifier(s)
			if not niveau then dernier = pourquoi return essayer() end
			s.niveau, s.vu = niveau, nil
			s.ambiance = args.ambiance and conception.ambiance(bot, args.ambiance) or "moderne"
			s.faites = {}
			local milieu = monde(s, T.long / 2, T.large / 2)
			local details = (taille == "international" and "deux pistes de %d blocs, trois terminaux et leurs jetées, tour, "
				.. "avenue et parking, deux grands hangars, cinq hangars pour deux PA chacun, une caserne"
				or "une piste de %d blocs, un hangar pour le JU-52, trois hangars pour deux PA chacun, une tour, une aérogare")
				:format(T.long)
				.. (" ; %d × %d blocs, environ %d blocs de terre à remuer, à plusieurs"):format(T.long, T.large, s.terre)
			local id, deja = amebots.validations.demander(bot, "bâtir un aéroport en "
				.. core.pos_to_string(vector.round(milieu)), details, milieu)
			if not id then return fini(false, texte(deja)) end
			s.validation = id
			ecrire(s)
			amebots.zones.repere("aeroport", milieu)
			fini(true, ("terrain trouvé autour de %s : %s. La Reine doit dire oui (demande n° %d) ; ensuite, operation batir")
				:format(core.pos_to_string(vector.round(milieu)), details, id))
		end)
	end
	essayer()
	return { ok = true, resume = "tu cherches le terrain le plus plat", duree = "tache" }
end

local function reste_a_faire(a)
	local t = {}
	for _, e in ipairs(plans.TAILLES[a.taille].etapes) do if not a.faites[e] then t[#t + 1] = e end end
	return t
end

-- La palette : l'ambiance d'Archi pour les bâtiments, les routes de streets pour les sols.
local function palette(bot, a)
	local p, base = {}, conception.palette_de(bot, a.ambiance)
	for k, v in pairs(base) do if not k:find("@", 1, true) then p[k] = v end end
	for k, v in pairs(routes.palette()) do if not k:find("@", 1, true) then p[k] = v end end
	for role, liste in pairs(plans.PALETTE) do
		for _, n in ipairs(liste) do p[role] = p[role] or construction.reel(n) end
	end
	p.papi = p.papi or p.balise
	return coupes.palette(p, construction.reel, construction.scie)
end

-- D'abord un terrain plat : toute l'équipe à la pelle (outils/terrassement.lua), Archi comprise.
local function aplanir(bot, a, fini)
	local reste = terrassement.reste()
	local p1, p2 = emprise(a)
	if not a.terrasse then
		terrassement.ouvrir({ nom = "l'aéroport", x0 = p1.x + 1, z0 = p1.z + 1, x1 = p2.x - 1, z1 = p2.z - 1,
			cible = a.niveau - 1, zone = a.zone, bot = bot })
		a.terrasse = os.time()
		ecrire(a)
		terrassement.appeler(bot, { zone = a.zone, nom = "l'aéroport" })
	elseif not reste then -- refermé : tout est plat
		a.plat = os.time()
		ecrire(a)
		return { ok = true, resume = "le terrain est plat : amenager_aeroport(batir) pour la suite", duree = "instant" }
	end
	return terrassement.pelleter(bot, fini)
end

local function batir(bot, fini)
	local a = lire()
	if not a then return refus("pas de projet : amenager_aeroport(proposer) d'abord") end
	local etat = amebots.validations.etat(a.validation)
	if etat == "refusee" then
		ecrire(nil)
		return refus("la Reine n'en veut pas à cet endroit : propose un autre terrain")
	elseif etat ~= "validee" then
		return refus(("la Reine n'a pas encore répondu à la demande n° %d"):format(a.validation)) end
	if not a.zone or not amebots.zones.zones()[tostring(a.zone)] then
		local p1, p2 = emprise(a)
		local fiche = amebots.fiches.par_nom[bot]
		local non = amebots.zones.refus_ouverture(fiche, "aeroport", p1, p2)
		if non then return refus(non) end
		a.zone = amebots.zones.ouvrir(fiche, "aeroport", p1, p2, {}, bot).id
		ecrire(a)
	end
	if not a.plat then return aplanir(bot, a, fini) end
	local reste = reste_a_faire(a)
	local etape = reste[1]
	if not etape then return { ok = true, resume = "l'aéroport est fini", duree = "instant" } end
	local plan, ou = plans.compiler(etape, a.taille, a.ambiance)
	if not plan then return refus(ou) end
	plan.niveau = a.niveau
	plan.hauteur = math.max(plan.hauteur, 12) -- le ciel dégagé au-dessus de la piste et du tarmac
	local lieu, orientation = monde(a, ou.x, ou.z)
	return construction.lancer_chantier(bot, { lieu = lieu, orientation = orientation }, function(ok, raison, t)
		if ok then
			local x = lire()
			x.faites[etape] = os.time()
			ecrire(x)
			local r = reste_a_faire(x)
			raison = texte(raison) .. (" ; %s est finie. %s"):format(plans.NOMS[etape], #r > 0
				and ("Reste : %s (amenager_aeroport, batir)"):format(plans.NOMS[r[1]]) or "L'aéroport est ouvert !")
		end
		fini(ok, raison, t)
	end, plan, { plan = "aeroport", style = plans.NOMS[etape], largeur = plan.largeur, profondeur = plan.profondeur,
		etages = 1 }, palette(bot, a))
end

M.liste = { "amenager_aeroport" }
M.defs = {
	amenager_aeroport = {
		args = { operation = { type = "enum", valeurs = { "proposer", "batir", "voir" }, requis = true },
			taille = { type = "enum", valeurs = { "international", "aerodrome" } }, lieu = { type = "lieu" },
				ambiance = { type = "string", max = 24 } },
		ligne = "amenager_aeroport(operation proposer|batir|voir, taille, lieu, ambiance) — un aéroport, par étapes",
		executer = function(bot, args, fini)
			if args.operation == "proposer" then return proposer(bot, args, fini) end
			if args.operation == "batir" then return batir(bot, fini) end
			local a = lire()
			if not a then return { ok = true, resume = "aucun projet d'aéroport", duree = "instant" } end
			local r = {}
			if not a.plat then r[1] = ("le terrassement (%s parcelles)"):format(terrassement.reste() or "toutes les") end
			for _, e in ipairs(reste_a_faire(a)) do r[#r + 1] = plans.NOMS[e] end
			return { ok = true, resume = ("aéroport : demande n° %d %s ; reste : %s"):format(a.validation,
				({ validee = "acceptée", refusee = "refusée" })[amebots.validations.etat(a.validation)] or "en attente",
				#r > 0 and table.concat(r, ", ") or "rien, il est fini"), duree = "instant" }
		end,
	},
}
function M.disponible() return routes.disponible() end

return M
