-- Appels génératifs (docs/SPEC.md §4.4, §5.2) : longs (conception d'un bâtiment ; plus tard rêverie et bilan), au plus
-- un en attente par bot, envoyés par la boucle de l'Esprit seulement quand aucune décision n'attend (un humain, un
-- événement de tâche passent avant : c'est leur priorité 4), dans le même plafond de requêtes simultanées. Prompt et
-- réponse vont au journal de décisions, jamais dans debug.txt. Une pause, un arrêt, une quarantaine les annulent.
local M = { attente = {} } -- [bot] = { sorte, systeme, utilisateur, schema, rappel, t }

-- rappel(ok, contenu_ou_raison) : appelé une fois, à la réponse, à l'échec ou à l'annulation.
function M.demander(bot, sorte, systeme, utilisateur, schema, rappel)
	M.annuler(bot, "remplacée par une nouvelle demande")
	M.attente[bot] = { sorte = sorte, systeme = systeme, utilisateur = utilisateur, schema = schema, rappel = rappel,
		t = core.get_us_time() / 1e6 }
end

function M.annuler(bot, raison)
	local a = M.attente[bot]
	M.attente[bot] = nil
	if a then a.rappel(false, raison or "interrompu") end
end

function M.en_attente(bot) return M.attente[bot] ~= nil end

-- Prochaine demande : la plus ancienne (puis par nom de bot : déterministe).
local function prochaine()
	local choix
	for bot, a in pairs(M.attente) do
		if not choix or a.t < choix.a.t or (a.t == choix.a.t and bot < choix.bot) then choix = { bot = bot, a = a } end
	end
	return choix
end

-- Appelé par la boucle de l'Esprit quand la file des décisions est vide. f : file (en_vol) ; ollama, modele(bot),
-- terminee() : fournis par l'Esprit.
function M.pas(f, ollama, modele, terminee)
	local cfg = amebots.cfg
	if f.en_vol >= cfg.ollama_paralleles or next(f.attente) then return end
	local c = prochaine()
	if not c then return end
	local bot, a = c.bot, c.a
	M.attente[bot] = nil
	if not amebots.etat.actif(amebots.e, bot) or not ollama.modele_pret(modele(bot)) then
		return a.rappel(false, "interrompu")
	end
	f.en_vol = f.en_vol + 1
	local entree = amebots.journal.noter(bot, { t = os.time(), sorte = a.sorte, priorite = 4, modele = modele(bot),
		taille_systeme = #a.systeme, taille_utilisateur = #a.utilisateur, systeme = a.systeme, utilisateur = a.utilisateur })
	ollama.appeler(modele(bot), a.systeme, a.utilisateur, a.schema, function(ok, contenu, info)
		terminee()
		entree.duree, entree.tokens_prompt, entree.tokens_sortie = info.duree, info.tokens_prompt, info.tokens_sortie
		entree.brut = ok and contenu or nil
		if ok and info.fin == "length" then ok, contenu = false, "réponse coupée (trop longue)" end
		if not ok then entree.erreur = contenu end
		amebots.journal.completer(bot, entree)
		if ok and not amebots.etat.actif(amebots.e, bot) then return a.rappel(false, "interrompu") end
		a.rappel(ok, contenu, entree)
	end, { timeout = cfg.ollama_timeout_generatif, num_predict = cfg.ollama_num_predict_generatif })
end

return M
