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

-- Schéma en JSON : ses bornes entières (minLength…) remises en entiers, pour la même raison (HTTP 400 constaté le
-- 2026-12-17 avec « minLength »: 2.0).
local function schema_json(schema)
	return (core.write_json(schema):gsub('("m[ai][nx]%a+"):%s*(%-?%d+)%.0+([,}%]])', "%1:%2%3"))
end

-- Corps JSON : nombres entiers écrits à la main (core.write_json écrit 8192 en 8192.0, vérifié dans le moteur au J1 ;
-- Ollama refuse un décimal dans un champ entier) ; textes par core.write_json.
function M.corps(modele, messages, schema, num_predict)
	local cfg = amebots.cfg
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
		if not res.succeeded or res.code ~= 200 then
			if res.timeout then M.chauds[modele] = nil end
			echec()
			core.log("warning", ("[amebots] Ollama : échec (code %s%s), appels suspendus %d s"):format(tostring(res.code),
				res.timeout and ", délai dépassé" or "", suspension))
			return rappel(false, "http " .. tostring(res.code) .. (res.timeout and " (délai)" or ""), meta)
		end
		reussite()
		M.chauds[modele] = true
		local ok, data = pcall(core.parse_json, res.data or "")
		local contenu = ok and type(data) == "table" and type(data.message) == "table" and data.message.content
		if type(contenu) ~= "string" then return rappel(false, "réponse illisible", meta) end
		meta.fin, meta.tokens_prompt, meta.tokens_sortie = data.done_reason, data.prompt_eval_count, data.eval_count
		rappel(true, contenu, meta)
	end)
end

return M
