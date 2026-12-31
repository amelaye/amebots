-- Mini-framework de tests simulés : describe / it / assertions / bugs connus (repris de chester).
local Mock = require("tests.mock_core")

local T = { results = { passed = 0, failed = 0, known = 0, failures = {} }, Mock = Mock }
local current = ""

function T.describe(name, fn)
	current = name
	io.write("  ", name, "\n")
	fn()
end

function T.it(label, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		T.results.passed = T.results.passed + 1
		io.write("    ok      ", label, "\n")
	else
		T.results.failed = T.results.failed + 1
		io.write("    ÉCHEC   ", label, "\n")
		table.insert(T.results.failures, current .. " › " .. label .. "\n" .. tostring(err))
	end
end

-- Bug connu : le test décrit le comportement CORRECT. Tant qu'il échoue, il est signalé « connu » sans faire échouer
-- la suite. S'il passe, le bug est corrigé : la suite échoue pour qu'on remplace known_bug par it (et qu'on coche le
-- bug dans docs/PLAN.md).
function T.known_bug(label, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		T.results.failed = T.results.failed + 1
		io.write("    CORRIGÉ ", label, "\n")
		table.insert(T.results.failures, current .. " › " .. label
			.. "\nce bug connu est corrigé : remplacer T.known_bug par T.it (et mettre à jour docs/PLAN.md)")
	else
		T.results.known = T.results.known + 1
		io.write("    connu   ", label, "\n")
		if os.getenv("AMEBOTS_TEST_VERBOSE") then
			io.write("            → ", (tostring(err):match("^[^\n]*")), "\n")
		end
	end
end

local function fmt(v)
	if type(v) == "string" then return ("%q"):format(v) end
	return tostring(v)
end

function T.eq(actual, expected, msg)
	if actual ~= expected then
		error((msg and (msg .. " : ") or "") .. "attendu " .. fmt(expected) .. ", obtenu " .. fmt(actual), 2)
	end
end

function T.ok(v, msg)
	if not v then error(msg or "condition fausse", 2) end
	return v
end

-- À `ecart` près.
function T.near(actual, expected, ecart, msg)
	if math.abs(actual - expected) > ecart then
		error((msg and (msg .. " : ") or "") .. ("attendu %s à %s près, obtenu %s"):format(expected, ecart, actual), 2)
	end
end

function T.contains(haystack, needle, msg)
	if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
		error((msg and (msg .. " : ") or "") .. fmt(needle) .. " absent de " .. fmt(haystack), 2)
	end
end

function T.not_contains(haystack, needle, msg)
	if type(haystack) == "string" and haystack:find(needle, 1, true) then
		error((msg and (msg .. " : ") or "") .. fmt(needle) .. " présent dans " .. fmt(haystack), 2)
	end
end

-- Environnement prêt à l'emploi : amebots chargé dans le mock.
--   opts.settings : réglages (minetest.conf) ; opts.ollama(req, body) -> contenu renvoyé par le faux modèle
--   (texte) ou { code = 500 } ; sans opts.ollama, le faux modèle répond une décision « attendre ».
function T.env(opts)
	opts = opts or {}
	-- la rêverie appelle le modèle d'elle-même (J8) : éteinte, sauf dans les tests qui la demandent
	opts.settings = opts.settings or {}
	opts.settings.amebots_reverie = opts.settings.amebots_reverie or "0"
	-- le journal du soir (SPEC §4.7) dépend de l'heure du poste : éteint, sauf dans ses tests (.tests/test_soir.lua)
	opts.settings.amebots_soir_heure = opts.settings.amebots_soir_heure or "-1"
	-- l'installation (SPEC §3.9) occupe les bots à leur arrivée : de même (.tests/test_installation.lua)
	opts.settings.amebots_installation = opts.settings.amebots_installation or "false"
	-- pas de repos d'Ollama non plus (SPEC §10.8), sauf dans les tests qui le demandent
	opts.settings.amebots_ollama_part = opts.settings.amebots_ollama_part or "100"
	-- habitudes (SPEC §4.6) : de même (.tests/test_habitudes.lua)
	opts.settings.amebots_habitudes = opts.settings.amebots_habitudes or "false"
	-- suites automatiques (SPEC §4.6) : de même, elles ont leurs tests (.tests/test_suites.lua)
	opts.settings.amebots_suites = opts.settings.amebots_suites or "0"
	local env = Mock.new({ settings = opts.settings, http = opts.http, mods = opts.mods })
	env.http_handler = function(req)
		if req.url:match("/api/tags$") then -- modèles présents : ceux des réglages et des fiches (sauf opts.tags)
			local s, models = env.settings, {}
			local noms = opts.tags
			if not noms then
				noms = {}
				for k, v in pairs(s) do if k:match("^amebots_ollama_modele_") then noms[#noms + 1] = v end end
				for _, f in ipairs(amebots.fiches.liste) do noms[#noms + 1] = f.ollama end
			end
			for _, m in ipairs(noms) do models[#models + 1] = { name = m } end
			return { succeeded = true, code = 200, data = env.core.write_json({ models = models }) }
		end
		local body = env.core.parse_json(req.post_data or "") or {}
		local reply = opts.ollama and opts.ollama(req, body)
			or '{"pensee":"rien","action":{"outil":"attendre","args":{"secondes":60,"raison":"test"}}}'
		if type(reply) == "table" then
			return { succeeded = (reply.code or 0) > 0, code = reply.code or 0, data = reply.data or "" }
		end
		return { succeeded = true, code = 200, data = Mock.ollama_body(reply) }
	end
	env:load()
	return env
end

return T
