-- Génère un bâtiment hors du moteur, avec les vrais modules du mod (palettes.lua, plans/<plan>.lua,
-- plans/orienter.lua), pour le rendre en PNG (tools/render_build.py) : juger la beauté d'un plan × style sans
-- construire en jeu.
-- Usage : luajit tools/plan.lua <registered_items.txt> <plan> <style> <sortie.json>
--         [largeur profondeur etages orientation]
--         <plan> peut être un fichier de formes (liste JSON, comme l'argument « formes » de construire_formes), ou
--         un programme de conception (objet JSON, comme la sortie de concevoir_batiment) : validé contre le catalogue
--         du registre exporté (registered_nodes.json), compilé, avec la palette de ses matériaux.
-- Le registre (registered_items.txt, écrit par le mod de dev) décide des nœuds disponibles, comme en jeu.
package.path = "./?.lua;" .. package.path
local json = dofile("tests/json.lua")
local registre_txt, nom_plan, style, sortie = arg[1], arg[2], arg[3], arg[4]
if not sortie then
	io.stderr:write("usage : luajit tools/plan.lua <registered_items.txt> <plan> <style> <sortie.json> "
		.. "[l p etages orient]\n")
	os.exit(2)
end
local objets, alias = {}, {}
for ligne in io.lines(registre_txt) do objets[ligne:match("^([^\t]+)")] = true end
local f_alias = io.open((registre_txt:gsub("registered_items%.txt$", "registered_aliases.txt")))
if f_alias then
	for ligne in f_alias:lines() do
		local a, cible = ligne:match("^([^\t]+)\t(.+)$")
		if a then alias[a] = cible end
	end
	f_alias:close()
end
-- nom réel d'un objet (en suivant un alias), comme le mod en jeu
local function existe(n)
	if objets[n] then return n end
	return alias[n] and objets[alias[n]] and alias[n] or nil
end

local palettes = dofile("palettes.lua")
local plans = {}
for _, nom in ipairs({ "maison", "tour", "kiosque", "fontaine", "jardin" }) do
	plans[nom] = dofile("plans/" .. nom .. ".lua")
end
local orienter = dofile("plans/orienter.lua")

local palette, remplaces = palettes.resoudre(style, existe)
if not palette then io.stderr:write(remplaces .. "\n"); os.exit(1) end
for _, r in ipairs(remplaces) do
	io.stderr:write(("repli : %s/%s -> %s\n"):format(r.style, r.role, r.noeud))
end
local plan
if nom_plan:find("%.json$") then
	local f = assert(io.open(nom_plan))
	local donnees = json.decode(f:read("*a"))
	f:close()
	local err
	if donnees.volumes then -- programme de conception
		local catalogue, conception = dofile("plans/catalogue.lua"), dofile("plans/conception.lua")
		local fn = assert(io.open((registre_txt:gsub("registered_items%.txt$", "registered_nodes.json"))))
		local defs = json.decode(fn:read("*a"))
		fn:close()
		local noms = {}
		for n in pairs(defs) do noms[#noms + 1] = n end
		table.sort(noms)
		local formes_de = function(n) return catalogue.formes_de(n, existe) end
		local cat = catalogue.construire(noms, function(n) return defs[n] end,
			function(n) return formes_de(n) ~= nil end, function(n) return n:find("lava") ~= nil end)
		local prog
		prog, err = dofile("esprit/decision.lua").valider_args(conception.defs(cat), donnees)
		if not prog then io.stderr:write("programme refusé : " .. err .. "\n"); os.exit(1) end
		plan, err = conception.compiler(prog)
		if not plan then io.stderr:write(err .. "\n"); os.exit(1) end
		palette = conception.palette(prog.materiaux, palette, formes_de)
	else
		plan, err = dofile("plans/formes.lua").compiler(donnees)
		if not plan then io.stderr:write(err .. "\n"); os.exit(1) end
	end
else
	local gen = plans[nom_plan]
	if not gen then io.stderr:write("plan inconnu : " .. tostring(nom_plan) .. "\n"); os.exit(1) end
	plan = gen.generer({ largeur = tonumber(arg[5]), profondeur = tonumber(arg[6]), etages = tonumber(arg[7]) },
		style)
end
local noeuds, err = orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, arg[8] or "sud")
if not noeuds then io.stderr:write(err .. "\n"); os.exit(1) end
local t = {}
for i, n in ipairs(noeuds) do t[i] = { n.pos.x, n.pos.y, n.pos.z, n.nom, n.param2, n.role } end
local f = assert(io.open(sortie, "w"))
f:write(json.encode({ plan = nom_plan, style = style, largeur = plan.largeur, profondeur = plan.profondeur,
	etages = plan.etages, meta = plan.meta, noeuds = t }))
f:close()
print(("%s %s : %d × %d, %d étage(s), %d nœuds, %d fenêtres, %d lumières"):format(nom_plan, style, plan.largeur,
	plan.profondeur, plan.etages, #t, plan.meta.fenetres, plan.meta.lumieres))
