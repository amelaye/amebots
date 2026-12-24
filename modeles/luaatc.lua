-- Programmes des rails LuaATC (advtrains_luaautomation) : modèles RELUS et paramétrés (docs/SPEC.md §10.6,
-- CLAUDE.md §3.8), comme modeles/luacontroller.lua. Le modèle de langue choisit un nom et des paramètres typés ;
-- aucun texte venant de lui n'entre ici comme code : l'annonce est réduite à des lettres, chiffres et espaces, puis
-- citée (%q), les autres paramètres sont des nombres bornés.
-- Faits du mod (atc_rail.lua) : `event.train` au passage d'un train ; atc_arrow, vrai s'il va dans le sens du rail
-- (ici : il arrive) ; atc_send(commande) ; atc_set_text_inside(texte), que lisent les voyageurs assis. Aucun réveil
-- (interrupt) : ces programmes ne tournent qu'au passage d'un train.
local M = {}

-- terminus : le modèle vaut pour un bout de ligne (vrai), une gare de passage (faux).
M.MODELES = {
	terminus = { ligne = "arrêt, annonce, portes, attente, demi-tour", terminus = true, code = function(p)
		return ([[
if event.train and atc_arrow then
	atc_set_text_inside(%q)
	atc_send("B0 W O%s D%d OC D1 R S%d")
end]]):format(p.annonce, p.cote, p.attente, p.vitesse)
	end },
	passage = { ligne = "arrêt, annonce, portes, attente, et on repart", terminus = false, code = function(p)
		return ([[
if event.train and atc_arrow then
	atc_set_text_inside(%q)
	atc_send("B0 W O%s D%d OC D1 S%d")
end]]):format(p.annonce, p.cote, p.attente, p.vitesse)
	end },
}

function M.noms()
	local t = {}
	for n in pairs(M.MODELES) do t[#t + 1] = n end
	table.sort(t)
	return t
end

-- Lettres (accents compris), chiffres, espaces, apostrophes et tirets ; 40 octets au plus, jamais coupé dans un accent.
function M.annonce(texte)
	local s = tostring(texte or ""):gsub("[^%w \128-\255'%-]", ""):gsub("%s+", " "):sub(1, 40)
	while s ~= "" and s:byte(-1) >= 0xC0 do s = s:sub(1, -2) end
	local fin = s:match("[\192-\255][\128-\191]*$")
	if fin and #fin < (fin:byte(1) >= 0xF0 and 4 or fin:byte(1) >= 0xE0 and 3 or 2) then s = s:sub(1, -#fin - 1) end
	return s:match("^%s*(.-)%s*$")
end

local function borne(v, min, max, defaut)
	v = tonumber(v)
	if not v or v ~= v then v = defaut end
	return math.floor(math.max(min, math.min(max, v)))
end

-- args : { annonce, attente, vitesse, cote (« L » ou « R ») }. Renvoie le programme, ou nil, raison.
function M.programme(nom, args)
	local m = M.MODELES[nom]
	if not m then return nil, "modèle inconnu" end
	return m.code({ annonce = M.annonce(args.annonce), attente = borne(args.attente, 3, 120, 10),
		vitesse = borne(args.vitesse, 1, 10, 8), cote = args.cote == "L" and "L" or "R" }), m
end

return M
