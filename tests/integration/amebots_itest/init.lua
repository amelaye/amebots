-- Mod de vérification exécuté dans un VRAI serveur Luanti headless (tests/integration/run.sh), avec un faux Ollama.
-- Il pilote amebots par ses vrais points d'entrée (callbacks de chat, y compris celui du moteur qui exécute les
-- commandes en vérifiant les privilèges) et journalise :
--   « [amebots_itest] OK … », « [amebots_itest] ÉCHEC … », « [amebots_itest] CONNU … » (bug connu, attendu, non
--   bloquant ; s'il disparaît : « [amebots_itest] CORRIGÉ … », à retirer de la liste des bugs connus).
-- Dernière ligne : « [amebots_itest] FIN : <n> échec(s) », puis arrêt du serveur.
-- Joueurs (réglages de run.sh) : itest_admin (administratrice), itest_confiance (confiance), itest_joueur (ordinaire).

local failures = 0
local captured = {} -- { to, text } : tout ce qui part dans le chat

local function log(kind, label)
	core.log(kind == "ÉCHEC" and "error" or "action", "[amebots_itest] " .. kind .. " " .. label)
end

local function check(ok, label)
	if ok then log("OK", label) else failures = failures + 1; log("ÉCHEC", label) end
end

local real_send_player = core.chat_send_player
core.chat_send_player = function(name, text, ...)
	captured[#captured + 1] = { to = name, text = text }
	return real_send_player(name, text, ...)
end

local function plain(text) return (tostring(text):gsub("\27%([^)]*%)", ""):gsub("\27.", "")) end

-- Un joueur tape un message ou une commande : chemin du moteur (callback de chat du builtin, privilèges vérifiés).
-- Renvoie le texte des réponses privées reçues par ce joueur.
local function tape(name, message)
	local debut = #captured + 1
	for _, f in ipairs(core.registered_on_chat_messages) do
		if f(name, message) then break end
	end
	local t = {}
	for i = debut, #captured do
		if captured[i].to == name then t[#t + 1] = plain(captured[i].text) end
	end
	return table.concat(t, "\n")
end

local steps = {}
local function step(label, fn) steps[#steps + 1] = { label = label, fn = fn } end

local function wait_for(cond, timeout, done)
	local elapsed = 0
	local function poll()
		local r = cond()
		if r or elapsed >= timeout then return done(r) end
		elapsed = elapsed + 0.25
		core.after(0.25, poll)
	end
	poll()
end

local function privs_attendus(fiche)
	local p = {}
	for _, priv in ipairs(fiche.privileges) do
		if core.registered_privileges[priv] then p[priv] = true end
	end
	return core.privs_to_string(p, ",")
end

local function corps()
	local n, par_bot = 0, {}
	for _, ent in pairs(core.luaentities) do
		if ent.name == "amebots:corps" then
			n = n + 1
			par_bot[ent._bot or "?"] = (par_bot[ent._bot or "?"] or 0) + 1
		end
	end
	return n, par_bot
end

-- 1. Socle (jalon J1)
step("socle", function(next_step)
	check(type(amebots) == "table" and type(amebots.version) == "string", "amebots chargé (version "
		.. tostring(amebots and amebots.version) .. ")")
	check(amebots.modpath == core.get_modpath("amebots"), "amebots.modpath")
	for _, dep in ipairs({ "default", "player_api", "fakelib", "areas", "protector" }) do
		check(core.get_modpath(dep) ~= nil, "dépendance présente : " .. dep)
	end
	check(core.get_modpath("amebots_dev") == nil, "l'outil de dev n'est pas chargé dans les tests")
	check(#amebots.fiches.liste == 7, ("7 fiches chargées (%d)"):format(#amebots.fiches.liste))
	next_step()
end)

-- 2. Faits du moteur dont dépend le mock des tests simulés (tests/mock_core.lua)
step("faits du moteur", function(next_step)
	local s = core.write_json({ n = 8192 })
	check(s == '{"n":8192.0}', "core.write_json écrit 8192 en décimal (" .. tostring(s)
		.. ") : entiers d'Ollama à écrire à la main (SPEC §5.1)")
	next_step()
end)

-- 3. Comptes des joueurs du test (création interdite pendant le chargement : premier pas)
step("joueurs du test", function(next_step)
	local auth = core.get_auth_handler()
	for _, name in ipairs({ "itest_admin", "itest_confiance", "itest_joueur" }) do
		if not auth.get_auth(name) then auth.create_auth(name, core.get_password_hash(name, "itest-" .. name)) end
	end
	check(amebots.statut("itest_admin") == "ADMIN", "statut ADMIN")
	check(amebots.statut("itest_confiance") == "CONFIANCE", "statut CONFIANCE")
	check(amebots.statut("itest_joueur") == "JOUEUR", "statut JOUEUR")
	check(amebots.statut("ITEST_CONFIANCE") == "JOUEUR", "casse exacte : ITEST_CONFIANCE n'est pas de confiance")
	check(amebots.statut("AmeBot-Miner1") == "BOT", "statut BOT")
	next_step()
end)

-- 4. Noms réservés à la connexion (docs/SPEC.md §3.2)
step("noms réservés", function(next_step)
	local function refuse(name)
		for _, f in ipairs(core.registered_on_prejoinplayers) do
			if f(name, "127.0.0.1") then return true end
		end
		return false
	end
	for _, name in ipairs({ "AmeBot-Builder1", "amebot-miner1", "AMEBOT-Pirate", "AmeBot-Nouveau" }) do
		check(refuse(name), "connexion refusée : " .. name)
	end
	check(not refuse("alice"), "connexion acceptée : alice")
	next_step()
end)

-- 5. Invocation : comptes créés avec les privilèges des fiches, un corps par bot, blocs tenus chargés
step("invocation", function(next_step)
	check(tape("itest_joueur", "/amebots invoquer tous"):find("réservée", 1, true) ~= nil,
		"invoquer refusé à un joueur ordinaire")
	check(corps() == 0, "aucun corps avant l'invocation")
	tape("itest_admin", "/amebots invoquer tous")
	for _, f in ipairs(amebots.fiches.liste) do
		local auth = core.get_auth_handler().get_auth(f.nom)
		check(auth ~= nil and auth.password ~= "", "compte créé avec un mot de passe : " .. f.nom)
		local ont = core.privs_to_string(core.get_player_privs(f.nom), ",")
		check(ont == privs_attendus(f), ("privilèges de %s = fiche (%s)"):format(f.nom, ont))
	end
	wait_for(function() return corps() == 7 end, 20, function()
		local n, par_bot = corps()
		check(n == 7, ("7 corps apparus (%d)"):format(n))
		for _, f in ipairs(amebots.fiches.liste) do
			local o = amebots.presence.entite.objet(f.nom)
			check(par_bot[f.nom] == 1, "un seul corps pour " .. f.nom)
			check(o and amebots.presence.dans_territoire(o:get_pos()), "corps dans le territoire : " .. f.nom)
		end
		check(amebots.presence.carte.compte() == 7, "7 blocs tenus chargés")
		next_step()
	end)
end)

-- 6. /stop et pauses (docs/SPEC.md §9.2) : immédiat, sans délai, règles de reprise
step("stop et reprise", function(next_step)
	local e = amebots.e
	check(tape("itest_joueur", "/stop Pioche"):find("signaler", 1, true) ~= nil,
		"/stop refusé à un joueur ordinaire, qui est orienté vers /amebots signaler")
	check(amebots.etat.actif(e, "AmeBot-Miner1"), "Pioche toujours actif après le refus")
	local t0 = core.get_us_time()
	tape("itest_confiance", "/stop pioche")
	check(not amebots.etat.actif(e, "AmeBot-Miner1"), ("/stop par un joueur de confiance : pause immédiate (%d µs)")
		:format(core.get_us_time() - t0))
	check(amebots.presence.carte.tenus["AmeBot-Miner1"] == nil, "bloc de Pioche libéré")
	tape("itest_admin", "/amebots pause Galène")
	check(tape("itest_confiance", "/amebots reprendre galene"):find("administratrice", 1, true) ~= nil,
		"un joueur de confiance ne relance pas un bot mis en pause par l'admin")
	tape("itest_confiance", "/amebots reprendre Pioche")
	check(amebots.etat.actif(e, "AmeBot-Miner1"), "un joueur de confiance relance sa propre pause")
	tape("itest_confiance", "/stop tous")
	check(e.urgence ~= nil and amebots.presence.carte.compte() == 0, "/stop tous : arrêt d'urgence, blocs libérés")
	tape("itest_confiance", "/amebots reprendre tous")
	check(e.urgence ~= nil, "un joueur de confiance ne lève pas l'arrêt d'urgence")
	tape("itest_admin", "/amebots reprendre tous")
	check(e.urgence == nil and amebots.etat.actif(e, "AmeBot-Miner2"), "l'admin relance tout")
	local incidents = amebots.disjoncteur.derniers(10)
	check(#incidents >= 3, ("arrêts et pauses journalisés dans les incidents (%d)"):format(#incidents))
	next_step()
end)

-- 7. Soupape « privilège accordé par un mod » (docs/SPEC.md §10.7, point 10)
step("privilège accordé par un mod", function(next_step)
	local privs = core.get_player_privs("AmeBot-Inge2")
	privs.fly = true
	core.set_player_privs("AmeBot-Inge2", privs) -- comme le mod goops_rings
	core.after(0.5, function()
		check(not core.get_player_privs("AmeBot-Inge2").fly, "fly accordé par un mod : retiré")
		check((amebots.disjoncteur.derniers(1)[1] or {}).quoi:find("fly", 1, true) ~= nil, "alerte et incident")
		tape("itest_admin", "/grant AmeBot-Inge2 fly")
		core.after(0.5, function()
			check(core.get_player_privs("AmeBot-Inge2").fly == true, "fly accordé par /grant de l'admin : gardé")
			tape("itest_admin", "/revoke AmeBot-Inge2 fly")
			next_step()
		end)
	end)
end)

-- 8. Renvoi et persistance
step("renvoi", function(next_step)
	tape("itest_admin", "/amebots renvoyer tous")
	wait_for(function() return corps() == 0 end, 5, function()
		check(corps() == 0, "renvoyer tous : plus aucun corps")
		check(amebots.presence.carte.compte() == 0, "renvoyer tous : plus aucun bloc tenu")
		local sauve = core.parse_json(amebots.stockage:get_string("etat")) or {}
		local b = (sauve.bots or {})["AmeBot-Builder1"] or {}
		check(b.present == false and b.pos ~= nil, "état sauvé : absent, dernière position gardée")
		next_step()
	end)
end)

local function run(i)
	if i > #steps then
		core.log(failures == 0 and "action" or "error", ("[amebots_itest] FIN : %d échec(s)"):format(failures))
		core.request_shutdown("fin des tests d'intégration", false, 0)
		return
	end
	local s = steps[i]
	local ok, err = pcall(s.fn, function() core.after(0, run, i + 1) end)
	if not ok then
		check(false, "étape « " .. s.label .. " » : erreur Lua : " .. tostring(err))
		core.after(0, run, i + 1)
	end
end

-- Laisser le serveur démarrer avant la première étape.
core.after(1, run, 1)
