-- Outils de Treuil (docs/OUTILS.md §10 ; jalon J9b) : étudier et tracer une ligne de télésiège, la construire, la
-- motoriser, la faire tourner, y accrocher des sièges, l'entretenir. Le modèle dit d'où à où ; telesieges.lua calcule
-- chaque case, corps/telesiege.lua les pose par garde.lua. Donnés seulement si chair_lift et power_generators sont là.
local communs = dofile(amebots.modpath .. "/outils/communs.lua")

local M = {}
local S = core.get_translator("amebots")
local ts = amebots.telesiege
local plans = ts.plans

local function texte(s) return core.get_translated_string("fr", tostring(s or "")) end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function fait(r) return { ok = true, resume = texte(r), duree = "instant" } end
local function nom_de(n) return amebots.savoir and amebots.savoir().nom(n) or n end
local function en_clair(p) return ("%d,%d,%d"):format(p.x, p.y, p.z) end

function M.disponible() return ts.disponible() and amebots.cfg.max_telesieges > 0 end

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

-- Une station qui tomberait dans la zone d'un autre, ou à la base, se met au bord, dans l'axe de la ligne : « de la
-- base à la mine » veut dire de l'une à l'autre, pas au milieu des lits. p, dir : la station et le sens où la pousser ;
-- derriere, cote : ce qu'elle occupe derrière elle, et de chaque côté.
local ECART_MAX = 64
local function hors_des_autres(bot, p, dir, derriere, cote)
	local lx, lz = math.abs(dir.z) * cote, math.abs(dir.x) * cote
	for k = 0, ECART_MAX do
		local q = { x = p.x + k * dir.x, y = p.y, z = p.z + k * dir.z }
		local x1, x2 = q.x - derriere * dir.x, q.x + 3 * dir.x
		local z1, z2 = q.z - derriere * dir.z, q.z + 3 * dir.z
		local a = { x = math.min(x1, x2) - lx, y = p.y - 8, z = math.min(z1, z2) - lz }
		local b = { x = math.max(x1, x2) + lx, y = p.y + 16, z = math.max(z1, z2) + lz }
		local libre = true
		for _, z in pairs(amebots.zones.zones()) do
			if (z.bot ~= bot or z.type == "base") and z.type ~= "bois" and amebots.zones.chevauche(a, b, z.p1, z.p2) then
				libre = false
			end
		end
		if libre then return q, k end
	end
end

local function sens(a, b)
	if math.abs(b.x - a.x) >= math.abs(b.z - a.z) then return { x = b.x > a.x and 1 or -1, y = 0, z = 0 } end
	return { x = 0, y = 0, z = b.z > a.z and 1 or -1 }
end

-- Étudie un tracé : plan, remarques ; ou nil, raison.
local function etudier(bot, args)
	local de, r1 = communs.lieu(bot, args.depart)
	if not de then return nil, r1 end
	local a, r2 = communs.lieu(bot, args.arrivee)
	if not a then return nil, r2 end
	de, a = vector.round(de), vector.round(a)
	for _, p in ipairs({ de, a }) do
		if not amebots.presence.dans_territoire(p) then return nil, S("hors du territoire des AmeBots") end
	end
	if vector.distance(de, a) > 2 * ECART_MAX + amebots.cfg.telesiege_longueur_max then
		return nil, ("trop loin : %d blocs entre les stations au plus"):format(amebots.cfg.telesiege_longueur_max)
	end
	local remarques, dir = {}, sens(de, a)
	local de2, k1 = hors_des_autres(bot, de, dir, 13, 7)
	if not de2 then return nil, S("pas de place pour une station au départ") end
	-- la seconde jambe, s'il y en a une, arrive par le petit côté
	local forme = plans.forme(de2, a)
	local coude = forme and forme.jambes[2]
	local petit = dir.x ~= 0 and { x = 0, y = 0, z = a.z > de.z and -1 or 1 }
		or { x = a.x > de.x and -1 or 1, y = 0, z = 0 }
	local a2, k2 = hors_des_autres(bot, a, coude and petit or vector.multiply(dir, -1), 3, 4)
	if not a2 then return nil, S("pas de place pour une station à l'arrivée") end
	if k1 > 0 then remarques[#remarques + 1] = ("départ avancé de %d blocs, au bord de la zone"):format(k1) end
	if k2 > 0 then remarques[#remarques + 1] = ("arrivée avancée de %d blocs, au bord de la zone"):format(k2) end
	local plan, raison = plans.compiler(de2, a2, ts.monde(de2, a2))
	if not plan then return nil, raison end
	if plan.decalage > 0 then
		remarques[#remarques + 1] = ("arrivée décalée de %d blocs pour rester dans l'axe"):format(plan.decalage)
	end
	local fiche = amebots.fiches.par_nom[bot]
	for _, z in ipairs(plan.zones) do
		local non = amebots.zones.refus_ouverture(fiche, "telesiege", z[1], z[2])
		if non then return nil, non end
	end
	return plan, remarques
end

local function resume(bot, plan, remarques)
	local t = { ("%s de %d segments de câble, %d pylônes, dénivelé %d ; départ %s, arrivée %s"):format(
		plan.coude and "ligne en équerre" or "ligne droite", plan.longueur, plan.pylones, plan.denivele,
		en_clair(plan.montee), en_clair(plan.arrivee)) }
	t[2] = ("le câble passe au plus haut à %d blocs du sol"):format(plan.haut_max)
	if #plan.couper > 0 then t[#t + 1] = ("%d feuilles ou troncs à couper"):format(#plan.couper) end
	for _, r in ipairs(remarques) do t[#t + 1] = r end
	t[#t + 1] = ("il faut %s, puis pour le moteur %s"):format(liste_en_clair(plan.besoins),
		liste_en_clair(plan.besoins_moteur))
	local tout = {}
	for _, b in ipairs({ plan.besoins, plan.besoins_moteur }) do
		for n, k in pairs(b) do tout[n] = (tout[n] or 0) + k end
	end
	local absent = manque(bot, tout)
	t[#t + 1] = absent and ("il te manque " .. absent) or "tu as tout ce qu'il faut"
	return table.concat(t, " ; ")
end

-- Zones encore ouvertes ? L'administratrice peut les avoir fermées.
local function zones_ouvertes(l)
	for _, id in ipairs(l.zones) do if not amebots.zones.zones()[tostring(id)] then return false end end
	return true
end

-- La ligne demandée, prête à être travaillée ; ou nil, raison.
local function la_ligne(bot, args)
	local l, raison = ts.ligne(bot, args.telesiege)
	if not l then return nil, raison end
	if not zones_ouvertes(l) then return nil, S("la zone de ce télésiège a été fermée : demande à la Reine") end
	return l
end

local function a_l_arret(l)
	local s = ts.etat(l)
	if s.ouvert or s.vitesse > 0 then return nil, S("la ligne tourne : arrête-la d'abord (piloter_telesiege)") end
	return true
end

local function lancer(bot, nom, etapes, fini, bilan)
	return amebots.taches.lancer(bot, nom, etapes, function(ok, raison, t)
		if ok and t.sautees > 0 then ok, raison = false, t.derniere end
		fini(ok, ok and bilan(t) or texte(raison))
	end)
end

-- À qui demander le courant : le bot qui sait relier une machine.
local function electricien(bot)
	for _, f in ipairs(amebots.fiches.liste) do
		for _, o in ipairs(f.outils) do if o == "relier" and f.nom ~= bot then return f end end
	end
end

M.liste = { "etudier_trace", "tracer_telesiege", "construire_telesiege", "motoriser", "piloter_telesiege",
	"poser_sieges", "retirer_sieges", "entretenir", "inspecter_telesiege" }

local LIEU = { type = "lieu", requis = true }
local LIGNE = { type = "number", min = 1, max = 100000, requis = true }

M.defs = {
	etudier_trace = {
		args = { depart = LIEU, arrivee = LIEU },
		ligne = "etudier_trace(depart, arrivee) — un télésiège passerait-il là ? hauteurs, matériel",
		executer = function(bot, args)
			local plan, r = etudier(bot, args)
			if not plan then return refus(r) end
			return fait("faisable : " .. resume(bot, plan, r))
		end,
	},
	tracer_telesiege = {
		args = { depart = LIEU, arrivee = LIEU, nom = { type = "string", max = 40, requis = true } },
		ligne = "tracer_telesiege(depart, arrivee, nom) — arrêter le tracé, ouvrir son couloir",
		executer = function(bot, args)
			local n = #ts.lignes(bot)
			if n >= amebots.cfg.max_telesieges then
				return refus(("déjà %d télésiège(s) à toi : c'est le maximum"):format(n))
			end
			local nom = amebots.carnet.propre(args.nom, 40) -- il ira dans la commande à Inge, donc dans son prompt
			if nom == "" then return refus("il lui faut un nom") end
			local plan, r = etudier(bot, args)
			if not plan then return refus(r) end
			local fiche, ids = amebots.fiches.par_nom[bot], {}
			for i, z in ipairs(plan.zones) do ids[i] = amebots.zones.ouvrir(fiche, "telesiege", z[1], z[2], {}, bot).id end
			local l = ts.noter(bot, nom, plan, ids)
			amebots.zones.repere(ts.repere(l), plan.montee)
			amebots.zones.repere(ts.repere(l, ":arrivee"), plan.arrivee)
			core.log("action", ("[amebots] %s trace le télésiège %d « %s », %d segments"):format(bot, l.id, l.nom,
				plan.longueur))
			return fait(("télésiège n° %d « %s » tracé (repères « %s » et « %s:arrivee ») : %s"):format(l.id, l.nom,
				ts.repere(l), ts.repere(l), resume(bot, plan, r)))
		end,
	},
	construire_telesiege = {
		args = { telesiege = LIGNE },
		ligne = "construire_telesiege(telesiege) — pylônes et câble",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local calme, non = a_l_arret(l)
			if not calme then return refus(non) end
			if #ts.sieges(l) > 0 then
				return refus("il reste des sièges sur la ligne : reprends-les d'abord (retirer_sieges)")
			end
			local plan = ts.plan(l)
			local boucle = ts.boucle(l)
			if boucle.ferme then
				l.batie = true
				ts.sauver()
				return fait("la boucle est déjà fermée : rien à poser")
			end
			local absent = manque(bot, ts.besoins(plan))
			if absent then return refus("il te manque " .. absent) end
			l.essayee, l.essayee_par = nil, nil
			lancer(bot, "construire_telesiege", ts.etapes_construire(l), fini, function()
				local b = ts.boucle(l)
				if not b.ferme then return "tout est posé, mais la boucle ne se ferme pas en " .. plans.cle(b.rupture) end
				l.batie = true
				ts.sauver()
				amebots.esprit.memoire.ajouter(bot, ("J'ai construit le télésiège « %s »."):format(l.nom))
				return ("télésiège n° %d : boucle fermée, %d segments ; il lui faut un moteur (motoriser)"):format(l.id,
					#b.cases)
			end)
			return { ok = true, duree = "tache", resume = ("au travail : %d pylônes, %d segments"):format(plan.pylones,
				plan.longueur) }
		end,
	},
	motoriser = {
		args = { telesiege = LIGNE },
		ligne = "motoriser(telesiege) — moteur électrique et arbres ; courant demandé",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			if not l.batie then return refus("construis d'abord la ligne (construire_telesiege)") end
			local calme, non = a_l_arret(l)
			if not calme then return refus(non) end
			local plan, inv = ts.plan(l), amebots.actions.inventaire
			-- le moteur prévu ; à défaut, un plus fort de son sac
			local moteur = plans.MOTEURS[plan.fort and 2 or 1]
			local posable = amebots.machines.catalogue.role(core.get_node(plan.moteur_pos).name)
			if posable then moteur = amebots.machines.catalogue.CATALOGUE[posable].noeud
			elseif inv.porte(bot, moteur) == 0 and inv.porte(bot, plans.MOTEURS[2]) > 0 then moteur = plans.MOTEURS[2] end
			local besoins = {}
			for _, x in ipairs(plan.moteur) do
				local nom = vector.equals(x.pos, plan.moteur_pos) and moteur or x.nom
				if not ts.en_place(x.pos, nom) then besoins[nom] = (besoins[nom] or 0) + 1 end
			end
			local absent = manque(bot, besoins)
			if absent then return refus("il te manque " .. absent) end
			lancer(bot, "motoriser", ts.etapes_moteur(l, moteur), fini, function()
				l.motorisee = true
				ts.sauver()
				amebots.zones.repere(ts.repere(l, ":moteur"), plan.moteur_pos)
				local eu = ts.etat(l).demande
				local qui = electricien(bot)
				local c = qui and amebots.collab.commander({ de = bot, pour = qui.nom, type = "travaux",
					travaux = ("amener %d EU basse tension au moteur du télésiège « %s »"):format(eu, l.nom),
					lieu = ts.repere(l, ":moteur"), pos = plan.moteur_pos })
				return ("moteur posé en %s ; il lui faut %d EU basse tension"):format(en_clair(plan.moteur_pos), eu)
					.. (c and (" : commande n° %d passée à %s"):format(c.id, qui.surnom) or "")
			end)
			return { ok = true, duree = "tache", resume = "tu montes le moteur derrière la roue" }
		end,
	},
	piloter_telesiege = {
		args = { telesiege = LIGNE, operation = { type = "enum", valeurs = { "marche", "arret" }, requis = true } },
		ligne = "piloter_telesiege(telesiege, operation marche|arret) — la lancer, l'arrêter",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local plan, s = ts.plan(l), ts.etat(l)
			if not s.moteur then return refus("cette ligne n'a pas de moteur (motoriser)") end
			local e = ts.etape(l, { op = args.operation, pos = plan.moteur_pos })
			if args.operation == "arret" then
				if not s.ouvert and s.vitesse == 0 then return fait("la ligne est déjà arrêtée") end
				e.faire = ts.etape_arret
			else
				local b = ts.boucle(l)
				if not b.ferme then
					return refus("la boucle n'est pas fermée : il manque un segment en " .. plans.cle(b.rupture))
				end
				if s.ouvert and s.vitesse > 0 then return fait(("la ligne tourne déjà, %.1f blocs/s"):format(s.vitesse)) end
				if #ts.sieges(l) > 0 and not l.essayee then
					return refus("il reste des sièges d'avant sur une ligne pas essayée : reprends-les d'abord (retirer_sieges)")
				end
				e.faire = ts.etape_marche
			end
			local t = lancer(bot, "piloter_telesiege", { e }, fini, function()
				if args.operation == "arret" then return ("télésiège n° %d arrêté"):format(l.id) end
				return ("télésiège n° %d en marche, %.1f blocs/s%s"):format(l.id, ts.etat(l).vitesse,
					l.essayee and "" or " ; aucun siège n'a encore fait le tour (poser_sieges)")
			end)
			t.tenir = { plan.moteur_pos, plan.roue }
			t.nettoyer = function() -- arrêté pendant l'élan : une ligne à moitié lancée ne reste pas sans personne
				if args.operation == "marche" and not t.lancee then ts.eteindre(l) end
			end
			return { ok = true, duree = "tache", resume = args.operation == "arret" and "tu arrêtes la ligne"
				or "tu lances le moteur" }
		end,
	},
	poser_sieges = {
		args = { telesiege = LIGNE, nombre = { type = "number", min = 1, max = 8, requis = true } },
		ligne = "poser_sieges(telesiege, nombre 1–8) — un siège d'essai fait le tour, puis les autres",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local plan, s = ts.plan(l), ts.etat(l)
			if not s.ouvert or s.vitesse <= 0 then
				return refus("la ligne est arrêtée : lance-la d'abord (piloter_telesiege)")
			end
			local n, deja = math.floor(args.nombre), #ts.sieges(l)
			if deja + n > 8 then return refus(("huit sièges au plus, il y en a déjà %d"):format(deja)) end
			local absent = manque(bot, { [plans.SIEGE] = n })
			if absent then return refus("il te manque " .. absent) end
			local case, etapes = ts.case_embarquement(plan), {}
			for i = 1, n do
				etapes[i] = ts.etape(l, { op = "siege", pos = case,
					faire = i == 1 and not l.essayee and ts.etape_essai or ts.etape_siege })
			end
			local t = lancer(bot, "poser_sieges", etapes, fini, function(t)
				local tour = t.tour and ("le siège d'essai a fait le tour en %d s sans tomber ; "):format(t.tour) or ""
				return ("%s%d siège(s) posé(s)%s"):format(tour, n, l.essayee_par and " : on peut monter"
					or (" ; demande à un collègue d'y faire un tour (commander, type aide, lieu %s)"):format(ts.repere(l)))
			end)
			t.tenir = { plan.moteur_pos, plan.roue }
			t.nettoyer = function() -- essai interrompu (arrêt, pause) : la ligne ne tourne pas avec un siège jamais essayé
				if not l.essayee then ts.eteindre(l) end
			end
			t.attente = math.max(4, plan.longueur / math.max(0.5, s.vitesse) / (n + 1)) -- répartis sur un tour
			return { ok = true, duree = "tache", resume = l.essayee and "tu accroches les sièges"
				or "tu accroches un siège d'essai et tu le suis des yeux" }
		end,
	},
	retirer_sieges = {
		args = { telesiege = LIGNE },
		ligne = "retirer_sieges(telesiege) — reprendre les sièges vides, ligne arrêtée",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local calme, non = a_l_arret(l)
			if not calme then return refus(non) end
			-- toute la ligne d'abord : un siège arrêté au loin ne se voit que si la carte y est éveillée
			local regarder = { op = "regarder", pos = ts.plan(l).montee, ligne = l, faire = ts.etape_regarder }
			regarder.ensuite = function(_, t, vus)
				local n = 0
				for _, s in pairs(vus) do if s.a_nous then n = n + 1 end end
				if n == 0 then return "arret", S("aucun siège à toi sur cette ligne") end
				local suite = {}
				for g, s in pairs(vus) do
					if s.a_nous then
						suite[#suite + 1] = ts.etape(l, { op = "reprendre", pos = vector.round(s.pos), guid = g,
							faire = ts.etape_reprendre })
					end
				end
				table.sort(suite, function(x, y)
					if x.pos.x ~= y.pos.x then return x.pos.x < y.pos.x end
					if x.pos.z ~= y.pos.z then return x.pos.z < y.pos.z end
					return x.guid < y.guid
				end)
				for _, x in ipairs(suite) do t.etapes[#t.etapes + 1] = x end
				t.tenir = {}
				return "suivante"
			end
			lancer(bot, "retirer_sieges", { regarder }, fini, function(t)
				local laisses = t.occupes and (", %d occupé(s) laissé(s)"):format(t.occupes) or ""
				return ("%d siège(s) repris%s"):format(t.repris or 0, laisses)
			end)
			return { ok = true, duree = "tache", resume = "tu regardes le long de la ligne, puis tu reprends tes sièges" }
		end,
	},
	entretenir = {
		args = { telesiege = LIGNE },
		ligne = "entretenir(telesiege) — graisser : elle va plus vite",
		executer = function(bot, args, fini)
			local l, raison = la_ligne(bot, args)
			if not l then return refus(raison) end
			local sec = {}
			for _, g in ipairs(ts.a_graisser(l)) do
				if g.reste < 0.5 then
					sec[#sec + 1] = ts.etape(l, { op = "graisser", pos = g.pos, faire = ts.etape_graisser })
				end
			end
			if #sec == 0 then return fait("tout est déjà graissé, ou rien ne se graisse encore") end
			if not ts.graisse(bot) then return refus("il te faut de la graisse, dans ton sac") end
			lancer(bot, "entretenir", sec, fini, function(t) return ("%d pièce(s) graissée(s)"):format(t.graisses or 0) end)
			return { ok = true, duree = "tache", resume = ("%d pièce(s) à graisser"):format(#sec) }
		end,
	},
	inspecter_telesiege = {
		args = { telesiege = LIGNE },
		ligne = "inspecter_telesiege(telesiege) — boucle, vitesse, courant, graisse, sièges",
		executer = function(bot, args)
			local l, raison = ts.ligne(bot, args.telesiege)
			if not l then return refus(raison) end
			local b, s, t = ts.boucle(l), ts.etat(l), {}
			t[1] = ("télésiège n° %d « %s »"):format(l.id, l.nom)
			if b.ferme then t[2] = ("boucle fermée, %d segments"):format(#b.cases)
			else t[2] = (b.absente and "carte pas chargée en " or "il manque un segment en ") .. plans.cle(b.rupture) end
			if not s.moteur then t[#t + 1] = "pas de moteur"
			else
				t[#t + 1] = ("moteur %s, %d EU reçus pour %d"):format(s.ouvert and "en marche" or "coupé", s.eu, s.demande)
				t[#t + 1] = s.vitesse > 0 and ("le câble file à %.1f blocs/s"):format(s.vitesse) or "le câble est immobile"
				local secs = 0
				for _, g in ipairs(ts.a_graisser(l)) do if g.reste < 0.1 then secs = secs + 1 end end
				t[#t + 1] = secs > 0 and ("%d pièce(s) sans graisse"):format(secs) or "bien graissé"
			end
			local sieges, assis = ts.sieges(l), #ts.passagers(l)
			t[#t + 1] = ("%d siège(s) en vue%s"):format(#sieges, assis > 0 and (", %d passager(s)"):format(assis) or "")
			if l.chutes > 0 then t[#t + 1] = ("%d chute(s) de siège depuis le début"):format(l.chutes) end
			local par = l.essayee_par and amebots.fiches.par_nom[l.essayee_par]
			t[#t + 1] = not l.essayee and "pas encore essayée : personne ne monte"
				or par and ("essayée par %s : on peut monter"):format(par.surnom) or "essayée à vide : on peut monter"
			if not zones_ouvertes(l) then t[#t + 1] = "sa zone a été fermée" end
			return fait(table.concat(t, " ; "))
		end,
	},
}

-- Un collègue essaie la ligne (commande d'aide, outils/collab.lua) : il va à la station, s'assoit, fait le tour,
-- descend et rentre. Invité le temps du tour dans les zones de la ligne. c : la commande ; fini(ok, texte).
function M.faire_un_tour(bot, c, fini)
	local l = ts.ligne(c.de, c.telesiege)
	local hote = amebots.fiches.par_nom[c.de].surnom
	if not l or not zones_ouvertes(l) then return refus(("le télésiège de %s n'est plus là"):format(hote)) end
	if ts.etat(l).vitesse <= 0 or not l.essayee then
		return refus(("la ligne est arrêtée : %s doit d'abord la lancer"):format(hote))
	end
	local plan, maison = ts.plan(l), amebots.presence.place_base(bot)
	ts.inviter(l, bot)
	local etapes = { { op = "monter", pos = plan.montee, depuis = plan.montee, ligne = l, faire = ts.etape_monter },
		-- l'autre l'apprend dès qu'il est descendu, sans attendre qu'il soit rentré
		{ op = "tour", pos = plan.montee, ligne = l, faire = ts.etape_tour, apres = function()
			amebots.collab.livree(c.id, 0, false)
		end } }
	if maison then etapes[3] = { op = "passer", pos = maison, depuis = maison } end
	local t = amebots.taches.lancer(bot, "essayer_telesiege", etapes, function(ok, raison, t)
		if not t.tour then return fini(false, texte(raison or t.derniere)) end -- (le retour à la base ne compte pas)
		fini(true, ("tu as fait le tour du télésiège de %s, assis, en %d s"):format(hote, t.tour))
	end)
	t.nettoyer = function() -- quoi qu'il arrive : arrêt, pause, chute
		ts.descendre(bot)
		ts.desinviter(l, bot)
	end
	return { ok = true, duree = "tache", resume = ("tu vas t'asseoir sur le télésiège de %s"):format(hote) }
end

-- Fermer la zone d'une ligne (outil fermer_zone) : seulement si rien n'y est bâti ; la ligne est alors oubliée. Renvoie
-- vrai, ou nil, raison ; rien du tout si cette zone n'est pas celle d'un télésiège.
function M.abandonner(bot, id)
	local l = ts.de_la_zone(id)
	if not l or l.bot ~= bot then return end
	local plan = ts.plan(l)
	for _, x in ipairs(plan.pieces) do
		core.load_area(x.pos)
		if core.get_node(x.pos).name:find("^chair_lift:") then
			return nil, S("ton télésiège « @1 » y est bâti : pour le démonter, demande à la Reine", l.nom)
		end
	end
	for _, z in ipairs(l.zones) do amebots.zones.fermer(z) end
	ts.oublier(l)
	return true
end

return M
