-- Programmes de contrôleurs Lua (mesecons) : modèles RELUS et paramétrés (docs/SPEC.md §10.6, CLAUDE.md §3.8). Le
-- modèle de langue choisit un nom et des paramètres typés ; aucun texte venant de lui n'entre ici comme code : les
-- canaux et le titre sont réduits à des lettres, chiffres et tirets puis cités (%q), les autres paramètres sont des
-- nombres bornés.
-- Faits du mod (mesecons_luacontroller/init.lua) : bornes a (ouest), b (nord), c (est), d (sud) ; `interrupt` relance
-- le programme ; plus de 20 réveils par seconde le font griller : ici, jamais plus d'un toutes les deux secondes, hors
-- signaux reçus.
local M = {}

-- args : paramètres (noms communs à tous les modèles, valeurs par défaut) ; sorties, entrees : bornes utilisées, dans
-- l'ordre ; code(p) : le programme.
M.MODELES = {
	eclairage_nuit = { ligne = "sort en a la nuit, d'après l'horloge", sorties = { "a" }, entrees = {},
		args = { canal = "horloge" }, code = function(p)
			return ([[
if event.type == "program" or event.type == "interrupt" then
	digiline_send(%q, "GET")
	interrupt(10)
elseif event.type == "digiline" and event.channel == %q and type(event.msg) == "number" then
	port.a = event.msg < 0.23 or event.msg > 0.77
end]]):format(p.canal, p.canal)
		end },
	seuil_lumiere = { ligne = "sort en a quand le capteur de lumière voit moins que `seuil`", sorties = { "a" },
		entrees = {}, args = { canal = "lumiere", seuil = 8 }, code = function(p)
			return ([[
if event.type == "program" or event.type == "interrupt" then
	digiline_send(%q, "GET")
	interrupt(5)
elseif event.type == "digiline" and event.channel == %q and type(event.msg) == "number" then
	port.a = event.msg < %d
end]]):format(p.canal, p.canal, p.seuil)
		end },
	bascule = { ligne = "chaque signal reçu en b allume ou éteint a", sorties = { "a" }, entrees = { "b" }, args = {},
		code = function()
			return [[
if event.type == "program" then
	mem.allume = false
elseif event.type == "on" and event.pin.name == "B" then
	mem.allume = not mem.allume
end
port.a = mem.allume]]
		end },
	minuterie = { ligne = "un signal reçu en b allume a pendant `secondes`", sorties = { "a" }, entrees = { "b" },
		args = { secondes = 5 }, code = function(p)
			return ([[
if event.type == "on" and event.pin.name == "B" then
	port.a = true
	interrupt(%d, "fin")
elseif event.type == "interrupt" or event.type == "program" then
	port.a = false
end]]):format(p.secondes)
		end },
	clignotant = { ligne = "a s'allume et s'éteint toutes les `secondes`", sorties = { "a" }, entrees = {},
		args = { secondes = 3 }, code = function(p)
			return ([[
if event.type == "program" or event.type == "interrupt" then
	port.a = not port.a
	interrupt(%d)
end]]):format(p.secondes)
		end },
	heure_ecran = { ligne = "écrit l'heure sur l'écran, d'après l'horloge", sorties = {}, entrees = {},
		args = { canal = "horloge", canal_ecran = "ecran" }, code = function(p)
			return ([[
if event.type == "program" or event.type == "interrupt" then
	digiline_send(%q, "GET")
	interrupt(20)
elseif event.type == "digiline" and event.channel == %q and type(event.msg) == "number" then
	local m = math.floor(event.msg * 1440)
	digiline_send(%q, "Il est | " .. string.format("%%02d h %%02d", math.floor(m / 60), m %% 60))
end]]):format(p.canal, p.canal, p.canal_ecran)
		end },
	-- le tableau de la place (outils/equipements.lua) ; interne : le modèle de langue ne peut pas le choisir
	accueil_ville = { ligne = "accueille sur l'écran, et donne l'heure", sorties = {}, entrees = {}, interne = true,
		args = { canal = "horloge", canal_ecran = "ecran", titre = "la ville" }, code = function(p)
			return ([[
if event.type == "program" or event.type == "interrupt" then
	digiline_send(%q, "GET")
	interrupt(20)
elseif event.type == "digiline" and event.channel == %q and type(event.msg) == "number" then
	local m = math.floor(event.msg * 1440)
	digiline_send(%q, "Bienvenue | " .. %q .. " | " .. string.format("%%02d h %%02d", math.floor(m / 60), m %% 60))
end]]):format(p.canal, p.canal, p.canal_ecran, p.titre)
		end },
}

function M.noms()
	local t = {}
	for n, m in pairs(M.MODELES) do if not m.interne then t[#t + 1] = n end end
	table.sort(t)
	return t
end

-- Canal : lettres, chiffres et tirets, 24 au plus ; "" s'il n'en reste rien.
function M.canal(texte) return (tostring(texte or ""):gsub("[^%w_%-]", ""):sub(1, 24)) end

-- Un nom à écrire : lettres sans accent, chiffres, espaces et tirets, 24 au plus.
function M.titre(texte)
	return (tostring(texte or ""):gsub("[^%w %-]", " "):gsub("%s+", " "):gsub("^ ", ""):sub(1, 24):gsub(" $", ""))
end

local BORNES = { seuil = { 1, 14 }, secondes = { 2, 600 } }

-- Le programme d'un modèle, ou nil, raison. args : ce que le modèle de langue a donné (facultatif, revérifié ici).
function M.programme(nom, args)
	local m = M.MODELES[nom]
	if not m then return nil, "programme inconnu : " .. M.canal(nom) end
	local p = {}
	for cle, defaut in pairs(m.args) do
		local v = (args or {})[cle]
		if type(defaut) == "number" then
			v = tonumber(v) or defaut
			if v ~= v then v = defaut end
			p[cle] = math.floor(math.max(BORNES[cle][1], math.min(BORNES[cle][2], v)))
		else
			v = cle == "titre" and M.titre(v) or cle ~= "titre" and M.canal(v) or ""
			p[cle] = v ~= "" and v or defaut
		end
	end
	return m.code(p), m
end

return M
