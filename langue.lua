-- Langue d'un message humain (docs/SPEC.md §6.5) : français ou anglais, détectée localement, jamais par le modèle.
-- Ordre (même méthode que chester/lang.lua) : mots outils et accents du texte, puis langue du client du joueur, puis
-- français. Entre bots, toujours français.
local M = {}

local FR, EN = {}, {}
for w in ([[le la les un une des du de au aux est sont je tu il elle nous vous ils c ca cest j suis es sommes etes
pas ne quoi pourquoi comment quel quelle quels ou avec pour dans sur stp svp merci bonjour salut bonsoir coucou oui
mais donc tres bien fais faire peux peut veux veut va vas viens construis creuse moi toi ton ta tes mon ma mes notre
votre qui que quand combien ici]]):gmatch("%S+") do
	FR[w] = true
end
for w in ([[the an is are am do does did i you he she we they it what whats where why which how who when please pls
plz can could would will my your our this that have has hello hi thanks thank yes not and but very good make build
dig come go here there im youre dont cant]]):gmatch("%S+") do
	EN[w] = true
end

-- Scores (français, anglais) d'un texte. normaliser : minuscules sans accents (fiches.normaliser).
function M.scores(texte, normaliser)
	texte = tostring(texte or ""):gsub("[%w_]+:[%w_]+", " ") -- identifiants « mod:objet » : anglais, pas la langue
	local fr, en = 0, 0
	if texte:find("[\195][\160-\191]") then fr = fr + 2 end -- lettres accentuées (à … ÿ)
	for w in normaliser(texte):gsub("\226\128\153", "'"):gsub("'", " "):gmatch("%w+") do
		if FR[w] then fr = fr + 1 elseif EN[w] then en = en + 1 end
	end
	return fr, en
end

-- Langue du client d'un joueur connecté : "fr" pour un client français, "en" pour les autres (le moteur n'a pas de
-- traduction anglaise : un client en anglais envoie un lang_code vide, leçon de chester) ; nil s'il n'est pas là.
function M.client(nom)
	local info = nom and core.get_player_information and core.get_player_information(nom)
	if not info then return nil end
	local code = info.lang_code or ""
	return code:sub(1, 2) == "fr" and "fr" or "en"
end

-- "fr" ou "en".
function M.detecter(texte, nom, normaliser)
	local fr, en = M.scores(texte, normaliser)
	if fr > en then return "fr" elseif en > fr then return "en" end
	return M.client(nom) or "fr"
end

return M
