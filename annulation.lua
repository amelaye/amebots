-- Journal d'annulation (docs/SPEC.md §10.4) et restauration. SEUL module autorisé à écrire directement dans le monde
-- (core.set_node) : pour remettre un bloc d'origine. Vérifié par .tests/test_statique.lua.
--
-- Chaque modification d'un bot y est écrite AVANT l'effet (ancien nœud, param2, métadonnées), puis complétée après
-- (nouveau nœud). Annuler remet l'ancien nœud SEULEMENT si le nœud actuel est encore celui que le bot a laissé :
-- jamais on n'écrase une modification faite ensuite par quelqu'un d'autre.
-- Stockage : mod storage, une clé par entrée (« ann:<bot>:<n> »), et les bornes « ann:<bot>:debut » / « ann:<bot>:n ».
-- Pas de fichier : un mod autorisé au HTTP ne peut pas écrire dans son propre dossier, où se trouve le monde de dev
-- (constaté au J3). Purge : entrées de plus de amebots_annulation_jours (30, décision de l'administratrice).
local machines = dofile(amebots.modpath .. "/plans/machines.lua") -- familles de nœuds
local M = { entrees = {} } -- [bot] = { debut = n, fin = n, [n] = entrée }

local stockage

local function cle(bot, n) return "ann:" .. bot .. ":" .. n end

local function enregistrer(bot, e)
	stockage:set_string(cle(bot, e.n), core.write_json(e))
end

-- Qui a touché chaque position en dernier : [position] = { bot, date }. Le journal compte des dizaines de milliers
-- d'entrées ; chaque geste d'un bot demande à qui est le bloc.
local derniers = {}
local function retenir(bot, e)
	local k = core.hash_node_position(e.pos)
	if not derniers[k] or derniers[k].t <= e.t then derniers[k] = { bot = bot, t = e.t } end
end

function M.init(fiches, st)
	stockage, derniers = st, {}
	for _, f in ipairs(fiches.liste) do
		local fin = stockage:get_int(cle(f.nom, "n"))
		local debut = math.max(1, stockage:get_int(cle(f.nom, "debut")))
		local j = { debut = debut, fin = fin }
		for n = debut, fin do
			local lu = stockage:get_string(cle(f.nom, n))
			j[n] = lu ~= "" and core.parse_json(lu) or { n = n, t = 0, pos = { x = 0, y = 0, z = 0 }, annulee = true }
			if not j[n].annulee then retenir(f.nom, j[n]) end
		end
		M.entrees[f.nom] = j
	end
	M.purger()
end

-- Efface les entrées plus vieilles que la durée de conservation (les plus anciennes sont au début).
function M.purger()
	local limite = os.time() - amebots.cfg.annulation_jours * 86400
	local total = 0
	for bot, j in pairs(M.entrees) do
		while j.debut <= j.fin and (j[j.debut] or { t = 0 }).t < limite do
			stockage:set_string(cle(bot, j.debut), "")
			j[j.debut] = nil
			j.debut = j.debut + 1
			total = total + 1
		end
		stockage:set_int(cle(bot, "debut"), j.debut)
	end
	if total > 0 then core.log("action", ("[amebots] journal d'annulation : %d entrée(s) de plus de %d jours effacée(s)")
		:format(total, amebots.cfg.annulation_jours)) end
	return total
end

local function meta_table(pos)
	local t = core.get_meta(pos):to_table()
	local vide = next(t.fields or {}) == nil
	-- le moteur rend des ItemStack, que core.serialize refuse en arrêtant le serveur (constaté le 2026-12-22, premier
	-- cycle de Digtron) : on les garde en texte, from_table les relit
	for _, liste in pairs(t.inventory or {}) do
		for i, pile in pairs(liste) do
			liste[i] = type(pile) == "string" and pile or pile:to_string()
			if liste[i] ~= "" then vide = false end
		end
	end
	return not vide and core.serialize(t) or nil
end

-- Avant l'effet : renvoie l'entrée, à compléter après.
function M.noter(bot, pos, zone_id, operation)
	local j = M.entrees[bot]
	local ancien = core.get_node(pos)
	local e = { n = j.fin + 1, t = os.time(), op = operation, zone = zone_id,
		pos = { x = pos.x, y = pos.y, z = pos.z }, ancien = { name = ancien.name, param2 = ancien.param2 },
		meta = meta_table(pos) }
	j[e.n], j.fin = e, e.n
	retenir(bot, e)
	enregistrer(bot, e)
	stockage:set_int(cle(bot, "n"), e.n)
	return e
end

-- Après l'effet : le nœud laissé par le bot (base de la règle de non-écrasement). recu, rendu (facultatifs) : ce que
-- l'action a mis dans son sac, et ce qu'elle y a pris (le bloc posé, un seau vide) ; l'annulation le défait aussi.
function M.completer(bot, e, recu, rendu)
	e.nouveau = core.get_node(e.pos).name
	e.recu, e.rendu = recu, rendu
	enregistrer(bot, e)
end

-- Rien n'a changé finalement (cycle de Digtron qui n'a pas eu lieu) : l'entrée ne compte pas.
function M.oublier(bot, e)
	e.annulee = true
	enregistrer(bot, e)
end

-- Un four allumé puis éteint change de nœud tout seul (swap_node) : c'est toujours celui que le bot a posé (constaté
-- par l'itest du J7 : allumé, il n'était plus à lui et l'annulation le laissait en place).
-- De même une terre labourée se mouille, une culture pousse, un coffre s'ouvre (J7b), un fil se relie, une lampe
-- s'allume, une machine se met en marche (J9 : plans/machines.lua, familles).
local function pousse(nom)
	local g = (core.registered_nodes[nom] or {}).groups or {}
	if (g.plant or 0) == 0 and (g.seed or 0) == 0 and (g.growing or 0) == 0 then return nil end
	return (nom:gsub(":seed_", ":"):gsub("_%d+$", ""))
end
-- Là où la carte dort, on la relit d'abord : « ignore » passerait pour le bloc d'un autre (constaté le 2026-12-24 : le
-- bout du quai endormi, le Chef se voyait refuser d'amener un train sur sa propre voie).
local function encore(pos, nouveau)
	if not core.get_node_or_nil(pos) then core.load_area(pos) end
	local nom = core.get_node(pos).name
	if machines.meme(nom, nouveau) then return true end
	local terre = (core.registered_nodes[nouveau] or {}).soil
	if terre and terre.wet and nouveau == terre.dry and nom == terre.wet then return true end
	-- une planche de sa meule, ou son allumeur, devenus charbon de bois (J9c)
	if nom == "techage:charcoal" and (core.get_item_group(nouveau, "wood") > 0
			or machines.meme(nouveau, "techage:lighter")) then return true end
	local p = pousse(nom)
	return p ~= nil and p == pousse(nouveau)
end

-- Un coffre plein (l'entrepôt des AmeBots) n'est jamais défait : ce qu'il contient serait perdu.
local function coffre_plein(pos)
	if not amebots.coffre.COFFRES[core.get_node(pos).name] then return false end
	return not core.get_meta(pos):get_inventory():is_empty("main")
end

-- Dernière entrée complétée du bot à cette position, si le nœud y est encore le sien.
function M.pose_par(bot, pos)
	local j = M.entrees[bot]
	if not j then return nil end
	for i = j.fin, j.debut, -1 do
		local e = j[i]
		if e and vector.equals(e.pos, pos) and not e.annulee then
			return e.nouveau ~= nil and encore(pos, e.nouveau) and e or nil
		end
	end
end

-- Le bot dont c'est l'ouvrage à cette position : il y a posé un bloc, qui y est encore. Ou nil.
function M.auteur(pos)
	local d = derniers[core.hash_node_position(pos)]
	local e = d and M.pose_par(d.bot, pos)
	return e and e.nouveau ~= "air" and d.bot or nil
end

-- Blocs posés par un bot (n'importe lequel) dans cette boîte : { ["x,y,z"] = true }. Une pousse replantée n'en est
-- pas : l'arbre qui en vient est un arbre comme un autre.
function M.poses_dans(p1, p2)
	local t = {}
	for _, j in pairs(M.entrees) do
		for i = j.debut, j.fin do
			local e = j[i]
			local p = e and e.nouveau and not e.annulee and e.pos
			if p and p.x >= p1.x and p.x <= p2.x and p.y >= p1.y and p.y <= p2.y and p.z >= p1.z and p.z <= p2.z then
				-- repris depuis : ce n'est plus à lui (sa perche, une fois redescendu)
				local pose = e.nouveau ~= "air" and core.get_item_group(e.nouveau, "sapling") == 0
				t[p.x .. "," .. p.y .. "," .. p.z] = pose or nil
			end
		end
	end
	return t
end

-- Ce que CE bot a posé dans cette boîte, et qui y est encore : { [clé(pos)] = true }. Un seul parcours du journal, pour
-- ceux qui regardent des centaines de blocs (le tracé d'un câble). cle : fonction position -> clé.
function M.siens(bot, p1, p2, cle_de)
	local t, vus = {}, {}
	local j = M.entrees[bot] or { debut = 1, fin = 0 }
	for i = j.fin, j.debut, -1 do
		local e = j[i]
		local p = e and not e.annulee and e.pos
		if p and p.x >= p1.x and p.x <= p2.x and p.y >= p1.y and p.y <= p2.y and p.z >= p1.z and p.z <= p2.z then
			local k = cle_de(p)
			if not vus[k] then vus[k], t[k] = true, e.nouveau ~= nil and encore(p, e.nouveau) or nil end
		end
	end
	return t
end

-- Le bot a-t-il changé quelque chose à moins de `rayon` blocs de pos depuis t ? (des travaux finis se voient)
function M.a_travaille(bot, pos, rayon, t)
	local j = M.entrees[bot] or { debut = 1, fin = 0 }
	for i = j.fin, j.debut, -1 do
		local e = j[i]
		if e and e.t < t then return false end
		if e and e.nouveau and not e.annulee and vector.distance(e.pos, pos) <= rayon then return true end
	end
	return false
end

-- Des objets passés au sac sans qu'aucun bloc ne change (le butin d'un tunnelier que l'on range) : une entrée du
-- journal à elle seule, pour que l'annulation les reprenne.
function M.noter_objets(bot, pos, recu)
	local zone = amebots.zones.zone_de_travail(bot, pos)
	local e = M.noter(bot, pos, zone and zone.id, "objets")
	e.objets = true
	M.completer(bot, e, recu)
end

-- Le bloc revient : ce qu'il avait donné repart du sac ; un bloc posé que l'on défait y retourne (demande de
-- l'administratrice, 2026-12-23 : le bot gardait le bloc et l'objet). Renvoie combien d'objets manquent : déjà
-- employés, rangés ou donnés.
local function reprendre(bot, e)
	local inv, manquants = amebots.actions.inventaire, 0
	for objet, n in pairs(e.recu or {}) do
		local reste = n
		while reste > 0 do -- (une pile à la fois : remove_item n'en prend pas plus)
			local pris = inv.get(bot):remove_item("main", ItemStack(objet .. " " .. math.min(reste, 99)))
			if pris:is_empty() then break end
			reste = reste - pris:get_count()
		end
		manquants = manquants + reste
	end
	for objet, n in pairs(e.rendu or {}) do inv.get(bot):add_item("main", ItemStack(objet .. " " .. n)) end
	if e.recu or e.rendu then
		inv.ajuster(bot)
		inv.sauver(bot)
	end
	return manquants
end

-- Renvoie faux si le bloc doit rester : la machine contient des objets que le sac de son bot ne peut pas reprendre.
local function restaurer_entree(bot, e)
	if not amebots.voie.avant_annulation(e.pos) then return false end -- un train sur ce rail
	if not amebots.machines.avant_annulation(e.pos, bot) then return false end
	local node, meta = core.get_node(e.pos), core.get_meta(e.pos):to_table()
	core.set_node(e.pos, { name = e.ancien.name, param2 = e.ancien.param2 or 0 })
	amebots.machines.techage.apres_remise(bot, e.pos, e.ancien)
	if core.get_node(e.pos).name == "air" and e.ancien.name ~= "air" then -- son mod n'en a pas voulu : tel quel
		core.set_node(e.pos, { name = e.ancien.name, param2 = e.ancien.param2 or 0 })
	end
	if e.meta then core.get_meta(e.pos):from_table(core.deserialize(e.meta)) end
	if e.machine then amebots.machines.noter(bot, e.pos, e.ancien.name, true) end
	amebots.machines.techage.apres_annulation(bot, e.pos, node, meta)
	amebots.voie.apres_annulation(bot, e.pos, node, meta)
	return true
end

-- Annule les modifications d'un bot (depuis t_min, et/ou d'une zone), de la plus récente à la plus ancienne.
-- Renvoie le nombre de blocs restaurés, le nombre laissés (modifiés depuis par quelqu'un d'autre), et le nombre
-- d'objets que le bot n'avait plus.
function M.annuler(bot, t_min, zone_id)
	local j = M.entrees[bot] or { debut = 1, fin = 0 }
	local faits, laisses, manquants = 0, 0, 0
	local function choisie(e)
		return e and e.t >= (t_min or 0) and (zone_id == nil or e.zone == zone_id) and e.nouveau and not e.annulee
	end
	-- les cabines d'ascenseur d'abord : leur hauteur ne se lit plus une fois le treuil parti
	for i = j.fin, j.debut, -1 do
		if choisie(j[i]) and j[i].nouveau:find("^celevator:controller") then amebots.machines.ramener_cabine(j[i].pos) end
	end
	for i = j.fin, j.debut, -1 do
		local e = j[i]
		if choisie(e) and e.objets then
			manquants, e.annulee = manquants + reprendre(bot, e), true
			enregistrer(bot, e)
		elseif choisie(e) then
			if encore(e.pos, e.nouveau) and not coffre_plein(e.pos) and restaurer_entree(bot, e) then
				faits, e.annulee, manquants = faits + 1, true, manquants + reprendre(bot, e)
			else
				laisses = laisses + 1
				-- modifié depuis : plus à lui ; une machine pleine reste annulable, une fois le sac vidé
				e.annulee = not encore(e.pos, e.nouveau) or coffre_plein(e.pos)
			end
			enregistrer(bot, e)
		end
	end
	core.log("action", ("[amebots] annulation %s : %d bloc(s) restauré(s), %d laissé(s) (modifiés depuis), %d objet(s) "
		.. "déjà employé(s)"):format(bot, faits, laisses, manquants))
	return faits, laisses, manquants
end

-- Restauration demandée par la sentinelle : une modification faite au nom d'un bot sans jeton est défaite.
function M.restaurer(pos, ancien)
	core.set_node(pos, { name = ancien.name, param2 = ancien.param2 or 0 })
end

return M
