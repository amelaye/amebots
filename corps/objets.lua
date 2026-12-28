-- Objets portés et objets utilisés (docs/SPEC.md §3.8 ; jalon J9b) : outils `equiper` et `utiliser`. Le Corps ne
-- reproduit que des effets lus dans le code de leur mod, et sûrs ; tout autre objet ne fait rien. Jamais un changement
-- de privilège : l'effet « vol » de goops_rings (rings/effects.lua, activation.lua) accorde `fly` au compte, et son
-- rafraîchissement l'oublierait sur un joueur absent. Ici, le bot vole le temps que durerait l'effet (mêmes réglages :
-- rings_dur, rings_cooldown), et son compte n'est pas touché. À l'heure dite, il retombe.
-- Ce qu'il porte : état du bot (`porte`, sauvegardé) ; le vol en cours reste en mémoire.
local M = {}
local S = core.get_translator("amebots")

local ACTIVATION = "goops_rings:activation_ring"
local vols = {} -- [bot] = { fin, pret } (secondes)

local maintenant = amebots.aides.maintenant
local function etat(bot) return amebots.etat.bot(amebots.e, bot) end

function M.portes(bot) return etat(bot).porte or {} end

-- La pièce d'armure (3d_armor) : « armor_ring », « armor_head »… ; nil si l'objet ne se porte pas.
local function element(objet)
	local t = {}
	for g, n in pairs((core.registered_items[objet] or {}).groups or {}) do
		if n > 0 and g:find("^armor_") and g ~= "armor_heal" and g ~= "armor_use" and g ~= "armor_fire"
				and g ~= "armor_water" and g ~= "armor_feather" then
			t[#t + 1] = g
		end
	end
	table.sort(t)
	return t[1]
end

-- Remet au sac un objet porté, avec son usure ; faux s'il n'y a pas la place.
local function rendre(bot, x)
	local inv = amebots.actions.inventaire
	local pile = ItemStack(x.pile or x.objet)
	if not inv.get(bot):room_for_item("main", pile) then return false end
	inv.get(bot):add_item("main", pile)
	if x.commun then inv.noter_commun(bot, x.objet, 1) end
	return true
end

-- Porte un objet de son sac ; il rend celui qu'il portait à la même place. Renvoie vrai, ou nil, raison.
function M.equiper(bot, objet)
	local place = element(objet)
	if not place then return nil, S("ça ne se porte pas") end
	local inv, porte = amebots.actions.inventaire, M.portes(bot)
	local case = inv.case_de(bot, objet)
	if not case then return nil, S("tu n'as pas de @1", objet) end
	local commun = inv.propres(bot, objet) < 1
	local reste = inv.get(bot):get_stack("main", case)
	local pris = reste:take_item(1) -- cet objet-là, usé comme il est : le rendre neuf serait une réparation gratuite
	inv.get(bot):set_stack("main", case, reste)
	for i, x in ipairs(porte) do
		if element(x.objet) == place then
			if not rendre(bot, x) then -- pas la place pour l'ancien : rien ne change
				inv.get(bot):add_item("main", pris)
				return nil, S("ton sac est plein")
			end
			table.remove(porte, i)
			break
		end
	end
	porte[#porte + 1] = { objet = objet, pile = pris:to_string(), commun = commun or nil }
	etat(bot).porte = porte
	inv.sauver(bot)
	amebots.sauver()
	core.log("action", ("[amebots] %s porte %s"):format(bot, objet))
	return true
end

function M.enlever(bot, objet)
	for i, x in ipairs(M.portes(bot)) do
		if x.objet == objet then
			if not rendre(bot, x) then return nil, S("ton sac est plein") end
			table.remove(M.portes(bot), i)
			amebots.actions.inventaire.sauver(bot)
			amebots.sauver()
			return true
		end
	end
	return nil, S("tu ne portes pas ça")
end

-- Vol -----------------------------------------------------------------------------------------------------------------
local function reglage(nom) return tonumber(core.settings:get(nom)) or 15 end

-- Durée de vol que lui donnerait ce qu'il porte, ou nil ; et vrai s'il porte un objet du même genre, sans cet effet.
local function duree_de_vol(bot)
	local mod, autre = rawget(_G, "rings"), nil
	local vol = mod and mod.effects and mod.effects.fly
	for _, x in ipairs(vol and M.portes(bot) or {}) do
		local niveau = core.get_item_group(x.objet, "armor_ring")
		if niveau > 0 and core.get_item_group(x.objet, "goops_fx") == vol.id then
			return reglage("rings_dur") * 2 ^ (niveau - 1)
		end
		autre = autre or niveau > 0
	end
	return nil, autre
end

-- Combien de secondes il tient encore en l'air sans privilège, ou nil.
function M.vole(bot)
	local v = vols[bot]
	local reste = v and v.fin - maintenant() or 0
	return reste > 0 and reste or nil
end

local function activer(bot)
	local duree, autre = duree_de_vol(bot)
	if not duree then
		return nil, autre and S("cet objet ne te fait rien") or S("rien ne se passe : tu ne portes rien qui aille avec")
	end
	if core.get_player_privs(bot).fly then return nil, S("cet objet ne te fait rien") end
	local v, t = vols[bot], maintenant()
	if v and t < v.fin then return nil, S("il fait déjà effet : encore @1 s", math.ceil(v.fin - t)) end
	if v and t < v.pret then return nil, S("il se repose : réessaie dans @1 s", math.ceil(v.pret - t)) end
	vols[bot] = { fin = t + duree, pret = t + duree + reglage("rings_cooldown") }
	core.log("action", ("[amebots] %s vole pour %d s (effet reproduit, privilèges inchangés)"):format(bot, duree))
	return ("tu deviens léger : tu tiens en l'air, pour %d secondes"):format(duree)
end

-- Se sert d'un objet de son sac. Renvoie ce qui s'est passé, ou nil, raison.
function M.utiliser(bot, objet)
	if objet == ACTIVATION then
		local dit, raison = activer(bot)
		if dit then amebots.carnet.apprendre(bot, objet) end
		return dit, raison
	end
	if amebots.sante.soin_de(objet) then
		if amebots.sante.pv(bot) >= 20 then return nil, S("tu n'as pas mal : garde-le pour plus tard") end
		return ("tu manges : %d/20 de santé"):format(amebots.sante.manger(bot, objet))
	end
	-- dire comment on s'en sert (vrai Ollama, J11 : Pioche « utilisait » ses torches)
	if core.get_item_group(objet, "torch") > 0 then
		return nil, S("une torche se pose, là où il fait sombre : eclairer")
	end
	if core.registered_nodes[objet] then return nil, S("ça se pose, ça ne s'utilise pas") end
	return nil, S("cet objet ne te fait rien")
end

-- Au travail, trop bas pour ce qu'il a à faire : celui qui a compris recommence de lui-même. Renvoie vrai s'il tient en
-- l'air, "attendre" si cela revient bientôt, ou nil.
function M.reprendre_vol(bot)
	if M.vole(bot) then return true end
	if not amebots.carnet.sait(bot, ACTIVATION) or not amebots.actions.inventaire.case_de(bot, ACTIVATION)
			or not duree_de_vol(bot) then
		return nil
	end
	return activer(bot) and true or "attendre"
end

-- Toutes les 0,5 s (boucle.lua) : l'effet est fini, il retombe où qu'il soit.
function M.pas()
	for bot, v in pairs(vols) do
		if not v.fini and maintenant() >= v.fin then
			v.fini = true
			amebots.deplacement.retomber(bot)
		end
	end
end

return M
