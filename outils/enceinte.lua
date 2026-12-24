-- Enceinte d'une installation (docs/OUTILS.md §5.7, docs/SPEC.md §7.1) : quand Inge a monté une usine, Archi bâtit ses
-- murs autour, sans rien déplacer. Le Lua mesure ce qui est posé (journal d'annulation : ce que des bots ont mis là),
-- choisit une halle qui le contient, et passe le plan au chantier ordinaire (outils/construction.lua) : mêmes
-- garde-fous. Un câble qui sort traverse le mur : sa case est laissée telle quelle.
local mp = amebots.modpath
local usines = dofile(mp .. "/plans/usines.lua")
local conception = dofile(mp .. "/plans/conception.lua")
local commun = dofile(mp .. "/plans/commun.lua")
local communs = dofile(mp .. "/outils/communs.lua")
local M = { usines = usines }
local RAYON = 14
local FACADES = { "sud", "nord", "est", "ouest" }

local outil, construction
function M.init(o, c) outil, construction = o, c return M end

local function refus(r) return { ok = false, resume = core.get_translated_string("fr", r or ""), duree = "instant" } end

-- Ce que des bots ont posé autour d'un lieu : { cases, x0.., y0 (le sol des machines), haut, dehors }, ou nil, raison.
function M.relever(lieu)
	local a, b = vector.subtract(lieu, { x = RAYON, y = 6, z = RAYON }), vector.add(lieu, { x = RAYON, y = 12, z = RAYON })
	local dehors = {}
	for _, m in ipairs(amebots.machines.dans(a, b)) do
		local d = amebots.machines.catalogue.CATALOGUE[m.role] or {}
		-- un panneau solaire, un détecteur de jour, une cheminée à flamme veulent le ciel
		if d.ciel or d.lumiere_vue or d.vides then dehors[#dehors + 1] = m.pos end
	end
	local r = { cases = {}, x0 = math.huge, x1 = -math.huge, z0 = math.huge, z1 = -math.huge, y0 = math.huge, haut = 0,
		n = 0,
		dehors = dehors }
	local y1 = -math.huge
	for k in pairs(amebots.annulation.poses_dans(a, b)) do
		local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
		x, y, z = tonumber(x), tonumber(y), tonumber(z)
		local nom = core.get_node({ x = x, y = y, z = z }).name
		local def = core.registered_nodes[nom] or {}
		if nom ~= "air" and nom ~= "default:dirt" then
			r.cases[k] = true
			local loin = false
			for _, p in ipairs(dehors) do loin = loin or math.max(math.abs(p.x - x), math.abs(p.z - z)) <= 2 end
			-- un tronçon de câble ne fait pas s'agrandir la halle : il en sort
			if not loin and def.walkable ~= false and not amebots.machines.catalogue.liaison_de(nom) then
				r.n = r.n + 1
				r.x0, r.x1, r.z0, r.z1 = math.min(r.x0, x), math.max(r.x1, x), math.min(r.z0, z), math.max(r.z1, z)
				r.y0, y1 = math.min(r.y0, y), math.max(y1, y)
			end
		end
	end
	if r.n == 0 then return nil, "rien n'est monté là : il faut une installation à entourer" end
	r.haut = y1 - r.y0 + 1
	return r
end

-- Blocs libres dans la zone au-delà de chaque mur, et au-dessus.
local function place(zone, x0, x1, z0, z1, y0)
	return { sud = z0 - zone.p1.z, nord = zone.p2.z - z1, est = zone.p2.x - x1, ouest = x0 - zone.p1.x }, zone.p2.y - y0
end

-- La commande de travaux d'un collègue à cet endroit, s'il y en a une : finie avec les murs.
local function commande(bot, lieu)
	for _, c in ipairs(amebots.collab.tableau().liste) do
		if c.pour == bot and c.type == "travaux" and amebots.collab.ouverte(c) and c.pos
				and vector.distance(c.pos, lieu) <= 24 then
			return c
		end
	end
end

local function batir(bot, zone, prog, lieu, r, mes, fini)
	-- l'allée et les lanternes s'arrêtent au bord de la zone ; un ouvrage du dehors qui en sortirait s'en va (en ville,
	-- une parcelle n'a pas six blocs devant le portail : constaté dans le moteur le 2026-12-24)
	local function compiler()
		local plan, err = conception.compiler(prog)
		if not plan then return nil, err end
		local ox, oz = lieu.x - plan.ancre.x, lieu.z - plan.ancre.z
		plan = commun.rogner(plan, zone.p1.x - ox, zone.p1.z - oz, zone.p2.x - ox, zone.p2.z - oz)
		return plan, not plan and "elle sortirait de la zone" or nil
	end
	local plan, err = compiler()
	while not plan and usines.alleger(prog) do plan, err = compiler() end
	if not plan then return refus("programme impossible à bâtir : " .. err) end
	plan.autour = { cases = r.cases, y0 = r.y0, x0 = math.floor(lieu.x - (mes.largeur - 1) / 2 + 0.5),
		z0 = math.floor(lieu.z - (mes.profondeur - 1) / 2 + 0.5) }
	plan.autour.x1, plan.autour.z1 = plan.autour.x0 + mes.largeur - 1, plan.autour.z0 + mes.profondeur - 1
	local c = commande(bot, lieu)
	return construction.lancer_chantier(bot, { lieu = lieu, orientation = "sud" }, function(ok, raison)
		if ok and c and amebots.collab.ouverte(c) then amebots.collab.livree(c.id, 0, false) end
		fini(ok, raison)
	end, plan, { plan = "conception", style = prog.nom, ambiance = prog.ambiance, programme = prog, largeur = plan.largeur,
		profondeur = plan.profondeur, etages = 1 }, outil.palette_de(bot, prog.ambiance, prog.materiaux))
end

local MODELES = { "invention" }
for _, m in ipairs(usines.MODELES) do MODELES[#MODELES + 1] = m end

M.liste = { "batir_enceinte" }
M.defs = {
	batir_enceinte = {
		args = { lieu = { type = "lieu", requis = true }, modele = { type = "enum", valeurs = MODELES, requis = true },
			ambiance = { type = "string", max = 24 }, portail = { type = "enum", valeurs = FACADES },
			brief = { type = "string", max = 200 } },
		ligne = "batir_enceinte(lieu, modele, ambiance, portail, brief) — une usine autour des machines d'Inge",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return refus(raison) end
			lieu = vector.round(lieu)
			local zone = amebots.zones.zone_de_travail(bot, lieu)
			if not zone then return refus("ce n'est dans aucune de tes zones : accepte d'abord sa commande") end
			core.load_area(vector.subtract(lieu, 20), vector.add(lieu, 20))
			local r, err = M.relever(lieu)
			if not r then return refus(err) end
			local mes, trop = usines.mesures(r.x1 - r.x0 + 1, r.z1 - r.z0 + 1, r.haut, zone.p2.y - r.y0)
			if not mes then return refus(trop) end
			local centre = { x = math.floor((r.x0 + r.x1) / 2), y = r.y0, z = math.floor((r.z0 + r.z1) / 2) }
			local dl, dp = (mes.largeur - 1) / 2, (mes.profondeur - 1) / 2
			for _, p in ipairs(r.dehors) do
				if math.abs(p.x - centre.x) <= dl + 1 and math.abs(p.z - centre.z) <= dp + 1 then
					return refus("une machine a besoin du ciel (panneau solaire, détecteur de jour, flamme) au milieu des autres : "
						.. "qu'elle soit déplacée d'abord")
				end
			end
			local libre, plafond = place(zone, centre.x - dl, centre.x + dl, centre.z - dp, centre.z + dp, r.y0)
			for _, f in ipairs(FACADES) do
				if libre[f] < 1 then return refus("les murs sortiraient de la zone : qu'on l'agrandisse, ou ailleurs") end
			end
			-- en ville, le portail donne sur la rue
			local parcelle = zone.parcelle and amebots.ville.parcelle(zone.parcelle)
			local portail = args.portail or parcelle and parcelle.facade or "sud"
			local ambiance = args.ambiance and outil.ambiance(bot, args.ambiance) or nil
			local o = { graine = centre.x * 31 + centre.z, ambiance = ambiance, portail = portail, place = libre,
				plafond = plafond, nom = "Usine" }
			if args.modele ~= "invention" then
				return batir(bot, zone, usines.programme(args.modele, mes, o), centre, r, mes, fini)
			end
			return outil.inventer(bot,
				{ brief = ("Une usine autour des machines d'un collègue ; un grand volume d'un seul étage "
				.. "(%d × %d), le reste à ton idée. %s"):format(mes.largeur, mes.profondeur, args.brief or ""), lieu = centre,
				largeur = 32, profondeur = 32 }, function(prog, pourquoi)
					if prog then prog = usines.ajuster(prog, mes, portail) end
					-- un dessin raté n'arrête pas le chantier d'un collègue : le modèle qui va le mieux avec le lieu
					local res = prog and batir(bot, zone, prog, centre, r, mes, fini)
					if not res or not res.ok then
						local autre = usines.MODELES[(o.graine % #usines.MODELES) + 1]
						core.log("action", ("[amebots] %s : enceinte inventée impossible (%s), modèle %s"):format(bot,
							tostring(pourquoi or res and res.resume), autre))
						res = batir(bot, zone, usines.programme(autre, mes, o), centre, r, mes, fini)
					end
					if not res.ok then fini(false, res.resume) end
				end)
		end,
	},
}

-- Inge vient de monter une installation : il commande ses murs à Archi, d'office (réglage amebots_enceintes). Elle
-- accepte
-- ou refuse, et choisit l'allure.
function M.commander(bot, installation, lieu)
	if not amebots.cfg.enceintes then return nil end
	local archi
	for _, f in ipairs(amebots.fiches.liste) do
		for _, o in ipairs(f.outils) do if o == "batir_enceinte" then archi = f end end
	end
	if not archi or archi.nom == bot or not amebots.etat.actif(amebots.e, archi.nom)
			or not amebots.presence.entite.objet(archi.nom) then return nil end
	return amebots.collab.commander({ de = bot, pour = archi.nom, type = "travaux", pos = vector.round(lieu),
		lieu = "installation:" .. installation.id, travaux = ("bâtir les murs de mon usine « %s » autour des machines "
			.. "(batir_enceinte, lieu installation:%d)"):format(installation.nom, installation.id), raison = "" })
end

return M
