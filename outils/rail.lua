-- Outils du Chef (docs/OUTILS.md §7 ; jalon J10) : tracer une ligne, poser sa voie, ses quais et ses signaux, mettre un
-- train en service, le programmer. Le modèle dit d'où à où ; lignes.lua calcule chaque rail, corps/voie.lua les pose
-- par garde.lua. Donnés seulement si advtrains est là.
local communs = dofile(amebots.modpath .. "/outils/communs.lua")
local modeles = dofile(amebots.modpath .. "/modeles/luaatc.lua")

local M = { modeles = modeles }
local S = core.get_translator("amebots")
local voie = amebots.voie
local plans = voie.plans

local RAILS_MAX = 64 -- rails posés par appel (docs/OUTILS.md §7)

local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function fait(r) return { ok = true, resume = texte(r), duree = "instant" } end
local function tache(r) return { ok = true, resume = texte(r), duree = "tache" } end
local function nom_de(n) return amebots.savoir and amebots.savoir().nom(n) or n end

function M.disponible() return voie.disponible() and amebots.cfg.max_lignes > 0 end

local function liste_en_clair(besoins)
	local noms, t = {}, {}
	for n in pairs(besoins) do noms[#noms + 1] = n end
	table.sort(noms)
	for i, n in ipairs(noms) do t[i] = ("%d × %s"):format(besoins[n], nom_de(n)) end
	return table.concat(t, ", ")
end

local function manque(bot, besoins)
	local t = {}
	for n, k in pairs(besoins) do
		local reste = k - amebots.actions.inventaire.porte(bot, n)
		if reste > 0 then t[n] = reste end
	end
	return next(t) and liste_en_clair(t) or nil
end

local function la_ligne(bot, args)
	local l, raison = voie.ligne(bot, args.ligne)
	if not l then return nil, raison end
	if not voie.zones_ouvertes(l) then return nil, S("le couloir de cette ligne a été fermé : demande à la Reine") end
	return l
end

-- La gare de cette ligne, ou nil, raison.
local function la_gare(l, endroit)
	local plan, noms = voie.plan(l), {}
	local g = voie.gare(plan, endroit)
	if g then return g end
	for i, x in ipairs(plan.gares) do noms[i] = x.nom end
	return nil, "cette ligne n'a pas de « " .. endroit .. " » : " .. table.concat(noms, ", ")
end

local function lancer(bot, nom, etapes, fini, bilan)
	return amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		if ok and t.sautees > 0 then ok, raison = false, t.derniere end
		fini(ok, ok and bilan(t) or texte(raison))
	end)
end

-- Tracer ------------------------------------------------------------------------------------------
local RAISONS = { relief = "le relief ne laisse passer aucun rail", carte = "la carte n'est pas prête là-bas",
	bati = "il y a déjà une construction ou une voie sur le passage", eau = "de l'eau borde la voie de trop près",
	croisement = "pas la place d'une voie de croisement : il lui faut une cinquantaine de rails droits, sur un sol à peu "
		.. "près plat, entre les deux gares ; ou trace pour un seul train",
	gare = "une gare tomberait au-dessus de l'eau ou d'un ravin",
	["trop court"] = "trop court : il faut une soixantaine de blocs entre deux gares, ou plus d'écart",
	["trop long"] = "trop long pour une seule ligne" }

local DERRIERE = 4 -- blocs gardés libres derrière le premier rail
local function preparer(bot, args)
	local bouts = {}
	for i, lieu in ipairs({ args.depart, args.arrivee }) do
		local p, raison = amebots.ville.fond_de_gare(lieu, DERRIERE), nil
		if not p then p, raison = communs.lieu(bot, lieu) end
		if not p then return nil, raison end
		p = vector.round(p)
		if not amebots.presence.dans_territoire(p) then return nil, S("hors du territoire des AmeBots") end
		bouts[i] = p
	end
	local a, b = bouts[1], bouts[2]
	if math.abs(a.x - b.x) + math.abs(a.z - b.z) > 2 * communs.ECART_MAX + amebots.cfg.ligne_longueur_max then
		return nil, ("trop loin : %d rails par ligne au plus"):format(amebots.cfg.ligne_longueur_max)
	end
	local dir, place = communs.sens(a, b), { derriere = DERRIERE, devant = plans.GARE + 3, cote = 4 }
	local a2, k1 = communs.hors_des_autres(bot, a, dir, place)
	local b2, k2 = communs.hors_des_autres(bot, b, vector.multiply(dir, -1), place)
	if not a2 or not b2 then return nil, S("pas de place pour une gare") end
	return { a = a2, b = b2, remarques = { k1 > 0 and ("départ avancé de %d blocs, au bord de la zone"):format(k1) or nil,
		k2 > 0 and ("arrivée avancée de %d blocs, au bord de la zone"):format(k2) or nil } }
end

-- Étape : chercher le tracé, un morceau de travail par pas du serveur (carte, profil d'un candidat, ouvrages).
local function etape_tracer(bot, t, e)
	local fiche = amebots.fiches.par_nom[bot]
	if not e.candidats then
		local liste, raison = plans.candidats(e.a, e.b, amebots.cfg.ligne_longueur_max)
		if #liste == 0 then return "arret", RAISONS[raison] end
		e.candidats, e.monde, e.i, e.k, e.bons, e.raison = liste, voie.monde(e.a, e.b), 1, 1, {}, "relief"
		return "patienter"
	end
	local rails = e.candidats[e.i]
	if rails then
		local r = rails[e.k]
		if r then -- la carte d'abord, le long du tracé
			-- sur toute la hauteur que lira voie.monde, en deux moitiés : dans un coin jamais visité, le ciel non plus
			-- n'est pas généré, et le tracé échouerait toujours (constaté le 2026-12-24)
			local bas, haut = voie.hauteurs(e.a, e.b)
			local y, large = math.floor((bas + haut) / 2), e.deux and plans.ECART + 4 or 4
			e.carte = e.carte or { {}, {} }
			for i, h in ipairs({ { bas, y }, { y, haut } }) do
				local quoi = amebots.presence.carte.generer(e.carte[i], { x = r.x - large, y = h[1], z = r.z - large },
					{ x = r.x + large, y = h[2], z = r.z + large })
				if quoi == "attendre" then return "patienter" end
				if quoi == "absente" then return "arret", RAISONS.carte end
			end
			e.k = e.k < #rails and math.min(#rails, e.k + 8) or #rails + 1
			return "patienter"
		end
		local croisement = e.deux and plans.croisement(rails, e.monde)
		local prix, raison
		if e.deux and not croisement then raison = "croisement"
		else prix, raison = plans.profil(rails, e.monde, croisement or nil) end
		if prix then e.bons[#e.bons + 1] = { rails = rails, prix = prix, rang = e.i, croisement = croisement or nil }
		else e.raison = RAISONS[raison] or raison end
		e.i, e.k = e.i + 1, 1
		if not e.candidats[e.i] then
			table.sort(e.bons, function(x, y)
				if x.prix ~= y.prix then return x.prix < y.prix end
				return x.rang < y.rang
			end)
		end
		return "patienter"
	end
	local choix = table.remove(e.bons, 1)
	if not choix then return "arret", RAISONS[e.raison] or e.raison end
	e.options.croisement = choix.croisement
	local plan, raison = plans.plan(choix.rails, e.monde, e.options)
	if not plan then
		e.raison = RAISONS[raison] or raison
		return "patienter"
	end
	for _, z in ipairs(plan.zones) do
		local non = amebots.zones.refus_ouverture(fiche, "couloir", z[1], z[2])
		if non then
			e.raison = non
			return "patienter"
		end
	end
	local ids = {}
	for i, z in ipairs(plan.zones) do ids[i] = amebots.zones.ouvrir(fiche, "couloir", z[1], z[2], {}, bot).id end
	t.ligne = voie.noter(bot, e.nom, plan, ids)
	core.log("action", ("[amebots] %s trace la ligne %d « %s », %d rails"):format(bot, t.ligne.id, e.nom, #plan.rails))
	return "suivante"
end

local function resume(bot, l, remarques)
	local plan = voie.plan(l)
	local t = { ("ligne n° %d « %s » tracée : %d rails, %d rampe(s)"):format(l.id, l.nom, #plan.rails, plan.rampes) }
	if plan.ponts > 0 then t[#t + 1] = ("%d rails sur un pont"):format(plan.ponts) end
	if plan.evitement then
		t[#t + 1] = ("voie de croisement du pk %d au pk %d, pour deux trains"):format(plan.evitement.de, plan.evitement.a)
	end
	if plan.tunnels > 0 then t[#t + 1] = ("%d en tunnel"):format(plan.tunnels) end
	local gares = {}
	for i, g in ipairs(plan.gares) do gares[i] = voie.repere(l, ":" .. g.nom) end
	t[#t + 1] = "gares : " .. table.concat(gares, ", ")
	for _, r in pairs(remarques) do t[#t + 1] = r end
	t[#t + 1] = "il faut " .. liste_en_clair(plan.besoins)
	local absent = manque(bot, plan.besoins)
	t[#t + 1] = absent and "il te manque " .. absent or "tu as tout pour la voie (poser_voie)"
	return table.concat(t, " ; ")
end

-- Éléments ----------------------------------------------------------------------------------------
local RAIL = { heurtoir = true, rail_atc = true, rail_luaatc = true }

-- Où va cet élément : { { i, cap } }, ou nil, raison.
local function places(l, type, endroit, pk)
	local plan = voie.plan(l)
	local n = #plan.rails
	if type == "passage_niveau" or type == "signal" and pk then
		local r = pk and plan.rails[math.floor(pk)]
		if not r then return nil, ("il lui faut un pk, de 1 à %d"):format(n) end
		if r.a ~= r.b or r.a % 4 ~= 0 or r.pente then
			return nil, "pas dans une courbe ni dans une rampe : choisis un autre pk"
		end
		return { { i = math.floor(pk) } }
	end
	if not endroit then return nil, "à quelle gare ?" end
	local g, raison = la_gare(l, endroit)
	if not g then return nil, raison end
	if type == "signal" then return { { i = endroit == "arrivee" and n + 1 - plans.GARE or g.a + 3 } } end
	if type == "heurtoir" then
		if endroit == "depart" then return { { i = 1, cap = (plan.rails[1].a + 8) % 16 } } end
		if endroit == "arrivee" then return { { i = n, cap = plan.rails[n].b } } end
		return nil, "un heurtoir va au bout de la ligne : depart ou arrivee"
	end
	return g.arrets, g
end

-- Côté du quai pour un train qui arrive dans la direction cap (le quai est à droite de la ligne).
local function cote(plan, arret) return arret.cap == plan.rails[arret.i].a and "R" or "L" end

local function voie_posee(l)
	local _, manquant = voie.verifier(l)
	if manquant then return nil, "la voie s'arrête en " .. plans.cle(manquant) .. " : finis-la d'abord (poser_voie)" end
	return true
end

-- Un train attend peut-être que les deux gares soient prêtes.
local function depart_possible(l)
	return voie.donner_le_depart(l) > 0 and " ; en voiture, le train part" or ""
end

local LIGNE = { type = "number", min = 1, max = 100000, requis = true }
local ENDROIT = { type = "enum", valeurs = { "depart", "arrivee", "gare1", "gare2" } }
local ENDROIT_REQUIS = { type = "enum", valeurs = ENDROIT.valeurs, requis = true }
local LIEU = { type = "lieu", requis = true }

-- Pierre ou bois : ce qui va avec le quartier d'Archi (charte.lua) au départ de la ligne.
local function style_du_quartier(pos)
	local pied = amebots.charte and amebots.charte.voulu(pos, "base")
	return pied and core.get_item_group(pied, "wood") + core.get_item_group(pied, "tree") > 0 and "bois" or "pierre"
end

M.liste = { "tracer_ligne", "poser_voie", "poser_element", "retirer_element", "mettre_en_service", "programmer_atc",
	"programmer_luaatc", "inspecter_ligne" }

M.defs = {
	tracer_ligne = {
		args = { depart = LIEU, arrivee = LIEU, nom = { type = "string", max = 40, requis = true },
			vitesse = { type = "number", min = plans.VITESSES[1], max = plans.VITESSES[2] },
			gares = { type = "number", min = 0, max = 2 }, trains = { type = "number", min = 1, max = 2 },
			style = { type = "enum", valeurs = { "pierre", "bois" } } },
		ligne = "tracer_ligne(depart, arrivee, nom, vitesse 4–10, gares 0–2 en route, trains 1–2 (2 : ils se croisent), "
			.. "style) — étudier, ouvrir le couloir",
		executer = function(bot, args, fini)
			local n = #voie.lignes(bot)
			if n >= amebots.cfg.max_lignes then return refus(("déjà %d ligne(s) à toi : c'est le maximum"):format(n)) end
			local nom = amebots.carnet.propre(args.nom, 40)
			if nom == "" then return refus("il lui faut un nom") end
			local p, raison = preparer(bot, args)
			if not p then return refus(raison) end
			lancer(bot, "tracer_ligne", { { op = "tracer", pos = p.a, a = p.a, b = p.b, nom = nom, faire = etape_tracer,
				deux = (args.trains or 1) >= 2,
				options = { vitesse = math.floor(args.vitesse or 8), passages = math.floor(args.gares or 0),
					style = args.style or style_du_quartier(p.a),
					nom = function(o) return core.registered_aliases[o] or o end } } }, fini,
				function(t) return resume(bot, t.ligne, p.remarques) end)
			return tache("tu étudies le terrain et tu cherches le meilleur tracé")
		end,
	},
	poser_voie = {
		args = { ligne = LIGNE, de_pk = { type = "number", min = 1, max = 1000 },
			a_pk = { type = "number", min = 1, max = 1000 } },
		ligne = "poser_voie(ligne, de_pk, a_pk) — ballast, ponts, tunnels et rails ; sans pk : la suite, 64 rails au plus",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local plan = voie.plan(l)
			local n = #plan.rails
			local posee = voie.suivre(l)
			local de = math.floor(args.de_pk or posee + 1)
			if not args.de_pk and posee >= n then
				local _, trou = voie.verifier(l)
				if not trou then return fait("la voie est posée d'un bout à l'autre") end
				local etapes, besoins = voie.etapes_croisement(l)
				local absent = manque(bot, besoins)
				if absent then return refus("pour la voie de croisement, il te manque " .. absent) end
				lancer(bot, "poser_voie", etapes, fini, function()
					local _, reste = voie.verifier(l)
					return reste and "la voie de croisement n'est pas finie : poser_voie encore"
						or "voie de croisement et aiguillages en place ; restent les gares (poser_element)"
				end)
				return tache("tu poses la voie de croisement et ses deux aiguillages")
			end
			local a = math.min(n, math.floor(args.a_pk or de + RAILS_MAX - 1), de + RAILS_MAX - 1)
			if de > n or a < de then return refus(("cette ligne va du pk 1 au pk %d"):format(n)) end
			-- d'un bout vers l'autre : il travaille debout sur la voie qu'il vient de poser
			if de > posee + 1 then return refus(("la voie n'arrive qu'au pk %d : continue de là"):format(posee)) end
			local etapes, besoins = voie.etapes_voie(l, de, a)
			if #etapes == 0 then return fait("ce morceau est déjà posé") end
			local absent = manque(bot, besoins)
			if absent then return refus("il te manque " .. absent) end
			lancer(bot, "poser_voie", etapes, fini, function(t)
				local fin, manquant = voie.verifier(l)
				local reste = t.manques and " ; des piles de pont restent hors de ta portée" or ""
				if fin >= n and manquant then
					return ("la voie est posée d'un bout à l'autre, %d rails%s ; reste la voie de croisement (poser_voie)")
						:format(n, reste)
				end
				if not manquant then
					amebots.esprit.memoire.ajouter(bot, ("J'ai posé toute la voie de la ligne « %s »."):format(l.nom))
					return ("la voie est posée d'un bout à l'autre, %d rails%s ; restent les gares (poser_element)"):format(n,
						reste)
				end
				return ("voie posée jusqu'au pk %d sur %d%s"):format(fin, n, reste)
			end)
			return tache(("tu poses la voie du pk %d au pk %d"):format(de, a))
		end,
	},
	poser_element = {
		args = { ligne = LIGNE, type = { type = "enum", requis = true,
				valeurs = { "heurtoir", "quai", "rail_atc", "rail_luaatc", "signal", "passage_niveau" } },
			endroit = ENDROIT, pk = { type = "number", min = 1, max = 1000 } },
		ligne = "poser_element(ligne, type, endroit depart|arrivee|gare1|gare2, pk) — équiper une gare ; pk : la croix",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local ok, non = voie_posee(l)
			if not ok then return refus(non) end
			local etapes, ou = {}, args.pk and "pk " .. math.floor(args.pk) or args.endroit
			if args.type == "quai" then
				if not args.endroit then return refus("à quelle gare ?") end
				local g, r = la_gare(l, args.endroit)
				if not g then return refus(r) end
				etapes, r = voie.etapes_quai(l, g)
				if not etapes then return refus(RAISONS[r] or r) end
				local besoins = {}
				for _, e in ipairs(etapes) do
					if e.nom and not voie.en_place(e.pos, e.nom) then besoins[e.nom] = (besoins[e.nom] or 0) + 1 end
				end
				if not next(besoins) then return fait("ce quai est déjà là") end
				local absent = manque(bot, besoins)
				if absent then return refus("il te manque " .. absent) end
			else
				local x = voie.ELEMENTS[args.type]
				if not rawget(core.registered_items, x.objet) then return refus("ça n'existe pas sur ce serveur") end
				local liste, r = places(l, args.type, args.endroit, args.pk)
				if not liste then return refus(r) end
				local neufs = 0
				for _, p in ipairs(liste) do
					if RAIL[args.type] then
						local e = voie.etape_rail(l, p.i, x.objet, x.rail, p.cap)
						if not voie.en_place(e.pos, e.nom, e.param2) then neufs = neufs + 1; etapes[#etapes + 1] = e end
					else
						if not voie.en_place(plans.a_cote(voie.plan(l).rails[p.i], -2), x.noeud) then
							neufs = neufs + 1
						end
						for _, e in ipairs(voie.etapes_a_cote(l, p.i, x)) do etapes[#etapes + 1] = e end
					end
				end
				if neufs == 0 then return fait("c'est déjà en place") end
				local absent = manque(bot, { [x.objet] = neufs })
				if absent then return refus("il te manque " .. absent) end
			end
			lancer(bot, "poser_element", etapes, fini, function()
				local suite = args.type == "rail_atc" and " ; programme-le (programmer_atc)"
					or args.type == "rail_luaatc" and " ; programme-le (programmer_luaatc)" or ""
				return ("%s en place (%s)%s"):format(args.type, ou, suite)
			end)
			return tache(("tu installes : %s (%s)"):format(args.type, ou))
		end,
	},
	retirer_element = {
		args = { ligne = LIGNE, type = { type = "enum", requis = true,
				valeurs = { "heurtoir", "rail_atc", "rail_luaatc", "signal", "passage_niveau", "train" } },
			endroit = ENDROIT, pk = { type = "number", min = 1, max = 1000 } },
		ligne = "retirer_element(ligne, type, endroit, pk) — reprendre un élément à toi, ou ton train",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			if args.type == "train" then
				if not l.trains[1] then return refus("aucun train sur cette ligne") end
				local ok, non = voie.retirer_train(l, l.trains[1])
				if not ok then return refus(non) end
				return fait("train retiré de la voie, ses wagons sont dans ton sac")
			end
			local x, etapes = voie.ELEMENTS[args.type], {}
			local liste, r = places(l, args.type, args.endroit, args.pk)
			if not liste then return refus(r) end
			if RAIL[args.type] then
				if #l.trains > 0 then return refus("un train roule sur cette ligne : retire-le d'abord") end
				for _, p in ipairs(liste) do
					local e = voie.etape_rail(l, p.i)
					local nom = plans.droit(x.rail, p.cap)
					if voie.en_place(e.pos, nom) then e.objet = plans.POSEUR; etapes[#etapes + 1] = e end
				end
				local absent = manque(bot, { [plans.POSEUR] = #etapes })
				if absent then return refus("pour refermer la voie, il te manque " .. absent) end
			else
				for _, p in ipairs(liste) do
					local pos = plans.a_cote(voie.plan(l).rails[p.i], -2)
					if voie.en_place(pos, x.noeud) then etapes[#etapes + 1] = voie.etape_reprendre(l, p.i, pos) end
				end
			end
			if #etapes == 0 then return refus("il n'y en a pas à cet endroit") end
			lancer(bot, "retirer_element", etapes, fini, function() return args.type .. " repris" end)
			return tache("tu démontes : " .. args.type)
		end,
	},
	mettre_en_service = {
		args = { ligne = LIGNE, locomotive = { type = "string", max = 80, requis = true },
			voiture = { type = "string", max = 80 }, voitures = { type = "number", min = 0, max = 6 } },
		ligne = "mettre_en_service(ligne, locomotive, voiture, voitures 0–6) — un train de ton sac, à quai au départ",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local ok, non = voie_posee(l)
			if not ok then return refus(non) end
			local croisement = voie.plan(l).evitement
			if #l.trains >= (croisement and 2 or 1) then
				return refus(croisement and "cette ligne a déjà ses deux trains" or "cette ligne a déjà son train")
			end
			local sac = amebots.actions.inventaire.get(bot):get_list("main")
			local loco, r = communs.dans_le_sac(sac, args.locomotive)
			if not loco then return refus(r) end
			local w = voie.wagon(loco)
			if not w then return refus(nom_de(loco) .. " ne roule pas sur des rails") end
			if not w.moteur then return refus(nom_de(loco) .. " n'a pas de moteur : il faut une locomotive") end
			local wagons, longueur, n = { loco }, w.longueur, math.floor(args.voitures or (args.voiture and 1 or 0))
			if n > 0 then
				if not args.voiture then return refus("quelle voiture ?") end
				local v, r2 = communs.dans_le_sac(sac, args.voiture)
				if not v then return refus(r2) end
				local wv = voie.wagon(v)
				if not wv then return refus(nom_de(v) .. " ne roule pas sur des rails") end
				for i = 1, n do wagons[i + 1] = v end
				longueur = longueur + n * wv.longueur
				local absent = manque(bot, v == loco and { [v] = n + 1 } or { [v] = n })
				if absent then return refus("il te manque " .. absent) end
			end
			-- tout le train à quai, deux rails libres derrière lui
			local avant = 4 + math.ceil(longueur)
			if avant > plans.GARE then return refus("trop long pour le quai : moins de voitures") end
			local plan = voie.plan(l)
			local e = voie.sur_la_voie(l, math.max(1, avant - 2), { op = "train", pos = { x = plan.rails[avant].x,
				y = plan.rails[avant].y, z = plan.rails[avant].z }, ligne = l, avant = avant, wagons = wagons, a_l_ecart = true,
				faire = voie.etape_train })
			lancer(bot, "mettre_en_service", { e }, fini, function()
				local suite = depart_possible(l)
				if suite == "" then
					local _, bout = voie.bouts_prets(l)
					suite = (" ; il attend : rien n'arrête encore les trains (%s : poser_element rail_atc, puis "
						.. "programmer_atc)"):format(bout or "?")
				end
				return ("train de %d véhicule(s) à quai%s"):format(#wagons, suite)
			end)
			return tache("tu amènes le train à quai")
		end,
	},
	programmer_atc = {
		args = { ligne = LIGNE, endroit = ENDROIT_REQUIS, commande = { type = "string", max = 60 } },
		ligne = "programmer_atc(ligne, endroit, commande) — ce que fait le train qui arrive (B0 W OL D10 OC D1 R SM)",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local g, r = la_gare(l, args.endroit)
			if not g then return refus(r) end
			local plan, etapes, dites = voie.plan(l), {}, nil
			for _, a in ipairs(g.arrets) do
				local prefixe = voie.ELEMENTS.rail_atc.rail
				if not voie.en_place(plan.rails[a.i], (plans.droit(prefixe, a.cap))) then
					return refus("il n'y a pas de rail ATC à cette gare (poser_element, type rail_atc)")
				end
				local commande, non = plans.commande_atc(args.commande, plan.vitesse, #g.arrets == 1, cote(plan, a))
				if not commande then return refus(non) end
				dites = dites or commande
				etapes[#etapes + 1] = voie.etape_atc(l, a.i, commande)
			end
			lancer(bot, "programmer_atc", etapes, fini, function()
				return ("rail ATC programmé (%s) : %s%s"):format(args.endroit, dites, depart_possible(l))
			end)
			return tache("tu règles l'arrêt en gare")
		end,
	},
	programmer_luaatc = {
		args = { ligne = LIGNE, endroit = ENDROIT_REQUIS, modele = { type = "enum", valeurs = modeles.noms(), requis = true },
			annonce = { type = "string", max = 40 }, attente = { type = "number", min = 3, max = 120 } },
		ligne = "programmer_luaatc(ligne, endroit, modele terminus|passage, annonce, attente) — arrêt avec annonce",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			if not core.check_player_privs(bot, { atlatc = true }) then return refus("tu n'as pas le privilège atlatc") end
			local g, r = la_gare(l, args.endroit)
			if not g then return refus(r) end
			local terminus = #g.arrets == 1
			if modeles.MODELES[args.modele].terminus ~= terminus then
				return refus(terminus and "ici, au bout de la ligne : modèle terminus" or "ici, en route : modèle passage")
			end
			local annonce = modeles.annonce(amebots.dialogue.nettoyer_sortie(args.annonce or "") or "")
			if annonce == "" then annonce = l.nom end
			local plan, etapes = voie.plan(l), {}
			for _, a in ipairs(g.arrets) do
				if not voie.en_place(plan.rails[a.i], (plans.droit(voie.ELEMENTS.rail_luaatc.rail, a.cap))) then
					return refus("il n'y a pas de rail LuaATC à cette gare (poser_element, type rail_luaatc)")
				end
				local code, non = modeles.programme(args.modele, { annonce = annonce, attente = args.attente,
					vitesse = plan.vitesse, cote = cote(plan, a) })
				if not code then return refus(non) end
				etapes[#etapes + 1] = voie.etape_luaatc(l, a.i, code)
			end
			lancer(bot, "programmer_luaatc", etapes, fini, function()
				return ("rail LuaATC programmé (%s), annonce « %s »%s"):format(args.endroit, annonce, depart_possible(l))
			end)
			return tache("tu règles l'arrêt en gare")
		end,
	},
	inspecter_ligne = {
		args = { ligne = LIGNE },
		ligne = "inspecter_ligne(ligne) — voie, gares, trains, arrivées",
		executer = function(bot, args)
			local l, raison = voie.ligne(bot, args.ligne)
			if not l then return refus(raison) end
			local plan = voie.plan(l)
			local n = voie.verifier(l)
			local t = { ("ligne n° %d « %s »"):format(l.id, l.nom) }
			t[2] = n < #plan.rails and ("voie posée jusqu'au pk %d sur %d"):format(n, #plan.rails)
				or ("voie d'un seul tenant, %d rails"):format(n)
			if plan.evitement then
				t[#t + 1] = voie.manque_croisement(l) and "voie de croisement à finir (poser_voie)"
					or "voie de croisement en place, pour deux trains"
			end
			for _, g in ipairs(plan.gares) do
				local quai = plans.a_cote(plan.rails[g.de], 2)
				t[#t + 1] = ("%s : %s, %s"):format(g.nom, voie.en_place(quai, plans.BORDURE) and "quai" or "pas de quai",
					voie.programme(l, g.arrets[1].i) and "les trains s'y arrêtent" or "rien n'arrête les trains")
			end
			if #l.trains == 0 then t[#t + 1] = "aucun train" end
			for _, f in ipairs(l.trains) do
				local id, train = voie.vivant(f)
				if not id then t[#t + 1] = "un train a disparu"
				else
					local i = voie.rang_du_train(l, train)
					t[#t + 1] = ("train de %d véhicule(s), pk %s, %s"):format(#f.wagons, i or "?", f.retenu
						and (f.retenu.pourquoi == "voie" and "arrêté : quelqu'un sur la voie"
							or f.retenu.pourquoi == "croisement" and "attend l'autre train" or "arrêté")
						or train.velocity > 0 and ("%.1f blocs/s"):format(train.velocity)
						or f.parti and "à l'arrêt en gare" or "attend son premier départ")
				end
			end
			t[#t + 1] = ("%d arrivée(s) en gare depuis le début"):format(l.voyages)
			if not voie.zones_ouvertes(l) then t[#t + 1] = "son couloir a été fermé" end
			return fait(table.concat(t, " ; "))
		end,
	},
}

-- Fermer le couloir d'une ligne (outil fermer_zone) : seulement si aucun rail n'y est posé ; le tracé est oublié.
-- Renvoie vrai, ou nil, raison.
function M.abandonner(bot, id)
	local l = voie.de_la_zone(id)
	if not l or l.bot ~= bot then return nil, S("ce n'est pas à toi") end
	for _, r in ipairs(voie.plan(l).rails) do
		core.load_area(r)
		if voie.est_rail(core.get_node(r).name) then
			return nil, S("ta ligne « @1 » y est posée : pour la démonter, demande à la Reine", l.nom)
		end
	end
	for _, z in ipairs(l.zones) do amebots.zones.fermer(z) end
	voie.oublier(l)
	return true
end

return M
