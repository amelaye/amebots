-- Tunneliers Digtron (docs/OUTILS.md §8, docs/SPEC.md §10.6 ; jalon J7, partie B) : logique pure, testable sans
-- moteur. Une machine est une liste de pièces { nom, pos, param2 } : un plan de têtes de forage N × N, et derrière
-- lui le module de contrôle, le stockage, le combustible et la lumière. Un cycle est PRÉDIT avant d'être lancé : les
-- blocs creusés (devant les têtes), les places occupées après, les places laissées vides ; puis le monde est comparé
-- à cette prédiction. Horizontal seulement ; jamais de contrôleur automatique ni de constructeur.
local M = {}

-- Pas de 10 × 10 : un mineur ne vole pas, il ne peut pas poser des têtes à 10 blocs de haut.
M.COTES = { tunnelier_3x3 = 3, tunnelier_5x5 = 5 }
M.COTE_DUR = 10     -- règle du serveur : jamais plus de 10 × 10
M.CYCLES_MAX = 32   -- cycles par appel
M.MARGE_LIQUIDE = 2 -- ni lave ni eau à moins de 2 blocs de ce qui sera creusé
M.CONTROLE = "digtron:controller"
M.TETE = "digtron:digger"
M.STOCK = "digtron:inventory"
M.FEU = "digtron:fuelstore"
M.LUMIERE = "digtron:light"

-- param2 (facedir) : la tête et le contrôle regardent dans la direction du tunnel (core.facedir_to_dir).
local DIRECTIONS = { nord = { 0, 1, 0 }, est = { 1, 0, 1 }, sud = { 0, -1, 2 }, ouest = { -1, 0, 3 } }

local function v(x, y, z) return { x = x, y = y, z = z } end
local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
M.cle = cle

-- Machine d'un modèle, posée au sol : `pied` est la case du bas, au milieu du plan des têtes (cote pair : le milieu
-- est à gauche du centre). Le bot se tient deux cases derrière les têtes, `poste`. Renvoie
-- { pieces, controle, poste, dir, cote } ou nil, raison.
function M.machine(modele, pied, direction, cote_max)
	local n, d = M.COTES[modele], DIRECTIONS[direction]
	if not n then return nil, "modèle inconnu" end
	if not d then return nil, "direction inconnue" end
	if n > math.min(cote_max or M.COTE_DUR, M.COTE_DUR) then return nil, "tunnelier trop grand pour ce serveur" end
	local r = { d[2], -d[1] } -- la droite, vue de dos
	local pieces = {}
	local function piece(nom, c, h, arriere)
		local p = v(pied.x + c * r[1] - arriere * d[1], pied.y + h, pied.z + c * r[2] - arriere * d[2])
		pieces[#pieces + 1] = { nom = nom, pos = p, param2 = d[3] }
		return p
	end
	local gauche = -math.floor((n - 1) / 2)
	for h = 0, n - 1 do -- de bas en haut : chaque pièce touche la précédente
		for c = gauche, gauche + n - 1 do piece(M.TETE, c, h, 0) end
	end
	local controle = piece(M.CONTROLE, 0, 1, 1)
	piece(M.STOCK, -1, 1, 1)
	piece(M.FEU, 1, 1, 1)
	piece(M.LUMIERE, 0, 2, 1)
	pieces[#pieces].param2 = 1 -- wallmounted : posée sur le module de contrôle
	local poste = v(pied.x - 2 * d[1], pied.y, pied.z - 2 * d[2])
	return { pieces = pieces, controle = controle, poste = poste, dir = v(d[1], 0, d[2]), cote = n }
end

-- Pièces à avoir dans le sac, triées par nom : { { nom, n } }.
function M.materiel(pieces)
	local compte, t = {}, {}
	for _, p in ipairs(pieces) do compte[p.nom] = (compte[p.nom] or 0) + 1 end
	for nom, n in pairs(compte) do t[#t + 1] = { nom = nom, n = n } end
	table.sort(t, function(a, b) return a.nom < b.nom end)
	return t
end

-- Un cycle : la machine avance d'un bloc dans `dir`. Renvoie
--   creuses : positions devant les têtes (à contrôler une à une par garde.lua ; creusées si elles ne sont pas vides) ;
--   apres   : les pièces à leur nouvelle place ;
--   attendu : [clé] = nom du nœud après le cycle, pour toutes les positions qui ont le droit de changer ;
--   changent : ces positions, triées (pour le journal d'annulation).
function M.cycle(pieces, dir)
	local occupe, attendu, creuses, apres, changent = {}, {}, {}, {}, {}
	for _, p in ipairs(pieces) do occupe[cle(p.pos)] = true end
	for _, p in ipairs(pieces) do -- places quittées, sauf si une pièce y arrive (écrasé juste après)
		attendu[cle(p.pos)] = "air"
		changent[#changent + 1] = p.pos
	end
	for _, p in ipairs(pieces) do
		local q = v(p.pos.x + dir.x, p.pos.y, p.pos.z + dir.z)
		apres[#apres + 1] = { nom = p.nom, pos = q, param2 = p.param2 }
		attendu[cle(q)] = p.nom
		if not occupe[cle(q)] then
			changent[#changent + 1] = q
			creuses[#creuses + 1] = q
		end
	end
	local function ordre(a, b)
		if a.y ~= b.y then return a.y < b.y end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end
	table.sort(creuses, ordre)
	table.sort(changent, ordre)
	return { creuses = creuses, apres = apres, attendu = attendu, changent = changent }
end

-- Boîte autour de positions, élargie de `marge` : { p1, p2 }.
function M.boite(positions, marge)
	local a, b
	for _, p in ipairs(positions) do
		a = a and v(math.min(a.x, p.x), math.min(a.y, p.y), math.min(a.z, p.z)) or v(p.x, p.y, p.z)
		b = b and v(math.max(b.x, p.x), math.max(b.y, p.y), math.max(b.z, p.z)) or v(p.x, p.y, p.z)
	end
	return v(a.x - marge, a.y - marge, a.z - marge), v(b.x + marge, b.y + marge, b.z + marge)
end

-- Noms des nœuds d'une boîte : { [nom] = true }.
function M.noms(p1, p2, lire)
	local t = {}
	for _, nom in pairs(M.photo(p1, p2, lire)) do t[nom] = true end
	return t
end

-- Photo d'une boîte : [clé] = nom du nœud.
function M.photo(p1, p2, lire)
	local t = {}
	for x = p1.x, p2.x do
		for y = p1.y, p2.y do
			for z = p1.z, p2.z do t[x .. "," .. y .. "," .. z] = lire(v(x, y, z)) end
		end
	end
	return t
end

-- Après un cycle : nil si le monde est exactement celui de la prédiction, sinon la première différence (triée).
-- avant, apres : photos de la même boîte ; tombe(nom) : sable, gravier. Seule tolérance : ce qui tombe, au-dessus
-- d'une place que le cycle a vidée ou creusée (Digtron fait tomber le sable derrière lui).
function M.ecart(avant, apres, attendu, tombe)
	local cles = {}
	for k in pairs(apres) do cles[#cles + 1] = k end
	table.sort(cles)
	local function au_dessus_du_vide(k)
		local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
		for yy = tonumber(y) - 1, tonumber(y) - 32, -1 do
			local q = x .. "," .. yy .. "," .. z
			if attendu[q] then return true end
			if not avant[q] or not tombe(avant[q]) then return false end
		end
		return false
	end
	for _, k in ipairs(cles) do
		local voulu = attendu[k] or avant[k]
		if apres[k] ~= voulu then
			local chute = apres[k] == "air" and tombe(avant[k] or "") and au_dessus_du_vide(k)
			-- du sable tombé dans une place vidée par le cycle
			local comble = attendu[k] == "air" and tombe(apres[k] or "")
			if not chute and not comble then
				return ("%s en (%s) au lieu de %s"):format(tostring(apres[k]), k, tostring(voulu))
			end
		end
	end
end

return M
