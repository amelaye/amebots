-- Relations entre bots (docs/SPEC.md §7.8) : ce que chacun ressent pour CHAQUE autre, de 0 à 100 et dans un seul sens :
-- amitié, amour, chamaillerie, jalousie, rivalité. Comme l'humeur (humeur.lua), elles naissent de FAITS : un repas
-- apporté, un compliment, une pique, un éloge fait à un autre. Elles reviennent lentement au fond de caractère écrit
-- dans la fiche (champ « liens: »). Le modèle les lit pour le ton ; il ne les écrit jamais.
-- Tous les personnages sont adultes et tous les sentiments sont possibles entre eux (l'administratrice). Tout public :
-- l'amour reste un penchant pudique ; il vient après une vraie amitié, un seul élu à la fois. Rien envers un joueur.
-- Des TOURNANTS les font changer pour de bon : une amitié qui naît, une brouille, une paix, un coup de cœur. Le bot
-- s'en souvient, son caractère en garde la marque, et il va le confier à un ami (causerie.lua).
-- Sans effet sur l'obéissance, l'aide, les garde-fous et les soupapes : ces modules ne lisent pas ce fichier (test
-- statique). Logique pure jusqu'à la ligne « Dans le jeu ».
local M = {}

local JOUR = 86400
-- demi_vie : temps pour perdre la moitié de l'écart avec le fond ; ordre fixe (départage deux forces égales).
M.SENTIMENTS = {
	{ cle = "amour", nom = "amour", demi_vie = 20 * JOUR },
	{ cle = "amitie", nom = "amitié", demi_vie = 20 * JOUR },
	{ cle = "jalousie", nom = "jalousie", demi_vie = JOUR },
	{ cle = "chamaille", nom = "chamaillerie", demi_vie = JOUR / 4 },
	{ cle = "rivalite", nom = "rivalité", demi_vie = 7 * JOUR },
}
M.PAR_CLE = {}
for i, s in ipairs(M.SENTIMENTS) do s.rang, M.PAR_CLE[s.cle] = i, s end

local VISIBLE, FORT = 25, 60
local AMI = 50 -- pas d'amour avant une vraie amitié
local REPOS = 60

-- Ce que l'autre vient de faire, et ce que cela change.
M.EVENEMENTS = {
	bavardage = { amitie = 5, amour = 3 },
	taquinerie = { chamaille = 10, amitie = 2 },
	soin_recu = { amitie = 20, amour = 10, chamaille = -30, jalousie = -20 },
	soin_donne = { amitie = 8, amour = 3 },
	livraison = { amitie = 8, amour = 2, chamaille = -10 }, -- il a tenu parole (commande livrée, J8)
	commande_refusee = { chamaille = 8 },
	cadeau = { amitie = 12, amour = 5, chamaille = -15, jalousie = -10 }, -- il a partagé avec moi (SPEC §7.9)
	cadeau_donne = { amitie = 4, amour = 2 },
	cadeau_ailleurs = { jalousie = 10, repos = 600 }, -- il a reçu ce dont j'avais envie
	compliment = { amitie = 10, amour = 8, chamaille = -20, rivalite = -5 },
	reproche = { chamaille = 45, amitie = -8 },
	malheur = { chamaille = -40, jalousie = -30, rivalite = -10, amitie = 3 }, -- il va mal : on oublie la brouille
	reussite = { rivalite = 8, repos = 600 },   -- un collègue du même métier a réussi son travail
	eloge = { jalousie = 15, rivalite = 5 },    -- la Reine ou un joueur de confiance l'a complimenté, lui
	coeur_ailleurs = { jalousie = 20 },         -- celui que j'aime bavarde avec lui
}

-- Tournants. acquis : ce qui reste pour toujours, ajouté au fond de la fiche ; plus : ce qui change sur le moment ;
-- souvenir : ce qu'il en retient (@ : l'autre) ; confidence : ce qu'il en dit à un ami (#). Tout se dit en public :
-- un coup de cœur se confie sans nom.
M.TOURNANTS = {
	coup_de_coeur = { acquis = { amour = 15 }, bulle = "coeur",
		souvenir = "Depuis quelque temps, @ me fait quelque chose. Je le garde pour moi.",
		confidence = "un secret : quelqu'un ici te plaît ; confie-le à # à demi-mot, sans dire qui" },
	aveu = { acquis = { amour = 10, amitie = 5 }, bulle = "coeur",
		souvenir = "@ et moi, c'est réciproque. On n'a presque rien dit, mais on a compris.",
		confidence = "tu es sur un petit nuage : dis à # que tout va bien pour toi en ce moment, avec pudeur" },
	rupture = { acquis = { amour = -40 }, plus = { amour = -60 }, bulle = "tristesse",
		souvenir = "@ et moi, c'est fini. Ça passera.",
		confidence = "tu as le cœur gros : dis-le à #, sans accabler personne" },
	amitie = { acquis = { amitie = 15 }, bulle = "joie", souvenir = "@ et moi, on est devenus vrais amis.",
		confidence = "une nouvelle amitié, avec @ : raconte à # comment c'est venu" },
	brouille = { acquis = { amitie = -5 }, bulle = "colere", souvenir = "@ et moi, on est en froid.",
		confidence = "tu es en froid avec @ : confie à # ce que tu as sur le cœur, et demande-lui conseil" },
	paix = { acquis = { amitie = 5 }, plus = { amitie = 10 }, bulle = "joie",
		souvenir = "@ et moi, on a fait la paix. Ça m'avait manqué.",
		confidence = "tu as fait la paix avec @ : raconte-le à #, ça te fait du bien" },
	respect = { acquis = { amitie = 10, rivalite = -5 }, bulle = "fierte",
		souvenir = "@ et moi, on se mesure sans cesse, mais on se respecte.",
		confidence = "@ et toi, vous vous mesurez sans cesse : dis à # ce que tu admires pourtant chez @" },
	jalousie = { bulle = "tristesse", souvenir = "J'envie @. C'est bête, mais c'est là.",
		confidence = "tu envies @ : avoue-le à #, qui saura en rire avec toi" },
}
local ACQUIS_MAX = 40
local ENCORE = 7 * JOUR      -- le même tournant avec le même bot, pas plus d'une fois par semaine
local A_CONFIER = 2 * JOUR   -- après, ce n'est plus une nouvelle
local HISTOIRE_MAX = 6

-- Un événement vient de changer le lien de `avant` (valeurs) à l.v : le cap franchi, ou nil.
function M.cap(l, avant, nom)
	local function monte(cle, seuil) return (avant[cle] or 0) < seuil and (l.v[cle] or 0) >= seuil end
	local gentil = (M.EVENEMENTS[nom].chamaille or 0) < 0
	if monte("amour", 25) then return "coup_de_coeur" end
	if monte("chamaille", 60) then return l.aveu and "rupture" or "brouille" end
	-- une vraie dispute : pas la petite chamaillerie de toujours entre deux caractères
	local fache = (avant.chamaille or 0) >= 45 or ((l.histoire or {})[1] or {}).quoi == "brouille"
	if gentil and fache and (avant.chamaille or 0) > 15 and (l.v.chamaille or 0) <= 15 then return "paix" end
	if gentil and (avant.rivalite or 0) >= 50 then return "respect" end
	if monte("amitie", 60) then return "amitie" end
	if monte("jalousie", 60) then return "jalousie" end
end

-- Inscrit un tournant dans l'histoire du lien. Renvoie faux s'il est trop récent pour compter à nouveau.
function M.tourner(l, quoi, t)
	l.histoire = type(l.histoire) == "table" and l.histoire or {}
	l.acquis = type(l.acquis) == "table" and l.acquis or {}
	for _, h in ipairs(l.histoire) do if h.quoi == quoi and t - h.t < ENCORE then return false end end
	local d = M.TOURNANTS[quoi]
	for _, s in ipairs(M.SENTIMENTS) do
		local a = (l.acquis[s.cle] or 0) + ((d.acquis or {})[s.cle] or 0)
		l.acquis[s.cle] = a ~= 0 and math.max(-ACQUIS_MAX, math.min(ACQUIS_MAX, a)) or nil
		local plus = (d.plus or {})[s.cle]
		if plus then l.v[s.cle] = math.max(0, math.min(100, (l.v[s.cle] or 0) + plus)) end
	end
	if quoi == "aveu" then l.aveu = true elseif quoi == "rupture" then l.aveu = nil end
	table.insert(l.histoire, 1, { quoi = quoi, t = t })
	while #l.histoire > HISTOIRE_MAX do table.remove(l.histoire) end
	return true
end

-- Fond d'un lien : le caractère de la fiche, et ce que l'histoire y a ajouté ou retiré.
function M.fond(fiche, acquis)
	local f = {}
	for _, s in ipairs(M.SENTIMENTS) do
		local n = ((fiche or {})[s.cle] or 0) + ((acquis or {})[s.cle] or 0)
		if n > 0 then f[s.cle] = math.min(100, n) end
	end
	return f
end

-- La nouvelle encore à confier, ou nil.
function M.nouvelle(l, t)
	local h = (l.histoire or {})[1]
	return h and not h.dit and t - h.t < A_CONFIER and h or nil
end

-- Lien vide, ou relu du stockage. fond : { [sentiment] = 0 à 100 }, le caractère écrit dans la fiche.
function M.sain(l, t, fond)
	l = type(l) == "table" and l or {}
	if type(l.v) ~= "table" then
		l.v, l.t = {}, t
		for cle, n in pairs(fond or {}) do l.v[cle] = n end
	end
	l.vus = type(l.vus) == "table" and l.vus or {}
	l.t = tonumber(l.t) or t
	return l
end

function M.estomper(l, t, fond)
	local dt = math.max(0, t - l.t)
	for _, s in ipairs(M.SENTIMENTS) do
		local f = (fond or {})[s.cle] or 0
		local v = f + ((tonumber(l.v[s.cle]) or 0) - f) * 0.5 ^ (dt / s.demi_vie)
		l.v[s.cle] = v >= 1 and v or nil
	end
	l.t = t
end

-- Renvoie vrai si l'événement compte (inconnu, ou le même il y a trop peu de temps : non). options : { fond,
-- amour (son cœur est libre), force (multiplie ce qui monte) }.
function M.ressentir(l, nom, t, options)
	local ev, o = M.EVENEMENTS[nom], options or {}
	if not ev then return false end
	M.estomper(l, t, o.fond)
	if l.vus[nom] and t - l.vus[nom] < (ev.repos or REPOS) then return false end
	l.vus[nom] = t
	local ami = (l.v.amitie or 0) >= AMI
	for _, s in ipairs(M.SENTIMENTS) do
		local d = ev[s.cle] or 0
		-- plus un sentiment est fort, moins un geste l'augmente : sinon tout finit collé à 100, et plus rien ne change
		if d > 0 then d = d * (o.force or 1) * (1 - (l.v[s.cle] or 0) / 100) end
		if d ~= 0 and (s.cle ~= "amour" or d < 0 or (o.amour and ami)) then
			l.v[s.cle] = math.max(0, math.min(100, (l.v[s.cle] or 0) + d))
		end
	end
	return true
end

-- Sentiments qui se voient, du plus fort au plus faible : { { s, v } … }.
function M.dominants(l)
	local t = {}
	for _, s in ipairs(M.SENTIMENTS) do
		if (l.v[s.cle] or 0) >= VISIBLE then t[#t + 1] = { s = s, v = l.v[s.cle] } end
	end
	table.sort(t, function(a, b)
		if a.v ~= b.v then return a.v > b.v end
		return a.s.rang < b.s.rang
	end)
	return t
end

local function feminin(g) return tostring(g):find("^f") ~= nil end

-- « c'est ta grande amie, vous vous chamaillez » : ses deux sentiments les plus forts pour lui, ou nil. t0 : l'heure.
function M.decrire(l, genre_moi, genre_lui, t0)
	local moi, lui = feminin(genre_moi), feminin(genre_lui)
	local MOTS = {
		amour = { "tu as un faible pour " .. (lui and "elle" or "lui"),
			l.aveu and "vous vous aimez, et tout le monde fait semblant de ne rien voir"
				or ("tu es " .. (moi and "amoureuse" or "amoureux") .. " en secret") },
		amitie = { "tu l'aimes bien", lui and "c'est ta grande amie" or "c'est ton grand ami" },
		jalousie = { "tu es un peu " .. (moi and "jalouse" or "jaloux"), "tu es " .. (moi and "jalouse" or "jaloux") },
		chamaille = { "vous vous chamaillez", "vous êtes en froid" },
		rivalite = { "une petite rivalité entre vous", "tu veux faire mieux " .. (lui and "qu'elle" or "que lui") },
	}
	local t = {}
	for i, d in ipairs(M.dominants(l)) do
		if i <= 2 then t[i] = MOTS[d.s.cle][d.v >= FORT and 2 or 1] end
	end
	local h = (l.histoire or {})[1]
	if h and (t0 or 0) - h.t < A_CONFIER and h.quoi == "paix" then t[#t + 1] = "vous venez de faire la paix" end
	return #t > 0 and table.concat(t, ", ") or nil
end

-- De quoi parler avec lui, d'après le lien le plus fort (@ : l'autre) : { force, texte, taquin }, ou nil.
local SUJETS = {
	amour = { texte = "ce que tu éprouves pour @, sans l'avouer : une attention, un compliment maladroit, avec pudeur" },
	amitie = { texte = "votre amitié : un bon moment passé avec @, ou une idée à faire ensemble" },
	jalousie = { texte = "ce qui te pique : tu envies un peu @ ; dis-le sans méchanceté" },
	chamaille = { texte = "votre chamaillerie : taquine @, ou fais le premier pas vers la paix", taquin = true },
	rivalite = { texte = "votre rivalité : lance à @ un défi amical sur votre métier", taquin = true },
}
function M.sujet(l)
	local d = M.dominants(l)[1]
	return d and { force = d.v, texte = SUJETS[d.s.cle].texte, taquin = SUJETS[d.s.cle].taquin } or nil
end

-- Dans le jeu --------------------------------------------------------------------------------------------------

local function fiche(bot) return amebots.fiches.par_nom[bot] end
local function present(bot) return amebots.presence.entite.objet(bot) ~= nil end

local function lien(bot, autre)
	local b = amebots.etat.bot(amebots.e, bot)
	b.liens = type(b.liens) == "table" and b.liens or {}
	local de_fiche = (fiche(bot).liens or {})[autre]
	local l = M.sain(b.liens[autre], os.time(), de_fiche)
	local fond = M.fond(de_fiche, l.acquis)
	b.liens[autre] = l
	M.estomper(l, os.time(), fond)
	return l, fond
end

local function possible(bot, autre)
	return amebots.cfg.emotions and bot ~= autre and fiche(bot) ~= nil and fiche(autre) ~= nil
end

-- Un penchant pour lui, si son cœur n'est pas déjà pris par un autre.
local function coeur_libre(bot, autre)
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot and f.nom ~= autre and (lien(bot, f.nom).v.amour or 0) > (lien(bot, autre).v.amour or 0) then
			return false
		end
	end
	return true
end

function M.valeur(bot, autre, cle) return possible(bot, autre) and lien(bot, autre).v[cle] or 0 end

-- Un cap est franchi : il s'en souvient, et cela se voit.
local function tournant(bot, autre, quoi)
	if not M.tourner(lien(bot, autre), quoi, os.time()) then return end
	local d = M.TOURNANTS[quoi]
	amebots.esprit.memoire.ajouter(bot, (d.souvenir:gsub("@", (fiche(autre).surnom:gsub("%%", "%%%%")))))
	if present(bot) then amebots.presence.entite.bulle(bot, d.bulle) end
end

function M.evenement(bot, nom, autre, force)
	if not possible(bot, autre) then return false end
	local l, fond = lien(bot, autre)
	local avant = {}
	for cle, v in pairs(l.v) do avant[cle] = v end
	if not M.ressentir(l, nom, os.time(), { fond = fond, amour = coeur_libre(bot, autre), force = force }) then
		return false
	end
	local quoi = M.cap(l, avant, nom)
	if quoi then
		tournant(bot, autre, quoi)
		if quoi == "rupture" then tournant(autre, bot, quoi) end -- une histoire finit à deux
	end
	return true
end

-- Empathie : la peine ou la joie d'un proche touche davantage (0,8 pour un indifférent, 2 au plus).
function M.empathie(bot, autre)
	return math.min(2, 0.8 + math.max(M.valeur(bot, autre, "amitie"), M.valeur(bot, autre, "amour")) / 50)
end

local function autres_presents(bot, f)
	for _, x in ipairs(amebots.fiches.liste) do
		if x.nom ~= bot and present(x.nom) then f(x) end
	end
end

-- Il lui arrive malheur : les brouilles s'effacent, ses proches ont de la peine pour lui.
function M.malheur(bot)
	autres_presents(bot, function(x)
		M.evenement(x.nom, "malheur", bot)
		amebots.humeur.evenement(x.nom, "malaise_ami", fiche(bot).surnom, M.empathie(x.nom, bot))
	end)
end

-- Il a réussi son travail : ceux du même métier veulent faire aussi bien.
function M.reussite(bot)
	autres_presents(bot, function(x)
		if x.metier == fiche(bot).metier then M.evenement(x.nom, "reussite", bot) end
	end)
end

-- On l'a complimenté devant tout le monde : les fiers envient un peu.
function M.eloge(bot)
	autres_presents(bot, function(x)
		if M.evenement(x.nom, "eloge", bot, (x.temperament or {}).fierte)
				and M.valeur(x.nom, bot, "jalousie") >= VISIBLE then
			amebots.humeur.evenement(x.nom, "envie", fiche(bot).surnom)
		end
	end)
end

-- `de` parle à `a` pendant une causerie : ce que `a` en garde, l'empathie, la jalousie de qui aime l'un des deux.
function M.causerie(de, a, taquin)
	M.evenement(a, taquin and "taquinerie" or "bavardage", de)
	local h, surnom = amebots.humeur, fiche(de).surnom
	local quoi = ({ peur = "empathie", tristesse = "empathie", joie = "joie_partagee", fierte = "joie_partagee" })[
		h.dominante(de) or ""]
	if quoi then h.evenement(a, quoi, surnom, M.empathie(a, de))
	else h.evenement(a, taquin and "pique" or "bavardage", surnom) end -- calme, agacé ou las : rien qui se partage
	h.soulager(de)
	if M.valeur(de, a, "amour") >= FORT and M.valeur(a, de, "amour") >= FORT and not lien(de, a).aveu then
		tournant(de, a, "aveu")
		tournant(a, de, "aveu")
	end
	autres_presents(de, function(x)
		if x.nom == a then return end
		if M.valeur(x.nom, de, "amour") >= 40 then M.evenement(x.nom, "coeur_ailleurs", a) end
		if M.valeur(x.nom, a, "amour") >= 40 then M.evenement(x.nom, "coeur_ailleurs", de) end
	end)
end

-- Ses liens les plus forts (l'interlocuteur d'abord), trois au plus : lignes « Galène : c'est ta grande amie ».
function M.lignes(bot, interlocuteur)
	if not amebots.cfg.emotions then return {} end
	local t = {}
	for i, x in ipairs(amebots.fiches.liste) do
		if x.nom ~= bot then
			local l = lien(bot, x.nom)
			local mots = M.decrire(l, amebots.normaliser(fiche(bot).genre), amebots.normaliser(x.genre),
				os.time())
			if mots then
				t[#t + 1] = { i = i, v = x.nom == interlocuteur and math.huge or M.dominants(l)[1].v,
					s = x.surnom .. " : " .. mots }
			end
		end
	end
	table.sort(t, function(a, b)
		if a.v ~= b.v then return a.v > b.v end
		return a.i < b.i
	end)
	local lignes = {}
	for i = 1, math.min(3, #t) do lignes[i] = t[i].s end
	return lignes
end

-- Ce que `bot` a sur le cœur et peut confier à `ami` (un vrai ami, présent, qui n'est pas l'intéressé) :
-- { texte, sur = l'intéressé }, ou nil. La nouvelle la plus récente d'abord.
function M.a_confier(bot, ami)
	if not possible(bot, ami) or M.valeur(bot, ami, "amitie") < AMI then return nil end
	local mieux, sur
	for _, x in ipairs(amebots.fiches.liste) do
		if x.nom ~= bot and x.nom ~= ami then
			local h = M.nouvelle(lien(bot, x.nom), os.time())
			if h and (not mieux or h.t > mieux.t) then mieux, sur = h, x end
		end
	end
	if not mieux then return nil end
	local texte = M.TOURNANTS[mieux.quoi].confidence:gsub("[@#]", { ["@"] = sur.surnom, ["#"] = fiche(ami).surnom })
	return { texte = texte, sur = sur.nom }
end

-- C'est dit : la nouvelle n'en est plus une, et se confier soulage.
function M.confie(bot, sur)
	local l = lien(bot, sur)
	local h = M.nouvelle(l, os.time())
	if not h then return end
	h.dit = true
	if l.v.chamaille then l.v.chamaille = math.max(0, l.v.chamaille - 15) end
	if l.v.jalousie then l.v.jalousie = math.max(0, l.v.jalousie - 15) end
end

-- Pour l'administratrice (/amebots liens) : « Galène : c'est ta grande amie [amitié 70] — amitie il y a 2 j ».
local NOMS = { coup_de_coeur = "coup de cœur", aveu = "amour réciproque", rupture = "rupture", amitie = "devenus amis",
	brouille = "brouille", paix = "paix faite", respect = "respect entre rivaux", jalousie = "jalousie" }
function M.cahier(bot)
	local t = {}
	for _, x in ipairs(amebots.fiches.liste) do
		if possible(bot, x.nom) then
			local l, v = lien(bot, x.nom), {}
			for _, s in ipairs(M.SENTIMENTS) do
				if (l.v[s.cle] or 0) >= 1 then v[#v + 1] = ("%s %d"):format(s.nom, math.floor(l.v[s.cle] + 0.5)) end
			end
			local h = (l.histoire or {})[1]
			if #v > 0 or h then
				t[#t + 1] = x.surnom .. " : " .. (#v > 0 and table.concat(v, ", ") or "plus rien")
					.. (h and (" — %s, il y a %d j"):format(NOMS[h.quoi], math.floor((os.time() - h.t) / JOUR)) or "")
			end
		end
	end
	return t
end

function M.sujet_avec(bot, autre) return possible(bot, autre) and M.sujet(lien(bot, autre)) or nil end

return M
