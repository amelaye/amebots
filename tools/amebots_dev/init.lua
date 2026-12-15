-- amebots_dev : pilotage d'amebots dans un serveur headless, SANS client (outil de développement uniquement).
--
-- Boîte d'entrée  <monde>/amebots_inbox.txt, une ligne par ordre :
--   say<TAB>joueur<TAB>texte      un joueur parle dans le chat (ou tape une commande « /… »)
--   admin<TAB>commande            l'administratrice fictive « dev » tape « /amebots <commande> »
-- Tout passe par les VRAIS callbacks de chat, y compris celui du moteur qui exécute les commandes et vérifie les
-- privilèges : un test ne contourne jamais un contrôle d'autorité.
-- Boîte de sortie <monde>/amebots_outbox.txt : chaque message de chat émis, « horodatage<TAB>destinataire<TAB>texte »
-- (destinataire « * » = tout le monde, « <nom » = message tapé par ce joueur ; séquences de couleur retirées).
-- Au démarrage : comptes des joueurs fictifs, liste des objets enregistrés (<monde>/registered_items.txt).
--
-- Écrit par tools/server.sh (say, admin, as). Actif seulement si amebots_dev.enabled = true (posé par
-- tools/server.sh). Ce mod vit dans tools/ : il n'est jamais livré (make dist).

if not core.settings:get_bool("amebots_dev.enabled", false) then
	core.log("warning", "[amebots_dev] présent mais désactivé (amebots_dev.enabled = false)")
	return
end

local world = core.get_worldpath()
local INBOX = world .. "/amebots_inbox.txt"
local OUTBOX = world .. "/amebots_outbox.txt"

-- Joueurs fictifs du monde de test (skill headless-server) : « dev » est l'administratrice (réglage name = dev),
-- Luffy0805 et Eolink des joueurs de confiance (Eolink écrit en anglais dans les scénarios), alice et bob des
-- joueurs ordinaires.
local JOUEURS = { "dev", "Luffy0805", "Eolink", "alice", "bob" }

local function strip(text)
	return (tostring(text or ""):gsub("\27%([^)]*%)", ""):gsub("\27.", ""))
end

local function out(to, text)
	local f = io.open(OUTBOX, "a")
	if f then
		f:write(("%d\t%s\t%s\n"):format(os.time(), to, (strip(text):gsub("\n", "\\n"))))
		f:close()
	end
end

-- Capture de tout ce qui part dans le chat.
local real_send_all, real_send_player = core.chat_send_all, core.chat_send_player
core.chat_send_all = function(text, ...)
	out("*", text)
	return real_send_all(text, ...)
end
core.chat_send_player = function(name, text, ...)
	out(name, text)
	return real_send_player(name, text, ...)
end

-- Un message de chat comme le moteur le traite : callbacks dans l'ordre jusqu'au premier qui le consomme (le
-- premier est celui du moteur pour les commandes « / ») ; sinon diffusion publique.
local function chat(name, message)
	core.log("action", ("[amebots_dev] %s> %s"):format(name, message))
	out("<" .. name, message)
	for _, f in ipairs(core.registered_on_chat_messages) do
		local ok, consumed = pcall(f, name, message)
		if not ok then
			core.log("error", "[amebots_dev] erreur dans un callback de chat : " .. tostring(consumed))
			out(name, "ERREUR Lua : " .. tostring(consumed))
			return
		end
		if consumed then return end
	end
	core.chat_send_all("<" .. name .. "> " .. message)
end

local function run_line(line)
	local kind, a, b = line:match("^(%w+)\t([^\t]*)\t?(.*)$")
	if kind == "say" and a ~= "" and b ~= "" then
		chat(a, b)
	elseif kind == "admin" and a ~= "" then
		chat("dev", "/amebots " .. a)
	else
		core.log("warning", "[amebots_dev] ligne ignorée : " .. line)
	end
end

-- État des bots pour tools/server.sh bots : <monde>/amebots_state.json, réécrit toutes les 5 s.
local function ecrire_etat()
	local bots = {}
	for _, f in ipairs(amebots.fiches.liste) do
		local b = amebots.e.bots[f.nom] or {}
		bots[#bots + 1] = { nom = f.nom, surnom = f.surnom, present = b.present == true,
			actif = amebots.etat.actif(amebots.e, f.nom), pause = b.pause, pos = b.pos,
			corps = amebots.presence.entite.objet(f.nom) ~= nil, bloc_tenu = amebots.presence.carte.tenus[f.nom] ~= nil,
			privileges = core.privs_to_string(core.get_player_privs(f.nom), ",") }
	end
	local f = io.open(world .. "/amebots_state.json", "w")
	if f then
		f:write(core.write_json({ t = os.time(), urgence = amebots.e.urgence, bots = bots }, true))
		f:close()
	end
end

-- Journal de décisions pour tools/server.sh journal : <monde>/amebots_journal.json (20 dernières par bot), réécrit
-- seulement quand une décision a été ajoutée ou complétée.
local derniere_copie = ""
local function ecrire_journal()
	if not amebots.journal then return end
	local t = {}
	for _, f in ipairs(amebots.fiches.liste) do t[f.surnom] = amebots.journal.derniers(f.nom, 20) end
	local texte = core.write_json(t)
	if texte == derniere_copie then return end
	derniere_copie = texte
	local fh = io.open(world .. "/amebots_journal.json", "w")
	if fh then fh:write(texte); fh:close() end
end

local acc, depuis_etat = 0, 0
core.register_globalstep(function(dtime)
	acc = acc + dtime
	if acc < 0.5 then return end
	depuis_etat = depuis_etat + acc
	acc = 0
	if depuis_etat >= 5 then depuis_etat = 0; ecrire_etat(); ecrire_journal() end
	local f = io.open(INBOX, "r")
	if not f then return end
	local data = f:read("*a")
	f:close()
	if data == "" then return end
	local w = io.open(INBOX, "w")
	if w then w:close() end
	for line in data:gmatch("[^\n]+") do run_line(line) end
end)

-- Comptes des joueurs fictifs : sans compte, core.check_player_privs échoue pour tout le monde (même « dev »).
-- Au premier pas du serveur : la base d'authentification est interdite pendant le chargement des mods.
core.after(0, function()
	local auth = core.get_auth_handler()
	for _, name in ipairs(JOUEURS) do
		if not auth.get_auth(name) then
			auth.create_auth(name, core.get_password_hash(name, tostring(math.random()) .. os.time()))
			core.log("action", "[amebots_dev] compte fictif créé : " .. name)
		end
	end
end)

-- Monde de test (skill headless-server), créé une seule fois : zones d'humains fictifs (maison d'alice DANS le
-- territoire, bloc de protection de bob au bord, zone de Luffy0805), base commune des bots et repère « base ».
local function monde_de_test()
	local marque = world .. "/amebots_dev_monde.txt"
	local f = io.open(marque, "r")
	if f then f:close(); return end
	local function sol(x, z) return { x = x, y = (core.get_spawn_level(x, z) or 9), z = z } end
	if areas then
		local a = sol(40, 30)
		areas:add("alice", "maison d'alice", { x = 35, y = a.y - 5, z = 25 }, { x = 45, y = a.y + 15, z = 35 }, nil)
		local l = sol(-60, -60)
		areas:add("Luffy0805", "zone de Luffy0805", { x = -65, y = l.y - 5, z = -65 }, { x = -55, y = l.y + 15, z = -55 },
			nil)
		areas:save()
	end
	if core.get_modpath("protector") then
		local b = sol(94, 0)
		core.set_node(b, { name = "protector:protect" })
		core.get_meta(b):set_string("owner", "bob")
	end
	local base = amebots.cfg.base or { x = 0, y = 9, z = 0 }
	local p1, p2 = { x = base.x - 8, y = base.y - 8, z = base.z - 8 }, { x = base.x + 8, y = base.y + 15, z = base.z + 8 }
	local premier = amebots.fiches.liste[1]
	local refus = amebots.zones.refus_ouverture(premier, "base", p1, p2, true)
	if refus then
		core.log("warning", "[amebots_dev] base commune non ouverte : " .. refus)
	else
		local invites = {}
		for i = 2, #amebots.fiches.liste do invites[#invites + 1] = amebots.fiches.liste[i].nom end
		amebots.zones.ouvrir(premier, "base", p1, p2, invites, "amebots_dev")
	end
	amebots.zones.repere("base", base)
	local m = io.open(marque, "w")
	if m then m:write(os.date()); m:close() end
	core.log("action", "[amebots_dev] monde de test créé (alice, bob, Luffy0805, base commune)")
end

core.after(2, monde_de_test)

core.register_on_mods_loaded(function()
	-- Objets réellement enregistrés (« nom<TAB>description ») : palettes, catalogues, vérification des fiches.
	local names = {}
	for name in pairs(core.registered_items) do
		if name ~= "" and name ~= "air" and name ~= "ignore" and name ~= "unknown" then names[#names + 1] = name end
	end
	table.sort(names)
	local f = io.open(world .. "/registered_items.txt", "w")
	if not f then return end
	for _, name in ipairs(names) do
		f:write(name, "\t", (strip(core.registered_items[name].description or ""):gsub("\n.*", "")), "\n")
	end
	f:close()
	core.log("action", ("[amebots_dev] %d objets listés dans registered_items.txt"):format(#names))
end)

-- « /dev_terre » : première colonne de terre ferme en spirale autour de l'origine (core.get_spawn_level, sans
-- charger la carte), pour choisir amebots_base sur une carte réelle.
core.register_chatcommand("dev_terre", {
	description = "dev : terre ferme la plus proche de l'origine",
	func = function()
		for r = 0, 400, 8 do
			for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r }, { r, r }, { -r, -r }, { r, -r }, { -r, r } }) do
				local y = core.get_spawn_level(d[1], d[2])
				if y then return true, ("terre ferme : %d,%d,%d"):format(d[1], y, d[2]) end
			end
		end
		return false, "pas de terre ferme à moins de 400 blocs"
	end,
})

core.log("action", "[amebots_dev] actif : " .. INBOX .. " -> " .. OUTBOX)
