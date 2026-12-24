-- Archi, cheffe de chantier (docs/OUTILS.md §5.10, docs/SPEC.md §7.10) : donner le ton d'un quartier, en faire le tour,
-- et faire faire ou reprendre un travail à un collègue. La charte vit dans charte.lua, les ordres sont des commandes de
-- travaux (collab.lua) acceptées d'office : chacun travaille avec ses outils, dans ses zones, sous garde.lua.
local communs = dofile(amebots.modpath .. "/outils/communs.lua")
local M = {}
local ORDRES_HEURE, ORDRES_BOT = 6, 2 -- diriger n'est pas houspiller

local conception
function M.init(c) conception = c return M end

local function refus(r) return { ok = false, resume = core.get_translated_string("fr", r or ""), duree = "instant" } end
local function fait(r) return { ok = true, resume = r, duree = "instant" } end

local EQUIPE = {}
for _, f in ipairs(amebots.fiches.liste) do EQUIPE[#EQUIPE + 1] = f.surnom end
local PARTAGES = { "abords", "toits", "complet" }

local function donner_le_ton(bot, args)
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return refus(raison) end
	lieu = vector.round(lieu)
	if not amebots.presence.dans_territoire(lieu) then return refus("hors du territoire des AmeBots") end
	local ambiance = conception.ambiance(bot, args.ambiance)
	if not ambiance then
		return refus("tu ne connais pas cette ambiance : creer_style d'abord, ou une de ton carnet")
	end
	local nom = amebots.carnet.propre(args.nom, 24)
	if nom == "" then return refus("il faut un nom au quartier") end
	local partage = args.partage or "abords"
	local c, non = amebots.charte.poser({ nom = nom, x = lieu.x, z = lieu.z, rayon = math.floor(args.rayon),
		ambiance = ambiance, partage = partage, intention = amebots.carnet.propre(args.intention or "", 120), bot = bot,
		materiaux = amebots.charte.extraire(conception.palette_de(bot, ambiance), partage), t = os.time() })
	if not c then return refus(non) end
	return fait(("charte n° %d : %s. Elle s'applique à tes bâtiments et à ceux des autres"):format(c.id,
		amebots.charte.dire(c)))
end

-- Ce que chacun bâtit dans un quartier : zones des collègues, ce qui jure, travaux en cours, derniers ouvrages vus.
local function faire_le_tour(bot, args)
	local lieu, raison = communs.lieu(bot, args.lieu or "ici")
	if not lieu then return refus(raison) end
	local charte = amebots.charte
	local c = charte.ici(lieu)
	if not c then return refus("pas de charte ici : donner_le_ton d'abord") end
	local ids, t = {}, {}
	for _, z in pairs(amebots.zones.zones()) do
		local centre = { x = (z.p1.x + z.p2.x) / 2, z = (z.p1.z + z.p2.z) / 2 }
		if z.bot ~= bot and z.type ~= "base" and z.type ~= "mine" and charte.dedans(c, centre) then ids[#ids + 1] = z end
	end
	table.sort(ids, function(a, b) return a.id < b.id end)
	for i = 1, math.min(8, #ids) do
		local z = ids[i]
		local jure = charte.dire_ecarts(charte.ecarts(charte.compter(z.p1, z.p2), c.materiaux, core.get_item_group),
			c.materiaux)
		t[#t + 1] = ("%s, %s %d en (%d, %d) : %s"):format(amebots.fiches.par_nom[z.bot].surnom, z.type, z.id,
			math.floor((z.p1.x + z.p2.x) / 2), math.floor((z.p1.z + z.p2.z) / 2), jure or "rien qui jure")
	end
	for _, f in ipairs(amebots.fiches.liste) do
		local o, tache = amebots.presence.entite.objet(f.nom), amebots.taches.en_cours[f.nom]
		if f.nom ~= bot and o and tache and charte.dedans(c, o:get_pos()) then
			t[#t + 1] = ("%s est à l'ouvrage (%s)"):format(f.surnom, tache.nom:gsub("_", " "))
		end
	end
	local suivi, n = charte.suivi(), 0
	for i = #suivi, 1, -1 do
		local s = suivi[i]
		if n < 4 and s.accord and charte.dedans(c, s) then
			n = n + 1
			t[#t + 1] = ("vu : %s, %s, accord %d/10"):format(amebots.fiches.par_nom[s.bot].surnom, s.quoi, s.accord)
		end
	end
	return fait(("quartier %s. %s"):format(charte.dire(c), #t > 0 and table.concat(t, " ; ")
		or "Personne d'autre n'y bâtit pour l'instant"))
end

local function diriger(bot, args)
	local autre = amebots.trouver(args.a)
	if not autre or autre.nom == bot then return refus("un ordre de chantier se donne à un collègue") end
	if not amebots.presence.entite.objet(autre.nom) or not amebots.etat.actif(amebots.e, autre.nom) then
		return refus(("%s n'est pas là pour l'instant"):format(autre.surnom))
	end
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return refus(raison) end
	lieu = vector.round(lieu)
	if not amebots.presence.dans_territoire(lieu) then return refus("hors du territoire des AmeBots") end
	local quoi = amebots.carnet.propre(args.consigne, 160)
	if quoi == "" then return refus("que doit-il faire ?") end
	local heure, siens = 0, 0
	for _, c in ipairs(amebots.collab.tableau().liste) do
		if c.chef and c.de == bot then
			if os.time() - c.cree < 3600 then heure = heure + 1 end
			if c.pour == autre.nom and amebots.collab.ouverte(c) then siens = siens + 1 end
		end
	end
	if heure >= ORDRES_HEURE then return refus("assez d'ordres pour cette heure : laisse-les travailler") end
	if siens >= ORDRES_BOT then return refus(("%s a déjà %d ordres de toi à finir"):format(autre.surnom, siens)) end
	local c, non = amebots.collab.commander({ de = bot, pour = autre.nom, type = "travaux", travaux = quoi, pos = lieu,
		lieu = type(args.lieu) == "string" and args.lieu ~= "ici" and args.lieu or core.pos_to_string(lieu), raison = "",
		chef = true })
	if not c then return refus(non) end
	return fait(c.statut == "acceptee" and ("%s s'en charge (ordre n° %d)"):format(autre.surnom, c.id)
		or ("ordre n° %d donné ; ce lieu n'est ni à %s ni à toi : une zone doit y être ouverte"):format(c.id,
			autre.surnom))
end

M.liste = { "donner_le_ton", "tour_de_chantier", "diriger" }
M.defs = {
	donner_le_ton = {
		args = { nom = { type = "string", max = 24, requis = true }, lieu = { type = "lieu", requis = true },
			rayon = { type = "number", min = 16, max = 160, requis = true },
			ambiance = { type = "string", max = 24, requis = true }, partage = { type = "enum", valeurs = PARTAGES },
			intention = { type = "string", max = 120 } },
		ligne = "donner_le_ton(nom, lieu, rayon, ambiance, partage abords|toits|complet, intention) — charte d'un quartier",
		executer = donner_le_ton,
	},
	tour_de_chantier = {
		args = { lieu = { type = "lieu" } },
		ligne = "tour_de_chantier(lieu) — ce que chacun y bâtit, et ce qui jure",
		executer = faire_le_tour,
	},
	diriger = {
		args = { a = { type = "enum", valeurs = EQUIPE, requis = true }, lieu = { type = "lieu", requis = true },
			consigne = { type = "string", max = 160, requis = true } },
		ligne = "diriger(a, lieu, consigne) — faire faire ou reprendre un travail",
		executer = diriger,
	},
}
function M.disponible() return amebots.cfg.charte end

return M
