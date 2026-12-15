-- Réglages amebots_* (settingtypes.txt), lus une fois au chargement et bornés. Logique pure : M.lire(get) se teste
-- sans moteur (get(nom) renvoie la chaîne du réglage ou nil).
local M = {}

M.TERRITOIRE_PRODUCTION = "-5637,6228,-4596,7389"

-- "a, b,c" -> { "a", "b", "c" } (casse gardée : les noms de joueurs se comparent exactement, docs/SPEC.md §9.1)
function M.liste(s)
	local t = {}
	for item in (s or ""):gmatch("[^,]+") do
		item = item:match("^%s*(.-)%s*$")
		if item ~= "" then t[#t + 1] = item end
	end
	return t
end

local function nombres(s, n)
	local t = {}
	for v in (s or ""):gmatch("[^,]+") do t[#t + 1] = tonumber(v) end
	if #t ~= n then return nil end
	for i = 1, n do if not t[i] then return nil end end
	return t
end

-- "x1,z1,x2,z2" -> { x1, z1, x2, z2 } ordonné (x1 <= x2, z1 <= z2), ou nil si invalide
function M.rectangle(s)
	local t = nombres(s, 4)
	if not t then return nil end
	return { x1 = math.min(t[1], t[3]), z1 = math.min(t[2], t[4]), x2 = math.max(t[1], t[3]),
		z2 = math.max(t[2], t[4]) }
end

-- "x,y,z" -> { x, y, z }, ou nil
function M.point(s)
	local t = nombres(s, 3)
	return t and { x = t[1], y = t[2], z = t[3] } or nil
end

local function borne(v, min, max) return math.max(min, math.min(max, v)) end

local function booleen(s, defaut)
	if s == nil or s == "" then return defaut end
	return s == "true" or s == "1"
end

-- Renvoie la configuration et la liste des erreurs (réglage invalide : valeur sûre, et erreur journalisée).
function M.lire(get)
	local erreurs = {}
	local territoire = M.rectangle(get("amebots_territoire") or M.TERRITOIRE_PRODUCTION)
	if not territoire then
		erreurs[#erreurs + 1] = "amebots_territoire invalide (x1,z1,x2,z2 attendu) : aucun bot ne sera invoqué"
	end
	local base_brute = get("amebots_base")
	local base = M.point(base_brute)
	if base_brute and base_brute ~= "" and not base then
		erreurs[#erreurs + 1] = "amebots_base invalide (x,y,z attendu) : centre du territoire utilisé"
	end
	local admins = get("amebots_admins")
	local confiance = get("amebots_joueurs_confiance")
	return {
		actif = booleen(get("amebots_actif"), true),
		invoques = M.liste(get("amebots_invoques_au_demarrage")),
		admins = M.liste(admins == nil and "amelaye" or admins),
		confiance = M.liste(confiance == nil and "Luffy0805,tanavit,turrican,Eolink" or confiance),
		territoire = territoire,
		base = base,
		max_blocs_forces = borne(tonumber(get("amebots_max_blocs_forces")) or 15, 1, 64),
	}, erreurs
end

return M
