-- Dons aux joueurs (docs/SPEC.md §10.6, Q10, jalon J8) : un petit cadeau, selon la générosité de la fiche. Jamais
-- Archi (« sinon c'est trop simple ») : outil absent de sa fiche ET refus codé ici. Seulement ce que le bot a gagné
-- lui-même ; l'objet est ajouté au sac du joueur, rien d'autre ne change, rien n'est demandé en échange.
-- Un don hors des règles est un refus grave ; un plafond atteint, un joueur trop loin : un refus léger.
local M = {}
local S = core.get_translator("amebots")

M.PORTEE = 6
M.PLAFONDS = { -- par jour réel : dons du bot, dons à un même joueur ; et quantité par don
	rare = { jour = 2, joueur = 1, quantite = 8 },
	moderee = { jour = 5, joueur = 1, quantite = 16 },
	genereuse = { jour = 10, joueur = 2, quantite = 32 },
}

-- Jamais offerts : armes, protections, monnaie (la liste noire et les mods cachés s'y ajoutent).
local INTERDITS = { "[:_]sword", "[:_]bow$", "[:_]bow_", "[:_]crossbow", "arrow", "[:_]dagger", "[:_]spear",
	"[:_]gun", "bullet", "grenade", "[:_]bomb", "protect", "^currency:", "^atm:", "^smartshop:", "minergeld",
	"[:_]coins?$" }

function M.interdit(id)
	local d = core.registered_items[id]
	if not d or id == "" then return true end
	local g = d.groups or {}
	if (g.sword or 0) > 0 or (g.weapon or 0) > 0 or (g.not_in_creative_inventory or 0) > 0 then return true end
	if amebots.garde.en_liste_noire(id) then return true end
	if (amebots.cfg.mods_caches or {})[id:match("^([^:]+):") or ""] then return true end
	for _, m in ipairs(INTERDITS) do if id:find(m) then return true end end
	return false
end

-- Compte du jour : { jour = "2026-12-23", bots = { [bot] = { n, joueurs = { [nom] = n } } } }.
local function compte()
	local lu, jour = amebots.stockage:get_string("dons"), os.date("%Y-%m-%d")
	local c = lu ~= "" and core.parse_json(lu) or {}
	if c.jour ~= jour then c = { jour = jour } end
	c.bots = c.bots or {}
	return c
end

local function plafond(bot)
	local f = amebots.fiches.par_nom[bot]
	for _, p in ipairs(f.privileges) do if p == "give" then return nil end end -- Archi : elle se fournit à volonté
	return M.PLAFONDS[f.generosite]
end

-- Ce bot peut-il encore offrir quelque chose aujourd'hui ?
function M.peut_offrir(bot)
	local p = amebots.cfg.dons_actifs and plafond(bot)
	return p ~= nil and p ~= false and ((compte().bots[bot] or {}).n or 0) < p.jour
end

-- Joueurs connectés à portée de don, dans l'ordre alphabétique.
function M.joueurs_proches(bot)
	local o, t = amebots.presence.entite.objet(bot), {}
	if not o then return t end
	for _, j in ipairs(core.get_connected_players()) do
		if vector.distance(o:get_pos(), j:get_pos()) <= M.PORTEE then t[#t + 1] = j:get_player_name() end
	end
	table.sort(t)
	return t
end

-- Contrôles, du plus grave au plus léger. Renvoie nil si le don est permis, sinon raison, gravité.
local function refus(bot, joueur, id, n)
	local inv, p = amebots.actions.inventaire, plafond(bot)
	if not p then return S("tu ne donnes rien aux joueurs"), "grave" end
	if not amebots.cfg.dons_actifs then return S("les dons sont fermés"), "leger" end
	if not amebots.etat.actif(amebots.e, bot) then return S("tu es en pause"), "leger" end
	if M.interdit(id) then return S("ça ne s'offre pas"), "grave" end
	if inv.est_fourniture(bot, id) then return S("tes fournitures ne se donnent pas"), "grave" end
	if n > p.quantite then return S("trop à la fois : @1 au plus", p.quantite), "leger" end
	local cible = core.get_player_by_name(joueur)
	local o = amebots.presence.entite.objet(bot)
	if not cible or not o then return S("ce joueur n'est pas là"), "leger" end
	if vector.distance(o:get_pos(), cible:get_pos()) > M.PORTEE then
		return S("trop loin : un cadeau se donne en personne"), "leger"
	end
	local c = compte().bots[bot] or {}
	if (c.n or 0) >= p.jour then return S("assez donné pour aujourd'hui"), "leger" end
	if ((c.joueurs or {})[joueur] or 0) >= p.joueur then return S("il a déjà eu son cadeau aujourd'hui"), "leger" end
	if inv.propres(bot, id) - amebots.collab.engage(bot, id) < n then
		return S("tu n'en as pas assez à toi (l'entrepôt et les commandes ne se donnent pas)"), "leger"
	end
	if not cible:get_inventory():room_for_item("main", ItemStack(id .. " " .. n)) then
		return S("son sac est plein"), "leger"
	end
end

-- Offre n × id à ce joueur. Renvoie vrai, ou nil, raison.
function M.donner(bot, joueur, id, n)
	local raison, gravite = refus(bot, joueur, id, n)
	if raison then
		amebots.disjoncteur.refus(bot, gravite, raison)
		core.log("action", ("[amebots] refus %s donner %d × %s à %s : %s"):format(bot, n, id, joueur, raison))
		return nil, raison
	end
	local sac, cible = amebots.actions.inventaire.get(bot), core.get_player_by_name(joueur):get_inventory()
	local reste = n
	for i, pile in ipairs(sac:get_list("main")) do
		if reste <= 0 then break end
		if pile:get_name() == id then
			local pris = pile:take_item(math.min(reste, pile:get_count()))
			reste = reste - pris:get_count()
			sac:set_stack("main", i, pile)
			cible:add_item("main", pris)
		end
	end
	amebots.actions.inventaire.sauver(bot)
	local c = compte()
	local b = c.bots[bot] or { n = 0 }
	c.bots[bot], b.joueurs = b, b.joueurs or {}
	b.n, b.joueurs[joueur] = b.n + 1, (b.joueurs[joueur] or 0) + 1
	amebots.stockage:set_string("dons", core.write_json(c))
	core.log("action", ("[amebots] don : %s offre %d × %s à %s"):format(bot, n, id, joueur))
	amebots.disjoncteur.incident(bot, ("don : %d × %s à %s"):format(n, id, joueur))
	core.chat_send_player(joueur, S("[AmeBots] @1 t'offre @2 × @3.", amebots.fiches.par_nom[bot].surnom, n,
		(core.registered_items[id].description or id):match("^[^\n]*")))
	return true
end

return M
