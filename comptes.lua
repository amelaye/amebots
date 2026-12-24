-- Comptes des bots (docs/SPEC.md §3.2, CLAUDE.md §3.7) : création avec un mot de passe aléatoire jamais gardé,
-- privilèges de la fiche appliqués à la création seulement, noms « AmeBot-* » refusés à la connexion, et soupape
-- « privilège accordé par un mod » (§10.7, point 10).
local autorite = dofile(amebots.modpath .. "/autorite.lua")

local M = {}
local S = core.get_translator("amebots")

local en_application = {} -- [nom] = true pendant que comptes.lua applique la fiche (seule exception à la soupape)
local a_verifier = {}     -- [nom .. " " .. priv] = { nom, priv, admin = bool } : octrois à juger au pas suivant

local function mot_de_passe()
	local sr = SecureRandom and SecureRandom()
	if sr then
		local octets = sr:next_bytes(24)
		return (octets:gsub(".", function(c) return ("%02x"):format(c:byte()) end))
	end
	local pcg = PcgRandom(core.get_us_time() % 2147483647)
	local t = {}
	for i = 1, 24 do t[i] = ("%02x"):format(pcg:next(0, 255)) end
	return table.concat(t)
end

-- Privilèges de la fiche réellement enregistrés sur ce serveur (un privilège d'un mod absent est ignoré et signalé).
local function privileges(fiche)
	local p = {}
	for _, priv in ipairs(fiche.privileges) do
		if core.registered_privileges[priv] then
			p[priv] = true
		else
			core.log("warning", ("[amebots] %s : privilège « %s » inconnu ici (mod absent), ignoré"):format(fiche.nom, priv))
		end
	end
	return p
end

-- Privilèges ajoutés à une fiche après la création des comptes : { [bot] = { [privilège] = true } }. Un compte d'avant
-- ne dit pas s'il lui manque parce qu'il est nouveau ou parce que l'administratrice l'a retiré : seuls ceux-ci se
-- donnent.
local AJOUTES = { ["AmeBot-Builder1"] = { teleport = true } } -- voyages d'Archi, administratrice, 2026-12-24
local function cle_declares(nom) return "privs_declares:" .. nom end
local function noter_declares(fiche)
	amebots.stockage:set_string(cle_declares(fiche.nom), table.concat(fiche.privileges, ","))
end

function M.appliquer(fiche)
	en_application[fiche.nom] = true
	core.set_player_privs(fiche.nom, privileges(fiche))
	en_application[fiche.nom] = nil
	core.log("action", ("[amebots] privilèges de %s : %s"):format(fiche.nom,
		core.privs_to_string(core.get_player_privs(fiche.nom), ", ")))
end

-- Donne à un compte existant ce que sa fiche déclare de nouveau, UNE fois (demande de l'administratrice) :
-- ce qu'elle retire ensuite par /revoke ne revient jamais. Renvoie la liste donnée.
function M.completer(fiche)
	if not core.get_auth_handler().get_auth(fiche.nom) then return {} end
	local lu, deja, donnes = amebots.stockage:get_string(cle_declares(fiche.nom)), {}, {}
	if lu == "" then
		for _, p in ipairs(fiche.privileges) do deja[p] = not (AJOUTES[fiche.nom] or {})[p] end
	else
		for p in lu:gmatch("[^,]+") do deja[p] = true end
	end
	local privs = core.get_player_privs(fiche.nom)
	for _, p in ipairs(fiche.privileges) do
		if not deja[p] and core.registered_privileges[p] and not privs[p] then
			privs[p] = true
			donnes[#donnes + 1] = p
		end
	end
	if #donnes > 0 then
		en_application[fiche.nom] = true
		core.set_player_privs(fiche.nom, privs)
		en_application[fiche.nom] = nil
		core.log("action", ("[amebots] %s reçoit ce que sa fiche déclare de nouveau : %s"):format(fiche.nom,
			table.concat(donnes, ", ")))
	end
	noter_declares(fiche)
	return donnes
end

-- Crée le compte s'il n'existe pas. Interdit pendant le chargement des mods (« Calling this function during script
-- init is disallowed », vérifié au J1) : à appeler depuis une commande ou core.after.
function M.assurer(fiche)
	local auth = core.get_auth_handler()
	if auth.get_auth(fiche.nom) then return false end
	auth.create_auth(fiche.nom, core.get_password_hash(fiche.nom, mot_de_passe()))
	core.log("action", "[amebots] compte créé : " .. fiche.nom)
	M.appliquer(fiche)
	noter_declares(fiche)
	return true
end

local function juger()
	local cas = a_verifier
	a_verifier = {}
	for _, c in pairs(cas) do
		if not c.admin and core.get_player_privs(c.nom)[c.priv] then
			local privs = core.get_player_privs(c.nom)
			privs[c.priv] = nil
			en_application[c.nom] = true
			core.set_player_privs(c.nom, privs)
			en_application[c.nom] = nil
			amebots.disjoncteur.alerter(c.nom, ("privilège « %s » accordé par %s, sans /grant de l'administratrice : "
				.. "retiré"):format(c.priv, c.par or "un mod"))
		end
	end
end

function M.init(fiches)
	core.register_on_prejoinplayer(function(name)
		if autorite.nom_reserve(name) then
			core.log("action", "[amebots] connexion refusée (nom réservé) : " .. name)
			return S("Ce nom est réservé aux AmeBots.")
		end
	end)

	-- Un /grant passe ici deux fois : d'abord sans auteur (core.set_player_privs, builtin/game/auth.lua), puis avec
	-- le nom de l'auteur (builtin/game/chat.lua). On juge donc au pas suivant : retiré sauf si l'administratrice
	-- l'a accordé. Toujours renvoyer true, sinon les callbacks des autres mods ne sont pas appelés.
	core.register_on_priv_grant(function(name, granter, priv)
		if fiches.par_nom[name] and not en_application[name] then
			local cle = name .. " " .. priv
			local c = a_verifier[cle] or { nom = name, priv = priv }
			if granter then
				c.par = granter
				c.admin = c.admin or amebots.statut(granter) == "ADMIN"
			end
			if next(a_verifier) == nil then core.after(0, juger) end
			a_verifier[cle] = c
		end
		return true
	end)
end

return M
