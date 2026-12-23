-- Tunnelier du bot (docs/OUTILS.md §8, docs/SPEC.md §10.6 ; jalon J7, partie B). La machine est posée pièce par pièce
-- (étapes « placer » : garde.lua, journal), puis avance CYCLE PAR CYCLE par le vrai Digtron
-- (digtron.execute_dig_cycle, au nom du faux joueur) : jamais de contrôleur automatique. Chaque cycle est prédit
-- (plans/digtron.lua), contrôlé en entier par garde.verifier_cycle, puis comparé à la prédiction par la sentinelle.
-- Avec corps/four.lua, SEUL module qui écrit dans l'inventaire d'un nœud (tests/test_statique.lua) : le stockage et le
-- combustible de cette machine, après garde.verifier(bot, "inventaire", pos).
local mp = amebots.modpath
local plan = dofile(mp .. "/plans/digtron.lua")
local terrain = dofile(mp .. "/plans/terrain.lua")

local M = { plan = plan }
local S = core.get_translator("amebots")
local ATTENTE_DEVANT = 10 -- secondes laissées à qui se trouve devant la face
local COUT_MAX = 3        -- combustible d'un bloc, au pire (digtron.config.dig_cost_default)
local RESERVE = 8         -- cycles de combustible chargés d'avance
local en_marche           -- le bot dont le tunnelier tourne (un seul sur le serveur)

local stockage
function M.init(st) stockage = st end

local function moteur() return rawget(_G, "digtron") end
function M.disponible() return core.get_modpath("digtron") ~= nil and moteur() ~= nil end

-- État gardé : { modele, direction, pied } ; les pièces s'en déduisent.
local function cle(bot) return "digtron:" .. bot end

function M.machine(bot)
	local lu = stockage:get_string(cle(bot))
	local e = lu ~= "" and core.parse_json(lu)
	if not e then return nil end
	local m = plan.machine(e.modele, e.pied, e.direction)
	if m then m.etat = e end
	return m
end

function M.retenir(bot, etat) stockage:set_string(cle(bot), etat and core.write_json(etat) or "") end

local function lire(p)
	local n = core.get_node_or_nil(p)
	return n and n.name or "ignore"
end

-- Pièces de la machine encore en place.
function M.presentes(m)
	local t = {}
	for _, p in ipairs(m.pieces) do
		core.load_area(p.pos)
		if lire(p.pos) == p.nom then t[#t + 1] = p end
	end
	return t
end

-- Cette position porte-t-elle une pièce de la machine de ce bot ? (garde.lua, opération « inventaire »)
function M.a_lui(bot, pos)
	local m = M.machine(bot)
	for _, p in ipairs(m and m.pieces or {}) do
		if p.pos.x == pos.x and p.pos.y == pos.y and p.pos.z == pos.z then return lire(pos) == p.nom end
	end
	return false
end

local function piece(m, nom)
	for _, p in ipairs(m.pieces) do if p.nom == nom then return p.pos end end
end

-- Inventaires de la machine ----------------------------------------------------------------------------------------

-- Une liste d'une pièce revient dans le sac (ce qui ne tient pas y reste). Renvoie true si tout a tenu.
local function vider(bot, pos, liste)
	local inv = core.get_meta(pos):get_inventory()
	if inv:is_empty(liste) then return true end
	local ok, raison = amebots.garde.verifier(bot, "inventaire", pos)
	if not ok then return false, raison end
	local sac, tout = amebots.actions.inventaire.get(bot), true
	for i, p in ipairs(inv:get_list(liste) or {}) do
		if not p:is_empty() then
			local reste = sac:add_item("main", p)
			inv:set_stack(liste, i, reste)
			if not reste:is_empty() then tout = false end
		end
	end
	amebots.actions.inventaire.sauver(bot)
	return tout, not tout and S("ton sac est plein") or nil
end

-- Du combustible pour les cycles à venir, pris dans le sac (torches en dernier recours, corps/four.lua).
local function charger(bot, m, cycles)
	local pos = piece(m, plan.FEU)
	local inv = core.get_meta(pos):get_inventory()
	local reste = 0
	for _, p in ipairs(inv:get_list("fuel") or {}) do
		if not p:is_empty() then reste = reste + p:get_count() * amebots.four.temps_brule(p:get_name()) end
	end
	local par_cycle = m.cote * m.cote * COUT_MAX
	if reste >= par_cycle then return end
	local nom, n = amebots.four.choisir_combustible(amebots.four.combustibles(bot), math.min(cycles, RESERVE), par_cycle)
	if not nom or not amebots.garde.verifier(bot, "inventaire", pos) then return end -- Digtron dira ce qui manque
	local sac = amebots.actions.inventaire.get(bot)
	sac:add_item("main", inv:add_item("fuel", sac:remove_item("main", ItemStack(nom .. " " .. math.min(n, 99)))))
	amebots.actions.inventaire.sauver(bot)
end

-- Assez de cases libres dans le stockage pour ce que donnera la face ? Sinon Digtron sèmerait le reste par terre.
local function place_au_stock(m, creuses)
	local sortes, n = {}, 0
	for _, p in ipairs(creuses) do
		for _, objet in ipairs(core.get_node_drops(core.get_node(p), "")) do
			local nom = ItemStack(objet):get_name()
			if nom ~= "" and nom ~= "air" and not sortes[nom] then sortes[nom], n = true, n + 1 end
		end
	end
	local libres = 0
	for _, p in ipairs(core.get_meta(piece(m, plan.STOCK)):get_inventory():get_list("main") or {}) do
		if p:is_empty() then libres = libres + 1 end
	end
	return libres >= 2 * n
end

-- Contrôles propres à la machine (les positions, elles, sont contrôlées par garde.lua) --------------------

local FACES = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }

-- Raison de ne pas lancer ce cycle, ou nil. Digtron emporte tout ce qui touche la machine : elle doit être entière, et
-- aucune pièce étrangère ne doit la toucher.
local function empechement(m, c)
	local a_nous = {}
	for _, p in ipairs(m.pieces) do
		a_nous[plan.cle(p.pos)] = true
		if lire(p.pos) ~= p.nom then return S("ton tunnelier n'est pas entier : range-le et remonte-le") end
	end
	for _, p in ipairs(m.pieces) do
		for _, f in ipairs(FACES) do
			local q = { x = p.pos.x + f[1], y = p.pos.y + f[2], z = p.pos.z + f[3] }
			if not a_nous[plan.cle(q)] and core.get_item_group(lire(q), "digtron") > 0 then
				return S("une autre machine touche ton tunnelier")
			end
		end
	end
	local p1, p2 = plan.boite(c.creuses, plan.MARGE_LIQUIDE)
	for nom in pairs(plan.noms(p1, p2, lire)) do
		if nom == "ignore" then return S("carte pas encore chargée ici") end
		if terrain.liquide(core.registered_nodes[nom]) then
			return S("lave ou eau tout près de la face : bouche-la (securiser), ou range-le et fore ailleurs")
		end
	end
end

-- Quelqu'un (joueur, bot, bête, véhicule) dans la face ou juste devant ? Les têtes blessent.
local function devant(c)
	local p1, p2 = plan.boite(c.creuses, 1)
	for _, o in ipairs(core.get_objects_in_area(p1, p2)) do
		local e = o:get_luaentity()
		if o:is_player() or (e and e.name ~= "__builtin:item" and e.name ~= "__builtin:falling_node") then return true end
	end
	return false
end

local CODES = {
	[1] = S("carte pas encore chargée ici"), [2] = S("ton tunnelier n'a pas assez d'appui pour avancer"),
	[3] = S("ton tunnelier est bloqué par un bloc qu'il ne creuse pas"),
	[4] = S("plus de combustible pour ton tunnelier"), [8] = S("ton tunnelier est trop grand"),
}

-- Étapes de corps/taches.lua --------------------

local function maintenant() return core.get_us_time() / 1e6 end

local function autre_en_marche(bot)
	if not en_marche or en_marche == bot then return false end
	local t = amebots.taches.en_cours[en_marche]
	local e = t and t.etapes[t.i]
	return e ~= nil and e.op == "cycle"
end

local function cycle(bot, t, e)
	if t.repos and maintenant() < t.repos then return "patienter" end
	if autre_en_marche(bot) then return "arret", S("un autre Digtron est en marche : un seul à la fois") end
	local m = M.machine(bot)
	if not m or plan.cle(m.controle) ~= plan.cle(e.pos) then return "arret", S("ton tunnelier n'est pas là") end
	local c = plan.cycle(m.pieces, m.dir)
	local carte = amebots.presence.carte.generer(t, plan.boite(c.changent, 3))
	if carte == "attendre" then return "patienter" end
	if carte == "absente" then return "arret", S("carte pas chargée là-bas") end
	local raison = empechement(m, c)
	if raison then return "arret", raison end
	if devant(c) then
		t.devant = t.devant or maintenant()
		if maintenant() - t.devant < ATTENTE_DEVANT then return "patienter" end
		return "arret", S("quelqu'un est devant ton tunnelier : les têtes blessent")
	end
	t.devant = nil
	if not place_au_stock(m, c.creuses) then
		vider(bot, piece(m, plan.STOCK), "main")
		if not place_au_stock(m, c.creuses) then return "arret", S("ton sac est plein") end
	end
	charger(bot, m, #t.etapes - t.i + 1)
	if not amebots.taches.quota(bot, #c.creuses) then return "arret", S("assez creusé pour cette heure") end
	local entrees
	entrees, raison = amebots.garde.verifier_cycle(bot, c)
	if not entrees then return "arret", raison end
	local photo = amebots.sentinelle.avant_cycle(bot, c)
	if not photo then return "arret", S("cycle refusé par la sentinelle") end
	en_marche = bot
	local faux = amebots.actions.inventaire.faux_joueur(bot, amebots.presence.entite.objet(bot):get_pos(), m.dir, 1)
	local ok, erreur, _, code = pcall(moteur().execute_dig_cycle, m.controle, faux) -- (erreur : nouvelle position si ok)
	local avance = ok and code == 0
	if avance then
		local p = m.etat.pied
		m.etat.pied = { x = p.x + m.dir.x, y = p.y, z = p.z + m.dir.z }
		M.retenir(bot, m.etat)
	end
	for _, en in ipairs(entrees) do
		if avance then amebots.annulation.completer(bot, en) else amebots.annulation.oublier(bot, en) end
	end
	if not amebots.sentinelle.apres_cycle(bot, photo, avance and c.attendu or {}) then
		return "arret", S("ton tunnelier n'a pas avancé comme prévu")
	end
	if not avance then
		if not ok then core.log("error", "[amebots] Digtron : " .. tostring(erreur)) end
		return "arret", CODES[code] or S("ton tunnelier refuse d'avancer")
	end
	vider(bot, piece(M.machine(bot), plan.STOCK), "main")
	t.repos = maintenant() + math.max(1, moteur().config.cycle_time or 1)
	return "suivante"
end

function M.etape(bot, t, e)
	if e.op == "cycle" then return cycle(bot, t, e) end
	-- vider_digtron : avant de la démonter, tout ce qu'elle contient revient dans le sac
	local m = M.machine(bot)
	for _, l in ipairs({ { plan.STOCK, "main" }, { plan.FEU, "fuel" } }) do
		local pos = m and piece(m, l[1])
		if pos and lire(pos) == l[1] then
			local photo = amebots.actions.inventaire.photo(bot)
			local ok, raison = vider(bot, pos, l[2])
			local butin = amebots.actions.inventaire.depuis_photo(bot, photo)
			if butin and l[2] == "main" then amebots.annulation.noter_objets(bot, pos, butin) end
			if not ok then return "arret", raison end
		end
	end
	return "suivante"
end

return M
