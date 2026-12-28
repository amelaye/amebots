-- Appels génératifs (docs/SPEC.md §4.4, §5.2) : longs (conception d'un bâtiment ; plus tard rêverie et bilan), au plus
-- un en attente par bot, envoyés par la boucle de l'Esprit seulement quand aucune décision n'attend (un humain, un
-- événement de tâche passent avant : c'est leur priorité 4), dans le même plafond de requêtes simultanées. Prompt et
-- réponse vont au journal de décisions, jamais dans debug.txt. Une pause, un arrêt, une quarantaine les annulent.
local M = { attente = {} } -- [bot] = { sorte, systeme, utilisateur, schema, rappel, t, options }
-- Un regard (esprit/oeil.lua) et le journal du soir attendent à part (« bot:regard ») : ils ne chassent pas une
-- conception en attente.
local A_PART = { "regard", "soir" }
local function cle(bot, sorte)
	for _, s in ipairs(A_PART) do if sorte == s then return bot .. ":" .. s end end
	return bot
end

local function retirer(k, raison)
	local a = M.attente[k]
	M.attente[k] = nil
	if a then a.rappel(false, raison or "interrompu") end
end

-- rappel(ok, contenu_ou_raison) : appelé une fois, à la réponse, à l'échec ou à l'annulation. options (facultatif) :
-- { images, modele (au lieu de celui du bot), num_predict }.
function M.demander(bot, sorte, systeme, utilisateur, schema, rappel, options)
	local k = cle(bot, sorte)
	retirer(k, "remplacée par une nouvelle demande")
	M.attente[k] = { sorte = sorte, systeme = systeme, utilisateur = utilisateur, schema = schema, rappel = rappel,
		t = core.get_us_time() / 1e6, bot = bot, options = options or {} }
end

function M.annuler(bot, raison)
	retirer(bot, raison)
	for _, s in ipairs(A_PART) do retirer(cle(bot, s), raison) end
end

function M.en_attente(bot) return M.attente[bot] ~= nil end

-- Prochaine demande : la plus ancienne (puis par nom de bot : déterministe).
local function prochaine()
	local choix
	for k, a in pairs(M.attente) do
		if not choix or a.t < choix.a.t or (a.t == choix.a.t and k < choix.cle) then choix = { cle = k, a = a } end
	end
	return choix
end

-- Un regard n'attend pas sans fin (serveur qui peine, file toujours pleine) : l'outil qui l'a demandé ne finirait pas.
local REGARD_MAX = 1800 -- (180 jusqu'au 2026-12-25 : Ollama se repose maintenant plusieurs minutes entre deux appels)
function M.perimer(t)
	for k, a in pairs(M.attente) do
		if a.sorte == "regard" and t - a.t > REGARD_MAX then return retirer(k, "trop d'attente") end
	end
end

-- Appelé par la boucle de l'Esprit quand la file des décisions est vide. f : file (en_vol) ; ollama, modele(bot),
-- terminee() : fournis par l'Esprit. Après PATIENCE secondes, une demande n'attend plus que la file soit vide.
local PATIENCE = 600
function M.pas(f, ollama, modele, terminee)
	local cfg = amebots.cfg
	if f.en_vol >= cfg.ollama_paralleles then return end
	local c = prochaine()
	-- au lit, les récits se suivent sans repos : rien d'autre ne travaille, et le serveur redémarre bientôt
	if ollama.au_repos() and not (c and c.a.sorte == "soir" and amebots.sommeil.dort(c.a.bot)) then return end
	if not c or next(f.attente) and core.get_us_time() / 1e6 - c.a.t < PATIENCE then return end
	local bot, a = c.a.bot, c.a
	local m = a.options.modele or modele(bot)
	M.attente[c.cle] = nil
	if not amebots.etat.actif(amebots.e, bot) or not ollama.modele_pret(m) then
		return a.rappel(false, "interrompu")
	end
	f.en_vol = f.en_vol + 1
	local entree = amebots.journal.noter(bot, { t = os.time(), sorte = a.sorte, priorite = 4, modele = m,
		images = a.options.images and #a.options.images or nil,
		taille_systeme = #a.systeme, taille_utilisateur = #a.utilisateur, systeme = a.systeme, utilisateur = a.utilisateur })
	ollama.appeler(m, a.systeme, a.utilisateur, a.schema, function(ok, contenu, info)
		terminee()
		entree.duree, entree.tokens_prompt, entree.tokens_sortie = info.duree, info.tokens_prompt, info.tokens_sortie
		entree.brut = ok and contenu or nil
		if ok and info.fin == "length" then ok, contenu = false, "réponse coupée (trop longue)" end
		if not ok then entree.erreur = contenu end
		amebots.journal.completer(bot, entree)
		if ok and not amebots.etat.actif(amebots.e, bot) then return a.rappel(false, "interrompu") end
		a.rappel(ok, contenu, entree)
	end, { timeout = cfg.ollama_timeout_generatif, images = a.options.images,
		num_predict = a.options.num_predict or cfg.ollama_num_predict_generatif })
end

return M
