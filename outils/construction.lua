-- Outils de construction d'Archi (docs/OUTILS.md §5 ; skill build-design) — jalon J6 : se_fournir, construire_plan.
-- Le modèle choisit un plan, un style, des dimensions bornées, un lieu et une orientation ; le Lua génère le bâtiment
-- (plans/), le pose sur le terrain (fondations jusqu'au sol, terrain naturel déblayé), vérifie d'avance tout le
-- chantier (zones du bot, territoire, humains), puis construit bloc à bloc par une tâche (corps/taches.lua) : chaque
-- bloc passe par les garde-fous, le journal d'annulation et la sentinelle. Rien n'est posé d'un coup.
local mp = amebots.modpath
local palettes = dofile(mp .. "/palettes.lua")
local orienter = dofile(mp .. "/plans/orienter.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = { palettes = palettes }
local S = core.get_translator("amebots")
local PLANS = { maison = dofile(mp .. "/plans/maison.lua") }
local FOURNITURES_HEURE = 4000 -- objets reçus par heure au plus (SPEC §10.6 : plafond horaire)
local PENTE_MAX = 4            -- écart de hauteur du terrain sous le bâtiment, au-delà : terrasser d'abord
local NORMALE_AVANT = { x = 0, z = -1 } -- façade avant du repère local (plans/)

local function texte(s) return core.get_translated_string("fr", s or "") end

local function noms_plans()
	local t = {}
	for n in pairs(PLANS) do t[#t + 1] = n end
	table.sort(t)
	return t
end

-- Fournitures --------------------------------------------------------------------------------------------------------
local recus = {} -- [bot] = { t0, n } : compte horaire

-- Donne au bot `quantite` × `objet` (privilège give vérifié à l'usage, liste noire des garde-fous, plafond horaire).
-- Les fournitures sont comptées à part (amebots.stockage « fournitures ») : jamais livrables (SPEC §10.6).
function M.fournir(bot, objet, quantite)
	local def = core.registered_items[objet]
	if not def or objet == "" then return false, S("objet inconnu : @1", objet) end
	if not core.check_player_privs(bot, { give = true }) then return false, S("tu n'as pas le droit de te fournir") end
	if amebots.garde.en_liste_noire(objet) then return false, S("interdit : @1", objet) end
	quantite = math.max(1, math.min(quantite or def.stack_max or 99, def.stack_max or 99))
	local now = os.time()
	local r = recus[bot]
	if not r or now - r.t0 >= 3600 then r = { t0 = now, n = 0 }; recus[bot] = r end
	if r.n + quantite > FOURNITURES_HEURE then return false, S("assez de fournitures pour cette heure") end
	local inv = amebots.actions.inventaire.get(bot)
	local reste = inv:add_item("main", ItemStack(objet .. " " .. quantite))
	local donne = quantite - reste:get_count()
	if donne == 0 then return false, S("ton sac est plein") end
	r.n = r.n + donne
	local lu = amebots.stockage:get_string("fournitures")
	local f = lu ~= "" and core.parse_json(lu) or {}
	f[bot] = f[bot] or {}
	f[bot][objet] = (f[bot][objet] or 0) + donne
	amebots.stockage:set_string("fournitures", core.write_json(f))
	amebots.actions.inventaire.sauver(bot)
	return true, donne
end

-- Chantiers ----------------------------------------------------------------------------------------------------------
local function lire_chantiers()
	local lu = amebots.stockage:get_string("chantiers")
	local d = lu ~= "" and core.parse_json(lu) or {}
	d.suivant, d.liste = d.suivant or 1, d.liste or {}
	return d
end

local function ecrire_chantiers(d) amebots.stockage:set_string("chantiers", core.write_json(d)) end

function M.chantier(id) return lire_chantiers().liste[tostring(id)] end

-- Surface du terrain d'une colonne (premier nœud praticable sous y_haut, arbres et plantes ignorés), ou nil (pas de
-- sol, ou carte pas générée).
local function surface(x, z, y_haut, y_bas)
	for y = y_haut, y_bas, -1 do
		local n = core.get_node_or_nil({ x = x, y = y, z = z })
		if not n then return nil end
		local def = core.registered_nodes[n.name] or {}
		local g = def.groups or {}
		if def.walkable and (g.tree or 0) == 0 and (g.leaves or 0) == 0 then return y end
	end
end

-- Prépare un bâtiment : génère, oriente, pose sur le terrain. Renvoie { etapes, origine, y0, emprise, plan } ou nil,
-- raison. Logique séparée de l'exécution : le chantier entier est vérifié avant le premier bloc.
function M.preparer(bot, args, lieu)
	local gen = PLANS[args.plan]
	if not gen then return nil, S("plan inconnu : @1", tostring(args.plan)) end
	local palette, remplaces = palettes.resoudre(args.style, function(n) return core.registered_items[n] ~= nil end)
	if not palette then return nil, remplaces end
	for _, r in ipairs(remplaces) do
		core.log("action", ("[amebots] palette %s : %s remplacé par %s"):format(r.style, r.role, r.noeud))
	end
	local orientation = args.orientation or "sud"
	local plan = gen.generer({ largeur = args.largeur, profondeur = args.profondeur, etages = args.etages }, args.style)
	-- le centre des murs vient sur le lieu demandé
	local cx, cz = orienter.tourner(orientation, (plan.largeur - 1) / 2, (plan.profondeur - 1) / 2)
	local ox, oz = math.floor(lieu.x - cx + 0.5), math.floor(lieu.z - cz + 0.5)
	-- d'abord l'emprise (abords compris) : dans ses zones et dans le territoire, sinon rien n'est regardé
	local e = plan.emprise
	local xs, zs = {}, {}
	for _, c in ipairs({ { e.x0, e.z0 }, { e.x1, e.z0 }, { e.x0, e.z1 }, { e.x1, e.z1 } }) do
		local wx, wz = orienter.tourner(orientation, c[1], c[2])
		local p = { x = ox + wx, y = lieu.y, z = oz + wz }
		if not amebots.presence.dans_territoire(p) then return nil, S("le chantier sort du territoire") end
		if not amebots.zones.dans_ses_zones_xz(bot, p) then return nil, S("le chantier sort de tes zones de travail") end
		xs[#xs + 1], zs[#zs + 1] = p.x, p.z
	end
	core.load_area({ x = math.min(unpack(xs)), y = lieu.y - 8, z = math.min(unpack(zs)) },
		{ x = math.max(unpack(xs)), y = lieu.y + plan.hauteur + 8, z = math.max(unpack(zs)) })
	-- terrain sous les murs : le bâtiment repose sur le plus haut, les fondations descendent jusqu'au sol
	local hauts, bas = {}, math.huge
	local y0
	for lx = 0, plan.largeur - 1 do
		for lz = 0, plan.profondeur - 1 do
			local wx, wz = orienter.tourner(orientation, lx, lz)
			local s = surface(ox + wx, oz + wz, lieu.y + 8, lieu.y - 8)
			if not s then return nil, S("pas de sol sous le bâtiment (à 8 blocs du lieu), ou carte pas encore générée") end
			hauts[lx .. "," .. lz] = s
			y0 = math.max(y0 or s, s)
			bas = math.min(bas, s)
		end
	end
	if y0 - bas > PENTE_MAX then return nil, S("terrain trop en pente (@1 blocs) : terrasser d'abord", y0 - bas) end
	y0 = y0 + 1
	local noeuds, err = orienter.compiler(plan, palette, { x = ox, y = y0, z = oz }, orientation)
	if not noeuds then return nil, err end
	-- fondations : sous le pourtour, du sol au soubassement
	local fondations = {}
	for lx = 0, plan.largeur - 1 do
		for lz = 0, plan.profondeur - 1 do
			if lx == 0 or lz == 0 or lx == plan.largeur - 1 or lz == plan.profondeur - 1 then
				local wx, wz = orienter.tourner(orientation, lx, lz)
				for y = hauts[lx .. "," .. lz] + 1, y0 - 1 do
					fondations[#fondations + 1] = { op = "placer", pos = { x = ox + wx, y = y, z = oz + wz },
						nom = palette.base }
				end
			end
		end
	end
	-- tout le chantier dans ses zones, dans le territoire, loin des humains (garde.lua revérifie chaque bloc)
	local min, max = { x = math.huge, y = math.huge, z = math.huge }, { x = -math.huge, y = -math.huge, z = -math.huge }
	local occupe = {}
	for _, n in ipairs(noeuds) do
		local p = n.pos
		if not amebots.presence.dans_territoire(p) then return nil, S("le chantier sort du territoire") end
		if not amebots.zones.zone_de_travail(bot, p) then return nil, S("le chantier sort de tes zones de travail") end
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
		for lx = 1, plan.largeur - 2 do
			for lz = 1, plan.profondeur - 2 do
				local wx, wz = orienter.tourner(orientation, lx, lz)
				local p = { x = ox + wx, y = y, z = oz + wz }
				local n = core.get_node_or_nil(p)
				if n and n.name ~= "air" and not occupe[core.pos_to_string(p)] and amebots.taches.naturel(n.name) then
					deblai[#deblai + 1] = { op = "creuser", pos = p }
				end
			end
		end
	end
	-- étapes : déblai, fondations, puis le plan de bas en haut ; la porte se pose de dehors, face à la façade
	local nx, nz = orienter.tourner(orientation, NORMALE_AVANT.x, NORMALE_AVANT.z)
	local etapes = {}
	for _, d in ipairs(deblai) do etapes[#etapes + 1] = d end
	for _, f in ipairs(fondations) do etapes[#etapes + 1] = f end
	for _, n in ipairs(noeuds) do
		local etape = { op = "placer", pos = n.pos, nom = n.nom, param2 = n.param2 }
		if n.role == "porte" then etape.depuis = { x = n.pos.x + 2 * nx, y = y0, z = n.pos.z + 2 * nz } end
		etapes[#etapes + 1] = etape
	end
	return { etapes = etapes, origine = { x = ox, y = y0, z = oz }, y0 = y0, emprise = { min, max }, plan = plan,
		orientation = orientation }
end

-- Outils -----------------------------------------------------------------------------------------------------------
M.liste = { "se_fournir", "construire_plan" }

M.defs = {
	se_fournir = {
		args = { objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 999, requis = true } },
		ligne = "se_fournir(objet « mod:nom », quantite 1–999) — prendre des matériaux dans tes fournitures",
		executer = function(bot, args)
			local ok, r = M.fournir(bot, args.objet, args.quantite)
			if not ok then return { ok = false, resume = texte(r), duree = "instant" } end
			return { ok = true, resume = ("tu as reçu %d × %s"):format(r, args.objet), duree = "instant" }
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
		},
		ligne = "construire_plan(plan, style, largeur 5–17, profondeur 5–13, etages 1–3, lieu, orientation de la "
			.. "façade) — bâtir un bâtiment dans ton chantier",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			local prep, err = M.preparer(bot, args, lieu)
			if not prep then return { ok = false, resume = texte(err), duree = "instant" } end
			local d = lire_chantiers()
			local id = d.suivant
			d.suivant = id + 1
			local p = prep.plan
			d.liste[tostring(id)] = { id = id, bot = bot, plan = args.plan, style = args.style, largeur = p.largeur,
				profondeur = p.profondeur, etages = p.etages, orientation = prep.orientation, origine = prep.origine,
				emprise = prep.emprise, etapes = #prep.etapes, etat = "en_cours", t = os.time() }
			ecrire_chantiers(d)
			core.log("action", ("[amebots] %s : chantier %d (%s %s %d × %d, %d étapes) en %s"):format(bot, id, args.plan,
				args.style, p.largeur, p.profondeur, #prep.etapes, core.pos_to_string(prep.origine)))
			amebots.taches.lancer(bot, "construire_plan", prep.etapes, function(ok, pourquoi, t)
				local dd = lire_chantiers()
				local c = dd.liste[tostring(id)]
				if c then
					c.etat, c.faites, c.sautees = ok and "fini" or "abandonne", t.faites, t.sautees
					ecrire_chantiers(dd)
				end
				fini(ok, ok and S("chantier @1 fini (@2 blocs, @3 sautés)", id, t.faites, t.sautees) or pourquoi)
			end, function(b, objet) return M.fournir(b, objet) end)
			return { ok = true, resume = ("chantier %d : %s %s %d × %d, %d étage(s), commencé"):format(id, args.plan,
				args.style, p.largeur, p.profondeur, p.etages), duree = "tache" }
		end,
	},
}

return M
