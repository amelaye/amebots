-- Actions élémentaires du Corps sur le monde : placer, creuser. UNIQUEMENT via garde.lua (CLAUDE.md §3.4), avec le
-- faux joueur du bot et le vrai chemin du moteur (on_place de l'objet, on_dig du nœud) : protection, propriétaire,
-- ramassage des objets et callbacks des mods fonctionnent comme pour un joueur. Le journal d'annulation est complété
-- après l'effet, et la sentinelle vérifie le résultat.
local inventaire = dofile(amebots.modpath .. "/corps/inventaire.lua")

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

-- Pose `objet` (pris dans l'inventaire du bot) en pos. param2 (facultatif) : orientation exacte d'un nœud orientable
-- (escaliers, dalles, vitres d'un plan) — posé alors par core.item_place_node, qui appelle les mêmes callbacks que la
-- pose d'un joueur ; une porte garde sa propre pose (deux nœuds, orientée d'après le regard du bot).
-- Renvoie true | false, raison.
function M.placer(bot, pos, objet, param2)
	pos = vector.round(pos)
	local loin = hors_de_portee(bot, pos)
	if loin then
		amebots.disjoncteur.refus(bot, "leger", loin)
		return false, loin
	end
	local case = inventaire.case_de(bot, objet)
	if not case then return false, S("tu n'as pas de @1", objet) end
	local ok, entree_ou_raison = amebots.garde.verifier(bot, "placer", pos, objet)
	if not ok then return false, entree_ou_raison end
	local entree = entree_ou_raison
	local faux = inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), case)
	local inv = inventaire.get(bot)
	local pile = inv:get_stack("main", case)
	local def = core.registered_items[objet]
	local pointe = { type = "node", under = pos, above = pos }
	local oriente = param2 and (def.paramtype2 == "facedir" or def.paramtype2 == "4dir"
		or def.paramtype2 == "wallmounted") and core.get_item_group(objet, "door") == 0
	local reste
	if oriente then
		reste = core.item_place_node(pile, faux, pointe, param2)
	else
		reste = (def.on_place or core.item_place)(pile, faux, pointe)
	end
	if reste then inv:set_stack("main", case, reste) end
	amebots.annulation.completer(bot, entree)
	local change = amebots.sentinelle.apres_action(bot, "placer", pos, entree.ancien, objet)
	inventaire.sauver(bot)
	if core.get_node(pos).name == entree.ancien.name and not change then return false, S("rien n'a été posé") end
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

-- Creuse en pos ; ce qui tombe va dans l'inventaire du bot. Renvoie true | false, raison.
function M.creuser(bot, pos)
	pos = vector.round(pos)
	local loin = hors_de_portee(bot, pos)
	if loin then
		amebots.disjoncteur.refus(bot, "leger", loin)
		return false, loin
	end
	local node = core.get_node(pos)
	if not place_pour(bot, node) then return false, S("ton sac est plein") end
	local ok, entree_ou_raison = amebots.garde.verifier(bot, "creuser", pos)
	if not ok then return false, entree_ou_raison end
	local entree = entree_ou_raison
	local def = core.registered_nodes[node.name] or {}
	local faux = inventaire.faux_joueur(bot, position_du_bot(bot), direction(bot, pos), 1)
	local creuser = def.on_dig or core.node_dig
	creuser(pos, node, faux)
	amebots.annulation.completer(bot, entree)
	amebots.sentinelle.apres_action(bot, "creuser", pos, entree.ancien, "air")
	inventaire.sauver(bot)
	if core.get_node(pos).name == entree.ancien.name then return false, S("rien n'a été creusé") end
	return true
end

return M
