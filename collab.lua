-- Tableau des commandes entre bots (docs/SPEC.md §7.1 à §7.3, jalon J8) : un bot demande à un autre des objets ou des
-- travaux ; l'autre accepte ou refuse, puis livre, de la main à la main ou à l'entrepôt. C'est ce qui fait que les
-- bots se comprennent même quand leurs phrases sont fleuries : les commandes ouvertes sont dans leurs prompts.
-- Première moitié : logique pure (tableau `d`, heure et noms passés en arguments). Seconde moitié : mod storage,
-- événements, zones d'invités. Les outils sont dans outils/collab.lua. Un humain ne crée jamais de commande.
-- Les cadeaux entre bots (outil `partager`, SPEC §7.9) sont au même tableau, déjà livrés (don = true) : même réserve à
-- l'entrepôt, même registre.
local M = {}
local S = core.get_translator("amebots")

local MAX, PAR_BOT = 100, 5
local GARDE = 86400            -- une commande finie reste un jour au tableau
local SANS_SUITE = 3 * 86400   -- sans nouvelle depuis trois jours : annulée (elle ne bloque plus personne)
local REDEMANDE = 1800         -- refusée : pas la même demande au même bot avant une demi-heure
local VUES = 5                 -- commandes montrées à un bot
local CADEAUX_HEURE = 6        -- cadeaux qu'un bot fait en une heure

local FINIE = { refusee = true, livree = true, annulee = true }

function M.nouveau() return { suivant = 1, liste = {} } end
function M.ouverte(c) return not FINIE[c.statut] end

-- Retire les commandes finies depuis un jour ; annule celles qui n'ont pas bougé depuis trois jours, et les renvoie.
function M.purger(d, t)
	local reste, mortes = {}, {}
	for _, c in ipairs(d.liste) do
		if M.ouverte(c) and t - c.maj > SANS_SUITE then
			c.statut, c.maj = "annulee", t
			mortes[#mortes + 1] = c
		end
		if M.ouverte(c) or t - c.maj <= GARDE then reste[#reste + 1] = c end
	end
	while #reste > MAX do -- pleine : la plus ancienne finie part d'abord
		local i = 1
		while reste[i] and M.ouverte(reste[i]) do i = i + 1 end
		table.remove(reste, reste[i] and i or 1)
	end
	d.liste = reste
	return mortes
end

function M.trouver(d, id)
	for _, c in ipairs(d.liste) do if c.id == id then return c end end
end

-- c : { de, pour, type, objet, quantite, travaux, lieu, pos, raison }. Renvoie la commande, ou nil, raison.
function M.ajouter(d, c, t)
	local miennes = 0
	for _, x in ipairs(d.liste) do
		if x.de == c.de then
			local pareille = x.pour == c.pour and x.type == c.type and x.objet == c.objet and x.travaux == c.travaux
			if M.ouverte(x) then
				miennes = miennes + 1
				if pareille then return nil, S("déjà demandé : c'est ta commande n° @1", x.id) end
			elseif pareille and x.statut == "refusee" and t - x.maj < REDEMANDE then
				return nil, S("il vient de refuser (commande n° @1) : demande à un autre, ou plus tard", x.id)
			end
		end
	end
	if miennes >= PAR_BOT then return nil, S("déjà @1 commandes en cours : attends, ou annules-en une", PAR_BOT) end
	c.id, c.statut, c.livre, c.depose, c.cree, c.maj = d.suivant, "ouverte", 0, 0, t, t
	d.suivant = d.suivant + 1
	d.liste[#d.liste + 1] = c
	return c
end

-- Le destinataire accepte ou refuse ; l'auteur peut annuler la sienne (accepte = false). Renvoie la commande, ou nil,
-- raison.
function M.repondre(d, id, bot, accepte, raison, t)
	local c = M.trouver(d, id)
	if not c or (c.de ~= bot and c.pour ~= bot) then return nil, S("pas de commande n° @1 pour toi", id) end
	if not M.ouverte(c) then return nil, S("la commande n° @1 est déjà finie", id) end
	if c.de == bot then
		if accepte then return nil, S("c'est ta propre commande : c'est à l'autre de l'accepter") end
		c.statut = "annulee"
	elseif accepte then
		if c.statut == "acceptee" then return nil, S("tu l'as déjà acceptée : livre-la (livrer)") end
		c.statut, c.acceptee = "acceptee", t
	else
		c.statut = "refusee"
	end
	c.reponse, c.maj = raison, t
	return c
end

-- n objets de plus sont livrés (depose : à l'entrepôt, où ils attendent le client). Renvoie ce qu'il reste à livrer.
function M.compter(c, n, depose, t)
	c.livre, c.maj = c.livre + n, t
	if depose then c.depose = c.depose + n end
	if c.livre >= c.quantite then c.statut = "livree" end
	return math.max(0, c.quantite - c.livre)
end

-- Un cadeau est-il permis ? Pas plus de six par heure, et on ne rend pas le jour même ce qu'on vient de recevoir (deux
-- petits modèles se renverraient le même charbon sans fin). Renvoie nil, ou la raison.
function M.refus_cadeau(d, de, a, objet, t)
	local n = 0
	for _, c in ipairs(d.liste) do
		if c.don and c.pour == de and t - c.cree < 3600 then n = n + 1 end
		if c.don and c.pour == a and c.de == de and c.objet == objet then
			return S("il vient de te le donner : garde-le, ou donne-le à un autre")
		end
	end
	if n >= CADEAUX_HEURE then return S("assez de cadeaux pour cette heure") end
end

-- Note un cadeau remis (depose : il attend à l'entrepôt). Dans une commande, `de` est celui qui reçoit.
function M.noter_cadeau(d, de, a, objet, n, raison, depose, t)
	local c = { id = d.suivant, de = a, pour = de, type = "objets", objet = objet, quantite = n, livre = n,
		depose = depose and n or 0, raison = raison, statut = "livree", don = true, cree = t, maj = t }
	d.suivant = d.suivant + 1
	d.liste[#d.liste + 1] = c
	return c
end

-- Ce que l'entrepôt garde de cet objet pour d'autres que ce bot.
function M.reserve(d, objet, bot)
	local n = 0
	for _, c in ipairs(d.liste) do
		if c.objet == objet and c.de ~= bot and c.statut ~= "annulee" then n = n + (c.depose or 0) end
	end
	return n
end

-- Ce bot vient de prendre n objets à l'entrepôt : ses livraisons en attente s'épuisent, la plus ancienne d'abord.
function M.retirer(d, bot, objet, n)
	for _, c in ipairs(d.liste) do
		if n <= 0 then return end
		if c.de == bot and c.objet == objet and (c.depose or 0) > 0 then
			local k = math.min(n, c.depose)
			c.depose, n = c.depose - k, n - k
		end
	end
end

-- Objets que ce bot s'est engagé à livrer (il ne les offre pas à un joueur).
function M.promis(d, bot, objet)
	local n = 0
	for _, c in ipairs(d.liste) do
		if c.type == "objets" and c.pour == bot and c.objet == objet and c.statut == "acceptee" then
			n = n + c.quantite - c.livre
		end
	end
	return n
end

-- Commandes qui concernent ce bot : à livrer d'abord, puis à accepter, puis les siennes ; la plus ancienne d'abord.
function M.pour(d, bot)
	local t = {}
	for i, c in ipairs(d.liste) do
		local attend = c.de == bot and (c.depose or 0) > 0 and c.statut ~= "annulee"
		if (M.ouverte(c) and (c.de == bot or c.pour == bot)) or attend then
			t[#t + 1] = { c = c, i = i, rang = c.pour == bot and (c.statut == "acceptee" and 1 or 2) or 3 }
		end
	end
	table.sort(t, function(a, b)
		if a.rang ~= b.rang then return a.rang < b.rang end
		return a.i < b.i
	end)
	local l = {}
	for i = 1, #t do l[i] = t[i].c end
	return l
end

-- Une commande en clair. noms : { surnom = f(bot), objet = f(id) }.
function M.quoi(c, noms)
	if c.type == "aide" then
		return (c.objet and ("de l'aide, lui montrer : %s"):format(noms.objet(c.objet))
			or ("de l'aide « %s »"):format(c.travaux)) .. (c.lieu and (" à " .. c.lieu) or "")
	end
	if c.type == "travaux" then return ("travaux « %s »%s"):format(c.travaux, c.lieu and (" à " .. c.lieu) or "") end
	return ("%d × %s"):format(c.quantite, noms.objet(c.objet))
end

function M.ligne(c, bot, noms)
	local raison = (c.raison or "") ~= "" and (" (" .. c.raison .. ")") or ""
	if c.pour == bot then
		local suite = c.statut == "ouverte" and "à toi d'accepter ou de refuser (repondre_commande)"
			or c.type == "travaux" and "acceptée : fais-les, puis livrer"
			or c.telesiege and "acceptée : livrer, et tu vas t'y asseoir pour un tour"
			or c.type == "aide" and "acceptée : aide-le, puis livrer"
			or ("acceptée : %d à livrer (livrer)"):format(c.quantite - c.livre)
		return ("n° %d, de %s : %s%s — %s"):format(c.id, noms.surnom(c.de), M.quoi(c, noms), raison, suite)
	end
	local t = {}
	if (c.depose or 0) > 0 then t[1] = ("%d t'attendent à l'entrepôt (coffre prendre)"):format(c.depose) end
	if c.statut == "ouverte" then t[#t + 1] = "pas encore de réponse"
	elseif c.statut == "acceptee" then
		t[#t + 1] = c.type ~= "objets" and "acceptée" or ("acceptée, %d/%d livrés"):format(c.livre, c.quantite)
	end
	if c.don then
		return ("n° %d, cadeau de %s : %s%s — %s"):format(c.id, noms.surnom(c.pour), M.quoi(c, noms), raison, t[1] or "reçu")
	end
	return ("n° %d, ta demande à %s : %s — %s"):format(c.id, noms.surnom(c.pour), M.quoi(c, noms), table.concat(t, " ; "))
end

-- Effets --------------------------------------------------------------------------------------------------------------
local CLE = "commandes"
local d -- le tableau, lu une fois

local function tableau()
	if not d then
		d = amebots.aides.lire(CLE) or M.nouveau()
		d.liste = d.liste or {} -- le moteur écrit une liste vide en null
	end
	return d
end
M.tableau = tableau

local function sauver() amebots.aides.ecrire(CLE, tableau()) end

local NOMS = { surnom = function(bot) return (amebots.fiches.par_nom[bot] or { surnom = bot }).surnom end,
	objet = function(id) return amebots.savoir and amebots.savoir().nom(id) or id end }

-- Zone du client où l'exécutant est invité le temps des travaux : fermée à lui dès que la commande est finie, sauf si
-- une autre commande l'y invite encore.
local function fin_invitation(c)
	if not c.zone then return end
	for _, x in ipairs(tableau().liste) do
		if x ~= c and x.zone == c.zone and x.pour == c.pour and M.ouverte(x) then return end
	end
	amebots.zones.desinviter(c.zone, c.pour)
	c.zone = nil
end

local function menage()
	for _, c in ipairs(M.purger(tableau(), os.time())) do fin_invitation(c) end
end

local function evenement(bot, texte) amebots.esprit.declencher(bot, 3, texte) end

-- Des travaux s'acceptent partout dans le territoire ; en ville, sur sa parcelle ou celle du client. Sur un ouvrage du
-- client, celui-ci l'invite du même coup à y toucher. Renvoie vrai (et l'emplacement où l'inviter), ou nil, raison.
local function peut_travailler(c)
	local sienne, z = amebots.zones.zone_de_travail(c.pour, c.pos), amebots.zones.zone_de_travail(c.de, c.pos)
	if z and z.id > 0 and z.bot == c.de and (not sienne or sienne.type == "commune") then return true, z.id end
	if sienne then return true end
	return nil, S("ce lieu est en ville : il y faut une parcelle à toi, ou à qui te le demande")
end

-- Outil commander : c comme dans M.ajouter. Renvoie la commande, ou nil, raison.
function M.commander(c)
	menage()
	local ok, raison = M.ajouter(tableau(), c, os.time())
	if not ok then return nil, raison end
	sauver()
	core.log("action", ("[amebots] commande n° %d : %s → %s, %s"):format(c.id, c.de, c.pour,
		c.type ~= "objets" and c.type or (c.quantite .. " × " .. c.objet)))
	if c.chef then -- un ordre de la cheffe de chantier : accepté d'office, s'il a le droit de travailler là
		local peut, zone = peut_travailler(c)
		if peut then
			M.repondre(tableau(), c.id, c.pour, true, "", os.time())
			if zone then c.zone = zone; amebots.zones.inviter(zone, c.pour) end
			sauver()
		end
		evenement(c.pour, ("ORDRE DE CHANTIER n° %d de %s, cheffe de chantier : %s. %s ; si c'est impossible, "
			.. "repondre_commande (non) et dis pourquoi."):format(c.id, NOMS.surnom(c.de), M.quoi(c, NOMS), peut
			and "Fais-le avec tes outils, puis livrer" or "Prends une parcelle, accepte, fais-le, puis livrer"))
		return ok
	end
	evenement(c.pour, ("COMMANDE n° %d de %s : %s%s. Accepte ou refuse : repondre_commande."):format(c.id,
		NOMS.surnom(c.de), M.quoi(c, NOMS), (c.raison or "") ~= "" and (" (" .. c.raison .. ")") or ""))
	return ok
end

function M.reponse(id, bot, accepte, raison)
	menage()
	local c = M.trouver(tableau(), id)
	local zone
	if c and accepte and c.pour == bot and c.type == "travaux" and c.statut == "ouverte" then
		local ok, r = peut_travailler(c)
		if not ok then return nil, r end
		zone = r
	end
	local ok, r = M.repondre(tableau(), id, bot, accepte, raison, os.time())
	if not ok then return nil, r end
	if zone then
		c.zone = zone
		amebots.zones.inviter(zone, bot)
	elseif not M.ouverte(c) then
		fin_invitation(c)
	end
	sauver()
	local pour_quoi = (raison or "") ~= "" and (" : " .. raison) or ""
	core.log("action", ("[amebots] commande n° %d : %s par %s"):format(id, c.statut, bot))
	if c.statut == "annulee" then
		evenement(c.pour, ("%s annule sa commande n° %d (%s)%s."):format(NOMS.surnom(c.de), id, M.quoi(c, NOMS), pour_quoi))
	else
		if c.statut == "refusee" then amebots.relations.evenement(c.de, "commande_refusee", c.pour) end
		evenement(c.de, ("%s %s ta commande n° %d (%s)%s."):format(NOMS.surnom(c.pour),
			c.statut == "acceptee" and "accepte" or "refuse", id, M.quoi(c, NOMS), pour_quoi))
	end
	return c
end

-- n objets (ou les travaux) de la commande viennent d'être livrés. Renvoie la commande et ce qui reste à livrer.
function M.livree(id, n, depose)
	local c = M.trouver(tableau(), id)
	if not c or not M.ouverte(c) then return end
	c.statut = "acceptee" -- livrer sans avoir répondu vaut acceptation
	local reste = 0
	if c.type ~= "objets" then
		c.statut, c.maj = "livree", os.time()
		fin_invitation(c)
	else
		reste = M.compter(c, n, depose, os.time())
	end
	sauver()
	core.log("action", ("[amebots] commande n° %d : %s %s"):format(id, c.type ~= "objets" and c.type .. " : c'est fait"
		or (("%d livré(s), reste %d"):format(n, reste)), depose and "(entrepôt)" or ""))
	if c.statut == "livree" then
		amebots.humeur.evenement(c.de, "livre", NOMS.surnom(c.pour))
		amebots.relations.evenement(c.de, "livraison", c.pour)
	end
	local quoi = c.telesiege and "a fait le tour de ton télésiège, assis, et en est descendu entier"
		or c.type == "travaux" and ("a fini les " .. M.quoi(c, NOMS))
		or c.type == "aide" and (c.objet and ("t'a montré comment marche : %s. Tu sais t'en servir"):format(
			NOMS.objet(c.objet)) or ("t'a aidé (%s)"):format(c.travaux))
		or (("t'a livré %d × %s"):format(n, NOMS.objet(c.objet)) .. (depose
			and " à l'entrepôt : va les prendre (coffre prendre)" or ""))
	-- c'est fait POUR lui : sans le dire, tous les modèles essayés voulaient « livrer » à leur tour (vrai Ollama, J11)
	local apres = c.type == "travaux" and " C'est fait pour toi : rien à livrer ni à répondre. "
		.. (amebots.ville.invitation(c.de) or "Reprends ton travail là où tu en étais.") or ""
	evenement(c.de, ("LIVRAISON : %s %s, commande n° %d%s.%s"):format(NOMS.surnom(c.pour), quoi, id,
		reste > 0 and (", %d encore à venir"):format(reste) or "", apres))
	return c, reste
end

-- Dépôt ordinaire à l'entrepôt : s'il répond à une commande acceptée, il compte comme livraison. Renvoie la commande.
function M.depot(bot, objet, n)
	for _, c in ipairs(tableau().liste) do
		if c.type == "objets" and c.pour == bot and c.objet == objet and c.statut == "acceptee" then
			M.livree(c.id, math.min(n, c.quantite - c.livre), true)
			return c
		end
	end
end

function M.retrait(bot, objet, n)
	M.retirer(tableau(), bot, objet, n)
	sauver()
end

-- Cadeaux -----------------------------------------------------------------------------------------------------------
function M.cadeau_refuse(de, a, objet) return M.refus_cadeau(tableau(), de, a, objet, os.time()) end

-- `de` vient de donner n objets à `a`. Le cadeau fait plaisir et rapproche ; qui voulait la même chose l'envie un peu.
function M.cadeau(de, a, objet, n, raison, depose)
	menage()
	M.noter_cadeau(tableau(), de, a, objet, n, raison, depose, os.time())
	sauver()
	core.log("action", ("[amebots] cadeau : %s donne %d × %s à %s%s"):format(de, n, objet, a,
		depose and " (entrepôt)" or ""))
	amebots.humeur.evenement(a, "cadeau", NOMS.surnom(de))
	amebots.humeur.evenement(de, "a_donne", NOMS.surnom(a))
	amebots.relations.evenement(a, "cadeau", de)
	amebots.relations.evenement(de, "cadeau_donne", a)
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= a and f.nom ~= de and amebots.carnet.envie_de(f.nom, objet) then
			amebots.relations.evenement(f.nom, "cadeau_ailleurs", a)
		end
	end
	evenement(a, ("CADEAU : %s te donne %d × %s%s%s."):format(NOMS.surnom(de), n, NOMS.objet(objet),
		(raison or "") ~= "" and (" (" .. raison .. ")") or "",
		depose and ", à l'entrepôt : va les prendre (coffre prendre)" or ""))
end

function M.reserve_pour_autrui(objet, bot) return M.reserve(tableau(), objet, bot) end
function M.engage(bot, objet) return M.promis(tableau(), bot, objet) end
function M.commande(id) return M.trouver(tableau(), id) end

-- Les commandes qui concernent un bot, en clair : lignes (5 au plus), et combien en tout.
function M.lignes(bot)
	local l = M.pour(tableau(), bot)
	local t = {}
	for i = 1, math.min(VUES, #l) do t[i] = M.ligne(l[i], bot, NOMS) end
	return t, #l
end

local ETATS = { ouverte = "sans réponse", acceptee = "acceptée", refusee = "refusée", livree = "livrée",
	annulee = "annulée" }

-- Pour /amebots commandes : les plus récentes d'abord (d'un bot, ou de tous).
function M.registre(bot, max)
	local t, liste = {}, tableau().liste
	for i = #liste, 1, -1 do
		local c = liste[i]
		if #t < max and (not bot or c.de == bot or c.pour == bot) then
			if c.don then
				t[#t + 1] = ("n° %d %s → %s : %s — cadeau"):format(c.id, NOMS.surnom(c.pour), NOMS.surnom(c.de), M.quoi(c, NOMS))
			else
				t[#t + 1] = ("n° %d %s → %s : %s — %s%s"):format(c.id, NOMS.surnom(c.de), NOMS.surnom(c.pour),
					M.quoi(c, NOMS), ETATS[c.statut], c.type == "objets" and (" (%d/%d)"):format(c.livre, c.quantite) or "")
			end
		end
	end
	return t
end

return M
