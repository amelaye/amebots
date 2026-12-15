-- Client Ollama (docs/SPEC.md §5 ; skill ollama-llm) : POST /api/chat, stream false, sortie contrainte par le schéma,
-- asynchrone (un appel réseau ne bloque jamais le serveur), délai borné, pas de nouvelle tentative en boucle : après
-- une erreur, les appels sont suspendus 30 s, puis 1, 2, 4 min… jusqu'à 5 min. Au démarrage, /api/tags vérifie que
-- les modèles des deux gabarits sont présents ; sinon l'Esprit reste éteint (les corps et les commandes marchent).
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

-- Les modèles des deux gabarits sont-ils présents ? (asynchrone, au démarrage)
function M.verifier_modeles()
	if not http then return end
	local cfg = amebots.cfg
	if cfg.modele_grand == "" and cfg.modele_petit == "" then
		if M.etat ~= "indisponible" then
			core.log("warning", "[amebots] modèles d'Ollama non réglés (amebots_ollama_modele_grand / _petit) : "
				.. "Esprit éteint, les corps et les commandes marchent")
		end
		M.etat = "indisponible"
		return
	end
	local avant = M.etat
	http.fetch({ url = cfg.ollama_url .. "/api/tags", method = "GET", timeout = 10 }, function(res)
		local ok, data = pcall(core.parse_json, res.data or "")
		local presents = {}
		if res.succeeded and res.code == 200 and ok and type(data) == "table" then
			for _, m in ipairs(data.models or {}) do presents[m.name or ""] = true end
		end
		local manquants = {}
		for _, m in ipairs({ cfg.modele_grand, cfg.modele_petit }) do
			if m == "" or not presents[m] then manquants[#manquants + 1] = m == "" and "(non réglé)" or m end
		end
		local nouveau = (not res.succeeded or res.code ~= 200 or #manquants > 0) and "indisponible" or "pret"
		if nouveau == avant then M.etat = nouveau; return end -- pas de message répété toutes les 5 minutes
		if not res.succeeded or res.code ~= 200 then
			M.etat = "indisponible"
			core.log("error", ("[amebots] Ollama injoignable à %s (code %s) : Esprit éteint"):format(cfg.ollama_url,
				tostring(res.code)))
		elseif #manquants > 0 then
			M.etat = "indisponible"
			core.log("error", "[amebots] modèle(s) absent(s) d'Ollama : " .. table.concat(manquants, ", ")
				.. " (réglages amebots_ollama_modele_grand / _petit, puis ollama pull) : Esprit éteint")
		else
			M.etat = "pret"
			core.log("action", ("[amebots] Ollama prêt (%s, %s)"):format(cfg.modele_grand, cfg.modele_petit))
		end
	end)
end

-- Corps JSON : nombres entiers écrits à la main (core.write_json écrit 8192 en 8192.0, vérifié dans le moteur au J1 ;
-- Ollama refuse un décimal dans un champ entier) ; textes et schéma par core.write_json.
function M.corps(modele, messages, schema, num_predict)
	local cfg = amebots.cfg
	return table.concat({
		'{"model":', core.write_json(modele),
		',"stream":false,"keep_alive":-1,"format":', core.write_json(schema),
		(',"options":{"temperature":%.2f,"num_ctx":%d,"num_predict":%d,"num_thread":%d}'):format(cfg.ollama_temperature,
			cfg.ollama_num_ctx, num_predict or cfg.ollama_num_predict, cfg.ollama_threads),
		',"messages":', core.write_json(messages), "}",
	})
end

-- Appel. rappel(true, contenu, meta) ou rappel(false, raison, meta). meta : durées et compteurs d'Ollama.
function M.appeler(modele, systeme, utilisateur, schema, rappel)
	local debut = core.get_us_time()
	http.fetch({
		url = amebots.cfg.ollama_url .. "/api/chat",
		method = "POST",
		timeout = amebots.cfg.ollama_timeout,
		post_data = M.corps(modele, { { role = "system", content = systeme }, { role = "user", content = utilisateur } },
			schema),
		extra_headers = { "Content-Type: application/json" },
	}, function(res)
		local meta = { duree = (core.get_us_time() - debut) / 1e6, code = res.code, delai = res.timeout }
		if not res.succeeded or res.code ~= 200 then
			echec()
			core.log("warning", ("[amebots] Ollama : échec (code %s%s), appels suspendus %d s"):format(tostring(res.code),
				res.timeout and ", délai dépassé" or "", suspension))
			return rappel(false, "http " .. tostring(res.code) .. (res.timeout and " (délai)" or ""), meta)
		end
		reussite()
		local ok, data = pcall(core.parse_json, res.data or "")
		local contenu = ok and type(data) == "table" and type(data.message) == "table" and data.message.content
		if type(contenu) ~= "string" then return rappel(false, "réponse illisible", meta) end
		meta.fin, meta.tokens_prompt, meta.tokens_sortie = data.done_reason, data.prompt_eval_count, data.eval_count
		rappel(true, contenu, meta)
	end)
end

return M
