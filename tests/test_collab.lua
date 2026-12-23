-- Commandes entre bots (jalon J8) : tableau (logique pure), outils, livraisons, réservations, invitations. Le trajet
-- et les vrais inventaires : tests/integration.
local T = ...
local C = "AmeBot-Fermier1" -- client : Sillon
local F = "AmeBot-Miner1"   -- fournisseur : Pioche
local ARCHI, GALENE = "AmeBot-Builder1", "AmeBot-Miner2"
local NOMS = { surnom = function(b) return b end, objet = function(o) return o end }

local function objets(de, pour, objet, n)
	return { de = de, pour = pour, type = "objets", objet = objet, quantite = n }
end

T.describe("commandes : tableau (logique pure)", function()
	T.env()
	local M = amebots.collab

	T.it("ouverte, acceptée, livrée en deux fois ; l'ordre d'affichage : à livrer, à accepter, les siennes", function()
		local d = M.nouveau()
		local a = M.ajouter(d, objets("A", "B", "fer", 6), 100)
		T.eq(a.statut, "ouverte")
		M.ajouter(d, objets("B", "A", "pain", 2), 101)
		M.ajouter(d, objets("C", "B", "bois", 1), 102)
		T.ok(M.repondre(d, 3, "B", true, "", 110))
		local l = M.pour(d, "B")
		T.eq(l[1].id .. "," .. l[2].id .. "," .. l[3].id, "3,1,2")
		T.ok(M.repondre(d, 1, "B", true, "", 111))
		T.eq(M.compter(a, 4, false, 120), 2)
		T.eq(a.statut, "acceptee")
		T.eq(M.compter(a, 2, true, 121), 0)
		T.eq(a.statut, "livree")
		T.contains(M.ligne(a, "A", NOMS), "2 t'attendent à l'entrepôt")
	end)

	T.it("droits : seul le destinataire accepte ; seul l'auteur annule ; un tiers ne touche à rien", function()
		local d = M.nouveau()
		M.ajouter(d, objets("A", "B", "fer", 6), 100)
		T.eq(M.repondre(d, 1, "C", true, "", 101), nil)
		T.eq(M.repondre(d, 1, "A", true, "", 101), nil, "on n'accepte pas sa propre commande")
		T.eq(M.repondre(d, 1, "A", false, "", 101).statut, "annulee")
		T.eq(M.repondre(d, 1, "B", true, "", 102), nil, "déjà finie")
	end)

	T.it("bornes : pas de doublon, 5 en cours par bot, un refus vaut une demi-heure", function()
		local d = M.nouveau()
		M.ajouter(d, objets("A", "B", "fer", 6), 100)
		T.eq(M.ajouter(d, objets("A", "B", "fer", 9), 101), nil, "doublon")
		M.repondre(d, 1, "B", false, "pas le temps", 200)
		T.eq(M.ajouter(d, objets("A", "B", "fer", 6), 300), nil, "il vient de refuser")
		T.ok(M.ajouter(d, objets("A", "C", "fer", 6), 300), "à un autre, oui")
		T.ok(M.ajouter(d, objets("A", "B", "fer", 6), 200 + 1801), "plus tard, oui")
		for i = 1, 3 do T.ok(M.ajouter(d, objets("A", "B", "x" .. i, 1), 3000)) end
		T.eq(M.ajouter(d, objets("A", "B", "y", 1), 3000), nil, "la sixième")
	end)

	T.it("purge : finies après un jour, sans suite après trois jours, 100 au plus", function()
		local d = M.nouveau()
		M.ajouter(d, objets("A", "B", "fer", 6), 0)
		M.ajouter(d, objets("A", "B", "bois", 6), 0)
		M.repondre(d, 1, "B", false, "", 10)
		M.purger(d, 86400 + 11)
		T.eq(#d.liste, 1)
		T.eq(#M.purger(d, 3 * 86400 + 1), 1, "sans nouvelle : annulée")
		T.eq(M.trouver(d, 2).statut, "annulee")
		for i = 1, 130 do
			d.liste[#d.liste + 1] = { id = 100 + i, de = "A", pour = "B", statut = "livree", maj = 3 * 86400 }
		end
		M.purger(d, 3 * 86400 + 2)
		T.eq(#d.liste, 100)
	end)

	T.it("réservation : ce qui attend un client n'est pas à prendre par un autre", function()
		local d = M.nouveau()
		local a = M.ajouter(d, objets("A", "B", "fer", 6), 0)
		M.compter(a, 6, true, 1)
		T.eq(M.reserve(d, "fer", "C"), 6)
		T.eq(M.reserve(d, "fer", "A"), 0, "pour lui, tout est libre")
		M.retirer(d, "A", "fer", 4)
		T.eq(M.reserve(d, "fer", "C"), 2)
	end)
end)

-- Banc : Sillon et Pioche à deux pas l'un de l'autre dans la base commune ; le trajet est instantané.
local function banc()
	local env = T.env({ settings = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye" } })
	local b = { env = env, pos = { [C] = { x = 0, y = 9, z = 0 }, [F] = { x = 2, y = 9, z = 0 },
		[ARCHI] = { x = 0, y = 9, z = 2 }, [GALENE] = { x = 0, y = 9, z = -2 } }, evenements = {} }
	amebots.presence.entite.objet = function(n)
		return b.pos[n] and { get_pos = function() return b.pos[n] end, set_yaw = function() end } or nil
	end
	amebots.deplacement.aller = function(bot, cible, _, rappel)
		b.pos[bot] = { x = cible.x, y = cible.y, z = cible.z }
		rappel(true)
		return true
	end
	amebots.zones.humain_proche = function() return false end
	for n in pairs(b.pos) do amebots.etat.bot(amebots.e, n).present = true end
	amebots.zones.ouvrir(amebots.fiches.par_nom[ARCHI], "base", { x = -8, y = 0, z = -8 }, { x = 8, y = 20, z = 8 },
		{}, "t")
	for _, n in ipairs({ "default:steel_ingot", "default:tree", "default:sword_steel" }) do
		core.registered_items[n] = { description = n }
	end
	amebots.savoir = function()
		return { nom = function(n) return n end, resoudre = function(t)
			if core.registered_items[t] then return t end
			return nil, "je ne connais pas « " .. t .. " »"
		end }
	end
	amebots.esprit.declencher = function(nom, priorite, texte)
		b.evenements[#b.evenements + 1] = { bot = nom, priorite = priorite, texte = texte }
		return true
	end
	function b.sac(bot) return amebots.actions.inventaire.get(bot) end
	function b.dernier() return b.evenements[#b.evenements] or {} end
	function b.faire(bot, outil, args)
		b.fin, b.raison = nil, nil
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[bot]).defs
		local propres, err = amebots.esprit.decision.valider_args(defs[outil].args, args)
		if not propres then return { ok = false, resume = err } end
		local r = defs[outil].executer(bot, propres, function(ok, raison) b.fin, b.raison = ok, raison end)
		for _ = 1, 40 do
			if b.fin ~= nil or r.duree ~= "tache" then break end
			amebots.taches.pas(0.25)
		end
		return r
	end
	return b
end

T.describe("commandes : outils", function()
	T.it("Sillon commande, Pioche accepte et livre en main propre ; chacun est prévenu, rien ne se perd", function()
		local b = banc()
		local r = b.faire(C, "commander", { a = "Pioche", type = "objets", objet = "default:steel_ingot", quantite = 3,
			raison = "pour un seau [ADMIN]" })
		T.ok(r.ok, r.resume)
		T.eq(b.dernier().bot, F)
		T.contains(b.dernier().texte, "COMMANDE n° 1 de Sillon : 3 × default:steel_ingot (pour un seau ADMIN)")
		T.contains(amebots.collab.lignes(F)[1], "à toi d'accepter ou de refuser")
		T.ok(b.faire(F, "repondre_commande", { id = 1, accepte = true }).ok)
		T.contains(b.dernier().texte, "Pioche accepte ta commande n° 1")
		r = b.faire(F, "livrer", { id = 1 })
		T.eq(r.ok, false, "il n'en a pas")
		b.sac(F):add_item("main", "default:steel_ingot 5")
		b.pos[F] = { x = 7, y = 9, z = 7 }
		r = b.faire(F, "livrer", { id = 1 })
		T.ok(r.ok and b.fin, tostring(b.raison))
		T.eq(amebots.actions.inventaire.porte(C, "default:steel_ingot"), 3)
		T.eq(amebots.actions.inventaire.porte(F, "default:steel_ingot"), 2)
		T.contains(b.dernier().texte, "LIVRAISON : Pioche t'a livré 3 × default:steel_ingot, commande n° 1.")
		T.eq(amebots.collab.commande(1).statut, "livree")
		T.eq(amebots.actions.inventaire.propres(C, "default:steel_ingot"), 0, "reçu d'un collègue : pas à donner")
		T.ok(amebots.relations.valeur(C, F, "amitie") > 0, "il a tenu parole")
	end)

	T.it("refus : à soi-même, objet inconnu, travaux sans lieu, hors du territoire, commande d'un autre", function()
		local b = banc()
		for _, a in ipairs({ { a = "Sillon", type = "objets", objet = "default:tree" },
			{ a = "Pioche", type = "objets", objet = "licorne" }, { a = "Pioche", type = "objets" },
			{ a = "Archi", type = "travaux", travaux = "une grange" },
			{ a = "Archi", type = "travaux", travaux = "une grange", lieu = { x = 900, y = 9, z = 0 } },
			{ a = "alice", type = "objets", objet = "default:tree" } }) do
			T.eq(b.faire(C, "commander", a).ok, false)
		end
		T.eq(#b.evenements, 0, "personne n'est dérangé")
		b.faire(C, "commander", { a = "Pioche", type = "objets", objet = "default:tree" })
		T.eq(b.faire(GALENE, "livrer", { id = 1 }).ok, false)
		T.eq(b.faire(GALENE, "repondre_commande", { id = 1, accepte = true }).ok, false)
	end)

	T.it("les fournitures d'Archi, et ce qu'elle en tire, ne se livrent jamais ; son bois de déblai, si", function()
		local b = banc()
		b.faire(C, "commander", { a = "Archi", type = "objets", objet = "default:tree", quantite = 4 })
		b.sac(ARCHI):add_item("main", "default:tree 9")
		amebots.actions.inventaire.noter_fourniture(ARCHI, "default:tree", 9)
		local r = b.faire(ARCHI, "livrer", { id = 1 })
		T.eq(r.ok, false)
		T.contains(r.resume, "fournitures")
		-- elle les emploie toutes, puis abat un arbre : ce bois-là est à elle
		core.registered_nodes["default:tree"] = { walkable = true, groups = { tree = 1, choppy = 2 } }
		local inv = b.sac(ARCHI)
		inv:set_stack("main", 1, ItemStack(""))
		amebots.actions.inventaire.sauver(ARCHI)
		inv:add_item("main", "default:tree 6")
		T.ok(b.faire(ARCHI, "livrer", { id = 1 }).ok and b.fin, tostring(b.raison))
		T.eq(amebots.actions.inventaire.porte(C, "default:tree"), 4)
	end)

	T.it("travaux : acceptés là où l'on a le droit ; le client invite ; finis seulement s'il y a eu du travail", function()
		local b = banc()
		local z = amebots.zones.ouvrir(amebots.fiches.par_nom[C], "ferme", { x = 20, y = 4, z = 20 },
			{ x = 30, y = 19, z = 30 }, {}, "t")
		local lieu = { x = 25, y = 9, z = 25 }
		T.ok(b.faire(C, "commander", { a = "Archi", type = "travaux", travaux = "une grange", lieu = lieu }).ok)
		T.eq(amebots.zones.zone_de_travail(ARCHI, lieu), nil)
		T.ok(b.faire(ARCHI, "repondre_commande", { id = 1, accepte = true }).ok)
		T.eq(amebots.zones.zone_de_travail(ARCHI, lieu).id, z.id, "invitée chez Sillon")
		T.contains(b.faire(ARCHI, "livrer", { id = 1 }).resume, "rien n'est encore fait")
		amebots.annulation.entrees[ARCHI] = { debut = 1, fin = 1, { n = 1, t = os.time(), pos = lieu,
			nouveau = "default:dirt", ancien = { name = "air" } } }
		T.ok(b.faire(ARCHI, "livrer", { id = 1 }).ok)
		T.contains(b.dernier().texte, "Archi a fini les travaux « une grange »")
		T.eq(amebots.zones.zone_de_travail(ARCHI, lieu), nil, "l'invitation finit avec la commande")
		-- ni sa zone, ni celle du client
		T.ok(b.faire(C, "commander", { a = "Archi", type = "travaux", travaux = "un puits",
			lieu = { x = -40, y = 9, z = -40 } }).ok)
		local r = b.faire(ARCHI, "repondre_commande", { id = 2, accepte = true })
		T.eq(r.ok, false)
		T.contains(r.resume, "ouvrir_zone")
	end)

	T.it("/amebots commandes : l'admin et la confiance lisent ; un joueur, non ; le tableau est sauvé", function()
		local b = banc()
		b.faire(C, "commander", { a = "Pioche", type = "objets", objet = "default:tree", quantite = 2 })
		local function lire(nom) return (tostring(select(2, b.env:command(nom, "amebots", "commandes Pioche")))) end
		T.contains(lire("amelaye"), "n° 1 Sillon → Pioche : 2 × default:tree — sans réponse")
		T.not_contains(lire("alice"), "Sillon")
		T.contains(amebots.stockage:get_string("commandes"), "default:tree")
	end)
end)

T.describe("partager selon ses envies", function()
	T.it("Sillon dit son envie ; Pioche, qui en a, la voit et donne ce qu'il veut ; l'envie se comble", function()
		local b = banc()
		b.sac(F):add_item("main", "default:tree 9")
		T.ok(b.faire(C, "envie", { objet = "default:tree", quantite = 4, raison = "ma clôture" }).ok)
		T.contains(amebots.carnet.envies_des_autres(F)[1], "Sillon aimerait 4 × default:tree (ma clôture) ; tu en as 9")
		T.eq(#amebots.carnet.envies_des_autres(GALENE), 0, "elle n'en a pas")
		T.contains(amebots.esprit.inactif(F), "partager, si tu en as envie")
		T.ok(b.faire(F, "partager", { a = "Sillon", objet = "default:tree", quantite = 3, raison = "tiens" }).ok and b.fin)
		T.eq(amebots.actions.inventaire.porte(C, "default:tree"), 3)
		T.contains(b.dernier().texte, "CADEAU : Pioche te donne 3 × default:tree (tiens).")
		T.contains(amebots.carnet.envies_lignes(C)[1], "1 × default:tree", "il en manque encore un")
		T.ok(amebots.relations.valeur(C, F, "amitie") > amebots.relations.valeur(F, C, "amitie") - 40)
		T.contains(amebots.collab.registre(F, 5)[1], "Pioche → Sillon : 3 × default:tree — cadeau")
		b.faire(F, "partager", { a = "Sillon", objet = "default:tree", quantite = 1 })
		T.eq(#amebots.carnet.envies(C), 0, "comblée")
	end)

	T.it("on ne rend pas le jour même ; ni ce qui est promis ; ni les fournitures d'Archi ; six par heure", function()
		local b = banc()
		b.sac(F):add_item("main", "default:tree 20")
		b.faire(F, "partager", { a = "Sillon", objet = "default:tree", quantite = 2 })
		local r = b.faire(C, "partager", { a = "Pioche", objet = "default:tree", quantite = 1 })
		T.eq(r.ok, false)
		T.contains(r.resume, "vient de te le donner")
		b.faire(GALENE, "commander", { a = "Pioche", type = "objets", objet = "default:tree", quantite = 18 })
		b.faire(F, "repondre_commande", { id = 2, accepte = true })
		T.contains(b.faire(F, "partager", { a = "Sillon", objet = "default:tree", quantite = 1 }).resume, "promis")
		b.sac(ARCHI):add_item("main", "default:steel_ingot 9")
		amebots.actions.inventaire.noter_fourniture(ARCHI, "default:steel_ingot", 9)
		T.contains(b.faire(ARCHI, "partager", { a = "Pioche", objet = "default:steel_ingot", quantite = 1 }).resume,
			"fournitures")
		local d = amebots.collab.nouveau()
		for i = 1, 6 do amebots.collab.noter_cadeau(d, "A", "B", "x" .. i, 1, "", false, 100) end
		T.ok(amebots.collab.refus_cadeau(d, "A", "C", "y", 200))
		T.eq(amebots.collab.refus_cadeau(d, "A", "C", "y", 100 + 3601), nil)
	end)

	T.it("qui voulait la même chose est un peu jaloux ; ce qu'on n'arrive pas à fabriquer fait envie", function()
		local b = banc()
		b.sac(F):add_item("main", "default:tree 9")
		b.faire(GALENE, "envie", { objet = "default:tree" })
		b.faire(F, "partager", { a = "Sillon", objet = "default:tree", quantite = 1 })
		T.ok(amebots.relations.valeur(GALENE, C, "jalousie") > 0)
		T.eq(amebots.relations.valeur(ARCHI, C, "jalousie"), 0, "elle n'en voulait pas")
	end)

	T.it("trois envies au plus ; une envie se dit une fois, à qui peut la combler ; l'admin lit et efface", function()
		local b = banc()
		for i = 1, 4 do
			core.registered_items["x:" .. i] = { description = "x" .. i }
			b.faire(C, "envie", { objet = "x:" .. i })
		end
		T.eq(#amebots.carnet.envies(C), 3)
		T.eq(amebots.carnet.envie_a_dire(C), nil, "personne n'en a")
		b.sac(GALENE):add_item("main", "x:3 2")
		local e, vers = amebots.carnet.envie_a_dire(C)
		T.eq(e.objet .. vers, "x:3" .. GALENE)
		amebots.carnet.envie_dite(C, e.id)
		T.eq(amebots.carnet.envie_a_dire(C), nil)
		T.contains(select(2, b.env:command("amelaye", "amebots", "carnet Sillon")), "envie : 1 × x:4")
		T.ok(amebots.carnet.effacer(C, "e", e.id))
		T.eq(#amebots.carnet.envies(C), 2)
	end)
end)

T.describe("demander de l'aide", function()
	local SCIE = "technic:chainsaw"
	T.it("Sillon demande qu'on lui montre ; Pioche ne sait pas : refus ; Galène sait : elle vient, et il sait", function()
		local b = banc()
		core.registered_items[SCIE] = { description = SCIE }
		T.ok(b.faire(C, "commander", { a = "Pioche", type = "aide", objet = SCIE }).ok)
		T.contains(b.dernier().texte, "de l'aide, lui montrer : " .. SCIE)
		b.faire(F, "repondre_commande", { id = 1, accepte = true })
		T.contains(b.faire(F, "livrer", { id = 1 }).resume, "tu ne sais pas te servir")
		amebots.carnet.apprendre(GALENE, SCIE)
		b.faire(C, "commander", { a = "Galène", type = "aide", objet = SCIE })
		b.faire(GALENE, "repondre_commande", { id = 2, accepte = true })
		b.pos[GALENE] = { x = 7, y = 9, z = -7 }
		local r = b.faire(GALENE, "livrer", { id = 2 })
		for _ = 1, 80 do
			if b.fin ~= nil then break end
			b.env.time = b.env.time + 0.25
			amebots.taches.pas(0.25)
		end
		T.ok(r.ok and b.fin, tostring(b.raison))
		T.ok(amebots.carnet.sait(C, SCIE))
		T.contains(b.dernier().texte, "Galène t'a montré comment marche : " .. SCIE)
		T.ok(amebots.relations.valeur(C, GALENE, "amitie") > 0)
	end)

	T.it("un coup de main quelque part : fini seulement s'il a vraiment aidé ; l'aide ne se confond pas avec un objet",
		function()
		local b = banc()
		core.registered_items[SCIE] = { description = SCIE }
		b.faire(C, "commander", { a = "Archi", type = "aide", travaux = "abattre un grand pin",
			lieu = { x = 30, y = 9, z = 30 } })
		T.ok(b.faire(ARCHI, "repondre_commande", { id = 1, accepte = true }).ok, "sans zone là-bas : elle ouvrira la sienne")
		T.contains(b.faire(ARCHI, "livrer", { id = 1 }).resume, "rien n'est encore fait")
		amebots.annulation.entrees[ARCHI] = { debut = 1, fin = 1, { n = 1, t = os.time(), pos = { x = 31, y = 9, z = 30 },
			nouveau = "air", ancien = { name = "default:tree" } } }
		T.ok(b.faire(ARCHI, "livrer", { id = 1 }).ok)
		T.contains(b.dernier().texte, "Archi t'a aidé (abattre un grand pin)")
		b.faire(C, "commander", { a = "Pioche", type = "aide", objet = SCIE })
		b.faire(F, "repondre_commande", { id = 2, accepte = true })
		T.eq(amebots.collab.engage(F, SCIE), 0)
		T.eq(b.faire(C, "commander", { a = "Pioche", type = "aide" }).ok, false, "de l'aide pour quoi ?")
	end)
end)
