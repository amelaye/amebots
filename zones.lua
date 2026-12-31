-- Zones de travail et repères (docs/SPEC.md §12.2, §12.3), et détection des humains proches (contrôle 6 de garde.lua).
-- Une zone est ouverte seulement si elle est entièrement dans le territoire, loin de tout humain (zone areas ou bloc
-- de protection, marge comprise), sans chevauchement avec la zone d'un autre bot, hors du spawn, dans le plafond de
-- zones du bot. Elle est alors protégée par une zone areas au nom du bot, et une sous-zone par bot invité.
local M = {}
local S = core.get_translator("amebots")

-- Types de zone, taille au sol (côté max) et hauteur max (nil : toute la profondeur sous la surface, pour la mine).
M.TYPES = {
	chantier = { cote = 32, hauteur = 48 }, -- (32 jusqu'au 2026-12-28 : la cime des grands arbres dépassait)
	atelier = { cote = 32, hauteur = 32 }, -- (16 jusqu'au 2026-12-24 : une usine a un toit et une cheminée)
	mine = { cote = 48, hauteur = nil },
	ferme = { cote = 48, hauteur = 16 },
	cueillette = { cote = 32, hauteur = 8 },
	bois = { cote = 32, hauteur = 40 }, -- ouverte par l'outil `abattre`, à tous les bots (outils/bois.lua)
	telesiege = { cote = 104, hauteur = 96 }, -- ouvertes par `tracer_telesiege` seulement (outils/telesieges.lua)
	couloir = { cote = 54, hauteur = 64 }, -- ouvertes par `tracer_ligne` seulement (outils/rail.lua)
	route = { cote = 128, hauteur = 48 }, -- ouvertes par `tracer_route` seulement (outils/routes.lua) : longues, étroites
	aeroport = { cote = 240, hauteur = 64 }, -- ouverte par `amenager_aeroport`, une fois la Reine d'accord
	-- ouverte par `concevoir_ville` seulement (ville.lua) : elle ne donne à personne le droit de bâtir, on y travaille
	-- dans la zone de sa parcelle
	ville = { cote = 128, hauteur = 160 },
	base = { cote = 32, hauteur = 32 },
	-- ouverte par `equiper_ville` le temps du travail (outils/equipements.lua) : elle ne permet que les cases de son
	-- plan (z.cases), dans la ville finie autour d'elle
	equipement = { cote = 128, hauteur = 96 },
}
-- Le type d'une zone découle des outils du bot (docs/OUTILS.md §10) ; la base commune est à tous.
local OUTIL_DU_TYPE = { chantier = "terrasser", atelier = "poser_machine", mine = "creuser_galerie",
	ferme = "amenager_champ", cueillette = "cueillir", telesiege = "tracer_telesiege",
	couloir = "tracer_ligne", route = "tracer_route", aeroport = "amenager_aeroport", ville = "concevoir_ville",
	equipement = "equiper_ville" }
-- Ne comptent pas dans le plafond de zones d'un bot : elles ont leurs propres limites.
local HORS_COMPTE = { base = true, bois = true, telesiege = true, couloir = true, route = true, aeroport = true,
	ville = true, equipement = true }
M.PROTECTEURS = { "protector:protect", "protector:protect2", "protector:protect_hidden" }
local FOND_DU_MONDE = -31000

-- Géométrie (logique pure) ---------------------------------------------------------------------------------------
function M.trier(p1, p2)
	return { x = math.min(p1.x, p2.x), y = math.min(p1.y, p2.y), z = math.min(p1.z, p2.z) },
		{ x = math.max(p1.x, p2.x), y = math.max(p1.y, p2.y), z = math.max(p1.z, p2.z) }
end

function M.dedans(pos, p1, p2)
	return pos.x >= p1.x and pos.x <= p2.x and pos.y >= p1.y and pos.y <= p2.y and pos.z >= p1.z and pos.z <= p2.z
end

function M.chevauche(a1, a2, b1, b2)
	return a1.x <= b2.x and b1.x <= a2.x and a1.y <= b2.y and b1.y <= a2.y and a1.z <= b2.z and b1.z <= a2.z
end

function M.elargir(p1, p2, m)
	return { x = p1.x - m, y = p1.y - m, z = p1.z - m }, { x = p2.x + m, y = p2.y + m, z = p2.z + m }
end

function M.types_du_bot(fiche)
	local t = { base = true }
	for _, outil in ipairs(fiche.outils) do
		if outil == "communs" then t.bois = true end
		for type, o in pairs(OUTIL_DU_TYPE) do if outil == o then t[type] = true end end
	end
	return t
end

-- Taille permise ? (pure) — une mine descend jusqu'au fond du monde.
function M.taille_ok(type, p1, p2)
	local def = M.TYPES[type]
	if not def then return false, S("type de zone inconnu") end
	if p2.x - p1.x + 1 > def.cote or p2.z - p1.z + 1 > def.cote then
		return false, S("zone trop grande (@1 × @2 au sol au plus)", def.cote, def.cote)
	end
	if def.hauteur and p2.y - p1.y + 1 > def.hauteur then
		return false, S("zone trop haute (@1 au plus)", def.hauteur)
	end
	return true
end

-- État ------------------------------------------------------------------------------------------------------------
function M.init(stockage)
	M.stockage = stockage
	local lu = stockage:get_string("zones")
	local d = lu ~= "" and core.parse_json(lu) or {}
	-- core.write_json écrit une table vide « null » : sans repère, le serveur plantait à chaque redémarrage (2026-12-29)
	d.suivant, d.zones, d.reperes = d.suivant or 1, d.zones or {}, d.reperes or {}
	M.donnees = d
	M.cache_protecteurs = {}
	-- Un bloc de protection posé ou retiré invalide le cache du contrôle 6.
	local function invalider(_, node)
		if node.name:find("^protector:") then M.cache_protecteurs = {} end
	end
	core.register_on_placenode(function(pos, newnode) invalider(pos, newnode) end)
	core.register_on_dignode(function(pos, oldnode) invalider(pos, oldnode) end)
end

local function sauver() M.stockage:set_string("zones", core.write_json(M.donnees)) end
M.sauver = sauver

local function est_bot(nom) return amebots.fiches.par_nom[nom] ~= nil end

function M.cle(p) return p.x .. "," .. p.y .. "," .. p.z end

function M.zones() return M.donnees.zones end

-- Zones (ouvertes) où ce bot peut travailler à cette position : la sienne, une où il est invité, la base.
-- Une zone de cueillette ou de coupe passe après les autres : on n'y prend que des plantes, que des arbres (garde.lua).
-- Là où plusieurs se recouvrent (la gare d'une ville et le couloir de sa ligne, une mine sous des parcelles) : la plus
-- récente, toujours la même. Une ville n'en est jamais une (SPEC §7.5).
local RANG = { bois = 1, cueillette = 1, mine = 2, base = 3 }
-- Une zone d'équipement n'existe qu'aux cases de son plan.
local function au_plan(z, pos) return z.type ~= "equipement" or (z.cases or {})[M.cle(vector.round(pos))] == true end
local function a_lui(z, bot) return z.bot == bot or z.type == "base" or (z.invites or {})[bot] == true end
function M.zone_de_travail(bot, pos)
	local choix
	for _, z in pairs(M.donnees.zones) do
		if z.type ~= "ville" and M.dedans(pos, z.p1, z.p2) and a_lui(z, bot) and au_plan(z, pos) then
			local a, b = RANG[z.type] or 4, choix and (RANG[choix.type] or 4)
			if not choix or a > b or a == b and z.id > choix.id then choix = z end
		end
	end
	return choix
end

-- Une de ses zones de ce type est-elle là, même sous une autre qui passe avant ? (cueillir dans la base)
function M.en_zone(bot, pos, type)
	for _, z in pairs(M.donnees.zones) do
		if z.type == type and M.dedans(pos, z.p1, z.p2) and a_lui(z, bot) then return true end
	end
	return false
end

-- Dans une de ses zones, à l'horizontale seulement (frontière des déplacements : sauter ou tomber dans sa zone
-- n'en fait pas sortir ; les actions, elles, sont vérifiées en 3D par garde.lua).
function M.dans_ses_zones_xz(bot, pos)
	for _, z in pairs(M.donnees.zones) do
		if z.type ~= "ville" and z.type ~= "equipement" and a_lui(z, bot) and pos.x >= z.p1.x and pos.x <= z.p2.x
				and pos.z >= z.p1.z and pos.z <= z.p2.z then
			return true
		end
	end
	return false
end

-- Là où il peut se tenir : ses zones, et les rues de la ville, où chacun se promène sans rien y toucher.
function M.circule(bot, pos)
	if M.dans_ses_zones_xz(bot, pos) then return true end
	for _, z in pairs(M.donnees.zones) do
		if z.type == "ville" and a_lui(z, bot) and pos.x >= z.p1.x and pos.x <= z.p2.x and pos.z >= z.p1.z
				and pos.z <= z.p2.z then
			return true
		end
	end
	return false
end

-- Le bot a-t-il au moins une zone où travailler (la sienne, une où il est invité, la base) ? La ville n'en est pas
-- une : elle ne donne aucun droit, et y être invité ne doit pas enfermer un bot sans zone dans ses rues.
function M.a_des_zones(bot)
	for _, z in pairs(M.donnees.zones) do
		if z.type ~= "ville" and z.type ~= "equipement"
				and (z.bot == bot or z.type == "base" or (z.invites or {})[bot]) then return true end
	end
	return false
end

-- Humains (contrôle 6) -------------------------------------------------------------------------------------------
-- Zones areas d'un humain qui touchent la boîte (marge comprise).
local function areas_humaines(p1, p2)
	if not areas then return {} end
	local t = {}
	for id, a in pairs(areas:getAreasIntersectingArea(p1, p2)) do
		if not est_bot(a.owner) then t[#t + 1] = { id = id, owner = a.owner } end
	end
	return t
end

-- Blocs de protection d'un humain dont le cube protégé touche la boîte. Rayon : réglage de protector.
local function protecteurs_humains(p1, p2)
	if not core.get_modpath("protector") then return {} end
	local r = protector and protector.radius or 5
	local q1, q2 = M.elargir(p1, p2, r)
	local t = {}
	for _, pos in ipairs(core.find_nodes_in_area(q1, q2, M.PROTECTEURS)) do
		local owner = core.get_meta(pos):get_string("owner")
		if not est_bot(owner) then t[#t + 1] = { pos = pos, owner = owner } end
	end
	return t
end

-- Un humain à moins de la marge de cette position ? Les blocs de protection sont mis en cache par bloc de carte
-- (30 s, et vidé dès qu'un bloc de protection est posé ou retiré) : jamais un parcours de grande zone par opération.
function M.humain_proche(pos)
	local m = amebots.cfg.marge_humains
	local a = areas_humaines(M.elargir(pos, pos, m))
	if #a > 0 then return true, a[1].owner end
	local b = { x = math.floor(pos.x / 16) * 16, y = math.floor(pos.y / 16) * 16, z = math.floor(pos.z / 16) * 16 }
	local cle = core.pos_to_string(b)
	local c = M.cache_protecteurs[cle]
	if not c or os.time() - c.t > 30 then
		local b1, b2 = M.elargir(b, { x = b.x + 15, y = b.y + 15, z = b.z + 15 }, m)
		c = { t = os.time(), liste = protecteurs_humains(b1, b2) }
		M.cache_protecteurs[cle] = c
	end
	local r = protector and protector.radius or 5
	for _, p in ipairs(c.liste) do
		if math.max(math.abs(p.pos.x - pos.x), math.abs(p.pos.y - pos.y), math.abs(p.pos.z - pos.z)) <= r + m then
			return true, p.owner
		end
	end
	return false
end

-- Ouverture -------------------------------------------------------------------------------------------------------
local function compte_zones(bot)
	local n = 0
	for _, z in pairs(M.donnees.zones) do
		if z.bot == bot and not HORS_COMPTE[z.type] and not z.parcelle then n = n + 1 end -- une ville a sa propre limite
	end
	return n
end

-- Une zone déjà ouverte à cet endroit gêne-t-elle ? parcelle : la zone est celle d'une parcelle, dont le plan de la
-- ville garantit la place (plans/ville.lua) ; seule une zone venue d'ailleurs peut encore la gêner.
local function gene(bot, type, p1, p2, z, parcelle, par_admin)
	if z.type == "equipement" then return nil end -- quelques cases, le temps d'un travail
	-- dans la ville, et par-dessus une mine qui passe dessous ; le plan a vérifié chaque case
	if type == "equipement" and (z.type == "ville" or z.parcelle or z.type == "mine") then return nil end
	if type == "ville" then -- ses parcelles contourneront ce qui est déjà ouvert
		return z.type == "ville" and S("il y a déjà une ville ici") or nil
	end
	if z.type == "ville" then
		if parcelle or par_admin then return nil end
		return amebots.ville.refus_zone(z, bot, type, p1, p2)
	end
	if parcelle and (z.parcelle or z.type == "bois" or z.type == "cueillette") then return nil end
	if z.parcelle and type == "mine" then return nil end -- elle passe dessous (garde.lua, « sous la ville »)
	if z.bot ~= bot and not (z.invites or {})[bot] then return S("chevauche une zone de @1", z.bot) end
	-- la même, déjà ouverte (vrai Ollama, 2026-12-28 : Sillon, deux fois le même champ) ; plus grande : il s'étend. Les
	-- couloirs, routes et autres (HORS_COMPTE) ont leurs propres règles.
	if z.bot == bot and z.type == type and not HORS_COMPTE[type] and not par_admin and M.dedans(p1, z.p1, z.p2)
			and M.dedans(p2, z.p1, z.p2) then
		return S("tu as déjà une zone ici : @1, sers-t'en", ("%s:%d"):format(type, z.id))
	end
end

-- Refus d'ouverture : nil si tout va bien, sinon la raison. Une mine va jusqu'au fond du monde ; pour elle, les
-- blocs de protection ne sont cherchés que près de la surface (le contrôle 6 de chaque opération voit les autres).
function M.refus_ouverture(fiche, type, p1, p2, par_admin, parcelle)
	local cfg = amebots.cfg
	if not par_admin and not M.types_du_bot(fiche)[type] then return S("ce type de zone n'est pas pour toi") end
	local ok, raison = M.taille_ok(type, p1, p2)
	if not ok then return raison end
	for _, coin in ipairs({ p1, p2 }) do
		if not amebots.presence.dans_territoire(coin) then return S("hors du territoire des AmeBots") end
	end
	if cfg.spawn and cfg.rayon_spawn > 0 then
		local dx = math.max(0, p1.x - cfg.spawn.x, cfg.spawn.x - p2.x)
		local dz = math.max(0, p1.z - cfg.spawn.z, cfg.spawn.z - p2.z)
		if math.sqrt(dx * dx + dz * dz) < cfg.rayon_spawn then return S("trop près du spawn") end
	end
	local m1, m2 = M.elargir(p1, p2, cfg.marge_humains)
	local h = areas_humaines(m1, m2)
	if #h > 0 then return S("trop près de la zone de @1", h[1].owner) end
	local s1, s2 = m1, m2
	if type == "mine" then s1, s2 = { x = m1.x, y = p2.y - 48, z = m1.z }, m2 end
	local pr = protecteurs_humains(s1, s2)
	if #pr > 0 then return S("trop près d'un bloc de protection de @1", pr[1].owner) end
	for _, z in pairs(M.donnees.zones) do
		local non = M.chevauche(p1, p2, z.p1, z.p2) and gene(fiche.nom, type, p1, p2, z, parcelle, par_admin)
		if non then return non end
	end
	if not HORS_COMPTE[type] and not parcelle and compte_zones(fiche.nom) >= cfg.max_zones_bot then
		return S("déjà @1 zones ouvertes : fermes-en une", cfg.max_zones_bot)
	end
end

-- Ouvre la zone (contrôles faits) : zone areas au nom du bot, sous-zone par invité. Renvoie la zone. parcelle :
-- numéro de la parcelle de la ville qu'elle ouvre.
function M.ouvrir(fiche, type, p1, p2, invites, ouverte_par, parcelle)
	p1, p2 = M.trier(p1, p2)
	if type == "mine" then p1 = { x = p1.x, y = FOND_DU_MONDE, z = p1.z } end
	local z = { id = M.donnees.suivant, type = type, bot = fiche.nom, p1 = p1, p2 = p2, invites = {},
		ouverte_par = ouverte_par, date = os.time(), areas = {}, parcelle = parcelle }
	M.donnees.suivant = M.donnees.suivant + 1
	for _, inv in ipairs(invites or {}) do z.invites[inv] = true end
	if areas then
		local nom = ("AmeBots : %s %d"):format(type, z.id)
		local id = areas:add(fiche.nom, nom, p1, p2, nil)
		z.areas[fiche.nom] = id
		for _, inv in ipairs(invites or {}) do
			z.areas[inv] = areas:add(inv, nom, p1, p2, id)
		end
		areas:save()
	end
	M.donnees.zones[tostring(z.id)] = z
	sauver()
	core.log("action", ("[amebots] zone %d ouverte (%s, %s) %s → %s par %s"):format(z.id, type, fiche.nom,
		core.pos_to_string(p1), core.pos_to_string(p2), ouverte_par))
	-- la cheffe de chantier sait qui s'installe chez elle ; en ville, le plan est déjà le sien
	if amebots.charte and not parcelle then amebots.charte.installe(z) end
	return z
end

-- Trop de zones ouvertes : une des siennes se ferme, la plus vieille où aucun bot n'a rien posé ; bati : à défaut, le
-- plus vieux de ses chantiers (le bâtiment reste, sur leur territoire). Renvoie vrai si une place s'est libérée.
function M.liberer(bot, bati)
	local vides, faites = {}, {}
	for _, z in pairs(M.donnees.zones) do
		if z.bot == bot and not HORS_COMPTE[z.type] and not z.parcelle and z.type ~= "mine" and z.type ~= "ferme" then
			local p1 = { x = z.p1.x, y = math.max(z.p1.y, z.p2.y - 64), z = z.p1.z }
			if next(amebots.annulation.poses_dans(p1, z.p2)) == nil then vides[#vides + 1] = z
			elseif z.type == "chantier" then faites[#faites + 1] = z end
		end
	end
	local liste = #vides > 0 and vides or bati and #faites > 1 and faites or {}
	table.sort(liste, function(a, b) return a.id < b.id end)
	local z = liste[1]
	if not z then return false end
	M.fermer(z.id)
	M.repere(("%s:%d"):format(z.type, z.id), nil)
	return true
end

function M.fermer(id)
	local z = M.donnees.zones[tostring(id)]
	if not z then return false end
	if areas then
		for _, aid in pairs(z.areas or {}) do if areas.areas[aid] then areas:remove(aid) end end
		areas:save()
	end
	M.donnees.zones[tostring(id)] = nil
	sauver()
	core.log("action", ("[amebots] zone %d fermée (%s, %s)"):format(z.id, z.type, z.bot))
	if amebots.ville then amebots.ville.zone_fermee(z) end
	return true
end

-- Zone de coupe d'un bot (contrôles faits) : une seule, la précédente se ferme.
function M.ouvrir_bois(fiche, p1, p2)
	local vieilles = {}
	for _, z in pairs(M.donnees.zones) do
		if z.type == "bois" and z.bot == fiche.nom then vieilles[#vieilles + 1] = z.id end
	end
	for _, id in ipairs(vieilles) do M.fermer(id) end
	return M.ouvrir(fiche, "bois", p1, p2, {}, fiche.nom)
end

-- Un bot travaille chez un autre le temps d'une commande de travaux (collab.lua) : invité, avec sa sous-zone areas.
function M.inviter(id, bot)
	local z = M.donnees.zones[tostring(id)]
	if not z or z.bot == bot then return false end
	z.invites = z.invites or {}
	if z.invites[bot] then return true end
	z.invites[bot] = true
	if areas then
		z.areas = z.areas or {}
		z.areas[bot] = areas:add(bot, ("AmeBots : %s %d"):format(z.type, z.id), z.p1, z.p2, z.areas[z.bot])
		areas:save()
	end
	sauver()
	core.log("action", ("[amebots] zone %d (%s) : %s invité"):format(z.id, z.type, bot))
	return true
end

function M.desinviter(id, bot)
	local z = M.donnees.zones[tostring(id)]
	if not z or not (z.invites or {})[bot] then return false end
	z.invites[bot] = nil
	local aid = (z.areas or {})[bot]
	if areas and aid then
		if areas.areas[aid] then areas:remove(aid) end
		z.areas[bot] = nil
		areas:save()
	end
	sauver()
	core.log("action", ("[amebots] zone %d (%s) : %s n'est plus invité"):format(z.id, z.type, bot))
	return true
end

-- Territoire au nom des bots (décision de l'administratrice, 2026-12-15) ----------------------------------------
-- Une zone areas couvre tout le territoire, toute la hauteur, au nom du premier bot, avec une sous-zone pour chacun
-- des autres : les humains ne peuvent plus y construire ni y créer de zone (areas refuse une zone qui chevauche celle
-- d'un autre) ; l'administratrice (privilège areas) garde la main. Une zone d'humain déjà présente est signalée, et
-- le contrôle 6 de garde.lua la protège toujours. Refaite si le territoire ou la liste des bots change.
function M.assurer_territoire()
	if not areas then return end
	local d = M.donnees.territoire or {}
	local t = amebots.cfg.territoire
	local voulu = amebots.cfg.territoire_areas and t ~= nil
	local cle = t and ("%d,%d,%d,%d"):format(t.x1, t.z1, t.x2, t.z2)
	local intact = voulu and d.cle == cle and d.ids ~= nil
	for _, f in ipairs(amebots.fiches.liste) do
		local id = (d.ids or {})[f.nom]
		if not id or not areas.areas[id] then intact = false end
	end
	if intact then return end
	for _, id in pairs(d.ids or {}) do if areas.areas[id] then areas:remove(id) end end
	M.donnees.territoire = nil
	if voulu then
		local p1, p2 = { x = t.x1, y = FOND_DU_MONDE, z = t.z1 }, { x = t.x2, y = -FOND_DU_MONDE, z = t.z2 }
		local liste, ids = amebots.fiches.liste, {}
		ids[liste[1].nom] = areas:add(liste[1].nom, "Territoire des AmeBots", p1, p2, nil)
		for i = 2, #liste do
			ids[liste[i].nom] = areas:add(liste[i].nom, "Territoire des AmeBots", p1, p2, ids[liste[1].nom])
		end
		M.donnees.territoire = { cle = cle, ids = ids }
		core.log("action", "[amebots] territoire au nom des bots (areas) : " .. cle)
		for _, h in ipairs(areas_humaines(p1, p2)) do
			amebots.disjoncteur.alerter(nil, ("zone areas %d de %s dans le territoire des AmeBots : gardée et "
				.. "protégée des bots (contrôle 6)"):format(h.id, h.owner))
		end
	end
	areas:save()
	sauver()
end

-- Repères ---------------------------------------------------------------------------------------------------------
function M.repere(nom, pos)
	M.donnees.reperes[nom] = pos
	sauver()
end

function M.reperes() return M.donnees.reperes end

return M
