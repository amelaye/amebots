-- La zone commune, les emplacements et les repères (docs/SPEC.md §12.2, §12.3), et la détection des humains proches
-- (contrôle 6 de garde.lua).
-- UNE SEULE zone pour les sept : le territoire (administratrice, 2026-12-31 : « pourquoi ne pas faire la même zone
-- pour chaque bot ? »). Ils y travaillent partout, sans rien ouvrir ; dans le mod areas, un seul enregistrement.
-- Les « zones » de ce module sont des emplacements : ce que les outils notent d'un chantier, d'une mine, d'un champ,
-- d'une ligne, pour que deux ouvrages ne se marchent pas dessus. Personne ne les voit, aucun bot n'a à y penser. Un
-- emplacement est entièrement dans le territoire, loin de tout humain (zone areas ou bloc de protection, marge
-- comprise), hors du spawn, et ne chevauche pas celui d'un autre bot.
local M = {}
local S = core.get_translator("amebots")

-- Types de zone, taille au sol (côté max) et hauteur max (nil : toute la profondeur sous la surface, pour la mine).
M.TYPES = {
	chantier = { cote = 32, hauteur = 48 }, -- (32 jusqu'au 2026-12-28 : la cime des grands arbres dépassait)
	atelier = { cote = 32, hauteur = 32 }, -- (16 jusqu'au 2026-12-24 : une usine a un toit et une cheminée)
	mine = { cote = 48, hauteur = nil },
	ferme = { cote = 48, hauteur = 16 },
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
local OUTIL_DU_TYPE = { chantier = "construire_plan", atelier = "poser_machine", mine = "creuser_galerie",
	ferme = "amenager_champ", telesiege = "tracer_telesiege",
	couloir = "tracer_ligne", route = "tracer_route", aeroport = "amenager_aeroport", ville = "concevoir_ville",
	equipement = "equiper_ville" }
-- Rouvrir le même se refuse, sauf ceux-ci : leurs outils ont leurs propres règles.
local A_PART = { base = true, telesiege = true, couloir = true, route = true, aeroport = true,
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
	for id, z in pairs(table.copy(d.zones)) do -- zones de cueillette et de coupe : il n'y en a plus (2026-12-31)
		if not M.TYPES[z.type] then
			d.zones[id], d.reperes[("%s:%s"):format(z.type, id)] = nil, nil
		else
			d.zones[id].areas = nil
		end
	end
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

-- Où ce bot travaille-t-il à cette position : un emplacement à lui, un où il est invité, la base ; sinon la zone
-- commune (M.commune). nil : hors du territoire, ou en ville, où l'on ne bâtit que sur sa parcelle.
-- Là où plusieurs se recouvrent (la gare d'une ville et le couloir de sa ligne, une mine sous des parcelles) : la plus
-- récente, toujours la même. Une ville n'en est jamais une (SPEC §7.5).
local RANG = { mine = 2, base = 3 }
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
	return choix or M.commune(bot, pos)
end

-- La zone commune, vue d'ici : de quoi travailler autour de pos, sans sortir du territoire. L'ouvrage des autres y
-- reste à eux (garde.lua, contrôle 7). nil : hors du territoire, ou en ville.
local AUTOUR = 24
function M.commune(bot, pos)
	if not amebots.presence.dans_territoire(pos) then return nil end
	for _, z in pairs(M.donnees.zones) do
		if z.type == "ville" and M.dedans(pos, z.p1, z.p2) then return nil end
	end
	local t = amebots.cfg.territoire
	return { id = 0, type = "commune", bot = bot,
		p1 = { x = math.max(t.x1, pos.x - AUTOUR), y = pos.y - AUTOUR, z = math.max(t.z1, pos.z - AUTOUR) },
		p2 = { x = math.min(t.x2, pos.x + AUTOUR), y = pos.y + AUTOUR, z = math.min(t.z2, pos.z + AUTOUR) } }
end

-- Peut-il travailler dans cette colonne, à une hauteur ou une autre ? (l'emprise d'un ouvrage ; garde.lua vérifie
-- ensuite chaque bloc, en 3D)
function M.dans_ses_zones_xz(bot, pos)
	for _, z in pairs(M.donnees.zones) do
		if z.type ~= "ville" and z.type ~= "equipement" and a_lui(z, bot) and pos.x >= z.p1.x and pos.x <= z.p2.x
				and pos.z >= z.p1.z and pos.z <= z.p2.z then
			return true
		end
	end
	return M.commune(bot, pos) ~= nil
end

-- Là où il peut se tenir : tout le territoire. Les chemins contournent la maison des joueurs (corps/deplacement.lua).
function M.circule(_, pos) return amebots.presence.dans_territoire(pos) end

-- Peut-il toucher à ce qui est là ? Ce que garde.lua permettra, su d'avance par les outils : jamais un refus en route.
function M.permis(bot, pos)
	local z = M.zone_de_travail(bot, pos)
	if not z or M.humain_proche(pos) then return false end
	local autre = z.id == 0 and amebots.annulation.auteur(pos)
	return not autre or autre == bot
end

-- L'emplacement d'un autre bot (chantier, ferme, atelier…) à cette position, où il n'est pas invité ; ou nil. Une mine
-- n'en est pas : en surface, il n'y a que son entrée.
function M.chez_un_autre(bot, pos)
	for _, z in pairs(M.donnees.zones) do
		if z.type ~= "mine" and z.type ~= "ville" and not a_lui(z, bot) and M.dedans(pos, z.p1, z.p2) then return z end
	end
end

-- Où il est, pour lui : « une mine à toi », « un chantier de Archi », « la base » ; nil : nulle part de particulier.
local LA = { chantier = "un chantier", atelier = "un atelier", mine = "une mine", ferme = "une ferme",
	telesiege = "le couloir d'un télésiège", couloir = "le couloir d'une voie de train", route = "une route",
	aeroport = "l'aéroport" }
function M.ici(bot, pos)
	local choix, rang
	for _, z in pairs(M.donnees.zones) do
		if (LA[z.type] or z.type == "base") and M.dedans(pos, z.p1, z.p2) then
			local r = (RANG[z.type] or 4) + (z.bot == bot and 10 or 0)
			if not choix or r > rang or r == rang and z.id > choix.id then choix, rang = z, r end
		end
	end
	if not choix then return nil end
	if choix.type == "base" then return "la base" end
	return LA[choix.type] .. (choix.bot == bot and " à toi" or " de " .. amebots.fiches.par_nom[choix.bot].surnom)
		.. (choix.parcelle and (", parcelle %d"):format(choix.parcelle) or "")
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
	if parcelle and z.parcelle then return nil end
	if z.parcelle and type == "mine" then return nil end -- elle passe dessous (garde.lua, « sous la ville »)
	if z.bot ~= bot and not (z.invites or {})[bot] then return S("chevauche une zone de @1", z.bot) end
	-- la même, déjà ouverte (vrai Ollama, 2026-12-28 : Sillon, deux fois le même champ) ; plus grande : il s'étend. Les
	-- couloirs, routes et autres (HORS_COMPTE) ont leurs propres règles.
	if z.bot == bot and z.type == type and not A_PART[type] and not par_admin and M.dedans(p1, z.p1, z.p2)
			and M.dedans(p2, z.p1, z.p2) then
		return S("tu as déjà une zone ici : @1, sers-t'en", ("%s:%d"):format(type, z.id))
	end
end

-- Cette boîte est-elle dans le territoire, loin du spawn et de tout humain ? nil si oui, sinon la raison. creux : elle
-- descend jusqu'au fond du monde (une mine) ; les blocs de protection ne sont alors cherchés que près de la surface
-- (le contrôle 6 de chaque opération voit les autres).
function M.refus_lieu(p1, p2, creux)
	local cfg = amebots.cfg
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
	if creux then s1, s2 = { x = m1.x, y = p2.y - 48, z = m1.z }, m2 end
	local pr = protecteurs_humains(s1, s2)
	if #pr > 0 then return S("trop près d'un bloc de protection de @1", pr[1].owner) end
end

-- Cet emplacement peut-il se noter ? nil si oui, sinon la raison.
function M.refus_ouverture(fiche, type, p1, p2, par_admin, parcelle)
	if not par_admin and not M.types_du_bot(fiche)[type] then return S("ce type de zone n'est pas pour toi") end
	local ok, raison = M.taille_ok(type, p1, p2)
	if not ok then return raison end
	raison = M.refus_lieu(p1, p2, type == "mine")
	if raison then return raison end
	for _, z in pairs(M.donnees.zones) do
		local non = M.chevauche(p1, p2, z.p1, z.p2) and gene(fiche.nom, type, p1, p2, z, parcelle, par_admin)
		if non then return non end
	end
end

-- Note l'emplacement (contrôles faits) et le renvoie. parcelle : numéro de la parcelle de la ville qu'il ouvre.
function M.ouvrir(fiche, type, p1, p2, invites, ouverte_par, parcelle)
	p1, p2 = M.trier(p1, p2)
	if type == "mine" then p1 = { x = p1.x, y = FOND_DU_MONDE, z = p1.z } end
	local z = { id = M.donnees.suivant, type = type, bot = fiche.nom, p1 = p1, p2 = p2, invites = {},
		ouverte_par = ouverte_par, date = os.time(), parcelle = parcelle }
	M.donnees.suivant = M.donnees.suivant + 1
	for _, inv in ipairs(invites or {}) do z.invites[inv] = true end
	M.donnees.zones[tostring(z.id)] = z
	sauver()
	core.log("action", ("[amebots] zone %d ouverte (%s, %s) %s → %s par %s"):format(z.id, type, fiche.nom,
		core.pos_to_string(p1), core.pos_to_string(p2), ouverte_par))
	-- la cheffe de chantier sait qui s'installe chez elle ; en ville, le plan est déjà le sien
	if amebots.charte and not parcelle then amebots.charte.installe(z) end
	return z
end

-- L'emplacement d'un ouvrage : { x0, z0, x1, z1 } au sol, y1 à y2, serré à la taille du type. Renvoie celui qu'il a
-- déjà là, s'il en a un ; sinon nil, la raison d'un refus (nil : la place est libre), et ses deux coins.
function M.essayer(bot, type, r, y1, y2)
	local fiche, def, t = amebots.fiches.par_nom[bot], M.TYPES[type], amebots.cfg.territoire
	local x0, z0 = math.max(t.x1, r.x0), math.max(t.z1, r.z0)
	local p1 = { x = x0, y = y1, z = z0 }
	local p2 = { x = math.min(t.x2, r.x1, x0 + def.cote - 1), y = math.min(y2, y1 + (def.hauteur or math.huge) - 1),
		z = math.min(t.z2, r.z1, z0 + def.cote - 1) }
	for _, z in pairs(M.donnees.zones) do
		if z.type == type and z.bot == bot and M.dedans(p1, z.p1, z.p2) and M.dedans(p2, z.p1, z.p2) then return z end
	end
	return nil, M.refus_ouverture(fiche, type, p1, p2), p1, p2
end

-- Le note, avec son repère « type:numéro » en lieu. Renvoie l'emplacement ; ou nil et la raison, si la place est prise.
function M.reserver(bot, type, r, y1, y2, lieu)
	local z, non, p1, p2 = M.essayer(bot, type, r, y1, y2)
	if z or non then return z, non end
	z = M.ouvrir(amebots.fiches.par_nom[bot], type, p1, p2, {}, bot)
	M.repere(("%s:%d"):format(type, z.id), { x = lieu.x, y = lieu.y, z = lieu.z })
	return z
end

-- Au démarrage : les emplacements où rien n'a été bâti depuis un jour (un chantier refusé, une idée laissée) sont
-- oubliés, sinon ils gêneraient les autres pour toujours. Plus vieux que le journal d'annulation, on ne sait plus : ils
-- restent.
local JOUR, OUBLIABLES = 86400, { chantier = true, atelier = true, ferme = true }
function M.oublier_les_vides()
	local t, vides = os.time(), {}
	for _, z in pairs(M.donnees.zones) do
		local age = t - (z.date or 0)
		if OUBLIABLES[z.type] and not z.parcelle and age > JOUR and age < amebots.cfg.annulation_jours * JOUR
				and next(amebots.annulation.poses_dans(z.p1, z.p2)) == nil then vides[#vides + 1] = z end
	end
	for _, z in ipairs(vides) do
		M.fermer(z.id)
		M.repere(("%s:%d"):format(z.type, z.id), nil)
	end
	return #vides
end

function M.fermer(id)
	local z = M.donnees.zones[tostring(id)]
	if not z then return false end
	M.donnees.zones[tostring(id)] = nil
	sauver()
	core.log("action", ("[amebots] zone %d fermée (%s, %s)"):format(z.id, z.type, z.bot))
	if amebots.ville then amebots.ville.zone_fermee(z) end
	return true
end

-- Un bot travaille chez un autre le temps d'une commande de travaux (collab.lua) : il peut alors
-- toucher à l'ouvrage qui s'y trouve.
function M.inviter(id, bot)
	local z = M.donnees.zones[tostring(id)]
	if not z or z.bot == bot then return false end
	z.invites = z.invites or {}
	if z.invites[bot] then return true end
	z.invites[bot] = true
	sauver()
	core.log("action", ("[amebots] zone %d (%s) : %s invité"):format(z.id, z.type, bot))
	return true
end

function M.desinviter(id, bot)
	local z = M.donnees.zones[tostring(id)]
	if not z or not (z.invites or {})[bot] then return false end
	z.invites[bot] = nil
	sauver()
	core.log("action", ("[amebots] zone %d (%s) : %s n'est plus invité"):format(z.id, z.type, bot))
	return true
end

-- Territoire au nom des bots (décision de l'administratrice, 2026-12-15) ----------------------------------------
-- UN enregistrement areas couvre tout le territoire, toute la hauteur, au nom du premier bot : les humains ne peuvent
-- plus y construire ni y créer de zone (areas refuse une zone qui chevauche celle d'un autre) ; l'administratrice
-- (privilège areas) garde la main. areas ne connaît qu'un propriétaire par zone : pour les autres bots, c'est sa
-- réponse (areas:canInteract, d'où vient core.is_protected) qui est complétée ici, dans le territoire seulement. Et
-- elle seule : les autres protections de la chaîne (protector, voies d'advtrains) voient le vrai nom du bot (constaté
-- dans le moteur, 2026-12-31 : le Chef ne pouvait plus poser un rail). Avant, il y avait sept enregistrements, et un
-- par bot pour chaque chantier : ils s'affichaient tous à la fois.
local NOM_TERRITOIRE = "Territoire des AmeBots"
if areas and areas.canInteract then
	local repondre = areas.canInteract
	function areas.canInteract(soi, pos, nom) -- luacheck: ignore 122
		return repondre(soi, pos, nom) or nom ~= nil and est_bot(nom) and amebots.presence.dans_territoire(pos)
			and repondre(soi, pos, amebots.fiches.liste[1].nom) or false
	end
end

-- Les anciens enregistrements de ce mod, sauf `garde` ; jamais celui d'un humain. Renvoie leur nombre.
local function menage(garde)
	local vieux = {}
	for id, a in pairs(areas.areas) do
		local nom = a.name or ""
		if id ~= garde and est_bot(a.owner) and (nom == NOM_TERRITOIRE or nom:find("^AmeBots : %l+ %d+$")) then
			vieux[#vieux + 1] = id
		end
	end
	for _, id in ipairs(vieux) do areas:remove(id) end
	return #vieux
end

-- Une zone d'humain déjà présente est signalée, et le contrôle 6 de garde.lua la protège toujours. Refait si le
-- territoire ou le premier bot change.
function M.assurer_territoire()
	if not areas then return end
	local d, chef = M.donnees.territoire or {}, amebots.fiches.liste[1].nom
	local t = amebots.cfg.territoire
	local voulu = amebots.cfg.territoire_areas and t ~= nil
	local cle = t and ("%d,%d,%d,%d"):format(t.x1, t.z1, t.x2, t.z2)
	local id = d.id or (d.ids or {})[chef]
	local a = id and areas.areas[id]
	local intact = voulu and d.cle == cle and a ~= nil and a.owner == chef and a.name == NOM_TERRITOIRE
	local n = menage(intact and id or nil)
	if intact and n == 0 then return end
	if n > 0 then core.log("action", ("[amebots] areas : %d ancienne(s) zone(s) des bots retirée(s)"):format(n)) end
	M.donnees.territoire = voulu and { cle = cle, id = intact and id or nil } or nil
	if voulu and not intact then
		local p1, p2 = { x = t.x1, y = FOND_DU_MONDE, z = t.z1 }, { x = t.x2, y = -FOND_DU_MONDE, z = t.z2 }
		M.donnees.territoire.id = areas:add(chef, NOM_TERRITOIRE, p1, p2, nil)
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
