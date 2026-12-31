-- Outils communs disponibles (docs/OUTILS.md §4). Jalon J4 : attendre, aller, rentrer, inventaire, observer ; les
-- autres arrivent avec leur jalon. Seuls les outils écrits ici entrent dans l'énumération du schéma et dans le
-- catalogue du prompt : le modèle ne peut demander que ce qui existe.
-- Chaque outil : args (définitions, esprit/decision.lua), ligne (catalogue), executer(bot, args, fini, ctx) -> résultat
-- { ok, resume, duree = "instant" | "tache" | "attente" } ; une tâche appelle fini(ok, resume) à la fin.
-- ctx.meta : contexte du déclencheur (statut de qui a parlé) — noter_consigne n'obéit qu'à l'administratrice.
local M = {}
local S = core.get_translator("amebots")

local aides = amebots.aides
local texte = aides.texte

local pos_bot = amebots.aides.pieds

-- Lieu désigné par le modèle (docs/OUTILS.md §3) : « ici », « base », un repère, un bot, ou {x, y, z}. Jamais un
-- joueur : un humain n'est jamais une cible.
function M.lieu(bot, cible)
	if type(cible) == "table" then
		if math.max(math.abs(cible.x), math.abs(cible.y), math.abs(cible.z)) > 30927 then return nil, S("hors du monde") end
		return cible
	end
	local c = amebots.normaliser(cible)
	if c == "ici" then return pos_bot(bot) end
	if c == "base" then -- « la base du bot » (docs/OUTILS.md §3) : sa place, là où il apparaît et revient
		local p = amebots.presence.place_base(bot)
		if p then return p end
	end
	local en_ville = amebots.ville.lieu(c)
	if en_ville then return en_ville end
	local reperes = amebots.zones.reperes()
	for nom, p in pairs(reperes) do
		if amebots.normaliser(nom) == c then return p end
	end
	if c == "base" then return amebots.presence.centre() end -- sans repère « base » : amebots_base
	local f = amebots.trouver(cible)
	if f then
		local p = pos_bot(f.nom)
		return p and { x = p.x + 1, y = p.y, z = p.z } or nil, S("@1 n'est pas là", f.surnom)
	end
	return nil, S("lieu inconnu : @1", cible)
end

-- Une station ou une gare qui tomberait dans la zone d'un autre, ou à la base, se met au bord, dans l'axe de la ligne :
-- « de la base à la mine » veut dire de l'une à l'autre, pas au milieu des lits. p, dir : la station et le sens où la
-- pousser ; place : ce qu'elle occupe derrière, devant et de chaque côté. Renvoie la place, et le décalage ; ou nil.
local ECART_MAX = 64
function M.hors_des_autres(bot, p, dir, place)
	local lx, lz = math.abs(dir.z) * place.cote, math.abs(dir.x) * place.cote
	for k = 0, ECART_MAX do
		local q = { x = p.x + k * dir.x, y = p.y, z = p.z + k * dir.z }
		local x1, x2 = q.x - place.derriere * dir.x, q.x + place.devant * dir.x
		local z1, z2 = q.z - place.derriere * dir.z, q.z + place.devant * dir.z
		local a = { x = math.min(x1, x2) - lx, y = p.y - 8, z = math.min(z1, z2) - lz }
		local b = { x = math.max(x1, x2) + lx, y = p.y + 16, z = math.max(z1, z2) + lz }
		local libre = true
		for _, z in pairs(amebots.zones.zones()) do
			if z.type == "ville" then -- on passe par sa propre parcelle, et là où il n'y a rien
				if amebots.ville.gene(z, bot, a, b) then libre = false end
			elseif (z.bot ~= bot or z.type == "base") and z.type ~= "bois" and not z.parcelle
					and amebots.zones.chevauche(a, b, z.p1, z.p2) then
				libre = false
			end
		end
		if libre then return q, k end
	end
end
M.ECART_MAX = ECART_MAX

-- La direction franche qui mène de a vers b.
function M.sens(a, b)
	if math.abs(b.x - a.x) >= math.abs(b.z - a.z) then return { x = b.x > a.x and 1 or -1, y = 0, z = 0 } end
	return { x = 0, y = 0, z = b.z > a.z and 1 or -1 }
end

M.liste = { "attendre", "aller", "rentrer", "suivre", "inventaire", "jeter", "coffre", "observer", "regarder",
	"ouvrir_zone",
	"fermer_zone",
	"equiper", "utiliser", "noter_consigne", "demander_validation" }

-- Types de zone qu'un bot ouvre avec ouvrir_zone (la base est celle de l'administratrice, les autres naissent de leur
-- propre outil : tracer_ligne, amenager_aeroport…) ; ceux de son métier, si sa fiche est donnée.
local OUVRABLES = { "atelier", "chantier", "cueillette", "ferme", "mine" }
local function types_ouvrables(fiche)
	if not fiche then return OUVRABLES end
	local t, siens = {}, amebots.zones.types_du_bot(fiche)
	for _, n in ipairs(OUVRABLES) do if siens[n] then t[#t + 1] = n end end
	return t
end

-- Ce qui se fait dans chaque type de zone : un fait, à lui de choisir (vrai Ollama, 2026-12-28 : Sillon rouvrait sa
-- zone de cueillette sans jamais cueillir).
local SERVENT = {
	atelier = { "poser_machine", "concevoir_installation" },
	chantier = { "concevoir_batiment", "construire_plan" },
	cueillette = { "cueillir" },
	ferme = { "amenager_champ", "semer", "construire_enclos", "cueillir" },
	mine = { "descendre", "prospecter", "creuser_galerie", "extraire_filon" },
}
local function y_servent(fiche, type)
	local t, defs = {}, amebots.esprit.outils(fiche).defs
	for _, nom in ipairs(SERVENT[type] or {}) do if defs[nom] then t[#t + 1] = nom end end
	return #t > 0 and " ; tes outils qui y servent : " .. table.concat(t, ", ") or ""
end

-- Objet du sac désigné par son identifiant ou son nom en jeu (exact, sinon un morceau unique), ou nil, raison.
function M.dans_le_sac(liste, texte_objet)
	local t = tostring(texte_objet or ""):trim()
	local ids, vus = {}, {}
	for _, p in ipairs(liste) do
		local n = p:get_name()
		if not p:is_empty() and not vus[n] then vus[n] = true; ids[#ids + 1] = n end
	end
	table.sort(ids)
	if vus[t] then return t end
	local function nom(n) return amebots.savoir and amebots.savoir().nom(n) or n end
	local q = amebots.normaliser(t)
	local exacts, partiels = {}, {}
	for _, n in ipairs(ids) do
		local v = amebots.normaliser(nom(n))
		if v == q then exacts[#exacts + 1] = n elseif q ~= "" and v:find(q, 1, true) then partiels[#partiels + 1] = n end
	end
	local choix = #exacts > 0 and exacts or partiels
	if #choix == 1 then return choix[1] end
	if #choix == 0 then return nil, ("tu n'as pas « %s » dans ton sac"):format(t) end
	local l = {}
	for i = 1, math.min(5, #choix) do l[i] = ("%s (%s)"):format(nom(choix[i]), choix[i]) end
	return nil, "lequel ? " .. table.concat(l, ", ")
end

local refus, nom_de = aides.refus, aides.nom_de

local function liste_en_clair(compte, max)
	local l = {}
	for n, k in pairs(compte) do l[#l + 1] = { n = n, k = k } end
	table.sort(l, function(a, b)
		if a.k ~= b.k then return a.k > b.k end
		return a.n < b.n
	end)
	local t = {}
	for i = 1, math.min(max, #l) do t[i] = ("%d × %s"):format(l[i].k, nom_de(l[i].n)) end
	return table.concat(t, ", ") .. (#l > max and (", et %d autres"):format(#l - max) or "")
end

-- Une case libre près de la place du bot à la base, sur aucune place d'un autre ; ou nil, raison.
function M.pres_de_sa_place(bot)
	local place = amebots.presence.place_base(bot)
	if not place then return nil, "ta base n'est pas prête" end
	local autres = {}
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot then autres[#autres + 1] = amebots.presence.place_base(f.nom) end
	end
	return amebots.four.emplacement(place, function(q) return core.get_node(q).name end,
		function(n) -- ni dans l'eau, ni dans la lave
			local d = core.registered_nodes[n] or {}
			return d.buildable_to == true and (d.liquidtype or "none") == "none"
		end, function(n) return (core.registered_nodes[n] or {}).walkable == true end, autres)
end

-- Où poser l'entrepôt : un coffre du sac, à la base, près de la place du bot, sur aucune place d'un autre.
local function place_du_coffre(bot)
	local objet
	for _, o in ipairs(amebots.coffre.OBJETS) do objet = objet or (amebots.actions.inventaire.case_de(bot, o) and o) end
	if not objet then return nil, "il n'y a pas encore d'entrepôt : il te faut un coffre à poser à la base" end
	local pos, raison = M.pres_de_sa_place(bot)
	if raison then return nil, raison end
	if not pos then return nil, "pas de place pour un coffre à ta base" end
	return pos, objet
end

-- Trajet à l'entrepôt, puis dépôt ou retrait de n × id (outils `coffre` et `livrer`) ; déposer : id peut être une
-- liste, { [id] = n }. fini(ok, raison, nombre, déposés { [id] = nombre }).
function M.au_coffre(bot, sens, id, n, fini)
	local coffre, pos = amebots.coffre, amebots.coffre.position()
	local etapes, depots, premier = {}, type(id) == "table" and id or { [id] = n }, nil
	if not pos then
		if sens ~= "deposer" then return refus("il n'y a pas encore d'entrepôt") end
		local objet
		pos, objet = place_du_coffre(bot)
		if not pos then return refus(objet) end
		depots[objet] = nil
		if not next(depots) then return refus("c'est le coffre à poser : dépose autre chose") end
		etapes[1], premier = { op = "placer", pos = pos, nom = objet, param2 = 0 }, pos
	end
	if sens == "deposer" then
		local e, raison = coffre.depot(bot, depots, premier)
		if not e then return refus(raison) end
		etapes[#etapes + 1] = e
	else -- un coffre après l'autre, jusqu'au compte
		for _, c in ipairs(coffre.tous()) do
			local la = math.min(n, coffre.contenu(c.pos)[id] or 0)
			if la > 0 then
				local depuis = coffre.poste(c.pos)
				if not depuis then return refus(S("on ne peut pas s'approcher de l'entrepôt")) end
				etapes[#etapes + 1] = { op = "coffre", pos = c.pos, depuis = depuis, faire = coffre.etape, sens = sens,
					nom = id, n = la }
				n = n - la
			end
		end
	end
	local lance = amebots.esprit.generation(bot)
	amebots.esprit.mine.sortir(bot, function() -- du fond de sa mine, par l'escalier
		if amebots.esprit.generation(bot) ~= lance then return fini(false, S("interrompu"), 0) end
		local tache = amebots.taches.lancer(bot, "coffre", etapes, function(ok, raison, t)
			local fait = t and t.deplaces or 0
			if fait > 0 then return fini(true, nil, fait, t.faits) end
			fini(false, texte(tostring(raison or (t and t.derniere) or "rien n'a bougé")) or ok, 0)
		end)
		tache.depots, tache.faits = depots, {}
	end, pos)
	return { ok = true, resume = "tu vas à l'entrepôt", duree = "tache" }
end

local FOURNITURES = "ce sont tes fournitures (ou ce que tu en as fait) : elles servent à bâtir, pas aux autres"

-- Objet du sac qu'il a le droit de mettre en commun, ou nil, raison.
function M.a_partager(bot, objet)
	local inv = amebots.actions.inventaire
	local id, err = M.dans_le_sac(inv.get(bot):get_list("main"), objet)
	if id and inv.est_fourniture(bot, id) then return nil, FOURNITURES end
	return id, err
end

-- Ce qu'il range quand il dépose tout : ce qu'il a gagné ; il garde ses outils, ses torches, de quoi manger, un peu de
-- pavé contre la lave, et ce qu'un collègue lui a remis. Renvoie { [id] = nombre }.
local GARDE = { ["default:torch"] = math.huge, ["default:cobble"] = 40 }
local PORTIONS = 5
local function tout_ranger(bot)
	local inv, t, portions = amebots.actions.inventaire, {}, PORTIONS
	local ids = {}
	for id in pairs(inv.photo(bot)) do ids[#ids + 1] = id end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local n = inv.propres(bot, id) - (GARDE[id] or 0)
		if core.registered_tools[id] or id:find("^digtron:") or inv.est_fourniture(bot, id) then n = 0 end
		if n > 0 and amebots.sante.soin_de(id) then
			local gardees = math.min(n, portions)
			n, portions = n - gardees, portions - gardees
		end
		if n > 0 then t[id] = n end
	end
	return t
end

-- Ce qu'il y a, rayon par rayon.
local function voir_rayons()
	local coffre, par, l = amebots.coffre, {}, {}
	for _, c in ipairs(coffre.tous()) do
		local r = par[c.rayon] or { n = 0, contenu = {} }
		r.n = r.n + 1
		for id, k in pairs(coffre.contenu(c.pos)) do r.contenu[id] = (r.contenu[id] or 0) + k end
		par[c.rayon] = r
	end
	for _, nom in ipairs(coffre.RAYONS) do
		local r = par[nom]
		if r then
			l[#l + 1] = ("%s%s : %s"):format(coffre.NOMS[nom], r.n > 1 and (" (%d coffres)"):format(r.n) or "",
				next(r.contenu) and liste_en_clair(r.contenu, 6) or "rien")
		end
	end
	return "à l'entrepôt, " .. table.concat(l, " ; ")
end

function M.coffre(bot, args, fini)
	local contenu = amebots.coffre.contenu()
	if args.operation == "voir" then
		if not amebots.coffre.position() then
			return { ok = true, resume = "il n'y a pas encore d'entrepôt", duree = "instant" }
		end
		return { ok = true, duree = "instant", resume = voir_rayons() }
	end
	local tout = args.objet == nil or args.objet:trim() == "" or amebots.normaliser(args.objet):trim():find("^tout") ~= nil
	if tout and args.operation == "deposer" then
		local depots = tout_ranger(bot)
		if not next(depots) then return refus("rien à ranger : tu gardes tes outils, tes torches et de quoi manger") end
		return M.au_coffre(bot, "deposer", depots, nil, function(ok, raison, _, faits)
			if not ok then return fini(false, raison) end
			local ids = {}
			for id in pairs(faits) do ids[#ids + 1] = id end
			table.sort(ids)
			for _, id in ipairs(ids) do if faits[id] > 0 then amebots.collab.depot(bot, id, faits[id]) end end
			fini(true, "rangé à l'entrepôt : " .. liste_en_clair(faits, 6))
		end)
	end
	if tout then return refus("quel objet ?") end
	local n = math.floor(args.quantite or 999)
	if args.operation == "deposer" then
		local id, err = M.a_partager(bot, args.objet)
		if not id then return refus(err) end
		return M.au_coffre(bot, "deposer", id, n, function(ok, raison, fait)
			if not ok then return fini(false, raison) end
			local c = amebots.collab.depot(bot, id, fait)
			fini(true, ("%d × %s déposé(s) à l'entrepôt%s"):format(fait, nom_de(id),
				c and (", pour la commande n° %d"):format(c.id) or ""))
		end)
	end
	if not amebots.coffre.position() then return refus("il n'y a pas encore d'entrepôt") end
	local id = amebots.savoir().resoudre(args.objet)
	if not id or not contenu[id] then
		return refus(("pas de « %s » à l'entrepôt ; il y a : %s"):format(args.objet, next(contenu)
			and liste_en_clair(contenu, 8) or "rien"))
	end
	-- ce qu'un collègue a commandé et qui l'attend là n'est pas à prendre
	local libre = contenu[id] - amebots.collab.reserve_pour_autrui(id, bot)
	if libre <= 0 then return refus("c'est livré pour un collègue qui l'a commandé : passe ta propre commande") end
	return M.au_coffre(bot, "prendre", id, math.min(n, libre), function(ok, raison, fait)
		if not ok then return fini(false, raison) end
		amebots.collab.retrait(bot, id, fait)
		amebots.actions.inventaire.noter_commun(bot, id, fait)
		fini(true, ("%d × %s pris à l'entrepôt"):format(fait, nom_de(id)))
	end)
end

-- Ses zones ouvertes : « 2 (ferme de 6 × 8), 6 (cueillette de 8 × 12) ».
function M.ses_zones(bot)
	local l = {}
	for _, z in pairs(amebots.zones.zones()) do if z.bot == bot and z.type ~= "base" then l[#l + 1] = z end end
	table.sort(l, function(a, b) return a.id < b.id end)
	for i, z in ipairs(l) do
		l[i] = ("%d (%s de %d × %d)"):format(z.id, z.type, z.p2.x - z.p1.x + 1, z.p2.z - z.p1.z + 1)
	end
	return table.concat(l, ", ")
end

M.defs = {
	attendre = {
		args = { secondes = { type = "number", min = 5, max = 600, serrer = true, requis = true },
			raison = { type = "string", max = 120 } },
		ligne = "attendre(secondes 5–600, raison) — ne rien faire",
		executer = function(_, args)
			return { ok = true, resume = ("tu attends %d s"):format(args.secondes), duree = "attente",
				secondes = args.secondes }
		end,
	},
	aller = {
		args = { cible = { type = "lieu", requis = true } },
		ligne = "aller(cible) — aller à un repère, la base, un bot, ou {x,y,z} de tes zones",
		executer = function(bot, args, fini)
			local pos, raison = M.lieu(bot, args.cible)
			if not pos then return { ok = false, resume = texte(raison), duree = "instant" } end
			local ici = pos_bot(bot)
			if ici and math.abs(ici.x - pos.x) <= 1 and math.abs(ici.z - pos.z) <= 1 and math.abs(ici.y - pos.y) <= 2 then
				return { ok = true, resume = "tu y es déjà", duree = "instant" } -- pas de tâche : pas de relance sans fin
			end
			local f = amebots.fiches.par_nom[bot]
			local mode = (table.concat(f.deplacement, ","):find("vol", 1, true) or amebots.objets.vole(bot)) and "vol"
				or "marche"
			local depl = amebots.deplacement
			if amebots.esprit.mine.au_fond(bot, pos) then -- par l'escalier d'abord ; un arrêt entre-temps annule le départ
				local lance = amebots.esprit.generation(bot)
				amebots.esprit.mine.sortir(bot, function()
					if amebots.esprit.generation(bot) ~= lance then return fini(false, S("interrompu")) end
					local ok, r = depl.aller(bot, pos, mode, fini)
					if not ok then fini(false, r) end
				end, pos)
				return { ok = true, resume = "tu remontes, puis tu y vas", duree = "tache" }
			end
			if ici and depl.loin(ici, pos) then -- la carte d'abord ; un arrêt entre-temps annule le départ
				local lance = amebots.esprit.generation(bot)
				depl.eveiller(ici, pos, mode, function()
					if amebots.esprit.generation(bot) ~= lance then return fini(false, S("interrompu")) end
					local ok, r = depl.aller(bot, pos, mode, fini)
					if not ok then fini(false, r) end
				end)
				return { ok = true, resume = "en route", duree = "tache" }
			end
			local ok, r = depl.aller(bot, pos, mode, fini)
			if not ok then return { ok = false, resume = texte(r), duree = "instant" } end
			return { ok = true, resume = "en route", duree = "tache" }
		end,
	},
	-- Suivre, ou venir : celui qui le demande, jamais un autre (administratrice, 2026-12-30). ctx.meta : qui a parlé, ou à
	-- qui est l'ordre qu'il finit.
	suivre = {
		args = {},
		ligne = "suivre() — la Reine le demande",
		executer = function(bot, _, fini, ctx)
			local meta = ctx and ctx.meta or {}
			local qui = meta.statut and meta.statut ~= "BOT" and meta.interlocuteur or meta.demandeur
			if not qui then return { ok = false, resume = "personne ne t'a demandé de venir", duree = "instant" } end
			local ok, raison = amebots.suite.partir(bot, qui, function(bien, pourquoi)
				fini(bien, bien and "tu es arrivé avec qui tu suivais ; ici, ouvre une zone si tu as à faire" or pourquoi)
			end)
			if not ok then return { ok = false, resume = texte(raison), duree = "instant" } end
			return { ok = true, resume = "tu y vas", duree = "tache" }
		end,
	},
	rentrer = {
		args = {},
		ligne = "rentrer() — retourner à la base",
		executer = function(bot, _, fini)
			if amebots.voyage.rentrer(bot) then return { ok = true, resume = "te voilà de retour à la base",
				duree = "instant" } end
			return M.defs.aller.executer(bot, { cible = "base" }, fini)
		end,
	},
	inventaire = {
		args = {},
		ligne = "inventaire() — voir ce que tu portes",
		executer = function(bot)
			local t = {}
			for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
				if not pile:is_empty() then
					local def = core.registered_items[pile:get_name()] or {}
					local nom = texte(def.description or pile:get_name()):gsub("\n.*", "")
					t[#t + 1] = ("%s ×%d"):format(nom, pile:get_count())
				end
			end
			return { ok = true, resume = #t > 0 and table.concat(t, ", ") or "rien", duree = "instant" }
		end,
	},
	-- Jeter : l'objet est détruit, comme dans la poubelle d'unified_inventory. Jamais posé au sol : un joueur pourrait
	-- le ramasser, et Archi « donnerait » ainsi ses fournitures (interdit, SPEC §10.6). Quand et quoi jeter : au
	-- modèle de le décider (demande de l'administratrice, 2026-12-21) ; l'état lui montre le remplissage du sac.
	jeter = {
		args = { objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 9999 } },
		ligne = "jeter(objet, quantite) — détruire ce qui encombre ton sac",
		executer = function(bot, args)
			local inv = amebots.actions.inventaire.get(bot)
			local liste = inv:get_list("main")
			local id, err = M.dans_le_sac(liste, args.objet)
			if not id then return { ok = false, resume = err, duree = "instant" } end
			-- la roche se remonte (administratrice, 2026-12-31) ; elle ne se jette que si l'entrepôt n'en veut plus
			if amebots.fiches.par_nom[bot].metier == "mineur" and table.indexof({ "roche", "minerais" },
					amebots.coffre.rayon_de(id)) > 0 and amebots.coffre.accepte(bot, id) then
				return { ok = false, resume = "la roche et les minerais ne se jettent pas : coffre(deposer) sans objet "
					.. "remonte et range tout à l'entrepôt", duree = "instant" }
			end
			local reste, jete = args.quantite or math.huge, 0
			for i, p in ipairs(liste) do
				if reste <= 0 then break end
				if p:get_name() == id then
					local n = math.min(p:get_count(), reste)
					p:take_item(n)
					inv:set_stack("main", i, p)
					reste, jete = reste - n, jete + n
				end
			end
			amebots.actions.inventaire.sauver(bot)
			local nom = amebots.savoir and amebots.savoir().nom(id) or id
			core.log("action", ("[amebots] %s jette %d × %s"):format(bot, jete, id))
			return { ok = true, resume = ("tu as jeté %d × %s"):format(jete, nom), duree = "instant" }
		end,
	},
	-- Entrepôt et garde-manger des AmeBots (corps/coffre.lua) : des coffres à la base, un rayon chacun. Le premier qui y
	-- dépose quelque chose pose le sien. Les fournitures d'Archi n'y entrent jamais (SPEC §10.6).
	coffre = {
		args = { operation = { type = "enum", valeurs = { "voir", "deposer", "prendre" }, requis = true },
			objet = { type = "string", max = 80 }, quantite = { type = "number", min = 1, max = 999 } },
		ligne = "coffre(operation voir|deposer|prendre, objet, quantite) — l'entrepôt et garde-manger commun ; "
			.. "deposer sans objet : tout ranger",
		executer = function(bot, args, fini) return M.coffre(bot, args, fini) end,
	},
	observer = {
		args = { rayon = { type = "number", min = 4, max = 16 } },
		ligne = "observer(rayon 4–16) — regarder autour : bots, joueurs, zone, repères",
		executer = function(bot, args)
			local p = pos_bot(bot)
			if not p then return { ok = false, resume = "tu n'es pas là", duree = "instant" } end
			local r, t = args.rayon or 8, {}
			for _, f in ipairs(amebots.fiches.liste) do
				local q = f.nom ~= bot and pos_bot(f.nom)
				local d = q and vector.distance(p, q)
				if d and d <= r then t[#t + 1] = ("%s à %d blocs"):format(f.surnom, math.floor(d + 0.5)) end
			end
			for _, j in ipairs(core.get_connected_players()) do
				if vector.distance(p, j:get_pos()) <= r then t[#t + 1] = "joueur " .. j:get_player_name() end
			end
			local z = amebots.zones.zone_de_travail(bot, p)
			t[#t + 1] = z and ("tu es dans ta zone %d (%s)"):format(z.id, z.type) or "tu es hors de tes zones"
			for nom, q in pairs(amebots.zones.reperes()) do
				if vector.distance(p, q) <= r * 2 then t[#t + 1] = "repère " .. nom end
			end
			table.sort(t)
			return { ok = true, resume = table.concat(t, " ; "), duree = "instant" }
		end,
	},
	-- Regarder pour de vrai (docs/SPEC.md §4.5) : une photo de l'endroit, lue par un modèle qui voit. Lecture seule.
	regarder = {
		args = { lieu = { type = "lieu", requis = true }, question = { type = "string", max = 120 } },
		ligne = "regarder(lieu, question) — voir vraiment un ouvrage",
		executer = function(bot, args, fini)
			local lieu, raison = M.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			lieu = vector.round(lieu)
			if not amebots.presence.dans_territoire(lieu) and not amebots.voyage.en_visite(bot, lieu) then
				return { ok = false, resume = texte(S("hors du territoire des AmeBots")), duree = "instant" }
			end
			local a, b = vector.subtract(lieu, { x = 14, y = 3, z = 14 }), vector.add(lieu, { x = 14, y = 24, z = 14 })
			local p = pos_bot(bot) or lieu
			local azimut = math.deg(math.atan2(p.x - lieu.x, -(p.z - lieu.z)))
			amebots.oeil.regarder(bot, amebots.oeil.lire_zone(a, b), { azimut = azimut, hauteur = 26 },
				(args.question or "") ~= "" and args.question or "l'endroit où tu travailles", function(r, pourquoi)
					if not r then return fini(false, pourquoi) end
					fini(true, "tu vois : " .. amebots.oeil.dire(r))
				end)
			return { ok = true, resume = "tu prends du recul pour regarder (quelques minutes)", duree = "tache" }
		end,
	},
	-- Ouvrir une zone de travail (docs/OUTILS.md §4, SPEC §12.2) : tous les contrôles de zones.refus_ouverture
	-- (type permis par ses outils, taille, territoire, marge des humains, spawn, chevauchement, plafond de zones).
	-- Rectangle centré sur le lieu ; en hauteur, de 4 sous le lieu au plafond du type (une mine : jusqu'au fond du
	-- monde, et 8 au-dessus pour l'entrée). Un repère « type:numéro » au lieu.
	ouvrir_zone = {
		args = { type = { type = "enum", valeurs = types_ouvrables(), requis = true },
			lieu = { type = "lieu", requis = true },
			largeur = { type = "number", min = 4, max = 48, serrer = true, requis = true },
			profondeur = { type = "number", min = 4, max = 48, serrer = true, requis = true } },
		ligne = "ouvrir_zone(type, lieu, largeur, profondeur) — ouvrir une zone de travail à toi",
		executer = function(bot, args)
			local lieu, raison = M.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			lieu = vector.round(lieu)
			local def = amebots.zones.TYPES[args.type]
			local l, pr = math.floor(args.largeur), math.floor(args.profondeur)
			local x0, z0 = lieu.x - math.floor((l - 1) / 2), lieu.z - math.floor((pr - 1) / 2)
			local p1 = { x = x0, y = lieu.y - 4, z = z0 }
			local p2 = { x = x0 + l - 1, y = def.hauteur and (lieu.y + def.hauteur - 5) or (lieu.y + 8), z = z0 + pr - 1 }
			local fiche = amebots.fiches.par_nom[bot]
			local non = amebots.zones.refus_ouverture(fiche, args.type, p1, p2)
			if non and texte(non):find("zones ouvertes", 1, true) and amebots.zones.liberer(bot) then -- une vide se ferme
				non = amebots.zones.refus_ouverture(fiche, args.type, p1, p2)
			end
			if non then
				local siens = types_ouvrables(fiche)
				local autre = table.indexof(siens, args.type) < 0 and #siens > 0
				local pleines = texte(non):find("fermes-en une", 1, true) and M.ses_zones(bot)
				local deja = texte(non):find("sers-t'en", 1, true)
				return refus(texte(non) .. (autre and " ; les tiens : " .. table.concat(siens, ", ") or "")
					.. (pleines and " (fermer_zone) : " .. pleines or "") .. (deja and y_servent(fiche, args.type) or ""))
			end
			local z = amebots.zones.ouvrir(fiche, args.type, p1, p2, {}, bot)
			amebots.zones.repere(("%s:%d"):format(args.type, z.id), lieu)
			-- un fait : le toit et le chemin comptent (vrai Groq, 2026-12-28 : des chantiers de 5 × 5)
			local petit = args.type == "chantier" and math.min(l, pr) < 13
				and " ; petit : un bâtiment de 7 × 7 prend 11 × 15 avec son toit et son chemin" or ""
			return { ok = true, duree = "instant", resume = ("zone n° %d ouverte : %s de %d × %d, repère « %s:%d »"):format(
				z.id, args.type, l, pr, args.type, z.id) .. petit .. y_servent(fiche, args.type) }
		end,
	},
	fermer_zone = {
		args = { zone = { type = "number", min = 1, max = 1000000, requis = true } },
		ligne = "fermer_zone(zone) — fermer une de tes zones",
		executer = function(bot, args)
			local z = amebots.zones.zones()[tostring(math.floor(args.zone))]
			if not z or z.bot ~= bot or z.type == "base" then
				return { ok = false, resume = "ce n'est pas une de tes zones", duree = "instant" }
			end
			if amebots.taches.en_cours[bot] then
				return { ok = false, resume = "finis d'abord ta tâche en cours", duree = "instant" }
			end
			if z.type == "ville" then return refus("une ville ne se ferme pas : c'est à la Reine d'en décider") end
			if z.parcelle then
				return refus(("c'est la parcelle %d de la ville : ville(terminer) ou ville(rendre)"):format(z.parcelle))
			end
			if z.type == "telesiege" then -- la ligne entière, si rien n'est bâti
				local ok, raison = amebots.esprit.telesieges.abandonner(bot, z.id)
				if not ok then return refus(raison) end
				return { ok = true, resume = "tracé abandonné, son couloir est fermé", duree = "instant" }
			end
			if z.type == "couloir" then -- de même, une ligne de train
				local ok, raison = amebots.esprit.rail.abandonner(bot, z.id)
				if not ok then return refus(raison) end
				return { ok = true, resume = "tracé abandonné, son couloir est fermé", duree = "instant" }
			end
			amebots.zones.fermer(z.id)
			amebots.zones.repere(("%s:%d"):format(z.type, z.id), nil)
			return { ok = true, resume = ("zone n° %d fermée"):format(z.id), duree = "instant" }
		end,
	},
	-- Porter, se servir (corps/objets.lua, SPEC §3.8) : comme un joueur qui essaie ce qu'il a trouvé.
	equiper = {
		args = { objet = { type = "string", max = 80, requis = true }, retirer = { type = "bool" } },
		ligne = "equiper(objet, retirer) — le porter sur toi",
		executer = function(bot, args)
			if args.retirer then
				local mis = {}
				for i, x in ipairs(amebots.objets.portes(bot)) do mis[i] = ItemStack(x.objet) end
				local id, err = M.dans_le_sac(mis, args.objet)
				if not id then return refus(#mis == 0 and "tu ne portes rien sur toi" or err) end
				local ok, raison = amebots.objets.enlever(bot, id)
				if not ok then return refus(raison) end
				return { ok = true, resume = ("tu enlèves : %s"):format(nom_de(id)), duree = "instant" }
			end
			local id, err = M.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.objet)
			if not id then return refus(err) end
			local ok, raison = amebots.objets.equiper(bot, id)
			if not ok then return refus(raison) end
			return { ok = true, resume = ("tu portes : %s"):format(nom_de(id)), duree = "instant" }
		end,
	},
	utiliser = {
		args = { objet = { type = "string", max = 80, requis = true } },
		ligne = "utiliser(objet) — manger, activer",
		executer = function(bot, args)
			local id, err = M.dans_le_sac(amebots.actions.inventaire.get(bot):get_list("main"), args.objet)
			if not id then return refus(err) end
			local dit, raison = amebots.objets.utiliser(bot, id)
			if not dit then return refus(raison) end
			return { ok = true, resume = dit, duree = "instant" }
		end,
	},
	noter_consigne = {
		args = { texte = { type = "string", max = 200, requis = true } },
		ligne = "noter_consigne(texte) — retenir une consigne que la Reine vient de donner",
		executer = function(bot, args, _, ctx)
			local meta = ctx and ctx.meta or {}
			if meta.statut ~= "ADMIN" then
				return { ok = false, resume = "seulement quand la Reine elle-même te donne une consigne", duree = "instant" }
			end
			local id, err = amebots.consignes.ajouter(bot, args.texte, meta.interlocuteur)
			if not id then return { ok = false, resume = texte(err), duree = "instant" } end
			return { ok = true, resume = ("consigne n° %d notée"):format(id), duree = "instant" }
		end,
	},
	demander_validation = {
		args = { sujet = { type = "string", max = 80, requis = true }, details = { type = "string", max = 300 },
			lieu = { type = "lieu" } },
		ligne = "demander_validation(sujet, details, lieu) — demander l'accord de la Reine (grand projet)",
		executer = function(bot, args)
			local lieu = type(args.lieu) == "table" and core.pos_to_string(args.lieu) or args.lieu
			local id, err = amebots.validations.demander(bot, args.sujet, args.details or "", lieu)
			if not id then return { ok = false, resume = texte(err), duree = "instant" } end
			return { ok = true, resume = ("demande n° %d envoyée à la Reine ; en attendant, fais autre chose"):format(id),
				duree = "instant" }
		end,
	},
}

-- Lignes du Chef et de Treuil : matériel nécessaire ({ [objet] = nombre }) en clair ; ce qui en manque dans le sac, ou
-- nil ; une tâche dont une étape sautée est un échec, bilan(t) dit ce qui a été fait.
function M.besoins_en_clair(besoins)
	local noms, t = {}, {}
	for n in pairs(besoins) do noms[#noms + 1] = n end
	table.sort(noms)
	for i, n in ipairs(noms) do t[i] = ("%d × %s"):format(besoins[n], nom_de(n)) end
	return table.concat(t, ", ")
end

function M.manque(bot, besoins)
	local t = {}
	for n, k in pairs(besoins) do
		local reste = k - amebots.actions.inventaire.porte(bot, n)
		if reste > 0 then t[n] = reste end
	end
	return next(t) and M.besoins_en_clair(t) or nil
end

function M.lancer(bot, nom, etapes, fini, bilan)
	return amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		if ok and t.sautees > 0 then ok, raison = false, t.derniere end
		fini(ok, ok and bilan(t) or texte(raison))
	end)
end

-- L'outil ouvrir_zone de ce bot : les types de son métier, écrits en clair (vrai Ollama, 2026-12-28 : Sillon demandait
-- un « chantier » pour son champ, trois fois de suite). nil : son métier n'en ouvre aucune ainsi (le Chef, Treuil).
local de_bot = {}
function M.zone_de(fiche)
	if de_bot[fiche.nom] == nil then
		local siens, d = types_ouvrables(fiche), table.copy(M.defs.ouvrir_zone)
		d.args.type.valeurs = siens
		d.ligne = ("ouvrir_zone(type %s, lieu, largeur, profondeur) — ouvrir une zone de travail à toi"):format(
			table.concat(siens, "|"))
		de_bot[fiche.nom] = #siens > 0 and d
	end
	return de_bot[fiche.nom] or nil
end

return M
