-- Archi, cheffe de chantier (demande de l'administratrice, 2026-12-24 : « pour que le tout soit harmonieux ») : la
-- charte d'un quartier, ce qu'elle change aux plans et aux clôtures, ce qui jure, les ordres acceptés d'office, et le
-- dernier mot de l'administratrice.
local T = ...
local ARCHI, SILLON, CHEF = "AmeBot-Builder1", "AmeBot-Fermier1", "AmeBot-Cheminot1"
local CLOTURE, AUTRE = "default:fence_junglewood", "default:fence_wood"

local function charte(o)
	local c = { nom = "Bourg-Fer", x = 0, z = 0, rayon = 40, ambiance = "steampunk", partage = "abords", bot = ARCHI,
		t = 1,
		intention = "un faubourg de forgerons",
		materiaux = { cloture = CLOTURE, lumiere_ext = "default:mese_post_light", base = "default:obsidianbrick" } }
	for k, v in pairs(o or {}) do c[k] = v end
	return c
end

local function banc(reglages)
	local s = { amebots_territoire = "-200,-200,200,200", amebots_admins = "amelaye" }
	for k, v in pairs(reglages or {}) do s[k] = v end
	local env = T.env({ settings = s })
	local b = { evenements = {}, env = env, poses = {}, monde = {} }
	for _, n in ipairs({ CLOTURE, AUTRE }) do
		core.registered_nodes[n] = { walkable = true, groups = { fence = 1, choppy = 2 }, description = n }
		core.registered_items[n] = core.registered_nodes[n]
	end
	local palettes = dofile(T.Mock.ROOT .. "/palettes.lua")
	for _, roles in ipairs({ palettes.STYLES.rustique, palettes.COMMUNS }) do -- de quoi résoudre une palette
		for _, liste in pairs(roles) do
			for _, n in ipairs(liste) do
				core.registered_nodes[n] = core.registered_nodes[n] or { walkable = true, groups = {}, description = n }
				core.registered_items[n] = core.registered_nodes[n]
			end
		end
	end
	core.get_item_group = function(n, g) return ((core.registered_nodes[n] or {}).groups or {})[g] or 0 end
	core.get_node_or_nil = function(p) return { name = b.monde[p.x .. "," .. p.y .. "," .. p.z] or "air" } end
	amebots.annulation.poses_dans = function() return b.poses end
	amebots.presence.entite.objet = function() return { get_pos = function() return { x = 0, y = 9, z = 0 } end } end
	amebots.esprit.declencher = function(bot, _, texte) b.evenements[#b.evenements + 1] = bot .. " : " .. texte end
	for _, n in ipairs({ ARCHI, SILLON, CHEF }) do amebots.etat.bot(amebots.e, n).present = true end
	function b.poser(n, nom)
		for i = 1, n do
			local k = i .. ",9,1"
			b.poses[k], b.monde[k] = true, nom
		end
	end
	function b.dits() return table.concat(b.evenements, "|") end
	return b
end

T.describe("charte : logique", function()
	T.it("le plus petit quartier gagne ; dehors, rien ; même nom : remplacée ; huit au plus", function()
		T.env()
		local M = amebots.charte
		local d, n = M.nouveau(), function(s) return s:lower() end
		M.ajouter(d, charte(), n)
		M.ajouter(d, charte({ nom = "La Place", rayon = 10 }), n)
		T.eq(M.trouver(d, { x = 5, z = 5 }).nom, "La Place")
		T.eq(M.trouver(d, { x = 30, z = 5 }).nom, "Bourg-Fer")
		T.eq(M.trouver(d, { x = 41, z = 0 }), nil)
		T.eq(M.ajouter(d, charte({ nom = "BOURG-FER", ambiance = "nordique" }), n).id, 1)
		T.eq(#d.liste, 2)
		for i = 3, M.MAX do T.ok(M.ajouter(d, charte({ nom = "q" .. i }), n)) end
		local ok, raison = M.ajouter(d, charte({ nom = "de trop" }), n)
		T.eq(ok, nil)
		T.contains(raison, "déjà 8 quartiers")
	end)

	T.it("ce qu'on partage grandit : abords, toits, complet ; un rôle absent ou vide n'y entre pas", function()
		T.env()
		local p = { cloture = "a:c", base = "a:b", chemin = false, toit = "a:t", mur = "a:m" }
		local function cles(t)
			local l = {}
			for k in pairs(t) do l[#l + 1] = k end
			table.sort(l)
			return table.concat(l, ",")
		end
		T.eq(cles(amebots.charte.extraire(p, "abords")), "base,cloture")
		T.eq(cles(amebots.charte.extraire(p, "toits")), "base,cloture,toit")
		T.eq(cles(amebots.charte.extraire(p, "complet")), "base,cloture,mur,toit")
	end)

	T.it("ce qui jure : l'autre clôture, l'autre lampadaire ; pas les rails ni les portillons", function()
		T.env()
		local groupes = function(n, g) return g == "fence" and n:find("fence", 1, true) and 1 or 0 end
		local t = amebots.charte.ecarts({ [CLOTURE] = 9, [AUTRE] = 4, ["default:fence_rail_wood"] = 3,
			["x:fence_gate"] = 1, ["y:post_light_pine"] = 6, ["default:dirt"] = 50 }, charte().materiaux, groupes)
		T.eq(#t, 2)
		T.eq(t[1].nom .. t[1].n .. t[1].role, "y:post_light_pine6lumiere_ext")
		T.eq(t[2].nom .. t[2].n, AUTRE .. "4")
	end)
end)

T.describe("charte : dans le jeu", function()
	T.it("Archi donne le ton ; chacun le lit dans son état ; ambiance inconnue ou hors territoire : refus", function()
		banc()
		local o = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs
		T.ok(o.donner_le_ton and o.diriger and o.tour_de_chantier, "Archi a les outils de la cheffe")
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[SILLON]).defs.diriger, nil, "elle seule")
		local args = { nom = "Bourg-Fer", lieu = { x = 0, y = 9, z = 0 }, rayon = 40, ambiance = "Rustique",
			intention = "simple et chaud" }
		local r = o.donner_le_ton.executer(ARCHI, args)
		T.ok(r.ok, r.resume)
		T.contains(amebots.esprit.etat_texte(SILLON), "Quartier « Bourg-Fer », ambiance rustique")
		T.contains(amebots.esprit.etat_texte(SILLON), "simple et chaud")
		args.ambiance = "inventée"
		T.eq(o.donner_le_ton.executer(ARCHI, args).ok, false)
		args.ambiance, args.lieu = "rustique", { x = 900, y = 9, z = 0 }
		T.eq(o.donner_le_ton.executer(ARCHI, args).ok, false)
	end)

	T.it("un collègue s'installe : elle le sait ; pas si c'est l'administratrice qui ouvre, ni une mine", function()
		local b = banc()
		amebots.charte.poser(charte())
		local z = { type = "ferme", bot = SILLON, ouverte_par = SILLON, p1 = { x = 0, y = 5, z = 0 },
			p2 = { x = 9, y = 12, z = 9 } }
		amebots.charte.installe(z)
		T.contains(b.dits(), ARCHI .. " : CHANTIER : Sillon ouvre une ferme dans ton quartier « Bourg-Fer »")
		for _, autre in ipairs({ { ouverte_par = "amelaye" }, { type = "mine" }, { bot = ARCHI, ouverte_par = ARCHI },
			{ p1 = { x = 90, y = 5, z = 0 }, p2 = { x = 99, y = 12, z = 9 } } }) do
			for k, v in pairs(z) do if autre[k] == nil then autre[k] = v end end
			amebots.charte.installe(autre)
		end
		T.eq(#b.evenements, 1)
	end)

	T.it("un ouvrage qui jure l'appelle, par les blocs ou par l'œil ; un bel ouvrage la laisse tranquille", function()
		local b = banc()
		amebots.charte.poser(charte())
		local p1, p2 = { x = 0, y = 8, z = 0 }, { x = 20, y = 12, z = 5 }
		b.poser(12, CLOTURE)
		amebots.charte.ouvrage(SILLON, "un enclos", p1, p2, { vois = "un enclos", note = 7, accord = 8 })
		T.eq(#b.evenements, 0)
		amebots.charte.ouvrage(SILLON, "un enclos", p1, p2, { vois = "un enclos rose", note = 7, accord = 2 })
		T.contains(b.evenements[1], "accord avec le quartier 2/10")
		b.poser(12, AUTRE)
		amebots.charte.ouvrage(SILLON, "un enclos", p1, p2, nil) -- personne ne voit : les blocs suffisent
		T.contains(b.evenements[2], "12 × " .. AUTRE .. " au lieu de " .. CLOTURE)
		T.eq(#amebots.charte.suivi(), 3)
		amebots.charte.ouvrage(ARCHI, "sa tour", p1, p2, { vois = "x", note = 1 })
		T.eq(#b.evenements, 2, "ses propres ouvrages, elle les juge elle-même")
	end)

	T.it("diriger : ordre accepté d'office chez lui ; deux à la fois par bot, six par heure ; il peut dire non", function()
		local b = banc()
		amebots.zones.zone_de_travail = function(bot) return bot == SILLON and { id = 3, bot = SILLON } or nil end
		local diriger = amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs.diriger.executer
		local function ordre(a, quoi) return diriger(ARCHI, { a = a, lieu = { x = 4, y = 9, z = 4 }, consigne = quoi }) end
		local r = ordre("Sillon", "remplace ta clôture")
		T.ok(r.ok, r.resume)
		local c = amebots.collab.commande(1)
		T.eq(c.statut, "acceptee")
		T.contains(b.dits(), SILLON .. " : ORDRE DE CHANTIER n° 1 de Archi, cheffe de chantier")
		T.ok(ordre("Sillon", "et peins la porte").ok)
		T.contains(ordre("Sillon", "et le toit").resume, "déjà 2 ordres")
		T.contains(ordre("le Chef", "un quai plus clair").resume, "une zone doit y être ouverte")
		T.eq(amebots.collab.commande(3).statut, "ouverte", "pas de droit de travailler là : rien d'office")
		T.eq(ordre("Archi", "x").ok, false)
		T.ok(amebots.collab.reponse(1, SILLON, false, "les bêtes sont dedans"))
		T.contains(b.dits(), "refuse ta commande n° 1")
		for i = 1, 3 do amebots.collab.reponse(i + 1, ARCHI, false, "") ordre("Sillon", "ordre " .. i) end
		T.contains(ordre("Sillon", "encore").resume, "assez d'ordres")
	end)

	T.it("la clôture de la charte, s'il y en a assez dans le sac ; sinon la plus fournie, et le message dit laquelle",
		function()
		banc()
		amebots.charte.poser(charte())
		local F = dofile(T.Mock.ROOT .. "/outils/ferme.lua")
		local sac = { [CLOTURE] = 20, [AUTRE] = 60 }
		F.sac = function() return sac end
		T.eq((F.choisir_cloture(SILLON, { x = 0, z = 0 }, 18)), CLOTURE)
		T.eq((F.choisir_cloture(SILLON, { x = 0, z = 0 }, 30)), AUTRE)
		T.eq((F.choisir_cloture(SILLON, { x = 90, z = 0 }, 18)), AUTRE, "hors du quartier, la plus fournie")
		T.contains(select(2, F.cloture_voulue({ x = 0, z = 0 })), "Archi veut")
	end)

	T.it("Sillon refait sa clôture poteau par poteau : les siens seulement, et s'il a de quoi", function()
		local b = banc()
		amebots.charte.poser(charte())
		core.load_area = function() end
		amebots.presence.entite.objet = function() return { get_pos = function() return { x = 5, y = 9, z = 5 } end } end
		local E = dofile(T.Mock.ROOT .. "/outils/elevage.lua")
		E.init(dofile(T.Mock.ROOT .. "/outils/ferme.lua"))
		E = E.defs.construire_enclos
		amebots.stockage:set_string("ferme:" .. SILLON, core.write_json({ suivant = 2, champs = {}, enclos = {
			["1"] = { id = 1, r = { x0 = 0, z0 = 0, x1 = 9, z1 = 9 }, y = 8, espece = "mouton" } } }))
		b.poser(6, AUTRE) -- (1..6, 9, 1)
		b.monde["7,9,1"] = AUTRE -- celle-là n'est pas à lui
		amebots.annulation.siens = function() return b.poses end
		local sac, lancee = {}, nil
		amebots.actions.inventaire.get = function()
			return { get_list = function() return { ItemStack(sac[1] or "") } end }
		end
		amebots.taches.lancer = function(_, nom, etapes) lancee = { nom = nom, etapes = etapes } return lancee end
		local function clore() return E.executer(SILLON, { lieu = { x = 5, y = 9, z = 5 }, largeur = 8, profondeur = 8,
			espece = "mouton" }, function() end) end
		T.contains(clore().resume, "il te faut 6 × ")
		sac[1] = CLOTURE .. " 10"
		local r = clore()
		T.ok(r.ok, r.resume)
		local e = lancee.etapes
		local premier = e[1].op == "creuser" and 1 or 2
		T.eq(e[premier].op .. e[premier + 1].op .. e[premier + 2].op, "creuserplacercreuser", "un trou à la fois")
		T.eq(e[premier + 1].nom, CLOTURE)
		for _, x in ipairs(e) do T.ok(not x.pos or x.pos.x < 7, "pas celle d'un autre") end
	end)

	T.it("l'administratrice a le dernier mot : elle seule efface ; et le réglage coupe tout", function()
		banc()
		amebots.charte.poser(charte())
		local function dire(nom, s) return select(2, core.registered_chatcommands.amebots.func(nom, s)) end
		T.contains(dire("amelaye", "charte"), "Bourg-Fer")
		T.eq(#amebots.charte.liste(), 1)
		T.contains(dire("amelaye", "charte effacer 1"), "Effacé")
		T.eq(#amebots.charte.liste(), 0)
		amebots.charte.poser(charte())
		amebots.cfg.charte = false
		T.eq(amebots.charte.ici({ x = 0, z = 0 }), nil)
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[ARCHI]).defs.diriger, nil)
	end)
end)
