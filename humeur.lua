-- Émotions simulées des bots (docs/SPEC.md §7.7) : six émotions de 0 à 100, nées de FAITS du jeu (table EVENEMENTS :
-- blessure, travail réussi ou raté, compliment, ennui…), amplifiées ou non par le tempérament de la fiche, qui
-- s'estompent avec le temps. Le modèle lit son humeur et ses causes (ton de sa phrase) et choisit l'émotion qu'il
-- MONTRE (bulle au-dessus de la tête) ; ce choix ne change pas l'humeur, sinon une colère s'entretiendrait seule.
-- L'humeur ne touche ni aux garde-fous, ni aux soupapes, ni à l'autorité : aucun de ces modules ne la lit (test
-- statique). Aucun texte de joueur ici : les causes sont des phrases fixes. Logique pure, sauf les sept
-- dernières fonctions (M.montrer, M.evenement, M.phrase, M.force, M.dominante, M.soulager, M.peine).
local M = {}

-- demi_vie : secondes pour perdre la moitié ; ordre fixe (départage deux émotions égales).
M.EMOTIONS = {
	{ cle = "peur", m = "inquiet", f = "inquiète", demi_vie = 420 },
	{ cle = "colere", m = "agacé", f = "agacée", demi_vie = 600 },
	{ cle = "tristesse", m = "triste", f = "triste", demi_vie = 900 },
	{ cle = "joie", m = "joyeux", f = "joyeuse", demi_vie = 900, positive = true },
	{ cle = "fierte", m = "fier", f = "fière", demi_vie = 1200, positive = true },
	{ cle = "ennui", m = "las", f = "lasse", demi_vie = 1800 },
}
local PAR_CLE = {}
M.CHOIX = { "neutre" } -- valeurs du champ « emotion » d'une décision
for _, e in ipairs(M.EMOTIONS) do
	PAR_CLE[e.cle] = e
	M.CHOIX[#M.CHOIX + 1] = e.cle
end

local MAX, VISIBLE, FORTE = 100, 20, 70 -- sous VISIBLE, l'émotion ne se dit pas ; « très » à partir de FORTE
local REPOS = 60  -- secondes avant que le même événement compte à nouveau
local BULLE = 25  -- une émotion qui monte d'au moins autant se montre aussitôt, sans attendre le modèle

-- cause : phrase fixe (@ : surnom d'un bot ou nom d'un outil, jamais un texte de joueur).
M.EVENEMENTS = {
	travail_reussi = { fierte = 25, joie = 15, cause = "tu as réussi « @ »" },
	travail_rate = { colere = 25, tristesse = 10, cause = "« @ » a échoué" },
	refus = { colere = 10, cause = "« @ » t'a été refusé" },
	blessure = { peur = 30, repos = 10, cause = "tu t'es fait mal" },
	malaise = { peur = 60, tristesse = 30, cause = "tu viens de faire un malaise" },
	malaise_ami = { tristesse = 25, peur = 15, cause = "@ a fait un malaise" },
	soigne = { joie = 35, cause = "@ t'a apporté à manger" },
	a_soigne = { fierte = 25, joie = 10, cause = "tu as soigné @" },
	compliment = { joie = 35, fierte = 25, cause = "on t'a fait un compliment" },
	reproche = { tristesse = 35, colere = 10, cause = "on t'a fait un reproche" },
	bavardage = { joie = 15, cause = "@ t'a parlé" },
	-- une fois par causerie : sinon la joie de parler donnerait sans fin envie de reparler
	empathie = { tristesse = 20, repos = 600, cause = "@ ne va pas bien" },
	joie_partagee = { joie = 10, repos = 600, cause = "@ t'a mis de bonne humeur" },
	pique = { joie = 10, colere = 10, cause = "@ t'a lancé une pique" },
	envie = { colere = 15, tristesse = 10, cause = "@ a eu droit aux éloges, pas toi" },
	livre = { joie = 20, cause = "@ t'a livré ce que tu attendais" },
	compris = { fierte = 35, joie = 15, cause = "tu as compris tout seul comment marche : @" },
	cadeau = { joie = 25, cause = "@ t'a fait un cadeau" },
	a_donne = { joie = 10, fierte = 5, cause = "tu as fait plaisir à @" },
	projet_fini = { fierte = 40, joie = 20, cause = "tu as mené à bout ton projet « @ »" },
	repas = { joie = 20, repos = 600, cause = "tu as bien mangé (@)" },
	homonyme = { fierte = 15, joie = 10, colere = 10, repos = 600, cause = "un joueur se fait appeler comme toi" },
	inactif = { ennui = 20, cause = "tu n'as rien à faire depuis un moment" },
}

-- Humeur vide, ou relue du stockage (le moteur écrit une table vide en null : les champs peuvent manquer).
function M.saine(h)
	h = type(h) == "table" and h or {}
	for _, k in ipairs({ "v", "causes", "vus" }) do h[k] = type(h[k]) == "table" and h[k] or {} end
	h.t = tonumber(h.t) or 0
	return h
end

-- Le temps passe : chaque émotion perd la moitié de sa force à chaque demi-vie.
function M.estomper(h, t)
	local dt = math.max(0, t - h.t)
	for _, e in ipairs(M.EMOTIONS) do
		local v = (tonumber(h.v[e.cle]) or 0) * 0.5 ^ (dt / e.demi_vie)
		if v < 1 then h.v[e.cle], h.causes[e.cle] = nil, nil else h.v[e.cle] = v end
	end
	h.t = t
end

-- Un événement arrive. temperament : { [émotion] = multiplicateur } ; force : multiplie l'événement (gravité d'une
-- blessure). Une émotion en chasse d'autres : la joie apaise la colère, la peur gâche la joie, tout chasse l'ennui.
-- Renvoie l'émotion qui a le plus monté et de combien, ou nil (événement inconnu, ou trop récent).
function M.ressentir(h, nom, t, temperament, sujet, force)
	local ev = M.EVENEMENTS[nom]
	if not ev then return nil end
	M.estomper(h, t)
	if h.vus[nom] and t - h.vus[nom] < (ev.repos or REPOS) then return nil end
	h.vus[nom] = t
	local cause = ev.cause:gsub("@", (tostring(sujet or ""):gsub("%%", "%%%%")))
	local forte, hausse = nil, 0
	for _, e in ipairs(M.EMOTIONS) do
		local plus = (ev[e.cle] or 0) * (force or 1) * ((temperament or {})[e.cle] or 1)
		if plus > 0 then
			for _, autre in ipairs(M.EMOTIONS) do
				local chasse = e.cle ~= "ennui" and (autre.cle == "ennui" or autre.positive ~= e.positive)
				if chasse and h.v[autre.cle] then h.v[autre.cle] = math.max(0, h.v[autre.cle] - plus / 2) end
			end
			h.v[e.cle] = math.min(MAX, (h.v[e.cle] or 0) + plus)
			h.causes[e.cle] = cause
			if plus > hausse then forte, hausse = e.cle, plus end
		end
	end
	return forte, hausse
end

-- Les deux émotions les plus fortes qui se voient, de la plus forte à la moins forte.
function M.dominantes(h)
	local t = {}
	for i, e in ipairs(M.EMOTIONS) do
		if (h.v[e.cle] or 0) >= VISIBLE then t[#t + 1] = { e = e, v = h.v[e.cle], i = i } end
	end
	table.sort(t, function(a, b)
		if a.v ~= b.v then return a.v > b.v end
		return a.i < b.i
	end)
	return { t[1], t[2] }
end

-- « très inquiète (tu t'es fait mal) et un peu fière (tu as réussi « descendre ») », ou nil si le bot est calme.
function M.decrire(h, genre, avec_causes)
	local t = {}
	for _, d in ipairs(M.dominantes(h)) do
		local mot = tostring(genre):find("^f") and d.e.f or d.e.m
		local niveau = d.v >= FORTE and "très " or (d.v < 45 and "un peu " or "")
		local cause = avec_causes and h.causes[d.e.cle]
		t[#t + 1] = niveau .. mot .. (cause and (" (" .. cause .. ")") or "")
	end
	return #t > 0 and table.concat(t, " et ") or nil
end

-- Mots d'un compliment ou d'un reproche (texte normalisé, mots entiers). Seulement pour qui parle au modèle :
-- administratrice, joueurs de confiance, autres bots ; dialogue.lua ne donne jamais ici le texte d'un joueur ordinaire.
local MOTS = {
	reproche = { "c'est nul", "c'est rate", "c'est moche", "tu es nul", "tu es nulle", "decu", "decue", "pas content",
		"pas contente", "mauvais travail", "tu me decois", "bad job", "disappointed" },
	compliment = { "merci", "bravo", "felicitations", "bon travail", "beau travail", "super travail", "joli travail",
		"bien joue", "c'est beau", "c'est magnifique", "c'est superbe", "thanks", "thank you", "well done", "good job" },
}

-- mot(texte normalisé, terme) : dialogue.mot. Renvoie "reproche", "compliment" ou nil.
function M.ton_de(n, mot)
	for _, quoi in ipairs({ "reproche", "compliment" }) do
		for _, m in ipairs(MOTS[quoi]) do if mot(n, m) then return quoi end end
	end
end

local function humeur(bot)
	local b = amebots.etat.bot(amebots.e, bot)
	b.humeur = M.saine(b.humeur)
	return b.humeur
end

-- Montre une émotion au-dessus de la tête du bot. cle vient parfois du modèle : une valeur inconnue ne montre rien.
function M.montrer(bot, cle)
	if amebots.cfg.emotions and PAR_CLE[cle] then amebots.presence.entite.bulle(bot, cle) end
end

function M.evenement(bot, nom, sujet, force)
	if not amebots.cfg.emotions then return end
	local fiche = amebots.fiches.par_nom[bot]
	-- « extraire filon » : un nom d'outil finissait dans son journal du soir (vrai Ollama, 2026-12-28)
	local cle, hausse = M.ressentir(humeur(bot), nom, os.time(), fiche and fiche.temperament,
		sujet and (sujet:gsub("_", " ")), force)
	if cle and hausse >= BULLE then M.montrer(bot, cle) end
end

-- Humeur d'un bot, en mots ; nil s'il est calme (ou émotions éteintes).
function M.phrase(bot, avec_causes)
	if not amebots.cfg.emotions then return nil end
	local h = humeur(bot)
	M.estomper(h, os.time())
	return M.decrire(h, amebots.normaliser(amebots.fiches.par_nom[bot].genre), avec_causes)
end

-- Son envie d'en parler (causerie.lua), 0 à 100 : son émotion la plus forte, quelle qu'elle soit ; l'ennui, moitié
-- moins (un bot sans travail est vite « très las » : il relancerait des causeries sans arrêt, constaté par l'itest).
function M.force(bot)
	if not amebots.cfg.emotions then return 0 end
	local h, force = humeur(bot), 0
	M.estomper(h, os.time())
	for _, d in ipairs(M.dominantes(h)) do force = math.max(force, d.e.cle == "ennui" and d.v / 2 or d.v) end
	return force
end

-- La clé de son émotion la plus forte, ou nil (calme).
function M.dominante(bot)
	if not amebots.cfg.emotions then return nil end
	local d = M.dominantes(humeur(bot))[1]
	return d and d.e.cle
end

-- En parler soulage : tout s'apaise d'un quart, l'ennui de moitié.
function M.soulager(bot)
	if not amebots.cfg.emotions then return end
	local v = humeur(bot).v
	for cle, n in pairs(v) do v[cle] = n * (cle == "ennui" and 0.5 or 0.75) end
end

-- Ne va-t-il pas bien ? (son émotion la plus forte est pénible) : les autres viennent lui parler (causerie.lua).
function M.peine(bot)
	if not amebots.cfg.emotions then return false end
	local d = M.dominantes(humeur(bot))[1]
	return d ~= nil and not d.e.positive
end

return M
