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
		local p, remplaces = palettes.resoudre("colombages", function(n) return n ~= "stairs:stair_brick" and existe(n) end)
		T.eq(p.toit_escalier, "stairs:stair_straw")
		T.eq(remplaces[1].role, "toit_escalier")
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
		T.eq(est[3].param2, 20, "dalle haute : reste une dalle haute")
		T.eq(orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "nord")[2].param2, 2)
		T.eq(orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "ouest")[2].param2, 1)
	end)

	T.it("orientation inconnue ou rôle absent de la palette : refus", function()
		T.eq(select(2, orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, "haut")), "orientation inconnue : haut")
		T.ok(select(2, orienter.compiler(plan, { mur = "x" }, { x = 0, y = 0, z = 0 }, "sud")):find("rôle", 1, true))
	end)
end)
