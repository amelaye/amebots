-- Le lit de chaque bot (docs/SPEC.md §4.7 ; administratrice, 2026-12-27 : « ils doivent savoir le faire, comme poser
-- un bloc, et crafter le lit »). Il le fabrique à l'établi avec la vraie recette, puis le pose près de sa place à la
-- base, par garde.lua et le vrai on_place de l'objet. Celui dont la fiche dit « lit: offert » (Inge) le reçoit tout
-- fait et le pose lui-même. Ce qui manque à la recette lui est donné (etabli.lua). Position gardée : « lit:<bot> ».
local M = {}
local S = core.get_translator("amebots")

local MODELES = { "beds:bed_bottom", "beds:fancy_bed_bottom" }
local RAYON, PORTEE = 12, 4
local SENS = { { x = 0, y = 0, z = 1 }, { x = 1, y = 0, z = 0 }, { x = 0, y = 0, z = -1 }, { x = -1, y = 0, z = 0 } }

local reserves = {} -- [bot] = position : choisie, pas encore posée

function M.est_lit(nom) return core.get_item_group(nom, "bed") > 0 end

-- Le modèle de lit de ce serveur, ou nil : aucun.
function M.modele()
	for _, m in ipairs(MODELES) do if core.registered_nodes[m] and amebots.garde.posable(m) then return m end end
end

-- Où est son lit (le pied), ou nil : jamais fait, ou plus là.
function M.position(bot)
	local s = amebots.stockage:get_string("lit:" .. bot)
	local p = s ~= "" and core.string_to_pos(s)
	if not p then return nil end
	core.load_area(p)
	return core.get_item_group(core.get_node(p).name, "bed") == 1 and p or nil
end

-- Ce lit est-il celui d'un autre bot ?
function M.a_un_autre(bot, pos)
	for _, f in ipairs(amebots.fiches.liste) do
		local p = f.nom ~= bot and M.position(f.nom)
		if p and vector.distance(p, pos) < 0.5 then return true end
	end
	return false
end

-- Une place pour un lit autour de `place` : le pied, et le sens (0 à 3) vers la tête. ok(pied, tête) dit si elle
-- convient. La plus proche d'abord, jamais la case voisine de la place : il faut pouvoir se lever.
function M.emplacement(place, ok)
	for r = 2, RAYON do
		for _, dy in ipairs({ 0, 1, -1, 2, -2, 3, -3 }) do -- une base en pente (constaté le 2026-12-28)
			for dx = -r, r do for dz = -r, r do
				if math.max(math.abs(dx), math.abs(dz)) == r then
					local pied = { x = place.x + dx, y = place.y + dy, z = place.z + dz }
					for i, d in ipairs(SENS) do
						local tete = { x = pied.x + d.x, y = pied.y, z = pied.z + d.z }
						if ok(pied, tete) then return pied, i - 1, tete end
					end
				end
			end end
		end
	end
end

local function def_de(p) return core.registered_nodes[core.get_node(p).name] or {} end
local function vide(p)
	local d = def_de(p)
	return d.buildable_to == true and (d.liquidtype or "none") == "none"
end

local function chercher(bot)
	local place = amebots.presence.place_base(bot)
	if not place then return nil, S("ta base n'est pas prête") end
	core.load_area(vector.subtract(place, RAYON + 2), vector.add(place, RAYON + 2))
	local gene = {} -- les places des bots, et les lits que d'autres vont poser
	for _, f in ipairs(amebots.fiches.liste) do
		gene[#gene + 1] = amebots.presence.place_base(f.nom)
		if f.nom ~= bot then gene[#gene + 1] = reserves[f.nom] end
	end
	local zone_vue = false
	local function bonne(p)
		if not vide(p) or def_de({ x = p.x, y = p.y - 1, z = p.z }).walkable ~= true
				or def_de({ x = p.x, y = p.y + 1, z = p.z }).walkable ~= false then return false end
		for _, q in ipairs(gene) do if vector.distance(p, q) < 1.5 then return false end end
		local z = amebots.zones.zone_de_travail(bot, p)
		zone_vue = zone_vue or z ~= nil
		return z ~= nil and z.type == "base"
	end
	local function a_l_ecart(p) -- un passage entre deux lits
		return #core.find_nodes_in_area(vector.subtract(p, 1), vector.add(p, 1), "group:bed") == 0
	end
	local pied, sens, tete = M.emplacement(place, function(a, b)
		return bonne(a) and bonne(b) and a_l_ecart(a) and a_l_ecart(b)
	end)
	if not pied then
		return nil, zone_vue and S("pas de place pour un lit à ta base") or S("la base n'est pas une zone ouverte")
	end
	return pied, sens, tete
end

-- Le lit dans son sac : déjà là, offert, ou fabriqué. Renvoie vrai, ou faux et la raison.
local function se_procurer(bot, objet)
	if amebots.actions.inventaire.case_de(bot, objet) then return true end
	if amebots.fiches.par_nom[bot].lit == "offert" then
		return amebots.etabli.donner(bot, objet, 1), S("ton sac est plein")
	end
	return amebots.etabli.fabriquer(bot, objet, 1)
end

-- Étape de tâche : à portée, il fabrique son lit et le pose.
local function etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > PORTEE then return "approcher" end
	amebots.etabli.faire_place(bot)
	local ok, raison = se_procurer(bot, e.nom)
	if ok then ok, raison = amebots.actions.placer_groupe(bot, e.nom, e.sens, { e.pos, e.tete }, M.est_lit, true) end
	amebots.etabli.remettre(bot)
	if not ok then return "arret", raison end
	amebots.stockage:set_string("lit:" .. bot, core.pos_to_string(e.pos))
	core.log("action", ("[amebots] %s a fait son lit en %s"):format(bot, core.pos_to_string(e.pos)))
	if e.fait then e.fait(t) end
	return "suivante"
end

-- L'étape de tâche qui fait son lit, ou nil et la raison. fait(tâche) : appelé quand le lit est posé.
function M.etape(bot, fait)
	local objet = M.modele()
	if not objet then return nil, S("aucun lit n'existe ici") end
	if M.position(bot) then return nil, S("tu as déjà ton lit à la base") end
	local pied, sens, tete = chercher(bot)
	if not pied then return nil, sens end
	reserves[bot] = pied
	return { op = "lit", pos = pied, tete = tete, sens = sens, nom = objet, faire = etape, fait = fait }
end

-- Lance la tâche. fini(ok, texte) une fois. Renvoie vrai, ou faux et la raison (rien n'est lancé).
function M.faire(bot, fini)
	local e, raison = M.etape(bot)
	if not e then return false, raison end
	amebots.taches.lancer(bot, "faire_lit", { e }, function(ok, r)
		reserves[bot] = nil
		fini(ok, ok and "ton lit est fait et posé, à la base" or r)
	end)
	return true
end

return M
