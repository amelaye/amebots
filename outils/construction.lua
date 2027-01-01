-- Outils de construction d'Archi (docs/OUTILS.md §5 ; skill build-design) — jalon J6 : etudier_terrain, se_fournir,
-- terrasser, construire_plan, inspecter_chantier. Le modèle choisit un plan, un style, des dimensions bornées, un lieu
-- et une orientation ; le Lua génère le bâtiment (plans/), le pose sur le terrain (fondations jusqu'au sol, terrain
-- naturel déblayé), vérifie d'avance tout le chantier (zones du bot, territoire, humains), puis construit bloc à bloc
-- par une tâche (corps/taches.lua) : chaque bloc passe par les garde-fous, le journal d'annulation et la sentinelle.
-- Rien n'est posé d'un coup. Étudier et inspecter ne touchent aucun bloc (lecture seule, VoxelManip) ; terrasser est
-- une tâche, comme une construction.
local mp = amebots.modpath
local palettes = dofile(mp .. "/palettes.lua")
local orienter = dofile(mp .. "/plans/orienter.lua")
local commun = dofile(mp .. "/plans/commun.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local formes = dofile(mp .. "/plans/formes.lua")
local mesures = dofile(mp .. "/plans/mesures.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = { palettes = palettes }
local S = core.get_translator("amebots")
local PLANS = {}
for _, nom in ipairs({ "maison", "tour", "kiosque", "fontaine", "jardin" }) do
	PLANS[nom] = dofile(mp .. "/plans/" .. nom .. ".lua")
end
local CARRE = 5             -- côté des carrés de travail (M.ranger)
local PORTEE_CARRE = 4.4 -- celle des actions est de 4,5 : les coins d'un carré sont au bord
local FOURNITURES_HEURE = 4000 -- objets reçus par heure au plus (SPEC §10.6 : plafond horaire)
local FOURNITURES_CHANTIER = 20000 -- et pour poser des plans validés (deux grands bâtiments par heure)
local PENTE_MAX = 4            -- écart de hauteur du terrain sous le bâtiment, au-delà : terrasser d'abord
local RUE = { [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } } -- facedir -> (x, z) : d'où une porte se pose
local VOLUME_TERRASSEMENT = 3000 -- blocs creusés et remblayés par terrassement, au plus (docs/OUTILS.md §5)

local texte = amebots.aides.texte

local function def_noeud(nom) return core.registered_nodes[nom] end

-- Nom réel d'un objet (en suivant un alias : moreblocks fait des escaliers de minetest_game des alias des siens), ou
-- nil s'il n'existe pas. rawget : le moteur fait suivre les alias à core.registered_items (métatable), si bien que
-- registered_items["stairs:slab_junglewood"] répond pour moreblocks:slab_junglewood (constaté au J6 : Archi recevait
-- l'objet sous son vrai nom, ne le retrouvait pas dans son sac, en redemandait jusqu'à le remplir).
local function reel(nom)
	local cible = core.registered_aliases[nom]
	if cible and rawget(core.registered_items, cible) then return cible end
	return rawget(core.registered_items, nom) and nom or nil
end

-- Sous quel mod et quel nom la scie circulaire de moreblocks range les formes d'un matériau (ou nil).
function M.scie(nom)
	local scie = rawget(_G, "circular_saw")
	local s = scie and scie.known_nodes and scie.known_nodes[nom]
	if s then return s[1], s[2] end
end

local function lire_noeud(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	return n and n.name
end

-- Lecture rapide d'une région (VoxelManip, lecture seule : blocs pris dans la carte chargée ou dans la base) :
-- lire(x, y, z) -> nom, ou nil hors de la région ou là où la carte n'est pas générée.
local function lecteur(p1, p2)
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(p1, p2)
	local zone = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 })
	local data, noms = vm:get_data(), {}
	return function(x, y, z)
		if not zone:contains(x, y, z) then return nil end
		local c = data[zone:index(x, y, z)]
		if c == core.CONTENT_IGNORE then return nil end
		noms[c] = noms[c] or core.get_name_from_content_id(c)
		return noms[c]
	end
end

-- Nom d'un nœud tel qu'un joueur le voit en jeu (traduit en français s'il existe une traduction).
local function lisible(nom)
	local d = core.registered_nodes[nom]
	return (texte(d and d.description or nom):gsub("\n.*", ""))
end

-- Nom d'un matériau : son bloc plutôt qu'une forme découpée (stairs:slab_junglewood, moreblocks:slope_junglewood ->
-- default:junglewood).
local function nom_materiau(exemple)
	if mesures.forme(exemple) then
		local fin, blocs = ":" .. mesures.famille(exemple), {}
		for nom in pairs(core.registered_nodes) do
			if nom:sub(-#fin) == fin and not mesures.forme(nom) then blocs[#blocs + 1] = nom end
		end
		table.sort(blocs)
		if blocs[1] then return lisible(blocs[1]) end
	end
	return lisible(exemple)
end

local function arrondi(v) return math.floor(v + 0.5) end

-- Fin d'une tâche : la dernière raison d'une étape sautée, s'il y en a (le modèle sait quoi reprendre).
local function sautes(t)
	return t.sautees > 0 and (" ; dernière étape sautée : " .. texte(tostring(t.derniere))) or ""
end

local function noms_plans()
	local t = {}
	for n in pairs(PLANS) do t[#t + 1] = n end
	table.sort(t)
	return t
end

-- Fournitures --------------------------------------------------------------------------------------------------------
local recus = {} -- [bot] = { t0, n } : compte horaire
local recus_chantier = {} -- le même, pour les blocs d'un plan

-- Donne au bot `quantite` × `objet` (privilège give vérifié à l'usage, liste noire des garde-fous, plafond horaire).
-- Les fournitures sont comptées à part (amebots.stockage « fournitures ») : jamais livrables (SPEC §10.6).
-- chantier : pour un plan validé (volume borné), compté à part de ce qu'elle se donne elle-même.
function M.fournir(bot, objet, quantite, chantier)
	objet = reel(objet) or objet
	local def = core.registered_items[objet]
	if not def or objet == "" then return false, S("objet inconnu : @1", objet) end
	if not core.check_player_privs(bot, { give = true }) then return false, S("tu n'as pas le droit de te fournir") end
	if amebots.garde.en_liste_noire(objet) then return false, S("interdit : @1", objet) end
	-- mod caché : jamais nommé, jamais fourni (docs/SPEC.md §11)
	if (amebots.cfg.mods_caches or {})[objet:match("^([^:]+):") or ""] then
		return false, S("objet inconnu : @1", objet)
	end
	quantite = math.max(1, math.min(quantite or def.stack_max or 99, def.stack_max or 99))
	local now = os.time()
	local compte = chantier and recus_chantier or recus
	local r = compte[bot]
	if not r or now - r.t0 >= 3600 then r = { t0 = now, n = 0 }; compte[bot] = r end
	if r.n + quantite > (chantier and FOURNITURES_CHANTIER or FOURNITURES_HEURE) then return false,
		S("assez de fournitures pour cette heure") end
	local inv = amebots.actions.inventaire.get(bot)
	local reste = inv:add_item("main", ItemStack(objet .. " " .. quantite))
	if reste:get_count() == quantite and amebots.actions.inventaire.alleger(bot) then
		reste = inv:add_item("main", ItemStack(objet .. " " .. quantite))
	end
	local donne = quantite - reste:get_count()
	if donne == 0 then return false, S("ton sac est plein") end
	r.n = r.n + donne
	amebots.actions.inventaire.noter_fourniture(bot, objet, donne)
	amebots.actions.inventaire.sauver(bot)
	return true, donne
end

-- Chantiers ----------------------------------------------------------------------------------------------------------
local function lire_chantiers()
	local d = amebots.aides.lire("chantiers") or {}
	d.suivant, d.liste = d.suivant or 1, d.liste or {}
	return d
end

local function ecrire_chantiers(d) amebots.aides.ecrire("chantiers", d) end

function M.chantier(id) return lire_chantiers().liste[tostring(id)] end

-- Tous les chantiers, du plus ancien au plus récent.
function M.chantiers()
	local t = {}
	for _, c in pairs(lire_chantiers().liste) do t[#t + 1] = c end
	table.sort(t, function(a, b) return a.id < b.id end)
	return t
end

-- Surface du terrain d'une colonne (premier nœud praticable sous y_haut, arbres et feuilles ignorés), ou nil (pas de
-- sol, ou carte pas générée).
local function surface(x, z, y_haut, y_bas) return terrain.surface(lire_noeud, def_noeud, x, z, y_haut, y_bas) end

-- Rectangle au sol (coins) dans le territoire, hors de la ville et loin des humains : nil, ou la raison.
local function refus_rectangle(bot, r, y)
	for _, c in ipairs({ { r.x0, r.z0 }, { r.x1, r.z0 }, { r.x0, r.z1 }, { r.x1, r.z1 } }) do
		local p = { x = c[1], y = y, z = c[2] }
		if not amebots.presence.dans_territoire(p) then return S("le chantier sort du territoire") end
		if not amebots.zones.dans_ses_zones_xz(bot, p) then
			return S("le chantier déborde sur la ville : il lui faut une parcelle")
		end
	end
	return amebots.zones.refus_lieu({ x = r.x0, y = y - 12, z = r.z0 }, { x = r.x1, y = y + terrain.HAUT, z = r.z1 })
end

-- Remblai : ce que donne le sol dominant quand on le creuse (de la terre pour de l'herbe), s'il s'agit d'un terrain
-- naturel praticable ; sinon de la terre.
local function remblai_de(sol)
	if sol and core.registered_nodes[sol] then
		local drop = core.get_node_drops(sol, "")[1]
		local n = drop and ItemStack(drop):get_name()
		local d = n and core.registered_nodes[n]
		if d and d.walkable and terrain.naturel(d) and not terrain.liquide(d) then return n end
	end
	return "default:dirt"
end

-- Ordre de travail : rangée par rangée, et dans une rangée par carrés de 5 × 5 en serpentin, chacun fait d'une seule
-- place au-dessus de son milieu (tout y est à portée). Bloc à bloc dans l'ordre du plan, elle se déplaçait à chaque
-- geste : un bloc par seconde au lieu de huit (constaté dans le moteur, 2026-12-24). Le déblai d'abord, de haut en
-- bas ; puis les poses, de bas en haut. Une porte garde sa place devant la façade ; qui ne vole pas se place comme il
-- peut.
local function par_carres(liste, sens)
	local cle, x0, z0 = {}, math.huge, math.huge
	for _, e in ipairs(liste) do x0, z0 = math.min(x0, e.pos.x), math.min(z0, e.pos.z) end
	for i, e in ipairs(liste) do
		local cx, cz = math.floor((e.pos.x - x0) / CARRE), math.floor((e.pos.z - z0) / CARRE)
		cle[e] = { sens * e.pos.y, cz, cz % 2 == 0 and cx or -cx, i }
		local place = { x = x0 + cx * CARRE + 2, y = e.pos.y + 1, z = z0 + cz * CARRE + 2 }
		if not e.depuis then
			e.poste, e.portee = function(bot)
				if not bot or amebots.deplacement.mode(bot, "noclip") == "noclip" then return place end
				if e.op ~= "creuser" then return nil end
				-- à pied : debout au milieu du carré, sur la rangée qu'il creuse ou dans ce qu'il en a déjà ôté
				for y = place.y, place.y - 1, -1 do
					local p = { x = place.x, y = y, z = place.z }
					local sous = core.get_node_or_nil({ x = p.x, y = y - 1, z = p.z })
					local d = sous and core.registered_nodes[sous.name]
					if d and d.walkable ~= false and amebots.deplacement.libre(p) then return p end
				end
			end, PORTEE_CARRE
		end
	end
	table.sort(liste, function(a, b)
		local u, v = cle[a], cle[b]
		for k = 1, 3 do if u[k] ~= v[k] then return u[k] < v[k] end end
		return u[4] < v[4]
	end)
	return liste
end

function M.ranger(etapes)
	local deblai, poses, t = {}, {}, {}
	for _, e in ipairs(etapes) do
		local l = e.op == "placer" and poses or e.op == "creuser" and deblai or t
		l[#l + 1] = e
	end
	for _, e in ipairs(par_carres(deblai, -1)) do t[#t + 1] = e end
	for _, e in ipairs(par_carres(poses, 1)) do t[#t + 1] = e end
	return t
end

-- Bâtir autour de machines : aucune de leurs cases n'est prise, le sol n'est pas repris sous leurs pieds, et le
-- plancher
-- s'arrête aux murs. noeuds : ceux du plan, en place ; a : plan.autour.
function M.laisser(noeuds, a)
	local t = {}
	for _, n in ipairs(noeuds) do
		local p = n.pos
		local ici = a.cases[p.x .. "," .. p.y .. "," .. p.z]
		local dessus = p.y < a.y0 and a.cases[p.x .. "," .. (p.y + 1) .. "," .. p.z]
		if not ici and not dessus then t[#t + 1] = n end
	end
	return t
end

-- Étais (l'astuce de l'administratrice, 2026-12-24) : un bloc qui n'aurait rien à toucher au moment de sa pose (bout
-- d'avant-toit, corbeau, lucarne) s'appuie sur une motte de terre posée juste dessous ; elle est reprise dès que la
-- rangée est finie. etat(p) -> plein ?, vide ? : ce qui est déjà là. Logique pure : etapes -> etapes.
local ETAI = "default:dirt"
local AUTOUR = { { 0, -1, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 } }
function M.etayer(etapes, etat)
	local t, pose, etais, rangee = {}, {}, {}, nil
	local function cle(x, y, z) return x .. "," .. y .. "," .. z end
	local prevu = {}
	for _, e in ipairs(etapes) do if e.op == "placer" then prevu[cle(e.pos.x, e.pos.y, e.pos.z)] = true end end
	local function reprendre()
		for _, p in ipairs(etais) do
			t[#t + 1] = { op = "creuser", pos = p, poste = p.poste, portee = p.poste and PORTEE_CARRE }
			p.poste = nil
			pose[cle(p.x, p.y, p.z)] = nil
		end
		etais = {}
	end
	for _, e in ipairs(etapes) do
		if e.op == "placer" then
			local p = e.pos
			if rangee and p.y ~= rangee then reprendre() end
			rangee = p.y
			local tenu = false
			for _, d in ipairs(AUTOUR) do
				local x, y, z = p.x + d[1], p.y + d[2], p.z + d[3]
				if pose[cle(x, y, z)] or (etat({ x = x, y = y, z = z })) then tenu = true break end
			end
			local q = { x = p.x, y = p.y - 1, z = p.z }
			if not tenu and not prevu[cle(q.x, q.y, q.z)] and select(2, etat(q)) then
				q.poste = e.poste and function(bot)
					local place = e.poste(bot) -- un bloc plus bas que pour ce qu'il porte : la motte resterait hors de portée
					return place and { x = place.x, y = place.y - 1, z = place.z }
				end
				t[#t + 1] = { op = "placer", pos = { x = q.x, y = q.y, z = q.z }, nom = ETAI, poste = q.poste,
					portee = q.poste and PORTEE_CARRE }
				pose[cle(q.x, q.y, q.z)] = true
				etais[#etais + 1] = q
			end
			pose[cle(p.x, p.y, p.z)] = true
		end
		t[#t + 1] = e
	end
	reprendre()
	return t
end

-- Prépare un bâtiment (plan d'un générateur ou compilé de formes) : oriente, pose sur le terrain. Renvoie { etapes,
-- origine, y0, emprise, plan } ou nil, raison. Logique séparée de l'exécution : le chantier entier est vérifié avant
-- le premier bloc.
function M.preparer(bot, args, lieu, plan, palette_donnee)
	local palette, remplaces = palette_donnee, {}
	if not palette then palette, remplaces = palettes.resoudre(args.style, reel, M.scie) end
	if not palette then return nil, remplaces end
	for _, r in ipairs(remplaces) do
		core.log("action", ("[amebots] palette %s : %s remplacé par %s"):format(r.style, r.role, r.noeud))
	end
	local orientation = args.orientation or "sud"
	-- l'ancre du plan vient sur le lieu demandé (par défaut, le centre des murs)
	local ax = plan.ancre and plan.ancre.x or (plan.largeur - 1) / 2
	local az = plan.ancre and plan.ancre.z or (plan.profondeur - 1) / 2
	local cx, cz = orienter.tourner(orientation, ax, az)
	local ox, oz = math.floor(lieu.x - cx + 0.5), math.floor(lieu.z - cz + 0.5)
	-- d'abord l'emprise (abords compris) : dans le territoire et hors de la ville, sinon rien n'est regardé
	local e = plan.emprise
	local xs, zs = {}, {}
	for _, c in ipairs({ { e.x0, e.z0 }, { e.x1, e.z0 }, { e.x0, e.z1 }, { e.x1, e.z1 } }) do
		local wx, wz = orienter.tourner(orientation, c[1], c[2])
		local p = { x = ox + wx, y = lieu.y, z = oz + wz }
		if not amebots.presence.dans_territoire(p) then return nil, S("le chantier sort du territoire") end
		if not amebots.zones.dans_ses_zones_xz(bot, p) then
			return nil, S("le chantier déborde sur la ville : il lui faut une parcelle")
		end
		xs[#xs + 1], zs[#zs + 1] = p.x, p.z
	end
	core.load_area({ x = math.min(unpack(xs)), y = lieu.y - 8, z = math.min(unpack(zs)) },
		{ x = math.max(unpack(xs)), y = lieu.y + plan.hauteur + 8, z = math.max(unpack(zs)) })
	local niveau = plan.niveau -- imposé : un aéroport est d'un seul niveau (outils/aeroport.lua) ; un chantier repris
	local siens = niveau and amebots.annulation.siens(bot, { x = math.min(unpack(xs)), y = lieu.y - 16,
		z = math.min(unpack(zs)) }, { x = math.max(unpack(xs)), y = lieu.y + plan.hauteur + 16, z = math.max(unpack(zs)) },
		core.pos_to_string) or {}
	local ecart = niveau and 14 or 8
	local autour = plan.autour -- des machines à l'intérieur (outils/enceinte.lua) : { cases, y0, x0, x1, z0, z1 }
	-- terrain sous les murs : le bâtiment repose sur le plus haut, les fondations descendent jusqu'au sol
	local hauts, bas = {}, math.huge
	local y0
	for lx = 0, plan.largeur - 1 do
		for lz = 0, plan.profondeur - 1 do
			local wx, wz = orienter.tourner(orientation, lx, lz)
			local gx, gz = ox + wx, oz + wz
			local dedans = autour and gx > autour.x0 and gx < autour.x1 and gz > autour.z0 and gz < autour.z1
			local s = dedans and autour.y0 - 1 or surface(gx, gz, lieu.y + ecart, lieu.y - ecart)
			if not s then return nil, S("pas de sol sous le bâtiment (à 8 blocs du lieu), ou carte pas encore générée") end
			-- une construction n'est pas un sol : jamais de bâtiment posé sur un autre (constaté au J6 : un kiosque
			-- posé sur la colonne d'une fontaine)
			local dessus = lire_noeud(ox + wx, s, oz + wz)
			if not dedans and not terrain.naturel(def_noeud(dessus)) and not (autour and autour.cases[gx .. "," .. s .. ","
					.. gz]) and not siens[core.pos_to_string({ x = gx, y = s, z = gz })] then return nil,
						S("la place est prise (@1)", lisible(dessus)) end
			hauts[lx .. "," .. lz] = s
			y0 = math.max(y0 or s, s)
			bas = math.min(bas, s)
		end
	end
	if y0 - bas > PENTE_MAX and not niveau then return nil, S("terrain trop en pente (@1 blocs) : terrasser d'abord",
		y0 - bas) end
	y0 = niveau or autour and autour.y0 or y0 + 1
	local noeuds, err = orienter.compiler(plan, palette, { x = ox, y = y0, z = oz }, orientation)
	if not noeuds then return nil, err end
	if autour then noeuds = M.laisser(noeuds, autour) end
	if args.parcelle then M.habiller(args.parcelle, noeuds, palette, lieu.y) end
	local vus = {}
	for i = #noeuds, 1, -1 do -- un meuble interdit ici manque, voilà tout ; un mur, lui, arrête tout
		if noeuds[i].role:sub(1, 7) == "meuble." and not amebots.garde.posable(noeuds[i].nom) then table.remove(noeuds, i) end
	end
	for _, n in ipairs(noeuds) do
		if not vus[n.nom] and not amebots.garde.posable(n.nom) then return nil, S("interdit de poser ça (@1)", n.nom) end
		vus[n.nom] = true
	end
	-- fondations : sous le pourtour (plans), ou sous le plus bas bloc de chaque colonne bâtie (formes), du sol au
	-- soubassement
	local dessous = {}
	if plan.fondations == "dessous" then
		for _, n in ipairs(plan.noeuds) do
			local k = n[1] .. "," .. n[3]
			dessous[k] = math.min(dessous[k] or math.huge, n[2])
		end
	end
	local fondations = {}
	for lx = 0, plan.largeur - 1 do
		for lz = 0, plan.profondeur - 1 do
			local pourtour = lx == 0 or lz == 0 or lx == plan.largeur - 1 or lz == plan.profondeur - 1
			local haut = plan.fondations == "dessous" and dessous[lx .. "," .. lz] or (pourtour and 0)
			-- seulement sous ce qui touche le sol : un débord de toit, une corniche, un balcon pendent dans le vide (jusqu'au
			-- 2026-12-24, un mur plein montait sous chacun et cachait la façade)
			if haut and haut > 0 then haut = nil end
			if haut then
				local wx, wz = orienter.tourner(orientation, lx, lz)
				for y = hauts[lx .. "," .. lz] + 1, y0 + haut - 1 do
					fondations[#fondations + 1] = { op = "placer", pos = { x = ox + wx, y = y, z = oz + wz },
						nom = palette.base }
				end
			end
		end
	end
	-- tout le chantier dans le territoire, loin des humains (garde.lua revérifie chaque bloc)
	local min, max = { x = math.huge, y = math.huge, z = math.huge }, { x = -math.huge, y = -math.huge, z = -math.huge }
	local occupe = {}
	for _, n in ipairs(noeuds) do
		local p = n.pos
		if not amebots.presence.dans_territoire(p) then return nil, S("le chantier sort du territoire") end
		local zone = amebots.zones.zone_de_travail(bot, p)
		if not zone then return nil, S("le chantier déborde sur la ville : il lui faut une parcelle") end
		if amebots.garde.source_eau_au_bord(n.nom, p, zone) then return nil, S("eau trop près du bord de la zone") end
		-- la place est libre : air, terrain naturel, ce qu'on recouvre en bâtissant, ou déjà le bon bloc (reprise)
		local la = core.get_node_or_nil(p)
		local d = la and core.registered_nodes[la.name]
		if la and la.name ~= n.nom and d and not d.buildable_to and not terrain.naturel(d)
				and not siens[core.pos_to_string(p)] then
			return nil, S("la place est prise (@1)", lisible(la.name))
		end
		for _, k in ipairs({ "x", "y", "z" }) do min[k], max[k] = math.min(min[k], p[k]), math.max(max[k], p[k]) end
		occupe[core.pos_to_string(p)] = true
	end
	for _, coin in ipairs({ min, max, { x = min.x, y = y0, z = max.z }, { x = max.x, y = y0, z = min.z } }) do
		local proche, qui = amebots.zones.humain_proche(coin)
		if proche then return nil, S("trop près de chez @1", qui or "?") end
	end
	-- déblai : terrain naturel à l'intérieur du volume des murs, de haut en bas (rien ne tombe sur le chantier)
	local deblai = {}
	for y = y0 + plan.hauteur, y0, -1 do
		local m = niveau and 0 or 1 -- à niveau imposé, jusqu'au bord : le ciel d'une piste est dégagé
		for lx = m, plan.largeur - 1 - m do
			for lz = m, plan.profondeur - 1 - m do
				local wx, wz = orienter.tourner(orientation, lx, lz)
				local p = { x = ox + wx, y = y, z = oz + wz }
				local n = core.get_node_or_nil(p)
				local machine = autour and autour.cases[p.x .. "," .. p.y .. "," .. p.z]
				if n and n.name ~= "air" and not machine and not occupe[core.pos_to_string(p)]
						and amebots.taches.naturel(n.name) then
					deblai[#deblai + 1] = { op = "creuser", pos = p }
				end
			end
		end
	end
	-- étapes : déblai, fondations, puis le plan de bas en haut ; une porte se pose de dehors, du côté de la rue (son
	-- param2 : facedir de la rue, tourné avec le bâtiment) ; l'eau en tout dernier, une fois margelles et colonnes
	-- posées (sinon elle coulerait par une brèche, hors du chantier)
	local etapes, eau = {}, {}
	for _, d in ipairs(deblai) do etapes[#etapes + 1] = d end
	for _, f in ipairs(fondations) do etapes[#etapes + 1] = f end
	for _, n in ipairs(noeuds) do
		local etape = { op = "placer", pos = n.pos, nom = n.nom, param2 = n.param2 }
		if n.role == "porte" then
			local rue = RUE[(n.param2 or 2) % 4]
			etape.depuis = { x = n.pos.x + 2 * rue[1], y = y0, z = n.pos.z + 2 * rue[2] }
		end
		if n.role == "eau" then eau[#eau + 1] = etape else etapes[#etapes + 1] = etape end
	end
	etapes = M.etayer(M.ranger(etapes), function(p)
		local la = lire_noeud(p.x, p.y, p.z)
		local d = la and def_noeud(la)
		return d ~= nil and d.walkable ~= false, la == "air"
	end)
	for _, s in ipairs(eau) do etapes[#etapes + 1] = s end
	etapes = M.apres_les_arbres(bot, { x0 = min.x, z0 = min.z, x1 = max.x, z1 = max.z }, y0 - 1, etapes)
	return { etapes = etapes, origine = { x = ox, y = y0, z = oz }, y0 = y0, emprise = { min, max }, plan = plan,
		orientation = orientation }
end

-- Clôture et allée d'une parcelle de la ville, ajoutées aux nœuds du bâtiment : à la hauteur du terrain, là où il n'y
-- a rien (un arbre resté debout en tient lieu).
function M.habiller(parcelle, noeuds, palette, y)
	local pris, allee = {}, {}
	for _, n in ipairs(noeuds) do
		pris[n.pos.x .. "," .. n.pos.z] = true
		if n.role == "chemin" then allee[n.pos.x .. "," .. n.pos.z] = true end
	end
	for _, c in ipairs(amebots.ville.plans.habiller(parcelle, pris, allee)) do
		local sol = surface(c[1], c[2], y + 8, y - 8)
		local nom = palette[c[3]]
		local dessus = sol and lire_noeud(c[1], sol + 1, c[2])
		local d = dessus and def_noeud(dessus) or {}
		if nom and d.buildable_to and (d.liquidtype or "none") == "none" and terrain.naturel(def_noeud(lire_noeud(c[1], sol,
				c[2]))) then
			noeuds[#noeuds + 1] = { pos = { x = c[1], y = c[3] == "chemin" and sol or sol + 1, z = c[2] }, nom = nom,
				param2 = 0, role = c[3] }
		end
	end
end

-- L'allée et les lanternes d'un plan trop long pour sa parcelle s'arrêtent à son bord : on ne refuse pas une maison
-- pour un bout de chemin. sens : l'orientation demandée.
function M.a_la_parcelle(plan, parcelle, sens)
	local w, prof = parcelle.x1 - parcelle.x0 + 1, parcelle.z1 - parcelle.z0 + 1
	if sens == "est" or sens == "ouest" then w, prof = prof, w end
	return commun.tailler(plan, w, prof) or plan
end

-- Lance un chantier : le plan posé sur le terrain et vérifié en entier, enregistré (de quoi le recompiler pour
-- l'inspecter : fiche), puis bâti bloc à bloc par une tâche.
-- palette (facultatif) : celle d'une conception ou d'un style du carnet, au lieu du style nommé.
local function lancer_chantier(bot, args, fini, plan, fiche, palette)
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
	-- sur une parcelle de la ville : façade sur rue, à sa place, sans déborder chez les voisins
	local parcelle, ville = amebots.ville.parcelle_de(args.lieu)
	if parcelle and parcelle.fonction ~= "place" then
		local sens = args.orientation or parcelle.facade or "sud"
		plan = M.a_la_parcelle(plan, parcelle, sens)
		local place, non = amebots.ville.plans.implanter(parcelle, plan, sens, orienter.tourner)
		if not place then return { ok = false, resume = non, duree = "instant" } end
		lieu = { x = place.x, y = lieu.y, z = place.z }
		args = { lieu = lieu, orientation = sens, style = args.style, style_carnet = args.style_carnet, parcelle = parcelle }
	end
	if parcelle then fiche.parcelle, fiche.ville = parcelle.id, ville.id end
	-- la charte du quartier (charte.lua) : ses matériaux passent avant ceux du style ; un aéroport a la sienne
	local charte = fiche.plan ~= "aeroport" and M.imposer and amebots.charte and amebots.charte.ici(lieu)
	palette = palette or palettes.resoudre(args.style, reel, M.scie)
	if charte and palette then palette, fiche.charte = M.imposer(palette, charte.materiaux), charte.materiaux end
	local prep, err = M.preparer(bot, args, lieu, plan, palette)
	if not prep then return { ok = false, resume = texte(err), duree = "instant" } end
	-- sa place est notée : personne d'autre ne vient bâtir, creuser ou semer là
	if (amebots.zones.zone_de_travail(bot, prep.origine) or { id = 0 }).id == 0 then
		local a, b = prep.emprise[1], prep.emprise[2]
		local _, non = amebots.zones.reserver(bot, "chantier", { x0 = a.x - 1, z0 = a.z - 1, x1 = b.x + 1, z1 = b.z + 1 },
			a.y - 4, b.y + 4, prep.origine)
		if non then return { ok = false, resume = texte(non), duree = "instant" } end
	end
	local premier = not charte and fiche.plan ~= "aeroport" and fiche.plan ~= "formes" and amebots.charte
		and amebots.charte.d_office(bot, vector.round(lieu), tostring(fiche.style or args.style),
			fiche.ambiance or args.style_carnet or args.style or "la sienne", palette)
	local d = lire_chantiers()
	local id = d.suivant
	d.suivant = id + 1
	fiche.rogne = plan.rogne
	fiche.id, fiche.bot, fiche.style, fiche.orientation, fiche.origine, fiche.emprise = id, bot, fiche.style or args.style,
		prep.orientation, prep.origine, prep.emprise
	fiche.etapes, fiche.etat, fiche.t = #prep.etapes, "en_cours", os.time()
	d.liste[tostring(id)] = fiche
	ecrire_chantiers(d)
	core.log("action", ("[amebots] %s : chantier %d (%s %s %d × %d, %d étapes) en %s"):format(bot, id, fiche.plan,
		tostring(fiche.style), plan.largeur, plan.profondeur, #prep.etapes, core.pos_to_string(prep.origine)))
	local tache = amebots.taches.lancer(bot, "construire_" .. (fiche.plan == "formes" and "formes" or "plan"), prep.etapes,
		function(ok, pourquoi, t)
			local dd = lire_chantiers()
			local c = dd.liste[tostring(id)]
			if c then
				c.etat, c.faites, c.sautees = ok and "fini" or "abandonne", t.faites, t.sautees
				ecrire_chantiers(dd)
			end
			fini(ok, ok and S("chantier @1 fini (@2 blocs, @3 sautés)", id, t.faites, t.sautees) .. sautes(t) or pourquoi)
		end, function(b, objet, n) return M.fournir(b, objet, n, true) end)
	tache.conception, tache.quoi = fiche.conception, ("ton chantier %d, %s %s"):format(id, fiche.plan,
		tostring(fiche.style))
	tache.azimut = ({ sud = 38, est = 128, nord = 218, ouest = 308 })[prep.orientation] -- sa façade, de trois quarts
	return { ok = true, resume = ("chantier %d : %s %s %d × %d, %d étage(s), commencé"):format(id, fiche.plan,
		tostring(fiche.style), plan.largeur, plan.profondeur, fiche.etages) .. (premier
		and (" ; il donne le ton du quartier (charte n° %d) : donner_le_ton pour le changer"):format(premier.id) or ""),
		duree = "tache" }
end
M.lancer_chantier = lancer_chantier
M.batir = lancer_chantier -- outils/place.lua le remplace : la place se trouve et se prépare d'elle-même
function M.plan(nom, params, style) return PLANS[nom].generer(params, style) end
M.reel = function(n) return reel(n) end
M.lisible = function(n) return lisible(n) end

-- Le plan et la palette d'un chantier, refaits d'après sa fiche ; ou nil, raison.
local function refaire(c)
	local plan, palette
	if c.plan == "formes" then
		plan = formes.compiler(c.formes)
	elseif c.plan == "conception" and M.plan_conception then
		plan, palette = M.plan_conception(c)
	elseif PLANS[c.plan] then
		plan = PLANS[c.plan].generer({ largeur = c.largeur, profondeur = c.profondeur, etages = c.etages }, c.style)
	end
	if not plan then return nil, ("pas de chantier n° %d"):format(c.id) end
	if c.style_carnet and M.palette_carnet then palette = M.palette_carnet(c.bot, c.style_carnet) end
	-- l'édifice d'une place : bâti dans l'ambiance du quartier
	palette = palette or c.ambiance and M.palette_ambiance and M.palette_ambiance(c.bot, c.ambiance)
		or palettes.resoudre(c.style, reel, M.scie)
	if not palette then return nil, "style inconnu : " .. tostring(c.style) end
	if c.charte and M.imposer then palette = M.imposer(palette, c.charte) end
	if c.rogne then plan = commun.rogner(plan, unpack(c.rogne)) or plan end
	return plan, palette
end

-- Un chantier coupé (le serveur redémarre chaque nuit, un ordre, une panne) : le plus récent à finir, ou nil. Avant, il
-- restait en ruine : le reprendre était refusé, « la place est prise » (2026-12-31).
local REPRISES, VIEUX = 4, 7 * 86400
function M.a_reprendre(bot)
	local choix
	for _, c in ipairs(M.chantiers()) do
		if c.bot == bot and (c.etat == "en_cours" or c.etat == "abandonne") and (c.reprises or 0) < REPRISES
				and c.origine and (PLANS[c.plan] or c.plan == "formes" or c.plan == "conception")
				and os.time() - (c.t or 0) < VIEUX and amebots.zones.dans_ses_zones_xz(bot, c.origine) then choix = c.id end
	end
	return not amebots.taches.en_cours[bot] and choix or nil
end

function M.reprendre(bot, id, fini)
	local d = lire_chantiers()
	local c = d.liste[tostring(id)]
	if not c or c.bot ~= bot or not c.origine then
		return { ok = false, resume = ("pas de chantier à toi n° %d"):format(id), duree = "instant" }
	end
	c.reprises = (c.reprises or 0) + 1
	ecrire_chantiers(d)
	local plan, palette = refaire(c)
	if not plan then return { ok = false, resume = palette, duree = "instant" } end
	plan.niveau = c.origine.y
	local ax = plan.ancre and plan.ancre.x or (plan.largeur - 1) / 2
	local az = plan.ancre and plan.ancre.z or (plan.profondeur - 1) / 2
	local cx, cz = orienter.tourner(c.orientation, ax, az)
	local fiche = table.copy(c)
	fiche.faites, fiche.sautees = nil, nil
	local r = lancer_chantier(bot, { lieu = { x = c.origine.x + cx, y = c.origine.y, z = c.origine.z + cz },
		orientation = c.orientation, style = c.style }, fini, plan, fiche, palette)
	if r.ok then
		d = lire_chantiers()
		d.liste[tostring(id)].etat = "repris"
		ecrire_chantiers(d)
	end
	return r
end

-- Style du carnet d'Archi (creer_style), s'il est demandé : sa palette, ou un refus s'il n'y est pas.
local function palette_du_carnet(bot, args)
	if not args.style_carnet then return nil end
	local p = M.palette_carnet and M.palette_carnet(bot, args.style_carnet)
	if p then return p end
	return nil, { ok = false, resume = ("pas de style « %s » dans ton carnet"):format(args.style_carnet),
		duree = "instant" }
end

-- Arguments des formes de construire_formes (docs/OUTILS.md §5.2) : coordonnées relatives au lieu, rôles de palette.
local V = { type = "vec", min = -32, max = 32, requis = true }
local MAT = { type = "enum", valeurs = formes.MATERIAUX, requis = true }
local MAT_LIBRE = { type = "enum", valeurs = formes.MATERIAUX }
local OUI_NON = { type = "bool" }
local VARIANTES_FORMES = {
	bloc = { de = V, a = V, materiau = MAT },
	boite = { de = V, a = V, materiau = MAT, creuse = OUI_NON, sol = OUI_NON, plafond = OUI_NON },
	cylindre = { centre = V, rayon = { type = "number", min = 1, max = 12, requis = true },
		hauteur = { type = "number", min = 1, max = 32, requis = true }, materiau = MAT, creux = OUI_NON },
	toit = { de = V, a = V, type = { type = "enum", valeurs = formes.TOITS, requis = true },
		debord = { type = "number", min = 0, max = 2 }, materiau = MAT_LIBRE },
	arche = { de = V, a = V, materiau = MAT },
	colonnes = { de = V, a = V, pas = { type = "number", min = 2, max = 8 }, materiau = MAT },
	fenetres = { mur = { type = "enum", valeurs = formes.FACES, requis = true },
		pas = { type = "number", min = 2, max = 6 }, hauteur = { type = "number", min = 1, max = 3 },
		rangee = { type = "number", min = 1, max = 8 }, materiau = MAT },
	escalier = { de = V, a = V, materiau = MAT },
	motif_sol = { de = V, a = V, motif = { type = "enum", valeurs = formes.MOTIFS, requis = true }, materiau = MAT,
		materiau2 = MAT_LIBRE },
}

-- Outils -----------------------------------------------------------------------------------------------------------
M.liste = { "etudier_terrain", "se_fournir", "terrasser", "construire_plan", "construire_formes", "inspecter_chantier",
	"reprendre_chantier" }

-- Les arbres qui touchent ce rectangle, abattus en entier avant ces étapes (administratrice, 2026-12-28 : « elle les
-- coupe »). Jamais le bois d'un ouvrage : ce qu'un bot a posé n'est pas un arbre. Renvoie les étapes, et leur nombre.
local CIME = 42
function M.apres_les_arbres(bot, r, sol, etapes)
	local a, b = { x = r.x0 - 5, y = sol, z = r.z0 - 5 }, { x = r.x1 + 5, y = sol + CIME + 1, z = r.z1 + 5 }
	local poses, lire = amebots.annulation.poses_dans(a, b), lecteur(a, b)
	local troncs, arbres = terrain.troncs(function(x, y, z)
		return not poses[x .. "," .. y .. "," .. z] and lire(x, y, z) or nil
	end, def_noeud, r, sol, sol + CIME)
	local t = {}
	for _, p in ipairs(troncs) do
		if amebots.zones.zone_de_travail(bot, p) then t[#t + 1] = { op = "creuser", pos = p } end
	end
	for _, e in ipairs(etapes) do t[#t + 1] = e end
	return t, arbres
end

-- Un fait, pour qui s'entête sur un terrain pris : la place libre la plus proche, qu'elle choisisse d'y aller ou non
-- (vrai Groq, 2026-12-28 : Archi ouvrait chantier sur chantier à la base, déjà bâtie). La carte est lue une fois,
-- chaque colonne aussi. Renvoie la fin de la phrase.
local AILLEURS, PAS_AILLEURS = 40, 4
local PENTE_TERRASSABLE = 8 -- elle façonne le terrain (administratrice, 2026-12-28) : une pente n'est pas un obstacle
-- Renvoie { x, y (premier vide), z, pente, niveau (sol où aplanir : autant à creuser qu'à combler), distance }, ou nil.
-- Le plus doux d'abord, puis ce qui s'aplanit ; jamais dans la base, au milieu des lits et des coffres.
function M.chercher_place(bot, lieu, larg, prof)
	local x, y, z = arrondi(lieu.x), arrondi(lieu.y), arrondi(lieu.z)
	local bord = AILLEURS + 17
	local lire = lecteur({ x = x - bord, y = y - 25, z = z - bord }, { x = x + bord, y = y + 25, z = z + bord })
	local colonnes = {}
	local function colonne(cx, cz) -- hauteur du sol, ou faux : pas de sol, de l'eau, une construction
		local k = cx * 65536 + cz
		if colonnes[k] == nil then
			local s = terrain.surface(lire, def_noeud, cx, cz, y + 20, y - 20)
			local dessus = s and def_noeud(lire(cx, s + 1, cz) or "")
			colonnes[k] = s and terrain.naturel(def_noeud(lire(cx, s, cz))) and not terrain.liquide(dessus) and s or false
		end
		return colonnes[k]
	end
	local bases = {}
	for _, zone in pairs(amebots.zones.zones()) do if zone.type == "base" then bases[#bases + 1] = zone end end
	local function libre(cx, cz, pente_max)
		local r = terrain.rectangle(cx, cz, larg, prof)
		for _, b in ipairs(bases) do
			if r.x0 <= b.p2.x and r.x1 >= b.p1.x and r.z0 <= b.p2.z and r.z1 >= b.p1.z then return false end
		end
		local bas, haut, somme, n
		for px = r.x0, r.x1 do for pz = r.z0, r.z1 do
			local s = colonne(px, pz)
			if not s then return false end
			bas, haut = math.min(bas or s, s), math.max(haut or s, s)
			somme, n = (somme or 0) + s, (n or 0) + 1
			if haut - bas > pente_max then return false end
		end end
		local non = amebots.zones.refus_ouverture(amebots.fiches.par_nom[bot], "chantier",
			{ x = r.x0, y = haut - 4, z = r.z0 }, { x = r.x1, y = haut + 27, z = r.z1 })
		if non then return false end
		return haut, haut - bas, arrondi(somme / n)
	end
	for _, pente_max in ipairs({ PENTE_MAX, PENTE_TERRASSABLE }) do
		for d = 0, AILLEURS, PAS_AILLEURS do
			for dx = -d, d, PAS_AILLEURS do for dz = -d, d, PAS_AILLEURS do
				if math.max(math.abs(dx), math.abs(dz)) == d then
					local h, pente, moyen = libre(x + dx, z + dz, pente_max)
					if h then
						return { x = x + dx, y = h + 1, z = z + dz, pente = pente, niveau = moyen,
							distance = arrondi(math.sqrt(dx * dx + dz * dz)) }
					end
				end
			end end
		end
	end
end

local function ailleurs(bot, lieu, larg, prof)
	local p = M.chercher_place(bot, lieu, larg, prof)
	if not p then return (" ; aucune place libre pour %d × %d à moins de %d blocs"):format(larg, prof, AILLEURS) end
	return (" ; la place libre la plus proche pour %d × %d : {x=%d, y=%d, z=%d}, à %d blocs"):format(larg, prof, p.x, p.y,
		p.z, p.distance)
end
-- Qui n'a pas `give` comble avec ce qu'il a : la terre de son sac, et celle qu'il va creuser. Renvoie les étapes qu'il
-- peut faire, et le nombre de trous laissés (les plus hauts).
local function avec_sa_terre(bot, lire, etapes, remblai)
	local terre, t, laisses = amebots.actions.inventaire.photo(bot)[remblai] or 0, {}, 0
	for _, e in ipairs(etapes) do
		if e.op == "creuser" then
			local donne = core.get_node_drops(lire(e.pos.x, e.pos.y, e.pos.z) or "air", "")[1]
			if donne and ItemStack(donne):get_name() == remblai then terre = terre + 1 end
			t[#t + 1] = e
		elseif terre > 0 then
			terre, t[#t + 1] = terre - 1, e
		else
			laisses = laisses + 1
		end
	end
	return t, laisses
end


M.defs = {
	se_fournir = {
		args = { objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 999, requis = true } },
		ligne = "se_fournir(objet, quantite 1–999) — prendre des matériaux",
		executer = function(bot, args)
			-- un identifiant tel quel (nœud d'une palette, même absent de l'inventaire créatif), sinon un nom en clair
			local objet = args.objet
			if not objet:find(":", 1, true) and amebots.savoir then
				local id, err = amebots.savoir().resoudre(objet)
				if not id then return { ok = false, resume = err, duree = "instant" } end
				objet = id
			end
			local ok, r = M.fournir(bot, objet, args.quantite)
			if not ok then return { ok = false, resume = texte(r), duree = "instant" } end
			return { ok = true, resume = ("tu as reçu %d × %s"):format(r,
				amebots.savoir and amebots.savoir().nom(objet) or objet), duree = "instant" }
		end,
	},
	construire_plan = {
		args = {
			plan = { type = "enum", valeurs = noms_plans(), requis = true },
			style = { type = "enum", valeurs = palettes.noms(), requis = true },
			largeur = { type = "number", min = 5, max = 17 }, profondeur = { type = "number", min = 5, max = 13 },
			etages = { type = "number", min = 1, max = 3 },
			lieu = { type = "lieu", requis = true },
			orientation = { type = "enum", valeurs = orienter.ORIENTATIONS },
			style_carnet = { type = "string", max = 24 },
		},
		ligne = "construire_plan(plan, style|style_carnet, largeur 5–17, profondeur 5–13, etages 1–3, lieu, "
			.. "orientation) — bâtiment type",
		executer = function(bot, args, fini)
			local gen = PLANS[args.plan]
			if not gen then
				return { ok = false, resume = texte(S("plan inconnu : @1", tostring(args.plan))), duree = "instant" }
			end
			local plan = gen.generer({ largeur = args.largeur, profondeur = args.profondeur, etages = args.etages },
				args.style)
			local palette, erreur = palette_du_carnet(bot, args)
			if erreur then return erreur end
			return M.batir(bot, args, fini, plan, { plan = args.plan, largeur = plan.largeur,
				profondeur = plan.profondeur, etages = plan.etages, style_carnet = args.style_carnet }, palette)
		end,
	},
	construire_formes = {
		args = {
			formes = { type = "objets", cle = "forme", max = formes.MAX_FORMES, variantes = VARIANTES_FORMES, requis = true },
			style = { type = "enum", valeurs = palettes.noms(), requis = true },
			lieu = { type = "lieu", requis = true },
			orientation = { type = "enum", valeurs = orienter.ORIENTATIONS },
			style_carnet = { type = "string", max = 24 },
		},
		ligne = "construire_formes(formes ≤ 30, style, lieu, orientation) — bâtir librement (bloc, boite, toit…)",
		executer = function(bot, args, fini)
			local plan, err = formes.compiler(args.formes)
			if not plan then return { ok = false, resume = err, duree = "instant" } end
			local palette, erreur = palette_du_carnet(bot, args)
			if erreur then return erreur end
			return M.batir(bot, args, fini, plan, { plan = "formes", formes = args.formes, largeur = plan.largeur,
				profondeur = plan.profondeur, etages = 1, style_carnet = args.style_carnet }, palette)
		end,
	},
	etudier_terrain = {
		args = { lieu = { type = "lieu", requis = true }, largeur = { type = "number", min = 3, max = 32, serrer = true },
			profondeur = { type = "number", min = 3, max = 32, serrer = true } },
		ligne = "etudier_terrain(lieu, largeur, profondeur ≤ 32) — pente, sol, eau, arbres : constructible ?",
		executer = function(bot, args)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			local larg, prof, y = arrondi(args.largeur or 9), arrondi(args.profondeur or 9), arrondi(lieu.y)
			local r = terrain.rectangle(lieu.x, lieu.z, larg, prof)
			if not amebots.presence.dans_territoire({ x = lieu.x, y = y, z = lieu.z }) then
				return { ok = false, resume = texte(S("le chantier sort du territoire")), duree = "instant" }
			end
			local e = terrain.etudier(lecteur({ x = r.x0, y = y - 13, z = r.z0 }, { x = r.x1, y = y + 13, z = r.z1 }),
				def_noeud, r, y)
			if e.manquantes == e.colonnes then
				return { ok = false, resume = texte(S("carte pas chargée là-bas")), duree = "instant" }
			end
			local t, contre = { ("%d × %d"):format(larg, prof) }, {}
			t[#t + 1] = e.pente == 0 and ("plat, sol en y = %d"):format(e.max)
				or ("pente de %d bloc(s), sol entre y = %d et y = %d"):format(e.pente, e.min, e.max)
			t[#t + 1] = "sol : " .. lisible(e.sol)
			local biome = core.get_biome_data and core.get_biome_data(lieu)
			if biome then t[#t + 1] = "biome : " .. (core.get_biome_name(biome.biome) or "?") end
			t[#t + 1] = e.arbres > 0 and ("%d arbre(s) : ton chantier les abat"):format(e.arbres) or "aucun arbre"
			if e.bati > 0 then contre[#contre + 1] = ("déjà bâti sur %d colonne(s)"):format(e.bati) end
			if e.eau > 0 then contre[#contre + 1] = ("de l'eau sur %d colonne(s)"):format(e.eau) end
			if e.manquantes > 0 then contre[#contre + 1] = ("%d colonne(s) sans sol connu"):format(e.manquantes) end
			local refus = refus_rectangle(bot, r, y)
			if refus then contre[#contre + 1] = texte(refus) end
			local raide = e.pente and e.pente > PENTE_MAX
			t[#t + 1] = #contre == 0 and (raide and "constructible une fois aplani : terrasser, puis bâtir"
				or "constructible") or ("pas constructible : " .. table.concat(contre, ", ")
				.. ailleurs(bot, lieu, larg, prof))
			return { ok = true, resume = table.concat(t, " ; "), duree = "instant",
				donnees = { pente = e.pente, sol = e.sol, eau = e.eau, arbres = e.arbres,
					constructible = #contre == 0 and not raide } }
		end,
	},
	terrasser = {
		args = { lieu = { type = "lieu", requis = true }, largeur = { type = "number", min = 3, max = 32, requis = true },
			profondeur = { type = "number", min = 3, max = 32, requis = true },
			niveau = { type = "number", min = -3, max = 3 } },
		ligne = "terrasser(lieu, largeur, profondeur ≤ 32, niveau −3..3) — enlever buissons, arbres, bosses qui gênent ; aplanir",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			local y = arrondi(lieu.y)
			local r = terrain.rectangle(lieu.x, lieu.z, arrondi(args.largeur), arrondi(args.profondeur))
			local refus = refus_rectangle(bot, r, y)
			if refus then return { ok = false, resume = texte(refus), duree = "instant" } end
			local h = terrain.HAUT + 12
			local lire = lecteur({ x = r.x0, y = y - h, z = r.z0 }, { x = r.x1, y = y + h, z = r.z1 })
			-- niveau visé : le sol au lieu demandé, plus ou moins `niveau`
			local s = terrain.surface(lire, def_noeud, arrondi(lieu.x), arrondi(lieu.z), y + 12, y - 12)
			if not s then return { ok = false, resume = texte(S("carte pas chargée là-bas")), duree = "instant" } end
			local cible = args.cible or s + arrondi(args.niveau or 0) -- cible : d'outils/place.lua, jamais du modèle
			local remblai = remblai_de(terrain.etudier(lire, def_noeud, r, s).sol)
			local etapes, stats, ou = terrain.terrasser(lire, def_noeud, r, cible, remblai)
			if not etapes then
				local pourquoi = stats == "carte" and S("carte pas chargée là-bas")
					or S("autre chose que du terrain ici : @1", lisible(ou.nom))
				return { ok = false, resume = texte(pourquoi), duree = "instant" }
			end
			local arbres
			etapes, arbres = M.apres_les_arbres(bot, r, cible, etapes)
			if #etapes == 0 then return { ok = true, resume = "déjà plat à ce niveau : rien à faire", duree = "instant" } end
			if stats.creuses + stats.remblais > VOLUME_TERRASSEMENT then
				return { ok = false, resume = texte(S("trop de terre à remuer (@1 blocs, @2 au plus) : terrasse plus petit",
					stats.creuses + stats.remblais, VOLUME_TERRASSEMENT)), duree = "instant" }
			end
			-- à tous depuis le 2027-01-01 (administratrice : « s'il y a un buisson, ou d'autres blocs gênants, ils peuvent les
			-- enlever ») : sans `give`, on comble avec la terre du sac et du déblai ; jamais chez un collègue
			for _, e in ipairs(etapes) do
				local z = amebots.zones.chez_un_autre(bot, e.pos)
				if z then
					return { ok = false, duree = "instant", resume = ("c'est l'ouvrage d'un collègue (%s) : demande-lui, ou va à côté"):format(
						amebots.fiches.par_nom[z.bot].surnom) }
				end
			end
			local laisses = 0
			if not core.check_player_privs(bot, { give = true }) then
				etapes, laisses = avec_sa_terre(bot, lire, etapes, remblai)
			end
			if amebots.zones.types_du_bot(amebots.fiches.par_nom[bot]).chantier -- sa place est notée
					and amebots.zones.zone_de_travail(bot, { x = r.x0, y = cible, z = r.z0 }).id == 0 then
				local _, non = amebots.zones.reserver(bot, "chantier", r, cible - 8, cible + 39,
					{ x = arrondi(lieu.x), y = cible + 1, z = arrondi(lieu.z) })
				if non then return { ok = false, resume = texte(non), duree = "instant" } end
			end
			for _, e in ipairs(etapes) do
				if not amebots.zones.zone_de_travail(bot, e.pos) then
					return { ok = false, duree = "instant",
						resume = texte(S("le chantier déborde sur la ville : il lui faut une parcelle")) }
				end
			end
			core.log("action", ("[amebots] %s : terrassement en y = %d (%d creusés, %d remblayés) autour de %s"):format(
				bot, cible, stats.creuses, stats.remblais, core.pos_to_string({ x = lieu.x, y = cible, z = lieu.z }, 0)))
			amebots.taches.lancer(bot, "terrasser", etapes, function(ok, pourquoi, t)
				fini(ok, ok and ("terrain aplani en y = %d (%d blocs, %d sautés)"):format(cible, t.faites, t.sautees)
					.. sautes(t) .. (laisses > 0 and (" ; %d trou(s) pas comblés, faute de terre"):format(laisses) or "")
					or pourquoi)
			end, function(b, objet, n) return M.fournir(b, objet, n) end)
			return { ok = true, resume = ("terrassement commencé : %d bloc(s) à creuser, %d à remblayer (%s), sol final "
				.. "en y = %d%s"):format(stats.creuses, stats.remblais, lisible(remblai), cible, arbres > 0
				and (" ; %d arbre(s) à abattre d'abord"):format(arbres) or ""), duree = "tache" }
		end,
	},
	reprendre_chantier = {
		args = { chantier = { type = "number", min = 1, max = 100000, requis = true } },
		ligne = "reprendre_chantier(chantier) — le finir",
		executer = function(bot, args, fini) return M.reprendre(bot, arrondi(args.chantier), fini) end,
	},
	inspecter_chantier = {
		args = { chantier = { type = "number", min = 1, max = 100000, requis = true } },
		ligne = "inspecter_chantier(chantier) — mesurer un bâtiment",
		executer = function(_, args)
			local c = M.chantier(arrondi(args.chantier))
			if not c then
				return { ok = false, resume = ("pas de chantier n° %d"):format(arrondi(args.chantier)), duree = "instant" }
			end
			local plan, palette = refaire(c)
			if not plan then return { ok = false, resume = palette, duree = "instant" } end
			local o, e1, e2 = c.origine, c.emprise[1], c.emprise[2]
			local lire = lecteur({ x = e1.x - 1, y = e1.y - 2, z = e1.z - 1 }, { x = e2.x + 1, y = e2.y + 1, z = e2.z + 1 })
			local function monde(x, y, z)
				local wx, wz = orienter.tourner(c.orientation, x, z)
				return lire(o.x + wx, o.y + y, o.z + wz)
			end
			local m = mesures.mesurer(plan, palette, monde, def_noeud, nom_materiau)
			return { ok = true, resume = ("chantier %d (%s %s, %s) : %s"):format(c.id, c.plan, c.style,
				c.etat == "fini" and "fini" or "pas fini", table.concat(m.phrases, " ; ")), duree = "instant",
				donnees = { faits = m.faits, total = m.total, materiaux = m.materiaux, mur_plat = m.mur_plat,
					debord = m.debord, flottantes = m.flottantes, lumieres = m.lumieres, lumieres_ext = m.lumieres_ext } }
		end,
	},
}

return M
