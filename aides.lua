-- Petites aides partagées par tout le mod : textes et résultats des outils, heure, place d'un bot, lecture et écriture
-- dans le mod storage. Chargé en premier (init.lua). Rien ici ne touche au monde ; les compilateurs purs (plans/,
-- lignes.lua…) n'en dépendent pas : ils se chargent sans moteur.
local M = {}

-- Textes et résultats d'un outil (docs/OUTILS.md §4) ----------------------------------------------------------------
-- Un message traduit, en français, pour le modèle.
function M.texte(s) return core.get_translated_string("fr", tostring(s or "")) end
function M.refus(r) return { ok = false, resume = M.texte(r), duree = "instant" } end
function M.fait(r) return { ok = true, resume = M.texte(r), duree = "instant" } end
function M.tache(r) return { ok = true, resume = M.texte(r), duree = "tache" } end

-- Le prénom d'un bot, tel que les joueurs le lisent (au-dessus de sa tête, dans le chat) : « Le Chef ».
function M.prenom(fiche) return (fiche.surnom:gsub("^%l", string.upper)) end

-- Nom en jeu d'un objet (savoir.lua) ; une position, sans parenthèses.
function M.nom_de(id) return amebots.savoir and amebots.savoir().nom(id) or id end
function M.en_clair(p) return ("%d,%d,%d"):format(p.x, p.y, p.z) end

-- Heure et place ------------------------------------------------------------------------------------------------------
function M.maintenant() return core.get_us_time() / 1e6 end

-- Où est le corps du bot, exactement ; et la case où sont ses pieds. nil s'il n'a pas de corps.
function M.position(bot)
	local o = amebots.presence.entite.objet(bot)
	return o and o:get_pos()
end
function M.pieds(bot)
	local p = M.position(bot)
	return p and amebots.presence.entite.noeud(p)
end

-- Mod storage ---------------------------------------------------------------------------------------------------------
-- Ce qui est gardé sous cette clé, ou nil. Le moteur écrit une table vide en null : à l'appelant de la remettre.
function M.lire(cle)
	local s = amebots.stockage:get_string(cle)
	return s ~= "" and core.parse_json(s) or nil
end
function M.ecrire(cle, v) amebots.stockage:set_string(cle, v and core.write_json(v) or "") end

-- Ce que contiennent ces piles : { [objet] = nombre }, ajouté à t s'il est donné.
function M.compter(piles, t)
	t = t or {}
	for _, p in ipairs(piles or {}) do
		local n = p:get_name()
		if not p:is_empty() then t[n] = (t[n] or 0) + p:get_count() end
	end
	return t
end

return M
