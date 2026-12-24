-- Génère un bâtiment hors du moteur, avec les vrais modules du mod (palettes.lua, plans/<plan>.lua,
-- plans/orienter.lua), pour le rendre en PNG (tools/render_build.py) : juger la beauté d'un plan × style sans
-- construire en jeu.
-- Usage : luajit tools/plan.lua <registered_items.txt> <plan> <style> <sortie.json>
--         [largeur profondeur etages orientation]
--         <plan> peut être un fichier de formes (liste JSON, comme l'argument « formes » de construire_formes), ou
--         un programme de conception (objet JSON, comme la sortie de concevoir_batiment) : validé contre le catalogue
--         du registre exporté (registered_nodes.json), compilé, avec la palette de ses matériaux.
--         « lot » au lieu du plan : plusieurs fichiers de programmes d'un coup, chacun donne <nom>.plan.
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

-- Sous quel nom la scie circulaire range les formes d'un matériau (registered_nodes.json, lu une fois : il est gros).
local defs_lues
local function defs_noeuds()
	if not defs_lues then
		local fn = assert(io.open((registre_txt:gsub("registered_items%.txt$", "registered_nodes.json"))))
		defs_lues = json.decode(fn:read("*a"))
		fn:close()
	end
	return defs_lues
end
local function scie(n)
	local d = defs_noeuds()[n]
	if d and d.scie then return d.scie[1], d.scie[2] end
end

local function faire(quoi, voulu, cible, largeur, profondeur, etages, orientation)
	local donnees
	if quoi:find("%.json$") then
		local f = assert(io.open(quoi))
		donnees = json.decode(f:read("*a"))
		f:close()
		if donnees.ambiance then voulu = donnees.ambiance end
	end
	local palette, remplaces = palettes.resoudre(voulu, existe, scie)
	if not palette then io.stderr:write(remplaces .. "\n"); return end
	for _, r in ipairs(remplaces) do
		io.stderr:write(("repli : %s/%s -> %s\n"):format(r.style, r.role, r.noeud))
	end
	local plan
	if donnees then
		local err
		if donnees.volumes then -- programme de conception
			local catalogue, conception = dofile("plans/catalogue.lua"), dofile("plans/conception.lua")
			local defs = defs_noeuds()
			local noms = {}
			for n in pairs(defs) do noms[#noms + 1] = n end
			table.sort(noms)
			local cat = catalogue.construire(noms, function(n) return defs[n] end,
				function(n) return catalogue.a_des_formes(n, existe, scie) end, function(n) return n:find("lava") ~= nil end)
			local prog
			prog, err = dofile("esprit/decision.lua").valider_args(conception.defs(cat), donnees)
			if not prog then io.stderr:write("programme refusé : " .. err .. "\n"); return end
			plan, err = conception.compiler(prog)
			if not plan then io.stderr:write(err .. "\n"); return end
			palette = conception.palette(prog.materiaux, palette, existe, scie)
		else
			plan, err = dofile("plans/formes.lua").compiler(donnees)
			if not plan then io.stderr:write(err .. "\n"); return end
		end
	else
		local gen = plans[quoi]
		if not gen then io.stderr:write("plan inconnu : " .. tostring(quoi) .. "\n"); return end
		plan = gen.generer({ largeur = tonumber(largeur), profondeur = tonumber(profondeur), etages = tonumber(etages) },
			voulu)
	end
	local noeuds, err = orienter.compiler(plan, palette, { x = 0, y = 0, z = 0 }, orientation or "sud")
	if not noeuds then io.stderr:write(err .. "\n"); return end
	local t = {}
	for i, n in ipairs(noeuds) do t[i] = { n.pos.x, n.pos.y, n.pos.z, n.nom, n.param2, n.role } end
	local f = assert(io.open(cible, "w"))
	f:write(json.encode({ plan = quoi, style = voulu, largeur = plan.largeur, profondeur = plan.profondeur,
		etages = plan.etages, meta = plan.meta, noeuds = t }))
	f:close()
	print(("%s %s : %d × %d, %d étage(s), %d nœuds, %d fenêtres, %d lumières"):format(quoi, voulu, plan.largeur,
		plan.profondeur, plan.etages, #t, plan.meta.fenetres, plan.meta.lumieres))
end

if nom_plan == "lot" then -- luajit tools/plan.lua <registre> lot <style> <a.json> <b.json>… -> a.plan, b.plan…
	for i = 4, #arg do
		local ok, err = pcall(faire, arg[i], style, (arg[i]:gsub("%.json$", ".plan")))
		if not ok then io.stderr:write(arg[i], " : ", tostring(err), "\n") end
	end
else
	faire(nom_plan, style, sortie, arg[5], arg[6], arg[7], arg[8])
end
