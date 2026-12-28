-- Santé des bots (docs/SPEC.md §7.6) : pas de faim, des points de vie. Le moteur ne blesse pas une entité comme un
-- joueur : le Corps calcule les dégâts avec des règles proches (chute, nœuds qui blessent, noyade, coups des bêtes).
-- Les coups des joueurs ne font rien. Soin automatique en mangeant ce que le bot porte. À 0 : malaise. Il se relève au
-- dernier endroit sûr, à quelques pas, avec la moitié de ses points de vie, inventaire gardé, rien au sol, puis rentre
-- à la base à pied ; trop de malaises : pause et alerte. La santé ne touche jamais aux soupapes ni aux garde-fous.
local M = { suivi = {} } -- [bot] = { souffle, accu }

local PV_MAX, SOUFFLE_MAX = 20, 10
local MALAISES_FENETRE = 3600
local PRES = 16 -- blocs : au-delà, le dernier endroit sûr est trop loin pour s'y être traîné
-- Aliments sans groupe « eatable » (farming redo le pose ; minetest_game non) : points rendus (core.item_eat).
local ALIMENTS = { ["default:apple"] = 2, ["default:blueberries"] = 2, ["farming:bread"] = 5 }

local function b(bot) return amebots.etat.bot(amebots.e, bot) end

function M.pv(bot) return b(bot).pv or PV_MAX end

function M.soin_de(nom)
	local g = core.get_item_group(nom, "eatable")
	if g > 0 then return g end
	return ALIMENTS[nom]
end

local function malaise(bot)
	local e = b(bot)
	local maintenant = os.time()
	local recents = {}
	for _, t in ipairs(e.malaises or {}) do
		if maintenant - t < MALAISES_FENETRE then recents[#recents + 1] = t end
	end
	recents[#recents + 1] = maintenant
	e.malaises, e.pv = recents, PV_MAX / 2
	local sur, obj = (M.suivi[bot] or {}).sur, amebots.presence.entite.objet(bot)
	M.suivi[bot] = nil
	amebots.deplacement.annuler(bot)
	-- hors de la lave ou de l'eau où il est tombé, pas plus loin
	if sur and obj and vector.distance(sur, obj:get_pos()) <= PRES then
		obj:set_velocity({ x = 0, y = 0, z = 0 })
		obj:set_pos(sur)
	end
	amebots.disjoncteur.incident(bot, "malaise (0 point de vie) : il se relève, et rentre à la base")
	core.after(2, function()
		local place = amebots.presence.place_base(bot)
		if place and amebots.etat.actif(amebots.e, bot) and not amebots.deplacement.en_cours[bot] then
			amebots.deplacement.aller(bot, place, nil)
		end
	end)
	amebots.humeur.evenement(bot, "malaise")
	amebots.relations.malheur(bot) -- les autres, présents, s'inquiètent pour lui, ses amis surtout
	core.log("action", "[amebots] malaise : " .. bot)
	if #recents >= amebots.cfg.malaises_max then
		amebots.etat.pauser(amebots.e, bot, "CONFIANCE", "malaises")
		amebots.presence.geler(bot)
		amebots.disjoncteur.alerter(bot, ("%d malaises en une heure : mis en pause (quelque chose le met en danger)")
			:format(#recents))
	end
	amebots.sauver()
end

function M.blesser(bot, degats, cause)
	if degats <= 0 then return end
	local e = b(bot)
	e.pv = math.max(0, M.pv(bot) - degats)
	core.log("action", ("[amebots] %s blessé (%s) : -%d, %d/%d"):format(bot, cause, degats, e.pv, PV_MAX))
	if e.pv <= 0 then return malaise(bot) end
	amebots.humeur.evenement(bot, "blessure", nil, math.min(2, 0.5 + degats / 5)) -- plus c'est grave, plus il a peur
end

-- Le premier aliment du sac d'un bot, ou nil (ce qu'il porte à un blessé : outil soigner de Sillon, J7b).
function M.repas(bot)
	for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		if M.soin_de(pile:get_name()) then return pile:get_name() end
	end
end

-- `donneur` donne à manger une portion de `nom`, prise dans son sac, à `blesse`.
function M.nourrir(donneur, blesse, nom)
	local inv, i = amebots.actions.inventaire.get(donneur), amebots.actions.inventaire.case_de(donneur, nom)
	local soin = M.soin_de(nom)
	if not i or not soin then return false end
	local pile = inv:get_stack("main", i)
	pile:take_item(1)
	inv:set_stack("main", i, pile)
	amebots.actions.inventaire.sauver(donneur)
	b(blesse).pv = math.min(PV_MAX, M.pv(blesse) + soin)
	core.log("action", ("[amebots] %s soigne %s (%s) : %d/%d"):format(donneur, blesse, nom, b(blesse).pv, PV_MAX))
	local par_nom = amebots.fiches.par_nom
	amebots.humeur.evenement(blesse, "soigne", par_nom[donneur].surnom)
	amebots.humeur.evenement(donneur, "a_soigne", par_nom[blesse].surnom)
	amebots.relations.evenement(blesse, "soin_recu", donneur)
	amebots.relations.evenement(donneur, "soin_donne", blesse)
	return true
end

-- Il mange une portion de `nom`, de son sac (outil `utiliser`). Renvoie ses points de vie.
function M.manger(bot, nom)
	local inv = amebots.actions.inventaire
	inv.get(bot):remove_item("main", nom)
	inv.sauver(bot)
	b(bot).pv = math.min(PV_MAX, M.pv(bot) + M.soin_de(nom))
	return b(bot).pv
end

local PRES_DU_GARDE_MANGER = 6 -- blocs

-- Rien à manger dans le sac, mais il passe près du garde-manger (l'entrepôt des AmeBots) : il y prend une portion.
local function se_servir(bot)
	local obj, p = amebots.presence.entite.objet(bot), amebots.coffre.position()
	if not obj or not p or vector.distance(obj:get_pos(), p) > PRES_DU_GARDE_MANGER then return false end
	local v = amebots.coffre.vivres()[1]
	return v ~= nil and (amebots.coffre.deplacer(bot, p, "prendre", v.nom, 1) or 0) > 0
end

-- Mange ce qu'il porte sous le seuil (amebots_sante_soin). Renvoie true s'il a mangé.
local function manger(bot)
	local inv = amebots.actions.inventaire.get(bot)
	for i, pile in ipairs(inv:get_list("main")) do
		local soin = M.soin_de(pile:get_name())
		if soin then
			pile:take_item(1)
			inv:set_stack("main", i, pile)
			b(bot).pv = math.min(PV_MAX, M.pv(bot) + soin)
			amebots.actions.inventaire.sauver(bot)
			return true
		end
	end
	return false
end

-- Chute : comme pour un joueur, pas de dégât sous 14 blocs/s d'impact, puis 1 point par bloc/s en plus.
function M.impact(bot, vitesse)
	if vitesse > 14 then M.blesser(bot, math.floor(vitesse - 14 + 0.5), "chute") end
end

-- Coup reçu par le corps : un joueur ne fait rien ; une bête ou un monstre blesse (groupe fleshy de son arme).
function M.coup(bot, frappeur, temps, outil)
	if not frappeur or core.is_player(frappeur) then return end
	local caps = outil or {}
	local fleshy = (caps.damage_groups or {}).fleshy or 1
	local plein = caps.full_punch_interval or 1
	M.blesser(bot, math.floor(fleshy * math.min(1, (temps or plein) / plein) + 0.5), "coup")
end

-- Appelé toutes les 0,5 s par boucle.lua pour chaque bot présent qui a un corps.
function M.pas(bot, obj, dt)
	local s = M.suivi[bot] or { souffle = SOUFFLE_MAX, accu = 0 }
	M.suivi[bot] = s
	local pos = obj:get_pos()
	local pieds = core.registered_nodes[core.get_node(amebots.presence.entite.noeud(pos)).name] or {}
	local tete = core.registered_nodes[core.get_node(vector.round({ x = pos.x, y = pos.y + 1.5, z = pos.z })).name]
		or {}
	-- Nœuds qui blessent (lave, feu, cactus…) : dégâts par seconde.
	local dps = math.max(pieds.damage_per_second or 0, tete.damage_per_second or 0)
	if dps == 0 and (pieds.liquidtype or "none") == "none" and (tete.drowning or 0) == 0
			and (core.registered_nodes[core.get_node({ x = pos.x, y = pos.y - 1, z = pos.z }).name] or {}).walkable then
		s.sur = pos
	end
	if dps > 0 then
		s.accu = s.accu + dps * dt
		if s.accu >= 1 then
			M.blesser(bot, math.floor(s.accu), "brûlure")
			s.accu = s.accu - math.floor(s.accu)
		end
	end
	-- Noyade : la tête dans un nœud qui noie ; 1 point toutes les 2 secondes une fois le souffle épuisé.
	if (tete.drowning or 0) > 0 then
		s.souffle = s.souffle - dt
		if s.souffle <= -2 then
			s.souffle = 0
			M.blesser(bot, tete.drowning, "noyade")
		end
	else
		s.souffle = SOUFFLE_MAX
	end
	if M.pv(bot) < amebots.cfg.sante_soin and not manger(bot) then
		if amebots.etat.actif(amebots.e, bot) and se_servir(bot) then manger(bot) end
	end
end

return M
