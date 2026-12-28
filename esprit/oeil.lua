-- L'œil des bots (docs/SPEC.md §4.5 ; demande de l'administratrice du 2026-12-24) : le mod prend une « photo » d'un
-- endroit ou d'un plan (rendu.lua, textures lues sur le disque, jamais d'écriture), un modèle qui sait lire les
-- images la
-- regarde, et le bot reçoit ce qu'il en dit. Un bot dont le modèle voit (« vue: oui » dans sa fiche) regarde lui-même ;
-- les autres se partagent le plus petit modèle qui voit. L'appel passe après toute décision (esprit/generatif.lua) et
-- reste rare (amebots_vue_heure). Ce qui revient est un avis : il ne change aucun garde-fou et ne pose aucun bloc.
local mp = amebots.modpath
local rendu = dofile(mp .. "/rendu.lua")
local decision = dofile(mp .. "/esprit/decision.lua")

local M = { rendu = rendu, travaux = {}, voit = {} } -- voit[modèle] = true | false (constaté auprès d'Ollama)
local LARGEUR, HAUTEUR = 448, 336
local COTE_MAX, HAUT_MAX = 44, 44 -- un morceau de monde plus grand serait illisible sur une si petite image
local FILE_MAX = 6
local OUVRAGE_MIN = 12 -- blocs posés : en dessous, pas de quoi prendre du recul

M.DEFS = {
	vois = { type = "string", max = 240, requis = true },
	bien = { type = "textes", max = 2, long = 90 },
	reprendre = { type = "textes", max = 3, long = 90 },
	note = { type = "number", min = 0, max = 10, requis = true },
	accord = { type = "number", min = 0, max = 10 }, -- avec le quartier d'Archi, s'il y en a un (charte.lua)
}

-- Textures et modèles 3D des mods, trouvés une fois
-- ---------------------------------------------------------------------
local fichiers
local function chercher(nom)
	if not fichiers then
		fichiers = {}
		for _, mod in ipairs(core.get_modnames()) do
			local dossier = core.get_modpath(mod)
			for _, sous in ipairs({ "textures", "models" }) do
				for _, f in ipairs(core.get_dir_list(dossier .. "/" .. sous, false) or {}) do
					if f:find("%.png$") or f:find("%.obj$") then fichiers[f] = fichiers[f] or dossier .. "/" .. sous .. "/" .. f end
				end
			end
		end
	end
	return fichiers[nom]
end

local function lire(nom)
	local chemin = chercher(nom)
	local f = chemin and io.open(chemin, "rb")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end

-- Au démarrage du serveur : la liste des textures de tous les mods, une fois (des milliers de fichiers, disque lent).
function M.prechauffer() chercher("") end

local textures, modeles = {}, {}
local function image(f)
	if textures[f] == nil then
		local brut = lire(f)
		textures[f] = brut and rendu.lire_png(brut, function(z) return core.decompress(z, "deflate") end) or false
	end
	return textures[f] or nil
end

local function texture(nom, tuile)
	local def = core.registered_nodes[nom]
	local t = def and def.tiles and def.tiles[math.min(tuile, #def.tiles)]
	if type(t) == "table" then t = t.name end
	local f = type(t) == "string" and t:match("([%w_%-%.]+%.png)")
	return f and image(f)
end

local MONDE = {
	def = function(nom)
		local d = core.registered_nodes[nom]
		if d and nom:find("^doors:") and not d.tiles then return nil end
		return d
	end,
	texture = texture,
	modele = function(f, echelle)
		if modeles[f] == nil then
			local brut = f:find("%.obj$") and lire(f)
			modeles[f] = brut and rendu.lire_obj(brut, echelle) or false
		end
		return modeles[f] or nil
	end,
}

-- Couleur d'un bloc en deux mots (« brun sombre »), pour les catalogues ; nil si sa texture ne se lit pas.
local couleurs = {}
function M.couleur(nom)
	if couleurs[nom] == nil then
		local c = rendu.moyenne(texture(nom, 1))
		couleurs[nom] = c and rendu.nommer(c) or false
	end
	return couleurs[nom] or nil
end

-- Photos ------------------------------------------------------------------------------------------------------------
-- noeuds : { { x, y, z, nom, param2 } … } ; o : { azimut, hauteur, ciel, monde } (monde : à la place du registre) ;
-- rappel(png), ou rappel(nil, raison).
function M.photographier(noeuds, o, rappel)
	if #noeuds == 0 then return rappel(nil, "rien à voir") end
	if #M.travaux >= FILE_MAX then return rappel(nil, "trop de photos en attente") end
	local co = coroutine.create(function()
		return rendu.photographier(noeuds, o.monde or MONDE, { l = LARGEUR, h = HAUTEUR, azimut = o.azimut,
			hauteur = o.hauteur, ciel = o.ciel, vise = o.vise })
	end)
	M.travaux[#M.travaux + 1] = { co = co, rappel = rappel }
end

-- Une tranche de la photo en cours (appelé à chaque pas par boucle.lua).
function M.pas()
	local t = M.travaux[1]
	if not t then return end
	local ok, r = coroutine.resume(t.co)
	if ok and coroutine.status(t.co) ~= "dead" then return end
	table.remove(M.travaux, 1)
	if not ok then
		core.log("error", "[amebots] photo ratée : " .. tostring(r))
		return t.rappel(nil, "photo ratée")
	end
	t.rappel(core.encode_png(LARGEUR, HAUTEUR, r, 6))
end

-- Ce qu'il y a dans une boîte du monde (lecture seule), sans l'air ni ce que tout entoure. coupe : le dessus de la
-- boîte est tranché net (une pièce ou une galerie vue sans son plafond) ; sa couche du haut est rendue entière.
function M.lire_zone(p1, p2, coupe)
	local a, b = vector.sort(vector.round(p1), vector.round(p2))
	b = { x = math.min(b.x, a.x + COTE_MAX), y = math.min(b.y, a.y + HAUT_MAX), z = math.min(b.z, a.z + COTE_MAX) }
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(vector.subtract(a, 1), vector.add(b, 1))
	local zone, data, p2data = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data(), vm:get_param2_data()
	local air, ignore = core.CONTENT_AIR, core.CONTENT_IGNORE
	local pleins, noms, t = {}, {}, {}
	local function plein(c)
		if c == air or c == ignore then return false end
		if pleins[c] == nil then
			noms[c] = core.get_name_from_content_id(c)
			local d = core.registered_nodes[noms[c]]
			pleins[c] = d ~= nil and (d.drawtype == nil or d.drawtype == "normal")
		end
		return pleins[c]
	end
	local dy, dz = zone.ystride, zone.zstride
	for z = a.z, b.z do for y = a.y, b.y do
		local i = zone:index(a.x, y, z)
		for x = a.x, b.x do
			local c = data[i]
			if c ~= air and c ~= ignore and not (plein(c) and plein(data[i + 1]) and plein(data[i - 1]) and plein(data[i + dy])
						and not (coupe and y == b.y)
					and (y == a.y or plein(data[i - dy])) and plein(data[i + dz]) and plein(data[i - dz])) then
				plein(c)
				t[#t + 1] = { x, y, z, noms[c], p2data[i] }
			end
			i = i + 1
		end
	end end
	return t
end

-- Portrait d'un bot là où il est, à la tombée du jour (soir.lua) : les nœuds autour de lui, lui, et ceux qui sont là.
-- Sous un toit ou sous terre, le plafond est ôté et l'on regarde de plus haut.
local AUTOUR = 13
local function silhouette(fiche, angle)
	local base = amebots.presence.entite.coiffe(fiche)
	local obj = base and lire(base .. ".obj")
	return rendu.personnage(angle, obj and rendu.lire_obj(obj, 0.1))
end

function M.portrait(bot, rappel)
	local corps = amebots.presence.entite
	local obj = corps.objet(bot)
	if not obj then return rappel(nil, "absent") end
	local p = corps.noeud(obj:get_pos())
	local a, b = vector.subtract(p, { x = AUTOUR, y = 4, z = AUTOUR }), vector.add(p, AUTOUR)
	local couvert = false
	for y = p.y + 2, p.y + 8 do
		local d = core.registered_nodes[core.get_node({ x = p.x, y = y, z = p.z }).name]
		local toit = d ~= nil and d.walkable ~= false
		for _, g in ipairs({ "leaves", "tree", "snowy" }) do toit = toit and core.get_item_group(d.name, g) == 0 end
		couvert = couvert or toit
	end
	if couvert then b.y = p.y + 1 end
	local noeuds, pris = M.lire_zone(a, b, couvert), {}
	local function cle(x, y, z) return x .. "," .. y .. "," .. z end
	for _, n in ipairs(noeuds) do pris[cle(n[1], n[2], n[3])] = n[4] ~= "default:snow" or nil end
	local hauteur = couvert and 40 or 13
	local azimut = rendu.point_de_vue(p, hauteur, function(x, y, z) return pris[cle(x, y, z)] end)
	local gens = {}
	for _, f in ipairs(amebots.fiches.liste) do
		local o = corps.objet(f.nom)
		local q = o and corps.noeud(o:get_pos())
		if q and math.abs(q.x - p.x) <= AUTOUR and math.abs(q.z - p.z) <= AUTOUR and q.y >= a.y and q.y <= b.y then
			-- lui, tourné vers nous ; les autres, comme ils sont
			local angle = f.nom == bot and math.rad(200 - azimut) or -o:get_yaw()
			local nom = "amebots:corps:" .. f.surnom
			gens[nom] = { polygones = silhouette(f, angle), peau = f.peau, coiffe = corps.coiffe(f) }
			noeuds[#noeuds + 1] = { q.x, q.y, q.z, nom, 0 }
		end
	end
	local monde = {
		def = function(nom) return gens[nom] and { drawtype = "mesh", mesh = nom } or MONDE.def(nom) end,
		modele = function(f, e) return gens[f] and gens[f].polygones or MONDE.modele(f, e) end,
		texture = function(nom, tuile)
			local g = gens[nom]
			if not g then return texture(nom, tuile) end
			return image(tuile == 2 and g.coiffe and g.coiffe .. ".png" or g.peau)
		end,
	}
	local fond = couvert and (core.get_natural_light({ x = p.x, y = p.y + 1, z = p.z }, 0.5) or 0) == 0
	M.photographier(noeuds, { azimut = azimut, hauteur = hauteur, monde = monde,
		vise = { x = p.x, y = p.y + (couvert and 0.6 or 1.4), z = p.z, rayon = 3.2 },
		ciel = fond and rendu.SOUS_TERRE or rendu.SOIR }, rappel)
end

-- Qui regarde ?
-- --------------------------------------------------------------------------------------------------------
-- Le modèle qui regarde pour ce bot : le sien s'il voit, celui du réglage amebots_oeil, sinon le plus petit modèle de
-- fiche qui voit et qui est prêt. nil : personne ne voit.
function M.modele(bot)
	local cfg, ollama = amebots.cfg, amebots.esprit.ollama
	local function bon(m) return m and m ~= "" and M.voit[m] ~= false and ollama.modele_pret(m) end
	local f = amebots.fiches.par_nom[bot]
	if f and f.vue == "oui" and bon(cfg.modeles[bot]) then return cfg.modeles[bot] end
	if cfg.oeil ~= "" then return bon(cfg.oeil) and cfg.oeil or nil end
	for _, gabarit in ipairs({ "petit", "grand" }) do
		for _, x in ipairs(amebots.fiches.liste) do
			if x.vue == "oui" and x.modele == gabarit and bon(cfg.modeles[x.nom]) then return cfg.modeles[x.nom] end
		end
	end
end

local regards = {} -- [bot] = { t0, n } : regards de l'heure
local function quota(bot)
	local r = regards[bot]
	if not r or os.time() - r.t0 >= 3600 then r = { t0 = os.time(), n = 0 }; regards[bot] = r end
	if r.n >= amebots.cfg.vue_heure then return false end
	r.n = r.n + 1
	return true
end

local PROMPT
local function prompt()
	if not PROMPT then
		local f = io.open(mp .. "/bots/generatif/regard.md")
		PROMPT = f and f:read("*a"):gsub("^%-%-%-.-\n%-%-%-\n", "") or ""
		if f then f:close() end
	end
	return PROMPT
end

-- Regard en clair, pour le bot.
function M.dire(r)
	local t = { r.vois }
	if r.bien and #r.bien > 0 then t[#t + 1] = "bien : " .. table.concat(r.bien, ", ") end
	if r.reprendre and #r.reprendre > 0 then t[#t + 1] = "à reprendre : " .. table.concat(r.reprendre, ", ") end
	return table.concat(t, " ; ") .. (" (%d/10%s)"):format(r.note,
		r.accord and (", accord avec le quartier %d/10"):format(r.accord) or "")
end

-- Le modèle voit-il vraiment ? Demandé une fois à Ollama ; s'il ne le dit pas, on croit la fiche.
local function assurer(bot, suite)
	local m = M.modele(bot)
	if not m then return suite(nil) end
	if M.voit[m] ~= nil then return suite(m) end
	amebots.esprit.ollama.voit(m, function(v)
		M.voit[m] = v ~= false
		if v == false then
			core.log("warning", ("[amebots] %s ne lit pas les images : un autre modèle regardera"):format(m))
			return assurer(bot, suite)
		end
		suite(m)
	end)
end

-- Une image pour Ollama. Le moteur n'écrit pas le remplissage « = » de la base 64, qu'Ollama exige : sept images sur
-- huit étaient refusées (http 400, « illegal base64 data », vrai Ollama, 2026-12-28).
function M.base64(png)
	local s = core.encode_base64(png):gsub("=+$", "")
	return s .. ("="):rep(-#s % 4)
end

-- Fait regarder des nœuds. quoi : ce que c'est censé être (« ta maison, en pierre claire »). rappel(regard), ou
-- rappel(nil, raison). regard : { vois, bien, reprendre, note, accord }. d_office : un recul automatique (quota).
-- o.quartier (facultatif) : la charte de l'endroit, en clair.
function M.regarder(bot, noeuds, o, quoi, rappel, d_office)
	if not amebots.cfg.vue then return rappel(nil, "la vue est coupée") end
	if not quota(bot) then return rappel(nil, d_office and "quota" or "tes yeux se reposent : réessaie dans l'heure") end
	assurer(bot, function(modele)
		if not modele then return rappel(nil, "personne ne voit : aucun modèle présent ne lit les images") end
		M.photographier(noeuds, o, function(png, raison)
			if not png then return rappel(nil, raison) end
			local f = amebots.fiches.par_nom[bot]
			amebots.esprit.generatif.demander(bot, "regard", prompt(), ("Celui qui montre l'image : %s, %s.\nCe que c'est "
				.. "censé être : %s\n%sRéponds par le JSON seul."):format(f.surnom, f.metier, decision.nettoyer(quoi, 300),
				o.quartier and ("Le quartier où c'est bâti : %s\n"):format(decision.nettoyer(o.quartier, 400)) or ""),
				decision.schema_de(M.DEFS), function(ok, contenu)
					if not ok then return rappel(nil, tostring(contenu)) end
					local lu, brut = pcall(core.parse_json, contenu)
					local r, err = decision.valider_args(M.DEFS, lu and brut or nil)
					if not r then return rappel(nil, "regard illisible : " .. tostring(err)) end
					rappel(r)
				end, { images = { M.base64(png) }, modele = modele, num_predict = 300 })
		end)
	end)
end

-- Boîte d'un ouvrage (étapes « placer » d'une tâche), avec un peu de terrain autour ; et le nombre de blocs posés.
local function boite(etapes)
	local a, b, n = nil, nil, 0
	for _, e in ipairs(etapes) do
		if e.op == "placer" and e.nom ~= "default:dirt" then
			n = n + 1
			a = a and { x = math.min(a.x, e.pos.x), y = math.min(a.y, e.pos.y), z = math.min(a.z, e.pos.z) }
				or { x = e.pos.x, y = e.pos.y, z = e.pos.z }
			b = b and { x = math.max(b.x, e.pos.x), y = math.max(b.y, e.pos.y), z = math.max(b.z, e.pos.z) }
				or { x = e.pos.x, y = e.pos.y, z = e.pos.z }
		end
	end
	if not a then return nil, nil, 0 end
	return { x = a.x - 3, y = a.y - 1, z = a.z - 3 }, { x = b.x + 3, y = b.y + 1, z = b.z + 3 }, n
end

-- Prendre du recul après un ouvrage (corps/taches.lua, à la fin de toute tâche réussie). M.apres_regard[tâche] :
-- fonction(bot, regard) d'un outil qui veut en garder trace (la note d'une conception).
M.apres_regard = {}
local SANS_REGARD = { terrasser = true, aider = true, livrer = true }
function M.apres_ouvrage(bot, t)
	if SANS_REGARD[t.nom] then return end
	local a, b, n = boite(t.etapes)
	if n < OUVRAGE_MIN then return end
	local quoi = t.quoi or ("un ouvrage : " .. t.nom:gsub("_", " "))
	local quartier = amebots.charte and amebots.charte.ici({ x = (a.x + b.x) / 2, z = (a.z + b.z) / 2 })
	if not amebots.cfg.vue and not quartier then return end
	M.regarder(bot, M.lire_zone(a, b), { azimut = t.azimut or 38, hauteur = 26,
		quartier = quartier and amebots.charte.dire(quartier) }, quoi, function(r)
		if quartier then amebots.charte.ouvrage(bot, quoi, a, b, r) end -- même si personne ne voit : les blocs se comptent
		if not r then return end
		if M.apres_regard[t.nom] then M.apres_regard[t.nom](bot, r, t) end
		amebots.esprit.memoire.ajouter(bot, ("J'ai pris du recul sur %s : %d/10."):format(quoi:sub(1, 60), r.note))
		amebots.esprit.declencher(bot, 3, ("Tu prends du recul et tu regardes ton travail (%s). Tu vois : %s"):format(quoi,
			M.dire(r)))
	end, true)
end

return M
