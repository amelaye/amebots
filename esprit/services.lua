-- Les services hors du serveur, et lequel répond à qui (SPEC §5.5). Un bot essaie, dans cet ordre, ceux que sa fiche
-- nomme (champs mammouth:, groq:, horde:) et dont l'administratrice a mis la clé ; en panne, saturés ou épuisés, le
-- suivant ; à la fin, Ollama (esprit/esprit.lua). Mammouth, lui, n'est remplacé qu'une fois épuisé (administratrice,
-- 2027-01-01 : « uniquement lorsque son quota Mammouth est épuisé ») : en panne, Ollama, comme pour les autres bots.
local distant = dofile(amebots.modpath .. "/esprit/distant.lua")
local M = {}

-- Le nom du service qui prend la suite de Mammouth pour ce bot, ou nil.
local function apres_mammouth(bot)
	for _, s in ipairs(M.liste) do if s ~= M.mammouth and s.modele(bot) then return s.nom end end
end

M.liste = {
	-- Payant, au plus 20 € par mois (administratrice, 2026-12-29) : le plafond du mois se règle chez Mammouth, celui du
	-- jour et par bot ici. Un modèle différent par bot.
	distant.nouveau({ cle = "mammouth", nom = "Mammouth", rappels = 12, suite = apres_mammouth }),
	distant.nouveau({ cle = "groq", nom = "Groq", reserve = true }),
	-- Des bénévoles prêtent leur machine : gratuit sans points jusqu'à 512 jetons par réponse quand elles sont chargées.
	-- Ceux de confiance seulement ; et tout de suite un refus plutôt qu'une file trop longue.
	distant.nouveau({ cle = "horde", nom = "AI Horde", reponse_max = 512, rappels = 12,
		options = '"horde":{"trusted_workers":true,"availability_mode":"fail_fast","include_reasoning":false}' }),
}
for _, s in ipairs(M.liste) do M[s.cle] = s end

function M.init(http)
	for _, s in ipairs(M.liste) do s.init(http, core.settings:get("amebots_" .. s.cle .. "_cle")) end
end

-- Les services de ce bot, dans l'ordre.
local function siens(bot)
	local t = {}
	for _, s in ipairs(M.liste) do if s.modele(bot) then t[#t + 1] = s end end
	return t
end
function M.nombre(bot) return #siens(bot) end

-- Ceux qui ont le droit de lui répondre : Mammouth seul, tant qu'il n'est pas épuisé.
local function ouverts(bot)
	local t = siens(bot)
	if t[1] == M.mammouth and not M.mammouth.epuise(bot) then return { M.mammouth } end
	return t
end

-- Le premier qui peut répondre tout de suite, ou nil. long : un appel génératif long (une conception).
function M.choisir(bot, priorite, long)
	for _, s in ipairs(ouverts(bot)) do if s.disponible(bot, priorite, long) then return s end end
end

-- Aucun tout de suite, mais l'un d'eux dans un instant ?
function M.bientot(bot, priorite, long)
	if M.choisir(bot, priorite, long) then return false end
	for _, s in ipairs(ouverts(bot)) do if s.bientot(bot, priorite, long) then return true end end
	return false
end

-- Celui dont il suit le rythme (amebots_<service>_intervalle), même quand Ollama le remplace.
function M.premier(bot) return siens(bot)[1] end
-- Fois où un ordre lui est redit tant qu'il ne l'a pas fini (4 par défaut : chez Groq, les appels sont comptés).
function M.rappels(bot)
	local s = M.premier(bot)
	return s and s.rappels or 4
end
function M.intervalle(bot)
	local s = M.premier(bot)
	return s and amebots.cfg[s.cle .. "_intervalle"] or 0
end

function M.allume()
	for _, s in ipairs(M.liste) do if s.allume() then return true end end
	return false
end

function M.etat()
	local t = {}
	for _, s in ipairs(M.liste) do
		local e = s.etat()
		if e ~= "" then t[#t + 1] = e end
	end
	return table.concat(t, "\n")
end

return M
