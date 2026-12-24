-- La ville (jalon J10b, docs/SPEC.md §7.5) : le compilateur (plans/ville.lua, logique pure), le carnet des parcelles
-- (ville.lua) et ses garde-fous. Le vrai terrain, le vrai pavage : tests/integration (partie 13), scénario `ville`.
local T = ...
local ROOT = T.Mock.ROOT
local plans = dofile(ROOT .. "/plans/ville.lua")
local json = require("tests.json")
local ARCHI, INGE, PIOCHE, SILLON, CHEF = "AmeBot-Builder1", "AmeBot-Inge1", "AmeBot-Miner1", "AmeBot-Fermier1",
	"AmeBot-Cheminot1"

local function programme(trace, plus)
	local p = { nom = "Bourg-Essai", caractere = "un bourg d'essai", trace = trace or "rue_principale",
		quartiers = {
			{ nom = "Le Carreau", ambiance = "maisons serrées", parcelles = { { fonction = "maison", nombre = 6,
				taille = "petite" }, { fonction = "halle", taille = "grande" }, { fonction = "marche", taille = "moyenne" } } },
			{ nom = "Les Verriers", ambiance = "ateliers", parcelles = { { fonction = "atelier", nombre = 2,
				taille = "moyenne" }, { fonction = "maison", nombre = 5 }, { fonction = "ferme" } } } },
		place = { taille = "moyenne", centre = "fontaine" }, gare = true, entree_mine = true }
	for k, v in pairs(plus or {}) do p[k] = v end
	return p
end
local function collines(x, z)
	return math.floor(10 + 6 * math.sin(x / 26) * math.cos(z / 31) + 0.5)
end
local function terrain(o)
	o = o or {}
	return { cote = o.cote or 128, sol = o.sol or collines, eau = o.eau or function() return false end, pris = o.pris,
		dues = o.dues }
end
local function touche(a, b, g) return plans.touche(a, b, g) end

-- Ce que tout plan doit respecter, quel que soit le tracé.
local function verifier(plan, t, quoi)
	local L = plan.cote
	for i, p in ipairs(plan.parcelles) do
		T.eq(p.id, i, quoi)
		T.ok(p.x0 >= 1 and p.z0 >= 1 and p.x1 <= L - 2 and p.z1 <= L - 2, quoi .. " : dans l'emprise, " .. i)
		for x = p.x0, p.x1 do for z = p.z0, p.z1 do
			T.ok(not t.eau(x, z), quoi .. " : au sec, " .. i)
		end end
		for j = i + 1, #plan.parcelles do
			local q = plan.parcelles[j]
			T.ok(p.fonction == "rue" and q.fonction == "rue" or not touche(p, q),
				("%s : %d (%s) et %d (%s) se chevauchent"):format(quoi, i, p.fonction, j, q.fonction))
		end
		if not plans.FONCTIONS[p.fonction].voirie then -- façade sur une rue, ou sur la place
			local devant = { x0 = p.x0, z0 = p.z0, x1 = p.x1, z1 = p.z1 }
			local d = ({ sud = { "z0", -1 }, nord = { "z1", 1 }, ouest = { "x0", -1 }, est = { "x1", 1 } })[p.facade]
			devant[d[1]] = devant[d[1]] + d[2]
			local rue = false
			for _, q in ipairs(plan.parcelles) do
				rue = rue or (q.fonction == "rue" or q.fonction == "place") and touche(devant, q)
			end
			T.ok(rue, quoi .. " : la parcelle " .. i .. " donne sur une rue, ou sur la place")
		end
	end
	for i, r in ipairs(plan.rues) do
		T.eq(#r.niveaux, r.n, quoi)
		for s = 2, r.n do T.ok(math.abs(r.niveaux[s] - r.niveaux[s - 1]) <= 1, quoi .. " : une marche à la fois") end
		for _, c in ipairs(plans.carrefours(plan.rues, i)) do -- deux rues se croisent à la même hauteur
			local a = plan.rues[c.avec]
			local y = r.niveaux[math.max(1, math.min(r.n, c.s))]
			local ya = a.niveaux[math.max(1, math.min(a.n, r.c - a.u0))]
			T.eq(y, ya, ("%s : carrefour %d-%d"):format(quoi, i, c.avec))
			-- et elle y reste sur toute la largeur de l'autre, trottoirs compris (un trou d'un bloc, sinon : J10b)
			for s = c.s - plans.bord(a.type), c.s + plans.bord(a.type) do
				T.eq(r.niveaux[s] or ya, ya, ("%s : carrefour %d-%d, à %d de son axe"):format(quoi, i, c.avec, s - c.s))
			end
		end
	end
end

local function compter(plan, fonction)
	local n = 0
	for _, p in ipairs(plan.parcelles) do if p.fonction == fonction then n = n + 1 end end
	return n
end

T.describe("ville : le plan (logique pure)", function()
	T.it("quatre tracés, collines : rien ne se chevauche, tout donne sur rue, les carrefours sont de niveau", function()
		for _, trace in ipairs(plans.TRACES) do
			local t = terrain()
			local plan, raison = plans.compiler(programme(trace), t)
			T.ok(plan, trace .. " : " .. tostring(raison))
			verifier(plan, t, trace)
			T.eq(compter(plan, "place"), 1, trace)
			T.ok(#plan.parcelles >= 18, trace .. " : " .. #plan.parcelles)
		end
	end)

	T.it("même programme, même terrain : même plan ; un autre terrain, un autre plan", function()
		local a, b = plans.compiler(programme(), terrain()), plans.compiler(programme(), terrain())
		T.eq(json.encode(a), json.encode(b))
		local c = plans.compiler(programme(), terrain({ sol = function(x, z) return collines(z + 40, x) end }))
		T.ok(json.encode(a) ~= json.encode(c))
	end)

	T.it("rive : un quai au bord de l'eau, jamais dedans ; sans eau, une rue principale, et c'est dit", function()
		local t = terrain({ sol = function(_, z) return math.floor(4 + z / 12) end, eau = function(_, z) return z < 28 end })
		local plan = T.ok(plans.compiler(programme("rive"), t))
		verifier(plan, t, "rive")
		T.eq(plan.rues[1].nom, "le Quai")
		T.ok(plan.rues[1].axe == "x" and plan.rues[1].c < 40, "le long de l'eau : " .. plan.rues[1].c)
		T.contains(T.ok(plans.compiler(programme("rive"), terrain())).remarques[1], "pas de rive ici")
	end)

	T.it("ce qui est déjà à quelqu'un est contourné ; un terrain noyé ou une falaise : non, avec la raison", function()
		local base = { x0 = 50, z0 = 48, x1 = 84, z1 = 82 }
		local t = terrain({ sol = function() return 10 end, pris = function(a, b, c, d)
			return touche(base, { x0 = a, z0 = b, x1 = c, z1 = d })
		end })
		local plan = T.ok(plans.compiler(programme("grille"), t))
		for _, p in ipairs(plan.parcelles) do T.ok(not touche(p, base), "parcelle " .. p.id .. " sur la base") end
		T.eq(plans.compiler(programme(), terrain({ eau = function() return true end })), nil)
		local non, raison = plans.compiler(programme(), terrain({ sol = function(x) return x * 3 end }))
		T.eq(non, nil)
		T.contains(raison, "relief")
	end)

	T.it("ce qui ne tient pas est retiré, les grandes d'abord ; un village garde ses maisons", function()
		local gros = programme()
		gros.quartiers[1].parcelles = { { fonction = "halle", nombre = 6, taille = "grande" }, { fonction = "maison",
			nombre = 6 } }
		local plan = T.ok(plans.compiler(gros, terrain({ cote = 72, dues = { "atelier", "station_telesiege" } })))
		local grandes = 0
		for _, d in ipairs(plan.retirees) do if d.taille == "grande" then grandes = grandes + 1 end end
		T.ok(grandes >= 4, "grandes retirées : " .. grandes)
		T.ok(compter(plan, "maison") >= 3, "maisons gardées : " .. compter(plan, "maison"))
		T.eq(compter(plan, "station_telesiege"), 0, "pas la place des métiers en plus")
	end)

	T.it("40 parcelles au plus ; une seule gare ; chaque métier présent a sa part, au bord s'il le faut", function()
		local beaucoup = programme(nil, { gare = false, entree_mine = false })
		for _ = 1, 8 do table.insert(beaucoup.quartiers[2].parcelles, { fonction = "maison", nombre = 12 }) end
		table.insert(beaucoup.quartiers[1].parcelles, { fonction = "gare", nombre = 5 })
		T.eq(#plans.demandes(beaucoup, { "entree_mine", "ferme" }, 128), 40)
		local plan = T.ok(plans.compiler(programme(), terrain({ dues = { "entree_mine", "station_telesiege", "atelier" } })))
		T.eq(compter(plan, "gare"), 1)
		T.eq(compter(plan, "station_telesiege"), 1)
		for _, p in ipairs(plan.parcelles) do
			if p.fonction == "gare" then
				T.ok(math.min(p.x0, p.z0, 127 - p.x1, 127 - p.z1) <= 6, "au bord")
				local long = (p.sortie == "est" or p.sortie == "ouest") and p.x1 - p.x0 or p.z1 - p.z0
				T.eq(long + 1, 28, "ses voies sortent de la ville, sortie " .. p.sortie)
			end
		end
	end)

	T.it("sous la ville : 8 blocs sous le sol le plus bas des environs ; hors de la ville, rien à dire", function()
		local plan = T.ok(plans.compiler(programme(), terrain({ sol = function(x) return x < 64 and 10 or 14 end })))
		T.eq(plans.dessous(plan, 20, 20), 2)
		T.eq(plans.dessous(plan, 100, 20), 6)
		T.eq(plans.dessous(plan, 65, 20), 2, "près de la marche, le plus bas compte")
		T.eq(plans.dessous(plan, -1, 20), nil)
	end)

	T.it("la place : pavée jusqu'au bord, le milieu laissé à son édifice, une lampe par coin", function()
		local p = plans.paver_place(9, 5)
		local n = {}
		for _, x in ipairs(p.noeuds) do n[x[4]] = (n[x[4]] or 0) + 1 end
		T.eq(n.gazon, 121)
		T.eq(n.lanterne, 4)
		T.eq(n.poteau, 12)
		T.eq(n.pavage + n.bordure + n.motif + n.gazon, 19 * 19)
	end)

	T.it("la place centrale : quatre rues en font le tour, et des façades la ferment en face", function()
		local plan = T.ok(plans.compiler(programme("place_centrale"), terrain({ sol = function() return 10 end })))
		local place
		for _, p in ipairs(plan.parcelles) do if p.fonction == "place" then place = p end end
		local cotes = {}
		for _, r in ipairs(plan.rues) do
			local e = plans.rect_rue(r)
			if touche(e, place, 1) then
				cotes[#cotes + 1] = r.axe .. (r.axe == "x" and (r.c > place.z0 and "+" or "-") or (r.c > place.x0 and "+" or "-"))
			end
		end
		table.sort(cotes)
		T.eq(table.concat(cotes, " "), "x+ x- z+ z-")
		local village = T.ok(plans.compiler(programme("place_centrale"), terrain({ cote = 64,
			sol = function() return 10 end })))
		T.ok(#village.rues == 2 and #village.parcelles >= 6, "un village : deux rues, " .. #village.parcelles)
	end)

	T.it("la place est bordée : là où aucune rue ne passe, une façade la regarde", function()
		for _, trace in ipairs({ "rue_principale", "grille" }) do
			local plan = T.ok(plans.compiler(programme(trace), terrain({ sol = function() return 10 end })))
			local place, ouverts = nil, 0
			for _, p in ipairs(plan.parcelles) do if p.fonction == "place" then place = p end end
			for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
				local bande = { x0 = place.x0 + d[1], x1 = place.x1 + d[1], z0 = place.z0 + d[2], z1 = place.z1 + d[2] }
				local bordee = false
				for _, p in ipairs(plan.parcelles) do bordee = bordee or p ~= place and touche(bande, p) end
				if not bordee then ouverts = ouverts + 1 end
			end
			T.ok(ouverts <= 1, trace .. " : côtés ouverts " .. ouverts)
		end
	end)

	T.it("une rue s'arrête après sa dernière parcelle ; un cul-de-sac se ferme, la première rue traverse tout", function()
		local fermes, courtes = 0, 0
		for _, trace in ipairs(plans.TRACES) do
			local plan = T.ok(plans.compiler(programme(trace), terrain()))
			T.ok(plan.rues[1].n >= 100 or trace == "rive", trace .. " : " .. plan.rues[1].n)
			for i, r in ipairs(plan.rues) do
				T.eq(#r.niveaux, r.n)
				if r.n < 100 then courtes = courtes + 1 end
				for quoi in pairs(r.bouts) do
					fermes = fermes + 1
					local s = quoi == "debut" and 1 or r.n
					T.ok(r.u0 + s > 3 and r.u0 + s < 124, "pas au bord de la ville")
					T.ok(i > 1, "la première rue reste ouverte : c'est par elle qu'on arrive")
				end
			end
		end
		T.ok(fermes > 0 and courtes > 0, fermes .. " bouts fermés")
	end)

	T.it("clôture sur trois côtés, haies au quartier suivant, l'allée menée au trottoir ; façade ouverte", function()
		local p = { fonction = "maison", quartier = 1, facade = "sud", x0 = 0, x1 = 12, z0 = 0, z1 = 14 }
		local pris, allee = { ["6,1"] = true, ["0,7"] = true }, { ["6,1"] = true }
		local n = {}
		for _, c in ipairs(plans.habiller(p, pris, allee)) do
			n[c[3]] = (n[c[3]] or 0) + 1
			T.ok(c[3] == "chemin" and c[1] == 6 and c[2] == 0 or c[3] == "cloture" and c[2] > 0, c[1] .. "," .. c[2])
			T.ok(not (c[1] == 0 and c[2] == 7), "ni sur le bâtiment")
		end
		T.eq(n.chemin, 1)
		T.eq(n.cloture, 13 + 13 + 13 - 1)
		p.quartier = 2
		T.eq(plans.habiller(p, pris, allee)[1][3], "haie")
		p.fonction = "halle"
		T.eq(#plans.habiller(p, pris, allee), 0, "une halle reste ouverte à tous")
	end)

	T.it("un plan se pose façade sur rue, à un bloc, au milieu ; trop grand : non", function()
		local tourner = dofile(ROOT .. "/plans/orienter.lua").tourner
		local plan = { largeur = 7, profondeur = 5, emprise = { x0 = 0, z0 = -1, x1 = 6, z1 = 4 } }
		for _, cas in ipairs({ { "sud", 5, 4 }, { "nord", 5, 6 }, { "ouest", 4, 5 }, { "est", 6, 5 } }) do
			local p = { x0 = 100, z0 = 200, x1 = 110, z1 = 210 }
			local l = T.ok(plans.implanter(p, plan, cas[1], tourner))
			T.eq(l.x - 100, cas[2], cas[1] .. " x")
			T.eq(l.z - 200, cas[3], cas[1] .. " z")
		end
		local non, raison = plans.implanter({ x0 = 0, z0 = 0, x1 = 5, z1 = 5 }, plan, "sud", tourner)
		T.eq(non, nil)
		T.contains(raison, "trop grand pour la parcelle : 7 × 6")
	end)
end)

-- Le carnet -----------------------------------------------------------------------------------------------------------
local PLAT -- le plan de la ville d'essai, sur un terrain plat : compilé une fois
local function banc(settings)
	settings = settings or {}
	settings.amebots_territoire = settings.amebots_territoire or "-300,-300,300,300"
	local env = T.env({ settings = settings })
	core.get_node_or_nil = function(p) return { name = p.y <= 10 and "default:dirt" or "air" } end
	core.get_node = core.get_node_or_nil
	core.registered_nodes["default:dirt"] = { walkable = true, groups = { crumbly = 3 } }
	core.registered_nodes.air = { walkable = false, buildable_to = true, groups = {} }
	core.load_area = function() end
	local dits = {}
	amebots.esprit.declencher = function(bot, _, texte) dits[#dits + 1] = bot .. " : " .. texte end
	amebots.etat.actif = function() return true end
	PLAT = PLAT or json.encode(T.ok(plans.compiler(programme(), terrain({ sol = function() return 10 end }))))
	local v = T.ok(amebots.ville.fonder(ARCHI, plans.poser(json.decode(PLAT), -64, -64), {}))
	return v, dits, env
end
local function trouver(v, fonction, etat)
	for _, p in ipairs(v.parcelles) do
		if p.fonction == fonction and (not etat or p.etat == etat) then return p end
	end
end
local function fiche(bot) return amebots.fiches.par_nom[bot] end

T.describe("ville : le carnet des parcelles", function()
	T.it("fonder : une zone au nom d'Archi, où personne n'a le droit de bâtir, elle comprise ; tous y vont", function()
		local v = banc()
		local z = amebots.zones.zones()[tostring(v.zone)]
		T.ok(z.type == "ville" and z.bot == ARCHI and z.invites[SILLON])
		for _, bot in ipairs({ ARCHI, INGE, PIOCHE }) do
			T.eq(amebots.zones.zone_de_travail(bot, { x = 0, y = 11, z = 0 }), nil, bot)
			T.eq(amebots.zones.dans_ses_zones_xz(bot, { x = 0, y = 11, z = 0 }), false)
			T.ok(amebots.zones.circule(bot, { x = 0, y = 11, z = 0 }))
		end
		local _, raison = amebots.garde.verifier(ARCHI, "creuser", { x = 0, y = 10, z = 0 })
		T.contains(core.get_translated_string("fr", raison), "hors de tes zones")
		local non = amebots.ville.fonder(ARCHI, { x0 = -60, z0 = -60, cote = 64, bas = 10, haut = 10 }, {})
		T.eq(non, nil, "une seule ville à la fois au même endroit")
	end)

	T.it("prendre ouvre une zone de son métier, à la mesure de la parcelle ; pas le métier d'un autre", function()
		local v = banc()
		local f = trouver(v, "ferme")
		local ok, raison = amebots.ville.prendre(ARCHI, f.id)
		T.eq(ok, nil)
		T.contains(core.get_translated_string("fr", raison), "pas ton métier")
		T.ok(amebots.ville.prendre(SILLON, f.id))
		local z = amebots.zones.zone_de_travail(SILLON, { x = f.x0, y = 11, z = f.z0 })
		T.ok(z and z.type == "ferme" and z.parcelle == f.id and z.p1.x == f.x0 and z.p2.z == f.z1)
		T.eq(amebots.zones.zone_de_travail(SILLON, { x = f.x0 - 1, y = 11, z = f.z0 }), nil, "pas un bloc à côté")
		T.eq(amebots.zones.zone_de_travail(ARCHI, { x = f.x0, y = 11, z = f.z0 }), nil, "Archi non plus")
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(SILLON, f.id))), "tu la tiens déjà")
		T.contains(amebots.ville.etat(SILLON), "tu tiens : parcelle " .. f.id)
	end)

	T.it("deux parcelles à la fois ; un quartier avant l'autre ; personne n'attend un collègue absent", function()
		local v = banc()
		local l = amebots.ville.libres(v, fiche(ARCHI))
		T.eq(l[1].fonction, "rue", "la Grand-Rue d'abord")
		local loin
		for _, p in ipairs(v.parcelles) do if p.quartier == 2 and p.fonction == "maison" then loin = p end end
		local ok, raison = amebots.ville.prendre(ARCHI, loin.id)
		T.eq(ok, nil)
		T.contains(core.get_translated_string("fr", raison), "d'abord le quartier « Le Carreau »")
		T.ok(amebots.ville.prendre(ARCHI, l[1].id) and amebots.ville.prendre(ARCHI, l[2].id))
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(ARCHI, l[3].id))), "tu en tiens déjà 2")
		-- Inge n'a rien au premier quartier : le second lui est ouvert
		T.ok(amebots.ville.prendre(INGE, trouver(v, "atelier").id))
	end)

	T.it("terminer se vérifie ; un chantier se referme, une ferme reste ouverte ; la dernière finit la ville", function()
		local v, dits = banc()
		local maison, champ = trouver(v, "marche"), trouver(v, "ferme")
		T.ok(amebots.ville.prendre(ARCHI, maison.id) and amebots.ville.prendre(SILLON, champ.id))
		local ok, raison = amebots.ville.terminer(ARCHI, maison.id)
		T.eq(ok, nil)
		T.contains(raison, "rien n'y est encore bâti")
		local c = { id = 3, bot = ARCHI, etat = "en_cours", emprise = { { x = maison.x0, y = 10, z = maison.z0 },
			{ x = maison.x1, y = 20, z = maison.z1 } } }
		amebots.esprit.construction.chantiers = function() return { c } end
		T.contains(select(2, amebots.ville.terminer(ARCHI, maison.id)), "chantier 3")
		c.etat = "fini"
		local zone = maison.zone
		T.ok(amebots.ville.terminer(ARCHI, maison.id))
		T.eq(amebots.zones.zones()[tostring(zone)], nil, "on n'y touche plus")
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(ARCHI, maison.id))), "elle est finie")
		amebots.ville.VERIFIER.ferme = function() return true end
		T.ok(amebots.ville.terminer(SILLON, champ.id))
		T.ok(amebots.zones.zone_de_travail(SILLON, { x = champ.x0, y = 11, z = champ.z0 }), "il faut bien récolter")
		for _, p in ipairs(v.parcelles) do if p.etat ~= "finie" and p ~= v.parcelles[1] then p.etat = "finie" end end
		T.ok(amebots.ville.prendre(ARCHI, 1))
		v.parcelles[1].pave = true
		T.ok(amebots.ville.terminer(ARCHI, 1))
		T.eq(v.etat, "finie")
		T.contains(table.concat(dits, "|"), "TA VILLE « Bourg-Essai » est finie")
		T.eq(amebots.ville.courante(), nil, "une autre peut naître, ailleurs")
	end)

	T.it("un champ interrompu n'est pas une ferme finie ; un enclos fermé, si", function()
		local v = banc()
		local p = trouver(v, "ferme")
		T.ok(amebots.ville.prendre(SILLON, p.id))
		local ferme = dofile(ROOT .. "/outils/ferme.lua")
		local r = { x0 = p.x0 + 2, z0 = p.z0 + 2, x1 = p.x0 + 6, z1 = p.z0 + 6 }
		ferme.noter(SILLON, "champs", { r = r, y = 10 })
		local faites = 3
		core.get_node = function(q) -- les premières cases seulement sont labourées
			local i = (q.x - r.x0) * 5 + q.z - r.z0
			return { name = i < faites and "farming:soil_wet" or "default:dirt" }
		end
		core.get_item_group = function(nom, g) return nom == "farming:soil_wet" and g == "soil" and 3 or 0 end
		local ok, manque = amebots.ville.terminer(SILLON, p.id)
		T.eq(ok, nil)
		T.contains(manque, "n'est pas fini : 3 cases sur 25")
		faites = 20
		T.ok(amebots.ville.terminer(SILLON, p.id), "les rigoles et un raté n'y changent rien")
		local w = banc()
		local q = trouver(w, "ferme")
		T.ok(amebots.ville.prendre(SILLON, q.id))
		dofile(ROOT .. "/outils/ferme.lua").noter(SILLON, "enclos", { r = { x0 = q.x0 + 1, z0 = q.z0 + 1, x1 = q.x0 + 7,
			z1 = q.z0 + 7 }, y = 10 })
		T.ok(amebots.ville.terminer(SILLON, q.id))
	end)

	T.it("là où deux de ses zones se recouvrent, la plus récente compte, toujours la même ; la base en dernier", function()
		local v = banc()
		local g = trouver(v, "gare")
		T.ok(amebots.ville.prendre(CHEF, g.id))
		local ligne = amebots.zones.ouvrir(fiche(CHEF), "couloir", { x = g.x0 + 2, y = 8, z = g.z0 + 2 },
			{ x = g.x1 + 20, y = 18, z = g.z1 - 2 }, {}, CHEF)
		for _ = 1, 5 do
			T.eq(amebots.zones.zone_de_travail(CHEF, { x = g.x0 + 3, y = 11, z = g.z0 + 3 }).id, ligne.id)
		end
		T.eq(amebots.zones.zone_de_travail(CHEF, { x = g.x0, y = 11, z = g.z0 }).parcelle, g.id)
	end)

	T.it("rendre : libre pour tous ; commencée, elle attend celui qui l'a commencée", function()
		local v = banc()
		local mine = trouver(v, "entree_mine")
		T.ok(amebots.ville.prendre(PIOCHE, mine.id))
		T.ok(amebots.ville.rendre(PIOCHE, mine.id))
		T.ok(mine.etat == "libre" and not mine.entame)
		T.ok(amebots.ville.prendre("AmeBot-Miner2", mine.id))
		amebots.annulation.poses_dans = function() return { ["1,2,3"] = true } end
		T.ok(amebots.ville.rendre("AmeBot-Miner2", mine.id))
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(PIOCHE, mine.id))),
			"Galène l'a commencée")
		T.ok(amebots.ville.prendre("AmeBot-Miner2", mine.id))
	end)

	T.it("zone d'une parcelle fermée par la Reine : personne ne la reprend, sauf si elle la rouvre", function()
		local v = banc()
		local f, annulees = trouver(v, "ferme"), {}
		T.ok(amebots.ville.prendre(SILLON, f.id))
		amebots.taches.en_cours[SILLON], amebots.taches.annuler = {}, function(bot) annulees[#annulees + 1] = bot end
		local _, n = amebots.ville.compter(v)
		amebots.zones.fermer(f.zone)
		amebots.taches.en_cours[SILLON] = nil
		T.eq(table.concat(annulees, ","), SILLON, "son travail s'arrête aussitôt")
		amebots.ville.menage()
		T.eq(f.etat, "fermee")
		for _, p in ipairs(amebots.ville.libres(v, fiche(SILLON))) do T.ok(p.id ~= f.id, "on ne la lui propose plus") end
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(SILLON, f.id))), "la Reine l'a fermée")
		T.eq(select(2, amebots.ville.compter(v)), n - 1, "elle ne manque pas à la ville")
		T.contains(table.concat(amebots.ville.registre(), " "), f.id .. " ferme fermée")
		T.eq(amebots.ville.rouvrir(1), nil, "une parcelle qui n'est pas fermée ne se rouvre pas")
		T.ok(amebots.ville.rouvrir(f.id))
		T.ok(amebots.ville.prendre(SILLON, f.id))
	end)

	T.it("la Reine ferme la zone de la ville : les chantiers des parcelles s'arrêtent aussi", function()
		local v = banc()
		local r = trouver(v, "rue")
		T.ok(amebots.ville.prendre(ARCHI, r.id))
		local zone = r.zone
		amebots.zones.fermer(v.zone)
		T.eq(v.etat, "abandonnee")
		T.eq(amebots.ville.courante(), nil)
		T.eq(amebots.zones.zones()[tostring(zone)], nil, "la zone de la rue est fermée")
		T.eq(amebots.zones.zone_de_travail(ARCHI, { x = r.x0, y = 11, z = r.z0 }), nil)
	end)

	T.it("une seule ville à la fois, même loin de la première", function()
		banc({ amebots_territoire = "-400,-400,400,400" })
		local w, non = amebots.ville.fonder(ARCHI, plans.poser(json.decode(PLAT), 150, 150), {})
		T.eq(w, nil)
		T.contains(core.get_translated_string("fr", non), "déjà une ville")
	end)

	T.it("la ville n'enferme pas un bot sans zone dans ses rues", function()
		T.env({ settings = { amebots_territoire = "-300,-300,300,300" } })
		T.eq(amebots.zones.a_des_zones(PIOCHE), false)
		banc()
		T.eq(amebots.zones.a_des_zones(PIOCHE), false, "invité en ville n'est pas une zone de travail")
	end)

	T.it("sur sa place finie, Archi n'ouvre plus de route", function()
		local v = banc()
		local r = trouver(v, "place")
		T.ok(amebots.ville.prendre(ARCHI, r.id))
		r.pave = true
		T.ok(amebots.ville.terminer(ARCHI, r.id))
		T.ok(amebots.zones.refus_ouverture(fiche(ARCHI), "route", { x = r.x0, y = 6, z = r.z0 },
			{ x = r.x1, y = 20, z = r.z1 }) ~= nil)
	end)

	T.it("la voie d'une gare part du fond de sa parcelle, vers le dehors", function()
		local v = banc()
		local p = T.ok(trouver(v, "gare"))
		for sortie, but in pairs({ est = { "x", p.x0 + 4 }, ouest = { "x", p.x1 - 4 }, nord = { "z", p.z0 + 4 },
				sud = { "z", p.z1 - 4 } }) do
			p.sortie = sortie
			T.eq(amebots.ville.fond_de_gare("parcelle:" .. p.id, 4)[but[1]], but[2], sortie)
		end
		T.eq(amebots.ville.fond_de_gare("parcelle:1", 4), nil, "une rue n'est pas une gare")
	end)

	T.it("le sol d'une parcelle est relu quand la carte dort, jamais deviné", function()
		local v = banc()
		local p, eveil = trouver(v, "entree_mine"), false
		core.get_node_or_nil = function(q)
			return eveil and { name = q.y <= 12 and "default:dirt" or "air" } or nil
		end
		core.load_area = function() eveil = true end
		T.eq(amebots.ville.centre(p).y, 13)
	end)

	T.it("on va devant une maison finie, au bord de la place : jamais sur le toit ni sur la fontaine", function()
		local v = banc()
		local m, place = trouver(v, "maison"), trouver(v, "place")
		m.facade = "est"
		local c = amebots.ville.lieu("parcelle:" .. m.id)
		T.ok(c.x > m.x0 and c.x < m.x1, "à bâtir : en son milieu")
		m.etat, place.etat = "finie", "finie"
		c = amebots.ville.lieu("parcelle " .. m.id)
		T.ok(c.x == m.x1 + 1 and c.z > m.z0 and c.z < m.z1 and c.y == m.niveau + 1, "un pas dans la rue")
		c = amebots.ville.lieu("ville")
		T.ok(c.z == place.z0 + 1 and c.y == place.niveau + 1, "au bord de la place")
		local f = trouver(v, "ferme")
		f.etat = "finie"
		T.eq(amebots.ville.lieu("parcelle:" .. f.id).x, amebots.ville.centre(f).x, "dans son champ, il y travaille")
	end)

	T.it("dans une ville finie, « ville » et ses parcelles restent des lieux ; abandonnée, non", function()
		local v = banc()
		local m = trouver(v, "maison")
		for _, p in ipairs(v.parcelles) do p.etat, p.bot = "finie", ARCHI end
		v.etat = "finie"
		T.eq(amebots.ville.courante(), nil, "une autre peut naître")
		T.eq(amebots.ville.habitee(), v)
		T.ok(amebots.ville.lieu("ville"), "on va encore à la ville")
		T.ok(amebots.ville.lieu("parcelle:" .. m.id), "et devant ses maisons")
		T.contains(table.concat(amebots.ville.lieux(ARCHI), ","), "ville,parcelle:")
		T.eq(select(2, amebots.ville.prendre(ARCHI, m.id)) ~= nil, true, "on n'y bâtit plus")
		v.etat = "abandonnee"
		T.eq(amebots.ville.lieu("ville"), nil)
	end)

	T.it("relue depuis le stockage, la ville est la même", function()
		local v = banc()
		T.ok(amebots.ville.prendre(ARCHI, 1))
		local relue = dofile(ROOT .. "/ville.lua")
		local w = T.ok(relue.courante())
		T.eq(w.nom, v.nom)
		T.eq(#w.parcelles, #v.parcelles)
		T.eq(w.parcelles[1].bot, ARCHI)
		T.eq(relue.etat(ARCHI), amebots.ville.etat(ARCHI))
	end)
end)

T.describe("ville : garde-fous", function()
	T.it("aucune zone ordinaire ne s'ouvre en ville, sauf par la Reine ; une ligne passe où il n'y a rien", function()
		local v = banc()
		local a, b = { x = -8, y = 6, z = -8 }, { x = 4, y = 20, z = 4 }
		for _, x in ipairs({ { ARCHI, "chantier" }, { INGE, "atelier" }, { SILLON, "ferme" }, { PIOCHE, "bois" } }) do
			local non = amebots.zones.refus_ouverture(fiche(x[1]), x[2], a, b)
			T.contains(core.get_translated_string("fr", non or ""), "c'est la ville", x[2])
		end
		T.eq(amebots.zones.refus_ouverture(fiche(ARCHI), "chantier", a, b, true), nil, "l'administratrice décide")
		local g = trouver(v, "gare")
		local q1, q2 = { x = g.x0 + 2, y = 8, z = g.z0 + 2 }, { x = g.x0 + 8, y = 18, z = g.z1 - 2 }
		T.contains(core.get_translated_string("fr", amebots.zones.refus_ouverture(fiche(CHEF), "couloir", q1, q2) or ""),
			"ça passerait dans la ville")
		T.ok(amebots.ville.prendre(CHEF, g.id))
		T.eq(amebots.zones.refus_ouverture(fiche(CHEF), "couloir", q1, q2), nil, "sa gare est à lui")
	end)

	T.it("une mine passe sous la ville, à 8 blocs au moins ; à son entrée, elle descend librement", function()
		local v = banc()
		local e = trouver(v, "entree_mine")
		T.ok(amebots.ville.prendre(PIOCHE, e.id))
		local z = amebots.zones.zones()[tostring(e.zone)]
		T.ok(z.type == "mine" and z.p1.y < -30000 and z.p2.x - z.p1.x > e.x1 - e.x0, "plus large que l'entrée")
		local milieu = { x = e.x0 + 5, y = 9, z = e.z0 + 5 }
		T.eq(amebots.ville.refus_mine(milieu, z), nil, "sur sa parcelle")
		local dehors = { x = z.p1.x < e.x0 and z.p1.x + 1 or z.p2.x - 1, y = 9, z = e.z0 + 5 }
		if dehors.x < v.x0 or dehors.x > v.x0 + 127 then dehors = { x = e.x0 + 5, y = 9, z = z.p1.z < e.z0 and z.p1.z + 1
			or z.p2.z - 1 } end
		T.contains(core.get_translated_string("fr", amebots.ville.refus_mine(dehors, z) or ""), "sous la ville")
		dehors.y = 2
		T.eq(amebots.ville.refus_mine(dehors, z), nil, "assez profond")
		dehors.y = 9
		local ok, raison, gravite = amebots.garde.verifier(PIOCHE, "creuser", dehors)
		T.eq(ok, false)
		T.contains(core.get_translated_string("fr", raison), "sous la ville")
		T.eq(gravite, "leger")
	end)

	T.it("la zone de la mine s'arrête là où commence la marge d'un humain, au lieu de tout refuser", function()
		local v = banc()
		local e = trouver(v, "entree_mine")
		local refus = amebots.zones.refus_ouverture
		amebots.zones.refus_ouverture = function(f, type, p1, p2, ...) -- alice habite à dix blocs de la parcelle
			if type == "mine" and (p1.x < e.x0 - 10 or p2.x > e.x1 + 10) then return "trop près de la zone de alice" end
			return refus(f, type, p1, p2, ...)
		end
		T.ok(amebots.ville.prendre(PIOCHE, e.id))
		local z = amebots.zones.zones()[tostring(e.zone)]
		T.eq((e.x0 - z.p1.x) .. "," .. (z.p2.x - e.x1), "8,8", "aussi large que permis")
	end)

	T.it("une mine ouverte à côté peut passer dessous ; son entrée n'est jamais en ville", function()
		banc()
		local f = fiche(PIOCHE)
		T.eq(amebots.zones.refus_ouverture(f, "mine", { x = -90, y = -31000, z = 0 }, { x = -50, y = 18, z = 30 }), nil)
		T.contains(core.get_translated_string("fr", amebots.zones.refus_ouverture(f, "mine", { x = -40, y = -31000, z = 0 },
			{ x = -10, y = 18, z = 30 }) or ""), "c'est la ville")
	end)

	T.it("suspendre, reprendre, abandonner : la Reine seule ; un joueur de confiance regarde", function()
		local v, _, env = banc()
		T.ok(amebots.ville.prendre(ARCHI, 1))
		local function dire(qui, quoi)
			local n = #env.chat
			local _, rep = core.registered_chatcommands.amebots.func(qui, quoi)
			return core.get_translated_string("fr", rep or (env.chat[n + 1] or {}).plain or "")
		end
		T.contains(dire("Eolink", "ville"), "Bourg-Essai, en cours : 0/")
		T.contains(dire("Eolink", "ville abandonner"), "Seule l'administratrice")
		T.contains(dire("amelaye", "ville suspendre"), "suspendue")
		T.contains(core.get_translated_string("fr", select(2, amebots.ville.prendre(ARCHI, 2))), "suspendu la ville")
		T.ok(v.parcelles[1].etat == "prise", "ce qui est commencé continue")
		dire("amelaye", "ville reprendre")
		T.ok(amebots.ville.prendre(ARCHI, 2))
		local zone = v.parcelles[1].zone
		T.contains(dire("amelaye", "ville abandonner"), "rien n'est démoli")
		T.eq(amebots.zones.zones()[tostring(zone)], nil, "le chantier s'arrête")
		T.ok(amebots.zones.zones()[tostring(v.zone)], "la zone de la ville reste : personne ne bâtit dessus")
		T.eq(amebots.ville.courante(), nil)
	end)
end)

T.describe("carte chargée", function()
	T.it("au bord d'un bloc de carte, c'est celui du nœud qui est gardé, comme pour le moteur", function()
		T.env({})
		local tenus = {}
		core.forceload_block = function(b) tenus[#tenus + 1] = b.x .. "," .. b.y .. "," .. b.z return true end
		core.forceload_free_block = function() end
		amebots.presence.carte.tenir(PIOCHE, { { x = -13, y = -0.49, z = 34 } }, 24)
		T.eq(table.concat(tenus, " "), "-16,0,32")
		amebots.presence.carte.tenir(PIOCHE, { { x = -0.3, y = -0.6, z = 15.6 } }, 24)
		T.eq(tenus[2], "0,-16,16")
	end)
end)

T.describe("ville : dans l'esprit des bots", function()
	T.it("sans ville, Archi peut en fonder une ; avec, ville et paver ; chacun a sa ligne d'état", function()
		banc()
		local function outils(bot)
			local t = {}
			for _, o in ipairs(amebots.esprit.outils(fiche(bot)).liste) do t[o] = true end
			return t
		end
		local a, s = outils(ARCHI), outils(SILLON)
		T.ok(a.ville and a.paver and not a.concevoir_ville)
		T.ok(s.ville and not s.paver)
		T.contains(amebots.ville.etat(SILLON), "pour toi : parcelle")
		T.contains(amebots.esprit.inactif(SILLON), "ville(prendre, ")
		T.contains(table.concat(amebots.ville.lieux(SILLON), ","), "ville,parcelle:")
	end)

	T.it("sans advtrains ni chair_lift : ni gare ni station au programme, une parcelle doit pouvoir se finir", function()
		T.env({ settings = { amebots_territoire = "-300,-300,300,300" } })
		local vrais, sans = amebots.esprit.outils, {}
		amebots.esprit.outils = function(f)
			local o = vrais(f)
			for nom in pairs(sans) do o.defs[nom] = nil end
			for _, n in ipairs({ "tracer_ligne", "tracer_telesiege", "poser_machine", "amenager_champ" }) do
				for _, x in ipairs(f.outils) do if x == n and not sans[n] then o.defs[n] = {} end end
			end
			return o
		end
		amebots.presence.entite.objet = function(nom) return nom ~= INGE or nil end -- Inge est absent
		T.eq(table.concat(amebots.ville.choix(), ","), table.concat(plans.CHOIX, ","), "tous les mods : tout se peut")
		T.eq(table.concat(amebots.ville.dues(), ","), "gare,entree_mine,ferme,station_telesiege", "l'atelier attendra Inge")
		sans = { tracer_ligne = true, tracer_telesiege = true }
		T.not_contains(table.concat(amebots.ville.choix(), ","), "gare")
		T.eq(table.concat(amebots.ville.dues(), ","), "entree_mine,ferme")
		local defs = plans.defs({ toits = {} }, { "medieval" }, amebots.ville.choix())
		T.eq(defs.gare, nil)
		T.ok(defs.entree_mine)
		local decision = dofile(ROOT .. "/esprit/decision.lua")
		T.eq(decision.valider_args(defs, programme(nil, { gare = true })).gare, nil, "demandée quand même : ignorée")
		-- un atelier demandé sans technic : cette parcelle s'en va, la ville reste
		sans = { poser_machine = true, tracer_ligne = true }
		local prog = plans.possible(programme(), amebots.ville.choix())
		T.eq(#prog.quartiers[2].parcelles, 2, "les ateliers sont partis")
		T.ok(not prog.gare and prog.entree_mine)
		T.eq(compter(T.ok(plans.compiler(prog, terrain())), "atelier"), 0)
	end)

	T.it("amebots_ville = false : pas d'elle-même ; seulement si la Reine le demande", function()
		T.env({ settings = { amebots_territoire = "-300,-300,300,300", amebots_ville = "false" } })
		local def = amebots.esprit.ville.fonder.defs.concevoir_ville
		local r = def.executer(ARCHI, { brief = "x", lieu = { x = 0, y = 10, z = 0 }, cote = 64 }, function() end,
			{ meta = {} })
		T.ok(not r.ok)
		T.contains(r.resume, "sans que la Reine le demande")
	end)
end)
