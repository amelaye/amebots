-- Outils de Sillon pour les bêtes (docs/OUTILS.md §9, docs/SPEC.md §10.6 ; jalon J7b) : construire_enclos, apprivoiser,
-- capturer, conduire, nourrir_betes, recolter_betes. Les gestes sont dans corps/betes.lua (vrai on_rightclick de
-- mobs_redo, garde.verifier_bete) ; la clôture passe par garde.lua comme toute construction. Rien ne s'achète, aucune bête n'est
-- frappée, celle d'un autre n'est jamais touchée ni enfermée.
local mp = amebots.modpath
local ferme = dofile(mp .. "/plans/ferme.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = {}
local F -- outils/ferme.lua : carnet, sac, sols (donné par M.init)
local APPRIVOISER_MAX, MENER_MAX = 2, 4 -- bêtes par appel
-- Rectangle gardé chargé autour de lui : à 8 blocs, ses quatre coins touchent tous ses blocs de carte (à 12, celui du
-- milieu manquait, et les bêtes avec : constaté par le scénario `ferme`). Au-delà : ce qui est déjà actif seulement.
local RAYON_CHARGE = 8

function M.init(outils_ferme)
	F = outils_ferme
	return M
end

function M.disponible() return amebots.betes.disponible() end

local PLURIEL = { vache = "vaches", mouton = "moutons", poule = "poules", lapin = "lapins", phacochere = "phacochères" }

local function combien(n, espece) return ("%d %s"):format(n, n > 1 and PLURIEL[espece] or espece) end

local function trouver_enclos(bot, id)
	local f = F.fiche(bot, "enclos", id)
	if f then return f end
	local l = {}
	for _, e in ipairs(F.fiches(bot, "enclos")) do l[#l + 1] = ("n° %d (%s)"):format(e.id, e.espece) end
	return nil, #l > 0 and ("pas d'enclos de ce numéro ; tes enclos : " .. table.concat(l, ", "))
		or "tu n'as pas encore d'enclos : construire_enclos"
end

local function dans(r, pos) return pos.x > r.x0 and pos.x < r.x1 and pos.z > r.z0 and pos.z < r.z1 end

local function enclos_de(bot, pos)
	for _, f in ipairs(F.fiches(bot, "enclos")) do if dans(f.r, pos) then return f end end
end

-- De quoi se fait un objet, d'après les recettes du serveur : « 3 × Lingot d'acier », ou nil.
function M.recette(objet)
	local s = amebots.savoir()
	for _, r in ipairs(s.recettes(objet)) do
		if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == objet then
			local l = {}
			for i, e in ipairs(r.ingredients) do l[i] = ("%d × %s"):format(e[2], s.ingredient(e[1])) end
			return table.concat(l, ", ")
		end
	end
end

function M.a_un_seau(bot) return amebots.betes.seau(bot) ~= nil or (F.sac(bot)["bucket:bucket_water"] or 0) > 0 end

-- Les bêtes qu'il voit et ce qu'il n'a pas encore, pour son état. Il y lisait les plantes, jamais les bêtes : il ne
-- pouvait pas savoir qu'il y avait des poules à côté (administratrice, 2027-01-01).
local VUE, VUE_HAUT = 32, 12
function M.etat(bot, p)
	local l, vues = {}, {}
	for _, b in ipairs(amebots.betes.dans(bot, { x = p.x - VUE, y = p.y - VUE_HAUT, z = p.z - VUE },
			{ x = p.x + VUE, y = p.y + VUE_HAUT, z = p.z + VUE }, p)) do
		if b.maitre == "sauvage" and not b.ent.child or b.maitre == "a_lui" and not enclos_de(bot, b.pos) then
			local k = b.espece .. b.maitre
			if not vues[k] then
				vues[k] = { n = 0, b = b }
				l[#l + 1] = vues[k]
			end
			vues[k].n = vues[k].n + 1
		end
	end
	for i, x in ipairs(l) do -- de la plus proche à la plus loin
		l[i] = ("%s %s (en %s)"):format(combien(x.n, x.b.espece), x.b.maitre == "sauvage" and "sauvage(s)" or "à toi, dehors",
			core.pos_to_string(vector.round(x.b.pos)):gsub(" ", ""))
	end
	local sans = {}
	if #F.fiches(bot, "enclos") == 0 then sans[1] = "d'enclos" end
	if not M.a_un_seau(bot) then sans[#sans + 1] = "de seau" end
	if not amebots.betes.prise(bot) then sans[#sans + 1] = "de lasso" end
	return (#l > 0 and "Bêtes autour de toi : " .. table.concat(l, ", ") .. "." or "Aucune bête en vue.")
		.. (#sans > 0 and " Tu n'as pas encore " .. table.concat(sans, ", ni ") .. "." or "")
end

-- Lance une tâche sur des bêtes : l'enclos (ou le rectangle) reste chargé, une bête menée est lâchée à la fin.
local function lancer(bot, nom, r, y, etapes, rappel)
	local t = amebots.taches.lancer(bot, nom, etapes, rappel)
	t.tenir = amebots.betes.coins(r, y)
	t.nettoyer = function() amebots.betes.lacher(t) end
	return t
end

-- Comptes à jour après une tâche : chaque enclos vu, et les bêtes à lui restées dehors.
local function recompter(bot, r, y)
	local p1, p2 = amebots.betes.boite(r, y)
	local par_lieu = { dehors = {} }
	for _, b in ipairs(amebots.betes.dans(bot, p1, p2, { x = r.x0, y = y, z = r.z0 })) do
		local e = enclos_de(bot, b.pos)
		local lieu = e and ("enclos:" .. e.id) or "dehors"
		par_lieu[lieu] = par_lieu[lieu] or {}
		table.insert(par_lieu[lieu], b)
	end
	for lieu, betes in pairs(par_lieu) do amebots.betes.noter_compte(bot, lieu, betes) end
end

local function rectangle_autour(p, rayon) return { x0 = p.x - rayon, z0 = p.z - rayon, x1 = p.x + rayon,
	z1 = p.z + rayon } end

local function noms_gouts(espece)
	local l = {}
	for _, n in ipairs(amebots.betes.gouts(espece)) do
		if core.registered_items[n] then l[#l + 1] = F.nom_de(n) end
	end
	return table.concat(l, ", ", 1, math.min(5, #l))
end

-- mobs_redo ne fait naître un petit que si un vrai joueur est dans les parages (api.lua, add_mob et count_mobs) ; les
-- moutons ont leur propre naissance (sheep.lua, on_breed), sans cette condition.
local function naissance_possible(espece, pos)
	if espece == "mouton" then return true end
	local portee = (tonumber(core.settings:get("active_block_range")) or 4) * 32
	for _, j in ipairs(core.get_connected_players()) do
		if vector.distance(j:get_pos(), pos) <= portee then return true end
	end
	return false
end

M.liste = { "construire_enclos", "apprivoiser", "capturer", "conduire", "nourrir_betes", "recolter_betes" }

local ESPECE = { type = "enum", valeurs = ferme.ESPECES, requis = true }
local ENCLOS = { type = "number", min = 1, max = 1000000, requis = true }

-- L'enclos ou le champ à lui qui contient ce point, ou nil.
local function a_lui_ici(bot, c)
	for _, sorte in ipairs({ "enclos", "champs" }) do
		for _, f in ipairs(F.fiches(bot, sorte)) do
			if c.x >= f.r.x0 and c.x <= f.r.x1 and c.z >= f.r.z0 and c.z <= f.r.z1 then return f end
		end
	end
end

-- Refaire sa clôture avec celle du quartier (charte d'Archi, SPEC §7.10) : poteau par poteau, jamais plus d'un trou à
-- la fois, les bêtes restent dedans. Seulement les poteaux qu'il a posés.
local function refaire(bot, f, c, fini)
	local voulue = F.cloture_voulue(c)
	if not voulue then return F.refus("c'est déjà clos, et Archi n'a pas donné de ton à ce quartier") end
	local r, l = f.r, {}
	local a, b = { x = r.x0 - 1, y = f.y - 4, z = r.z0 - 1 }, { x = r.x1 + 1, y = f.y + 6, z = r.z1 + 1 }
	core.load_area(a, b)
	local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
	for k in pairs(amebots.annulation.siens(bot, a, b, cle)) do
		local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
		local p = { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
		local nom = F.lire(p.x, p.y, p.z)
		if nom and nom ~= voulue and F.est_cloture(nom) then l[#l + 1] = p end
	end
	if #l == 0 then return F.refus("ta clôture est déjà celle du quartier") end
	local n = F.sac(bot)[voulue] or 0
	if n < #l then
		return F.refus(("il te faut %d × %s pour la refaire (tu en as %d)"):format(#l, F.nom_de(voulue), n))
	end
	table.sort(l, function(u, v) -- en faisant le tour, de bas en haut
		if u.x ~= v.x then return u.x < v.x end
		if u.z ~= v.z then return u.z < v.z end
		return u.y < v.y
	end)
	local etapes = {}
	for _, p in ipairs(l) do
		local pied = p.y
		while F.est_cloture(F.lire(p.x, pied - 1, p.z) or "") do pied = pied - 1 end
		local depuis = { x = math.max(r.x0 + 1, math.min(r.x1 - 1, p.x)), y = pied,
			z = math.max(r.z0 + 1, math.min(r.z1 - 1, p.z)) }
		etapes[#etapes + 1] = { op = "creuser", pos = p, depuis = depuis }
		etapes[#etapes + 1] = { op = "placer", pos = p, nom = voulue, depuis = depuis }
	end
	lancer(bot, "refaire_cloture", r, f.y, etapes, F.fin(fini, function(ok)
		return ok and ("clôture refaite : %d × %s, comme le quartier"):format(#l, F.nom_de(voulue)) or nil
	end))
	return { ok = true, duree = "tache", resume = ("tu refais ta clôture, poteau par poteau (%d)"):format(#l) }
end

-- La clôture tient-elle là ? { r, sol, plan }, ou nil et la raison.
local function place_ici(bot, c, larg, prof, sol)
	local r = terrain.rectangle(c.x, c.z, larg, prof)
	sol = sol or F.sols(r, c.y)
	local plan, pourquoi, ecart = ferme.cloture(r, sol)
	if not plan then
		return nil, pourquoi == "pente" and ("terrain trop en pente (%d blocs d'écart)"):format(ecart)
			or "carte pas chargée, ou pas de sol, sur le tracé"
	end
	local bas, haut
	for _, e in ipairs(plan.etapes) do
		bas, haut = math.min(bas or e.pos.y, e.pos.y), math.max(haut or e.pos.y, e.pos.y)
		local dessous = F.lire(e.pos.x, e.pos.y - 1, e.pos.z)
		local ici = F.lire(e.pos.x, e.pos.y, e.pos.z)
		local d = core.registered_nodes[ici or ""]
		if core.get_item_group(ici or "", "tree") > 0 then return nil, "un arbre est sur le tracé de la clôture" end
		if terrain.liquide(d) then return nil, "il y a de l'eau sur le tracé de la clôture" end
		if not d or not terrain.naturel(d) or (dessous and not terrain.naturel(core.registered_nodes[dessous])) then
			return nil, "quelque chose est déjà bâti sur le tracé de la clôture"
		end
	end
	local deja = F.occupe(bot, r)
	if deja then return nil, "ça empiète sur " .. deja end
	local y = sol(c.x, c.z)
	if not y then return nil, "carte pas chargée, ou pas de sol, au milieu" end
	if not F.zone_ferme(bot, r, bas - 1, haut) then
		local la, non = amebots.zones.essayer(bot, "ferme", F.agrandir(r, 1), bas - 3, haut + 8)
		if not la and non then return nil, core.get_translated_string("fr", non) end
	end
	return { c = { x = c.x, y = y + 1, z = c.z }, r = r, sol = sol, y = y, bas = bas, haut = haut, besoin = plan.clotures }
end

-- Là où il dit, sinon tout près, comme pour un champ : un arbre ou une pente arrêtait tout. La recherche est bornée
-- en temps ; jamais sur la base.
local AUTOUR, RECHERCHE = 16, 25000 -- blocs ; microsecondes
local function trouver_place(bot, c, larg, prof)
	local ici, raison = place_ici(bot, c, larg, prof)
	if ici then return ici end
	local bases, places = {}, {}
	for _, z in pairs(amebots.zones.zones()) do if z.type == "base" then bases[#bases + 1] = z end end
	local function sur_la_base(q)
		local r = terrain.rectangle(q.x, q.z, larg, prof)
		for _, z in ipairs(bases) do
			if r.x0 <= z.p2.x and z.p1.x <= r.x1 and r.z0 <= z.p2.z and z.p1.z <= r.z1 then return true end
		end
		return false
	end
	for dx = -AUTOUR, AUTOUR, 2 do for dz = -AUTOUR, AUTOUR, 2 do
		local q = { x = c.x + dx, y = c.y, z = c.z + dz }
		if (dx ~= 0 or dz ~= 0) and not sur_la_base(q) then places[#places + 1] = { q = q, d = dx * dx + dz * dz } end
	end end
	table.sort(places, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.q.x ~= b.q.x then return a.q.x < b.q.x end
		return a.q.z < b.q.z
	end)
	local sol = F.sols(terrain.rectangle(c.x, c.z, 2 * AUTOUR + larg + 2, 2 * AUTOUR + prof + 2), c.y)
	local fin = core.get_us_time() + RECHERCHE
	for _, x in ipairs(places) do
		if core.get_us_time() > fin then break end
		local la = place_ici(bot, x.q, larg, prof, sol)
		if la then return la end
	end
	return nil, raison .. ", et rien de mieux à " .. AUTOUR .. " blocs autour : dégage la place (terrasser), puis redemande"
end

-- Clôtures et portillon du serveur, ceux de bois d'abord ; lus une fois.
local du_serveur
local function catalogue()
	if du_serveur then return du_serveur end
	du_serveur = { clotures = {}, portillons = {} }
	for nom in pairs(core.registered_nodes) do
		if F.est_cloture(nom) then table.insert(du_serveur.clotures, nom) end
		if F.est_portillon(nom) then table.insert(du_serveur.portillons, nom) end
	end
	for _, l in pairs(du_serveur) do
		table.sort(l, function(a, b)
			local ba, bb = a:find("wood", 1, true) ~= nil, b:find("wood", 1, true) ~= nil
			if ba ~= bb then return ba end
			return a < b
		end)
	end
	return du_serveur
end

-- Ce que son bois permet de faire : ce qu'il porte, et ce qu'une seule recette en tire (un tronc, des planches).
-- Demander au savoir pour chaque clôture du serveur coûtait 2 à 5 ms par essence (moteur, 2027-01-01).
local function du_bois(s, sac)
	local t = {}
	for nom in pairs(sac) do
		t[nom] = true
		if core.get_item_group(nom, "tree") > 0 or core.get_item_group(nom, "wood") > 0 then
			for _, r in ipairs(s.usages(nom)) do if #r.ingredients == 1 then t[r.sortie[1]] = true end end
		end
	end
	return t
end

-- Le premier de ces objets qu'il peut faire avec ce qu'il porte, ou nil.
local function faisable(bot, noms)
	local s, sac = amebots.savoir(), F.sac(bot)
	local bois = du_bois(s, sac)
	local function possible(nom)
		for _, r in ipairs(s.recettes(nom)) do
			if r.sortie[1] == nom then
				local ok = true
				for _, e in ipairs(r.ingredients) do
					ok = ok and (bois[e[1]] or e[1]:sub(1, 6) == "group:" or e[1] == "default:stick")
				end
				if ok then return true end
			end
		end
		return false
	end
	for _, nom in ipairs(noms) do if possible(nom) and s.enchainer(nom, sac) then return nom end end
end

-- La clôture et le portillon de cet enclos : ceux de son sac, sinon ce que son bois permet. Il attendait d'en avoir
-- vingt toutes prêtes, et n'a jamais fait d'enclos (administratrice, 2027-01-01).
local function choisir(bot, c, besoin)
	local porte = F.choisir(bot, F.est_portillon) or faisable(bot, catalogue().portillons)
	local bois, nb = F.choisir_cloture(bot, c, besoin)
	if nb >= besoin then return bois, porte end
	local noms = { bois } -- celles qu'il a déjà d'abord : toutes doivent être de la même sorte
	local voulue = F.cloture_voulue(c)
	if voulue and voulue ~= bois then table.insert(noms, 1, voulue) end
	return faisable(bot, noms) or faisable(bot, catalogue().clotures) or bois, porte
end

local PLANCHES_CLOTURE, PLANCHES_PORTILLON, PLANCHES_TRONC = 1.25, 4, 4 -- planches, bâtons compris ; large
local function manque(bot, c, besoin)
	local porte, nb = F.choisir(bot, F.est_portillon), select(2, F.choisir_cloture(bot, c, besoin))
	local troncs = ((besoin - nb) * PLANCHES_CLOTURE + (porte and 0 or PLANCHES_PORTILLON)) / PLANCHES_TRONC
	return ("il te faut %d clôtures de la même sorte (tu en as %d) et un portillon (%s) ; avec du bois dans ton sac, "
		.. "ils se font tout seuls : abattre, encore %d tronc(s) de la même sorte environ"):format(besoin, nb,
		porte and "tu l'as" or "il te manque", math.max(1, math.ceil(troncs))) .. select(2, F.cloture_voulue(c))
end

-- Étape « fabriquer » : jusqu'à en avoir n, une recette à la fois, pour ne pas arrêter le serveur.
local function etape_fabriquer(c, nom, n, besoin)
	return { op = "fabriquer", pos = c, faire = function(bot)
		if (F.sac(bot)[nom] or 0) >= n then return "suivante" end
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[bot]).defs
		if defs.fabriquer.executer(bot, { objet = nom, quantite = 1, discret = true }).ok then return "patienter" end
		return "arret", manque(bot, c, besoin)
	end }
end

-- Au plus par appel, chez les sauvages comme chez les siennes.
local PRISES_MAX = 4

M.defs = {
	construire_enclos = {
		args = { lieu = { type = "lieu", requis = true },
			largeur = { type = "number", min = 5, max = ferme.COTE_MAX, requis = true },
			profondeur = { type = "number", min = 5, max = ferme.COTE_MAX, requis = true }, espece = ESPECE },
		ligne = "construire_enclos(lieu, largeur, profondeur 5–16, espece) — clôturer un pré avec le bois de ton sac ; "
			.. "chez toi : refaire",
		executer = function(bot, args, fini)
			local c, raison = communs.lieu(bot, args.lieu)
			if not c then return F.refus(raison) end
			c = vector.round(c)
			local mien = a_lui_ici(bot, c)
			if mien then return refaire(bot, mien, c, fini) end
			local demande, la_bas, motif = c, trouver_place(bot, c, math.floor(args.largeur), math.floor(args.profondeur))
			if not la_bas then return F.refus(motif) end
			c = la_bas.c
			local r, sol, y, bas, haut = la_bas.r, la_bas.sol, la_bas.y, la_bas.bas, la_bas.haut
			local bois, porte = choisir(bot, c, la_bas.besoin)
			if not bois or not porte then return F.refus(manque(bot, c, la_bas.besoin)) end
			local plan = ferme.cloture(r, sol, bois, porte)
			if not F.zone_ferme(bot, r, bas - 1, haut) then -- sa place est notée : personne n'y vient bâtir
				local la, non = amebots.zones.reserver(bot, "ferme", F.agrandir(r, 1), bas - 3, haut + 8,
					c)
				if not la then return F.refus(core.get_translated_string("fr", non)) end
			end
			local pose = false
			local recensement = amebots.betes.recenser(bot, { r = r, y = y, suite = function(betes, t)
				for _, b in ipairs(betes) do
					if b.maitre == "autrui" then
						return nil, ("une bête qui est à %s est dans ce pré : tu ne peux pas l'enfermer"):format(
							(b.ent.owner or "") ~= "" and b.ent.owner or "quelqu'un")
					end
				end
				pose = true
				amebots.betes.retenir(t, betes) -- les siennes ne bougent pas tant que ce n'est pas fermé
				return plan.etapes
			end })
			lancer(bot, "enclos", r, y, { etape_fabriquer(c, porte, 1, la_bas.besoin),
				etape_fabriquer(c, bois, la_bas.besoin, la_bas.besoin), recensement }, F.fin(fini, function(ok)
				if not pose then return nil end
				local manquants = 0
				for _, e in ipairs(plan.etapes) do
					if core.get_item_group(F.lire(e.pos.x, e.pos.y, e.pos.z) or "", "fence") == 0 then manquants = manquants + 1 end
				end
				if manquants > 0 or not ok then return ("enclos pas fermé : %d clôture(s) manquent"):format(manquants) end
				local id = F.noter(bot, "enclos", { r = r, y = y, espece = args.espece })
				amebots.zones.repere("enclos:" .. id, { x = c.x, y = y + 1, z = c.z })
				local sauvages, siennes = 0, 0
				local p1, p2 = amebots.betes.boite(r, y)
				for _, b in ipairs(amebots.betes.dans(bot, p1, p2, c)) do
					if b.maitre == "sauvage" and dans(r, b.pos) then sauvages = sauvages + 1 end
					if b.maitre == "a_lui" and dans(r, b.pos) then siennes = siennes + 1 end
				end
				recompter(bot, r, y)
				return ("enclos n° %d fermé (%s), %d bête(s) sauvage(s) et %d à toi dedans"):format(id, PLURIEL[args.espece],
					sauvages, siennes)
			end))
			local ailleurs = (c.x ~= demande.x or c.z ~= demande.z)
				and (" ; la place demandée ne va pas, tu le fais en %s"):format(core.pos_to_string(c)) or ""
			return { ok = true, duree = "tache", resume = ("clôture de %d × %d, %d poteaux et un portillon%s"):format(
				r.x1 - r.x0 + 1, r.z1 - r.z0 + 1, plan.clotures, ailleurs) }
		end,
	},
	apprivoiser = {
		args = { espece = ESPECE, rayon = { type = "number", min = 8, max = 32 } },
		ligne = "apprivoiser(espece, rayon 8–32) — nourrir des bêtes sauvages proches jusqu'à les apprivoiser",
		executer = function(bot, args, fini)
			local p = F.pieds(bot)
			if not p then return F.refus("tu n'es pas là") end
			local places = amebots.betes.places(bot, args.espece)
			if places < 1 then return F.refus("ton troupeau est au complet : plus de place pour cette espèce") end
			local rayon = math.floor(args.rayon or 16)
			local _, portions = amebots.betes.nourriture(bot, amebots.betes.gouts(args.espece))
			local repas = ferme.REPAS[args.espece]
			if portions < repas then
				return F.refus(("il te faut %d portions de ce que ça mange (%s) ; tu en as %d"):format(repas,
					noms_gouts(args.espece), portions))
			end
			local r = rectangle_autour(p, rayon)
			local vues = 0
			local recensement = amebots.betes.recenser(bot, { r = r, y = p.y, pres_du_bot = true, suite = function(betes, t)
				local etapes, choisies, autrui = {}, {}, 0
				local voulues = math.min(APPRIVOISER_MAX, places, math.floor(portions / repas))
				for _, b in ipairs(betes) do
					if b.espece == args.espece and b.maitre == "autrui" then autrui = autrui + 1 end
					if b.espece == args.espece and b.maitre == "sauvage" and not b.ent.child then
						vues = vues + 1
						if #etapes < voulues and amebots.zones.dans_ses_zones_xz(bot, b.pos)
								and not amebots.zones.humain_proche(b.pos) then
							etapes[#etapes + 1] = amebots.betes.etape("nourrir", { ent = b.ent })
							choisies[#choisies + 1] = b.ent
						end
					end
				end
				amebots.betes.attirer(t, choisies)
				if #etapes > 0 then return etapes end
				if vues > 0 then
					return nil, ("%s en vue, sauvage(s), mais chez quelqu'un ou en ville"):format(combien(vues, args.espece))
				end
				return nil, ("aucune bête sauvage de cette espèce à %d blocs%s"):format(rayon,
					autrui > 0 and " (il y en a, mais elles ont un maître)" or "")
			end })
			lancer(bot, "apprivoiser", rectangle_autour(p, math.min(rayon, RAYON_CHARGE)), p.y, { recensement },
				F.fin(fini, function(_, t)
					recompter(bot, r, p.y)
					local n = t and t.apprivoisees or 0
					if n == 0 then return t and t.repas and "aucune ne s'est laissé apprivoiser" or nil end
					local ou = F.pieds(bot)
					local e = ou and enclos_de(bot, ou)
					amebots.esprit.memoire.ajouter(bot, ("J'ai apprivoisé %s."):format(combien(n, args.espece)))
					return ("%s apprivoisé(s)%s"):format(combien(n, args.espece), e and (" dans ton enclos n° " .. e.id)
						or " ; en liberté : conduis-les à un enclos, ou clôture autour")
				end))
			return { ok = true, resume = ("tu cherches : %s"):format(PLURIEL[args.espece]), duree = "tache" }
		end,
	},
	capturer = {
		args = { espece = ESPECE, enclos = ENCLOS },
		ligne = "capturer(espece, enclos) — au lasso ou au filet, sauvages comprises (nourries d'abord), puis lâchées dans "
			.. "l'enclos",
		executer = function(bot, args, fini)
			local f, err = trouver_enclos(bot, args.enclos)
			if not f then return F.refus(err) end
			local p = F.pieds(bot)
			if not p then return F.refus("tu n'es pas là") end
			local portee = amebots.betes.portee(bot) ~= nil -- une tâche coupée : elles sont encore dans son sac
			if not portee and not amebots.betes.prise(bot) then
				return F.refus(("il te faut un lasso (%s) ou, pour poule et lapin, un filet (%s) : fabriquer"):format(
					M.recette("mobs:lasso") or "il se trouve", M.recette("mobs:net") or "il se trouve"))
			end
			local _, portions = amebots.betes.nourriture(bot, amebots.betes.gouts(args.espece))
			local repas = ferme.REPAS[args.espece]
			local places = amebots.betes.places(bot, args.espece)
			local choisies, affamees = 0, 0
			local function attraper(betes, t)
				local etapes = {}
				for _, b in ipairs(betes) do
					local libre = b.maitre == "sauvage" and not b.ent.child
					if b.espece == args.espece and (libre or b.maitre == "a_lui" and not enclos_de(bot, b.pos))
							and choisies < PRISES_MAX and amebots.zones.dans_ses_zones_xz(bot, b.pos)
							and not amebots.zones.humain_proche(b.pos) then
						if libre and (portions < repas or places < 1) then
							affamees = affamees + 1
						else
							choisies = choisies + 1
							amebots.betes.attirer(t, { b.ent }) -- elle attend son tour
							if libre then
								portions, places = portions - repas, places - 1
								etapes[#etapes + 1] = amebots.betes.etape("nourrir", { ent = b.ent })
							end
							etapes[#etapes + 1] = amebots.betes.etape("prendre", { ent = b.ent })
						end
					end
				end
				return etapes
			end
			local etapes = {}
			for _, q in ipairs(portee and {} or { { -16, -16 }, { 0, -16 }, { -16, 0 }, { 0, 0 } }) do -- comme conduire
				local r = { x0 = p.x + q[1], z0 = p.z + q[2], x1 = p.x + q[1] + 16, z1 = p.z + q[2] + 16 }
				etapes[#etapes + 1] = amebots.betes.recenser(bot, { r = r, y = p.y, suite = attraper,
					tenir = amebots.betes.coins(r, p.y) })
			end
			local centre = { x = math.floor((f.r.x0 + f.r.x1) / 2), y = f.y + 1, z = math.floor((f.r.z0 + f.r.z1) / 2) }
			etapes[#etapes + 1] = amebots.betes.recenser(bot, { r = f.r, y = f.y, tenir = amebots.betes.coins(f.r, f.y),
				suite = function()
					if amebots.betes.portee(bot) then
						return { amebots.betes.etape("relacher", { pos = centre, depuis = centre }) }
					elseif choisies > 0 then
						return nil, "aucune ne s'est laissé prendre"
					elseif affamees > 0 and places < 1 then
						return nil, "ton troupeau est au complet : plus de place pour cette espèce"
					elseif affamees > 0 then
						return nil, ("%s sauvage(s) en vue, mais il faut d'abord les apprivoiser : %d portions chacune (%s), tu en as "
							.. "%d"):format(combien(affamees, args.espece), repas, noms_gouts(args.espece), portions)
					end
					return nil, ("aucune bête à prendre à 16 blocs de toi (%s)"):format(args.espece)
				end })
			lancer(bot, "capturer", f.r, f.y, etapes, F.fin(fini, function(_, t)
				recompter(bot, f.r, f.y)
				if t and t.lachees then
					amebots.esprit.memoire.ajouter(bot, ("J'ai attrapé %s au lasso."):format(combien(t.lachees, args.espece)))
					return ("%s dans l'enclos n° %d"):format(combien(t.lachees, args.espece), f.id)
				end
				return t and t.prises and ("%s dans ton sac : capturer encore, pour les lâcher"):format(
					combien(t.prises, args.espece)) or nil
			end))
			return { ok = true, resume = ("tu attrapes : %s, pour l'enclos n° %d"):format(PLURIEL[args.espece], f.id),
				duree = "tache" }
		end,
	},
	conduire = {
		args = { espece = ESPECE, enclos = ENCLOS },
		ligne = "conduire(espece, enclos) — ramener à l'enclos tes bêtes restées dehors près de toi",
		executer = function(bot, args, fini)
			local f, err = trouver_enclos(bot, args.enclos)
			if not f then return F.refus(err) end
			local p = F.pieds(bot)
			if not p then return F.refus("tu n'es pas là") end
			local centre = { x = math.floor((f.r.x0 + f.r.x1) / 2), y = f.y + 1, z = math.floor((f.r.z0 + f.r.z1) / 2) }
			-- Une bête d'un bloc de carte inactif n'existe pas pour le moteur, et un bot n'en garde que quatre actifs pour sa
			-- tâche : on cherche donc par quarts de terrain, l'un après l'autre (constaté au J8, scénario `ferme` : une
			-- brebis égarée à dix blocs dormait, « rien à ramener »).
			local vues = 0
			local function ramener(betes, t)
				local etapes = {}
				for _, b in ipairs(betes) do
					if b.espece == args.espece and b.maitre == "a_lui" and not enclos_de(bot, b.pos) then
						if vues < MENER_MAX and amebots.zones.dans_ses_zones_xz(bot, b.pos)
								and not amebots.zones.humain_proche(b.pos) then
							vues = vues + 1
							amebots.betes.attirer(t, { b.ent }) -- elle attend son tour
							etapes[#etapes + 1] = amebots.betes.etape("mener", { ent = b.ent, vers = centre })
						end
					end
				end
				return etapes
			end
			local etapes = {}
			for _, q in ipairs({ { -16, -16 }, { 0, -16 }, { -16, 0 }, { 0, 0 } }) do
				local r = { x0 = p.x + q[1], z0 = p.z + q[2], x1 = p.x + q[1] + 16, z1 = p.z + q[2] + 16 }
				etapes[#etapes + 1] = amebots.betes.recenser(bot, { r = r, y = p.y, suite = ramener,
					tenir = amebots.betes.coins(r, p.y) })
			end
			etapes[#etapes + 1] = amebots.betes.recenser(bot, { r = f.r, y = f.y, lieu = "enclos:" .. f.id,
				tenir = amebots.betes.coins(f.r, f.y), suite = function(betes, t)
					local rentrees = 0
					for _, b in ipairs(betes) do
						if b.espece == args.espece and b.maitre == "a_lui" and dans(f.r, b.pos) then rentrees = rentrees + 1 end
					end
					if not t.menees and rentrees == 0 then
						return nil, ("aucune bête à toi dehors, à 16 blocs de toi (%s)"):format(args.espece)
					elseif not t.menees then
						t.note = ("rien à ramener : %s déjà dans ton enclos"):format(combien(rentrees, args.espece))
					end
					return {}
				end })
			lancer(bot, "conduire", f.r, f.y, etapes, F.fin(fini, function(_, t)
				recompter(bot, f.r, f.y)
				return t and t.menees and ("%s dans l'enclos n° %d"):format(combien(t.menees, args.espece), f.id)
					or t and t.note
			end))
			return { ok = true, resume = ("tu ramènes à l'enclos n° %d : %s"):format(f.id, PLURIEL[args.espece]),
				duree = "tache" }
		end,
	},
	nourrir_betes = {
		args = { enclos = ENCLOS, reproduire = { type = "bool" } },
		ligne = "nourrir_betes(enclos, reproduire) — nourrir tes bêtes ; reproduire : un petit par couple",
		executer = function(bot, args, fini)
			local f, err = trouver_enclos(bot, args.enclos)
			if not f then return F.refus(err) end
			local avant, note, couples = 0, "", 0
			local etapes = {}
			etapes[1] = amebots.betes.recenser(bot, { r = f.r, y = f.y, lieu = "enclos:" .. f.id, suite = function(betes, t)
				local suite, par_espece = {}, {}
				for _, b in ipairs(betes) do
					if b.maitre == "a_lui" and dans(f.r, b.pos) then
						avant = avant + 1
						if not b.ent.child then
							par_espece[b.espece] = par_espece[b.espece] or {}
							table.insert(par_espece[b.espece], b)
						end
					end
				end
				if avant == 0 then return nil, "aucune bête à toi dans cet enclos : apprivoiser" end
				for _, espece in ipairs(ferme.ESPECES) do
					local liste = par_espece[espece] or {}
					local reproduire = args.reproduire == true
					local places = amebots.betes.places(bot, espece)
					if reproduire and #liste > 0 and places < 1 then
						reproduire, note = false, " ; troupeau au complet : pas de petit"
					elseif reproduire and #liste > 0 and not naissance_possible(espece, liste[1].pos) then
						reproduire, note = false, (" ; les %s ne font de petits que si un joueur est dans les parages"):format(
							PLURIEL[espece])
					end
					local prets = {}
					for _, b in ipairs(liste) do
						if reproduire and (b.ent.hornytimer or 0) == 0 and not b.ent.horny then prets[#prets + 1] = b end
					end
					local n = reproduire and math.min(places, math.floor(#prets / 2), 2) or 0
					for i = 1, n do -- un couple : les deux nourris l'un après l'autre, puis menés côte à côte
						local a, b = prets[2 * i - 1], prets[2 * i]
						couples = couples + 1
						-- le couple attend : pendant que l'autre mangeait, la première s'éloignait à plus de 3 blocs, et aucun
						-- petit ne naissait (constaté au J8, scénario `ferme`)
						amebots.betes.attirer(t, { a.ent, b.ent })
						for _, x in ipairs({ a, b }) do
							suite[#suite + 1] = amebots.betes.etape("nourrir", { ent = x.ent,
								repas = ferme.repas(espece, x.ent.food, true) })
						end
						suite[#suite + 1] = amebots.betes.etape("mener", { ent = a.ent, vers_bete = b.ent })
					end
					if reproduire and #liste > 0 and n == 0 then
						note = " ; pas de couple prêt (deux adultes reposés de la même espèce)"
					end
					if not reproduire then
						for _, x in ipairs(liste) do
							local k = ferme.repas(espece, x.ent.food, false)
							if k > 0 then suite[#suite + 1] = amebots.betes.etape("nourrir", { ent = x.ent, repas = k }) end
						end
					end
				end
				-- les petits naissent 5 secondes après (mobs_redo) : on attend pour les compter
				if couples > 0 then
					suite[#suite + 1] = amebots.betes.recenser(bot, { r = f.r, y = f.y, lieu = "enclos:" .. f.id, reveil = 9 })
				end
				return suite
			end })
			lancer(bot, "nourrir", f.r, f.y, etapes, F.fin(fini, function(_, t)
				recompter(bot, f.r, f.y)
				if avant == 0 then return nil end
				local x, apres = (amebots.betes.compte(bot)["enclos:" .. f.id] or {}).especes or {}, 0
				for _, e in pairs(x) do apres = apres + e.n end
				local petits = math.max(0, apres - avant)
				return ("%d repas donné(s), %d bête(s) dans l'enclos n° %d%s%s"):format(t and t.repas or 0, apres, f.id,
					couples > 0 and (" ; %d petit(s) né(s)"):format(petits) or "", note)
			end))
			return { ok = true, resume = ("tu nourris l'enclos n° %d"):format(f.id), duree = "tache" }
		end,
	},
	recolter_betes = {
		args = { enclos = ENCLOS, quoi = { type = "enum", valeurs = { "lait", "laine", "oeufs" }, requis = true } },
		ligne = "recolter_betes(enclos, quoi lait|laine|oeufs) — traire, tondre, ramasser",
		executer = function(bot, args, fini)
			local f, err = trouver_enclos(bot, args.enclos)
			if not f then return F.refus(err) end
			local quoi = args.quoi
			if quoi == "lait" and not amebots.betes.seau(bot) then return F.refus("il te faut un seau vide") end
			if quoi == "laine" and not amebots.actions.inventaire.case_de(bot, amebots.betes.CISEAUX) then
				return F.refus("il te faut des ciseaux de tonte (" .. F.nom_de(amebots.betes.CISEAUX) .. ")")
			end
			local espece, op = quoi == "lait" and "vache" or "mouton", quoi == "lait" and "traire" or "tondre"
			local avant = F.sac(bot)
			lancer(bot, "traite", f.r, f.y, { amebots.betes.recenser(bot, { r = f.r, y = f.y, lieu = "enclos:" .. f.id,
				suite = function(betes)
					local suite = {}
					for _, b in ipairs(betes) do
						if quoi ~= "oeufs" and b.espece == espece and b.maitre == "a_lui" and dans(f.r, b.pos)
								and not b.ent.child and not b.ent.gotten then
							suite[#suite + 1] = amebots.betes.etape(op, { ent = b.ent })
						end
					end
					if quoi ~= "oeufs" and #suite == 0 then
						return nil, ("aucune bête à %s ici : pas de %s adulte à toi, ou déjà fait (nourris-les, ça revient)")
							:format(op, espece)
					end
					if quoi ~= "lait" then
						suite[#suite + 1] = amebots.betes.etape("ramasser", { r = f.r, y = f.y,
							pos = { x = f.r.x0 + 1, y = f.y + 1, z = f.r.z0 + 1 } })
					end
					return suite
				end }) }, F.fin(fini, function()
				return "récolté : " .. (F.gagne(bot, avant) or (quoi == "oeufs" and "rien (les poules pondent à leur heure)"
					or "rien"))
			end))
			return { ok = true, resume = ("tu passes dans l'enclos n° %d : %s"):format(f.id, quoi), duree = "tache" }
		end,
	},
}

return M
