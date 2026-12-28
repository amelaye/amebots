-- Outil commun `faire_lit` (docs/OUTILS.md §4, SPEC §4.7) : le bot fabrique son lit et le pose à la base
-- (corps/lit.lua). Proposé seulement à celui qui n'en a pas.
local M = { liste = { "faire_lit" } }

function M.disponible(bot) return amebots.lit.modele() ~= nil and (not bot or not amebots.lit.position(bot)) end

M.defs = { faire_lit = {
	args = {},
	ligne = "faire_lit() — fabriquer ton lit et le poser à la base",
	executer = function(bot, _, fini)
		local ok, raison = amebots.lit.faire(bot, fini)
		if not ok then
			return { ok = false, resume = core.get_translated_string("fr", raison), duree = "instant" }
		end
		return { ok = true, resume = "tu vas faire ton lit", duree = "tache" }
	end,
} }

return M
