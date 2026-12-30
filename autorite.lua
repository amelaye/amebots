-- Qui parle aux bots (docs/SPEC.md §9.1) et ce qu'il a le droit de leur faire faire. Logique pure, sans moteur.
-- Le statut vient UNIQUEMENT du nom authentifié (jamais du contenu d'un message) ; comparaison exacte des noms.
local M = {}

local function contient(liste, nom) return table.indexof(liste, nom) > 0 end

-- "ADMIN" | "CONFIANCE" | "BOT" | "JOUEUR". a_priv_server : le joueur a le privilège server.
function M.statut(nom, cfg, fiches, a_priv_server)
	if fiches.par_nom[nom] then return "BOT" end
	if a_priv_server or contient(cfg.admins, nom) then return "ADMIN" end
	if contient(cfg.confiance, nom) then return "CONFIANCE" end
	return "JOUEUR"
end

-- Nom réservé aux AmeBots (refusé à la connexion, casse ignorée) : docs/SPEC.md §3.2.
function M.nom_reserve(nom)
	return tostring(nom):lower():sub(1, 7) == "amebot-"
end

-- Actions de commande et statuts autorisés (docs/SPEC.md §9.2). « tous » = n'importe qui.
M.DROITS = {
	status = "tous", signaler = "tous",
	pause = "admin_confiance", reprendre = "admin_confiance", stop = "admin_confiance", incidents = "admin_confiance",
	invoquer = "admin", renvoyer = "admin", privs = "admin", zone = "admin", repere = "admin", annuler = "admin",
	annuler_chantier = "admin", journal = "admin", ordre = "admin_confiance", rappel = "admin_confiance",
	suivre = "admin_confiance",
	consigne = "admin", consignes = "admin", oublie = "admin", liens = "admin", validations = "admin", valider = "admin",
	refuser = "admin", carnet = "admin_confiance", commandes = "admin_confiance", charte = "admin_confiance",
	ville = "admin_confiance", soir = "admin",
}

function M.permis(statut, action)
	local droit = M.DROITS[action]
	if droit == "tous" then return statut ~= "BOT" end
	if droit == "admin_confiance" then return statut == "ADMIN" or statut == "CONFIANCE" end
	if droit == "admin" then return statut == "ADMIN" end
	return false
end

return M
