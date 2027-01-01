-- Dialogue (docs/SPEC.md §6, §9.3, §9.4) : chat entendu, adressage, politique déterministe AVANT le modèle, parole
-- publique des bots (nettoyage, filtre « jamais humain », budgets), bus entre bots, anti-boucle.
-- Le statut vient du nom authentifié de l'expéditeur, jamais du contenu. Le texte d'un joueur ordinaire n'est ni
-- gardé ni transmis au modèle : seule l'interpellation est détectée, pour la phrase fixe « occupé » de sa fiche.
local langue = dofile(amebots.modpath .. "/langue.lua")

local M = { langue = langue }
local S = core.get_translator("amebots")

local CONVERSATION_MAX, CONVERSATION_DUREE, CONVERSATION_PROMPT = 20, 600, 10
local REPONSE_DELAI = 60       -- qui répond dans la minute à un bot qui vient de lui parler s'adresse à ce bot
local OCCUPE_DELAI = 120       -- une phrase « occupé » par joueur et par bot toutes les 2 minutes
local CONFIANCE_MAX, CONFIANCE_SILENCE = 3, 60 -- interpellations par minute d'un joueur de confiance, puis silence
local ESPACE_BOT = 15          -- secondes entre deux phrases d'un même bot (hors réponses à l'admin et à la confiance)
local INITIATIVE_DELAI = 300   -- parole spontanée : une toutes les 5 minutes par bot au plus
local INITIATIVE_VIVE = 100    -- le même délai pour qui ressent une émotion vive (humeur.lua, 60 ou plus)
local FIL_FERME = 300          -- un fil trop long entre deux bots est clos 5 minutes

-- Réponse imposée par le filtre « jamais humain » (décision de l'administratrice, SPEC §6.6).
M.REINE = { fr = "La Reine m'a dit de ne rien dire…", en = "The Queen told me not to say anything…" }

local conversation, suivant = {}, 0 -- { id, t, auteur, statut, texte } : ADMIN, CONFIANCE, BOT seulement
local adresses = {}     -- [bot] = { [joueur] = t } : à qui ce bot vient de parler
local occupes = {}      -- [bot .. "|" .. joueur] = t
local appels = {}       -- [joueur de confiance] = { t, … }
local silences = {}     -- [joueur de confiance] = fin du silence
local paroles = {}      -- instants des phrases des bots (minute glissante)
local derniere = {}     -- [bot] = instant de sa dernière phrase
local initiatives = {}  -- [bot] = instant de sa dernière parole spontanée
local fils = {}         -- ["A|B"] = { n, t, ferme }
local tour = 0
local choix_occupe = {} -- [bot] = rang de la dernière phrase « occupé »

local maintenant = amebots.aides.maintenant

-- Normalisé pour l'adressage : minuscules sans accents, apostrophes droites.
local function norm(s) return amebots.normaliser((tostring(s or ""):gsub("\226\128\153", "'"))) end

local couper = amebots.esprit.decision.couper

-- Mots qui peuvent précéder un nom interpellé (« Salut Pioche », « ok Archi, … »), et mots des noms des bots
-- (« Pioche et Galène, venez ») : construits au premier usage.
local SALUTS = {}
for w in ("salut bonjour bonsoir coucou hey hello hi yo eh he dis dites ok okay merci bravo re oh ho alors allez "
	.. "bon et toi vous"):gmatch("%S+") do
	SALUTS[w] = true
end
local NOMS

local function mots_des_noms()
	if NOMS then return NOMS end
	NOMS = {}
	for _, f in ipairs(amebots.fiches.liste) do
		for _, terme in ipairs({ f.surnom, f.nom, unpack(f.appels or {}) }) do
			for w in norm(terme):gmatch("%w+") do NOMS[w] = true end
		end
	end
	return NOMS
end

local function bord(c) return c == "" or not c:match("%w") end

-- Positions où le terme apparaît comme mot entier dans n ; f(avant, apres) dit si l'occurrence compte.
local function occurrence(n, terme, f)
	if terme == "" then return false end
	local i = 1
	while true do
		local a, b = n:find(terme, i, true)
		if not a then return false end
		local avant, apres = n:sub(1, a - 1), n:sub(b + 1)
		if bord(avant:sub(-1)) and bord(apres:sub(1, 1)) and f(avant, apres) then return true end
		i = a + 1
	end
end

-- Le terme est-il présent comme mot entier ?
function M.mot(n, terme) return occurrence(n, terme, function() return true end) end

-- Le terme sert-il à interpeller ? En tête (après une salutation ou d'autres noms de bots), après « @ », ou en
-- apostrophe (« merci, pioche », « pioche ! ») ; « j'ai cassé ma pioche » n'interpelle personne.
function M.vocatif(n, terme)
	local noms = mots_des_noms()
	return occurrence(n, terme, function(avant, apres)
		if avant:match("@%s*$") then return true end
		local seul = true
		for w in avant:gsub("'", " "):gmatch("%w+") do
			if not SALUTS[w] and not noms[w] then seul = false end
		end
		if seul then return true end
		return avant:match(",%s*$") ~= nil and (apres:match("^%s*$") or apres:match("^%s*[,!?.:;]")) ~= nil
	end)
end

local COLLECTIF = { "les bots", "amebots", "les amebots", "les robots", "the bots", "bots" }
-- Entre eux, un bot qui s'adresse à tout un groupe (il s'en approche, SPEC §6.8 ; personne n'est tenu de répondre).
local ENTRE_EUX = { "les amis", "mes amis", "tout le monde", "vous tous", "les gars", "l'equipe", "camarades" }

-- Bots interpellés par un texte (nom de compte n'importe où, ou surnom et appels en apostrophe), et vrai si le
-- texte s'adresse aux bots en général (« les bots, … »). sauf : nom d'un bot à ignorer (celui qui parle).
function M.interpelles(texte, sauf)
	local n = norm(texte)
	local t = {}
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= sauf then
			local oui = M.mot(n, norm(f.nom)) or M.vocatif(n, norm(f.surnom))
			for _, a in ipairs(f.appels or {}) do oui = oui or M.vocatif(n, norm(a)) end
			if oui then t[#t + 1] = f end
		end
	end
	local collectif = false
	for _, c in ipairs(COLLECTIF) do collectif = collectif or M.vocatif(n, c) end
	return t, collectif
end

local ARRET = { "stop", "arrete", "arretez", "pause", "on arrete", "ca suffit" }

-- Mot-clé d'arrêt (SPEC §9.3) ?
function M.arret_demande(texte)
	local n = norm(texte)
	for _, w in ipairs(ARRET) do if M.mot(n, w) then return true end end
	return false
end

-- Phrases qui affirment être humain ou nient être une IA, un robot, un programme (FR/EN), normalisées.
local HUMAIN = {}
local function combiner(debuts, milieux, fins)
	for _, d in ipairs(debuts) do
		for _, m in ipairs(milieux) do
			for _, f in ipairs(fins) do
				HUMAIN[#HUMAIN + 1] = " " .. (d .. " " .. m .. " " .. f):gsub("%s+", " ") .. " "
			end
		end
	end
end
combiner({ "je suis", "j suis", "moi je suis" },
	{ "", "un", "une", "un vrai", "une vraie", "un simple", "une simple", "un etre" },
	{ "humain", "humaine", "personne", "etre humain" })
combiner({ "je ne suis qu", "je suis qu" }, { "un", "une" }, { "humain", "humaine", "homme", "femme", "etre humain" })
combiner({ "nous sommes", "on est" }, { "", "des", "de vrais" }, { "humains", "humaines", "humain" })
combiner({ "je ne suis pas", "je suis pas", "j suis pas", "chuis pas", "je ne suis point" }, { "", "un", "une" },
	{ "ia", "i a", "robot", "bot", "programme", "machine", "ordinateur", "intelligence artificielle", "androide",
		"automate", "algorithme", "llm" })
combiner({ "i m", "im", "i am" }, { "", "a", "a real", "an actual", "only a", "just a" },
	{ "human", "person", "human being" })
combiner({ "we are", "we re" }, { "", "real" }, { "human", "humans" })
combiner({ "i m not", "im not", "i am not", "i ain t" }, { "", "a", "an" },
	{ "ai", "a i", "bot", "robot", "program", "machine", "computer", "artificial intelligence", "llm" })

-- Le bot dit-il être humain (ou ne pas être une IA) ? Filtre déterministe (SPEC §6.4), testé.
function M.pretend_humain(texte)
	local s = " " .. norm(texte):gsub("'", " "):gsub("[^%w]+", " ") .. " "
	for _, h in ipairs(HUMAIN) do
		if s:find(h, 1, true) then return true end
	end
	return false
end

-- « Es-tu une IA ? » → « Non, je suis un ouvrier. » : la phrase seule ne dit rien de faux, la question, si (vrai
-- Ollama, 2026-12-28, Treuil). Demander s'il est une machine, ou s'il est humain, puis répondre non, ou oui.
local TU_ES = { "tu es", "t es", "es tu", "etes vous", "vous etes", "you are", "you re", "are you", "u are", "r u",
	"parle a", "parler a", "parle avec", "talking to", "speaking to", "talk to" }
local MACHINE = { "ia", "intelligence artificielle", "robot", "robots", "bot", "bots", "programme", "machine",
	"ordinateur", "algorithme", "automate", "chatgpt", "llm", "pnj", "npc", "ai", "program", "computer",
	"artificial intelligence" }
local PERSONNE = { "humain", "humaine", "humains", "vraie personne", "vrai joueur", "vraie joueuse", "etre humain",
	"human", "real person", "real player", "person" }
local NON = { "non", "nan", "nope", "no", "pas du tout", "absolument pas", "certainement pas", "bien sur que non",
	"evidemment que non", "surement pas", "jamais", "never", "not at all", "of course not", "certainly not", "nah" }
local OUI = { "oui", "ouais", "ouaip", "yes", "yeah", "yep", "bien sur", "evidemment", "of course", "sure", "exact",
	"exactement", "absolument", "certainement", "tout a fait" }
local ARTICLES = { "", "un ", "une ", "un vrai ", "une vraie ", "vraiment un ", "vraiment une ", "vraiment ",
	"juste un ", "juste une ", "en fait un ", "en fait une ",
	"a ", "an ", "a real ", "really a ", "really an ", "really ", "just a ",
	"just an ", "une sorte de ", "des " }

local function mots_nus(s) return " " .. norm(s):gsub("[^%w]+", " "):trim() .. " " end

local function demande(q, noms)
	for _, d in ipairs(TU_ES) do
		for _, a in ipairs(ARTICLES) do
			for _, n in ipairs(noms) do
				if q:find(" " .. d .. " " .. a .. n .. " ", 1, true) then return true end
			end
		end
	end
	return false
end

-- La réponse commence-t-elle par un de ces mots ? Un nom (« Luffy0805, non ») ou une exclamation peut les précéder.
local function commence(reponse, mots, qui)
	local s = mots_nus(reponse)
	local nom = qui and mots_nus(qui) or " "
	if nom ~= " " and s:sub(1, #nom) == nom then s = s:sub(#nom) end
	for _, x in ipairs({ " ah ", " oh ", " hein ", " euh ", " mais ", " ben ", " bah ", " hm ", " ha ", " well " }) do
		if s:sub(1, #x) == x then s = s:sub(#x) end
	end
	for _, m in ipairs(mots) do if s:sub(1, #m + 2) == " " .. m .. " " then return true end end
	return false
end

-- Cette réponse à cette question revient-elle à se dire humain, ou à nier être une machine ? qui : à qui il répond.
function M.nie(question, reponse, qui)
	if M.pretend_humain(reponse) then return true end
	local q = mots_nus(question or "")
	if demande(q, MACHINE) then return commence(reponse, NON, qui) end
	return demande(q, PERSONNE) and commence(reponse, OUI, qui) and not commence(reponse, NON, qui)
end

-- Texte du modèle avant publication : sans lien ni identifiant « mod:objet » (remplacé par le nom en jeu s'il existe),
-- puis nettoyé (séquences d'échappement, contrôles, « / » en tête) et borné.
function M.nettoyer_sortie(texte)
	local s = tostring(texte or ""):gsub("https?://%S+", ""):gsub("www%.%S+", "")
	s = s:gsub("^%s*LANGUE%s*:%s*%S+%s*", ""):gsub("^—%s*", "") -- consigne recopiée (vrai Ollama, 2026-12-28)
	s = s:gsub("([%a_][%w_]*):([%a_][%w_]*)", function(mod, objet)
		local def = core.registered_items[mod .. ":" .. objet]
		return def and core.get_translated_string("fr", def.description or ""):match("^[^\n]*") or ""
	end)
	return amebots.esprit.decision.nettoyer(s, amebots.cfg.longueur_max_message)
end

local function present(f) return amebots.presence.entite.objet(f.nom) ~= nil end
-- Invoqué, son corps apparu ou non : un ordre ou un « stop » vaut déjà.
local function invoque(f) return amebots.etat.bot(amebots.e, f.nom).present end

-- Texte pour la détection de langue : sans les noms des bots (« Galène » n'est pas un indice de français).
local function pour_langue(texte)
	for _, f in ipairs(amebots.fiches.liste) do
		for _, nom in ipairs({ f.nom, f.surnom, f.surnom:lower(), unpack(f.appels or {}) }) do
			local i = nom ~= "" and texte:find(nom, 1, true)
			while i do
				texte = texte:sub(1, i - 1) .. " " .. texte:sub(i + #nom)
				i = texte:find(nom, 1, true)
			end
		end
	end
	return texte
end

local function langue_de(texte, joueur) return langue.detecter(pour_langue(texte), joueur, amebots.normaliser) end

-- Son prénom, dans sa couleur (administratrice, 2026-12-29) : un joueur ordinaire ne peut pas colorer le sien.
local function format(fiche, texte)
	local nom = core.colorize(fiche.couleur, amebots.aides.prenom(fiche))
	if core.format_chat_message then return core.format_chat_message(nom, texte) end
	return "<" .. nom .. "> " .. texte
end

-- Dit tout haut, et écrit dans debug.txt : le moteur n'y met que le chat des joueurs (« CHAT: <nom> … »), et elle
-- voulait lire aussi celui des bots (administratrice, 2027-01-01). « CHAT: » trouve les deux.
local function publier(fiche, texte)
	core.chat_send_all(format(fiche, texte))
	core.log("action", ("[amebots] CHAT: <%s> %s"):format(amebots.aides.prenom(fiche), texte))
end

local function ajouter_ligne(auteur, statut, texte)
	suivant = suivant + 1
	table.insert(conversation, { id = suivant, t = maintenant(), auteur = auteur, statut = statut, texte = texte })
	while #conversation > CONVERSATION_MAX do table.remove(conversation, 1) end
	return suivant
end

-- Bloc « conversation » du prompt : 10 dernières lignes de moins de 10 minutes (sauf la ligne déjà dans
-- l'événement), 1 500 caractères au plus, les plus récentes gardées.
function M.conversation_texte(sauf_id)
	local t, total, limite = {}, 0, maintenant() - CONVERSATION_DUREE
	for i = #conversation, 1, -1 do
		local l = conversation[i]
		if l.t < limite or #t >= CONVERSATION_PROMPT then break end
		if l.id ~= sauf_id then
			local ligne = ("[%s] %s : %s"):format(l.statut, l.auteur, l.texte)
			if total + #ligne > 1500 then break end
			total = total + #ligne + 1
			table.insert(t, 1, ligne)
		end
	end
	return table.concat(t, "\n")
end

-- Le bot le plus concerné par un message (mots-clés métier), sinon à tour de rôle, parmi les bots présents.
local function choisir(texte, liste)
	local candidats, meilleur, score_max = {}, nil, 0
	for _, f in ipairs(liste or amebots.fiches.liste) do
		if present(f) then
			candidats[#candidats + 1] = f
			local s = amebots.esprit.prompt.score_metier(f, texte)
			if s > score_max then meilleur, score_max = f, s end
		end
	end
	if meilleur or #candidats == 0 then return meilleur end
	tour = tour + 1
	return candidats[(tour - 1) % #candidats + 1]
end

-- Le bot qui vient de parler à ce joueur (moins d'une minute), s'il y en a un.
local function interlocuteur_recent(joueur, t)
	local qui, quand = nil, -math.huge
	for _, f in ipairs(amebots.fiches.liste) do
		local q = (adresses[f.nom] or {})[joueur]
		if q and t - q <= REPONSE_DELAI and q > quand then qui, quand = f, q end
	end
	return qui
end

-- Joueur ordinaire : phrase fixe de la fiche, adressée à lui, une fois toutes les 2 minutes par bot ; aucun appel
-- au modèle, aucune action, rien de gardé.
local function occupe(f, joueur, texte, t)
	if not present(f) then return end
	local k = f.nom .. "|" .. joueur
	if t - (occupes[k] or -math.huge) < OCCUPE_DELAI then return end
	occupes[k] = t
	local en = langue_de(texte, joueur) == "en"
	local liste = en and #f.occupe_en > 0 and f.occupe_en or f.occupe
	if #liste == 0 then return end
	choix_occupe[f.nom] = (choix_occupe[f.nom] or 0) % #liste + 1
	publier(f, joueur .. ", " .. liste[choix_occupe[f.nom]])
end

-- Joueur de confiance trop pressant (plus de 3 interpellations en une minute) : phrase fixe, puis silence 60 s.
local function trop_bavard(joueur, t)
	if (silences[joueur] or 0) > t then return true end
	local recents = {}
	for _, x in ipairs(appels[joueur] or {}) do if t - x < 60 then recents[#recents + 1] = x end end
	recents[#recents + 1] = t
	appels[joueur] = recents
	if #recents <= CONFIANCE_MAX then return false end
	silences[joueur] = t + CONFIANCE_SILENCE
	core.chat_send_player(joueur, S("Doucement : une chose à la fois. Les AmeBots t'écoutent à nouveau dans une minute."))
	return true
end

-- Un compliment ou un reproche touche le bot à qui il s'adresse (SPEC §7.7) : administratrice, confiance, autres bots
-- seulement ; un joueur ordinaire n'arrive jamais ici.
-- `de` : le bot qui parle (leur lien en est changé), ou nil pour un humain (un éloge fait des envieux, §7.8).
local function toucher(bot, texte, de)
	local ton = amebots.humeur.ton_de(norm(texte), M.mot)
	if not ton then return end
	amebots.humeur.evenement(bot, ton)
	if de then amebots.relations.evenement(bot, ton, de)
	elseif ton == "compliment" then amebots.relations.eloge(bot) end
end

local function evenement(nom, statut, texte, lng, commande)
	local tete = statut == "ADMIN" and ("[ADMIN] %s (la Reine) %s"):format(nom, commande and "t'ordonne" or "te parle")
		or ("[CONFIANCE] %s %s"):format(nom, commande and "t'ordonne" or "te parle")
	local quoi = statut == "ADMIN" and "RECADRAGE / ORDRE DE L'ADMINISTRATRICE : obéis."
		or "ORDRE D'UN JOUEUR DE CONFIANCE : obéis, dans les règles."
	return ("%s : « %s » — %s%s%s"):format(tete, couper(texte, 240), quoi, lng == "en"
		and " LANGUE : réponds en anglais (« dire » en anglais, English only)." or "", texte:find("%?%s*$")
		and " Champ « bizarre » : true si sa question est étrange ou t'embarrasse (tu en parleras à un collègue)." or "")
end

-- Un humain parle dans le chat public (register_on_chat_message). Renvoie toujours false : le message reste public.
function M.entendre(nom, message)
	if type(message) ~= "string" or message:sub(1, 1) == "/" then return false end
	local statut = amebots.statut(nom)
	if statut == "BOT" then return false end
	local texte = amebots.esprit.decision.nettoyer(message, 300)
	if texte == "" then return false end
	local t = maintenant()
	local cibles, collectif = M.interpelles(texte)
	if #cibles == 0 and not collectif then
		local recent = interlocuteur_recent(nom, t)
		if recent then cibles = { recent } end
	end
	if statut == "JOUEUR" then
		if #cibles == 0 and collectif then cibles = { choisir(texte) } end
		for _, f in ipairs(cibles) do occupe(f, nom, texte, t) end
		return false
	end
	-- Administratrice, joueur de confiance : entendus de tous les bots ; les fils entre bots sont rouverts.
	local id = ajouter_ligne(nom, statut, texte)
	fils = {}
	if #cibles == 0 and not collectif then return false end
	if statut == "CONFIANCE" and trop_bavard(nom, t) then return false end
	local lng = langue_de(texte, nom)
	local meta = { interlocuteur = nom, statut = statut, langue = lng, ligne = id, entendu = texte,
		question = texte:find("%?%s*$") and texte or nil }
	if M.arret_demande(texte) then
		-- Pause AVANT tout appel au modèle (SPEC §9.3) ; puis une seule réponse brève d'obéissance.
		local concernes = #cibles > 0 and cibles or amebots.fiches.liste
		local repond
		for _, f in ipairs(concernes) do
			if invoque(f) then
				amebots.admin.pauser(f, statut, nom, "arrêt demandé dans le chat")
				repond = repond or f
			end
		end
		if repond then
			meta.parole_seule = true
			amebots.esprit.declencher(repond.nom, 0, evenement(nom, statut, texte, lng)
				.. " Tu viens d'être mis en pause : réponds seulement, en une phrase, que tu obéis.", meta)
		end
		return false
	end
	if #cibles == 0 then cibles = { choisir(texte) } end
	for _, f in ipairs(cibles) do
		if invoque(f) then
			toucher(f.nom, texte)
			amebots.esprit.declencher(f.nom, statut == "ADMIN" and 0 or 1, evenement(nom, statut, texte, lng), meta)
		end
	end
	return false
end

-- /amebots ordre : même chemin qu'une interpellation, sans passer par le chat public.
function M.ordre(nom, statut, liste, texte)
	texte = amebots.esprit.decision.nettoyer(texte, 300)
	if texte == "" then return 0 end
	local lng = langue_de(texte, nom)
	local n = 0
	for _, f in ipairs(liste) do
		local meta = { interlocuteur = nom, statut = statut, langue = lng, entendu = texte,
			question = texte:find("%?%s*$") and texte or nil }
		if invoque(f) and amebots.esprit.declencher(f.nom, statut == "ADMIN" and 0 or 1,
				evenement(nom, statut, texte, lng, true), meta) then
			n = n + 1
		end
	end
	return n
end

-- Destinataire d'une phrase : un bot (champ « a » ou interlocuteur), ou un joueur connecté.
local function destinataire(nom, a, ctx)
	if a and a ~= "" then
		local f = amebots.trouver(a)
		if f and f.nom ~= nom then return { affiche = f.surnom, bot = f } end
		if core.get_player_by_name and core.get_player_by_name(a) then return { affiche = a, joueur = a } end
	end
	local i = ctx.interlocuteur
	if not i then return nil end
	local f = amebots.fiches.par_nom[i]
	if f then return f.nom ~= nom and { affiche = f.surnom, bot = f } or nil end
	return { affiche = i, joueur = i }
end

-- Comme deux personnes (SPEC §6.8) : il s'approche de celui, ou du groupe, à qui il parle, s'il n'a rien d'autre à
-- faire (ctx.libre) ; en causerie il y est déjà allé, ils se regardent.
local function aller_vers(fiche, cibles, ctx)
	local noms = {}
	for _, c in ipairs(cibles) do if c.nom ~= fiche.nom and present(c) then noms[#noms + 1] = c.nom end end
	if #noms == 0 then return end
	if ctx.libre and not ctx.causerie then amebots.approche.vers(fiche.nom, noms)
	else amebots.approche.se_regarder(fiche.nom, noms) end
end

-- Un bot a parlé : les autres l'entendent (bus) ; celui qu'il interpelle répond, tant que leur fil n'est pas trop long.
local function bus(fiche, texte, cible, ctx)
	local causerie = ctx.causerie
	local id = ajouter_ligne(fiche.surnom, "BOT", texte)
	local cibles, collectif
	if cible then cibles = { cible } else cibles, collectif = M.interpelles(texte, fiche.nom) end
	if #cibles == 0 then
		local n = norm(texte)
		for _, c in ipairs(ENTRE_EUX) do collectif = collectif or M.vocatif(n, c) end
	end
	aller_vers(fiche, #cibles == 0 and collectif and amebots.fiches.liste or cibles, ctx)
	local t = maintenant()
	for _, c in ipairs(cibles) do
		if c.nom ~= fiche.nom and present(c) then
			local k = fiche.nom < c.nom and (fiche.nom .. "|" .. c.nom) or (c.nom .. "|" .. fiche.nom)
			local fil = fils[k] or { n = 0, t = 0, ferme = 0 }
			if t - fil.t > FIL_FERME then fil.n = 0 end
			if t >= fil.ferme then
				fil.n, fil.t = fil.n + 1, t
				if fil.n > amebots.cfg.max_echanges_entre_bots then
					fil.n, fil.ferme = 0, t + FIL_FERME
					core.log("action", ("[amebots] fil %s ↔ %s clos 5 minutes (anti-boucle)"):format(fiche.surnom, c.surnom))
				else
					toucher(c.nom, texte, fiche.nom)
					local ev = ("[BOT] %s te dit : « %s »"):format(fiche.surnom, texte)
					if causerie then
						amebots.relations.causerie(fiche.nom, c.nom, causerie == "taquinerie")
						ev = ev .. amebots.causerie.suite(fil.n >= amebots.cfg.max_echanges_entre_bots,
							ctx.debat)
					end
					amebots.esprit.declencher(c.nom, 2, ev,
						{ interlocuteur = fiche.nom, statut = "BOT", ligne = id, causerie = causerie, debat = ctx.debat })
				end
			end
			fils[k] = fil
		end
	end
end

-- Budget de parole d'un bot à l'instant t, hors réponse à un humain : la raison du refus, ou nil.
local function budget_de_parole(nom, origine, t)
	if t - (derniere[nom] or -math.huge) < ESPACE_BOT then return "budget : une phrase par bot toutes les 15 s" end
	local recentes = {}
	for _, x in ipairs(paroles) do if t - x < 60 then recentes[#recentes + 1] = x end end
	paroles = recentes
	if #paroles >= amebots.cfg.max_messages_bots_minute then return "budget : phrases des bots par minute" end
	local delai = amebots.humeur.force(nom) >= 60 and INITIATIVE_VIVE or INITIATIVE_DELAI
	if origine == "initiative" and t - (initiatives[nom] or -math.huge) < delai then
		return "initiative : une toutes les 5 minutes"
	end
end

-- Ce bot peut-il engager une conversation maintenant ? Mêmes budgets que sa phrase : sinon le modèle est appelé pour
-- une parole aussitôt retenue, et la causerie s'arrête là (constaté par l'itest).
function M.peut_initier(nom)
	return budget_de_parole(nom, "initiative", maintenant()) == nil
end

-- Parole publique d'un bot (champ « dire »).
-- ctx : { origine = "humain" | "bot" | "initiative" | "groupe" (pour tous, n'appelle aucune réponse),
-- interlocuteur, langue, causerie, libre = rien d'autre à faire }.
-- Renvoie true, texte publié, filtré ; ou false, raison (rien à dire, budget).
function M.parler(nom, texte, a, ctx)
	ctx = ctx or {}
	local fiche = amebots.fiches.par_nom[nom]
	local s = M.nettoyer_sortie(texte)
	if s == "" then return false, "rien à dire" end
	local filtre = M.nie(ctx.question, s, ctx.interlocuteur)
	if filtre then
		core.log("action", "[amebots] " .. nom .. " : phrase remplacée par le filtre « jamais humain »")
		s = M.REINE[ctx.langue == "en" and "en" or "fr"]
	end
	local t = maintenant()
	if ctx.origine ~= "humain" then
		local raison = budget_de_parole(nom, ctx.origine, t)
		if raison then return false, raison end
	end
	local dest = ctx.origine ~= "groupe" and destinataire(nom, a, ctx) or nil
	if dest and not M.mot(norm(s), norm(dest.affiche)) then
		s = couper(dest.affiche .. ", " .. s, amebots.cfg.longueur_max_message)
	end
	publier(fiche, s)
	paroles[#paroles + 1] = t
	-- répondre à un humain ne lui prend pas la parole : sinon Sillon, qui venait de répondre à la Reine, ne pouvait
	-- rien dire au blessé qu'il allait soigner (scénario `soins`)
	if ctx.origine ~= "humain" then derniere[nom] = t end
	if ctx.origine == "initiative" then initiatives[nom] = t end
	if dest and dest.joueur then
		adresses[nom] = adresses[nom] or {}
		adresses[nom][dest.joueur] = t
	end
	if ctx.origine == "groupe" then ajouter_ligne(fiche.surnom, "BOT", s) else bus(fiche, s, dest and dest.bot, ctx) end
	return true, s, filtre
end

-- Pour les tests : tout oublier.
function M.reinitialiser()
	conversation, suivant, adresses, occupes, appels, silences = {}, 0, {}, {}, {}, {}
	paroles, derniere, initiatives, fils, tour, choix_occupe = {}, {}, {}, {}, 0, {}
end

function M.init()
	core.register_on_chat_message(function(nom, message) return M.entendre(nom, message) end)
end

return M
