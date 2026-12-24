-- Plans et palettes (jalon J6, skill build-design) : logique pure, sans moteur ni mock.
-- Palettes résolues contre un registre fictif ; maison : bornes, déterminisme, symétrie de la façade, porte dans l'axe,
-- débord du toit, rôles fournis par chaque style ; orientation des positions et des escaliers.
local T = ...
local ROOT = T.ROOT or "."
local palettes = dofile(ROOT .. "/palettes.lua")
local maison = dofile(ROOT .. "/plans/maison.lua")
local orienter = dofile(ROOT .. "/plans/orienter.lua")

-- Registre fictif : tous les nœuds cités par les styles (comme le serveur de dev, vérifié à la main au J6).
local tout = {}
for _, style in pairs(palettes.STYLES) do
	for _, liste in pairs(style) do
		for _, n in ipairs(liste) do tout[n] = true end
	end
end
for _, liste in pairs(palettes.COMMUNS) do for _, n in ipairs(liste) do tout[n] = true end end
local function existe(n) return tout[n] == true end

local function cles(plan)
	local t = {}
	for _, n in ipairs(plan.noeuds) do t[n[1] .. "," .. n[2] .. "," .. n[3]] = n end
	return t
end

T.describe("palettes", function()
	T.it("chaque style fournit tous les rôles, sans repli quand le registre a tout", function()
		for _, style in ipairs(palettes.noms()) do
			local p, remplaces = palettes.resoudre(style, existe)
			T.ok(p ~= nil, style)
			for _, role in ipairs(palettes.ROLES) do T.ok(p[role] ~= nil, style .. " : " .. role) end
			T.eq(#remplaces, 0, style .. " : aucun repli")
		end
	end)

	T.it("nœud absent : repli du style rustique, signalé ; style inconnu refusé", function()
		local sans_brique = function(n) return n ~= "moreblocks:slope_brick" and n ~= "stairs:stair_brick" and existe(n) end
		local p, remplaces = palettes.resoudre("colombages", sans_brique)
		T.eq(p.toit_escalier, "moreblocks:slope_straw")
		T.eq(remplaces[1].role, "toit_escalier")
		-- sans moreblocks : l'escalier ; un alias donne le nom réel (moreblocks renomme les escaliers de minetest_game)
		local sans_moreblocks = function(n) return not n:find("^moreblocks:") and existe(n) end
		T.eq(palettes.resoudre("rustique", sans_moreblocks).toit_escalier, "stairs:stair_straw")
		local alias = function(n)
			if n:find("^stairs:") then return (n:gsub("^stairs:(%a+)_(.+)$", "moreblocks:%1_%2")) end
			return existe(n)
		end
		T.eq(palettes.resoudre("medieval", alias).toit_dalle, "moreblocks:slab_junglewood")
		T.eq(select(2, palettes.resoudre("baroque", existe)), "style inconnu : baroque")
		T.ok(select(2, palettes.resoudre("rustique", function() return false end)):find("sans nœud", 1, true) ~= nil)
	end)
end)

T.describe("plan maison", function()
	T.it("bornes : côtés impairs ramenés dans les bornes, étages 1 à 3", function()
		local p = maison.generer({ largeur = 40, profondeur = 2, etages = 9 }, "medieval")
		T.eq(p.largeur, 17)
		T.eq(p.profondeur, 5)
		T.eq(p.etages, 3)
		T.eq(maison.generer({ largeur = 10, profondeur = 8 }, "medieval").largeur, 9, "un côté pair devient impair")
	end)

	T.it("déterministe : même entrée, même liste de nœuds", function()
		local a = maison.generer({ largeur = 11, profondeur = 7, etages = 2 }, "colombages")
		local b = maison.generer({ largeur = 11, profondeur = 7, etages = 2 }, "colombages")
		T.eq(#a.noeuds, #b.noeuds)
		for i = 1, #a.noeuds do
			T.eq(table.concat(a.noeuds[i], " "), table.concat(b.noeuds[i], " "))
		end
	end)

	T.it("tous les rôles employés sont des rôles de palette ; rien hors de l'emprise", function()
		local roles = {}
		for _, r in ipairs(palettes.ROLES) do roles[r] = true end
		for _, style in ipairs(palettes.noms()) do
			local p = maison.generer({ largeur = 13, profondeur = 9, etages = 3 }, style)
			for _, n in ipairs(p.noeuds) do
				T.ok(roles[n[4]], "rôle connu : " .. tostring(n[4]))
				T.ok(n[1] >= p.emprise.x0 and n[1] <= p.emprise.x1 and n[3] >= p.emprise.z0 and n[3] <= p.emprise.z1,
					("dans l'emprise : %d,%d,%d"):format(n[1], n[2], n[3]))
			end
		end
	end)

	T.it("façade avant symétrique, porte dans l'axe, marche et lumières devant", function()
		for _, style in ipairs(palettes.noms()) do
			local p = maison.generer({ largeur = 11, profondeur = 7, etages = 2 }, style)
			local c = cles(p)
			for y = 0, 8 do
				for x = 0, 10 do
					local a, b = c[x .. "," .. y .. ",0"], c[(10 - x) .. "," .. y .. ",0"]
					T.eq(a and a[4], b and b[4], ("%s : symétrie en x = %d, y = %d"):format(style, x, y))
				end
			end
			T.eq(c["5,1,0"][4], "porte")
			T.eq(c["5,0,-1"][4], "marche")
			T.eq(c["3,0,-2"][4], "lumiere_ext")
			T.eq(p.meta.fenetres > 0, true)
		end
	end)

	T.it("jamais plus de 7 blocs de mur plat entre deux poteaux", function()
		for _, l in ipairs({ 5, 7, 9, 11, 13, 15, 17 }) do
			local t = maison.travees(l - 2, 5)
			T.ok(t ~= nil, "découpe trouvée pour " .. l)
			for _, w in ipairs(t) do T.ok(w <= 7, ("travée de %d en façade de %d"):format(w, l)) end
		end
	end)

	T.it("toit à deux pans : débord d'un bloc, faîtage au milieu, escaliers qui montent vers lui", function()
		local p = maison.generer({ largeur = 11, profondeur = 7, etages = 1, cheminee = false }, "rustique")
		local c = cles(p)
		T.eq(c["-1,5,-1"][4], "toit_escalier", "débord à l'angle")
		T.eq(c["5,5,-1"][5], 0, "pan sud : monte vers +Z")
		T.eq(c["5,5,7"][5], 2, "pan nord : monte vers −Z")
		T.eq(c["5,9,3"][4], "toit_dalle", "faîtage")
		T.eq(c["0,6,3"][4], "mur2", "pignon")
	end)
end)

T.describe("orientation", function()
	local plan = { noeuds = { { 1, 0, 0, "mur", 0 }, { 0, 1, 2, "toit_escalier", 0 }, { 0, 2, 0, "toit_dalle", 20 } } }
	local palette = { mur = "default:wood", toit_escalier = "stairs:stair_wood", toit_dalle = "stairs:slab_wood" }

	T.it("façade au sud : rien ne tourne ; à l'est : (x, z) -> (−z, x), escaliers tournés d'un quart", function()
		local sud = orienter.compiler(plan, palette, { x = 10, y = 5, z = 20 }, "sud")
		T.eq(sud[1].pos.x .. "," .. sud[1].pos.z, "11,20")
		T.eq(sud[2].param2, 0)
		local est = orienter.compiler(plan, palette, { x = 10, y = 5, z = 20 }, "est")
		T.eq(est[2].pos.x .. "," .. est[2].pos.y .. "," .. est[2].pos.z, "8,6,20")
		T.eq(est[2].param2, 3, "monte vers +Z devient : monte vers −X")
		T.ok(est[3].param2 >= 20, "dalle haute : reste une dalle haute")
		T.eq(orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "nord")[2].param2, 2)
		T.eq(orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "ouest")[2].param2, 1)
	end)

	T.it("orientation inconnue ou rôle absent de la palette : refus", function()
		T.eq(select(2, orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "haut")), "orientation inconnue : haut")
		T.ok(select(2, orienter.compiler(plan, { mur = "x" }, { x = 0, y = 0, z = 0 }, "sud")):find("rôle", 1, true))
	end)
end)

-- Les plans du J6 au-delà de la maison : tour, kiosque, fontaine, jardin.
local PLANS = {}
for _, nom in ipairs({ "maison", "tour", "kiosque", "fontaine", "jardin" }) do
	PLANS[nom] = dofile(ROOT .. "/plans/" .. nom .. ".lua")
end

T.describe("plans : tous", function()
	local roles = {}
	for _, r in ipairs(palettes.ROLES) do roles[r] = true end

	T.it("chaque plan × style : déterministe, rôles de palette, rien hors de l'emprise, compilable", function()
		for nom, gen in pairs(PLANS) do
			for _, style in ipairs(palettes.noms()) do
				local a = gen.generer({ largeur = 9, profondeur = 9, etages = 2 }, style)
				local b = gen.generer({ largeur = 9, profondeur = 9, etages = 2 }, style)
				T.eq(#a.noeuds, #b.noeuds, nom)
				for i, n in ipairs(a.noeuds) do
					T.eq(table.concat(n, " "), table.concat(b.noeuds[i], " "), nom .. " déterministe")
					T.ok(roles[n[4]], nom .. " : rôle connu : " .. tostring(n[4]))
					T.ok(n[1] >= a.emprise.x0 and n[1] <= a.emprise.x1 and n[3] >= a.emprise.z0 and n[3] <= a.emprise.z1
						and n[2] < a.hauteur, ("%s %s : dans l'emprise : %d,%d,%d"):format(nom, style, n[1], n[2], n[3]))
				end
				local p = palettes.resoudre(style, existe)
				T.ok(orienter.compiler(a, p, { x = 0, y = 0, z = 0 }, "est") ~= nil, nom .. " " .. style .. " compilé")
				T.ok(a.meta and a.meta.fenetres and a.meta.lumieres, nom .. " : meta")
			end
		end
	end)

	T.it("bornes : côtés impairs ramenés dans les bornes de chaque plan", function()
		for nom, gen in pairs(PLANS) do
			local grand, petit = gen.generer({ largeur = 99, profondeur = 99, etages = 9 }, "rustique"),
				gen.generer({ largeur = 1, profondeur = 1, etages = 0 }, "rustique")
			T.eq(grand.largeur % 2, 1, nom)
			T.eq(petit.largeur % 2, 1, nom)
			T.ok(grand.largeur <= 17 and petit.largeur >= 5, nom .. " : " .. petit.largeur .. "–" .. grand.largeur)
		end
	end)
end)

T.describe("plans : tour, kiosque, fontaine, jardin", function()
	T.it("tour : porte et marche dans l'axe, une fenêtre par façade et par étage, façade avant symétrique", function()
		for _, style in ipairs(palettes.noms()) do
			local p = PLANS.tour.generer({ largeur = 7, etages = 3 }, style)
			local c = cles(p)
			T.eq(c["3,1,0"][4], "porte")
			T.eq(c["3,0,-1"][4], "marche")
			T.eq(p.meta.fenetres, 4 * 3 - 1)
			for y = 0, 14 do
				for x = -1, 7 do
					local a, b = c[x .. "," .. y .. ",0"], c[(6 - x) .. "," .. y .. ",0"]
					T.eq(a and a[4], b and b[4], ("%s : symétrie en x = %d, y = %d"):format(style, x, y))
				end
			end
		end
	end)

	T.it("tour : une échelle d'étage en étage jusqu'aux créneaux, tournée avec la tour", function()
		local p = PLANS.tour.generer({ largeur = 7, etages = 2 }, "medieval")
		local c = cles(p)
		for y = 1, 8 do T.eq(c["1," .. y .. ",5"][4], "echelle", "y = " .. y) end
		T.eq(c["1,8,5"][5], 4, "portée par le mur nord")
		local pal = palettes.resoudre("medieval", existe)
		for _, k in ipairs({ { "sud", 4 }, { "nord", 5 }, { "est", 3 }, { "ouest", 2 } }) do
			for _, n in ipairs(orienter.compiler(p, pal, { x = 0, y = 0, z = 0 }, k[1])) do
				if n.role == "echelle" then T.eq(n.param2, k[2], k[1]) end
			end
		end
	end)

	T.it("tour : créneaux symétriques sur un encorbellement (médiéval), pyramide à sommet unique sinon", function()
		local p = PLANS.tour.generer({ largeur = 7, etages = 2 }, "medieval")
		local c = cles(p)
		T.eq(c["-1,8,3"][4], "accent", "encorbellement")
		for i = -1, 7 do
			T.eq(c[i .. ",9,-1"] ~= nil, true, "parapet")
			T.eq(c[i .. ",10,-1"] ~= nil, c[(6 - i) .. ",10,-1"] ~= nil, "merlons symétriques")
		end
		T.ok(c["-1,10,-1"] and c["7,10,-1"], "merlon à chaque coin")
		local r = cles(PLANS.tour.generer({ largeur = 7, etages = 2 }, "rustique"))
		T.eq(r["3,13,3"][4], "toit_dalle", "sommet de la pyramide")
		T.eq(r["3,9,-1"][5], 0, "pan sud : monte vers +Z")
		T.eq(r["-1,9,3"][5], 1, "pan ouest : monte vers +X")
		-- coins : pièce d'angle, pointe vers le centre
		for _, k in ipairs({ { "-1,9,-1", 1 }, { "7,9,-1", 0 }, { "7,9,7", 3 }, { "-1,9,7", 2 } }) do
			T.eq(r[k[1]][4], "toit_angle", k[1])
			T.eq(r[k[1]][5], k[2], "facedir de l'angle " .. k[1])
		end
	end)

	T.it("kiosque : entrée ouverte dans l'axe, poteaux aux angles, garde-corps, lanterne accrochée au sommet", function()
		local p = PLANS.kiosque.generer({ largeur = 7 })
		local c = cles(p)
		T.eq(c["3,1,0"], nil, "entrée ouverte")
		for y = 1, 3 do T.eq(c["0," .. y .. ",0"][4], "poutre") end
		T.eq(c["2,1,0"][4], "poutre", "poteau à gauche de l'entrée")
		T.eq(c["1,1,0"][4], "cloture")
		T.eq(c["0,1,3"][4], "poutre", "poteau au milieu du côté")
		local lanterne
		for _, n in ipairs(p.noeuds) do if n[4] == "lumiere" then lanterne = n end end
		T.eq(c[lanterne[1] .. "," .. (lanterne[2] + 1) .. "," .. lanterne[3]][4], "toit_dalle", "sous le sommet")
	end)

	T.it("fontaine : toute l'eau dans la margelle, la chute retombe dans le bassin, fond sous chaque source", function()
		for _, l in ipairs({ 5, 7, 9 }) do
			local p = PLANS.fontaine.generer({ largeur = l })
			local c, m = cles(p), l - 1
			for x = 0, m do
				for z = 0, m do
					if x == 0 or z == 0 or x == m or z == m then T.eq(c[x .. ",0," .. z][4], "base", "margelle") end
				end
			end
			local haut
			for _, n in ipairs(p.noeuds) do
				if n[4] == "eau" then
					local x, y, z = n[1], n[2], n[3]
					T.ok(x >= 1 and x <= m - 1 and z >= 1 and z <= m - 1, ("eau dans la margelle : %d,%d,%d"):format(x, y, z))
					if y == 0 then
						T.eq(c[x .. ",-1," .. z][4], "base", "fond du bassin")
					else
						haut = n
					end
				end
			end
			-- la source du haut : sur la colonne, et ses voisines (où l'eau tombe) au-dessus du bassin
			local dessous = c[haut[1] .. "," .. (haut[2] - 1) .. "," .. haut[3]]
			T.ok(dessous and dessous[4] ~= "eau", "la source du haut repose sur la colonne")
			for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
				local x, z = haut[1] + d[1], haut[3] + d[2]
				T.ok(x >= 1 and x <= m - 1 and z >= 1 and z <= m - 1 and c[x .. ",0," .. z][4] == "eau",
					"la chute retombe dans le bassin")
			end
		end
	end)

	T.it("jardin : entrée entre deux lumières, allée continue jusqu'aux bancs, symétrique de part et d'autre", function()
		local p = PLANS.jardin.generer({ largeur = 11, profondeur = 9 })
		local c = cles(p)
		T.eq(c["5,0,0"][4], "marche", "seuil de l'entrée")
		T.eq(c["4,0,0"][4], "lumiere_ext")
		T.eq(c["6,0,0"][4], "lumiere_ext")
		for z = -2, 7 do T.eq(c["5,-1," .. z][4], "chemin", "allée en z = " .. z) end
		T.eq(c["4,0,7"][4], "marche", "banc")
		T.eq(c["4,0,7"][5], 0, "banc tourné vers l'entrée")
		for _, n in ipairs(p.noeuds) do
			local s = c[(10 - n[1]) .. "," .. n[2] .. "," .. n[3]]
			T.eq(s and s[4], n[4], ("symétrie : %d,%d,%d"):format(n[1], n[2], n[3]))
		end
		local fleurs = 0
		for _, n in ipairs(p.noeuds) do if n[4] == "plante" then fleurs = fleurs + 1 end end
		T.ok(fleurs > 0, "des fleurs dans les parterres")
	end)
end)

T.describe("plans : abords ramenés à la place qu'il y a", function()
	local commun = dofile((T.ROOT or ".") .. "/plans/commun.lua")
	local function plan() -- des murs de 5 × 5, une allée de six blocs devant, une lanterne de chaque côté
		local c = commun.cases()
		for x = 0, 4 do for z = 0, 4 do c.poser(x, 0, z, "mur") end end
		for d = 1, 6 do c.poser(2, -1, -d, "chemin") end
		c.poser(-2, 0, -4, "lumiere_ext")
		c.poser(6, 0, -4, "lumiere_ext")
		local p = commun.plan(c, 1000)
		p.murs = { x0 = p.ancre.x, z0 = p.ancre.z, x1 = p.ancre.x + 4, z1 = p.ancre.z + 4 }
		return p
	end
	T.it("tailler : l'allée raccourcit, les murs non ; l'ancre et les murs suivent", function()
		local p = plan()
		T.eq(p.largeur .. "x" .. p.profondeur, "9x11")
		T.ok(commun.tailler(p, 7, 8))
		T.eq(p.largeur .. "x" .. p.profondeur, "5x8", "les lanternes ne tiennent plus")
		T.eq(p.ancre.x .. "," .. p.ancre.z, "0,3")
		T.eq(p.murs.x0 .. "," .. p.murs.z0 .. "," .. p.murs.x1 .. "," .. p.murs.z1, "0,3,4,7")
		local murs, allee = 0, 0
		for _, n in ipairs(p.noeuds) do
			if n[4] == "mur" then murs = murs + 1 elseif n[4] == "chemin" then allee = allee + 1 end
			T.ok(n[1] >= 0 and n[1] < p.largeur and n[3] >= 0 and n[3] < p.profondeur, "dans l'emprise")
		end
		T.eq(murs .. "," .. allee, "25,3")
		-- le même plan se refait d'après ce qu'il a retenu (inspecter_chantier)
		local q = T.ok(commun.rogner(plan(), unpack(p.rogne)))
		T.eq(#q.noeuds, #p.noeuds)
	end)
	T.it("ce qui tient déjà ne change pas ; des murs trop grands : non", function()
		T.eq(#commun.tailler(plan(), 9, 11).noeuds, 33)
		T.eq(commun.tailler(plan(), 4, 11), nil)
	end)
end)
