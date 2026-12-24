-- Lignes de train du Chef (jalon J10) : tracés, profil, ouvrages, gares, commandes ATC, modèles LuaATC, garde-fous des
-- rails et des trains. Les connexions des rails sont recalculées ici d'après les tables d'advtrains 2.5 (helpers.lua,
-- track_reg_helper.lua) ; le vrai mod, ses trains : tests/integration (partie 10).
local T = ...
local L = dofile(T.Mock.ROOT .. "/lignes.lua")

-- Un terrain : relief(x, z) -> sol, eau ; blocs ajoutés { ["x,y,z"] = nom }.
local function monde(relief, blocs)
	local m, n = {}, blocs or {}
	relief = relief or function() return 8 end
	function m.sol(x, z)
		local y, eau = relief(x, z)
		return y, eau or false, n["bati" .. x .. "," .. z] ~= nil
	end
	function m.lire(x, y, z)
		local s, eau = relief(x, z)
		return n[x .. "," .. y .. "," .. z] or (y > s and "air" or eau and y > s - 3 and "default:water_source"
			or "default:dirt")
	end
	function m.vide(nom) return nom == "air" end
	function m.naturel(nom) return nom == "default:dirt" or nom == "default:tree" end
	function m.plein(nom) return nom ~= "air" and nom ~= "default:water_source" end
	return m
end

-- Les connexions d'un rail, comme advtrains.get_track_connections : { { c, y }, { c, y } }.
local DE_BASE = { st = { 0, 8, 0, 0 }, cr = { 0, 7, 0, 0 }, vst31 = { 8, 0, 0, 0.33 }, vst32 = { 8, 0, 0.33, 0.66 },
	vst33 = { 8, 0, 0.66, 1 } }
local function connexions(nom, param2)
	local sorte, rot = nom:match("^advtrains:dtrack_(%w+)_?(%d*)$")
	local b = DE_BASE[sorte]
	local r = ({ [""] = 0, ["30"] = 1, ["45"] = 2, ["60"] = 3 })[rot] + 4 * param2
	return { { c = (b[1] + r) % 16, y = b[3] }, { c = (b[2] + r) % 16, y = b[4] } }
end

-- Un train irait-il d'un bout à l'autre ? Chaque rail donne sur le suivant, à la bonne hauteur (get_adjacent_rail).
local function roule(plan)
	local la = {}
	for _, r in ipairs(plan.rails) do
		T.ok(not la[L.cle(r)], "deux rails en " .. L.cle(r))
		la[L.cle(r)] = r
	end
	for i = 1, #plan.rails - 1 do
		local r, s = plan.rails[i], plan.rails[i + 1]
		local sortie, entree
		for _, c in ipairs(connexions(r.nom, r.param2)) do if c.c == r.b then sortie = c end end
		T.ok(sortie, "rail " .. i .. " ne sort pas dans sa direction")
		local d = L.DIRS[r.b]
		T.eq(r.x + d[1], s.x)
		T.eq(r.z + d[2], s.z)
		for _, c in ipairs(connexions(s.nom, s.param2)) do if c.c == (r.b + 8) % 16 then entree = c end end
		T.ok(entree, "rail " .. (i + 1) .. " n'est pas raccordé")
		T.ok(math.abs(r.y + sortie.y - s.y - entree.y) < 0.02, "marche entre les rails " .. i .. " et " .. (i + 1))
	end
end

local function meilleur(a, b, m, options)
	local mieux
	for _, rails in ipairs(L.candidats(a, b, 240)) do
		local prix = L.profil(rails, m)
		if prix and (not mieux or prix < mieux.prix) then mieux = { rails = rails, prix = prix } end
	end
	if not mieux then return nil end
	return L.plan(mieux.rails, m, options or { vitesse = 8, passages = 0, style = "pierre" })
end

local function dans_les_zones(plan)
	local function voir(x, y, z)
		for _, b in ipairs(plan.zones) do
			if x >= b[1].x and x <= b[2].x and y >= b[1].y and y <= b[2].y and z >= b[1].z and z <= b[2].z then return end
		end
		T.ok(false, ("hors du couloir : %d,%d,%d"):format(x, y, z))
	end
	for _, r in ipairs(plan.rails) do for dx = -3, 3 do for dz = -3, 3 do voir(r.x + dx, r.y + 5, r.z + dz) end end end
	for _, p in ipairs(plan.poser) do voir(p[2], p[3], p[4]) end
	for _, c in ipairs(plan.creuser) do voir(c[2], c[4], c[3]); voir(c[2], c[5], c[3]) end
end

T.describe("lignes de train : tracé (J10)", function()
	T.it("dans toutes les directions, droit, en S, en angle, en zigzag : un train passe partout", function()
		local vus = 0
		for _, b in ipairs({ { 80, 0 }, { -80, 0 }, { 0, 80 }, { 0, -80 }, { 90, 1 }, { 90, -5 }, { 90, 20 }, { -90, 33 },
				{ 60, 70 }, { -70, -60 }, { 20, 100 }, { 100, -60 } }) do
			local liste = L.candidats({ x = 3, z = -2 }, { x = 3 + b[1], z = -2 + b[2] }, 240)
			T.ok(#liste > 0, "aucun tracé vers " .. b[1] .. "," .. b[2])
			for _, rails in ipairs(liste) do
				local m = monde()
				T.ok(L.profil(rails, m))
				local plan = T.ok(L.plan(rails, m, { vitesse = 8, passages = 0, style = "pierre" }))
				roule(plan)
				dans_les_zones(plan)
				T.eq(plan.rails[1].x, 3)
				T.eq(plan.rails[#plan.rails].z, -2 + b[2])
				vus = vus + 1
			end
		end
		T.ok(vus > 40)
	end)

	T.it("terrain plat : le ballast remplace le sol, rien ne dépasse, un ballast par case", function()
		local plan = meilleur({ x = 0, z = 0 }, { x = 80, z = 0 }, monde())
		T.eq(#plan.rails, 81)
		T.eq(plan.rails[1].y, 9)
		T.eq(plan.besoins["default:gravel"], 81)
		T.eq(plan.besoins[L.POSEUR], 81)
		T.eq(plan.ponts + plan.tunnels + plan.rampes, 0)
	end)

	T.it("une colline se monte par des rampes de trois rails, jamais en gare ni en courbe", function()
		local m = monde(function(x) return x < 35 and 8 or x < 90 and 12 or 9 end)
		local plan = meilleur({ x = 0, z = 0 }, { x = 140, z = 0 }, m)
		roule(plan)
		dans_les_zones(plan)
		T.ok(plan.rampes >= 7, "quatre blocs à monter, trois à descendre")
		for i, r in ipairs(plan.rails) do
			if r.pente then T.ok(r.a % 4 == 0 and i > L.GARE and i <= #plan.rails - L.GARE) end
		end
	end)

	T.it("un lac : un pont à deux cases libres au-dessus de l'eau, des piles, un parapet", function()
		local m = monde(function(x) if x >= 45 and x <= 70 then return 8, true end return 8 end)
		local plan = meilleur({ x = 0, z = 0 }, { x = 120, z = 0 }, m)
		roule(plan)
		T.ok(plan.ponts >= 26)
		local pile = 0
		for _, p in ipairs(plan.poser) do
			if p[2] >= 45 and p[2] <= 70 and p[4] == 0 and p[3] < 11 then pile = pile + 1 end
			if p[2] >= 45 and p[2] <= 70 and p[4] ~= 0 then T.ok(p[3] >= 11, "l'eau reste libre pour les bateaux") end
		end
		for _, r in ipairs(plan.rails) do if r.x >= 45 and r.x <= 70 then T.ok(r.y >= 12) end end
		T.ok(pile >= 4, "des piles jusqu'à l'eau")
		T.ok(plan.besoins["stairs:slab_stonebrick"] > 40)
	end)

	T.it("une gare perchée : des marches derrière la voie, on y monte du sol, un bloc à la fois", function()
		for _, sens in ipairs({ 1, -1 }) do
			-- un étang juste après la gare : la voie est déjà haute au départ (scénario ligne_entre_bases)
			local m = monde(function(x) x = x * sens; if x >= 28 and x <= 31 then return 8, true end return 8 end)
			local plan = meilleur({ x = 0, z = 0 }, { x = 80 * sens, z = 0 }, m)
			roule(plan)
			dans_les_zones(plan)
			local r, haut = plan.rails[1], {}
			T.ok(r.y - 1 - 8 == 2, "la gare est à deux blocs du sol : " .. r.y)
			for _, p in ipairs(plan.poser) do haut[p[2] .. "," .. p[4]] = math.max(haut[p[2] .. "," .. p[4]] or 8, p[3]) end
			for cote = -1, 1 do
				local avant = r.y - 1
				for k = 1, 4 do
					local ici = haut[-k * sens .. "," .. cote] or 8
					T.ok(avant - ici <= 1, ("marche %d, côté %d : de %d à %d"):format(k, cote, avant, ici))
					avant = ici
				end
				T.eq(avant, 8, "jusqu'au sol")
			end
		end
	end)

	local function a_deux(a, b, m)
		for _, rails in ipairs(L.candidats(a, b, 240)) do
			local c = L.croisement(rails, m)
			if c and L.profil(rails, m, c) then
				return T.ok(L.plan(rails, m, { vitesse = 8, passages = 0, style = "pierre", croisement = c }))
			end
		end
	end

	T.it("voie de croisement : raccordée aux deux bouts, dans les quatre directions, sans toucher l'autre voie", function()
		local relief = function(x, z) return (x + z) % 97 == 0 and 9 or 8 end
		for _, b in ipairs({ { 120, 0 }, { -120, 0 }, { 0, 120 }, { 3, -130 } }) do
			local plan = T.ok(a_deux({ x = 0, z = 0 }, { x = b[1], z = b[2] }, monde(relief)))
			local c, voie, trois = plan.evitement, {}, { swlst = { 0, 8, 7 }, swrcr = { 0, 8, 9 } }
			roule(plan)
			roule(c)
			dans_les_zones(plan)
			dans_les_zones({ rails = c.rails, poser = c.poser, creuser = c.creuser, zones = plan.zones })
			for _, r in ipairs(plan.rails) do voie[r.x .. "," .. r.z] = true end
			for i, r in ipairs(c.rails) do
				T.eq(r.y, plan.rails[c.de].y, "même niveau")
				T.ok(not voie[r.x .. "," .. r.z], "rail " .. i .. " sur l'autre voie")
			end
			-- la branche de chaque aiguillage donne sur le bout de la voie de croisement
			for k, a in ipairs(L.aiguillages(plan)) do
				local r, x = plan.rails[a.i], c.rails[k == 1 and 1 or #c.rails]
				local la = trois[a.nom:match("sw%w+$")]
				local d = L.DIRS[(la[3] + 4 * a.param2) % 16]
				T.eq(r.x + d[1], x.x)
				T.eq(r.z + d[2], x.z)
				local face = false
				for _, q in ipairs(connexions(x.nom, x.param2)) do
					face = face or q.c == (la[3] + 4 * a.param2 + 8) % 16
				end
				T.ok(face, "aiguillage " .. k .. " raccordé")
				-- la pointe est tournée vers le bout de la ligne
				local dehors = L.DIRS[4 * a.param2 % 16]
				local bout = plan.rails[a.i + (k == 1 and -1 or 1)]
				T.eq(r.x + dehors[1], bout.x)
				T.eq(r.z + dehors[2], bout.z)
			end
		end
	end)

	T.it("voie de croisement : ni en courbe, ni sur l'eau, ni sur une ligne trop courte", function()
		T.eq(a_deux({ x = 0, z = 0 }, { x = 80, z = 0 }, monde()), nil)
		T.eq(a_deux({ x = 0, z = 0 }, { x = 120, z = 0 }, monde(function(x) return 8, x > 40 and x < 80 end)), nil)
		T.ok(a_deux({ x = 0, z = 0 }, { x = 160, z = 0 }, monde(function(x) return 8, x > 30 and x < 50 end)))
	end)

	T.it("deux trains : jamais deux sur un tronçon, et ils finissent toujours par passer", function()
		-- un petit train de papier : tronçons dans l'ordre de sa route, long de deux cases, une case par tour
		local plan = T.ok(a_deux({ x = 0, z = 0 }, { x = 120, z = 0 }, monde()))
		local ou, c = L.troncons(plan), plan.evitement
		local aller, retour = {}, {}
		for i, r in ipairs(plan.rails) do aller[i] = L.cle(r) end
		for i = #plan.rails, c.a, -1 do retour[#retour + 1] = L.cle(plan.rails[i]) end
		for i = #c.rails, 1, -1 do retour[#retour + 1] = L.cle(c.rails[i]) end
		for i = c.de, 1, -1 do retour[#retour + 1] = L.cle(plan.rails[i]) end
		for _, avance in ipairs({ 0, 7, 25, 40, 70, 100, 125, 160 }) do
			local LONGUEUR = 20
			local trains = { { route = aller, i = LONGUEUR + 1, voyages = 0 } }
			for tour = 1, 1500 do
				if tour > avance and not trains[2] then
					local libre = true
					for k = trains[1].i - LONGUEUR, trains[1].i + 6 do
						local b = ou[trains[1].route[k]]
						if b == "depart" or b == "droite" then libre = false end
					end
					if libre then trains[2] = { route = aller, i = LONGUEUR + 1, voyages = 0 } end
				end
				local vus, liste = {}, {}
				for k, t in ipairs(trains) do
					local x = { touche = {} }
					for j = t.i - LONGUEUR, t.i do x.touche[ou[t.route[j]]] = true end
					for b in pairs(x.touche) do
						T.ok(not vus[b], ("avance %d, tour %d : deux trains sur « %s »"):format(avance, tour, b))
						vus[b] = true
					end
					for j = t.i + 1, math.min(#t.route, t.i + 6) do
						if ou[t.route[j]] ~= ou[t.route[t.i]] then x.vers = ou[t.route[j]] break end
					end
					liste[k] = x
				end
				local attend = L.attentes(liste)
				for k, t in ipairs(trains) do
					if t.i == #t.route then
						t.route, t.i, t.voyages = t.route == aller and retour or aller, LONGUEUR + 1, t.voyages + 1
					elseif not attend[k] then t.i = t.i + 1 end
				end
			end
			T.ok(trains[2], "le second train est parti")
			T.ok(trains[1].voyages >= 6 and trains[2].voyages >= 6, "les deux avancent : " .. trains[1].voyages .. " et "
				.. trains[2].voyages)
		end
	end)

	T.it("une montagne : un tunnel de trois de large, le toit reste en place", function()
		local m = monde(function(x) return x >= 45 and x <= 75 and 40 or 8 end)
		local plan = meilleur({ x = 0, z = 0 }, { x = 120, z = 0 }, m)
		T.ok(plan.tunnels >= 30)
		for _, c in ipairs(plan.creuser) do
			if c[2] >= 46 and c[2] <= 74 then
				T.ok(math.abs(c[3]) <= 1, "trop large en " .. c[2])
				T.ok(c[5] <= plan.rails[c[1]].y + 3, "le toit est percé")
			end
		end
	end)

	T.it("refusé : une construction, un ravin sous une gare, trop court, trop long, mer partout", function()
		local bati = {}
		for z = -200, 200 do bati["bati60," .. z] = true end
		T.eq(meilleur({ x = 0, z = 0 }, { x = 120, z = 0 }, monde(nil, bati)), nil)
		local rails = L.candidats({ x = 0, z = 0 }, { x = 120, z = 0 }, 240)[1]
		local _, raison = L.profil(rails, monde(nil, bati))
		T.eq(raison, "bati")
		T.eq(#L.candidats({ x = 0, z = 0 }, { x = 30, z = 0 }, 240), 0)
		local rien, trop = L.candidats({ x = 0, z = 0 }, { x = 400, z = 0 }, 240)
		T.eq(#rien, 0)
		T.eq(trop, "trop long")
		T.eq(meilleur({ x = 0, z = 0 }, { x = 120, z = 0 }, monde(function() return 1, true end)), nil)
		-- une maison à deux blocs de la voie, dans le passage
		local m = monde(nil, { ["60,9,2"] = "default:wood" })
		L.profil(rails, m)
		T.eq(select(2, L.plan(rails, m, { vitesse = 8, style = "pierre" })), "bati")
	end)

	T.it("suivre la voie : dit où elle s'arrête, et voit un rail tourné de travers", function()
		local plan = meilleur({ x = 0, z = 0 }, { x = 80, z = 0 }, monde())
		local n = {}
		for i, r in ipairs(plan.rails) do n[i] = { name = r.nom, param2 = r.param2 }; n[L.cle(r)] = n[i] end
		local function lire(r) return n[L.cle(r)] end
		local function conns(nom, p) return nom:find("^advtrains") and connexions(nom, p) or nil end
		T.eq(L.suivre(plan, lire, conns), 81)
		n[40].param2 = (n[40].param2 + 1) % 4
		local fait, ou = L.suivre(plan, lire, conns)
		T.eq(fait, 39)
		T.eq(ou.x, 39)
	end)
end)

T.describe("lignes de train : gares et trains (J10)", function()
	T.it("les arrêts laissent la place de freiner et sont tournés vers le train qui arrive", function()
		for v = L.VITESSES[1], L.VITESSES[2] do
			local plan = meilleur({ x = 0, z = 0 }, { x = 180, z = 0 }, monde(), { vitesse = v, passages = 2,
				style = "bois" })
			T.eq(#plan.gares, 4, "deux gares de passage à la vitesse " .. v)
			local n = #plan.rails
			for _, g in ipairs(plan.gares) do
				for _, a in ipairs(g.arrets) do
					local sens = a.cap == plan.rails[a.i].a and 1 or -1
					local arret = a.i + sens * v * v / 6
					T.ok(arret >= 3 and arret <= n - 2, "il dépasse le bout de la ligne")
					if g.nom:find("gare") then T.ok(arret >= g.de - 3 and arret <= g.a + 4, "il s'arrête hors du quai") end
				end
			end
			T.eq(plan.gares[1].arrets[1].cap, 12) -- au départ, les trains arrivent vers l'ouest
			T.eq(plan.gares[4].arrets[1].cap, 4)
		end
	end)

	T.it("le quai longe la voie à deux blocs, la bordure vers le train", function()
		local plan = meilleur({ x = 0, z = 0 }, { x = 80, z = 0 }, monde())
		local creuser, poser = L.quai(plan.rails, plan.gares[1], monde())
		T.eq(#creuser, 0)
		T.eq(#poser, 32)
		for _, p in ipairs(poser) do
			T.ok(p.pos.z == -2 or p.pos.z == -3) -- vers l'est, la droite est au sud
			if p.pos.z == -2 then T.eq(p.param2, 2) end
		end
	end)

	T.it("commande ATC : réécrite pour la gare, jamais plus vite que la ligne", function()
		T.eq(L.commande_atc("", 8, true, "L"), "I+B0 W OL D10 OC D1 R S8;")
		T.eq(L.commande_atc("b0 w or d20 oc r sm", 6, true, "R"), "I+B0 W OR D20 OC R S6;")
		T.eq(L.commande_atc("B0 W OL D5 OC S20", 8, false, "R"), "I+B0 W OR D5 OC S8;")
		T.eq(L.commande_atc("B0W", 8, true, "R"), "I+B0 W;")
	end)

	T.it("commande ATC : tout le reste est refusé", function()
		for _, c in ipairs({ "SM", "R SM", "B0 W SM", "OL B0 W", "B0 W OL D10 SM", "B0 W D999 R SM", "B0 W Cpl R SM",
				"B0 W K R SM", "I- B0 W R;", "BB", "A0", "B0 W R SM; os.execute()", "/grant", ("B0 W "):rep(30),
				"B0 W OL D5 OC R G" }) do
			local ok, raison = L.commande_atc(c, 8, true, "L")
			T.eq(ok, nil, c)
			T.ok(raison and raison ~= "", c)
		end
		T.eq(L.commande_atc("B0 W R SM", 8, false, "L"), nil, "demi-tour dans une gare de passage")
	end)

	T.it("modèles LuaATC : du Lua valide, l'annonce n'est jamais du code", function()
		local A = dofile(T.Mock.ROOT .. "/modeles/luaatc.lua")
		for _, nom in ipairs(A.noms()) do
			for _, annonce in ipairs({ "Terminus : la Mine d'à côté", '") atlatc = nil --', "]] os.exit() [[", "é\\n\"%q" }) do
				local code = T.ok(A.programme(nom, { annonce = annonce, attente = 1e9, vitesse = 99, cote = "x" }))
				local envois, textes = {}, {}
				local f = T.ok(loadstring(code), code)
				setfenv(f, { event = { train = true }, atc_arrow = true, atc_send = function(c) envois[#envois + 1] = c end,
					atc_set_text_inside = function(s) textes[#textes + 1] = s end })
				f()
				T.eq(#envois, 1)
				T.contains(envois[1], "D120")
				T.ok(not textes[1]:find("[\"%[%]\\%%()]"), textes[1])
			end
		end
		T.eq(A.programme("os.execute", {}), nil)
		T.eq(A.annonce(("é"):rep(40)), ("é"):rep(20))
		T.eq(A.annonce(("aé"):rep(40)):sub(-1):byte() ~= 0xC3, true)
	end)
end)

T.describe("garde-fous des rails et des trains (J10)", function()
	local CHEF, INGE = "AmeBot-Cheminot1", "AmeBot-Inge1"

	local function env_rails()
		local env = T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		core.check_player_privs = function(nom, p)
			for k in pairs(p) do if not (env.privs_test[nom] or {})[k] then return false end end
			return true
		end
		env.privs_test = { [CHEF] = { train_operator = true, track_builder = true, atlatc = true } }
		core.registered_nodes["advtrains:dtrack_st"] = { groups = { advtrains_track = 1 } }
		core.registered_nodes["advtrains_luaautomation:dtrack_st"] = { groups = { advtrains_track = 1 } }
		core.registered_items["advtrains:dtrack_placer"] = { groups = {} }
		core.registered_items["advtrains_luaautomation:dtrack_placer"] = { groups = {} }
		amebots.e.bots[CHEF] = { present = true }
		amebots.e.bots[INGE] = { present = true }
		amebots.disjoncteur.refus = function() end
		return env
	end

	local function zone(bot, type)
		amebots.zones.donnees.zones = { ["1"] = { id = 1, type = type, bot = bot, invites = {}, p1 = { x = 0, y = 0, z = 0 },
			p2 = { x = 40, y = 40, z = 10 } } }
	end
	local P = { x = 5, y = 20, z = 5 }

	T.it("un rail : seulement dans un couloir, avec le privilège ; LuaATC a le sien", function()
		local env = env_rails()
		core.get_node_or_nil = function() return { name = "air", param2 = 0 } end
		core.get_node = core.get_node_or_nil
		core.registered_nodes.air = { buildable_to = true, walkable = false }
		core.is_protected = function() return false end
		core.get_meta = function() return { get_string = function() return "" end } end
		amebots.annulation.pose_par = function() return nil end
		amebots.annulation.noter = function() return {} end
		amebots.zones.humain_proche = function() return false end
		local dit
		local function poser(bot, objet, noeud)
			local ok, raison = amebots.garde.verifier(bot, "placer", P, objet, noeud)
			dit = ok or tostring(raison)
			return ok
		end
		local rail, lua = "advtrains:dtrack_st", "advtrains_luaautomation:dtrack_st"
		zone(CHEF, "couloir")
		T.eq(poser(CHEF, "advtrains:dtrack_placer", rail), true, dit)
		T.eq(poser(CHEF, "advtrains_luaautomation:dtrack_placer", lua), true)
		env.privs_test[CHEF].atlatc = nil
		T.eq(poser(CHEF, "advtrains_luaautomation:dtrack_placer", lua), false)
		env.privs_test[CHEF].track_builder = nil
		T.eq(poser(CHEF, "advtrains:dtrack_placer", rail), false)
		zone(INGE, "atelier")
		env.privs_test[INGE] = { track_builder = true }
		T.eq(poser(INGE, "advtrains:dtrack_placer", rail), false)
	end)

	T.it("où se tenir : un court chemin d'abord, le plus petit détour sinon ; un bloc facultatif n'en vaut pas la peine",
			function()
		env_rails()
		zone(CHEF, "couloir")
		local rails = {}
		for x = 1, 20 do rails[x] = { x = x, y = 9, z = 5, a = 4, b = 4 } end
		local l = amebots.voie.noter(CHEF, "Essai", { rails = rails, gares = {} }, {})
		amebots.presence.entite.objet = function() return { get_pos = function() return { x = 10, y = 9, z = 8 } end } end
		amebots.deplacement.libre = function(p) return p.y >= 9 end
		local pas
		amebots.deplacement.chemin = function(_, _, but)
			local n, t = pas(but), {}
			for i = 1, n or 0 do t[i] = but end
			return n and t or nil
		end
		local function chercher(facultatif)
			local e = amebots.voie.sur_la_voie(l, 14, { pos = { x = 14, y = 9, z = 3 }, facultatif = facultatif })
			for _ = 1, 10 do
				local p, _, encore = e.poste(CHEF, e)
				if p or not encore or e.saute then return p, e end
			end
		end
		pas = function() return 5 end
		T.ok(chercher(), "tout près")
		local n = 70
		pas = function() n = n - 1; return n end
		T.ok(chercher(), "que des détours : il en prend un")
		T.eq(n, 64, "le plus court des six essayés")
		local p, e = chercher(true)
		T.ok(not p and e.saute, "une pile de pont : il s'en passe")
		pas = function() return nil end
		T.eq(chercher(), nil, "aucun chemin : aucune place")
	end)

	T.it("un train : le sien, sur sa voie ; jamais celui d'un humain, même avec train_admin", function()
		local env = env_rails()
		env.privs_test[CHEF].train_admin = true
		local occupe
		_G.advtrains = { wagons = { w1 = { owner = CHEF }, w2 = { owner = "alice" }, w3 = { owner = CHEF,
			seatp = { "alice" } } }, get_train_at_pos = function() return occupe end }
		zone(CHEF, "couloir")
		amebots.annulation.pose_par = function() return {} end
		local plan = {}
		amebots.voie.plan = function() return plan end
		local l = { bot = CHEF, trains = {} }
		local function essai(bot, op, t) return amebots.garde.verifier_train(bot, op, t) end
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), true)
		T.eq(essai(CHEF, "retirer", { ligne = l, train = { wagons = { "w1" } } }), true)
		local ok, _, gravite = essai(CHEF, "commander", { ligne = l, train = { wagons = { "w1", "w2" } } })
		T.eq(ok, false)
		T.eq(gravite, "grave")
		T.eq(essai(CHEF, "retirer", { ligne = l, train = { wagons = { "w3" } } }), false, "quelqu'un est assis")
		advtrains.wagons.w1.train_id, advtrains.trains = "t", { t = { trainparts = { "w1", "w2" } } }
		T.eq(essai(CHEF, "retirer", { ligne = l, train = { wagons = { "w1" } } }), false, "alice s'y est attelée")
		advtrains.trains.t.trainparts = { "w1" }
		T.eq(essai(CHEF, "retirer", { ligne = l, train = { wagons = { "w1" } } }), true)
		T.eq(essai(INGE, "commander", { ligne = l, train = { wagons = { "w1" } } }), false)
		T.eq(essai(CHEF, "conduire", { ligne = l }), false)
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { { x = 45, y = 20, z = 5 } } }), false, "hors du couloir")
		occupe = "123456"
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), false, "un train est déjà là")
		occupe = nil
		l.trains = { { wagons = {} } }
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), false, "un seul train sans voie de croisement")
		plan.evitement = {}
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), true, "deux avec")
		l.trains[2] = { wagons = {} }
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), false, "jamais trois")
		l.trains = {}
		amebots.annulation.pose_par = function() return nil end
		T.eq(essai(CHEF, "creer", { ligne = l, cases = { P } }), false, "la voie d'un autre")
		env.privs_test[CHEF].train_operator = nil
		T.eq(essai(CHEF, "retirer", { ligne = l, train = { wagons = { "w1" } } }), false)
		_G.advtrains = nil
	end)

	T.it("sans advtrains : aucun outil de train, et la veille ne fait rien", function()
		env_rails()
		T.eq(amebots.voie.disponible(), false)
		amebots.voie.veiller()
		local defs = amebots.esprit.outils(amebots.fiches.par_nom[CHEF]).defs
		T.eq(defs.tracer_ligne, nil)
		T.ok(defs.commander)
	end)
end)
