-- Fiches des personnages (bots/personas/*.md) : lecture, validation, recherche d'un bot par nom ou surnom.
-- Logique pure : M.analyser(texte) et M.trouver(fiches, texte) se testent sans moteur. Les fiches sont des DONNÉES :
-- jamais exécutées (CLAUDE.md §5).
local M = {}

M.CHAMPS = { "nom", "surnom", "genre", "metier", "privileges", "deplacement", "outils", "competences", "modele",
	"ollama", "generosite", "couleur", "repli", "repli_en" }

-- Modèle d'Ollama propre au personnage (champ ollama:), avec son étiquette : « gemma3:4b ». /api/tags nomme les
-- modèles avec leur étiquette ; un nom sans étiquette ne serait jamais reconnu présent (docs/SPEC.md §5.4).
function M.modele_valide(s)
	return #s <= 100 and s:match("^[%w][%w%._/%-]*:[%w][%w%._%-]*$") ~= nil
end
-- Sentiments qu'une fiche peut déclarer (l'amour, lui, ne se décrète pas : il naît en jeu).
M.SENTIMENTS = { amitie = true, chamaille = true, jalousie = true, rivalite = true }
local LISTES = { appels = true, privileges = true, deplacement = true, outils = true, competences = true }

local ACCENTS = {
	["à"] = "a", ["â"] = "a", ["ä"] = "a", ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e", ["î"] = "i",
	["ï"] = "i", ["ô"] = "o", ["ö"] = "o", ["ù"] = "u", ["û"] = "u", ["ü"] = "u", ["ç"] = "c", ["À"] = "a",
	["Â"] = "a", ["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Î"] = "i", ["Ô"] = "o", ["Ù"] = "u", ["Û"] = "u",
	["Ç"] = "c",
}

-- Minuscules sans accents : « Galène », « GALENE » et « galène » se valent (adressage, /stop <bot>).
function M.normaliser(s)
	s = tostring(s or ""):gsub("[\195][\128-\191]", function(c) return ACCENTS[c] or c end)
	return s:lower():trim()
end

local function valeur(v)
	v = v:trim()
	return v:match('^"(.*)"$') or v
end

-- Texte d'une fiche -> table { nom, surnom, …, appels = {…}, sections = { Voix = "…", … }, occupe = {…},
-- occupe_en = {…} }, ou nil, erreur.
function M.analyser(texte)
	local entete, corps = texte:match("^%-%-%-\n(.-)\n%-%-%-\n(.*)$")
	if not entete then return nil, "en-tête --- … --- absent" end
	local f = { sections = {} }
	for ligne in entete:gmatch("[^\n]+") do
		local cle, v = ligne:match("^([%w_]+):%s*(.*)$")
		if cle then
			if LISTES[cle] then f[cle] = {}
				for item in v:gmatch("[^,]+") do f[cle][#f[cle] + 1] = valeur(item) end
			else
				f[cle] = valeur(v)
			end
		end
	end
	for _, champ in ipairs(M.CHAMPS) do
		if f[champ] == nil or f[champ] == "" then return nil, "champ manquant : " .. champ end
	end
	if not f.nom:match("^AmeBot%-[%w]+$") then return nil, "nom invalide : " .. f.nom end
	if not M.modele_valide(f.ollama) then return nil, "modèle Ollama invalide (nom:étiquette attendu) : " .. f.ollama end
	f.appels = f.appels or {}
	-- tempérament (facultatif) : « peur 1.5, colere 0.6 », multiplicateurs de humeur.lua, de 0 à 2 (1 : normal)
	local temperament = {}
	for item in (f.temperament or ""):gmatch("[^,]+") do
		local emotion, n = item:match("^%s*(%a+)%s+([%d%.]+)%s*$")
		n = tonumber(n)
		if not n or n > 2 then return nil, "tempérament invalide (« peur 1.5 », de 0 à 2) : " .. item end
		temperament[emotion] = n
	end
	f.temperament = temperament
	-- lit (facultatif) : « offert », il ne fabrique pas le sien, il le reçoit et le pose (corps/lit.lua)
	if f.lit and f.lit ~= "offert" then return nil, "lit : « offert », ou rien" end
	-- débrouillardise (facultatif, de 1 à 5) : essais avant de comprendre seul un outil inconnu (carnet.lua, SPEC §7.9)
	f.debrouillardise = tonumber(f.debrouillardise or 3)
	if not f.debrouillardise or f.debrouillardise < 1 or f.debrouillardise > 5 then
		return nil, "débrouillardise invalide (de 1 à 5)"
	end
	-- liens (facultatif) : « Inge amitie 60, le Chef rivalite 40 », fond de caractère de relations.lua, de 0 à 100.
	local liens = {}
	for item in (f.liens or ""):gmatch("[^,]+") do
		local qui, sentiment, n = item:match("^%s*(.-)%s+(%a+)%s+(%d+)%s*$")
		n = tonumber(n)
		if not n or n > 100 or not M.SENTIMENTS[sentiment] then
			return nil, "lien invalide (« Inge amitie 60 », de 0 à 100) : " .. item
		end
		liens[#liens + 1] = { qui = qui, sentiment = sentiment, n = n }
	end
	f.liens_declares, f.liens = liens, {}
	local titre
	for ligne in (corps .. "\n"):gmatch("(.-)\n") do
		local t = ligne:match("^## (.+)$")
		if t then titre = t; f.sections[t] = {}
		elseif titre then table.insert(f.sections[titre], ligne) end
	end
	for t, lignes in pairs(f.sections) do f.sections[t] = table.concat(lignes, "\n"):trim() end
	local function phrases(section)
		local t = {}
		for p in (f.sections[section] or ""):gmatch("%- ([^\n]+)") do t[#t + 1] = p end
		return t
	end
	f.occupe, f.occupe_en = phrases("Occupé"), phrases("Occupé (en)")
	return f
end

-- Charge toutes les fiches d'un dossier. lister(dossier) -> noms de fichiers ; lire(chemin) -> texte.
-- Renvoie { liste = { fiche… } triée par nom, par_nom = { [nom] = fiche } }, erreurs.
function M.charger(dossier, lister, lire)
	local fiches, erreurs = { liste = {}, par_nom = {} }, {}
	local noms = {}
	for _, fichier in ipairs(lister(dossier)) do
		if fichier:match("%.md$") then noms[#noms + 1] = fichier end
	end
	table.sort(noms)
	for _, fichier in ipairs(noms) do
		local f, err = M.analyser(lire(dossier .. "/" .. fichier) or "")
		if not f then
			erreurs[#erreurs + 1] = fichier .. " : " .. err
		elseif f.nom .. ".md" ~= fichier then
			erreurs[#erreurs + 1] = fichier .. " : le nom (" .. f.nom .. ") doit être celui du fichier"
		else
			fiches.liste[#fiches.liste + 1] = f
			fiches.par_nom[f.nom] = f
		end
	end
	for _, f in ipairs(fiches.liste) do -- les liens nomment les autres par leur surnom : résolus une fois tous lus
		for _, l in ipairs(f.liens_declares) do
			local autre = M.trouver(fiches, l.qui)
			if autre and autre ~= f then
				f.liens[autre.nom] = f.liens[autre.nom] or {}
				f.liens[autre.nom][l.sentiment] = l.n
			else
				erreurs[#erreurs + 1] = f.nom .. " : lien avec un bot inconnu : " .. l.qui
			end
		end
	end
	return fiches, erreurs
end

-- Un bot désigné par son nom, son surnom ou un de ses appels (casse et accents ignorés), ou nil.
function M.trouver(fiches, texte)
	local cle = M.normaliser(texte)
	if cle == "" then return nil end
	for _, f in ipairs(fiches.liste) do
		if M.normaliser(f.nom) == cle or M.normaliser(f.surnom) == cle then return f end
		for _, a in ipairs(f.appels) do
			if M.normaliser(a) == cle then return f end
		end
	end
	return nil
end

return M
