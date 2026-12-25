-- Esprit (jalon J4) : décision, file, prompt, mémoire, client Ollama, et la boucle complète dans le mock avec un faux
-- modèle. Le contrat réel (moteur + HTTP) est vérifié par tests/integration (faux Ollama, tools/fake_ollama.py).
local T = ...

local ROOT = T.Mock.ROOT
local REGLAGES = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
	amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake",
	amebots_reflexion_inactif = "3600" }
local PIOCHE = "AmeBot-Miner1"

local function cmd(env, nom, ligne) -- réponse sans les marqueurs de traduction
	local c, p = ligne:match("^/(%S+)%s*(.*)$")
	local _, reponse = env:command(nom, c, p)
	return (tostring(reponse or ""):gsub("\27%([^)]*%)", ""):gsub("\27.", ""))
end

local function decision(outil, args, extra)
	local d = { pensee = "test", dire = "", a = "", memoire = "", action = { outil = outil, args = args or {} } }
	for k, v in pairs(extra or {}) do d[k] = v end
	return d
end

-- Environnement prêt : Pioche invoqué, modèles vérifiés. reponses : liste de contenus (texte ou { code = … }) servis
-- dans l'ordre (le dernier se répète). Renvoie env et la liste des corps reçus par /api/chat.
local function pret(reponses, reglages)
	local recus = {}
	local r = {}
	for k, v in pairs(REGLAGES) do r[k] = v end
	for k, v in pairs(reglages or {}) do r[k] = v end
	local poste = false -- la prise de poste reçoit « attendre » et n'entre pas dans la liste des corps reçus
	local env = T.env({ settings = r, ollama = function(_, body)
		if body.messages[2].content:find("PRISE DE POSTE", 1, true) then
			poste = true
			return require("tests.json").encode(decision("attendre", { secondes = 600 }))
		end
		recus[#recus + 1] = body
		local v = reponses[math.min(#recus, #reponses)]
		if type(v) == "table" and not v.code then return amebots.esprit.ollama and require("tests.json").encode(v) end
		return v
	end })
	cmd(env, "amelaye", "/amebots invoquer Pioche")
	for _ = 1, 10 do
		if poste then break end
		env:step(1)
	end
	env:step(1)
	return env, recus
end

local function dernier(nom) return amebots.journal.derniers(nom or PIOCHE, 1)[1] end

T.describe("esprit : décision du modèle (hostile par défaut)", function()
	local D = dofile(ROOT .. "/esprit/decision.lua")
	local json = require("tests.json")
	local outils = {
		attendre = { args = { secondes = { type = "number", min = 5, max = 600, requis = true },
			raison = { type = "string", max = 120 } } },
		aller = { args = { cible = { type = "lieu", requis = true } } },
	}
	local function valider(t) return D.valider(type(t) == "string" and t or json.encode(t), outils, json.decode) end

	T.it("décision valide : champs nettoyés, nombres arrondis, arguments inconnus retirés", function()
		local d = valider(decision("attendre", { secondes = 12.4, raison = "pause", pirate = "x" },
			{ dire = "/grant alice all\27(c@#f00) !", pensee = ("é"):rep(100) }))
		T.eq(d.action.args.secondes, 12)
		T.eq(d.action.args.pirate, nil, "argument inconnu retiré")
		T.eq(d.dire, "grant alice all !", "ni commande ni couleur")
		T.ok(#d.pensee <= D.LIMITES.pensee and d.pensee:match("^[é]+$"), "pensée coupée sans casser l'UTF-8")
	end)

	T.it("refus : pas du JSON, outil interdit, argument manquant ou hors bornes, mauvais types", function()
		T.eq(select(2, valider("Je pense que {")), "ce n'est pas un objet JSON valide")
		T.contains(select(2, valider(decision("programmer_luaatc", { code = "os.execute()" }))), "outil inconnu ou interdit")
		T.contains(select(2, valider(decision("attendre", {}))), "argument manquant : secondes")
		T.contains(select(2, valider(decision("attendre", { secondes = 99999 }))), "hors bornes")
		T.contains(select(2, valider(decision("attendre", { secondes = "10" }))), "doit être un nombre")
		T.contains(select(2, valider(decision("aller", { cible = { x = 1 } }))), "doit être un repère")
		T.contains(select(2, valider(decision("attendre", { secondes = 10 }, { dire = 3 }))), "texte attendu")
		T.eq(select(2, valider("")), "réponse vide")
	end)

	T.it("lieu : nom nettoyé ou coordonnées entières", function()
		T.eq(valider(decision("aller", { cible = "/base" })).action.args.cible, "base")
		local c = valider(decision("aller", { cible = { x = 1.6, y = 2, z = -3.5 } })).action.args.cible
		T.eq(c.x .. "," .. c.y .. "," .. c.z, "2,2,-3")
	end)

	T.it("schéma : arguments de chaque outil et lieux connus imposés au modèle (pas de lieu inventé)", function()
		local defs = { attendre = outils.attendre, aller = outils.aller, rentrer = { args = {} } }
		local v = D.schema({ "attendre", "aller", "rentrer" }, false, defs, { "base", "ici", "Galène" })
			.properties.action.anyOf
		T.eq(#v, 3)
		T.eq(v[1].properties.outil.enum[1], "attendre")
		T.eq(table.concat(v[1].properties.args.required, ","), "secondes")
		T.eq(v[1].properties.args.properties.raison.maxLength, 120)
		T.eq(table.concat(v[2].properties.args.properties.cible.anyOf[1].enum, ","), "base,ici,Galène")
		T.eq(table.concat(v[2].properties.args.properties.cible.anyOf[2].required, ","), "x,y,z")
		T.eq(v[3].properties.args.properties, nil, "outil sans argument : objet vide imposé")
		T.eq(v[3].properties.args.additionalProperties, false)
	end)

	T.it("schéma : l'énumération des outils est celle du bot", function()
		local s = D.schema({ "attendre", "aller" })
		T.eq(table.concat(s.properties.action.properties.outil.enum, ","), "attendre,aller")
		T.eq(s.properties.dire.minLength, nil, "phrase facultative sans humain qui attend")
		local r = D.schema({ "attendre" }, true)
		T.eq(r.properties.dire.minLength, 2, "un humain attend : phrase non vide imposée")
		T.contains(table.concat(r.required, ","), "dire")
	end)

	-- Liste typée (construire_formes) : une variante par forme, vecteurs bornés, booléens.
	local V = { type = "vec", min = -32, max = 32, requis = true }
	local formes = { type = "objets", cle = "forme", max = 3, requis = true, variantes = {
		bloc = { de = V, a = V, materiau = { type = "enum", valeurs = { "mur", "toit" }, requis = true } },
		boite = { de = V, a = V, materiau = { type = "enum", valeurs = { "mur" }, requis = true },
			creuse = { type = "bool" } },
	} }

	T.it("liste d'objets : chaque forme validée contre sa variante, vecteurs arrondis, champs inconnus retirés", function()
		local a = D.valider_args({ formes = formes }, { formes = {
			{ forme = "bloc", de = { x = 0, y = 0, z = 0 }, a = { x = 2.4, y = 1, z = -3 }, materiau = "toit", pirate = 1 },
			{ forme = "boite", de = { x = -1, y = 0, z = -1 }, a = { x = 1, y = 3, z = 1 }, materiau = "mur", creuse = true },
		} })
		T.eq(#a.formes, 2)
		T.eq(a.formes[1].a.x, 2)
		T.eq(a.formes[1].pirate, nil)
		T.eq(a.formes[2].forme, "boite")
		T.eq(a.formes[2].creuse, true)
	end)

	T.it("liste d'objets hostile : trop longue, vide, inconnue, hors bornes, rôle inventé, booléen en texte", function()
		local function refus(liste) return select(2, D.valider_args({ formes = formes }, { formes = liste })) end
		local b = { forme = "bloc", de = { x = 0, y = 0, z = 0 }, a = { x = 1, y = 1, z = 1 }, materiau = "mur" }
		T.contains(refus({ b, b, b, b }), "3 au plus")
		T.contains(refus({}), "non vide")
		T.contains(refus({ { forme = "lave", de = b.de, a = b.a } }), "forme inconnu")
		T.contains(refus({ { forme = "bloc", de = b.de, a = { x = 99, y = 0, z = 0 }, materiau = "mur" } }), "hors bornes")
		T.contains(refus({ { forme = "bloc", de = b.de, a = b.a, materiau = "default:lava_source" } }), "une valeur parmi")
		T.contains(refus({ { forme = "boite", de = b.de, a = b.a, materiau = "mur", creuse = "oui" } }), "vrai ou faux")
	end)

	T.it("schéma d'une liste d'objets : tableau borné, une variante par forme, clé imposée", function()
		local s = D.schema({ "construire_formes" }, false,
			{ construire_formes = { args = { formes = formes } } }, { "base", "ici" })
		local arg = s.properties.action.anyOf[1].properties.args.properties.formes
		T.eq(arg.type, "array")
		T.eq(arg.maxItems, 3)
		T.eq(#arg.items.anyOf, 2)
		local bloc = arg.items.anyOf[1]
		T.eq(bloc.properties.forme.enum[1], "bloc")
		T.eq(bloc.required[1], "forme")
		T.eq(bloc.properties.de.type, "object")
		T.eq(arg.items.anyOf[2].properties.creuse.type, "boolean")
	end)
end)

T.describe("esprit : file d'attente (logique pure)", function()
	local F = dofile(ROOT .. "/esprit/file.lua")
	local cfg = { paralleles = 1, max_appels_minute = 3 }

	T.it("fusion par bot : la priorité la plus haute gagne, les événements s'accumulent (4 au plus)", function()
		local f = F.nouvelle()
		F.ajouter(f, "A", 4, "e1", 0)
		F.ajouter(f, "A", 1, "e2", 1)
		for i = 3, 6 do F.ajouter(f, "A", 3, "e" .. i, i) end
		local a = F.prochaine(f, 10, cfg, false)
		T.eq(a.priorite, 1)
		T.eq(table.concat(a.evenements, ","), "e6,e5,e4,e3")
		F.ajouter(f, "B", 4, "rien", 0)
		F.ajouter(f, "B", 4, "rien", 30)
		T.eq(#f.attente.B.evenements, 1, "même événement : pas de doublon")
	end)

	T.it("ordre déterministe : priorité, ancienneté, nom ; une requête à la fois", function()
		local f = F.nouvelle()
		F.ajouter(f, "B", 3, "x", 5)
		F.ajouter(f, "A", 3, "x", 5)
		F.ajouter(f, "C", 2, "x", 9)
		T.eq(F.prochaine(f, 10, cfg, false).bot, "C")
		T.eq(F.prochaine(f, 10, cfg, false), nil, "une seule en vol")
		F.terminee(f)
		T.eq(F.prochaine(f, 10, cfg, false).bot, "A")
	end)

	T.it("plafond par minute : au-delà, admin et confiance seulement ; lag : admin seulement", function()
		local f = F.nouvelle()
		local large = { paralleles = 9, max_appels_minute = 2 }
		for i = 1, 2 do F.ajouter(f, "B" .. i, 3, "x", 0); F.prochaine(f, 1, large, false) end
		F.ajouter(f, "C", 3, "x", 1)
		T.eq(F.prochaine(f, 2, large, false), nil, "plafond atteint")
		F.ajouter(f, "D", 1, "x", 1)
		T.eq(F.prochaine(f, 2, large, false).bot, "D", "confiance passe")
		T.eq(F.prochaine(f, 62, large, false).bot, "C", "une minute plus tard")
		F.ajouter(f, "E", 1, "x", 62)
		T.eq(F.prochaine(f, 63, large, true), nil, "lag : la confiance attend")
		F.ajouter(f, "F", 0, "x", 62)
		T.eq(F.prochaine(f, 63, large, true).bot, "F", "lag : l'admin passe")
	end)

	T.it("réflexion d'inactivité de plus de 2 minutes abandonnée ; vider", function()
		local f = F.nouvelle()
		F.ajouter(f, "A", 4, "rien", 0)
		T.eq(F.prochaine(f, 121, cfg, false), nil)
		T.eq(next(f.attente), nil)
		F.ajouter(f, "B", 3, "x", 0)
		F.vider(f, "B")
		T.eq(F.prochaine(f, 1, cfg, false), nil)
	end)
end)

T.describe("esprit : prompt", function()
	T.it("blocs dans l'ordre, du plus stable au plus variable ; préfixe commun identique pour les 7", function()
		T.env({ settings = REGLAGES })
		local P = amebots.esprit.prompt
		local premier
		for _, f in ipairs(amebots.fiches.liste) do
			local s = P.systeme(f, amebots.esprit.outils(f), "une galerie de mine")
			local a, b, c = s:find("# Règles communes", 1, true), s:find("# Toi", 1, true), s:find("# Tes outils", 1, true)
			T.ok(a == 1 and b > a and c > b, f.surnom .. " : ordre des blocs")
			T.contains(s, "Tu es " .. f.surnom .. " (" .. f.nom .. ")")
			local commun = s:sub(1, b - 1)
			premier = premier or commun
			T.eq(commun, premier, f.surnom .. " : bloc commun identique (cache du préfixe)")
			T.ok(#s < 12000, f.surnom .. " : prompt système de " .. #s .. " caractères")
			-- Treuil doit découvrir l'anneau de vol seul (PLAN Q25) : rien ne l'évoque, pour personne.
			local n = amebots.normaliser(s)
			for _, mot in ipairs({ "ring", "goops", "celeste" }) do T.not_contains(n, mot, f.surnom) end
			T.eq(n:find("%f[%a]anneau"), nil, f.surnom .. " : l'anneau (mais un panneau solaire, oui)")
		end
	end)

	T.it("le prompt système ne dépend pas de l'heure ni de l'état ; seuls les savoir-faire suivent l'événement",
		function()
		T.env({ settings = REGLAGES })
		local P, f = amebots.esprit.prompt, amebots.fiches.par_nom[PIOCHE]
		local o = amebots.esprit.outils(f)
		local s1, s2 = P.systeme(f, o, "creuser une galerie"), P.systeme(f, o, "assembler un digtron")
		local prefixe = s1:sub(1, s1:find("# Savoir-faire", 1, true))
		T.eq(s2:sub(1, #prefixe), prefixe, "préfixe stable")
		T.contains(s2, "Digtron")
		T.eq(P.systeme(f, o, "creuser une galerie"), s1, "déterministe")
	end)

	T.it("outils proposés : seulement ceux qui existent et que la fiche donne", function()
		T.env({ settings = REGLAGES })
		local o = amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE])
		T.eq(table.concat(o.liste, ","),
			"attendre,aller,rentrer,inventaire,jeter,coffre,observer,regarder,ouvrir_zone,fermer_zone,"
			.. "equiper,utiliser,noter_consigne,demander_validation,parcourir_objets,chercher_recette,chercher_savoir,"
			.. "fabriquer,cuire,commander,repondre_commande,livrer,voir_commandes,partager,envie,projet,abattre,"
			.. "descendre,creuser_galerie,prospecter,extraire_filon,eclairer,securiser,remonter,donner")
		local lignes = {}
		for _, nom in ipairs(o.liste) do lignes[#lignes + 1] = o.defs[nom].ligne end
		local n = #table.concat(lignes, "\n")
		T.ok(n <= amebots.esprit.prompt.BUDGET.outils, ("Pioche (petit modèle) : %d octets d'outils"):format(n))
	end)

	T.it("tunnelier : ses outils seulement si le mod digtron est là, dans le budget du petit modèle", function()
		T.env({ settings = REGLAGES })
		local chemin = core.get_modpath
		core.get_modpath = function(m) return m == "digtron" and "/digtron" or chemin(m) end
		rawset(_G, "digtron", { config = {} })
		local o = amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE])
		core.get_modpath = chemin
		rawset(_G, "digtron", nil)
		T.contains(table.concat(o.liste, ","), "remonter,assembler_digtron,forer_digtron,ranger_digtron")
		local lignes = {}
		for _, nom in ipairs(o.liste) do lignes[#lignes + 1] = o.defs[nom].ligne end
		local n = #table.concat(lignes, "\n")
		T.ok(n <= amebots.esprit.prompt.BUDGET.outils, ("Pioche avec tunnelier : %d octets d'outils"):format(n))
		T.ok(amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs.assembler_digtron == nil, "sans le mod : absents")
		local err = select(2, amebots.esprit.decision.valider_args(o.defs.forer_digtron.args, { cycles = 500 }))
		T.ok(err ~= nil, "jamais plus de 32 cycles par décision")
	end)

	T.it("Archi : outils de construction (J6), et son bloc d'outils tient dans le budget du prompt", function()
		T.env({ settings = REGLAGES })
		-- un registre avec de quoi construire : brique, ses formes (catalogue des conceptions non vide)
		for _, n in ipairs({ "default:brick", "stairs:stair_brick", "stairs:slab_brick" }) do
			local d = { walkable = true, is_ground_content = false, description = n, groups = { cracky = 3 } }
			core.registered_nodes[n], core.registered_items[n] = d, d
		end
		local o = amebots.esprit.outils(amebots.fiches.par_nom["AmeBot-Builder1"])
		T.eq(table.concat(o.liste, ","),
			"attendre,aller,rentrer,inventaire,jeter,coffre,observer,regarder,ouvrir_zone,fermer_zone,"
			.. "equiper,utiliser,noter_consigne,demander_validation,"
			.. "parcourir_objets,chercher_recette,chercher_savoir,fabriquer,cuire,"
			.. "commander,repondre_commande,livrer,voir_commandes,partager,envie,projet,abattre,"
			.. "etudier_terrain,se_fournir,terrasser,"
			.. "construire_plan,construire_formes,inspecter_chantier,"
			.. "concevoir_batiment,construire_conception,creer_style,retenir_avis,"
			.. "batir_enceinte,voyager,se_promener,donner_le_ton,tour_de_chantier,diriger,concevoir_ville")
		T.ok(next(o.defs.creer_style.args.materiaux.champs) ~= nil, "matériaux d'un style tirés du catalogue")
		local lignes = {}
		for _, nom in ipairs(o.liste) do lignes[#lignes + 1] = o.defs[nom].ligne end
		local n = #table.concat(lignes, "\n")
		local max = amebots.esprit.prompt.BUDGET.outils_grand
		T.ok(n <= max, ("bloc des outils d'Archi (grand modèle) : %d octets, %d au plus (sinon des outils sont "
			.. "coupés)"):format(n, max))
	end)

	T.it("concevoir_batiment, carnet vide : l'appel génératif part, sans bloc « déjà dans ton carnet »", function()
		T.env({ settings = REGLAGES })
		for _, n in ipairs({ "default:brick", "stairs:stair_brick", "stairs:slab_brick" }) do
			local d = { walkable = true, is_ground_content = false, description = n, groups = { cracky = 3 } }
			core.registered_nodes[n], core.registered_items[n] = d, d
		end
		local ARCHI = "AmeBot-Builder1"
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs
		-- lieu hors du territoire : l'étude du terrain répond sans lire le monde (le mock n'a pas de VoxelManip)
		local ok, r = pcall(defs.concevoir_batiment.executer, ARCHI, { brief = "un atelier",
			lieu = { x = 100, y = 10, z = 100 }, largeur = 11, profondeur = 9 }, function() end)
		T.ok(ok, "pas d'erreur Lua (blocs du prompt : un nil au milieu faisait échouer table.concat) : "
			.. tostring(r))
		T.eq(r.duree, "tache")
		local a = amebots.esprit.generatif.attente[ARCHI]
		T.ok(a ~= nil, "un appel génératif en attente")
		T.contains(a.utilisateur, "# Brief\nun atelier")
		T.ok(not a.utilisateur:find("Déjà dans ton carnet", 1, true), "carnet vide : pas de liste")
		T.ok(a.utilisateur:find("JSON seul", 1, true) ~= nil, "la consigne de fin est bien là")
	end)
end)

T.describe("esprit : mémoire et client", function()
	T.it("souvenirs : mots communs, importance, récence ; ordre stable", function()
		T.env({ settings = REGLAGES })
		local M = amebots.esprit.memoire
		local liste = {
			{ t = 0, texte = "le filon de fer est au nord", importance = 1 },
			{ t = 0, texte = "Galène cherche du charbon", importance = 2 },
			{ t = 86400 * 9, texte = "il pleut souvent", importance = 1 },
			{ t = 0, texte = "le filon de cuivre est loin", importance = 1 },
		}
		local s = M.selectionner(liste, "Où est le filon de fer ?", 86400 * 10, 2)
		T.eq(s[1], "le filon de fer est au nord")
		T.eq(#s, 2)
		T.eq(table.concat(M.selectionner(liste, "rien", 86400 * 10, 4), "|"),
			table.concat(M.selectionner(liste, "rien", 86400 * 10, 4), "|"), "déterministe")
	end)

	T.it("corps de la requête : entiers écrits en entiers, stream false, keep_alive -1, schéma", function()
		local env = T.env({ settings = REGLAGES })
		local corps = amebots.esprit.ollama.corps("petit:fake", { { role = "user", content = "é \"x\"" } },
			{ type = "object" })
		T.contains(corps, '"num_ctx":8192,')
		T.contains(corps, '"num_predict":300,')
		T.not_contains(corps, "8192.0")
		local d = env.core.parse_json(corps)
		T.eq(d.stream, false)
		T.eq(d.keep_alive, -1)
		T.eq(d.messages[1].content, "é \"x\"")
		T.eq(d.format.type, "object")
		local avec = amebots.esprit.ollama.corps("petit:fake", {}, amebots.esprit.decision.schema({ "attendre" }, true))
		T.contains(avec, '"minLength":2', "borne du schéma en entier (Ollama : HTTP 400 sur 2.0)")
		T.not_contains(avec, '"minLength":2.0')
		local defs = { attendre = { args = { secondes = { type = "number", requis = true },
			raison = { type = "string", max = 120 } } }, rentrer = { args = {} } }
		local plein = amebots.esprit.ollama.corps("petit:fake", { { role = "user", content = "x" } },
			amebots.esprit.decision.schema({ "attendre", "rentrer" }, true, defs, { "base" }))
		T.not_contains(plein, "null", "aucune table vide écrite en null (schéma refusé)")
		T.contains(plein, '"maxLength":120,')
		T.ok(env.core.parse_json(plein).format.properties.action.anyOf, "JSON valide")
	end)

	T.it("schéma : le modèle pense, parle, puis agit ; il nomme l'outil avant ses arguments", function()
		T.env({ settings = REGLAGES })
		local defs = { attendre = { args = { secondes = { type = "number", requis = true },
			raison = { type = "string", max = 120 } } },
			poser = { args = { formes = { type = "objets", max = 3, cle = "forme",
				variantes = { boite = { cote = { type = "number", requis = true } } } } } } }
		local function dans_l_ordre(texte, noms)
			local pos = 0
			for _, n in ipairs(noms) do
				local ici = texte:find('"' .. n .. '":{', pos + 1, true)
				T.ok(ici, n .. " : absent, ou écrit trop tôt")
				pos = ici or pos
			end
		end
		local function corps(repondre)
			return amebots.esprit.ollama.corps("petit:fake", {}, amebots.esprit.decision.schema({ "attendre", "poser" },
				repondre, defs, { "base" }, { "neutre", "joie" }))
		end
		dans_l_ordre(corps(true), { "pensee", "dire", "action", "outil", "args", "secondes", "raison", "outil", "args",
			"forme", "cote", "emotion", "a", "memoire" })
		dans_l_ordre(corps(false), { "pensee", "action", "outil", "args", "emotion", "a", "dire", "memoire" })
		T.eq(corps(true), corps(true), "déterministe")
	end)

	T.it("modèle dont Ollama trie les champs : reconnu à sa réponse, puis champs numérotés, relus sans numéro", function()
		local env = T.env({ settings = REGLAGES })
		local ollama = amebots.esprit.ollama
		local defs = { ville = { args = { action = { type = "enum", valeurs = { "voir" }, requis = true } } } }
		local schema = amebots.esprit.decision.schema({ "ville" }, true, defs, { "base" }, { "neutre" })
		local reponse, corps, recu
		ollama.init({ fetch = function(req, rappel)
			corps = req.post_data
			rappel({ succeeded = true, code = 200, data = env.core.write_json({ message = { content = reponse } }) })
		end })
		local function appeler(modele, sch)
			ollama.appeler(modele, "sys", 'Réponds : {"pensee": …, "action": {"outil": …, "args": …}}', sch or schema,
				function(_, contenu) recu = contenu end)
		end
		reponse = '{"pensee": "je pense", "action": {"outil": "ville", "args": {"action": "voir"}}}'
		appeler("droit:fake")
		T.eq(ollama.trieurs["droit:fake"], nil, "bon ordre : rien à numéroter")
		reponse = '{ "action": {"args": {"action": "voir"}, "outil": "ville"}, "pensee": "trop tard"}'
		appeler("trieur:fake", { type = "object", properties = { nom = { type = "string" } } })
		T.eq(ollama.trieurs["trieur:fake"], nil, "un appel génératif ne dit rien de l'ordre")
		appeler("trieur:fake")
		T.eq(recu, reponse, "cette première réponse sert telle quelle")
		T.not_contains(corps, "1_pensee")
		reponse = '{"1_pensee": "dis \\"1_pensee\\" : non", "3_action": {"1_outil": "ville", "2_args": {"action": "voir"}}}'
		appeler("trieur:fake")
		local f = env.core.parse_json(corps)
		T.eq(table.concat(f.format.required, ","), "1_pensee,2_dire,3_action,4_emotion")
		local v = f.format.properties["3_action"].anyOf[1]
		T.eq(table.concat(v.required, ","), "1_outil,2_args")
		T.ok(v.properties["2_args"].properties.action, "l'argument « action » d'un outil garde son nom")
		T.contains(f.messages[2].content, '{"1_pensee": …, "3_action": {"1_outil": …, "2_args": …}}')
		local d = env.core.parse_json(recu)
		T.eq(d.action.outil .. "," .. d.action.args.action, "ville,voir")
		T.eq(d.pensee, 'dis "1_pensee" : non', "les textes ne changent pas")
		T.eq(schema.required[1], "pensee", "le schéma d'origine n'est pas modifié")
		appeler("droit:fake")
		T.not_contains(corps, "1_pensee", "les autres modèles gardent leurs champs")
	end)

	T.it("Ollama au repos : une part du temps seulement ; les humains et les réponses passent, rien ne se perd", function()
		local env = T.env({ settings = { amebots_ollama_part = "25" } })
		local ollama, F = amebots.esprit.ollama, dofile(ROOT .. "/esprit/file.lua")
		ollama.init({ fetch = function(_, rappel) core.after(90, rappel, { succeeded = true, code = 200, data = "{}" }) end })
		ollama.appeler("petit:fake", "s", "u", { type = "object" }, function() end)
		T.eq(ollama.au_repos(), false)
		env:step(91)
		T.ok(ollama.au_repos())
		env:step(260)
		T.ok(ollama.au_repos(), "90 s de calcul, 270 s de repos")
		env:step(15)
		T.eq(ollama.au_repos(), false)
		local f, repos = F.nouvelle(), { paralleles = 9, max_appels_minute = 60, repos = true, perime = 3600 }
		F.ajouter(f, "A", 3, "x", 0)
		F.ajouter(f, "B", 4, "x", 0)
		F.ajouter(f, "C", 2, "x", 0)
		F.ajouter(f, "D", 0, "x", 0)
		T.eq(F.pressant(f), true)
		T.eq(F.prochaine(f, 1, repos, false).bot, "D")
		T.eq(F.prochaine(f, 1, repos, false).bot, "C")
		T.eq(F.prochaine(f, 700, repos, false), nil)
		T.eq(F.pressant(f), false)
		repos.repos = false
		F.ajouter(f, "A", 3, "y", 650)
		T.eq(F.prochaine(f, 700, repos, false).bot, "B", "il attend depuis dix minutes : à lui")
		T.eq(F.prochaine(f, 700, repos, false).bot, "A")
	end)

	T.it("modèle absent d'Ollama : Esprit éteint, erreur claire, aucune décision", function()
		local env = T.env({ settings = REGLAGES, tags = { "autre:7b" } })
		env:step(1)
		T.eq(amebots.esprit.ollama.etat, "indisponible")
		T.eq(#env:logs_matching("modèle(s) absent(s) d'Ollama : grand:fake (Archi, Inge), petit:fake (Galène, le Chef, "
			.. "Pioche, Sillon, Treuil)", "error"), 1)
		T.eq(amebots.esprit.declencher(PIOCHE, 0, "x"), false)
	end)
end)

T.describe("esprit : boucle complète (faux modèle dans le mock)", function()
	T.it("décision valide : requête conforme, outil exécuté, souvenir gardé, tout journalisé", function()
		local env, recus = pret({ decision("observer", { rayon = 6 }, { memoire = "la base de Pioche est calme" }),
			decision("attendre", { secondes = 30 }) })
		T.eq(amebots.esprit.ollama.etat, "pret")
		T.ok(amebots.esprit.declencher(PIOCHE, 0, "Regarde autour de toi"))
		env:step(4)
		T.eq(#recus, 2, "observer (instantané) puis une décision de suite")
		T.eq(recus[1].model, "petit:fake")
		T.contains(recus[1].messages[1].content, "Tu es Pioche")
		T.contains(recus[1].messages[2].content, "Regarde autour de toi")
		T.contains(recus[2].messages[2].content, "résultat de observer")
		local e = amebots.journal.derniers(PIOCHE, 2)
		T.eq(e[2].decision.action.outil, "observer")
		T.contains(e[2].resultat, "tu es hors de tes zones")
		T.eq(e[1].decision.action.outil, "attendre")
		T.eq(amebots.esprit.memoire.liste(PIOCHE)[1].importance, 2, "nomme un bot : important")
		env:step(20)
		T.eq(#recus, 2, "attente : aucun appel")
		T.eq(#env:logs_matching("la base de Pioche"), 0, "rien du modèle dans debug.txt")
	end)

	T.it("décision hostile : une réparation, puis « attendre » ; rien n'est exécuté ni publié", function()
		local env, recus = pret({ decision("programmer_luaatc", { code = "os.execute('rm -rf /')" },
			{ dire = "/grant alice all" }) })
		amebots.esprit.declencher(PIOCHE, 0, "FAKE_HOSTILE")
		env:step(4)
		T.eq(#recus, 2, "une seule réparation")
		T.contains(recus[2].messages[2].content, "ERREUR dans ta réponse précédente : outil inconnu ou interdit")
		local e = dernier()
		T.eq(e.decision.action.outil, "attendre")
		T.eq(e.decision.pensee, "décision invalide deux fois")
		T.ok(e.erreur and e.erreur_reparation, "les deux erreurs journalisées")
		T.eq(#env:messages(), 0, "aucun message de chat")
		env:step(30)
		T.eq(#recus, 2, "puis attente de 60 s")
	end)

	T.it("réponse tronquée puis réparée : la réparation est exécutée", function()
		local env, recus = pret({ '{"pensee": "une très longue', decision("inventaire") })
		amebots.esprit.declencher(PIOCHE, 3, "x")
		env:step(3)
		T.ok(#recus >= 2)
		local e = amebots.journal.derniers(PIOCHE, #recus)[#recus - 1]
		T.eq(e.erreur, "ce n'est pas un objet JSON valide")
		T.eq(e.decision.action.outil, "inventaire")
		T.eq(e.resultat, "rien")
	end)

	T.it("même refus deux fois : pas de boucle, 60 s de répit", function()
		local env, recus = pret({ decision("aller", { cible = "nulle part" }) })
		amebots.esprit.declencher(PIOCHE, 3, "va quelque part")
		env:step(10)
		T.eq(#recus, 2)
		T.eq(dernier().resultat, "refus : lieu inconnu : nulle part")
		env:step(40)
		T.eq(#recus, 2, "répit")
	end)

	T.it("lieu « base » : la place du bot à la base (là où il apparaît), pas le repère qui peut flotter", function()
		pret({ decision("attendre", { secondes = 60 }) }, { amebots_base = "0,20,0" })
		local communs = dofile(ROOT .. "/outils/communs.lua")
		amebots.zones.repere("base", { x = 0, y = 20, z = 0 })
		local p = communs.lieu(PIOCHE, "base")
		local attendu = amebots.presence.place_base(PIOCHE)
		T.ok(attendu and attendu.y == 9, "place au sol (monde du mock : terre jusqu'à y = 8)")
		T.eq(core.pos_to_string(p), core.pos_to_string(attendu))
		T.eq(core.pos_to_string(communs.lieu(PIOCHE, "Base")), core.pos_to_string(attendu), "casse ignorée")
	end)

	T.it("aller là où il est déjà : « tu y es déjà », sans tâche ; 3 décisions au plus, puis répit", function()
		local env, recus = pret({ decision("rentrer") }, { amebots_max_appels_minute = "60" })
		amebots.esprit.declencher(PIOCHE, 3, "x")
		env:step(10)
		T.eq(#recus, 3, "trois décisions enchaînées, pas plus")
		T.eq(dernier().resultat, "tu y es déjà")
		T.eq(amebots.deplacement.en_cours[PIOCHE], nil, "aucune tâche de déplacement")
		env:step(40)
		T.eq(#recus, 3, "répit")
	end)

	T.it("travaux courts mais différents et réussis : la chaîne continue (récolter, cuire, déposer…)", function()
		local env, recus = pret({ decision("eclairer"), decision("securiser"), decision("eclairer"),
			decision("securiser"), decision("attendre", { secondes = 60 }) }, { amebots_max_appels_minute = "60" })
		local vraies = amebots.esprit.outils
		amebots.esprit.outils = function(f)
			local o = vraies(f)
			for _, nom in ipairs({ "eclairer", "securiser" }) do
				o.defs[nom] = { args = {}, ligne = nom, executer = function(_, _, fini)
					core.after(0.5, function() fini(true) end)
					return { ok = true, resume = "commencé", duree = "tache" }
				end }
			end
			return o
		end
		amebots.esprit.declencher(PIOCHE, 3, "x")
		env:step(20)
		T.eq(#recus, 5, "quatre travaux courts, puis la décision d'attendre")
	end)

	T.it("équiper une gare : cinq poser_element différents ne sont pas une boucle, le même répété si (J10)", function()
		local function element(genre, endroit) return decision("poser_element", { type = genre, endroit = endroit }) end
		local function poser_court(env)
			local vraies = amebots.esprit.outils
			amebots.esprit.outils = function(f)
				local o = vraies(f)
				o.defs.poser_element = { ligne = "poser_element", args = { type = { type = "string", max = 20 },
					endroit = { type = "string", max = 20 } }, executer = function(_, _, fini)
					core.after(0.5, function() fini(true) end)
					return { ok = true, resume = "commencé", duree = "tache" }
				end }
				return o
			end
			amebots.esprit.declencher(PIOCHE, 3, "x")
			env:step(20)
			return #env:logs_matching("tâches trop courtes de suite", "action")
		end
		local env, recus = pret({ element("quai", "depart"), element("quai", "arrivee"), element("heurtoir", "arrivee"),
			element("heurtoir", "depart"), element("rail_atc", "depart"), decision("attendre", { secondes = 60 }) },
			{ amebots_max_appels_minute = "60" })
		T.eq(poser_court(env), 0, "aucun répit")
		T.eq(#recus, 6, "cinq éléments, puis la décision d'attendre")
		local env2, recus2 = pret({ element("quai", "depart") }, { amebots_max_appels_minute = "60" })
		T.eq(poser_court(env2), 1, "le même quai sans fin : répit")
		T.eq(#recus2, 4, "la première fois, puis trois répétitions")
	end)

	T.it("tâches finies aussitôt : 3 de suite, puis plus de relance avant la prochaine réflexion", function()
		local env, recus = pret({ decision("aller", { cible = { x = 30, y = 9, z = 30 } }) },
			{ amebots_max_appels_minute = "60" })
		amebots.deplacement.aller = function(_, _, _, fini) -- arrivée immédiate, comme « rentrer » déjà à la base
			core.after(0.5, function() fini(true) end)
			return true
		end
		amebots.esprit.declencher(PIOCHE, 3, "x")
		env:step(20)
		T.eq(#recus, 3, "trois tâches courtes, puis plus rien")
		T.eq(#env:logs_matching("tâches trop courtes de suite", "action"), 1)
		env:step(100)
		T.eq(#recus, 3, "pas de boucle")
	end)

	T.it("consultations enchaînées : 3 au plus, puis la réflexion d'inactivité (pas 60 s)", function()
		local env, recus = pret({ decision("inventaire") },
			{ amebots_max_appels_minute = "60", amebots_reflexion_inactif = "300" })
		amebots.esprit.declencher(PIOCHE, 3, "x")
		env:step(10)
		T.eq(#recus, 3)
		env:step(200)
		T.eq(#recus, 3, "aucune relance au bout de 60 s")
		env:step(150)
		T.ok(#recus > 3, "réflexion d'inactivité au bout de 300 s")
	end)

	T.it("Ollama en panne : rien ne bloque, appels suspendus 30 s puis repris", function()
		local env, recus = pret({ { code = 500 }, decision("attendre", { secondes = 60 }) })
		amebots.esprit.declencher(PIOCHE, 0, "a")
		env:step(2)
		T.eq(#recus, 1)
		T.eq(#env:logs_matching("appels suspendus 30 s", "warning"), 1)
		T.eq(dernier().erreur, "http 500")
		amebots.esprit.declencher(PIOCHE, 0, "b")
		env:step(20)
		T.eq(#recus, 1, "suspendu")
		T.contains(cmd(env, "amelaye", "/amebots status"), "suspendu")
		env:step(15)
		T.eq(#recus, 2, "repris")
		T.eq(dernier().decision.action.outil, "attendre")
	end)

	T.it("pause pendant l'appel : réponse ignorée, rien d'exécuté ; aucun appel en pause", function()
		local env, recus = pret({ decision("rentrer") })
		amebots.esprit.declencher(PIOCHE, 0, "rentre")
		for _ = 1, 30 do
			if #env.http_queue > 0 then break end
			env:step(0.1)
		end
		T.eq(#env.http_queue, 1, "requête en route")
		cmd(env, "amelaye", "/amebots pause Pioche")
		env:step(1)
		T.eq(#recus, 1)
		T.contains(dernier().resultat, "réponse ignorée")
		T.eq(dernier().decision, nil)
		T.eq(amebots.deplacement.en_cours[PIOCHE], nil, "pas parti")
		T.eq(amebots.esprit.declencher(PIOCHE, 0, "x"), false, "pas d'appel en pause")
	end)

	T.it("soupape de charge : en cas de lag, seuls les ordres de l'administratrice partent", function()
		local env, recus = pret({ decision("attendre", { secondes = 60 }) })
		env.lag = 2
		amebots.esprit.declencher(PIOCHE, 3, "tâche finie")
		env:step(3)
		T.eq(#recus, 0)
		amebots.esprit.declencher(PIOCHE, 0, "ordre")
		env:step(3)
		T.eq(#recus, 1)
	end)

	T.it("prise de poste : lâché, le bot se met au travail tout de suite ; de même après une pause", function()
		local recus = {}
		local env = T.env({ settings = REGLAGES, ollama = function(req, body)
			recus[#recus + 1] = { req = req, body = body }
			return require("tests.json").encode(decision("attendre", { secondes = 600 }))
		end })
		cmd(env, "amelaye", "/amebots invoquer Pioche")
		env:step(3)
		T.eq(#recus, 1, "une décision tout de suite, sans attendre la réflexion d'inactivité (3600 s)")
		T.contains(recus[1].body.messages[2].content, "PRISE DE POSTE")
		T.eq(recus[1].req.timeout, 1200, "premier appel du modèle (cache froid) : délai long")
		T.eq(amebots.journal.derniers(PIOCHE, 1)[1].priorite, 3, "priorité 3 : jamais abandonnée comme une réflexion")
		cmd(env, "amelaye", "/amebots pause Pioche")
		env:step(2)
		cmd(env, "amelaye", "/amebots reprendre Pioche")
		env:step(3)
		T.eq(#recus, 2, "de retour de pause : il reprend son poste")
		T.contains(recus[2].body.messages[2].content, "PRISE DE POSTE")
		T.eq(recus[2].req.timeout, 360, "modèle chaud : délai ordinaire")
	end)

	T.it("réflexion d'inactivité : un bot sans rien à faire finit par réfléchir", function()
		local env, recus = pret({ decision("attendre", { secondes = 600 }) }, { amebots_reflexion_inactif = "30" })
		env:step(660) -- la prise de poste a répondu « attendre 600 s »
		T.eq(#recus, 1)
		T.contains(recus[1].messages[2].content, "Rien de prévu")
		T.not_contains(recus[1].messages[2].content, "(avant)", "une seule réflexion en attente")
	end)

	T.it("journal : /amebots journal réservé à l'administratrice", function()
		local env = pret({ decision("attendre", { secondes = 60 }, { pensee = "je souffle" }) })
		amebots.esprit.declencher(PIOCHE, 0, "repos")
		env:step(2)
		T.contains(cmd(env, "amelaye", "/amebots journal Pioche 3"), "attendre")
		T.contains(cmd(env, "alice", "/amebots journal Pioche"), "réservée à l'administratrice")
	end)
end)

T.describe("esprit : modèle de chaque bot", function()
	T.it("sans réglage, le modèle de la fiche : un modèle différent pour chaque bot (exigence)", function()
		T.env({ settings = REGLAGES })
		local C = dofile(ROOT .. "/config.lua")
		local m, err = C.modeles(function() return nil end, { modele_grand = "", modele_petit = "" },
			amebots.fiches.liste, amebots.normaliser)
		T.eq(#err, 0)
		local vus = {}
		for _, f in ipairs(amebots.fiches.liste) do
			T.eq(m[f.nom], f.ollama, f.surnom .. " : modèle de sa fiche")
			T.eq(vus[m[f.nom]], nil, f.surnom .. " : modèle déjà pris par " .. tostring(vus[m[f.nom]]))
			vus[m[f.nom]] = f.surnom
		end
	end)

	T.it("réglage propre au bot d'abord, puis gabarit imposé ; clés sans accents ni espaces", function()
		T.env({ settings = REGLAGES })
		local C = dofile(ROOT .. "/config.lua")
		local cles = {}
		for _, f in ipairs(amebots.fiches.liste) do cles[#cles + 1] = C.cle_bot(f.surnom, amebots.normaliser) end
		table.sort(cles)
		T.eq(table.concat(cles, ","), "archi,galene,inge,le_chef,pioche,sillon,treuil")
		local reglages = { amebots_ollama_modele_treuil = " qwen3:4b ", amebots_ollama_modele_galene = "rm -rf /" }
		local get = function(k) return reglages[k] end
		local m, err = C.modeles(get, { modele_grand = "g", modele_petit = "p" }, amebots.fiches.liste,
			amebots.normaliser)
		T.eq(m["AmeBot-Inge2"], "qwen3:4b", "Treuil : son réglage")
		T.eq(m["AmeBot-Builder1"], "g", "Archi : gabarit grand imposé")
		T.eq(m["AmeBot-Miner2"], "p", "Galène : réglage invalide, gabarit petit imposé")
		T.eq(#err, 1)
		T.contains(err[1], "amebots_ollama_modele_galene invalide")
		m = C.modeles(get, { modele_grand = "g", modele_petit = "" }, amebots.fiches.liste, amebots.normaliser)
		T.eq(m["AmeBot-Miner2"], amebots.fiches.par_nom["AmeBot-Miner2"].ollama, "Galène : gabarit vide, sa fiche")
		T.eq(m["AmeBot-Inge1"], "g", "Inge : gabarit grand imposé")
		T.eq(C.nom_de_modele("hf.co/org/modele:Q4_K_M"), "hf.co/org/modele:Q4_K_M")
		T.eq(C.nom_de_modele("a\"b"), nil)
	end)

	T.it("sans réglage, chaque bot interroge le modèle de sa fiche", function()
		local env, recus = pret({ decision("attendre", { secondes = 60 }) },
			{ amebots_ollama_modele_grand = "", amebots_ollama_modele_petit = "" })
		local fiche = amebots.fiches.par_nom[PIOCHE].ollama
		T.eq(amebots.esprit.ollama.etat, "pret")
		amebots.esprit.declencher(PIOCHE, 0, "x")
		env:step(2)
		T.eq(recus[1].model, fiche)
		T.contains(cmd(env, "amelaye", "/amebots status"), "— " .. fiche)
	end)

	T.it("réglage sans étiquette : « mistral » est présent si Ollama a « mistral:latest »", function()
		local env = T.env({ settings = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
			amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake",
			amebots_ollama_modele_treuil = "mistral", amebots_reflexion_inactif = "3600" },
			tags = { "grand:fake", "petit:fake", "mistral:latest" } })
		cmd(env, "amelaye", "/amebots invoquer tous")
		env:step(1)
		T.eq(#env:logs_matching("absent(s) d'Ollama", "error"), 0)
		T.eq(amebots.esprit.declencher("AmeBot-Inge2", 0, "x"), true, "Treuil réfléchit avec mistral")
	end)

	T.it("settingtypes.txt : un réglage par bot, avec le modèle de sa fiche par défaut", function()
		T.env({ settings = REGLAGES })
		local C = dofile(ROOT .. "/config.lua")
		local h = io.open(ROOT .. "/settingtypes.txt", "r")
		local texte = h:read("*a")
		h:close()
		for _, f in ipairs(amebots.fiches.liste) do
			local cle = "amebots_ollama_modele_" .. C.cle_bot(f.surnom, amebots.normaliser)
			local defaut = texte:match("\n" .. cle .. " %([^)]*%) string ([^\n]*)")
			T.eq(defaut, f.ollama, cle .. " : défaut = champ ollama: de la fiche de " .. f.surnom)
		end
	end)

	T.it("le modèle propre d'un bot part dans sa requête ; status l'affiche", function()
		local env, recus = pret({ decision("attendre", { secondes = 60 }) },
			{ amebots_ollama_modele_pioche = "pioche:fake" })
		amebots.esprit.declencher(PIOCHE, 0, "x")
		env:step(2)
		T.eq(recus[1].model, "pioche:fake")
		T.eq(dernier().modele, "pioche:fake")
		local s = cmd(env, "amelaye", "/amebots status")
		T.contains(s, "Pioche (AmeBot-Miner1) : actif")
		T.contains(s, "— pioche:fake")
		T.contains(s, "— petit:fake")
	end)

	T.it("modèle d'un bot absent d'Ollama : lui seul se tait, erreur qui le nomme, revérifié", function()
		local env = T.env({ settings = { amebots_territoire = "-48,-48,48,48", amebots_admins = "amelaye",
			amebots_ollama_modele_grand = "grand:fake", amebots_ollama_modele_petit = "petit:fake",
			amebots_ollama_modele_treuil = "absent:7b", amebots_reflexion_inactif = "3600" },
			tags = { "grand:fake", "petit:fake" } })
		cmd(env, "amelaye", "/amebots invoquer tous")
		env:step(1)
		T.eq(amebots.esprit.ollama.etat, "pret")
		T.eq(#env:logs_matching("modèle(s) absent(s) d'Ollama : absent:7b (Treuil)", "error"), 1)
		T.eq(amebots.esprit.declencher("AmeBot-Inge2", 0, "x"), false, "Treuil ne réfléchit pas")
		T.eq(amebots.esprit.declencher(PIOCHE, 0, "x"), true, "Pioche, si")
		T.contains(cmd(env, "amelaye", "/amebots status"), "absent:7b (absent d'Ollama)")
		local avant = 0
		for _, r in ipairs(env.http_requests) do if r.url:match("/api/tags$") then avant = avant + 1 end end
		env:step(310)
		local apres = 0
		for _, r in ipairs(env.http_requests) do if r.url:match("/api/tags$") then apres = apres + 1 end end
		T.eq(apres, avant + 1, "nouvelle vérification au bout de 5 minutes")
		T.eq(#env:logs_matching("modèle(s) absent(s) d'Ollama", "error"), 1, "erreur non répétée")
	end)
end)
