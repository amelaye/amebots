-- Les bêtes de Sillon (docs/SPEC.md §10.6, docs/OUTILS.md §9 ; jalon J7b). Tout passe par le vrai on_rightclick de
-- mobs_redo, avec le faux joueur du bot qui tient la nourriture, le seau ou les ciseaux, après garde.verifier_bete.
-- Jamais un coup, jamais la bête d'un autre : une bête sauvage est nourrie jusqu'à être apprivoisée ; ensuite il ne
-- touche qu'aux siennes. Mener une bête : elle suit la trace du bot, pas à pas (mobs_redo ne fait suivre que les vrais
-- joueurs). La prendre au lasso : mobs_redo le refuse à un faux joueur ; la même règle est refaite ici (prendre). Les
-- bêtes n'existent que dans un bloc actif : une tâche garde son enclos chargé (tâche.tenir) et commence par recenser ;
-- le compte est gardé en mod storage pour les plafonds et inspecter_ferme.
local ferme = dofile(amebots.modpath .. "/plans/ferme.lua")
local M = { ferme = ferme }
local S = core.get_translator("amebots")

M.PORTEE = 3.5
local ENTRE_REPAS = 0.6   -- secondes entre deux gestes sur une bête
local REPAS_MAX = 20      -- repas donnés à une même bête, au plus
local REVEIL = 3          -- secondes laissées au moteur pour rendre vivantes les bêtes d'un bloc qu'on vient de charger
local TRAINE = 3          -- pas de retard d'une bête menée derrière le bot
local SEAUX = { "bucket:bucket_empty", "wooden_bucket:bucket_wood_empty", "bucket_wooden:bucket_empty" }
M.CISEAUX = "mobs:shears"

local maintenant = amebots.aides.maintenant
local function inventaire() return amebots.actions.inventaire end

function M.disponible()
	return core.get_modpath("mobs") ~= nil and core.get_modpath("mobs_animal") ~= nil
end

-- Lecture -----------------------------------------------------------------------------------------------------

-- Ce que les garde-fous veulent savoir d'une bête, ou nil si elle n'est plus là.
local function decrire(ent)
	local pos = ent and ent.object and ent.object:get_pos()
	if not pos then return nil end
	return { pos = pos, owner = ent.owner, tamed = ent.tamed, protected = ent.protected, nom = ent.name }
end
M.decrire = decrire

-- Bêtes de ferme dans une boîte : liste { ent, espece, pos, maitre } triée par distance à `centre` (puis position).
function M.dans(bot, p1, p2, centre)
	local t = {}
	for _, obj in ipairs(core.get_objects_in_area(p1, p2)) do
		local ent = obj:get_luaentity()
		local espece = ent and ent.name and ferme.espece(ent.name)
		if espece and ent.health ~= 0 then
			local d = decrire(ent)
			t[#t + 1] = { ent = ent, espece = espece, pos = d.pos, maitre = ferme.maitre(d, bot),
				d = vector.distance(centre, d.pos) }
		end
	end
	table.sort(t, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		return a.pos.z < b.pos.z
	end)
	return t
end

-- Boîte des bêtes autour d'un rectangle au sol (r) à la hauteur y.
function M.boite(r, y)
	return { x = r.x0 - 0.5, y = y - 4, z = r.z0 - 0.5 }, { x = r.x1 + 0.5, y = y + 6, z = r.z1 + 0.5 }
end

-- Les quatre coins d'un rectangle : assez pour garder chargés tous ses blocs (17 de côté au plus).
function M.coins(r, y)
	return { { x = r.x0, y = y, z = r.z0 }, { x = r.x1, y = y, z = r.z0 }, { x = r.x0, y = y, z = r.z1 },
		{ x = r.x1, y = y, z = r.z1 } }
end

-- Nourriture du sac que cette espèce accepte (self.follow : noms, ou « group:… ») : nom, nombre ; la plus fournie.
function M.nourriture(bot, follow)
	if type(follow) == "string" then follow = { follow } end
	local compte = {}
	for _, pile in ipairs(inventaire().get(bot):get_list("main")) do
		local nom = pile:get_name()
		for _, f in ipairs(follow or {}) do
			local groupe = f:match("^group:(.+)$")
			if not pile:is_empty() and (nom == f or (groupe and core.get_item_group(nom, groupe) > 0)) then
				compte[nom] = (compte[nom] or 0) + pile:get_count()
				break
			end
		end
	end
	local mieux
	for nom, n in pairs(compte) do
		if not mieux or n > compte[mieux] or (n == compte[mieux] and nom < mieux) then mieux = nom end
	end
	return mieux, mieux and compte[mieux] or 0
end

-- Ce que mange une espèce, d'après le registre (pour dire au modèle ce qu'il lui faut).
function M.gouts(espece)
	local noms = {}
	for nom in pairs(core.registered_entities) do if ferme.espece(nom) == espece then noms[#noms + 1] = nom end end
	table.sort(noms)
	local def = noms[1] and core.registered_entities[noms[1]]
	local f = def and def.follow or {}
	return type(f) == "string" and { f } or f
end

-- Gestes ------------------------------------------------------------------------------------------------------

-- Un clic droit sur la bête, l'objet de la case `index` en main. Renvoie true | false, raison.
local function geste(bot, op, ent, index)
	local d = decrire(ent)
	if not d then return false, S("cette bête n'est plus là") end
	local ok, raison = amebots.garde.verifier_bete(bot, op, d)
	if not ok then return false, raison end
	local obj = amebots.presence.entite.objet(bot)
	local p = obj:get_pos()
	obj:set_yaw(math.atan2(p.x - d.pos.x, d.pos.z - p.z))
	ent:on_rightclick(inventaire().faux_joueur(bot, p, vector.direction(p, d.pos), index))
	inventaire().sauver(bot)
	return true
end

-- Assez près de la bête ? Sinon l'étape vise l'endroit où elle est maintenant (elle marche).
local function pres(bot, e)
	local d = decrire(e.ent)
	local obj = amebots.presence.entite.objet(bot)
	if not d or not obj then return nil end
	if vector.distance(obj:get_pos(), d.pos) <= M.PORTEE then return true end
	e.pos = amebots.presence.entite.noeud({ x = d.pos.x, y = d.pos.y + 0.5, z = d.pos.z })
	e.depuis = e.pos
	return false
end

-- Étape « nourrir » : e = { ent, espece, repas (nombre voulu, ou nil : jusqu'à l'apprivoiser) }.
local function nourrir(bot, t, e)
	local la = pres(bot, e)
	if la == nil then return "echec", S("cette bête n'est plus là") end
	if not la then return "approcher" end
	t.approches = 0
	if e.prochain and maintenant() < e.prochain then return "patienter" end
	e.donnes = e.donnes or 0
	if (e.repas and e.donnes >= e.repas) or (not e.repas and e.ent.owner == bot) then return "suivante" end
	if e.donnes >= REPAS_MAX then return "echec", S("elle ne se laisse pas apprivoiser") end
	local nom = M.nourriture(bot, e.ent.follow)
	if not nom then return "arret", S("tu n'as plus rien qu'elle mange") end
	local sauvage = e.ent.owner ~= bot
	local ok, raison = geste(bot, "nourrir", e.ent, inventaire().case_de(bot, nom))
	if not ok then return "echec", raison end
	e.donnes, e.prochain = e.donnes + 1, maintenant() + ENTRE_REPAS
	t.repas = (t.repas or 0) + 1
	if sauvage and e.ent.owner == bot then
		t.apprivoisees = (t.apprivoisees or 0) + 1
		core.log("action", ("[amebots] %s apprivoise %s en %s"):format(bot, e.ent.name, core.pos_to_string(e.pos)))
	end
	return "patienter"
end

local function case_parmi(bot, noms)
	for _, n in ipairs(noms) do
		local i = inventaire().case_de(bot, n)
		if i then return i end
	end
end
function M.seau(bot) return case_parmi(bot, SEAUX) end

-- Étape « traire » ou « tondre » : un seul geste, puis on regarde si la bête a donné (self.gotten).
local function prelever(op)
	return function(bot, t, e)
		local la = pres(bot, e)
		if la == nil then return "echec", S("cette bête n'est plus là") end
		if not la then return "approcher" end
		t.approches = 0
		if e.ent.gotten or e.ent.child then return "suivante" end
		local index = op == "traire" and M.seau(bot) or case_parmi(bot, { M.CISEAUX })
		if not index then return "arret", op == "traire" and S("plus de seau vide") or S("tu n'as pas de ciseaux") end
		local ok, raison = geste(bot, op, e.ent, index)
		if not ok then return "echec", raison end
		if e.ent.gotten then t.donnees = (t.donnees or 0) + 1 end
		return "suivante"
	end
end

-- Ce que les bêtes laissent tomber : le seul objet au sol qu'un bot ramasse, et seulement dans son enclos.
local function produit(nom)
	return nom == "mobs:egg" or nom == "mobs:chicken_feather" or nom:find("^wool:") ~= nil
end

-- Étape « ramasser » : œufs, plumes et laine tombés dans l'enclos (e.r, e.y). Il passe près de chacun.
local function ramasser(bot, t, e)
	local obj = amebots.presence.entite.objet(bot)
	if not obj then return "echec", S("tu n'es pas là") end
	if not e.attendre then e.attendre = maintenant() + 1.5 end -- la laine saute en l'air avant de retomber
	if maintenant() < e.attendre then return "patienter" end
	local p1, p2 = M.boite(e.r, e.y)
	local proche, d
	for _, o in ipairs(core.get_objects_in_area(p1, p2)) do
		local ent = o:get_luaentity()
		if ent and ent.name == "__builtin:item" and not (e.laisses or {})[o] then
			local pile = ItemStack(ent.itemstring)
			local dq = vector.distance(obj:get_pos(), o:get_pos())
			if produit(pile:get_name()) and (not d or dq < d) then proche, d = { o = o, pile = pile }, dq end
		end
	end
	if not proche then return "suivante" end
	if d > M.PORTEE then
		if (e.essais or 0) >= 12 then return "suivante" end
		e.essais, t.approches = (e.essais or 0) + 1, 0
		e.pos = amebots.presence.entite.noeud(proche.o:get_pos())
		e.depuis = e.pos
		return "approcher"
	end
	local inv = inventaire().get(bot)
	if not inv:room_for_item("main", proche.pile) then return "arret", S("ton sac est plein") end
	inv:add_item("main", proche.pile)
	proche.o:remove()
	inventaire().sauver(bot)
	t.ramasses = t.ramasses or {}
	local nom = proche.pile:get_name()
	t.ramasses[nom] = (t.ramasses[nom] or 0) + proche.pile:get_count()
	return "attendre"
end

-- Le lasso, sinon le filet, qui peut prendre cette espèce : son nom, sa case.
function M.prise(bot)
	for _, n in ipairs(ferme.PRISES) do
		local i = inventaire().case_de(bot, n)
		if i then return n, i end
	end
end

-- Étape « prendre » : au lasso, comme mobs:capture_mob (bête à lui, chance selon l'espèce, usure) ; elle entre dans le
-- sac avec son nom, sa santé et son maître, comme dans celui d'un joueur.
local ENTRE_JETS, JETS_MAX = 0.8, 30
local function prendre(bot, t, e)
	local la = pres(bot, e)
	if la == nil then return "echec", S("cette bête n'est plus là") end
	if not la then return "approcher" end
	t.approches = 0
	if e.prochain and maintenant() < e.prochain then return "patienter" end
	local outil, i = M.prise(bot)
	if not outil then return "arret", S("il te faut un lasso ou un filet") end
	if (e.jets or 0) >= JETS_MAX then return "echec", S("elle s'échappe à chaque fois") end
	local ent, oeuf = e.ent, ItemStack(e.ent.name .. "_set")
	if not core.registered_items[oeuf:get_name()] then return "echec", S("celle-là ne se porte pas") end
	local ok, raison = amebots.garde.verifier_bete(bot, "prendre", decrire(ent))
	if not ok then return "echec", raison end
	local inv = inventaire().get(bot)
	if not inv:room_for_item("main", oeuf) then return "arret", S("ton sac est plein") end
	local p = amebots.presence.entite.objet(bot):get_pos()
	inventaire().faux_joueur(bot, p, vector.direction(p, ent.object:get_pos()), i) -- on lui voit le lasso en main
	e.jets, e.prochain = (e.jets or 0) + 1, maintenant() + ENTRE_JETS
	if math.random(100) > ferme.CHANCES[outil][ferme.espece(ent.name)] then return "patienter" end
	if ent.amebots_retenue then ent.order, ent.amebots_retenue = "", nil end
	local etat = {}
	for k, v in pairs(ent) do
		local sorte = type(v)
		if sorte ~= "function" and sorte ~= "userdata" and k ~= "object" and k ~= "temp" and k ~= "_cmi_components" then
			etat[k] = v
		end
	end
	oeuf:get_meta():set_string("", core.serialize(etat))
	local pile = inv:get_stack("main", i)
	pile:add_wear(ferme.USURE[outil])
	inv:set_stack("main", i, pile)
	inv:add_item("main", oeuf)
	mobs:remove(ent, true)
	inventaire().sauver(bot)
	t.prises = (t.prises or 0) + 1
	core.log("action", ("[amebots] %s prend %s en %s"):format(bot, ent.name, core.pos_to_string(e.pos)))
	return "suivante"
end

-- Une bête de ferme dans son sac : sa case et le nom de la bête, ou nil.
function M.portee(bot)
	for i, pile in ipairs(inventaire().get(bot):get_list("main")) do
		local nom = pile:get_name():match("^(.*)_set$")
		if nom and ferme.espece(nom) then return i, nom end
	end
end

-- Étape « relacher » : toutes celles de son sac, à e.pos, par le vrai on_place de leur objet.
local function relacher(bot, t, e)
	local i, nom = M.portee(bot)
	local obj = amebots.presence.entite.objet(bot)
	if not i then return "suivante" end
	if not obj then return "echec", S("tu n'es pas là") end
	local p = obj:get_pos()
	if vector.distance(p, e.pos) > M.PORTEE then return "approcher" end
	t.approches = 0
	if e.prochain and maintenant() < e.prochain then return "patienter" end
	e.prochain = maintenant() + ENTRE_JETS
	local ok, raison = amebots.garde.verifier_bete(bot, "relacher", { pos = e.pos, owner = bot, tamed = true, nom = nom })
	if not ok then return "arret", raison end
	local inv = inventaire().get(bot)
	local pile = inv:get_stack("main", i)
	local reste = core.registered_items[pile:get_name()].on_place(pile, inventaire().faux_joueur(bot, p, nil, i),
		{ type = "node", above = vector.new(e.pos), under = { x = e.pos.x, y = e.pos.y - 1, z = e.pos.z } })
	if not reste or not reste:is_empty() then return "arret", S("elle ne peut pas sortir ici") end
	inv:set_stack("main", i, reste)
	inventaire().sauver(bot)
	t.lachees = (t.lachees or 0) + 1
	return "patienter"
end

-- La bête menée retrouve l'ordre qu'elle avait (« stand » si elle est retenue pour toute la tâche).
local function lacher_menee(t)
	local e = t and t.menee
	if not e then return end
	t.menee = nil
	if e.ent.object and e.ent.object:get_pos() then e.ent.order = e.ordre or "" end
end

-- Étape « mener » : e = { ent, vers (centre de l'enclos) ou vers_bete (une autre bête) }. Le bot rejoint la bête,
-- puis marche vers l'enclos ; elle passe où il est passé, TRAINE pas derrière lui (par-dessus la clôture aussi,
-- puisqu'il l'enjambe).
local function mener(bot, t, e)
	local obj, d = amebots.presence.entite.objet(bot), decrire(e.ent)
	if not obj or not d then return "echec", S("cette bête n'est plus là") end
	if not e.trace then
		local la = pres(bot, e)
		if not la then return "approcher" end
		t.approches = 0
		local ok, raison = amebots.garde.verifier_bete(bot, "mener", d)
		if not ok then return "echec", raison end
		if e.vers_bete then
			local v = decrire(e.vers_bete)
			if not v then return "echec", S("cette bête n'est plus là") end
			e.vers = amebots.presence.entite.noeud({ x = v.pos.x, y = v.pos.y + 0.5, z = v.pos.z })
		end
		e.trace, e.bas = {}, (e.ent.base_colbox or { 0, 0 })[2] or 0
		e.ordre, e.ent.order = e.ent.order, "stand"
		t.menee = e
		local parti, pourquoi = amebots.deplacement.aller(bot, e.vers, "marche", function(arrive, r)
			e.fini, e.pourquoi = arrive and "oui" or "non", r
		end)
		if not parti then
			lacher_menee(t)
			return "echec", pourquoi
		end
		return "patienter"
	end
	local trace = e.trace
	local p = obj:get_pos()
	local dernier = trace[#trace]
	if not dernier or vector.distance(dernier, p) > 0.4 then trace[#trace + 1] = p end
	local cible = trace[#trace - TRAINE] or (e.fini and trace[1])
	if cible and amebots.presence.dans_territoire(cible) then
		e.ent.object:set_velocity({ x = 0, y = 0, z = 0 })
		e.ent.object:set_pos({ x = cible.x, y = cible.y - e.bas + 0.05, z = cible.z })
	end
	if not e.fini then return "patienter" end
	lacher_menee(t) -- elle seule : une autre attend peut-être encore son tour
	if e.fini == "non" then return "echec", e.pourquoi end
	-- arrivée : la bête finit sur la place du bot, au milieu de l'enclos
	e.ent.object:set_pos({ x = p.x, y = p.y - e.bas + 0.1, z = p.z })
	t.menees = (t.menees or 0) + 1
	-- un couple réuni est libre aussitôt : figés l'un sur l'autre contre la clôture, leur agneau, né sur leur dos, n'était
	-- plus dans l'enclos trois secondes après (constaté au J8, trace de l'intégration)
	for _, ent in ipairs(e.vers_bete and { e.ent, e.vers_bete } or {}) do
		if ent.amebots_retenue then ent.order, ent.amebots_retenue = "", nil end
	end
	return "suivante"
end

-- La bête menée et celles retenues retrouvent leur liberté (fin de la tâche, ou /stop).
function M.lacher(t)
	lacher_menee(t)
	for _, ent in ipairs(t and t.retenues or {}) do
		if ent.object and ent.object:get_pos() and ent.order == "stand" then ent.order = "" end
		ent.amebots_retenue = nil
	end
	if t then t.retenues = nil end
end

local function immobiliser(t, ent)
	if ent.order == "stand" then return end
	ent.order, ent.amebots_retenue = "stand", true -- la marque est sauvée avec la bête (mobs_redo)
	ent:set_velocity(0)
	t.retenues = t.retenues or {}
	t.retenues[#t.retenues + 1] = ent
end

-- Les bêtes qu'il va nourrir l'attendent : avec un vrai joueur, mobs_redo les fait venir vers la nourriture tenue en
-- main ; sans cela la deuxième s'en allait hors de ses zones pendant qu'il nourrissait la première (scénario `ferme`).
-- Seulement le temps de la tâche, et seulement celles choisies pour être apprivoisées.
function M.attirer(t, ents)
	for _, ent in ipairs(ents) do immobiliser(t, ent) end
end

-- Ses propres bêtes restent où elles sont le temps des travaux (docs/OUTILS.md §9, façon 3) : le scénario `ferme` a
-- montré qu'elles sortaient du pré avant que la clôture soit fermée. Jamais une bête sauvage : elle n'est pas à lui.
function M.retenir(t, betes)
	for _, b in ipairs(betes) do
		if b.maitre == "a_lui" then immobiliser(t, b.ent) end
	end
end

local FAIRE = { nourrir = nourrir, traire = prelever("traire"), tondre = prelever("tondre"), ramasser = ramasser,
	mener = mener, prendre = prendre, relacher = relacher }

-- Une étape sur une bête (ou « ramasser ») ; elle vise la place de la bête, qui bouge.
function M.etape(op, champs)
	local e = { op = op, faire = FAIRE[op] }
	for k, v in pairs(champs) do e[k] = v end
	if e.ent then
		local d = decrire(e.ent)
		e.pos = d and amebots.presence.entite.noeud(d.pos) or { x = 0, y = 0, z = 0 }
	end
	return e
end

-- Compte du troupeau ------------------------------------------------------------------------------------------
local function cle(bot) return "troupeau:" .. bot end

-- Dernier compte connu : { [lieu] = { t, especes = { [espèce] = { n, petits } } } } ; lieu : « enclos:3 », « dehors ».
function M.compte(bot)
	return amebots.aides.lire(cle(bot)) or {}
end

function M.noter_compte(bot, lieu, betes)
	local c = M.compte(bot)
	local especes, total = {}, 0
	for _, b in ipairs(betes or {}) do
		if b.maitre == "a_lui" then
			local x = especes[b.espece] or { n = 0, petits = 0 }
			x.n, total = x.n + 1, total + 1
			if b.ent.child then x.petits = x.petits + 1 end
			especes[b.espece] = x
		end
	end
	c[lieu] = total > 0 and { t = os.time(), especes = especes } or nil
	amebots.aides.ecrire(cle(bot), next(c) and c or nil)
end

-- Troupeau entier, par espèce : { [espèce] = nombre }.
function M.troupeau(bot)
	local t = {}
	for _, l in pairs(M.compte(bot)) do
		for espece, x in pairs(l.especes or {}) do t[espece] = (t[espece] or 0) + x.n end
	end
	return t
end

function M.places(bot, espece)
	return ferme.places(M.troupeau(bot), espece, amebots.cfg.troupeau_espece_max, amebots.cfg.troupeau_max)
end

-- Étape « recenser » : le temps que le moteur réveille les bêtes de ces blocs, puis e.suite(betes) -> étapes en plus,
-- ou nil, raison. e : { r, y, lieu (où noter le compte), suite, reveil (secondes, 3 par défaut), tenir (blocs à garder
-- actifs dès maintenant, à la place de ceux de la tâche) }.
function M.recenser(bot, champs)
	local e = { op = "recenser", pos = { x = champs.r.x0, y = champs.y, z = champs.r.z0 } }
	for k, v in pairs(champs) do e[k] = v end
	e.faire = function(b, t)
		if not e.debut then e.debut, t.tenir = maintenant(), e.tenir or t.tenir end
		if maintenant() - e.debut < (e.reveil or REVEIL) then return "patienter" end
		local p1, p2 = M.boite(e.r, e.y)
		local centre = { x = (e.r.x0 + e.r.x1) / 2, y = e.y, z = (e.r.z0 + e.r.z1) / 2 }
		local obj = amebots.presence.entite.objet(b)
		local betes = M.dans(b, p1, p2, e.pres_du_bot and obj and obj:get_pos() or centre)
		for _, x in ipairs(betes) do -- une bête restée immobile (serveur arrêté pendant qu'il la menait ou l'attirait)
			if x.ent.order == "stand" and (x.maitre == "a_lui" or (x.maitre == "sauvage" and x.ent.amebots_retenue)) then
				x.ent.order, x.ent.amebots_retenue = "", nil
			end
		end
		if e.lieu then M.noter_compte(b, e.lieu, betes) end
		local suite, raison = {}, nil
		if e.suite then suite, raison = e.suite(betes, t) end
		if not suite then return "arret", raison end
		t.approches = 0
		for i, s in ipairs(suite) do table.insert(t.etapes, t.i + i, s) end
		return "suivante"
	end
	return e
end

return M
