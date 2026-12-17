-- Chargement du mod. Les modules arrivent jalon par jalon (docs/PLAN.md).
local T = ...

T.describe("chargement d'amebots", function()
	T.it("init.lua se charge, lit les 7 fiches et journalise sa version", function()
		local env = T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		T.ok(type(amebots) == "table", "la globale amebots existe")
		T.ok(type(amebots.version) == "string" and amebots.version ~= "", "version renseignée")
		T.eq(amebots.modpath, T.Mock.ROOT, "modpath")
		T.eq(#amebots.fiches.liste, 7, "fiches")
		T.eq(#env:logs_matching("[amebots] chargé (version " .. amebots.version .. ", 7 bots, territoire -48,-48",
			"action"), 1)
	end)

	T.it("une seule globale : amebots (CLAUDE.md §5)", function()
		local before = {}
		for k in pairs(_G) do before[k] = true end
		T.env()
		local mock = { core = true, minetest = true, vector = true, dump = true, player_api = true, SecureRandom = true,
			ItemStack = true, amebots = true }
		for k in pairs(_G) do
			T.ok(before[k] or mock[k], "globale inattendue : " .. tostring(k))
		end
	end)

	T.it("sans réglage : les modèles des fiches vérifiés une fois, aucun message, aucune erreur", function()
		local env = T.env()
		T.eq(env.http_api_requested, 1, "API HTTP demandée au chargement")
		env:step(1)
		T.eq(#env.http_requests, 1, "une vérification /api/tags")
		T.ok(env.http_requests[1].url:match("/api/tags$"), "vérification des modèles")
		T.eq(#env:logs_matching("Ollama prêt", "action"), 1)
		env:step(400)
		T.eq(#env.http_requests, 1, "rien de plus après 400 s : tous les modèles sont là")
		T.eq(#env.chat, 0, "messages de chat")
		T.eq(#env:logs_matching("", "error"), 0, "erreurs journalisées")
	end)

	T.it("territoire invalide : erreur journalisée, aucun bot invoqué au démarrage", function()
		local env = T.env({ settings = { amebots_territoire = "n'importe quoi", amebots_invoques_au_demarrage = "tous" } })
		T.eq(#env:logs_matching("amebots_territoire invalide", "error"), 1)
		env:step(3)
		T.eq(next(env.auth), nil, "aucun compte créé")
	end)
end)

T.describe("mock", function()
	T.it("core.write_json écrit les nombres comme le moteur (8192 -> 8192.0)", function()
		local env = T.env()
		T.eq(env.core.write_json({ n = 8192 }), '{"n":8192.0}')
	end)
end)
