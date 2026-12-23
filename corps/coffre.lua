-- Entrepôt des AmeBots (docs/SPEC.md §7.2, §7.6 ; outil commun `coffre`, jalon J7b) : UN coffre de la base commune,
-- aux repères « entrepot » et « garde-manger ». Posé par le premier bot qui y dépose quelque chose avec un coffre dans
-- son sac (garde.lua, journal), ou désigné par l'administratrice (/amebots repere entrepot x,y,z).
-- Avec corps/four.lua et corps/digtron.lua, seul module qui écrit dans l'inventaire d'un nœud, et seulement dans ce
-- coffre-là : garde.verifier(bot, "inventaire", pos) avant chaque dépôt et chaque retrait.
local M = {}
local S = core.get_translator("amebots")

M.COFFRES = { ["default:chest"] = true, ["default:chest_open"] = true, ["default:chest_locked"] = true,
	["default:chest_locked_open"] = true }
M.OBJETS = { "default:chest_locked", "default:chest" } -- à poser : le coffre fermé d'abord (un joueur ne s'y sert pas)
M.REPERE, M.GARDE_MANGER = "entrepot", "garde-manger"

local function est_coffre(pos)
	core.load_area(pos)
	return M.COFFRES[core.get_node(pos).name] == true
end

-- Position de l'entrepôt, ou nil : le repère, s'il y a bien un coffre dans une zone « base », sans maître humain.
function M.position()
	local p = amebots.zones.reperes()[M.REPERE]
	if not p or not est_coffre(p) then return nil end
	local owner = core.get_meta(p):get_string("owner")
	if owner ~= "" and not amebots.fiches.par_nom[owner] then return nil end
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "base" and amebots.zones.dedans(p, z.p1, z.p2) then return p end
	end
end

function M.est_entrepot(pos)
	local p = M.position()
	return p ~= nil and p.x == pos.x and p.y == pos.y and p.z == pos.z
end

-- Contenu : [nom] = nombre. Lecture seule.
function M.contenu()
	local t, p = {}, M.position()
	if not p then return t end
	for _, pile in ipairs(core.get_meta(p):get_inventory():get_list("main") or {}) do
		if not pile:is_empty() then t[pile:get_name()] = (t[pile:get_name()] or 0) + pile:get_count() end
	end
	return t
end

-- Nourriture du garde-manger : liste triée { nom, n, soin }, la plus nourrissante d'abord.
function M.vivres()
	local t = {}
	for nom, n in pairs(M.contenu()) do
		local soin = amebots.sante.soin_de(nom)
		if soin then t[#t + 1] = { nom = nom, n = n, soin = soin } end
	end
	table.sort(t, function(a, b)
		if a.soin ~= b.soin then return a.soin > b.soin end
		return a.nom < b.nom
	end)
	return t
end

-- Déplace jusqu'à n × nom d'un inventaire à l'autre ; renvoie le nombre déplacé.
local function transferer(de, vers, nom, n)
	local fait = 0
	for i, pile in ipairs(de:get_list("main")) do
		if fait >= n then break end
		if pile:get_name() == nom then
			local pris = pile:take_item(math.min(pile:get_count(), n - fait))
			local voulu = pris:get_count()
			local reste = vers:add_item("main", pris)
			fait = fait + voulu - reste:get_count()
			if not reste:is_empty() then
				reste:set_count(pile:get_count() + reste:get_count())
				de:set_stack("main", i, reste)
				break
			end
			de:set_stack("main", i, pile)
		end
	end
	return fait
end

-- Dépose (sens "deposer") ou prend. Renvoie le nombre déplacé, ou nil, raison (refus des garde-fous).
function M.deplacer(bot, pos, sens, nom, n)
	local ok, raison = amebots.garde.verifier(bot, "inventaire", pos)
	if not ok then return nil, raison end
	local coffre, sac = core.get_meta(pos):get_inventory(), amebots.actions.inventaire.get(bot)
	local fait
	if sens == "deposer" then fait = transferer(sac, coffre, nom, n) else fait = transferer(coffre, sac, nom, n) end
	amebots.actions.inventaire.sauver(bot)
	if fait > 0 then
		core.log("action", ("[amebots] entrepôt : %s %s %d × %s"):format(bot, sens == "deposer" and "dépose" or "prend",
			fait, nom))
	end
	return fait
end

-- De la main à la main (livraison d'une commande, outils/collab.lua) : du sac d'un bot à celui d'un autre, sans nœud ni
-- objet au sol. Renvoie le nombre passé (0 : l'autre sac est plein).
function M.passer(de, vers, nom, n)
	local inv = amebots.actions.inventaire
	local fait = transferer(inv.get(de), inv.get(vers), nom, n)
	inv.sauver(de)
	inv.sauver(vers)
	if fait > 0 then core.log("action", ("[amebots] %s remet %d × %s à %s"):format(de, fait, nom, vers)) end
	return fait
end

-- Étape d'une tâche (corps/taches.lua, champ « faire ») ; e : { pos, depuis, sens, nom, n }.
function M.etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > 4 then return "approcher" end
	if not M.position() and est_coffre(e.pos) and amebots.annulation.pose_par(bot, e.pos) then
		amebots.zones.repere(M.REPERE, e.pos) -- le coffre qu'il vient de poser devient l'entrepôt de tous
		amebots.zones.repere(M.GARDE_MANGER, e.pos)
	end
	local fait, raison = M.deplacer(bot, e.pos, e.sens, e.nom, e.n)
	if not fait then return "arret", raison end
	t.deplaces = fait
	if fait == 0 then return "arret", e.sens == "deposer" and S("l'entrepôt est plein") or S("ton sac est plein") end
	return "suivante"
end

-- Où se tenir devant le coffre : une case libre à côté, sur un sol. lire : fonctions libre(pos), solide(pos).
function M.devant(pos, libre, solide)
	for _, d in ipairs({ { 0, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 1, -1 }, { -1, -1 }, { 1, 1 }, { -1, 1 } }) do
		local q = { x = pos.x + d[1], y = pos.y, z = pos.z + d[2] }
		if libre(q) and solide({ x = q.x, y = q.y - 1, z = q.z }) then return q end
	end
end

return M
