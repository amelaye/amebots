-- Vie propre (docs/SPEC.md §4.4, jalon J8) : la rêverie (un bot sans projet s'en invente 1 à 3) et le bilan (il tire
-- une leçon d'un travail long, ou raté). Deux appels génératifs (esprit/generatif.lua) : ils passent après toute
-- décision, un à la fois, espacés (amebots_reverie, amebots_bilan ; 0 : jamais). Le modèle invente, le Lua valide et
-- borne ; projets et leçons vont au carnet (carnet.lua). Et la page du soir (soir.lua). Rien ici ne touche au monde.
local M = {}

local BILAN_TRAVAIL = 60  -- secondes : un travail plus court et réussi n'apprend rien
local RESSAI = 600        -- après un échec du modèle

local BOTS = {}
for _, f in ipairs(amebots.fiches.liste) do BOTS[#BOTS + 1] = f.surnom end

local DEFS_REVERIE = {
	projets = { type = "objets", max = 3, requis = true, element = {
		nom = { type = "string", max = 40, requis = true }, but = { type = "string", max = 160, requis = true },
		lieu = { type = "lieu" }, cote = { type = "number", min = 1, max = 128 },
		avec = { type = "enum", valeurs = BOTS },
		etapes = { type = "textes", max = 6, long = 80, requis = true } } },
	envies = { type = "objets", max = 2, element = { objet = { type = "string", max = 80, requis = true },
		quantite = { type = "number", min = 1, max = 99 }, raison = { type = "string", max = 100 } } },
	annonce = { type = "string", max = 240 },
	sujets = { type = "textes", max = 3, long = 120 },
}
local DEFS_BILAN = { lecon = { type = "string", max = 160, requis = true }, sujet = { type = "string", max = 120 },
	methode = { type = "string", max = 60 }, etapes = { type = "textes", max = 6, long = 80 } }
local DEFS_SOIR = { titre = { type = "string", max = 60 }, texte = { type = "string", max = 900, requis = true } }

local function lire_prompt(nom)
	local f = io.open(amebots.modpath .. "/bots/generatif/" .. nom .. ".md")
	if not f then return "" end
	local t = f:read("*a")
	f:close()
	return (t:gsub("^%-%-%-.-\n%-%-%-\n", ""))
end
local PROMPTS = { reverie = lire_prompt("reverie"), bilan = lire_prompt("bilan"), soir = lire_prompt("soir") }

-- Un petit modèle recopie volontiers l'exemple de sa consigne (vrai Ollama, J11 : « La lampe du fond ») : ce n'est pas
-- une idée à lui, on ne la garde pas.
local function recopie(quoi, texte)
	local t = amebots.normaliser(texte or ""):gsub("%s+", " "):gsub("[%s%.]+$", "")
	if not M.consignes then
		M.consignes = {}
		for q, p in pairs(PROMPTS) do M.consignes[q] = amebots.normaliser(p):gsub("%s+", " ") end
	end
	return #t >= 8 and M.consignes[quoi]:find(t, 1, true) ~= nil
end

local esprit -- M.init
local a_tirer = {} -- [bot] = { outil, ok, raison, duree } : le dernier travail qui mérite un bilan

function M.init(e) esprit = e end

local function systeme(nom, quoi)
	local f = amebots.fiches.par_nom[nom]
	return ("%s\n\n# Toi\nTu es %s, %s des AmeBots.\n%s"):format(PROMPTS[quoi], f.surnom, f.metier,
		f.sections.Voix or "")
end

local function joindre(blocs)
	local t = {}
	for _, b in ipairs(blocs) do if b[2] and b[2] ~= "" then t[#t + 1] = "# " .. b[1] .. "\n" .. b[2] end end
	return table.concat(t, "\n\n")
end

local function textes(liste, n)
	local t = {}
	for i = math.max(1, #liste - n + 1), #liste do t[#t + 1] = "- " .. liste[i].texte end
	return table.concat(t, "\n")
end

-- Lit et valide la réponse. Renvoie l'objet propre, ou nil, erreur.
local function lire(defs, contenu)
	local ok, brut = pcall(core.parse_json, contenu)
	return esprit.decision.valider_args(defs, ok and brut or nil, true)
end

local function noter(nom, entree, resultat)
	if not entree then return end -- annulée avant l'envoi : rien au journal
	entree.resultat = resultat
	amebots.journal.completer(nom, entree)
end

-- Rêverie -----------------------------------------------------------------------------------------------------------
function M.rever(nom, etat, lieux, outils)
	local c = amebots.carnet.lire(nom)
	c.reverie = os.time()
	amebots.carnet.ecrire(nom, c)
	local anciens = {}
	for _, p in ipairs(c.projets) do anciens[#anciens + 1] = "- " .. p.nom end
	local lignes = {}
	for _, o in ipairs(outils.liste) do lignes[#lignes + 1] = outils.defs[o].ligne end
	local usr = joindre({ { "État", etat }, { "Ce que tu sais faire", table.concat(lignes, "\n") },
		{ "Tes derniers souvenirs", textes(esprit.memoire.liste(nom), 6) }, { "Tes leçons", textes(c.lecons, 5) },
		{ "Tes projets passés (fais autre chose)", table.concat(anciens, "\n") },
		{ "Consignes de la Reine (avant tout)", table.concat(amebots.consignes.pour(nom), "\n") } })
		.. "\n\nRéponds par l'objet JSON seul."
	esprit.generatif.demander(nom, "reverie", systeme(nom, "reverie"), usr,
		esprit.decision.schema_de(DEFS_REVERIE, lieux), function(ok, contenu, entree)
			local r, err
			if ok then r, err = lire(DEFS_REVERIE, contenu) else err = contenu end
			if not r then
				local cn = amebots.carnet.lire(nom)
				cn.reverie = os.time() - amebots.cfg.reverie + RESSAI
				amebots.carnet.ecrire(nom, cn)
				return noter(nom, entree, "rêverie sans suite : " .. tostring(err))
			end
			for _, s in ipairs(r.sujets or {}) do
				if not recopie("reverie", s) then amebots.carnet.penser_a(nom, s) end
			end
			local noms, premier = {}, nil
			for _, p in ipairs(r.projets) do
				local avec = p.avec and amebots.trouver(p.avec)
				p.avec = avec and avec.nom ~= nom and avec.nom or nil
				local x = not recopie("reverie", p.nom) and amebots.carnet.ajouter(nom, p) or nil
				if x then
					noms[#noms + 1] = x.nom
					if x.etat == "actif" then premier = premier or x end
				end
			end
			for _, v in ipairs(r.envies or {}) do -- un objet inconnu : une envie de moins, pas une rêverie perdue
				local id = amebots.savoir().resoudre(v.objet)
				if id then amebots.carnet.envier(nom, id, v.quantite or 1, v.raison) end
			end
			noter(nom, entree, #noms > 0 and ("projets : " .. table.concat(noms, ", ")) or "aucun projet retenu")
			if (r.annonce or "") ~= "" and #noms > 0 and not recopie("reverie", r.annonce) then
				amebots.dialogue.parler(nom, r.annonce, "", { origine = "initiative" })
			end
			if premier then
				esprit.declencher(nom, 3, ("TON PROJET « %s » : %s. Première étape : %s. Commence ; quand elle est faite : "
					.. "projet(avancer)."):format(premier.nom,
					(premier.but:gsub("%.+$", "")), (premier.etapes[1]:gsub("%.+$", ""))))
			end
		end)
end

-- Bilan -------------------------------------------------------------------------------------------------------------
-- Une tâche vient de finir (esprit.lua). Un échec apprend plus qu'une réussite : il n'est pas remplacé par elle.
function M.fin_de_tache(nom, outil, ok, raison, duree)
	if amebots.cfg.bilan <= 0 or (ok and duree < BILAN_TRAVAIL) then return end
	if ok and a_tirer[nom] and not a_tirer[nom].ok then return end
	a_tirer[nom] = { outil = outil, ok = ok, raison = raison, duree = duree }
end

function M.oublier(nom) a_tirer[nom] = nil end

-- Ce qu'il a fait, dans l'ordre : de quoi écrire une méthode (esprit.lua, noter_recent).
local TRACE_MAX, TRACE_LIGNE = 10, 140
local traces = {} -- [bot] = { ligne, … }
function M.tracer(nom, ligne)
	local t = traces[nom] or {}
	traces[nom] = t
	t[#t + 1] = amebots.esprit.prompt.couper(ligne, TRACE_LIGNE)
	if #t > TRACE_MAX then table.remove(t, 1) end
end

local function tirer(nom, etat)
	local w = a_tirer[nom]
	a_tirer[nom] = nil
	local c = amebots.carnet.lire(nom)
	c.bilan = os.time()
	amebots.carnet.ecrire(nom, c)
	local usr = joindre({ { "Ce que tu viens de faire", ("%s, %s après %d s%s"):format((w.outil:gsub("_", " ")),
		w.ok and "réussi" or "raté", w.duree, w.raison ~= "" and (" : " .. w.raison) or "") },
		{ "Ce que tu as fait, dans l'ordre", "- " .. table.concat(traces[nom] or {}, "\n- ") },
		{ "État", etat }, { "Leçons déjà dans ton carnet (ne les répète pas)", textes(c.lecons, 10) },
		{ "Tes méthodes", textes(amebots.carnet.methodes(nom), 8) } })
		.. (w.ok and "\n\nC'est réussi : n'oublie pas ta méthode (methode, etapes)." or "")
		.. "\n\nRéponds par l'objet JSON seul."
	esprit.generatif.demander(nom, "bilan", systeme(nom, "bilan"), usr, esprit.decision.schema_de(DEFS_BILAN),
		function(ok, contenu, entree)
			local r, err
			if ok then r, err = lire(DEFS_BILAN, contenu) else err = contenu end
			if not r then return noter(nom, entree, "bilan sans suite : " .. tostring(err)) end
			if not recopie("bilan", r.sujet) then amebots.carnet.penser_a(nom, r.sujet or "") end
			local id = not recopie("bilan", r.lecon) and amebots.carnet.retenir(nom, r.lecon) or nil
			-- une méthode naît d'une réussite ; d'un échec, il peut améliorer la sienne
			local m = not recopie("bilan", r.methode)
				and amebots.carnet.retenir_methode(nom, r.methode or "", r.etapes, w.ok) or nil
			noter(nom, entree, (id and ("leçon L%d"):format(id) or "pas de leçon") .. (m and (", méthode M%d"):format(m) or ""))
		end)
end

-- Journal du soir (soir.lua, SPEC §4.7) ----------------------------------------------------------------------------
-- rappel({ titre, texte }), ou rappel(nil) : la page garde alors ses seuls faits. Jamais « je suis humain » (§6.4).
function M.raconter(nom, faits, rappel)
	-- ce qu'il a pour de vrai : il racontait un Digtron qu'il n'a pas (vrai Groq, 2026-12-28)
	local sac = esprit.communs.defs.inventaire.executer(nom).resume .. "."
	local engin = esprit.engin(nom)
	local usr = joindre({ { "Ta journée", faits },
		{ "Ce que tu as vraiment", sac .. (engin and "\n" .. engin or "") },
		{ "Tes projets en cours", table.concat(amebots.carnet.lignes(nom),
		"\n") } }) .. "\n\nRéponds par l'objet JSON seul."
	esprit.generatif.demander(nom, "soir", systeme(nom, "soir"), usr, esprit.decision.schema_de(DEFS_SOIR),
		function(ok, contenu, entree)
			local r, err
			if ok then r, err = lire(DEFS_SOIR, contenu) else err = contenu end
			if r then
				r = { titre = amebots.carnet.propre(r.titre, 60), texte = amebots.carnet.propre(r.texte, 900) }
				if r.texte == "" then r, err = nil, "page vide"
				elseif recopie("soir", r.texte) then r, err = nil, "exemple recopié"
				elseif amebots.dialogue.pretend_humain(r.titre .. " . " .. r.texte) then r, err = nil, "se dit humain" end
			end
			noter(nom, entree, r and "journal du soir écrit" or "journal du soir sans récit : " .. tostring(err))
			rappel(r)
		end, { num_predict = 450 })
end

-- Chaque seconde, pour un bot actif dont aucune décision n'attend (esprit.pas). libre : il n'a pas de tâche en cours.
-- etat, lieux, outils : fonctions (rien n'est calculé si rien n'est dû).
function M.pas(nom, libre, etat, lieux, outils)
	if esprit.generatif.en_attente(nom) then return end
	local cfg, t = amebots.cfg, os.time()
	if not a_tirer[nom] and (cfg.reverie <= 0 or not libre) then return end
	local c = amebots.carnet.lire(nom)
	if a_tirer[nom] and cfg.bilan > 0 and t - (c.bilan or 0) >= cfg.bilan then return tirer(nom, etat()) end
	if libre and cfg.reverie > 0 and t - (c.reverie or 0) >= cfg.reverie and #amebots.carnet.vivants(c, t) == 0 then
		M.rever(nom, etat(), lieux(), outils())
	end
end

return M
