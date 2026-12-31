-- Journal de décisions (docs/SPEC.md §8, §13) : pour chaque appel, déclencheur, priorité, modèle, tailles du prompt,
-- prompt complet, sortie brute, décision validée ou erreur, résultat, durées. Les prompts et réponses du modèle ne
-- vont QUE là, jamais dans debug.txt (CLAUDE.md §5). Stockage : mod storage, anneau de amebots_journal_entrees
-- entrées par bot (pas de fichier : un mod autorisé au HTTP ne peut pas écrire dans son dossier, constaté au J3).
local M = {}

local function cle(bot, i) return "jdec:" .. bot .. ":" .. i end

function M.noter(bot, entree)
	local st, max = amebots.stockage, amebots.cfg.journal_entrees
	local n = st:get_int(cle(bot, "n")) + 1
	entree.n = n
	st:set_string(cle(bot, n % max), core.write_json(entree))
	st:set_int(cle(bot, "n"), n)
	return entree
end

-- Remplace une entrée encore dans l'anneau (complétée après coup : décision, résultat).
function M.completer(bot, entree)
	if not entree.n then return end -- une habitude (esprit/habitudes.lua) : elle ne chasse pas les vraies décisions
	amebots.aides.ecrire(cle(bot, entree.n % amebots.cfg.journal_entrees), entree)
end

-- Les n dernières entrées d'un bot, de la plus récente à la plus ancienne.
function M.derniers(bot, n)
	local st, max = amebots.stockage, amebots.cfg.journal_entrees
	local dernier, t = st:get_int(cle(bot, "n")), {}
	for i = dernier, math.max(1, dernier - math.min(n, max) + 1), -1 do
		local lu = st:get_string(cle(bot, i % max))
		local e = lu ~= "" and core.parse_json(lu)
		if e and e.n == i then t[#t + 1] = e end
	end
	return t
end

return M
