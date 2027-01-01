-- Un service hors du serveur (SPEC §5.5 ; administratrice, 2026-12-28 et 29) : Groq, AI Horde, demain un autre au
-- même format (« /chat/completions »). Ils sont décrits dans esprit/services.lua, qui choisit. La clé (réglage
-- amebots_<service>_cle) reste ici : jamais dans amebots.cfg, un journal ou un message. Une offre comptée par modèle
-- (def.reserve) a une réserve d'appels et de jetons qui se remplit en continu ; un plafond par bot se compte de minuit
-- à minuit. Les humains passent toujours, le reste en laisse une part. Réserve vide, panne ou refus : la demande
-- revient dans la file, pour le suivant ou pour Ollama. Aucun pseudo ne sort : ils sont remplacés à l'envoi, et remis
-- dans la réponse. Aucune image ne part.
local S = {}

local JOUR = 86400
-- Ce que chaque priorité laisse aux plus urgentes. Agir passe avant bavarder (administratrice, 2026-12-31 : à 70 % de
-- ses appels, un bot n'agissait plus, et bavardait encore) ; les humains, toujours.
local PART = { [0] = 0, [1] = 0, [2] = 0.4, [3] = 0.1, [4] = 0.1 }
-- Le plafond du jour d'un bot, en trois parts qui ne se mangent pas (administratrice, 2026-12-31 : « des bots autonomes,
-- qui prennent leurs décisions, qui bossent bien et qui bavardent entre eux ; quand un ordre passe, ils obéissent ») :
-- agir de lui-même ; bavarder (ouverte au fil de la journée, pour qu'il en reste l'après-midi) ; les humains.
local PAROLES, HUMAINS, AVANCE = 0.25, 0.2, 0.15
local COUT = 4500        -- jetons d'un appel, au plus, avant de le connaître
local COUT_MINUTE = 4000 -- le même, au plus juste : deux décisions tiennent dans une minute
local REFLEXION = 700    -- jetons en plus de la réponse, pour un modèle qui réfléchit avant
local PANNE_MIN, PANNE_MAX = 60, 3600
local COURTE = 90        -- secondes : une attente plus courte vaut mieux qu'une réponse d'Ollama

local function maintenant() return core.get_us_time() / 1e6 end

-- Réserve (pure : l'heure est donnée) ------------------------------------------------------------------------------
-- r = { appels, jetons, t } : ce qui reste, à l'heure t. Tout se remplit en un jour, régulièrement.
function S.remplir(r, t, appels_jour, jetons_jour)
	r = r or { appels = appels_jour, jetons = jetons_jour, t = t }
	local passe = math.max(0, t - r.t) / JOUR
	return { appels = math.min(appels_jour, r.appels + passe * appels_jour),
		jetons = math.min(jetons_jour, r.jetons + passe * jetons_jour), t = t }
end

function S.assez(r, priorite, appels_jour, jetons_jour)
	local part = PART[priorite] or 0.1
	return r.appels - 1 >= part * appels_jour and r.jetons - COUT >= part * jetons_jour
end

-- Plafond du jour, par bot (amebots_<service>_appels_bot ; pur) : encore un appel de cette priorité ? 0 : sans plafond.
-- paroles : ceux qui n'étaient que des mots entre bots ; jour : la part de la journée déjà passée (0 à 1).
-- suivi : un autre service prend la suite, et seulement une fois celui-ci fini. Il sert donc jusqu'au bout : rien n'est
-- gardé pour les humains, à qui le suivant répondra ; bavarder garde sa part.
function S.permis(faits, priorite, plafond, paroles, jour, suivi)
	if plafond == 0 then return true end
	paroles = paroles or 0
	if priorite <= 1 or suivi and priorite > 2 then return faits + 1 <= plafond end
	if priorite == 2 then
		return faits + 1 <= plafond * (suivi and 1 or 1 - HUMAINS)
			and paroles + 1 <= math.max(1, plafond * PAROLES * math.min(1, (jour or 1) + AVANCE))
	end
	return faits - paroles + 1 <= math.max(1, plafond * (1 - HUMAINS - PAROLES))
end

-- Pseudos ------------------------------------------------------------------------------------------------------------
-- Remplacements, dans l'ordre : { { vrai, faux } … }. Purs : listes de noms en entrée.
function S.alias(admins, autres)
	local t, vus = {}, {}
	local function ajouter(noms, prefixe)
		table.sort(noms)
		local n = 0
		for _, nom in ipairs(noms) do
			if nom ~= "" and not vus[nom] then
				vus[nom], n = true, n + 1
				t[#t + 1] = { nom, prefixe .. n }
			end
		end
	end
	ajouter(table.copy(admins), "Reine_")
	ajouter(table.copy(autres), "Joueur_")
	table.sort(t, function(a, b) -- les plus longs d'abord : « bob » ne coupe pas « bob_2 »
		if #a[1] ~= #b[1] then return #a[1] > #b[1] end
		return a[1] < b[1]
	end)
	return t
end

local function remplacer(s, de, vers)
	local motif = "%f[%w_%-]" .. de:gsub("%p", "%%%0") .. "%f[^%w_%-]"
	return (s:gsub(motif, (vers:gsub("%%", "%%%%"))))
end

function S.masquer(s, alias)
	s = s:gsub("Amelaye in Minerland", "Minerland") -- le nom du serveur porte un pseudo
	for _, a in ipairs(alias) do
		s = remplacer(s, a[1], a[2])
		s = remplacer(s, a[1]:sub(1, 1):upper() .. a[1]:sub(2), a[2])
	end
	return s
end

function S.demasquer(s, alias)
	for _, a in ipairs(alias) do s = remplacer(s, a[2], a[1]) end
	return s
end

local function alias_du_moment()
	-- un joueur qui s'appelle comme un bot : le masquer changerait le prénom du bot partout (homonymes.lua)
	local bots, autres = {}, {}
	for _, f in ipairs(amebots.fiches.liste) do bots[amebots.normaliser(f.surnom)] = true end
	local function ajouter(nom) if not bots[amebots.normaliser(nom)] then autres[#autres + 1] = nom end end
	for _, nom in ipairs(amebots.cfg.confiance) do ajouter(nom) end
	for _, j in ipairs(core.get_connected_players()) do ajouter(j:get_player_name()) end
	return S.alias(amebots.cfg.admins, autres)
end

-- « Please try again in 7m12.5s » -> 432.5 ; « 250ms » -> 0.25 ; sinon nil.
function S.attente(texte)
	local dit = (texte or ""):match("try again in ([%dhms%.]+)")
	if not dit then return nil end
	local ms = dit:match("^([%d%.]+)ms")
	if ms then return (tonumber(ms) or 0) / 1000 end
	return (tonumber(dit:match("(%d+)h")) or 0) * 3600 + (tonumber(dit:match("(%d+)m")) or 0) * 60
		+ (tonumber(dit:match("([%d%.]+)s")) or 0)
end

-- Un service ---------------------------------------------------------------------------------------------------------
-- def : { cle = « groq » (réglages amebots_groq_*, champ groq: des fiches), nom, reserve (offre comptée par modèle),
-- reponse_max (jetons d'une réponse, réflexion comprise ; un appel long n'y va pas), options (JSON ajouté à chaque
-- demande), rappels (services.lua), suite (fonction : le nom du service qui prend la suite de ce bot, ou nil) }.
function S.nouveau(def)
	local M = { cle = def.cle, nom = def.nom, rappels = def.rappels }
	local http, cle
	local pannes = {}  -- [modèle] = { fin, duree, courte, credits }
	local minutes = {} -- [modèle] = { { t, jetons } … } : la dernière minute

	local function reglage(nom) return amebots.cfg[def.cle .. "_" .. nom] end
	local function suite(bot) return def.suite and def.suite(bot) end

	function M.init(http_api, la_cle)
		http, cle = http_api, (la_cle or ""):trim()
		if cle ~= "" and not cle:match("^[%w_%-]+$") then
			cle = ""
			core.log("error", ("[amebots] amebots_%s_cle illisible : %s éteint"):format(def.cle, def.nom))
		end
	end

	-- Le modèle et l'effort de ce bot (« openai/gpt-oss-120b low »), ou nil : pas de ce service pour lui.
	function M.modele(bot)
		local g = http and cle ~= "" and reglage("modeles")[bot]
		if g then return g.modele, g.effort, g.modeles end
	end

	-- Un bot au moins est chez ce service ?
	function M.allume()
		return http ~= nil and cle ~= "" and next(reglage("modeles")) ~= nil
	end

	local function cle_reserve(modele) return def.cle .. ":" .. modele end
	local function reserve(modele)
		return S.remplir(amebots.aides.lire(cle_reserve(modele)), os.time(), reglage("appels_jour"), reglage("jetons_jour"))
	end
	local function depenser(modele, appels, jetons)
		if not def.reserve then return end
		local r = reserve(modele)
		r.appels, r.jetons = math.max(0, r.appels - appels), math.max(0, r.jetons - jetons)
		amebots.aides.ecrire(cle_reserve(modele), r)
	end

	local function cle_jour(bot) return def.cle .. "_jour:" .. bot end
	-- Appels faits aujourd'hui, et ceux qui n'étaient que des mots.
	local function du_jour(bot)
		local c = amebots.aides.lire(cle_jour(bot))
		if not c or c.jour ~= os.date("%Y-%m-%d") then return 0, 0 end
		return c.n, c.paroles or 0
	end
	local function compter(bot, parole)
		local avant, paroles = du_jour(bot)
		local n, max = avant + 1, reglage("appels_bot")
		amebots.aides.ecrire(cle_jour(bot), { jour = os.date("%Y-%m-%d"), n = n, paroles = paroles + (parole and 1 or 0) })
		-- dit une fois, le jour où sa part s'épuise (le reste attend les humains), ou le plafond si un autre le suit
		local apres = suite(bot)
		if apres and n == max then
			core.log("action", ("[amebots] %s : %s a fini ses %d appels du jour ; %s prend la suite"):format(def.nom,
				amebots.fiches.par_nom[bot].surnom, max, apres))
		elseif not apres and not parole and S.permis(n - 1, 3, max, paroles) and not S.permis(n, 3, max, paroles) then
			core.log("action", ("[amebots] %s : %s a fini ses décisions du jour (%d appels sur %d, le reste est pour les "
				.. "humains et pour bavarder) ; Ollama prend la suite"):format(def.nom, amebots.fiches.par_nom[bot].surnom, n,
				max))
		end
	end

	-- Le droit d'appeler : la réserve du modèle et le plafond du bot.
	local function a_droit(bot, modele, priorite)
		local faits, paroles = du_jour(bot)
		local h = os.date("*t")
		local jour = (h.hour * 60 + h.min) / 1440
		return S.permis(faits, priorite, reglage("appels_bot"), paroles, jour, suite(bot) ~= nil) and (not def.reserve
			or S.assez(reserve(modele), priorite, reglage("appels_jour"), reglage("jetons_jour")))
	end

	-- L'offre compte aussi les jetons de chaque minute : encore la place d'un appel ?
	local function sature(modele)
		if not def.reserve then return false end
		local t, somme, garde = maintenant(), 0, {}
		for _, x in ipairs(minutes[modele] or {}) do
			if t - x.t < 60 then
				garde[#garde + 1], somme = x, somme + x.jetons
			end
		end
		minutes[modele] = garde
		return #garde > 0 and somme + COUT_MINUTE > reglage("jetons_minute")
	end

	-- Plus rien à en attendre pour ce bot : ses appels du jour sont faits, ou les crédits sont finis. Une panne n'est pas
	-- la fin.
	function M.epuise(bot)
		local p = pannes[M.modele(bot) or ""]
		return p ~= nil and p.credits and maintenant() < p.fin
			or not S.permis((du_jour(bot)), 0, reglage("appels_bot"))
	end

	-- Il répondra à ce bot dans moins d'une minute et demie : mieux vaut l'attendre qu'aller chez Ollama.
	function M.bientot(bot, priorite, long)
		local m = M.modele(bot)
		if not m or long and def.reponse_max or not a_droit(bot, m, priorite) then return false end
		local p = pannes[m]
		if p and maintenant() < p.fin then return p.courte == true end
		return sature(m)
	end

	-- Peut-il répondre à ce bot tout de suite, pour une demande de cette priorité ? long : une conception, une ville.
	function M.disponible(bot, priorite, long)
		local m = M.modele(bot)
		if not m or long and def.reponse_max or pannes[m] and maintenant() < pannes[m].fin or sature(m) then return false end
		return a_droit(bot, m, priorite)
	end

	-- Le corps JSON (entiers écrits à la main : esprit/ollama.lua). Une décision : JSON libre, validé par le mod ; son
	-- schéma (un par outil) compterait dans les jetons et serait refusé (Groq, HTTP 413, J11). Un appel génératif : son
	-- schéma, indicatif. modeles (facultatif) : plusieurs qui conviennent, le premier libre répond.
	function M.corps(modele, effort, systeme, utilisateur, schema, num_predict, modeles)
		local ollama = amebots.esprit.ollama
		local format = '{"type":"json_object"}'
		if schema and not ollama.est_decision(schema) then
			format = '{"type":"json_schema","json_schema":{"name":"reponse","strict":false,"schema":'
				.. ollama.schema_json(schema) .. "}}"
		end
		return table.concat({ modeles and '{"models":' or '{"model":', core.write_json(modeles or modele),
			(',"temperature":%.2f,"max_completion_tokens":%d'):format(amebots.cfg.ollama_temperature,
				math.min(num_predict + REFLEXION, def.reponse_max or math.huge)),
			effort and (',"reasoning_effort":' .. core.write_json(effort)) or "",
			def.options and "," .. def.options or "",
			',"response_format":', format,
			',"messages":', core.write_json({ { role = "system", content = systeme },
				{ role = "user", content = utilisateur } }), "}" })
	end

	local function en_panne(modele, code, dire)
		local p = pannes[modele]
		local duree = math.min(PANNE_MAX, p and p.duree * 2 or PANNE_MIN)
		local dit = code == 429 and S.attente(dire)
		if dit then duree = math.min(PANNE_MAX, math.max(5, dit + 1)) end
		pannes[modele] = { fin = maintenant() + duree, duree = dit and PANNE_MIN / 2 or duree,
			courte = dit and duree <= COURTE or nil, credits = code == 402 or code == 422 }
		core.log(dit and "action" or "warning", ("[amebots] %s : %s (code %s), %s %d s"):format(def.nom, modele,
			tostring(code), pannes[modele].courte and "on attend" or "on s'en passe pendant", duree))
	end

	-- rappel(true, contenu, meta), ou rappel(false, raison, meta). meta : comme esprit/ollama.lua.
	-- options : { num_predict, parole (des mots entre bots, pas du travail) }.
	function M.appeler(bot, systeme, utilisateur, schema, rappel, options)
		local modele, effort, modeles = M.modele(bot)
		if not S.permis((du_jour(bot)), 0, reglage("appels_bot")) then -- la réparation d'une réponse, au dernier appel
			return rappel(false, def.nom .. " : plafond du jour", { duree = 0, modele = modele })
		end
		compter(bot, options and options.parole)
		local debut, alias = maintenant(), alias_du_moment()
		http.fetch({ url = reglage("url") .. "/chat/completions", method = "POST", timeout = reglage("delai"),
			post_data = M.corps(modele, effort, S.masquer(systeme, alias), S.masquer(utilisateur, alias), schema,
				options and options.num_predict or amebots.cfg.ollama_num_predict, modeles),
			extra_headers = { "Content-Type: application/json", "Authorization: Bearer " .. cle },
		}, function(res)
			local meta = { duree = maintenant() - debut, code = res.code, delai = res.timeout, modele = modele }
			local ok, data = pcall(core.parse_json, (res.data or "") ~= "" and res.data or "{}")
			data = ok and type(data) == "table" and data or {}
			if not res.succeeded or res.code ~= 200 then
				local dire = type(data.error) == "table" and tostring(data.error.message or "") or ""
				depenser(modele, 1, 0)
				-- une demande trop grosse ou mal formée ne dit rien des suivantes
				if res.code ~= 400 and res.code ~= 413 then en_panne(modele, res.code, dire) end
				return rappel(false, ("%s http %s%s"):format(def.nom, tostring(res.code), res.timeout and " (délai)" or ""),
					meta)
			end
			pannes[modele] = nil
			local choix = type(data.choices) == "table" and data.choices[1] or {}
			local contenu = type(choix.message) == "table" and choix.message.content
			local usage = type(data.usage) == "table" and data.usage or {}
			local jetons = tonumber(usage.total_tokens) or COUT
			depenser(modele, 1, jetons)
			if def.reserve then
				minutes[modele] = minutes[modele] or {}
				table.insert(minutes[modele], { t = maintenant(), jetons = jetons })
			end
			if type(contenu) == "string" then contenu = contenu:gsub("^%s*<think>.-</think>%s*", "") end
			if type(contenu) ~= "string" or contenu == "" then
				return rappel(false, def.nom .. " : réponse illisible", meta)
			end
			-- celui des modèles proposés qui a répondu
			if modeles and table.indexof(modeles, data.model) > 0 then meta.modele = data.model end
			meta.fin = choix.finish_reason
			meta.tokens_prompt, meta.tokens_sortie = usage.prompt_tokens, usage.completion_tokens
			rappel(true, S.demasquer(contenu, alias), meta)
		end)
	end

	-- Pour /amebots status : par bot, ce qui reste. "" si personne n'y est.
	function M.etat()
		local t = {}
		for _, f in ipairs(amebots.fiches.liste) do
			local m = M.modele(f.nom)
			if m then
				local max, r = reglage("appels_bot"), def.reserve and reserve(m)
				t[#t + 1] = ("%s %s%d%s faits aujourd'hui%s"):format(f.surnom,
					r and ("%d appels et %d k jetons, "):format(r.appels, r.jetons / 1000) or "",
					(du_jour(f.nom)), max > 0 and " sur " .. max or "",
					pannes[m] and maintenant() < pannes[m].fin and " (en panne)" or "")
			end
		end
		return #t > 0 and def.nom .. (def.reserve and ", il reste : " or " : ") .. table.concat(t, " ; ") or ""
	end

	-- Pour les tests : oublier les pannes.
	function M.reinitialiser() pannes, minutes = {}, {} end

	return M
end

return S
