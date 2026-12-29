-- Souvenirs des bots (docs/SPEC.md §8) : faits retenus (champ « memoire » d'une décision), 60 par bot, 200 caractères,
-- importance 1 (2 si le texte nomme un bot ou un repère). Sélection : la pertinence (mots communs avec l'événement)
-- domine, puis l'importance, puis la récence (un vieux souvenir utile passe avant un récent sans rapport) ; 6 au plus.
-- Persistants (mod storage). La sélection est une logique pure (M.selectionner).
local M = {}

local MAX = 60
local VIDES = {}
for m in ("les des est une que qui pour dans avec sur pas mais son ses tes mes aux par vers tout plus bien "
	.. "cette elle ils nous vous leur sont ont fait faire the and you"):gmatch("%a+") do VIDES[m] = true end

local function mots(texte)
	local t = {}
	for m in amebots.normaliser(texte):gmatch("[%w]+") do
		if #m >= 3 and not VIDES[m] then t[m] = true end -- « fer » compte ; « or » (2 lettres) non
	end
	return t
end

-- liste : { { t, texte, importance } } ; renvoie les textes des n meilleurs (ordre déterministe). pertinents :
-- seulement ceux qui ont un mot commun avec l'événement (les leçons du carnet).
function M.selectionner(liste, evenement, maintenant, n, pertinents)
	local cibles = mots(evenement)
	local notes = {}
	for i, s in ipairs(liste) do
		local communs = 0
		for m in pairs(mots(s.texte)) do if cibles[m] then communs = communs + 1 end end
		local recence = 1 / (1 + (maintenant - s.t) / 86400)
		if communs > 0 or not pertinents then
			notes[#notes + 1] = { s = s, i = i, note = (2 * communs + 1) * s.importance * (0.5 + 0.5 * recence) }
		end
	end
	table.sort(notes, function(a, b)
		if a.note ~= b.note then return a.note > b.note end
		return a.i > b.i
	end)
	local t = {}
	for k = 1, math.min(n or 6, #notes) do t[k] = notes[k].s.texte end
	return t
end

local function cle(bot) return "mem:" .. bot end

function M.liste(bot)
	return amebots.aides.lire(cle(bot)) or {}
end

function M.ajouter(bot, texte)
	if texte == "" then return end
	local importance = 1
	local n = amebots.normaliser(texte)
	for _, f in ipairs(amebots.fiches.liste) do
		if n:find(amebots.normaliser(f.surnom), 1, true) then importance = 2 end
	end
	for nom in pairs(amebots.zones.reperes()) do
		if n:find(amebots.normaliser(nom), 1, true) then importance = 2 end
	end
	local liste = M.liste(bot)
	liste[#liste + 1] = { t = os.time(), texte = texte, importance = importance }
	while #liste > MAX do
		local moins = 1
		for i, s in ipairs(liste) do
			if s.importance < liste[moins].importance then moins = i end
		end
		table.remove(liste, moins)
	end
	amebots.aides.ecrire(cle(bot), liste)
end

-- Sa répartie à une question bizarre, trouvée en en débattant (SPEC §6.7) : rangée avec la question, dont les mots la
-- rappelleront ; la dernière trouvée remplace la précédente.
function M.repartie(bot, question, replique)
	local function nu(s) return amebots.normaliser(s):gsub("[^%w]+", " "):trim() end
	local dite = nu(replique)
	if dite == "" or nu(question):find(dite, 1, true) then return end -- la question recopiée n'est pas une réponse
	local debut, liste = ("À « %s », ma réplique : "):format(question), {}
	for _, s in ipairs(M.liste(bot)) do
		if s.texte:sub(1, #debut) ~= debut then liste[#liste + 1] = s end
	end
	amebots.aides.ecrire(cle(bot), liste)
	M.ajouter(bot, debut .. replique)
end

function M.oublier(bot) amebots.stockage:set_string(cle(bot), "") end

return M
