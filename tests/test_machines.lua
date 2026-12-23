-- Outils d'Inge (jalon J9), hors moteur : programmes de contrôleur, modèle d'ascenseur, préparation d'une installation
-- écrite par le modèle, garde-fous. Les vrais mods : tests/integration (partie 7).
local T = ...
local INGE = "AmeBot-Inge1"
T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
local L = dofile(T.Mock.ROOT .. "/modeles/luacontroller.lua")
local A = dofile(T.Mock.ROOT .. "/modeles/ascenseur.lua")

-- Fait tourner un programme comme le contrôleur : événements dans l'ordre ; renvoie les ports, les envois, les réveils.
local function tourner(code, evenements)
	local env = { mem = {}, port = {}, type = type, math = math, string = string }
	local envois, reveils, etats = {}, {}, {}
	env.digiline_send = function(canal, msg) envois[#envois + 1] = canal .. "=" .. tostring(msg) end
	env.interrupt = function(t) reveils[#reveils + 1] = t end
	local f = assert(loadstring(code))
	setfenv(f, env)
	for i, e in ipairs(evenements) do
		env.event = e
		f()
		etats[i] = env.port.a and true or false
	end
	return etats, envois, reveils
end
local PROG = { type = "program" }
local function pin(quoi) return { type = quoi, pin = { name = "B" } } end

T.describe("programmes de contrôleur (modeles/luacontroller.lua)", function()
	T.it("éclairage de nuit : l'horloge décide", function()
		local e, envois = tourner(L.programme("eclairage_nuit"), { PROG,
			{ type = "digiline", channel = "horloge", msg = 0.9 }, { type = "digiline", channel = "horloge", msg = 0.5 },
			{ type = "digiline", channel = "autre", msg = 0.9 }, { type = "digiline", channel = "horloge", msg = "GET" } })
		T.eq(envois[1], "horloge=GET")
		T.ok(e[2] and not e[3] and not e[4] and not e[5])
	end)
	T.it("bascule, minuterie, seuil, heure", function()
		local e = tourner(L.programme("bascule"), { PROG, pin("on"), pin("off"), pin("on"), pin("off") })
		T.ok(not e[1] and e[2] and e[3] and not e[4] and not e[5])
		local m, _, r = tourner(L.programme("minuterie", { secondes = 30 }), { PROG, pin("on"), { type = "interrupt" } })
		T.ok(not m[1] and m[2] and not m[3])
		T.eq(r[1], 30)
		local s = tourner(L.programme("seuil_lumiere", { seuil = 10, canal = "cour" }), { PROG,
			{ type = "digiline", channel = "cour", msg = 4 }, { type = "digiline", channel = "cour", msg = 12 } })
		T.ok(s[2] and not s[3])
		local _, h = tourner(L.programme("heure_ecran"), { PROG, { type = "digiline", channel = "horloge", msg = 0.3125 } })
		T.eq(h[2], "ecran=Il est | 07 h 30")
	end)
	T.it("jamais de réveil plus rapide que deux secondes, quoi qu'on demande", function()
		for _, nom in ipairs(L.noms()) do
			local _, _, r = tourner(L.programme(nom, { secondes = 0, seuil = -5 }), { PROG, pin("on") })
			for _, t in ipairs(r) do T.ok(t >= 2, nom) end
		end
	end)
	T.it("un paramètre hostile n'est jamais du code", function()
		for _, x in ipairs({ '"); os.exit() --', "a\\", "]]..x", "\n\nport.a=true", ("z"):rep(500) }) do
			for _, nom in ipairs(L.noms()) do
				local code = L.programme(nom, { canal = x, canal_ecran = x, secondes = x, seuil = x })
				T.ok(loadstring(code), nom)
				T.not_contains(code, "os.exit")
				T.ok(#code < 700)
			end
		end
		T.eq(L.programme("os.exit()"), nil)
		T.eq(L.canal("  é a/b-c_1 "), "ab-c_1")
	end)
end)

T.describe("ascenseur (modeles/ascenseur.lua)", function()
	T.it("rien ne se chevauche, tout tient dans la gaine et sa machinerie, une porte et un bouton par palier", function()
		for etages = 2, 8 do
			for hauteur = 4, 6 do
				local p = A.generer(etages, hauteur, "metal", "acier")
				local pris, roles = {}, {}
				local function prendre(c, quoi)
					local k = table.concat({ c[1], c[2], c[3] }, ",")
					T.ok(not pris[k], ("%d×%d : %s sur %s en %s"):format(etages, hauteur, quoi, tostring(pris[k]), k))
					pris[k] = quoi
					T.ok(c[1] >= -2 and c[1] <= 3 and c[3] >= -2 and c[3] <= 3 and c[2] >= 0 and c[2] <= p.haut, quoi .. " " .. k)
				end
				for _, x in ipairs(p.pieces) do
					roles[x.role] = (roles[x.role] or 0) + 1
					for _, c in ipairs(x.cases) do prendre(c, x.role) end
				end
				for _, c in ipairs(p.murs) do prendre(c, "mur") end
				T.eq(roles.porte .. "/" .. roles.bouton, etages .. "/" .. etages)
				-- la cabine passe partout : rien dans sa colonne, du bas à trois blocs au-dessus du dernier palier
				for y = 3, p.dernier + 3 do
					for x = 0, 1 do for z = 0, 2 do T.eq(pris[x .. "," .. y .. "," .. z], nil) end end
				end
			end
		end
	end)
	T.it("d'où il travaille, chaque case est à portée", function()
		local p = A.generer(4, 5, "standard", "verre")
		local function voir(c, postes, quoi)
			local q = postes[1]
			local d = math.sqrt((q[1] - c[1]) ^ 2 + (q[2] + 1.5 - c[2]) ^ 2 + (q[3] - c[3]) ^ 2)
			T.ok(d <= 4, ("%s %d,%d,%d : %.1f"):format(quoi, c[1], c[2], c[3], d))
		end
		for _, x in ipairs(p.pieces) do voir({ x.x, x.y, x.z }, x.postes, x.role) end
		for _, m in ipairs(p.murs) do voir(m, m.postes, "mur") end
	end)
	-- Le contrôleur du mod en petit : trois paliers de 5 au départ, une liste du haut vers le bas.
	T.it("la saisie donne le bon nombre de paliers, à la bonne hauteur, dans l'ordre", function()
		for etages = 2, 8 do
			local noms, hauts, courant, ecran = { "1", "2", "3" }, { 5, 5, 5 }, 1, "accueil"
			for _, f in ipairs(A.saisie(etages, 4)) do
				if ecran == "accueil" and f.next then ecran = "groupe"
				elseif ecran == "groupe" and f.simplex then ecran = "paliers"
				elseif ecran == "palier" and f.save then
					hauts[courant], noms[courant], ecran = tonumber(f.height), f.name, "paliers"
				elseif ecran == "paliers" then
					if f.next then ecran = "marche"
					elseif f.floor then courant = #noms - tonumber(f.floor:match("CHG:(%d+)")) + 1
					elseif f.edit then ecran = "palier"
					elseif f.add then noms[#noms + 1], hauts[#hauts + 1] = "?", 5
					elseif f.remove and #noms > 2 then
						table.remove(noms, courant); table.remove(hauts, courant)
						courant = math.max(1, courant - 1)
					end
				end
			end
			T.eq(ecran, "marche")
			T.eq(#noms, etages)
			for i = 1, etages do T.eq(noms[i] .. ":" .. hauts[i], i .. ":4") end
		end
	end)
end)

T.describe("installation écrite par le modèle", function()
	local ateliers = amebots.esprit.ateliers
	T.it("bornes du contrôleur : celles de son programme, quoi que dise le modèle", function()
		local p = ateliers.preparer({ elements = {}, programmes = { { element = "c", modele = "bascule" } },
			liaisons = { { de = "c", a = "l", type = "fil_mesecons", borne = "d" }, { de = "i", a = "c", type = "fil_mesecons" },
				{ de = "c", a = "e", type = "fil_digiline" } }, reglages = { { element = "e", canal = "x" } } })
		T.eq(p.liaisons[1].borne .. p.liaisons[2].borne_a, "ab")
		T.eq(p.liaisons[3].borne, nil)
		T.eq(p.reglages[1].champ .. "=" .. p.reglages[1].valeur, "canal=x")
	end)
	T.it("sans technic ni mesecons, Inge n'a aucun de ces outils", function()
		T.ok(not ateliers.disponible())
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[INGE]).defs.poser_machine, nil)
	end)
end)

T.describe("machines : registre et garde-fous", function()
	local function banc(nom)
		T.env({ settings = { amebots_territoire = "-48,-48,48,48", amebots_max_machines_zone = "1" } })
		local monde = {}
		core.registered_nodes[nom or "technic:lv_generator"] = { groups = {} }
		core.registered_items["technic:lv_generator"] = { groups = {} }
		core.registered_items["mesecons_pistons:piston_normal_off"] = { groups = {} }
		core.registered_nodes.air = { buildable_to = true }
		core.get_node = function(p) return { name = monde[core.pos_to_string(p)] or "air" } end
		core.get_node_or_nil = core.get_node
		core.is_protected = function() return false end
		core.get_meta = function() return { get_string = function() return "" end, to_table = function() return {} end } end
		amebots.zones.humain_proche = function() return false end
		amebots.etat.bot(amebots.e, INGE).present = true
		amebots.zones.ouvrir(amebots.fiches.par_nom[INGE], "atelier", { x = 0, y = 5, z = 0 },
			{ x = 20, y = 20, z = 20 }, {}, "t")
		return monde
	end
	T.it("plafond par zone : la deuxième est refusée par garde.lua ; une machine disparue ne compte plus", function()
		local monde = banc()
		local a, b = { x = 5, y = 9, z = 5 }, { x = 8, y = 9, z = 5 }
		T.ok(amebots.garde.verifier(INGE, "placer", a, "technic:lv_generator"))
		monde[core.pos_to_string(a)] = "technic:lv_generator_active"
		amebots.machines.noter(INGE, a, "technic:lv_generator")
		local ok, raison = amebots.garde.verifier(INGE, "placer", b, "technic:lv_generator")
		T.ok(not ok)
		T.contains(core.get_translated_string("fr", raison), "trop de machines")
		monde[core.pos_to_string(a)] = nil
		T.ok(amebots.garde.verifier(INGE, "placer", b, "technic:lv_generator"))
	end)
	T.it("la machine d'un autre bot, ou d'un humain : refus grave ; un piston : jamais posé", function()
		local monde = banc()
		local a = { x = 5, y = 9, z = 5 }
		monde[core.pos_to_string(a)] = "technic:lv_generator"
		for _, op in ipairs({ "inventaire", "regler" }) do
			local ok, _, gravite = amebots.garde.verifier(INGE, op, a)
			T.ok(not ok and gravite == "grave", op)
			amebots.disjoncteur.refus_recents[INGE] = nil
		end
		amebots.machines.noter("AmeBot-Inge2", a, "technic:lv_generator")
		T.ok(not amebots.machines.a_lui(INGE, a))
		T.ok(not amebots.garde.verifier(INGE, "placer", { x = 9, y = 9, z = 9 }, "mesecons_pistons:piston_normal_off"))
		T.ok(amebots.garde.en_liste_noire("technic:hv_nuclear_reactor_core"))
		T.ok(not amebots.garde.en_liste_noire("mesecons_pistons:piston_normal_off"), "il reste un ingrédient")
	end)
end)
