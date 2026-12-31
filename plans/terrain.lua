-- Terrain d'un chantier (logique pure, sans moteur ; docs/OUTILS.md §5 : etudier_terrain, terrasser).
-- lire(x, y, z) -> nom du nœud, ou nil si la carte n'est pas là ; def(nom) -> définition (walkable, groups,
-- is_ground_content), ou nil. Rectangle r = { x0, z0, x1, z1 } (bornes incluses).
local M = {}

M.HAUT = 16 -- au-dessus du niveau visé, hauteur dégagée par un terrassement (arbres compris)

local function groupes(d) return d and d.groups or {} end

-- Terrain naturel, qu'un chantier peut creuser : sol, pierre, sable, arbres, feuilles, plantes, neige. Les blocs
-- façonnés (pavés, briques, planches, coffres…) ont is_ground_content = false : jamais du terrain.
-- Une machine, un câble, un tube ne sont jamais du terrain, même quand leur mod oublie « is_ground_content = false »
-- (technic, constaté le 2026-12-24 : le déblai d'un chantier aurait creusé les générateurs d'Inge). Rien de streets non
-- plus : aucun de ses blocs ne le dit, et ses trottoirs passaient pour de la terre.
local OUVRAGES = { "technic_machine", "technic_lv_cable", "technic_mv_cable", "technic_hv_cable", "tube", "tubedevice",
	"mesecon", "digiline_receiver", "asphalt", "door" }
function M.naturel(d)
	if not d then return false end
	local g = d.groups or {}
	if (d.name or ""):find("^streets:") then return false end
	if d.on_receive_fields or d.on_rightclick or d.on_metadata_inventory_put then return false end
	for _, nom in ipairs(OUVRAGES) do if g[nom] then return false end end
	return d.is_ground_content ~= false or (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.flora or 0) > 0
		or (g.grass or 0) > 0 or (g.snowy or 0) > 0
end

-- Plante (herbe, fleur, culture, jeune pousse) : ce qu'une cueillette peut prendre. Jamais le sol, un tronc ni des
-- feuilles.
function M.plante(d)
	local g = groupes(d)
	if (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.soil or 0) > 0 then return false end
	return (g.flora or 0) > 0 or (g.grass or 0) > 0 or (g.dry_grass or 0) > 0 or (g.junglegrass or 0) > 0
		or (g.flower or 0) > 0 or (g.plant or 0) > 0 or (g.growing or 0) > 0 or (g.mushroom or 0) > 0
end

function M.liquide(d)
	local g = groupes(d)
	return (g.water or 0) > 0 or (g.lava or 0) > 0 or (d and d.liquidtype ~= nil and d.liquidtype ~= "none")
end

-- Une tige debout (bambou, cactus) ou un buisson : on s'y cogne, mais ce n'est pas le sol. Dans une forêt de bambous,
-- le haut de chaque tige passait pour une colline de douze blocs, et rien n'y était constructible (son serveur,
-- 2026-12-31 : « Archi parle mais ne pose rien »).
local PLANTES = { plantlike = true, allfaces_optional = true }
function M.tige(d) return d ~= nil and (PLANTES[d.drawtype or ""] == true or (d.name or ""):find(":cactus$") ~= nil) end

-- Ce qui porte : du sol, ou une construction.
function M.porte(d)
	local g = groupes(d)
	return d ~= nil and d.walkable and not d.buildable_to and (g.tree or 0) == 0 and (g.leaves or 0) == 0
		and not M.tige(d)
end

-- Surface d'une colonne : y du premier nœud praticable sous y_haut, ou nil (pas de sol jusqu'à y_bas, ou carte
-- absente). Ne sont pas le sol : arbres, feuilles, et ce qu'on peut recouvrir en bâtissant (couche de neige : en
-- forêt enneigée, elle couvre aussi la cime des sapins).
function M.surface(lire, def, x, z, y_haut, y_bas)
	for y = y_haut, y_bas, -1 do
		local n = lire(x, y, z)
		if not n then return nil end
		if M.porte(def(n)) then return y end
	end
end

-- Rectangle de largeur × profondeur centré sur (x, z).
function M.rectangle(x, z, largeur, profondeur)
	local x0 = math.floor(x + 0.5) - math.floor((largeur - 1) / 2)
	local z0 = math.floor(z + 0.5) - math.floor((profondeur - 1) / 2)
	return { x0 = x0, z0 = z0, x1 = x0 + largeur - 1, z1 = z0 + profondeur - 1 }
end

-- Plus fréquent d'un compte { [nom] = n } ; à égalité, le premier par ordre alphabétique (déterminisme).
local function dominant(compte)
	local noms = {}
	for n in pairs(compte) do noms[#noms + 1] = n end
	table.sort(noms)
	local best
	for _, n in ipairs(noms) do if not best or compte[n] > compte[best] then best = n end end
	return best
end
M.dominant = dominant

-- Étude : surfaces de y_ref + 12 à y_ref − 12. Renvoie { min, max, pente, sol (nœud dominant), colonnes,
-- manquantes (sans sol ou carte absente), eau (colonnes avec un liquide au-dessus du sol), arbres (troncs posés
-- sur le sol), bati (colonnes dont le dessus n'est pas du terrain : une construction) }.
function M.etudier(lire, def, r, y_ref)
	local e = { colonnes = 0, manquantes = 0, eau = 0, arbres = 0, bati = 0 }
	local sols = {}
	for x = r.x0, r.x1 do
		for z = r.z0, r.z1 do
			e.colonnes = e.colonnes + 1
			local s = M.surface(lire, def, x, z, y_ref + 12, y_ref - 12)
			if not s then
				e.manquantes = e.manquantes + 1
			else
				e.min, e.max = math.min(e.min or s, s), math.max(e.max or s, s)
				local n = lire(x, s, z)
				sols[n] = (sols[n] or 0) + 1
				if not M.naturel(def(n)) then e.bati = e.bati + 1 end
				local pied = def(lire(x, s + 1, z) or "")
				if (groupes(pied).tree or 0) > 0 or M.tige(pied) and pied.walkable then e.arbres = e.arbres + 1 end
				for y = s + 1, y_ref + 12 do
					local au_dessus = lire(x, y, z)
					if not au_dessus then break end
					if M.liquide(def(au_dessus)) then e.eau = e.eau + 1; break end
				end
			end
		end
	end
	e.sol = dominant(sols)
	e.pente = e.min and (e.max - e.min) or nil
	return e
end

-- Troncs des arbres qui touchent ce rectangle (une case autour comprise), de la cime au pied : un arbre s'abat en
-- entier, sinon sa cime flotte au-dessus du toit (administratrice, 2026-12-28). Les feuilles tombent ensuite
-- d'elles-mêmes. bas : hauteur du sol ; haut : jusqu'où monter. Un arbre a des feuilles : un poteau, une poutre de bois
-- n'en sont pas. Renvoie { { x, y, z } … } et le nombre d'arbres.
local LARGE = 3 -- un tronc penché ou une grosse branche sortent un peu du rectangle
function M.troncs(lire, def, r, bas, haut)
	local vus, t, arbres = {}, {}, 0
	local function est(groupe, x, y, z) return (groupes(def(lire(x, y, z) or ""))[groupe] or 0) > 0 end
	for x = r.x0 - 1, r.x1 + 1 do
		for z = r.z0 - 1, r.z1 + 1 do
			for y = bas, haut do
				if not vus[x .. "," .. y .. "," .. z] and est("tree", x, y, z) then
					local un, feuilles = {}, false
					local pile = { { x = x, y = y, z = z } }
					vus[x .. "," .. y .. "," .. z] = true
					while #pile > 0 do
						local p = table.remove(pile)
						un[#un + 1] = p
						for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
							local q = { x = p.x + dx, y = p.y + dy, z = p.z + dz }
							local k = q.x .. "," .. q.y .. "," .. q.z
							feuilles = feuilles or est("leaves", q.x, q.y, q.z)
							if not vus[k] and q.y >= bas and q.y <= haut and q.x >= r.x0 - LARGE and q.x <= r.x1 + LARGE
									and q.z >= r.z0 - LARGE and q.z <= r.z1 + LARGE and est("tree", q.x, q.y, q.z) then
								vus[k] = true
								pile[#pile + 1] = q
							end
						end end end
					end
					if feuilles then
						arbres = arbres + 1
						for _, p in ipairs(un) do t[#t + 1] = p end
					end
				end
			end
		end
	end
	table.sort(t, function(a, b)
		if a.y ~= b.y then return a.y > b.y end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	return t, arbres
end

-- Programme de terrassement : le rectangle aplani au niveau `cible` (y de la nouvelle surface). Au-dessus, de cible + 1
-- à cible + HAUT, le terrain naturel est creusé de haut en bas (rien ne tombe sur le travail) ; dessous, de la
-- surface à cible, on remblaie de bas en haut avec `remblai`. Refus si un liquide ou autre chose que du terrain est
-- dans le volume, ou si le dessus d'une colonne n'est pas du terrain (jamais de remblai sur un toit).
-- Renvoie etapes, { creuses, remblais } ou nil, raison, { x, y, z, nom }.
function M.terrasser(lire, def, r, cible, remblai)
	local creuser, remplir = {}, {}
	for x = r.x0, r.x1 do
		for z = r.z0, r.z1 do
			local s = M.surface(lire, def, x, z, cible + M.HAUT, cible - M.HAUT)
			if not s then return nil, "carte", { x = x, y = cible, z = z } end
			local dessus = lire(x, s, z)
			if not M.naturel(def(dessus)) then return nil, "pas du terrain", { x = x, y = s, z = z, nom = dessus } end
			for y = cible + M.HAUT, math.min(s, cible) + 1, -1 do
				local n = lire(x, y, z)
				if not n then return nil, "carte", { x = x, y = y, z = z } end
				local d = def(n)
				if M.liquide(d) then return nil, "liquide", { x = x, y = y, z = z, nom = n } end
				if n ~= "air" then
					if not M.naturel(d) then return nil, "pas du terrain", { x = x, y = y, z = z, nom = n } end
					if y > cible then
						creuser[#creuser + 1] = { op = "creuser", pos = { x = x, y = y, z = z } }
					end
				end
			end
			for y = s + 1, cible do remplir[#remplir + 1] = { op = "placer", pos = { x = x, y = y, z = z }, nom = remblai } end
		end
	end
	table.sort(creuser, function(a, b)
		if a.pos.y ~= b.pos.y then return a.pos.y > b.pos.y end
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		return a.pos.z < b.pos.z
	end)
	table.sort(remplir, function(a, b)
		if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		return a.pos.z < b.pos.z
	end)
	local etapes = {}
	for _, e in ipairs(creuser) do etapes[#etapes + 1] = e end
	for _, e in ipairs(remplir) do etapes[#etapes + 1] = e end
	return etapes, { creuses = #creuser, remblais = #remplir }
end

return M
