-- Sentinelle (docs/SPEC.md §10.7, point 2) : soupape INDÉPENDANTE de garde.lua, à relire à part.
-- garde.lua émet un jeton à usage unique (bot, opération, position) juste avant chaque modification autorisée. La
-- sentinelle écoute les poses et fouilles du moteur : toute modification faite au nom d'un bot sans jeton valide,
-- hors du territoire, ou chez un humain, met le bot en quarantaine immédiate, défait la modification et alerte.
-- Après chaque action,
-- elle vérifie aussi que le bloc visé est bien celui que le journal annonce (les mods qui écrivent sans passer par
-- les callbacks du moteur sont vus ainsi).
local M = {}

local DUREE_JETON = 2 -- secondes
local jetons = {}      -- [clé] = échéance (core.get_us_time)

local function cle(bot, op, pos) return bot .. "|" .. op .. "|" .. core.pos_to_string(vector.round(pos)) end

function M.emettre(bot, op, pos)
	jetons[cle(bot, op, pos)] = core.get_us_time() + DUREE_JETON * 1e6
end

local function consommer(bot, op, pos)
	local k = cle(bot, op, pos)
	local echeance = jetons[k]
	jetons[k] = nil
	return echeance ~= nil and echeance >= core.get_us_time()
end

-- Infraction : quarantaine immédiate, modification défaite, alerte. Jamais de passage par le modèle.
local function infraction(bot, quoi, pos, ancien)
	if ancien then amebots.annulation.restaurer(pos, ancien) end
	amebots.disjoncteur.quarantaine(bot, ("sentinelle : %s en %s sans autorisation"):format(quoi,
		core.pos_to_string(pos)))
end

-- Chez un humain ? Écrit ici, à part de garde.lua (contrôle 6) : deux vérifications indépendantes, car avec le
-- territoire au nom des bots, areas laisse les bots agir même dans une zone d'humain qui s'y trouverait.
local function chez_un_humain(pos)
	if areas then
		for _, a in pairs(areas:getAreasAtPos(pos)) do
			if not amebots.fiches.par_nom[a.owner] then return true end
		end
	end
	local r = (protector and protector.radius or 5)
	for _, p in ipairs(core.find_nodes_in_area(vector.subtract(pos, r), vector.add(pos, r),
			{ "protector:protect", "protector:protect2", "protector:protect_hidden" })) do
		if not amebots.fiches.par_nom[core.get_meta(p):get_string("owner")] then return true end
	end
	return false
end

local function surveiller(op, pos, acteur, ancien)
	local nom = acteur and acteur.get_player_name and acteur:get_player_name()
	if not nom or not amebots.fiches.par_nom[nom] then return end
	if not consommer(nom, op, pos) or not amebots.presence.dans_territoire(pos) or chez_un_humain(pos) then
		infraction(nom, op, pos, ancien)
	end
end

function M.init()
	core.register_on_placenode(function(pos, _, placer, oldnode)
		surveiller("placer", pos, placer, oldnode)
	end)
	core.register_on_dignode(function(pos, oldnode, digger)
		surveiller("creuser", pos, digger, oldnode)
	end)
end

-- Après une action. Jeton consommé par le moteur : rien à dire. Jeton intact : soit rien n'a changé (l'action a
-- échoué, ce n'est pas une infraction), soit le mod de l'objet a écrit sans les callbacks du moteur et le bloc doit
-- être celui annoncé (attendu) ; tout autre changement est une infraction. Renvoie true si le bloc a changé comme
-- prévu.
function M.apres_action(bot, op, pos, ancien, attendu)
	local k = cle(bot, op, pos)
	if not jetons[k] then return true end
	jetons[k] = nil
	local actuel = core.get_node(pos).name
	if actuel == ancien.name then return false end
	if actuel == attendu then return true end
	infraction(bot, op .. " (résultat imprévu : " .. actuel .. ")", pos, ancien)
	return false
end

-- Objet à plusieurs cases (garde.verifier_groupe) : ses autres cases sont écrites sans callback. Chacune doit porter ce
-- qui était prévu (est(nom)), ou rien n'a changé (la pose a échoué). Renvoie vrai si tout est en place.
function M.apres_groupe(bot, entrees, est)
	local change, faux = false, nil
	for _, e in ipairs(entrees) do
		jetons[cle(bot, "placer", e.pos)] = nil
		local nom = core.get_node(e.pos).name
		if nom ~= e.ancien.name then change = true end
		if not est(nom) then faux = faux or e end
	end
	if not faux then return true end
	if change then
		infraction(bot, "placer (résultat imprévu : " .. core.get_node(faux.pos).name .. ")", faux.pos)
	end
	return false
end

-- Câble de télésiège (J9b) : son mod choisit lui-même la case, d'après le bloc cliqué, et l'écrit sans callback. Il
-- n'écrit jamais à plus d'une case de ce bloc : tout ce cube est comparé, seule la case prévue a le droit de changer.
function M.avant_cable(sur)
	local t = {}
	for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
		local p = { x = sur.x + dx, y = sur.y + dy, z = sur.z + dz }
		t[#t + 1] = { pos = p, ancien = core.get_node(p) }
	end end end
	return t
end

function M.apres_cable(bot, photo, prevue)
	for _, x in ipairs(photo) do
		local n = core.get_node(x.pos)
		if not vector.equals(x.pos, prevue) and (n.name ~= x.ancien.name or n.param2 ~= x.ancien.param2) then
			infraction(bot, "poser un câble (résultat imprévu : " .. n.name .. ")", x.pos, x.ancien)
			return false
		end
	end
	return true
end

-- Cycle de tunnelier (docs/SPEC.md §10.7) : Digtron écrit le monde lui-même, et prévient les autres mods avec SON
-- faux joueur, sans nom : les callbacks ci-dessus ne le voient pas. La sentinelle photographie donc la machine et ses
-- alentours avant, et compare après : seules les positions prédites ont le droit d'avoir changé, et comme prévu.
local cycles = dofile(amebots.modpath .. "/plans/digtron.lua")

local function lire(p)
	local n = core.get_node_or_nil(p)
	return n and n.name or "ignore"
end

local function tombe(nom) return core.get_item_group(nom, "falling_node") > 0 end

-- Renvoie la photo, ou nil (quarantaine) si une position prédite n'est pas chez les bots.
function M.avant_cycle(bot, c)
	for _, p in ipairs(c.changent) do
		if not amebots.presence.dans_territoire(p) or chez_un_humain(p) then
			infraction(bot, "forer", p)
			return nil
		end
	end
	local p1, p2 = cycles.boite(c.changent, 2)
	return { p1 = p1, p2 = p2, avant = cycles.photo(p1, p2, lire) }
end

function M.apres_cycle(bot, photo, attendu)
	local ecart = cycles.ecart(photo.avant, cycles.photo(photo.p1, photo.p2, lire), attendu, tombe)
	if not ecart then return true end
	amebots.disjoncteur.quarantaine(bot, "sentinelle : cycle de Digtron imprévu : " .. ecart)
	return false
end

-- Coupe à la tronçonneuse : elle écrit la carte d'un bloc, sans aucun callback. Même principe que le tunnelier, sur
-- toute la boîte de la coupe : les blocs prévus deviennent de l'air, aucun autre ne change (hors sable et neige qui
-- tombent).
local function carte(p1, p2)
	local vm = core.get_voxel_manip()
	local e1, e2 = vm:read_from_map(p1, p2)
	return VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data()
end

function M.avant_coupe(bot, positions)
	for _, p in ipairs(positions) do
		if not amebots.presence.dans_territoire(p) or chez_un_humain(p) then
			infraction(bot, "couper", p)
			return nil
		end
	end
	local p1, p2 = cycles.boite(positions, 2)
	local zone, data = carte(p1, p2)
	local prevus = {}
	for _, p in ipairs(positions) do prevus[zone:index(p.x, p.y, p.z)] = true end
	return { p1 = p1, p2 = p2, avant = data, prevus = prevus }
end

-- coupe : elle a eu lieu ; sinon, rien ne doit avoir changé.
function M.apres_coupe(bot, photo, coupe)
	local zone, data = carte(photo.p1, photo.p2)
	local air = core.get_content_id("air")
	for i in zone:iterp(photo.p1, photo.p2) do
		local prevu = coupe and photo.prevus[i]
		if data[i] ~= (prevu and air or photo.avant[i])
				and not (data[i] == air and tombe(core.get_name_from_content_id(photo.avant[i])))
				and not tombe(core.get_name_from_content_id(data[i])) then
			amebots.disjoncteur.quarantaine(bot, ("sentinelle : coupe imprévue : %s en %s"):format(
				core.get_name_from_content_id(data[i]), core.pos_to_string(zone:position(i))))
			return false
		end
	end
	return true
end

-- Ménage des jetons expirés (appelé par boucle.lua).
function M.nettoyer()
	local maintenant = core.get_us_time()
	for k, e in pairs(jetons) do if e < maintenant then jetons[k] = nil end end
end

return M
