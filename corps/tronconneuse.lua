-- La tronçonneuse de technic (docs/SPEC.md §7.9 ; demande de l'administratrice, 2026-12-23). Vérifié dans son code
-- (technic/tools/chainsaw.lua) : un seul geste prend tout ce qui se touche, troncs, feuilles et fruits, écrit la carte
-- d'un bloc (VoxelManip) sans prévenir les autres mods, et jette le bois par terre autour du pied. Donc, comme pour
-- le tunnelier : tout est calculé AVANT (plans/bois.lua, M.coupe), chaque bloc passe par garde.lua, un seul refus
-- annule la coupe ; la sentinelle compare la carte avant et après. Le bot ramasse aussitôt son bois.
-- Elle marche à l'électricité : à plat, elle ne coupe rien. La fabriquer et la recharger demande des machines (J9).
local bois = dofile(amebots.modpath .. "/plans/bois.lua")

local M = { ID = "technic:chainsaw" }
local S = core.get_translator("amebots")

-- Au-delà, les arbres se touchent : ce serait toute la forêt ; et la coupe ne tiendrait plus dans un pas du serveur
-- (mesuré le 2026-12-23 : 46 ms pour le mod seul, plus 0,15 ms par bloc pour nos contrôles).
local BLOCS_MAX = 250
local PAR_PAS = 10      -- blocs vérifiés à chaque pas du serveur
local RAMASSER = 9      -- le bois tombe à 3 blocs du pied au plus

-- Ce qu'elle coupe sans que ce soit un arbre (même liste que le mod).
local AUSSI = { ["default:acacia_bush_stem"] = true, ["default:bush_stem"] = true, ["default:pine_bush_stem"] = true,
	["default:cactus"] = true, ["default:papyrus"] = true, ["ethereal:bamboo"] = true,
	["df_trees:blood_thorn_spike"] = true, ["df_trees:blood_thorn_spike_dead"] = true,
	["df_trees:tunnel_tube_fruiting_body"] = true }

function M.cout(nom)
	local g = (core.registered_nodes[nom] or {}).groups or {}
	if not AUSSI[nom] and (g.tree or 0) <= 0 and (g.leaves or 0) <= 0 and (g.leafdecay_drop or 0) <= 0 then return nil end
	return math.max(4, (g.choppy or 0) * 14, (g.snappy or 0) * 2)
end

function M.case(bot) return amebots.actions.inventaire.case_de(bot, M.ID) end

function M.charge(bot)
	local i = M.case(bot)
	return i and amebots.actions.inventaire.get(bot):get_stack("main", i):get_meta():get_int("technic:charge") or 0
end

local function lire(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	if n then return n.name, n.param2 end
end

-- Ce que donnerait la coupe de cet arbre. poses : blocs posés par un bot. Renvoie la coupe (avec `arbres` : les pieds),
-- ou nil, raison.
function M.prevoir(bot, arbre, poses)
	local sure = core.settings:get_bool("technic_safe_chainsaw") ~= false
	local c = bois.coupe(arbre.base, lire, M.cout, sure, BLOCS_MAX)
	if not c then return nil, S("les branches se touchent : elle prendrait toute la forêt") end
	if not c.naturel then return nil, S("il y a là des blocs posés à la main") end
	local troncs, pris = {}, {}
	for _, p in ipairs(c.positions) do
		pris[bois.cle(p.x, p.y, p.z)] = true
		if poses[bois.cle(p.x, p.y, p.z)] then return nil, S("il y a là des blocs posés à la main") end
		if core.get_item_group(core.get_node(p).name, "tree") > 0 then troncs[#troncs + 1] = p end
	end
	-- sa sécurité prend un tronc orienté pour une poutre ; or le jeu oriente au hasard certains arbres sauvages
	for _, p in ipairs(arbre.troncs) do
		if not pris[bois.cle(p.x, p.y, p.z)] then
			return nil, S("la sécurité de la tronçonneuse bloque sur cet arbre : à la hache, peut-être")
		end
	end
	if c.cout > M.charge(bot) then return nil, S("ta tronçonneuse est à plat, ou presque") end
	c.arbres = {}
	for _, g in ipairs(bois.groupes(troncs)) do c.arbres[#c.arbres + 1] = bois.pied(g) end
	return c
end

local function au_sol(pos)
	local t = {}
	for _, o in ipairs(core.get_objects_inside_radius(pos, RAMASSER)) do
		local e = o:get_luaentity()
		if e and e.name == "__builtin:item" then t[o] = e end
	end
	return t
end

-- Le bois que SA coupe vient de faire tomber (rien d'autre) ; ce qui ne tient pas dans le sac reste par terre.
local function ramasser(bot, t, pos, avant)
	local inv = amebots.actions.inventaire
	for o, e in pairs(au_sol(pos)) do
		if not avant[o] then
			local pile = ItemStack(e.itemstring)
			local nom, n = pile:get_name(), pile:get_count()
			local reste = inv.get(bot):add_item("main", pile)
			local pris = n - reste:get_count()
			if core.get_item_group(nom, "tree") > 0 and pris > 0 then
				t.troncs = t.troncs or {}
				t.troncs[nom] = (t.troncs[nom] or 0) + pris
			end
			if reste:is_empty() then o:remove() else e:set_item(reste) end
		end
	end
	inv.sauver(bot)
end

-- Étape d'une tâche ; e : { pos (le pied), depuis, coupe }.
function M.etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p, garde = o:get_pos(), amebots.garde
	if math.abs(p.x - e.depuis.x) > 0.8 or math.abs(p.z - e.depuis.z) > 0.8 then return "approcher" end
	local positions = e.coupe.positions
	-- tout vérifier, quelques blocs à la fois ; le moindre refus arrête tout avant le premier effet
	e.vus = e.vus or 0
	if e.vus < #positions then
		local ok, raison = garde.verifier_coupe(bot, positions, e.vus + 1, math.min(#positions, e.vus + PAR_PAS))
		if not ok then return "arret", raison end
		e.vus = e.vus + PAR_PAS
		return "patienter"
	end
	local i = M.case(bot)
	if not i or M.charge(bot) < e.coupe.cout then return "arret", S("ta tronçonneuse est à plat, ou presque") end
	if not amebots.taches.quota(bot, #positions) then return "arret", S("assez creusé pour cette heure") end
	local entrees, raison = garde.autoriser_coupe(bot, positions)
	if not entrees then return "arret", raison end
	local photo = amebots.sentinelle.avant_coupe(bot, positions)
	if not photo then return "arret", S("coupe refusée par la sentinelle") end
	local inv, avant = amebots.actions.inventaire, au_sol(e.pos)
	local photo_sac = inv.photo(bot)
	local pile = inv.get(bot):get_stack("main", i)
	local ok, rendu = pcall(core.registered_items[M.ID].on_use, pile, inv.faux_joueur(bot, p, nil, i),
		{ type = "node", under = e.pos, above = { x = e.pos.x, y = e.pos.y + 1, z = e.pos.z } })
	local coupe = ok and core.get_node(e.pos).name == "air"
	if ok and rendu then inv.get(bot):set_stack("main", i, rendu) end
	for _, en in ipairs(entrees) do
		if coupe then amebots.annulation.completer(bot, en) else amebots.annulation.oublier(bot, en) end
	end
	ramasser(bot, t, e.pos, avant)
	if coupe and entrees[1] then -- tout le bois de la coupe, noté sur son premier bloc
		amebots.annulation.completer(bot, entrees[1], (inv.depuis_photo(bot, photo_sac)))
	end
	if not amebots.sentinelle.apres_coupe(bot, photo, coupe) then
		return "arret", S("la coupe n'a pas été celle prévue")
	end
	if not coupe then
		if not ok then core.log("error", "[amebots] tronçonneuse : " .. tostring(rendu)) end
		return "arret", S("la tronçonneuse refuse de couper ici")
	end
	t.abattus = (t.abattus or 0) + #e.coupe.arbres
	core.log("action", ("[amebots] %s : tronçonneuse, %d bloc(s), %d arbre(s) en %s"):format(bot, #positions,
		#e.coupe.arbres, core.pos_to_string(e.pos)))
	return "suivante"
end

return M
