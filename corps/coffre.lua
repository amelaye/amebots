-- Entrepôt des AmeBots (docs/SPEC.md §7.2, §7.6 ; outil commun `coffre`, jalon J7b) : un premier coffre de la base
-- commune, aux repères « entrepot » et « garde-manger ». Posé par le premier bot qui y dépose quelque chose avec un
-- coffre dans son sac (garde.lua, journal), ou désigné par l'administratrice (/amebots repere entrepot x,y,z).
-- À côté, alignés, des coffres par rayon (administratrice, 2026-12-31 : « des coffres qui doivent être ordonnés ») :
-- minerais, roche, bois ; le premier garde les vivres et le reste. Celui qui dépose pose le coffre qui manque.
-- Avec corps/four.lua et corps/digtron.lua, seul module qui écrit dans l'inventaire d'un nœud, et seulement dans ces
-- coffres-là : garde.verifier(bot, "inventaire", pos) avant chaque dépôt et chaque retrait.
local M = {}
local S = core.get_translator("amebots")

M.COFFRES = { ["default:chest"] = true, ["default:chest_open"] = true, ["default:chest_locked"] = true,
	["default:chest_locked_open"] = true }
M.OBJETS = { "default:chest_locked", "default:chest" } -- à poser : le coffre fermé d'abord (un joueur ne s'y sert pas)
M.REPERE, M.GARDE_MANGER = "entrepot", "garde-manger"

M.OBJET = "default:chest" -- les suivants
M.DIVERS = "divers"
M.RAYONS = { "divers", "minerais", "roche", "bois" }
M.NOMS = { divers = "vivres et divers", minerais = "minerais et métaux", roche = "roche et terre",
	bois = "bois et plantes" }
local PAR_RAYON = 6 -- coffres d'un même rayon, au plus
local PORTEE = 4
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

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

-- Tous les coffres : { { pos, rayon } … }, le premier d'abord. Mod storage « rayons » ; un coffre cassé, ou qu'un
-- humain a remplacé par le sien, n'en est plus.
function M.tous()
	local p = M.position()
	if not p then return {} end
	local t = { { pos = p, rayon = M.DIVERS } }
	for _, r in ipairs(amebots.aides.lire("rayons") or {}) do
		local q = { x = r.x, y = r.y, z = r.z }
		if not vector.equals(q, p) and est_coffre(q) then
			local owner = core.get_meta(q):get_string("owner")
			if owner == "" or amebots.fiches.par_nom[owner] then t[#t + 1] = { pos = q, rayon = r.rayon } end
		end
	end
	return t
end

function M.est_entrepot(pos)
	for _, c in ipairs(M.tous()) do if vector.equals(c.pos, pos) then return true end end
	return false
end

local function dedans(pos) return core.get_meta(pos):get_inventory() end

-- Contenu : [nom] = nombre, d'un coffre, ou de tous. Lecture seule.
function M.contenu(pos)
	if pos then return amebots.aides.compter(dedans(pos):get_list("main")) end
	local t = {}
	for _, c in ipairs(M.tous()) do
		for nom, n in pairs(M.contenu(c.pos)) do t[nom] = (t[nom] or 0) + n end
	end
	return t
end

-- Le rayon d'un objet. Minerais : ce qui tombe des minerais du générateur, ce qu'on en fond, et leurs noms d'usage.
local METAUX = { "_ingot", "ingot_", "_lump", "_dust$", "crystal", "^default:diamond", "^default:mese" }
local extraits
local function minerai(nom)
	if not extraits then
		extraits = {}
		for _, o in pairs(core.registered_ores or {}) do
			if type(o.ore) == "string" and (o.ore_type or "scatter") == "scatter" then
				for _, x in ipairs(core.get_node_drops(o.ore, "") or {}) do
					local objet = ItemStack(x):get_name()
					-- un « minerai » de gravier ou de terre (certains mods) reste de la roche
					if objet ~= o.ore or not terrain.naturel(core.registered_nodes[objet]) then extraits[objet] = true end
				end
			end
		end
	end
	if extraits[nom] then return true end
	if core.registered_nodes[nom] then return false end
	for _, m in ipairs(METAUX) do if nom:find(m) then return true end end
	return false
end

function M.rayon_de(nom)
	if amebots.sante.soin_de(nom) then return M.DIVERS end
	if minerai(nom) then return "minerais" end
	local function g(groupe) return core.get_item_group(nom, groupe) > 0 end
	local d = core.registered_nodes[nom]
	if g("tree") or g("wood") or g("leaves") or g("sapling") or g("stick") or g("seed") or d and terrain.plante(d) then
		return "bois"
	end
	if g("stone") or g("soil") or g("sand") or d and terrain.naturel(d) then return "roche" end
	return M.DIVERS
end

-- Nourriture du garde-manger : liste triée { nom, n, soin }, la plus nourrissante d'abord.
function M.vivres()
	local t = {}
	local p = M.position() -- le garde-manger seulement : c'est là que les bots se servent
	for nom, n in pairs(p and M.contenu(p) or {}) do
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

-- Le coffre qu'un bot vient de poser devient l'entrepôt de tous.
function M.adopter(pos)
	amebots.zones.repere(M.REPERE, pos)
	amebots.zones.repere(M.GARDE_MANGER, pos)
end

-- Étape d'une tâche (corps/taches.lua, champ « faire »), pour prendre ; e : { pos, depuis, sens, nom, n }.
function M.etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > PORTEE then return "approcher" end
	local fait, raison = M.deplacer(bot, e.pos, e.sens, e.nom, e.n)
	if not fait then return "arret", raison end
	t.deplaces = (t.deplaces or 0) + fait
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

local function porte(q)
	local d = core.registered_nodes[core.get_node(q).name]
	return d ~= nil and d.walkable == true
end
function M.poste(pos) return M.devant(pos, amebots.deplacement.libre, porte) end

-- Où poser un coffre de plus : en ligne avec le premier, puis une autre rangée, trois blocs plus loin. Dans la base,
-- sur un sol, loin des places, des lits et des fours ; et chaque coffre garde un devant. nil : plus de place.
local GENE = { "group:bed", "default:furnace", "default:furnace_active" }
local function emplacement(bot, coffres)
	local m = coffres[1].pos
	core.load_area(vector.subtract(m, 12), vector.add(m, 12))
	local function libre(p)
		local d = core.registered_nodes[core.get_node(p).name] or {}
		local dessous = { x = p.x, y = p.y - 1, z = p.z }
		if not d.buildable_to or (d.liquidtype or "none") ~= "none" or not porte(dessous) or est_coffre(dessous)
				or porte({ x = p.x, y = p.y + 1, z = p.z }) then return false end
		local z = amebots.zones.zone_de_travail(bot, p)
		if not z or z.type ~= "base" then return false end
		for _, f in ipairs(amebots.fiches.liste) do
			local q = amebots.presence.place_base(f.nom)
			if q and vector.distance(p, q) < 1.5 then return false end
		end
		if #core.find_nodes_in_area(vector.subtract(p, 1), vector.add(p, 1), GENE) > 0 then return false end
		local function sans_lui(q) return not vector.equals(q, p) and amebots.deplacement.libre(q) end
		if not M.devant(p, sans_lui, porte) then return false end
		for _, c in ipairs(coffres) do if not M.devant(c.pos, sans_lui, porte) then return false end end
		return true
	end
	for _, dz in ipairs({ 0, 3, -3, 6, -6 }) do
		for dx = 0, 9 do
			for _, sens in ipairs({ 1, -1 }) do
				for _, dy in ipairs({ 0, 1, -1, 2, -2 }) do
					local p = { x = m.x + sens * dx, y = m.y + dy, z = m.z + dz }
					if libre(p) then return p end
				end
			end
		end
	end
end

-- Où va cet objet : { pos, rayon }, un coffre de son rayon où il reste de la place ; sinon un neuf à poser (neuf =
-- vrai) ; sinon le premier coffre, s'il lui reste de la place (debord = vrai) ; ou nil.
local function destination(bot, nom, sans_neuf)
	local coffres, rayon, n = M.tous(), M.rayon_de(nom), 0
	if #coffres == 0 then return nil end
	for _, c in ipairs(coffres) do
		if c.rayon == rayon then
			n = n + 1
			if dedans(c.pos):room_for_item("main", ItemStack(nom)) then return c end
		end
	end
	local p = not sans_neuf and n < PAR_RAYON and emplacement(bot, coffres)
	if p then return { pos = p, rayon = rayon, neuf = true } end
	if dedans(coffres[1].pos):room_for_item("main", ItemStack(nom)) then
		return { pos = coffres[1].pos, rayon = rayon, debord = true }
	end
end

-- Reste-t-il une place à l'entrepôt pour cet objet ? (outil jeter)
function M.accepte(bot, nom) return destination(bot, nom) ~= nil end

-- Dans l'ordre des rayons, puis des noms.
local function par_rayon(compte)
	local t = {}
	for nom in pairs(compte) do t[#t + 1] = { nom = nom, r = table.indexof(M.RAYONS, M.rayon_de(nom)) } end
	table.sort(t, function(a, b)
		if a.r ~= b.r then return a.r < b.r end
		return a.nom < b.nom
	end)
	for i, x in ipairs(t) do t[i] = x.nom end
	return t
end

-- Un coffre en ordre : les piles entamées réunies, les objets par nom.
local function trier(bot, pos)
	if not amebots.garde.verifier(bot, "inventaire", pos) then return end
	local inv = dedans(pos)
	local avant, piles = inv:get_list("main"), {}
	for i, p in ipairs(avant) do if not p:is_empty() then piles[#piles + 1] = { p = p, i = i } end end
	table.sort(piles, function(a, b)
		if a.p:get_name() ~= b.p:get_name() then return a.p:get_name() < b.p:get_name() end
		return a.i < b.i
	end)
	inv:set_list("main", {})
	for _, x in ipairs(piles) do
		if not inv:add_item("main", x.p):is_empty() then return inv:set_list("main", avant) end -- jamais rien de perdu
	end
end

-- Ce qui, dans le premier coffre, a son rayon ailleurs : [nom] = nombre.
local function mal_ranges(bot, t)
	local d = {}
	for nom, n in pairs(M.contenu(M.position())) do
		if M.rayon_de(nom) ~= M.DIVERS then
			local ou = destination(bot, nom, t.sans_neuf)
			if ou and not ou.debord then d[nom] = n end
		end
	end
	return d
end

local deposer, reprendre

local function etape_vers(c, faire)
	return { op = "coffre", pos = c.pos, depuis = M.poste(c.pos), rayon = c.rayon, neuf = c.neuf, debord = c.debord,
		faire = faire }
end

-- Ce qu'il ne porte plus ne se dépose plus : ses troncs ont pu servir à faire les coffres, inutile d'en poser un pour
-- eux.
local function oublier_l_envole(bot, t)
	for nom, n in pairs(table.copy(t.depots)) do
		local porte_encore = math.min(n, amebots.actions.inventaire.porte(bot, nom))
		t.depots[nom] = porte_encore > 0 and porte_encore or nil
	end
end

-- La suite d'un dépôt : le coffre suivant ; tout déposé, ce qui traîne dans le premier coffre rejoint son rayon.
local function suivre(bot, t)
	oublier_l_envole(bot, t)
	for _, nom in ipairs(par_rayon(t.depots)) do
		local c = destination(bot, nom, t.sans_neuf)
		if c then
			t.etapes[#t.etapes + 1] = etape_vers(c, deposer)
			return "suivante"
		end
	end
	if next(t.depots) and (t.deplaces or 0) == 0 then return "arret", S("l'entrepôt est plein") end
	if not next(t.depots) and (t.tours or 0) < 2 and next(mal_ranges(bot, t)) then
		t.tours = (t.tours or 0) + 1
		t.etapes[#t.etapes + 1] = etape_vers({ pos = M.position() }, reprendre)
	end
	return "suivante"
end

local function a_portee(bot, pos)
	local o = amebots.presence.entite.objet(bot)
	local p = o and o:get_pos()
	return p and vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, pos) <= PORTEE
end

-- Pose le coffre qui manque à un rayon : le sien, ou un qu'il se fabrique (corps/etabli.lua).
local function poser_neuf(bot, e)
	amebots.etabli.faire_place(bot)
	local ok, raison = amebots.actions.inventaire.case_de(bot, M.OBJET) ~= nil, nil
	if not ok then ok, raison = amebots.etabli.fabriquer(bot, M.OBJET, 1) end
	if ok then ok, raison = amebots.actions.placer(bot, e.pos, M.OBJET, 0) end
	amebots.etabli.remettre(bot)
	if not ok then
		core.log("warning", ("[amebots] entrepôt : %s ne pose pas de coffre (%s) : %s"):format(bot, M.NOMS[e.rayon],
			core.get_translated_string("fr", tostring(raison))))
		return false
	end
	local liste = amebots.aides.lire("rayons") or {}
	for i = #liste, 1, -1 do if vector.equals(liste[i], e.pos) then table.remove(liste, i) end end
	liste[#liste + 1] = { x = e.pos.x, y = e.pos.y, z = e.pos.z, rayon = e.rayon }
	amebots.aides.ecrire("rayons", liste)
	core.get_meta(e.pos):set_string("infotext", "Entrepôt des AmeBots : " .. M.NOMS[e.rayon])
	core.log("action", ("[amebots] entrepôt : %s pose un coffre en %s : %s"):format(bot, core.pos_to_string(e.pos),
		M.NOMS[e.rayon]))
	return true
end

-- Une étape de rangement fait plusieurs gestes : quand son débit est épuisé, il souffle un instant et reprend où il en
-- est. Avant, le geste de trop était refusé « trop vite » et tout s'arrêtait là, avant le tri (moteur, 2026-12-31).
-- Étape : devant un coffre, y mettre tout ce qui est de son rayon. t.depots : [nom] = ce qui reste à déposer ;
-- t.faits : [nom] = déposé ; t.rangement : ce qu'il porte vient de l'entrepôt, ce n'est pas un dépôt.
deposer = function(bot, t, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	local souffle = amebots.garde.souffle
	if not souffle(bot, e.neuf and 2 or 1) then return "patienter" end
	if e.neuf and not poser_neuf(bot, e) then
		t.sans_neuf = true
		return suivre(bot, t)
	end
	e.neuf = nil
	if not M.position() and est_coffre(e.pos) and amebots.annulation.pose_par(bot, e.pos) then M.adopter(e.pos) end
	oublier_l_envole(bot, t)
	for _, nom in ipairs(par_rayon(t.depots)) do
		if e.rayon == nil or M.rayon_de(nom) == e.rayon then
			if not souffle(bot) then return "patienter" end
			local fait, raison = M.deplacer(bot, e.pos, "deposer", nom, t.depots[nom])
			if not fait then return "arret", raison end
			local reste = math.min(t.depots[nom] - fait, amebots.actions.inventaire.porte(bot, nom))
			t.depots[nom] = reste > 0 and reste or nil
			if not t.rangement then
				t.deplaces, t.faits[nom] = (t.deplaces or 0) + fait, (t.faits[nom] or 0) + fait
			end
		end
	end
	if not souffle(bot) then return "patienter" end
	trier(bot, e.pos)
	return suivre(bot, t)
end

-- Étape : au premier coffre, reprendre ce qui a son rayon ailleurs, autant que le sac en tient.
reprendre = function(bot, t, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	local ailleurs = mal_ranges(bot, t)
	t.rangement = true
	for _, nom in ipairs(par_rayon(ailleurs)) do
		if not amebots.garde.souffle(bot) then return "patienter" end
		local fait, raison = M.deplacer(bot, e.pos, "prendre", nom, ailleurs[nom])
		if not fait then return "arret", raison end
		if fait > 0 then
			amebots.actions.inventaire.noter_commun(bot, nom, fait)
			t.depots[nom] = (t.depots[nom] or 0) + fait
		end
		if fait < ailleurs[nom] then break end
	end
	return next(t.depots) and suivre(bot, t) or "suivante"
end

-- La première étape d'un dépôt, ou nil et la raison. pos : le premier coffre, s'il est encore à poser. La tâche porte
-- ensuite depots et faits ({}).
function M.depot(bot, depots, pos)
	local c = pos and { pos = pos }
	for _, nom in ipairs(par_rayon(depots)) do c = c or destination(bot, nom) end
	if not c then return nil, S("l'entrepôt est plein") end
	local e = etape_vers(c, deposer)
	if not e.depuis then return nil, S("on ne peut pas s'approcher de l'entrepôt") end
	return e
end

return M
