-- Santé des bots (docs/SPEC.md §7.6) : pas de faim, des points de vie. Le moteur ne blesse pas une entité comme un
-- joueur : le Corps calcule les dégâts avec des règles proches (chute, nœuds qui blessent, noyade, coups des bêtes).
-- Les coups des joueurs ne font rien. Soin automatique en mangeant ce que le bot porte. À 0 : malaise (réveil à la
-- base avec la moitié de ses points de vie, inventaire gardé, rien au sol) ; trop de malaises : pause et alerte.
-- La santé ne touche jamais aux soupapes ni aux garde-fous.
local M = { suivi = {} } -- [bot] = { souffle, accu }

local PV_MAX, SOUFFLE_MAX = 20, 10
local MALAISES_FENETRE = 3600
-- Aliments sans groupe « eatable » (farming redo le pose ; minetest_game non) : points rendus (core.item_eat).
local ALIMENTS = { ["default:apple"] = 2, ["default:blueberries"] = 2, ["farming:bread"] = 5 }

local function b(bot) return amebots.etat.bot(amebots.e, bot) end

function M.pv(bot) return b(bot).pv or PV_MAX end

local function soin_de(nom)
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
	M.suivi[bot] = nil
	amebots.deplacement.annuler(bot)
	amebots.presence.retour_base(bot)
	amebots.disjoncteur.incident(bot, "malaise (0 point de vie) : réveil à la base")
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
	if e.pv <= 0 then malaise(bot) end
end

-- Mange ce qu'il porte sous le seuil (amebots_sante_soin). Renvoie true s'il a mangé.
local function manger(bot)
	local inv = amebots.actions.inventaire.get(bot)
	for i, pile in ipairs(inv:get_list("main")) do
		local soin = soin_de(pile:get_name())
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
	if M.pv(bot) < amebots.cfg.sante_soin then manger(bot) end
end

return M
