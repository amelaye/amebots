-- Intérieurs des conceptions d'Archi (demande de l'administratrice, 2026-12-24 : « les intérieurs sont importants, avec
-- homedecor ou ma_pops_furniture ») : logique pure. Chaque étage se partage en pièces ; chaque pièce a son usage,
-- donc ses
-- meubles : adossés aux murs, autour d'une table, posés sur un comptoir. Un meuble ne bouche ni porte, ni escalier, ni
-- fenêtre s'il est haut. Noms et face avant vérifiés dans le registre et sur un rendu (sens 0 : dos au nord, face au
-- sud).
local M = {}
local floor, max = math.floor, math.max

local POPS, HOME = "ma_pops_furniture:", "homedecor:"
local function couleurs(prefixe, ...)
	local t = {}
	for _, c in ipairs({ ... }) do t[#t + 1] = prefixe .. c end
	return t
end
-- clé -> { nœuds au choix (la conception en tire un, le même partout), large : 2 (déborde à sa gauche vue de face, soit
-- vers +X au sens 0), haut : 2, repli : ce qui en tient lieu sans les mods de meubles (sinon rien) }
M.MEUBLES = {
	canape = { couleurs(POPS .. "sofa_", "white", "blue", "red", "green", "brown", "grey") },
	table_basse = { { "lrfurn:coffeetable", POPS .. "end_table_wood", "xdecor:table" } },
	television = { { POPS .. "tv_off", HOME .. "television", "xdecor:tv" } },
	cheminee = { { POPS .. "fireplace" } },
	bibliotheque = { { HOME .. "openframe_bookshelf", "xdecor:multishelf", "default:bookshelf" },
		repli = "default:bookshelf" },
	horloge = { { HOME .. "grandfather_clock" }, haut = 2 },
	piano = { { HOME .. "piano" }, large = 2 },
	plante = { { HOME .. "potted_geranium", HOME .. "potted_tulip", HOME .. "potted_bonsai", "xdecor:potted_rose" } },
	table = { { POPS .. "table_wood", HOME .. "table_mahogany", "xdecor:table", "cottages:table" } },
	chaise = { { POPS .. "chair_wood", "xdecor:chair" } },
	evier = { { POPS .. "sink_white", POPS .. "sink_wood" } },
	comptoir = { { POPS .. "counter_white", POPS .. "counter_wood", "xdecor:cabinet" } },
	four = { { POPS .. "oven", HOME .. "oven" } },
	frigo = { { HOME .. "refrigerator_white", HOME .. "refrigerator_steel" }, haut = 2 },
	placard = { { POPS .. "upcabinet_white", POPS .. "upcabinet_wood" } },
	cafetiere = { { HOME .. "coffee_maker", HOME .. "toaster" } },
	lit = { { HOME .. "bed_regular" }, long = 2 },
	chevet = { { POPS .. "nightstand_wood", HOME .. "nightstand_oak_one_drawer" } },
	armoire = { { HOME .. "wardrobe" }, haut = 2 },
	lampe = { { HOME .. "oil_lamp_tabletop", HOME .. "candle" } },
	baignoire = { { HOME .. "bathtub_clawfoot_brass_taps", HOME .. "bathtub_clawfoot_chrome_taps" }, large = 2 },
	lavabo = { { HOME .. "sink", POPS .. "br_sink" } },
	toilettes = { { HOME .. "toilet", POPS .. "toilet_close" } },
	lave_linge = { { HOME .. "washing_machine" } },
	bureau = { { HOME .. "desk" }, large = 2 },
	fauteuil_bureau = { { HOME .. "office_chair_upscale", HOME .. "office_chair_basic" } },
	classeur = { { HOME .. "filing_cabinet" } },
	ordinateur = { { "computers:monitor" } },
	globe = { { HOME .. "desk_globe" } },
	etabli = { { "xdecor:workbench", "home_workshop_misc:tool_cabinet" } },
	outils = { { "home_workshop_misc:tool_cabinet" }, haut = 2 },
	tonneau = { { POPS .. "barrel", "xdecor:barrel" } },
	biere = { { "home_workshop_misc:beer_tap" } },
	banc = { { HOME .. "bench_large_1", HOME .. "bench_large_2" }, large = 2 },
	distributeur = { { "home_workshop_misc:soda_machine" }, haut = 2 },
	etagere = { { "xdecor:multishelf", "cottages:shelf", "vessels:shelf" } },
	portemanteau = { { HOME .. "coat_tree" }, haut = 2 },
	serveur = { { "computers:server" }, haut = 2 },
}
-- Orientation propre au lit de homedecor (son mod compte autrement) : sens du dos -> param2.
local LIT = { [0] = 3, 4, 2, 5 }

-- usage -> meubles adossés, dans l'ordre d'importance ; table : { table, chaise } au milieu ; dessus : { meuble qui
-- porte,
-- objet posé dessus } ; carrele : le sol change.
M.PIECES = {
	salon = { mur = { "canape", "canape", "television", "cheminee", "bibliotheque", "horloge", "plante", "piano" },
		milieu = "table_basse" },
	cuisine = { mur = { "evier", "comptoir", "four", "frigo", "comptoir", "comptoir" }, table = { "table", "chaise" },
		dessus = { "comptoir", "cafetiere" }, carrele = true },
	chambre = { mur = { "lit", "chevet", "armoire", "plante", "bibliotheque" }, dessus = { "chevet", "lampe" } },
	salle_de_bain = { mur = { "baignoire", "lavabo", "toilettes", "lave_linge" }, carrele = true },
	bureau = { mur = { "bureau", "bibliotheque", "classeur", "bibliotheque", "globe", "plante" }, dessus = { "bureau",
		"ordinateur" }, devant = { "bureau", "fauteuil_bureau" } },
	atelier = { mur = { "etabli", "outils", "etagere", "tonneau", "etabli", "tonneau" }, table = { "table", "chaise" } },
	taverne = { mur = { "comptoir", "comptoir", "tonneau", "tonneau", "cheminee", "etagere" }, table = { "table",
		"chaise" },
		tables = true, dessus = { "comptoir", "biere" } },
	boutique = { mur = { "etagere", "etagere", "comptoir", "etagere", "plante", "etagere" }, milieu = "comptoir" },
	bibliotheque = { mur = { "bibliotheque", "bibliotheque", "bibliotheque", "horloge", "bibliotheque", "bibliotheque",
		"globe" }, table = { "table", "chaise" } },
	attente = { mur = { "distributeur", "plante", "comptoir", "distributeur", "plante" }, bancs = true },
	laboratoire = { mur = { "serveur", "bureau", "serveur", "classeur", "bureau" }, dessus = { "bureau", "ordinateur" },
		devant = { "bureau", "fauteuil_bureau" } },
	entree = { mur = { "portemanteau", "horloge", "plante", "banc" } },
}
M.USAGES = {}
for u in pairs(M.PIECES) do M.USAGES[#M.USAGES + 1] = u end
table.sort(M.USAGES)

-- Pièces d'un étage quand le programme n'en dit rien.
local PAR_ETAGE = { { "salon", "cuisine" }, { "chambre", "salle_de_bain" }, { "bureau", "chambre" }, { "bibliotheque",
	"chambre" } }
local IMMEUBLE = { haussmann = true, brique = true, balcons = true }

local AILES = { "bureau", "bibliotheque", "atelier", "salon", "chambre" }
-- aile : numéro du volume (1 : le corps principal) ; rang : combien de pièces déjà servies.
function M.usages(g, etage, demandes, rang, aile)
	if demandes and #demandes > 0 then -- celles du programme, à la suite, étage après étage
		return { demandes[(rang - 1) % #demandes + 1].usage, demandes[rang % #demandes + 1].usage }
	end
	if g.halle then return { "attente", "attente" } end
	if IMMEUBLE[g.facade] then
		if etage == 0 then return { "entree", "boutique" } end
		return etage % 2 == 1 and { "salon", "cuisine" } or { "chambre", "salle_de_bain" }
	end
	if aile > 1 then
		local k = aile + etage
		return { AILES[k % #AILES + 1], AILES[(k + 1) % #AILES + 1] }
	end
	return PAR_ETAGE[etage % #PAR_ETAGE + 1]
end

-- Meubles de la palette : { ["meuble.<clé>"] = nœud, ou false } ; graine : fait varier d'une conception à l'autre.
function M.palette(existe, graine)
	local p = {}
	for cle, m in pairs(M.MEUBLES) do
		local bons = {}
		for _, n in ipairs(m[1]) do
			local r = existe(n)
			if r then bons[#bons + 1] = type(r) == "string" and r or n end
		end
		p["meuble." .. cle] = bons[(graine or 0) % max(1, #bons) + 1] or (m.repli and existe(m.repli) and m.repli) or false
	end
	return p
end

-- param2 d'un meuble dont le dos regarde q (0 : +Z, 1 : +X, 2 : −Z, 3 : −X), une fois le bâtiment orienté.
function M.param2(role, q) return role == "meuble.lit" and LIT[q % 4] or q % 4 end

local DOS = { [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } } -- sens -> où est le mur
local COTE = { [0] = { 1, 0 }, { 0, -1 }, { -1, 0 }, { 0, 1 } } -- vers où déborde un meuble large

-- Meuble une pièce : r = { x0, z0, x1, z1, y } (cases libres, y : au-dessus du plancher). reserve(x, z) : passage à
-- laisser libre. c : cases (plans/commun.lua).
function M.meubler(c, r, usage, reserve)
	local piece = M.PIECES[usage]
	if not piece then return 0 end
	local y, n = r.y, 0
	local function role(x, yy, z)
		local v = c.role(x, yy, z)
		return v ~= "vide" and v or nil
	end
	local function libre(x, z, haut)
		if x < r.x0 or x > r.x1 or z < r.z0 or z > r.z1 or reserve(x, z) then return false end
		if c.role(x, y, z) == "vide" then return false end -- percé exprès : un passage, une trémie, devant une porte
		local sol = role(x, y - 1, z)
		if not sol or sol:find("@", 1, true) then return false end
		for h = 0, max(1, haut or 1) - 1 do if role(x, y + h, z) then return false end end
		return true
	end
	local function poser(cle, x, z, q, h) c.poser(x, y + (h or 0), z, "meuble." .. cle, q); n = n + 1 end
	if piece.carrele then
		for x = r.x0, r.x1 do for z = r.z0, r.z1 do
			if role(x, y - 1, z) == "sol" then c.poser(x, y - 1, z, "carrelage") end
		end end
	end
	-- les places le long des murs : nord, sud, puis les côtés ; du coin vers le milieu
	local places = {}
	local function mur(q, a0, a1, fixe)
		for k = 0, a1 - a0 do
			local a = a0 + (k % 2 == 0 and k / 2 or a1 - a0 - (k - 1) / 2)
			places[#places + 1] = (q == 0 or q == 2) and { a, fixe, q } or { fixe, a, q }
		end
	end
	mur(0, r.x0, r.x1, r.z1)
	mur(2, r.x0, r.x1, r.z0)
	mur(1, r.z0, r.z1, r.x1)
	mur(3, r.z0, r.z1, r.x0)
	local restant = max(2, floor((r.x1 - r.x0 + r.z1 - r.z0 + 2) * 0.8)) -- jamais tous les murs pris
	for _, cle in ipairs(piece.mur) do
		local m = M.MEUBLES[cle]
		if restant <= 0 then break end
		for i, p in ipairs(places) do
			local x, z, q = p[1], p[2], p[3]
			local d, l = DOS[q], COTE[q]
			local ok = libre(x, z, m.haut)
			for h = 0, (m.haut or 1) - 1 do -- un vrai mur derrière, pas une fenêtre ni un passage
				local dos = role(x + d[1], y + h, z + d[2])
				ok = ok and dos ~= nil and dos ~= "verre" and dos ~= "porte" and not dos:find("^meuble")
			end
			if ok and m.large == 2 then ok = libre(x + l[1], z + l[2], m.haut) end
			if ok and m.long == 2 then ok = libre(x - d[1], z - d[2]) end
			if ok then
				table.remove(places, i)
				local px, pz = x, z
				if m.long == 2 then px, pz = x - d[1], z - d[2] end -- le lit se pose par le pied, la tête au mur
				poser(cle, px, pz, q)
				if m.large == 2 then c.poser(x + l[1], y, z + l[2], "reserve") end
				if m.long == 2 then c.poser(x, y, z, "reserve") end
				if (m.haut or 1) == 2 then c.poser(x, y + 1, z, "reserve") end
				if piece.dessus and piece.dessus[1] == cle and not role(x, y + 1, z) then poser(piece.dessus[2], x, z, q, 1) end
				if piece.devant and piece.devant[1] == cle and libre(x - d[1], z - d[2]) then
					poser(piece.devant[2], x - d[1], z - d[2], (q + 2) % 4)
				end
				restant = restant - (m.large or 1)
				break
			end
		end
	end
	-- au milieu : une table et ses chaises (plusieurs dans une taverne), une table basse, ou des rangées de bancs
	local cx, cz = floor((r.x0 + r.x1) / 2), floor((r.z0 + r.z1) / 2)
	local function tablee(x, z)
		if not libre(x, z) then return end
		poser(piece.table[1], x, z, 0)
		for q = 0, 3 do
			local d = DOS[q]
			if libre(x + d[1], z + d[2]) then poser(piece.table[2], x + d[1], z + d[2], q) end
		end
	end
	if piece.table and r.x1 - r.x0 >= 4 and r.z1 - r.z0 >= 4 then
		if piece.tables then
			for x = r.x0 + 2, r.x1 - 2, 4 do for z = r.z0 + 2, r.z1 - 2, 4 do tablee(x, z) end end
		else
			tablee(cx, cz)
		end
	elseif piece.milieu and r.x1 - r.x0 >= 4 and r.z1 - r.z0 >= 4 and libre(cx, cz) then
		poser(piece.milieu, cx, cz, 0)
	elseif piece.bancs then
		for z = r.z0 + 3, r.z1 - 3, 3 do
			for x = r.x0 + 3, r.x1 - 4, 3 do
				if libre(x, z) and libre(x + 1, z) and libre(x, z - 1) then
					poser("banc", x, z, 0)
					c.poser(x + 1, y, z, "reserve")
				end
			end
		end
	end
	return n
end

return M
