-- Consignes permanentes de l'administratrice (docs/SPEC.md §9.5) : 10 par bot et 10 pour tous, 200 caractères,
-- toujours dans le prompt, au-dessus de tout le reste. Créées par /amebots consigne, ou par l'outil noter_consigne
-- quand le déclencheur est un message de l'administratrice. Mod storage ; jamais effacées par /amebots oublie.
local M = {}
local S = core.get_translator("amebots")

local MAX, LONGUEUR = 10, 200

local function lire()
	local s = amebots.stockage:get_string("consignes")
	local d = s ~= "" and core.parse_json(s) or {}
	d.suivant, d.liste = d.suivant or 1, d.liste or {}
	return d
end

local function ecrire(d) amebots.stockage:set_string("consignes", core.write_json(d)) end

-- cible : nom d'un bot, ou "tous". Renvoie l'identifiant, ou nil, raison.
function M.ajouter(cible, texte, par)
	texte = amebots.esprit.decision.nettoyer(texte, LONGUEUR)
	if texte == "" then return nil, S("Consigne vide.") end
	local d = lire()
	local n = 0
	for _, c in ipairs(d.liste) do if c.cible == cible then n = n + 1 end end
	if n >= MAX then return nil, S("Déjà @1 consignes pour @2 : en retirer une d'abord.", MAX, cible) end
	local id = d.suivant
	d.suivant = id + 1
	d.liste[#d.liste + 1] = { id = id, cible = cible, texte = texte, par = par or "?", t = os.time() }
	ecrire(d)
	core.log("action", ("[amebots] consigne n° %d pour %s par %s"):format(id, cible, par or "?"))
	return id
end

function M.retirer(id)
	local d = lire()
	for i, c in ipairs(d.liste) do
		if c.id == id then
			table.remove(d.liste, i)
			ecrire(d)
			return true
		end
	end
	return false
end

-- Consignes d'un bot (bot = nil : toutes), dans l'ordre de création : { id, cible, texte, par, t }.
function M.liste(bot)
	local t = {}
	for _, c in ipairs(lire().liste) do
		if not bot or c.cible == bot or c.cible == "tous" then t[#t + 1] = c end
	end
	return t
end

-- Textes pour le prompt d'un bot : celles pour tous, puis les siennes.
function M.pour(bot)
	local tous, siennes = {}, {}
	for _, c in ipairs(M.liste(bot)) do
		if c.cible == "tous" then tous[#tous + 1] = c.texte else siennes[#siennes + 1] = c.texte end
	end
	for _, s in ipairs(siennes) do tous[#tous + 1] = s end
	return tous
end

return M
