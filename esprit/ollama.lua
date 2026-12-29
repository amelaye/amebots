-- Client Ollama (docs/SPEC.md §5 ; skill ollama-llm) : POST /api/chat, stream false, sortie contrainte par le schéma,
-- asynchrone (un appel réseau ne bloque jamais le serveur), délai borné, pas de nouvelle tentative en boucle : après
-- une erreur, les appels sont suspendus 30 s, puis 1, 2, 4 min… jusqu'à 5 min. Au démarrage, /api/tags vérifie que
-- le modèle de chaque bot est présent ; un bot sans le sien ne réfléchit pas (les corps et les commandes marchent).
local M = { etat = "inconnu" } -- "inconnu" | "pret" | "indisponible"
local http

local SUSPENSION_MIN, SUSPENSION_MAX = 30, 300
local suspendu_jusqua, suspension = 0, 0

function M.init(http_api)
	http = http_api
	if not http then
		M.etat = "indisponible"
		core.log("error", "[amebots] API HTTP refusée : ajouter amebots à secure.http_mods (jamais à trusted_mods). "
			.. "Esprit éteint, les corps et les commandes marchent.")
	end
end

function M.pret() return http ~= nil and M.etat == "pret" end

function M.suspendu() return core.get_us_time() / 1e6 < suspendu_jusqua end

local function echec()
	suspension = suspension == 0 and SUSPENSION_MIN or math.min(SUSPENSION_MAX, suspension * 2)
	suspendu_jusqua = core.get_us_time() / 1e6 + suspension
end

local function reussite() suspension, suspendu_jusqua = 0, 0 end

-- Ollama n'occupe qu'une part du temps (amebots_ollama_part, en %) : après un appel de 90 s, à 25 %, 270 s de repos, où
-- seuls passent les humains et les réponses entre bots, dont le temps s'ajoute à la dette. Il s'adapte donc tout seul à
-- la machine et aux modèles.
local REPOS_MAX = 1800
local repos = 0
local function se_reposer(duree)
	local t = core.get_us_time() / 1e6
	repos = math.min(t + REPOS_MAX, math.max(t, repos) + duree * (100 / amebots.cfg.ollama_part - 1))
end
function M.au_repos() return core.get_us_time() / 1e6 < repos end

-- Pour les tests et l'admin : lever la suspension.
function M.reinitialiser() reussite() end

-- Modèles présents dans Ollama (/api/tags) : M.presents[nom] = true.
M.presents = {}
M.incomplet = false -- un bot au moins n'a pas son modèle : nouvelle vérification toutes les 5 minutes
local constat -- dernier constat journalisé : pas de message répété à chaque vérification

-- Le modèle de ce bot est-il utilisable ?
function M.modele_pret(modele) return M.pret() and modele ~= nil and modele ~= "" and M.presents[modele] == true end

-- Les modèles des bots (amebots.cfg.modeles : celui de la fiche, sauf réglage) sont-ils présents ?
-- Asynchrone : au démarrage, puis toutes les 5 minutes tant qu'il en manque (esprit.pas). Un bot dont le modèle
-- manque ne réfléchit pas ; les autres, si.
function M.verifier_modeles()
	if not http then return end
	local cfg = amebots.cfg
	local requis, sans = {}, {}
	for _, f in ipairs(amebots.fiches.liste) do
		local m = cfg.modeles[f.nom] or ""
		if m == "" then
			sans[#sans + 1] = f.surnom
		else
			requis[m] = requis[m] or {}
			table.insert(requis[m], f.surnom)
		end
	end
	if next(requis) == nil then
		if constat ~= "aucun" then
			core.log("warning", "[amebots] aucun modèle d'Ollama (fiches ou réglages amebots_ollama_modele_…) : "
				.. "Esprit éteint, les corps et les commandes marchent")
		end
		constat, M.etat = "aucun", "indisponible"
		return
	end
	http.fetch({ url = cfg.ollama_url .. "/api/tags", method = "GET", timeout = 10 }, function(res)
		local ok, data = pcall(core.parse_json, res.data or "")
		local joignable = res.succeeded and res.code == 200 and ok and type(data) == "table"
		local presents = {}
		for _, m in ipairs(joignable and data.models or {}) do
			if type(m) == "table" and type(m.name) == "string" then
				presents[m.name] = true
				-- « mistral:latest » répond aussi au nom « mistral » (réglage écrit sans étiquette)
				local court = m.name:match("^(.+):latest$")
				if court then presents[court] = true end
			end
		end
		local prets, manquants = {}, {}
		for m, qui in pairs(requis) do
			table.sort(qui, function(a, b) return amebots.normaliser(a) < amebots.normaliser(b) end)
			local ligne = ("%s (%s)"):format(m, table.concat(qui, ", "))
			if presents[m] then prets[#prets + 1] = ligne else manquants[#manquants + 1] = ligne end
		end
		table.sort(prets)
		table.sort(manquants)
		M.presents = presents
		M.etat = (joignable and #prets > 0) and "pret" or "indisponible"
		M.incomplet = not joignable or #manquants > 0 or #sans > 0
		local nouveau = joignable and (table.concat(manquants, ";") .. "|" .. table.concat(sans, ";")) or "injoignable"
		if nouveau == constat then return end
		constat = nouveau
		if not joignable then
			core.log("error", ("[amebots] Ollama injoignable à %s (code %s) : Esprit éteint"):format(cfg.ollama_url,
				tostring(res.code)))
			return
		end
		if #manquants > 0 then
			core.log("error", "[amebots] modèle(s) absent(s) d'Ollama : " .. table.concat(manquants, ", ")
				.. " : ces bots ne réfléchissent pas (ollama pull, ou réglage amebots_ollama_modele_…)")
		end
		if #sans > 0 then
			core.log("warning", "[amebots] aucun modèle réglé pour : " .. table.concat(sans, ", ")
				.. " (ils ne réfléchissent pas)")
		end
		if #prets > 0 then core.log("action", "[amebots] Ollama prêt : " .. table.concat(prets, ", ")) end
	end)
end

-- Schéma en JSON, écrit à la main pour deux raisons :
-- * ses bornes entières (minLength…) restent des entiers (HTTP 400 constaté le 2026-12-17 avec « minLength »: 2.0) ;
-- * l'ordre des propriétés est celui dans lequel le modèle les écrit. core.write_json les trie par ordre alphabétique :
--   le bot donnait les arguments avant l'outil, et agissait avant de penser (vrai Ollama, 2026-12-24). Ici : les
--   propriétés exigées d'abord, dans l'ordre de « required », puis les autres par ordre alphabétique.
local function schema_json(s)
	if type(s) == "number" and s % 1 == 0 then return ("%d"):format(s) end
	if type(s) ~= "table" then return core.write_json(s) end
	local morceaux = {}
	if #s > 0 then
		for i, v in ipairs(s) do morceaux[i] = schema_json(v) end
		return "[" .. table.concat(morceaux, ",") .. "]"
	end
	local function membre(cle, valeur) morceaux[#morceaux + 1] = core.write_json(cle) .. ":" .. valeur end
	local function cles(t)
		local noms = {}
		for n in pairs(t) do noms[#noms + 1] = n end
		table.sort(noms)
		return noms
	end
	for _, cle in ipairs(cles(s)) do
		if cle == "properties" then
			local props, vues, ecrites = s.properties, {}, {}
			local function propriete(n)
				if props[n] == nil or vues[n] then return end
				vues[n] = true
				ecrites[#ecrites + 1] = core.write_json(n) .. ":" .. schema_json(props[n])
			end
			for _, n in ipairs(s.required or {}) do propriete(n) end
			for _, n in ipairs(cles(props)) do propriete(n) end
			membre(cle, "{" .. table.concat(ecrites, ",") .. "}")
		else
			membre(cle, schema_json(s[cle]))
		end
	end
	return "{" .. table.concat(morceaux, ",") .. "}"
end

-- Pour certains modèles, Ollama retrie les champs par ordre alphabétique quel que soit le schéma reçu (qwen3:4b, Ollama
-- 0.40.22, 2026-12-24) : le bot agirait avant de penser. Sa première réponse, qui commence par « action », le montre ;
-- les champs de la décision portent ensuite un numéro pour ce modèle (schéma, consigne), retiré à la réception.
M.trieurs = {} -- modèle -> true
local NUMEROS = { pensee = "1_pensee", dire = "2_dire", action = "3_action", emotion = "4_emotion" }
local NUMEROS_ACTION = { outil = "1_outil", args = "2_args" }

local function est_decision(schema)
	return schema.properties ~= nil and schema.properties.pensee ~= nil and schema.properties.action ~= nil
end
M.est_decision, M.schema_json = est_decision, schema_json -- esprit/distant.lua

-- Copie d'un objet du schéma, ses champs renommés (les siens seulement : un outil peut avoir un argument « action »).
local function renommer(objet, noms)
	local o = {}
	for k, v in pairs(objet) do o[k] = v end
	o.properties, o.required = {}, {}
	for n, v in pairs(objet.properties) do o.properties[noms[n] or n] = v end
	for i, n in ipairs(objet.required) do o.required[i] = noms[n] or n end
	return o
end

local function numeroter(schema, messages)
	local s = renommer(schema, NUMEROS)
	local action = schema.properties.action
	if action.anyOf then
		local variantes = {}
		for i, v in ipairs(action.anyOf) do variantes[i] = renommer(v, NUMEROS_ACTION) end
		s.properties[NUMEROS.action] = { anyOf = variantes }
	else
		s.properties[NUMEROS.action] = renommer(action, NUMEROS_ACTION)
	end
	local textes = {}
	for i, m in ipairs(messages) do
		local texte = m.content
		for _, noms in ipairs({ NUMEROS, NUMEROS_ACTION }) do
			for n, numerote in pairs(noms) do
				texte = texte:gsub('"' .. n .. '":', '"' .. numerote .. '":')
			end
		end
		textes[i] = { role = m.role, content = texte, images = m.images }
	end
	return s, textes
end

-- Réponse d'un modèle : numéros retirés ; un modèle dont les champs sont triés est reconnu ici.
local function relire(modele, schema, contenu)
	if not est_decision(schema) then return contenu end
	if M.trieurs[modele] then
		for _, noms in ipairs({ NUMEROS, NUMEROS_ACTION }) do
			for n, numerote in pairs(noms) do
				contenu = contenu:gsub('"' .. numerote .. '"(%s*:)', '"' .. n .. '"%1')
			end
		end
	elseif contenu:find('^%s*{%s*"action"%s*:') then
		M.trieurs[modele] = true
		core.log("action", ("[amebots] Ollama trie les champs de %s : ils seront numérotés (penser avant d'agir)")
			:format(modele))
	end
	return contenu
end

-- Corps JSON : nombres entiers écrits à la main (core.write_json écrit 8192 en 8192.0, vérifié dans le moteur au J1 ;
-- Ollama refuse un décimal dans un champ entier) ; textes par core.write_json.
function M.corps(modele, messages, schema, num_predict)
	local cfg = amebots.cfg
	if M.trieurs[modele] and est_decision(schema) then schema, messages = numeroter(schema, messages) end
	return table.concat({
		'{"model":', core.write_json(modele),
		',"stream":false,"keep_alive":-1,"format":', schema_json(schema),
		(',"options":{"temperature":%.2f,"num_ctx":%d,"num_predict":%d,"num_thread":%d}'):format(cfg.ollama_temperature,
			cfg.ollama_num_ctx, num_predict or cfg.ollama_num_predict, cfg.ollama_threads),
		',"messages":', core.write_json(messages), "}",
	})
end

-- Appel. rappel(true, contenu, meta) ou rappel(false, raison, meta). meta : durées et compteurs d'Ollama.
-- Modèles qui ont déjà répondu depuis le démarrage : leur prompt est en cache dans Ollama. Le premier appel (cache
-- froid : tout le prompt à lire sur le processeur) a un délai long, amebots_ollama_timeout_premier ; un modèle 8 B
-- dépassait les 180 s (vrai Ollama, J5). Un délai dépassé le refroidit (Ollama a pu redémarrer).
M.chauds = {}

-- Un modèle sait-il lire une image ? (/api/show, « capabilities ») rappel(true | false), ou rappel(nil) si Ollama ne le
-- dit pas (version trop ancienne).
function M.voit(modele, rappel)
	if not http then return rappel(nil) end
	http.fetch({ url = amebots.cfg.ollama_url .. "/api/show", method = "POST", timeout = 10,
		post_data = core.write_json({ model = modele }), extra_headers = { "Content-Type: application/json" } }, function(res)
		local ok, data = pcall(core.parse_json, res.data or "")
		if not res.succeeded or res.code ~= 200 or not ok or type(data) ~= "table"
				or type(data.capabilities) ~= "table" then
			return rappel(nil)
		end
		for _, c in ipairs(data.capabilities) do if c == "vision" then return rappel(true) end end
		rappel(false)
	end)
end

-- options (facultatif, appels génératifs) : { timeout, num_predict, images (PNG en base 64, joints à la question) }.
function M.appeler(modele, systeme, utilisateur, schema, rappel, options)
	local debut = core.get_us_time()
	local cfg = amebots.cfg
	local delai = M.chauds[modele] and cfg.ollama_timeout or math.max(cfg.ollama_timeout, cfg.ollama_timeout_premier)
	http.fetch({
		url = cfg.ollama_url .. "/api/chat",
		method = "POST",
		timeout = options and options.timeout and math.max(options.timeout, delai) or delai,
		post_data = M.corps(modele, { { role = "system", content = systeme },
			{ role = "user", content = utilisateur, images = options and options.images } },
			schema, options and options.num_predict),
		extra_headers = { "Content-Type: application/json" },
	}, function(res)
		local meta = { duree = (core.get_us_time() - debut) / 1e6, code = res.code, delai = res.timeout }
		se_reposer(meta.duree)
		if not res.succeeded or res.code ~= 200 then
			if res.timeout then M.chauds[modele] = nil end
			echec()
			local lu, data = pcall(core.parse_json, res.data ~= "" and res.data or "{}")
			local dit = lu and type(data) == "table" and type(data.error) == "string" and data.error:sub(1, 160):gsub("%c", " ")
			core.log("warning", ("[amebots] Ollama : échec (code %s%s, %s%s), appels suspendus %d s"):format(tostring(res.code),
				res.timeout and ", délai dépassé" or "", modele, dit and " : " .. dit or "", suspension))
			return rappel(false, "http " .. tostring(res.code) .. (res.timeout and " (délai)" or ""), meta)
		end
		reussite()
		M.chauds[modele] = true
		local ok, data = pcall(core.parse_json, res.data or "")
		local contenu = ok and type(data) == "table" and type(data.message) == "table" and data.message.content
		if type(contenu) ~= "string" then return rappel(false, "réponse illisible", meta) end
		meta.fin, meta.tokens_prompt, meta.tokens_sortie = data.done_reason, data.prompt_eval_count, data.eval_count
		rappel(true, relire(modele, schema, contenu), meta)
	end)
end

return M
