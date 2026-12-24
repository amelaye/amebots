-- Outils de la ville (docs/OUTILS.md §4, §5.4 ; docs/SPEC.md §7.5 ; jalon J10b) : concevoir_ville et paver (Archi),
-- ville (tous). Le modèle écrit un programme urbain (appel génératif) ; plans/ville.lua en fait un plan sur le vrai
-- terrain ; ville.lua tient le carnet des parcelles. Fonder ne pose aucun bloc. Paver est un chantier ordinaire :
-- chaque bloc passe par garde.lua, dans la zone de la parcelle.
local mp = amebots.modpath
local orienter = dofile(mp .. "/plans/orienter.lua")
local coupes = dofile(mp .. "/plans/coupes.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local decision = dofile(mp .. "/esprit/decision.lua")
local communs = dofile(mp .. "/outils/communs.lua")
local M = {}
local S = core.get_translator("amebots")
local HAUT = 40        -- relief lu au-dessus et au-dessous du lieu
local BANDE = 16       -- rangées de terrain lues par pas du serveur
local MARGE = 2        -- autour des zones déjà ouvertes

local construction, conception, routes, metiers
function M.init(c, o, r, m) construction, conception, routes, metiers = c, o, r, m return M end

local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function fait(r) return { ok = true, resume = texte(r), duree = "instant" } end

local function lire_prompt()
	local f = io.open(mp .. "/bots/generatif/ville.md")
	if not f then return "" end
	local t = f:read("*a")
	f:close()
	return (t:gsub("^%-%-%-.-\n%-%-%-\n", ""))
end
local PROMPT = lire_prompt()

-- Terrain -------------------------------------------------------------------------------------------------------------
-- Ce qu'est un nœud vu du ciel : « vide » (on voit au travers : air, arbre, neige), « eau », « sol », ou « bati ».
local genres = {}
local function genre(id)
	local g = genres[id]
	if not g then
		local d = core.registered_nodes[core.get_name_from_content_id(id)] or {}
		local gr = d.groups or {}
		if terrain.liquide(d) then g = "eau"
		elseif not d.walkable or d.buildable_to or (gr.tree or 0) > 0 or (gr.leaves or 0) > 0 then g = "vide"
		else g = terrain.naturel(d) and "sol" or "bati" end
		genres[id] = g
	end
	return g
end

-- Le relief d'un carré de `cote` blocs, lu par bandes pour ne pas figer le serveur. rappel(relevé) ; relevé : { y,
-- eau } par colonne (z * cote + x) ; une construction n'est pas du sol.
local function relever(x0, z0, cote, y, rappel)
	local r = { y = {}, eau = {} }
	local function bande(z)
		if z >= cote then return rappel(r) end
		local fin = math.min(cote, z + BANDE) - 1
		local vm = VoxelManip()
		local e1, e2 = vm:read_from_map({ x = x0, y = y - HAUT, z = z0 + z },
			{ x = x0 + cote - 1, y = y + HAUT, z = z0 + fin })
		local zone, data = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data()
		local pas = zone.ystride
		for k = z, fin do
			for x = 0, cote - 1 do
				local i = zone:index(x0 + x, y + HAUT, z0 + k)
				for h = y + HAUT, y - HAUT, -1 do
					local id = data[i]
					local g = id == core.CONTENT_IGNORE and "bati" or genre(id)
					if g ~= "vide" then
						local c = k * cote + x
						if g == "eau" then r.eau[c] = true end
						if g ~= "bati" then r.y[c] = h end
						break
					end
					i = i - pas
				end
			end
		end
		core.after(0, bande, fin + 1)
	end
	bande(0)
end
M.relever = relever

-- Le terrain en mots, pour le modèle : neuf secteurs, hauteurs et eau.
local function decrire(r, cote)
	local t, tiers = {}, math.floor(cote / 3)
	for k = 2, 0, -1 do
		local l = {}
		for i = 0, 2 do
			local s, n, eau, vus = 0, 0, 0, 0
			for x = i * tiers, (i + 1) * tiers - 1, 3 do for z = k * tiers, (k + 1) * tiers - 1, 3 do
				local c = z * cote + x
				vus = vus + 1
				if r.eau[c] then eau = eau + 1 elseif r.y[c] then s, n = s + r.y[c], n + 1 end
			end end
			l[#l + 1] = (n > 0 and "y %d" or "—"):format(n > 0 and s / n or 0) .. (eau > vus / 10
				and (" (eau %d %%)"):format(100 * eau / vus) or "")
		end
		t[#t + 1] = table.concat(l, " | ")
	end
	return "Hauteur moyenne par secteur, le nord en haut :\n" .. table.concat(t, "\n")
end

-- Zones déjà ouvertes dans l'emprise : la ville les contourne.
local function deja_pris(x0, z0)
	local l = {}
	for _, z in pairs(amebots.zones.zones()) do
		if z.type ~= "bois" and z.type ~= "cueillette" then
			l[#l + 1] = { x0 = z.p1.x - x0 - MARGE, z0 = z.p1.z - z0 - MARGE, x1 = z.p2.x - x0 + MARGE,
				z1 = z.p2.z - z0 + MARGE }
		end
	end
	return function(a, b, c, d)
		local q = { x0 = a, z0 = b, x1 = c, z1 = d }
		for _, p in ipairs(l) do if amebots.ville.plans.touche(p, q) then return true end end
		return false
	end
end

M.deja_pris = deja_pris

-- Y va-t-on à pied depuis la base ? Deux bots seulement volent : les autres n'habiteraient jamais une ville perchée, ou
-- trop loin (constaté au J10b, scénario `ville` : Sillon et sa parcelle, quarante blocs plus haut). Un essai par pas du
-- serveur, du milieu vers les bords. rappel(vrai ou nil).
local ESSAIS = { { 0.5, 0.5 }, { 0.5, 0.2 }, { 0.2, 0.5 }, { 0.5, 0.8 }, { 0.8, 0.5 }, { 0.2, 0.2 }, { 0.8, 0.8 },
	{ 0.2, 0.8 }, { 0.8, 0.2 } }
local function a_pied(bot, r, x0, z0, cote, rappel)
	local depart = amebots.presence.place_base(bot) or amebots.presence.centre()
	local function essayer(i)
		if not ESSAIS[i] then return rappel(nil) end
		local x, z = math.floor(cote * ESSAIS[i][1]), math.floor(cote * ESSAIS[i][2])
		local y = r.y[z * cote + x]
		if not y then return essayer(i + 1) end
		local but = { x = x0 + x, y = y + 1, z = z0 + z }
		amebots.deplacement.eveiller(depart, but, "marche", function()
			if amebots.deplacement.chemin(bot, depart, but, "marche") then return rappel(true) end
			core.after(0, essayer, i + 1)
		end)
	end
	essayer(1)
end

-- Fonder --------------------------------------------------------------------------------------------------------------
-- Matériaux de la voirie. Les rues : asphalte, marquages, trottoirs et lampadaires de streets, comme les routes
-- d'Archi (outils/routes.lua) ; le modèle n'en décide pas. La place : son pavage et sa bordure. Sans le mod streets :
-- de la pierre.
local DEFAUT = { chaussee = { "default:cobble" }, trottoir = { "default:stone_block", "default:stonebrick" },
	poteau = { "default:fence_junglewood", "default:fence_wood" }, lampe = { "default:meselamp" },
	lanterne = { "default:meselamp" }, pavage = { "default:stone_block", "default:stonebrick" },
	bordure = { "default:stonebrick" }, haie = { "default:bush_leaves", "default:leaves" }, remblai = { "default:dirt" },
	gazon = { "default:dirt_with_grass", "default:dirt" } }
function M.palette(materiaux)
	local p, vraies = {}, routes.palette()
	for role in pairs(routes.plans.PALETTE) do p[role] = rawget(vraies, role) end
	p.remblai = nil
	for _, role in ipairs({ "pavage", "bordure" }) do
		p[role] = materiaux[role] and construction.reel(materiaux[role]) or nil
	end
	for role, l in pairs(DEFAUT) do for _, n in ipairs(l) do p[role] = p[role] or construction.reel(n) end end
	for _, role in ipairs({ "axe", "rive", "bande" }) do p[role] = p[role] or p.chaussee end
	p.coude, p.bras, p.motif = p.coude or p.poteau, p.bras or p.poteau, p.bordure
	return coupes.palette(p, construction.reel, construction.scie)
end

-- Le ton de chaque quartier (charte.lua) : clôtures, lumières et pied des murs de l'ambiance choisie. Chaque quartier
-- a la sienne, même sans style dit : sinon celle du voisin le couvrirait, sous un autre nom.
local function chartes(bot, v)
	if not amebots.cfg.charte then return end
	for q, quartier in ipairs(v.quartiers) do
		local style = quartier.style or v.quartiers[1].style
		local ambiance = style and conception.ambiance(bot, style) or "medieval"
		local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
		for _, p in ipairs(v.parcelles) do
			if p.quartier == q and p.fonction ~= "rue" then
				x0, z0, x1, z1 = math.min(x0, p.x0), math.min(z0, p.z0), math.max(x1, p.x1), math.max(z1, p.z1)
			end
		end
		if x1 > x0 then
			local m = amebots.charte.extraire(conception.palette_de(bot, ambiance), "abords")
			m.chemin = v.materiaux.pavage or m.chemin
			amebots.charte.poser({ nom = quartier.nom, x = math.floor((x0 + x1) / 2), z = math.floor((z0 + z1) / 2),
				rayon = math.ceil(math.max(x1 - x0, z1 - z0) / 2), ambiance = ambiance, partage = "abords",
				intention = quartier.ambiance or "", bot = bot, materiaux = m, t = os.time() })
		end
	end
end

-- Le plan se calcule par morceaux de 20 ms : d'un coup, un serveur chargé le sentirait passer. rappel(plan ou nil,
-- raison).
local TRANCHE = 20000
local function compiler_doucement(prog, t, rappel)
	t.souffler = coroutine.yield
	local co = coroutine.create(function() return amebots.ville.plans.compiler(prog, t) end)
	local function pas()
		local debut = core.get_us_time()
		repeat
			local ok, plan, raison = coroutine.resume(co)
			if not ok then -- jamais un serveur arrêté pour un programme bizarre du modèle
				core.log("error", "[amebots] plan de ville : " .. debug.traceback(co, tostring(plan)))
				return rappel(nil, "ce programme ne se dessine pas : essaie plus simple")
			end
			if coroutine.status(co) == "dead" then return rappel(plan, raison) end
		until core.get_us_time() - debut > TRANCHE
		core.after(0, pas)
	end
	pas()
end

local function annoncer(v)
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= v.bot and amebots.presence.entite.objet(f.nom) then
			local suite = amebots.ville.invitation(f.nom)
			amebots.esprit.declencher(f.nom, 3, ("VILLE : %s fonde « %s ». %s"):format(
				amebots.fiches.par_nom[v.bot].surnom, v.nom, suite or "Rien pour ton métier pour l'instant."))
		end
	end
end

local function concevoir_ville(bot, args, fini, ctx)
	local cfg = amebots.cfg
	if amebots.ville.courante() then return refus("il y a déjà une ville : finis-la d'abord (ville voir)") end
	if not cfg.ville and ((ctx or {}).meta or {}).statut ~= "ADMIN" then
		return refus("pas de ville sans que la Reine le demande")
	end
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return refus(raison) end
	lieu = vector.round(lieu)
	local cote, t = math.min(math.floor(args.cote), cfg.ville_cote_max), cfg.territoire
	-- centrée sur le lieu ; au bord du territoire, elle se pousse vers l'intérieur
	local x0 = math.max(t.x1 + 1, math.min(t.x2 - cote, lieu.x - math.floor(cote / 2)))
	local z0 = math.max(t.z1 + 1, math.min(t.z2 - cote, lieu.z - math.floor(cote / 2)))
	local fiche = amebots.fiches.par_nom[bot]
	local p1, p2 = amebots.ville.boite(x0, z0, cote, lieu.y - 20, lieu.y + 20)
	local non = amebots.zones.refus_ouverture(fiche, "ville", p1, p2)
	if non then return refus(non) end
	local gen = amebots.ville.plans
	local fondee, lance = false, amebots.esprit.generation(bot)
	-- un arrêt, même suivi d'une reprise, annule la ville demandée avant : elle ne naît pas des minutes plus tard
	local function toujours() return amebots.etat.actif(amebots.e, bot) and amebots.esprit.generation(bot) == lance end
	local function terrain_lu(r)
		if not toujours() then return fini(false, S("interrompu")) end
		local cat = conception.du_jour(args.brief, 7)
		local mat = { toits = {} }
		for i = 1, #cat.toits, math.max(1, math.floor(#cat.toits / 14)) do mat.toits[#mat.toits + 1] = cat.toits[i] end
		local ambiances, siennes = conception.ambiances(bot)
		local defs = gen.defs(mat, ambiances, amebots.ville.choix())
		local la = {}
		for _, f in ipairs(amebots.fiches.liste) do
			if amebots.presence.entite.objet(f.nom) then la[#la + 1] = ("%s (%s)"):format(f.surnom, f.metier) end
		end
		local blocs = { "# Brief\n" .. decision.nettoyer(args.brief, 300),
			"# Emprise\n" .. ("%d × %d blocs"):format(cote, cote), "# Le terrain\n" .. decrire(r, cote),
			"# L'équipe présente\n" .. table.concat(la, ", ") }
		if #siennes > 0 then blocs[#blocs + 1] = "# Tes ambiances\n" .. table.concat(siennes, ", ") end
		blocs[#blocs + 1] = "Réponds par le programme JSON seul."
		local systeme = PROMPT .. "\n\n# Matériaux de la place (identifiants à recopier tels quels)\npavage, bordure : "
			.. conception.en_clair(mat.toits)
		amebots.esprit.generatif.demander(bot, "ville", systeme, table.concat(blocs, "\n\n"), decision.schema_de(defs),
			function(ok, contenu)
				if fondee then return end
				if not ok then return fini(false, "ville impossible : " .. texte(contenu)) end
				local lu, brut = pcall(core.parse_json, contenu)
				local prog, err = decision.valider_args(gen.defs(mat, ambiances), lu and brut or nil)
				if not prog then return fini(false, "programme refusé : " .. tostring(err)) end
				prog = gen.possible(prog, amebots.ville.choix())
				prog.nom = amebots.carnet.propre(prog.nom, 40)
				if prog.nom == "" then return fini(false, "il faut un nom à la ville") end
				for _, q in ipairs(prog.quartiers) do
					q.nom, q.ambiance = amebots.carnet.propre(q.nom, 30), amebots.carnet.propre(q.ambiance or "", 160)
					for _, p in ipairs(q.parcelles) do p.style = p.style and amebots.carnet.propre(p.style, 24) end
				end
				prog.caractere = amebots.carnet.propre(prog.caractere, 200)
				compiler_doucement(prog, { cote = cote, sol = function(x, z) return r.y[z * cote + x] end,
					eau = function(x, z) return r.eau[z * cote + x] end, pris = deja_pris(x0, z0),
					dues = amebots.ville.dues() }, function(plan, pourquoi)
				if fondee or not toujours() then return end
				if not plan then return fini(false, "« " .. prog.nom .. " » : " .. pourquoi) end
				local pris = deja_pris(x0, z0) -- une zone a pu s'ouvrir pendant que la ville se dessinait
				for _, p in ipairs(plan.parcelles) do
					if pris(p.x0, p.z0, p.x1, p.z1) then
						return fini(false, "quelqu'un vient d'ouvrir une zone sur le tracé : recommence, elle sera contournée")
					end
				end
				local retirees, remarques = #plan.retirees, plan.remarques
				local v, non2 = amebots.ville.fonder(bot, gen.poser(plan, x0, z0), prog.materiaux_place or {})
				if not v then return fini(false, texte(non2)) end
				fondee = true
				chartes(bot, v)
				annoncer(v)
				local premiere = amebots.ville.libres(v, fiche)[1]
				fini(true, ("« %s » est fondée : %d parcelles, %d rues, une place%s%s. Commence par %s : ville(prendre, %d)")
					:format(v.nom, #v.parcelles, #v.rues, retirees > 0 and (" ; %d parcelle(s) ne tenaient pas"):format(retirees)
					or "", remarques[1] and " ; " .. remarques[1] or "", amebots.ville.dire(premiere), premiere.id))
				end)
			end)
	end
	local a, b = { x = x0, y = lieu.y - HAUT, z = z0 }, { x = x0 + cote - 1, y = lieu.y + HAUT, z = z0 + cote - 1 }
	core.emerge_area(a, b, function(_, _, reste)
		if reste > 0 then return end
		relever(x0, z0, cote, lieu.y, function(r)
			a_pied(bot, r, x0, z0, cote, function(oui)
				if oui then return terrain_lu(r) end
				fini(false, "on n'y va pas à pied depuis la base (trop loin, trop haut, ou de l'eau) : tes compagnons ne "
					.. "volent pas, choisis plus près ou plus doux")
			end)
		end)
	end)
	return { ok = true, resume = "tu arpentes le terrain et tu dessines ta ville (plusieurs minutes)", duree = "tache" }
end

-- Paver ---------------------------------------------------------------------------------------------------------------
-- Ce que ce bot a déjà posé là : un trottoir d'une rue voisine, une borne se reprennent ; jamais le bloc d'un autre.
local function les_siens(bot, a, b)
	local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
	return amebots.annulation.siens(bot, a, b, cle)
end

-- Étapes d'une rue ou de la place : comme une route (outils/routes.lua).
local function etapes_voirie(bot, v, p)
	local noeud = routes.noeud_de(M.palette(v.materiaux))
	local r, plan
	if p.fonction == "rue" then
		local rue = v.rues[p.rue]
		r = { axe = rue.axe, c = rue.c, u0 = rue.u0, demi = amebots.ville.plans.RUES[rue.type].demi, niveaux = rue.niveaux }
		plan = routes.plans.compiler(rue.niveaux, amebots.ville.plans.RUES[rue.type], rue.croix, rue.bouts)
		-- les poteaux des feux et leurs boîtiers, sous la chaussée ; Treuil montera les feux (outils/equipements.lua)
		if v.feux and routes.feux.disponible() then
			for _, n in ipairs(amebots.ville.plans.poteaux(v.rues, p.rue)) do plan.noeuds[#plan.noeuds + 1] = n end
		end
	else
		local demi = (p.x1 - p.x0) / 2
		r = { axe = "z", c = p.x0 + demi, u0 = p.z0 - 1, demi = demi, niveaux = {} }
		for s = 1, p.z1 - p.z0 + 1 do r.niveaux[s] = p.niveau end
		plan = amebots.ville.plans.paver_place(demi, M.creux(p))
		for _, n in ipairs(plan.noeuds) do n[2] = n[2] + p.niveau end
		for _, n in ipairs(plan.vides) do n[2] = n[2] + p.niveau end
	end
	core.load_area({ x = p.x0, y = p.bas - 20, z = p.z0 }, { x = p.x1, y = p.haut + 24, z = p.z1 })
	local sol, non = routes.profil(r, #r.niveaux, math.floor((p.bas + p.haut) / 2))
	if not sol then return nil, non end
	local a, b = { x = p.x0, y = p.bas - 12, z = p.z0 }, { x = p.x1, y = p.haut + 16, z = p.z1 }
	return routes.etapes_de(r, plan, sol, nil, noeud, les_siens(bot, a, b))
end

-- L'édifice du milieu : un des plans connus, à la mesure de la place.
local function edifice(p)
	local cote = p.x1 - p.x0 + 1
	return construction.plan(p.centre, { largeur = cote >= 25 and 9 or cote >= 17 and 7 or 5, profondeur = cote >= 17
		and 9 or 7, etages = 3 }, "medieval")
end
function M.creux(p)
	local e = edifice(p).emprise
	local pl = math.max(e.x1 - e.x0, e.z1 - e.z0) + 1
	return math.min((p.x1 - p.x0) / 2 - 1, math.ceil((pl - 1) / 2))
end

local function batir_centre(bot, v, p, fini)
	local plan = edifice(p)
	plan.niveau = p.niveau + 1
	-- l'emprise au milieu de la place, façade vers la rue
	local place = { x0 = p.x0, z0 = p.z0, x1 = p.x1, z1 = p.z1 }
	local e = plan.emprise
	local ax = plan.ancre and plan.ancre.x or (plan.largeur - 1) / 2
	local az = plan.ancre and plan.ancre.z or (plan.profondeur - 1) / 2
	local dx, dz = orienter.tourner("sud", ax - (e.x0 + e.x1) / 2, az - (e.z0 + e.z1) / 2)
	local lieu = { x = (place.x0 + place.x1) / 2 + dx, y = p.niveau + 1, z = (place.z0 + place.z1) / 2 + dz }
	local style = v.quartiers[1].style
	local ambiance = style and conception.ambiance(bot, style) or "medieval"
	local palette = conception.palette_de(bot, ambiance)
	local r = construction.lancer_chantier(bot, { lieu = lieu, orientation = "sud", style = "medieval" }, fini, plan,
		{ plan = p.centre, style = p.centre, ambiance = ambiance,
			largeur = plan.largeur, profondeur = plan.profondeur, etages = plan.etages,
			parcelle = p.id, ville = v.id }, palette)
	if r.ok then return end
	-- pas de place pour lui : le milieu est pavé comme le reste, jamais un trou de terre au cœur de la ville
	local pal, demi, creux, etapes = M.palette(v.materiaux), (p.x1 - p.x0) / 2, M.creux(p), {}
	for x = p.x0 + demi - creux, p.x0 + demi + creux do for z = p.z0 + demi - creux, p.z0 + demi + creux do
		etapes[#etapes + 1] = { op = "placer", pos = { x = x, y = p.niveau, z = z }, nom = pal.pavage }
	end end
	amebots.taches.lancer(bot, "paver", construction.ranger(etapes), function(ok, raison) fini(ok, raison) end,
		function(b, objet, n) return construction.fournir(b, objet, n, true) end)
end

local function paver(bot, args, fini)
	local p, v = amebots.ville.parcelle(args.parcelle)
	if not p or p.etat ~= "prise" or p.bot ~= bot then return refus("tu ne tiens pas cette parcelle : ville(prendre)") end
	if p.fonction ~= "rue" and p.fonction ~= "place" then
		return refus(("ce n'est pas à paver : %s. %s"):format(amebots.ville.dire(p), amebots.ville.comment(p)))
	end
	local function finir(ok, raison)
		if not ok then return fini(false, raison) end
		p.pave = true
		local bien = amebots.ville.terminer(bot, p.id)
		local suite = bien and amebots.ville.invitation(bot)
		fini(true, ("%s : c'est pavé, parcelle %d finie%s"):format(amebots.ville.dire(p), p.id,
			suite and ". " .. suite or ""))
	end
	local function au_milieu() batir_centre(bot, v, p, finir) end
	if p.dalle then -- reprise : le sol est fait, l'édifice non ; repaver le démolirait
		core.after(0, au_milieu)
		return { ok = true, resume = "le sol est fait : tu reprends l'édifice du milieu", duree = "tache" }
	end
	local etapes, non = etapes_voirie(bot, v, p)
	if not etapes then return refus(non) end
	local t = amebots.taches.lancer(bot, "paver", etapes, function(ok, raison, t)
		if not ok then return finir(false, raison) end
		-- une pluie d'étapes sautées n'est pas une rue
		if t.sautees > math.max(4, 0.05 * #etapes) then
			return finir(false, ("%d blocs n'ont pas pu être posés (%s) : recommence"):format(t.sautees, texte(t.derniere)))
		end
		if p.fonction ~= "place" then return finir(true) end
		p.dalle = true
		amebots.ville.sauver()
		core.after(0, au_milieu)
	end, function(b, objet, n) return construction.fournir(b, objet, n, true) end)
	t.quoi = ("%s, dans ta ville"):format(amebots.ville.dire(p))
	return { ok = true, resume = ("%s : %d gestes, tu commences"):format(amebots.ville.dire(p), #etapes), duree = "tache" }
end

-- Vérifier qu'une parcelle est finie (ville.terminer) --------------------------------------------------------------
local function dedans(p, pos, marge)
	marge = marge or 0
	return pos.x >= p.x0 - marge and pos.x <= p.x1 + marge and pos.z >= p.z0 - marge and pos.z <= p.z1 + marge
end
local V = amebots.ville.VERIFIER

function V.chantier(bot, p)
	local autre
	for _, c in ipairs(construction.chantiers()) do
		local a, b = c.emprise and c.emprise[1], c.emprise and c.emprise[2]
		if a and c.bot == bot and dedans(p, a, 1) and dedans(p, b, 1) then
			if c.etat == "fini" then return true end
			autre = c.id
		end
	end
	return nil, autre and ("le chantier %d n'est pas fini"):format(autre) or "rien n'y est encore bâti"
end

function V.atelier(bot, p)
	local n = #amebots.machines.dans({ x = p.x0, y = p.niveau - 10, z = p.z0 },
		{ x = p.x1, y = p.niveau + 40, z = p.z1 }, bot)
	if n > 0 then return true end
	return nil, "aucune machine n'y tourne encore"
end

-- Un champ interrompu est au carnet de Sillon comme un autre : ses cases doivent être labourées, ou en eau.
local function laboure(f)
	local n, bonnes = 0, 0
	core.load_area({ x = f.r.x0, y = f.y, z = f.r.z0 }, { x = f.r.x1, y = f.y, z = f.r.z1 })
	for x = f.r.x0, f.r.x1 do for z = f.r.z0, f.r.z1 do
		local nom = core.get_node({ x = x, y = f.y, z = z }).name
		n = n + 1
		if core.get_item_group(nom, "soil") >= 2 or core.get_item_group(nom, "water") > 0 then bonnes = bonnes + 1 end
	end end
	return bonnes >= 0.75 * n, bonnes, n
end

function V.ferme(bot, p)
	local manque = "ni champ ni enclos ici pour l'instant"
	for _, quoi in ipairs({ "champs", "enclos" }) do
		for _, f in ipairs(metiers.ferme.fiches(bot, quoi)) do
			if dedans(p, { x = f.r.x0, z = f.r.z0 }) and dedans(p, { x = f.r.x1, z = f.r.z1 }) then
				if quoi == "enclos" then return true end
				local bon, faites, n = laboure(f)
				if bon then return true end
				manque = ("le champ n° %d n'est pas fini : %d cases sur %d"):format(f.id, faites, n)
			end
		end
	end
	return nil, manque
end

local DESCENTE = 8
function V.mine(bot, p)
	local c = metiers.mine.chemin(bot)
	local fond = c and c.chemin[#c.chemin]
	if c and dedans(p, c.entree) and c.entree.y - fond.y >= DESCENTE then return true end
	return nil, ("il faut un escalier qui descend de %d blocs au moins"):format(DESCENTE)
end

function V.couloir(bot, p)
	for _, l in ipairs(amebots.voie.lignes(bot)) do
		for _, g in ipairs(amebots.voie.plan(l).gares) do
			local r = amebots.voie.plan(l).rails[g.a]
			if r and dedans(p, r, 4) then
				local _, manque = amebots.voie.verifier(l)
				if not manque then return true end
				return nil, ("la voie de « %s » n'est pas finie"):format(l.nom)
			end
		end
	end
	return nil, "aucune de tes lignes ne part d'ici"
end

function V.telesiege(bot, p)
	for _, l in ipairs(amebots.telesiege.lignes(bot)) do
		local plan = amebots.telesiege.plan(l)
		if dedans(p, plan.montee, 4) or dedans(p, plan.arrivee, 4) then
			if amebots.telesiege.boucle(l).ferme then return true end
			return nil, ("le câble de « %s » n'est pas bouclé"):format(l.nom)
		end
	end
	return nil, "aucun de tes télésièges ne passe ici"
end

-- L'outil commun ------------------------------------------------------------------------------------------------------
local function voir(bot)
	local v = amebots.ville.courante()
	local fiche = amebots.fiches.par_nom[bot]
	local faites, n = amebots.ville.compter(v)
	local t = { ("%s : %s"):format(v.nom, v.caractere), ("%d/%d parcelles finies%s"):format(faites, n,
		v.etat == "suspendue" and ", suspendue par la Reine" or "") }
	for _, p in ipairs(amebots.ville.tenues(v, bot)) do
		t[#t + 1] = ("tu tiens %s : %s"):format(amebots.ville.decrire(p, v), amebots.ville.comment(p))
	end
	local l, libres = amebots.ville.libres(v, fiche), {}
	for i = 1, math.min(5, #l) do libres[i] = amebots.ville.decrire(l[i], v) end
	t[#t + 1] = #l > 0 and ("libres pour toi : " .. table.concat(libres, " ; ") .. (#l > 5 and (" ; et %d autres"):format(
		#l - 5) or "")) or "rien de libre pour ton métier"
	for _, f in ipairs(amebots.fiches.liste) do
		local siennes = f.nom ~= bot and amebots.ville.tenues(v, f.nom) or {}
		if siennes[1] then t[#t + 1] = ("%s travaille à la parcelle %d"):format(f.surnom, siennes[1].id) end
	end
	return fait(table.concat(t, ". "))
end

local function ville(bot, args)
	amebots.ville.menage()
	if args.operation == "voir" then return voir(bot) end
	if not args.parcelle then return refus("quelle parcelle ? (ville voir les donne)") end
	local id = args.parcelle
	if args.operation == "prendre" then
		local p, non = amebots.ville.prendre(bot, id)
		if not p then return refus(non) end
		local _, v = amebots.ville.parcelle(id)
		local type, relief = amebots.ville.type_de(p), ""
		local pente = (p.haut or 0) - (p.bas or 0)
		if type == "chantier" and p.fonction ~= "place" and pente > 4 then
			-- toute la parcelle : plus petit, le talus resterait sous les abords du bâtiment (constaté au J10b)
			relief = (" Le terrain est en pente (%d blocs), d'abord : terrasser(parcelle:%d, largeur %d, profondeur %d).")
				:format(pente, p.id, p.x1 - p.x0 + 1, p.z1 - p.z0 + 1)
		elseif type ~= "chantier" and type ~= "route" then -- Archi, elle, déblaie en bâtissant
			if type ~= "mine" and pente > 2 then
				relief = (" Le terrain est en pente (%d blocs) : si ça te gêne, commande à Archi de l'aplanir."):format(pente)
			end
			local a, b = { x = p.x0, y = p.bas, z = p.z0 }, { x = p.x1, y = p.haut + 3, z = p.z1 }
			core.load_area(a, b)
			if #core.find_nodes_in_area(a, b, { "group:tree" }) > 0 then
				relief = relief .. " Des arbres y poussent : abattre d'abord, au même lieu."
			end
		end
		return fait(("à toi : %s, repère « parcelle:%d ».%s Pour la bâtir : %s. Finie : ville(terminer, %d)"):format(
			amebots.ville.decrire(p, v), p.id, relief, amebots.ville.comment(p), p.id))
	elseif args.operation == "rendre" then
		local p, non = amebots.ville.rendre(bot, id)
		if not p then return refus(non) end
		return fait(("la parcelle %d est rendue%s"):format(p.id, p.entame and " ; elle est commencée, toi seul peux la "
			.. "reprendre" or ""))
	end
	local p, v = amebots.ville.terminer(bot, id)
	if not p then return refus(v) end
	local faites, n = amebots.ville.compter(v)
	local suite = amebots.ville.invitation(bot)
	return fait(("parcelle %d finie, bravo : %s en est à %d/%d. %s"):format(p.id, v.nom, faites, n, suite
		or "Rien d'autre pour toi ici"))
end

local PARCELLE = { type = "number", min = 1, max = 200 }
M.liste = { "ville" }
M.defs = { ville = {
	args = { operation = { type = "enum", valeurs = { "voir", "prendre", "terminer", "rendre" }, requis = true },
		parcelle = PARCELLE },
	ligne = "ville(operation voir|prendre|terminer|rendre, parcelle) — tes parcelles en ville",
	executer = ville,
} }
function M.disponible() return amebots.ville.courante() ~= nil end

M.fonder = { liste = { "concevoir_ville" } }
M.fonder.defs = { concevoir_ville = {
	args = { brief = { type = "string", max = 300, requis = true }, lieu = { type = "lieu", requis = true },
		cote = { type = "number", min = 48, max = 128, requis = true } },
	ligne = "concevoir_ville(brief, lieu, cote 48–128) — fonder votre ville : rues, place, parcelles (long)",
	executer = concevoir_ville,
} }
function M.fonder.disponible() return not M.disponible() and conception.disponible() end

M.voirie = { liste = { "paver" } }
M.voirie.defs = { paver = { args = { parcelle = { type = "number", min = 1, max = 200, requis = true } },
	ligne = "paver(parcelle) — bâtir une rue ou la place de ta ville", executer = paver } }
M.voirie.disponible = M.disponible

return M
