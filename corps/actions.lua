-- Actions élémentaires du Corps sur le monde : placer, creuser. UNIQUEMENT via garde.lua (CLAUDE.md §3.4), avec le
-- faux joueur du bot et le vrai chemin du moteur (on_place de l'objet, on_dig du nœud) : protection, propriétaire,
-- ramassage des objets et callbacks des mods fonctionnent comme pour un joueur. Le journal d'annulation est complété
-- après l'effet, et la sentinelle vérifie le résultat.
local inventaire = dofile(amebots.modpath .. "/corps/inventaire.lua")
local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")

local M = { inventaire = inventaire }
local S = core.get_translator("amebots")
local PORTEE = 4.5 -- blocs, depuis l'endroit où le bot se tient (docs/SPEC.md §3.8)

local function position_du_bot(bot)
	local obj = amebots.presence.entite.objet(bot)
	return obj and obj:get_pos()
end

-- Portée : refus neutre, sans suggérer de solution (découvertes laissées aux bots, §3.8).
local function hors_de_portee(bot, pos)
	local p = position_du_bot(bot)
	if not p then return S("tu n'es pas là") end
	local oeil = { x = p.x, y = p.y + 1.5, z = p.z }
	if vector.distance(oeil, pos) <= PORTEE then return nil end
	if pos.y > oeil.y + PORTEE - 1 then return S("trop haut : tu ne voles pas") end
	return S("trop loin")
end

local function direction(bot, pos)
	local p = position_du_bot(bot)
	return vector.direction({ x = p.x, y = p.y + 1.5, z = p.z }, pos)
end

-- Avant toute pose : le lieu est à portée (sinon le refus est compté) et l'objet dans le sac. Renvoie la case du sac où
-- il est, ou nil, raison.
local function a_portee(bot, pos, objet)
	local loin = hors_de_portee(bot, pos)
	if loin then
		amebots.disjoncteur.refus(bot, "leger", loin)
		return nil, loin
	end
	local case = inventaire.case_de(bot, objet)
	if not case then return nil, S("tu n'as pas de @1", objet) end
	return case
end

-- Pose `objet` (pris dans l'inventaire du bot) en pos. param2 (facultatif) : orientation exacte d'un nœud orientable
-- (escaliers, dalles, vitres d'un plan) — posé alors par core.item_place_node, qui appelle les mêmes callbacks que la
-- pose d'un joueur ; une porte garde sa propre pose (deux nœuds, orientée d'après le regard du bot).
-- attendu (facultatif, J7b) : le nœud que posera l'objet s'il n'a pas le même nom (seau d'eau, légume à planter) ; ces
-- objets-là écrivent le monde eux-mêmes, sans prévenir les autres mods : la sentinelle compare donc au nœud attendu.
-- sur (facultatif) : l'objet se pose en visant le bloc d'en dessous (une graine sur la terre labourée).
-- Renvoie true | false, raison.
function M.placer(bot, pos, objet, param2, attendu, sur)
	pos = vector.round(pos)
	local case, raison = a_portee(bot, pos, objet)
	if not case then return false, raison end
	local ok, entree_ou_raison = amebots.garde.verifier(bot, "placer", pos, objet, attendu)
	if not ok then return false, entree_ou_raison end
	local entree = entree_ou_raison
	local faux = inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), case)
	local inv, avant = inventaire.get(bot), inventaire.photo(bot)
	local pile = inv:get_stack("main", case)
	local def = core.registered_items[objet]
	local pointe = { type = "node", under = sur and { x = pos.x, y = pos.y - 1, z = pos.z } or pos, above = pos }
	local oriente = param2 and (def.paramtype2 == "facedir" or def.paramtype2 == "4dir"
		or def.paramtype2 == "wallmounted" or def.paramtype2 == "colorwallmounted") and core.get_item_group(objet,
			"door") == 0
	local reste
	if oriente then
		reste = core.item_place_node(pile, faux, pointe, param2)
	else
		reste = (def.on_place or core.item_place)(pile, faux, pointe)
	end
	if reste then inv:set_stack("main", case, reste) end
	amebots.annulation.completer(bot, entree, inventaire.pris(bot, avant))
	local change = amebots.sentinelle.apres_action(bot, "placer", pos, entree.ancien, attendu or objet)
	inventaire.sauver(bot)
	if core.get_node(pos).name == entree.ancien.name and not change then return false, S("rien n'a été posé") end
	amebots.machines.noter(bot, pos, objet)
	return true
end

-- Pose un objet qui occupe plusieurs cases (positions, la première est celle de l'objet) ; est(nom) : ce qu'on doit
-- trouver dans chacune après la pose. regard : l'objet pose lui-même ses deux cases (un lit), dans le sens où regarde
-- celui qui le pose : son vrai on_place. Renvoie true | false, raison.
function M.placer_groupe(bot, objet, param2, positions, est, regard)
	local pos = positions[1]
	local case, raison = a_portee(bot, pos, objet)
	if not case then return false, raison end
	local entrees, refus = amebots.garde.verifier_groupe(bot, objet, positions)
	if not entrees then return false, refus end
	local inv, avant = inventaire.get(bot), inventaire.photo(bot)
	local poser = regard and core.registered_items[objet].on_place or core.item_place_node
	local reste = poser(inv:get_stack("main", case), inventaire.faux_joueur(bot, position_du_bot(bot),
		regard and core.facedir_to_dir(param2) or direction(bot, pos), case),
		{ type = "node", under = pos, above = pos }, param2)
	if reste then inv:set_stack("main", case, reste) end
	local gagne, perdu = inventaire.pris(bot, avant)
	for i, e in ipairs(entrees) do
		amebots.annulation.completer(bot, e, i == 1 and gagne or nil, i == 1 and perdu or nil)
	end
	local en_place = amebots.sentinelle.apres_groupe(bot, entrees, est)
	inventaire.sauver(bot)
	if not en_place then return false, S("rien n'a été posé") end
	amebots.machines.noter(bot, pos, objet)
	return true
end

-- Câble de télésiège (J9b) : le vrai on_place du mod, qui choisit la pièce d'après la face cliquée et la place du
-- poseur, puis écrit par set_node, sans vérifier la protection ni prévenir les autres mods. Tout est donc prédit
-- (telesieges.lua) : la case est contrôlée avant, la pièce et son sens après.
-- c : { sur, face (position devant la face cliquée), vers (où il se place), pos, nom, param2 } ; sans `sur`, le câble
-- se raccorde au bout de bras ou à la roue en pos. depart : ce que le plan met en `sur` ({ nom, param2 }) ; si c'est
-- autre chose, le mod écrirait ailleurs que prévu : refusé. Renvoie true | false, raison.
function M.tendre(bot, c, objet)
	local op = c.sur and "placer" or "raccorder"
	local case, raison = a_portee(bot, c.pos, objet)
	if not case then return false, raison end
	local la = core.get_node(c.sur or c.pos)
	if c.sur then
		if not amebots.annulation.pose_par(bot, c.sur) then return false, S("ce n'est pas à toi") end
		if not c.depart or not amebots.machines.catalogue.meme(la.name, c.depart.nom)
				or la.param2 ~= c.depart.param2 then
			local prevu = c.depart or {}
			core.log("action", ("[amebots] %s : câble en %s, départ %s : %s %d au lieu de %s %s"):format(bot,
				core.pos_to_string(c.pos), core.pos_to_string(c.sur), la.name, la.param2, tostring(prevu.nom),
				tostring(prevu.param2)))
			return false, S("le bout d'où part ce câble n'est pas celui du plan")
		end
	elseif (core.registered_nodes[la.name] or {})._steel_rope_node ~= c.nom then
		return false, S("aucun câble ne passe là (@1)", la.name)
	end
	local ok, entree = amebots.garde.verifier(bot, op, c.pos, objet, c.nom)
	if not ok then return false, entree end
	local inv, avant = inventaire.get(bot), inventaire.photo(bot)
	local autour = amebots.sentinelle.avant_cable(c.sur or c.pos)
	local reste = core.registered_items[objet].on_place(inv:get_stack("main", case),
		inventaire.faux_joueur(bot, c.vers or position_du_bot(bot), direction(bot, c.pos), case),
		{ type = "node", under = c.sur or c.pos, above = c.face or { x = c.pos.x, y = c.pos.y + 1, z = c.pos.z } })
	if reste then inv:set_stack("main", case, reste) end
	amebots.annulation.completer(bot, entree, inventaire.pris(bot, avant))
	local change = amebots.sentinelle.apres_action(bot, op, c.pos, entree.ancien, c.nom)
	inventaire.sauver(bot)
	if not amebots.sentinelle.apres_cable(bot, autour, c.pos) then return false, S("le câble a changé une autre case") end
	if not change then return false, S("rien n'a été posé") end
	if c.param2 and core.get_node(c.pos).param2 ~= c.param2 then return false, S("le câble est posé de travers") end
	return true
end

-- Pose le nœud `noeud`, orienté, en prenant `objet` dans le sac (J10) : un rail d'advtrains, que son objet choisirait
-- lui-même. Même chemin du moteur que pour un joueur : protection, callbacks des mods, sentinelle. Le nœud est celui du
-- plan, jamais un nom venu du modèle. Renvoie true | false, raison.
function M.poser_noeud(bot, pos, objet, noeud, param2)
	pos = vector.round(pos)
	local case, raison = a_portee(bot, pos, objet)
	if not case then return false, raison end
	local ok, entree = amebots.garde.verifier(bot, "placer", pos, objet, noeud)
	if not ok then return false, entree end
	local inv, avant = inventaire.get(bot), inventaire.photo(bot)
	core.item_place_node(ItemStack(noeud), inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), case),
		{ type = "node", under = pos, above = pos }, param2)
	if core.get_node(pos).name == noeud then
		local pile = inv:get_stack("main", case)
		pile:take_item()
		inv:set_stack("main", case, pile)
	end
	amebots.annulation.completer(bot, entree, inventaire.pris(bot, avant))
	local change = amebots.sentinelle.apres_action(bot, "placer", pos, entree.ancien, noeud)
	inventaire.sauver(bot)
	if not change or core.get_node(pos).name ~= noeud then return false, S("rien n'a été posé") end
	return true
end

-- Case du sac où est une houe, ou nil.
function M.houe(bot)
	for i, pile in ipairs(inventaire.get(bot):get_list("main")) do
		if core.get_item_group(pile:get_name(), "hoe") > 0 then return i end
	end
end

-- Remplit le seau vide de la case `case` à la source pos (J7b) : le vrai on_use du seau. Renvoie true | false, raison.
function M.puiser(bot, pos, case)
	local ok, entree = amebots.garde.verifier(bot, "puiser", pos)
	if not ok then return false, entree end
	local inv = inventaire.get(bot)
	local pile, avant = inv:get_stack("main", case), inventaire.photo(bot)
	local rendu = core.registered_items[pile:get_name()].on_use(pile,
		inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), case),
		{ type = "node", under = pos, above = pos })
	if rendu then inv:set_stack("main", case, rendu) end
	amebots.annulation.completer(bot, entree, inventaire.depuis_photo(bot, avant))
	amebots.sentinelle.apres_action(bot, "puiser", pos, entree.ancien, "air")
	inventaire.sauver(bot)
	if not inventaire.case_de(bot, "bucket:bucket_water") then return false, S("le seau est resté vide") end
	return true
end

-- Laboure le bloc de terre pos avec la houe du sac (J7b) : le vrai on_use de l'objet, qui l'use. Renvoie true | false,
-- raison.
function M.labourer(bot, pos)
	pos = vector.round(pos)
	local loin = hors_de_portee(bot, pos)
	if loin then
		amebots.disjoncteur.refus(bot, "leger", loin)
		return false, loin
	end
	local inv, case = inventaire.get(bot), M.houe(bot)
	if not case then return false, S("il te faut une binette") end
	local ok, entree = amebots.garde.verifier(bot, "labourer", pos)
	if not ok then return false, entree end
	local pile = inv:get_stack("main", case)
	local def = core.registered_items[pile:get_name()]
	local terre = core.registered_nodes[entree.ancien.name].soil.dry
	local reste = def.on_use(pile, inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), case),
		{ type = "node", under = pos, above = { x = pos.x, y = pos.y + 1, z = pos.z } })
	if reste then inv:set_stack("main", case, reste) end
	amebots.annulation.completer(bot, entree)
	local change = amebots.sentinelle.apres_action(bot, "labourer", pos, entree.ancien, terre)
	inventaire.sauver(bot)
	if not change then return false, S("rien n'a été labouré") end
	return true
end

-- Le sac a-t-il la place pour ce que donnera ce nœud ? (sinon le moteur jette le reste par terre : jamais d'objets
-- semés autour d'un chantier ou d'une mine)
local function place_pour(bot, node)
	local inv = inventaire.get(bot)
	for _, objet in ipairs(core.get_node_drops(node, "")) do
		if not inv:room_for_item("main", objet) then return false end
	end
	return true
end

-- Le meilleur outil du sac pour ce nœud (le plus rapide, main nue comprise), d'après les vrais paramètres de
-- minage (core.get_dig_params, usure comprise) : { index, temps } — index : case à tenir en main (une case sans outil
-- pour la main nue). Sinon nil, et un outil qui suffirait (le plus modeste du registre) : le moteur ne vérifie pas
-- l'outil de lui-même (core.node_dig), c'est au Corps de le faire (J7 : un outil trop faible ne casse rien).
function M.meilleur_outil(bot, nom)
	local def = core.registered_nodes[nom]
	if not def then return nil end
	local groupes = def.groups or {}
	local liste = inventaire.get(bot):get_list("main")
	local mieux, libre
	local function essayer(index, tc, usure)
		local dp = tc and core.get_dig_params(groupes, tc, usure or 0)
		if dp and dp.diggable and (not mieux or dp.time < mieux.temps) then mieux = { index = index, temps = dp.time } end
	end
	for i, pile in ipairs(liste) do
		local d = not pile:is_empty() and core.registered_items[pile:get_name()]
		if d and d.tool_capabilities then essayer(i, d.tool_capabilities, pile:get_wear())
		elseif not libre then libre = i end -- main nue : une case vide, ou un objet qui n'est pas un outil
	end
	local main = core.registered_items[""]
	if libre then essayer(libre, main and main.tool_capabilities) end
	if mieux then return mieux end
	local besoin, lent
	local noms = {}
	for n, d in pairs(core.registered_tools or {}) do
		if d.tool_capabilities and (d.groups or {}).not_in_creative_inventory ~= 1 then noms[#noms + 1] = n end
	end
	table.sort(noms)
	for _, n in ipairs(noms) do
		local dp = core.get_dig_params(groupes, core.registered_tools[n].tool_capabilities, 0)
		if dp and dp.diggable and (not lent or dp.time > lent) then besoin, lent = n, dp.time end
	end
	return nil, besoin
end

-- Les blocs de la même plante au-dessus de pos, qui pourraient partir avec elle (garde.verifier_colonne) : une plante
-- qui réagit quand on la coupe, jamais un tronc.
local COLONNE_MAX = 100 -- comme default.dig_up
local function colonne(pos, nom, def)
	local t = {}
	if not def.after_dig_node or (def.groups or {}).tree or not terrain.naturel(def) then return t end
	for y = 1, COLONNE_MAX do
		local p = { x = pos.x, y = pos.y + y, z = pos.z }
		if core.get_node(p).name ~= nom then break end
		t[y] = p
	end
	return t
end

-- Creuse en pos ; ce qui tombe va dans l'inventaire du bot. index (facultatif) : case tenue en main (le bon outil,
-- qui s'use comme pour un joueur). Renvoie true | false, raison, vrai si c'est son sac qui est plein.
function M.creuser(bot, pos, index)
	pos = vector.round(pos)
	local loin = hors_de_portee(bot, pos)
	if loin then
		amebots.disjoncteur.refus(bot, "leger", loin)
		return false, loin
	end
	local node = core.get_node(pos)
	if not place_pour(bot, node) and not (inventaire.alleger(bot) and place_pour(bot, node)) then
		return false, S("ton sac est plein"), true
	end
	local ok, entree_ou_raison = amebots.garde.verifier(bot, "creuser", pos)
	if not ok then return false, entree_ou_raison end
	local entree = entree_ou_raison
	local def = core.registered_nodes[node.name] or {}
	local dessus, non = amebots.garde.verifier_colonne(bot, colonne(pos, node.name, def))
	if not dessus then -- rien n'est coupé : le jeton et l'entrée de ce bloc-ci sont repris
		amebots.sentinelle.apres_action(bot, "creuser", pos, entree.ancien, "air")
		amebots.annulation.oublier(bot, entree)
		return false, non
	end
	local faux = inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), index)
	local creuser, avant = def.on_dig or core.node_dig, inventaire.photo(bot)
	entree.machine = amebots.machines.fiche(pos) ~= nil or nil -- remise par une annulation, elle est de nouveau à lui
	creuser(pos, node, faux)
	amebots.annulation.completer(bot, entree, (inventaire.depuis_photo(bot, avant)))
	amebots.sentinelle.apres_action(bot, "creuser", pos, entree.ancien, "air")
	for _, e in ipairs(dessus) do
		amebots.annulation.completer(bot, e)
		if not amebots.sentinelle.apres_action(bot, "creuser", e.pos, e.ancien, "air") then
			amebots.annulation.oublier(bot, e) -- elle est restée debout
		end
	end
	inventaire.sauver(bot)
	if core.get_node(pos).name == entree.ancien.name then return false, S("rien n'a été creusé") end
	amebots.machines.oublier(pos)
	return true
end

return M
