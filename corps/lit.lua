-- Le lit de chaque bot (docs/SPEC.md §4.7 ; administratrice, 2026-12-27 : « ils doivent savoir le faire, comme poser
-- un bloc, et crafter le lit »). Il le fabrique à l'établi avec la vraie recette, puis le pose près de sa place à la
-- base, par garde.lua et le vrai on_place de l'objet. La recette : « trois laines même couleur et trois planches »
-- (administratrice, 2026-12-31) ; c'est l'établi du serveur qui dit quel lit sort de quelle couleur, et chacun la
-- sienne s'il y en a plusieurs. Celui dont la fiche dit « lit: offert » (Inge) le reçoit tout fait et le pose lui-même.
-- Ce qui manque à la recette lui est donné (etabli.lua). Si vraiment rien ne marche, Archi lui en donne un. Position
-- gardée : « lit:<bot> ».
local M = {}
local S = core.get_translator("amebots")

local MODELES = { "beds:bed_bottom", "beds:fancy_bed_bottom" }
local RAYON, PORTEE = 12, 4
local SENS = { { x = 0, y = 0, z = 1 }, { x = 1, y = 0, z = 0 }, { x = 0, y = 0, z = -1 }, { x = -1, y = 0, z = 0 } }

local reserves = {} -- [bot] = position : choisie, pas encore posée

function M.est_lit(nom) return core.get_item_group(nom, "bed") > 0 end

-- Les lits que l'établi donne pour trois laines d'une couleur et trois planches : { { lit, laine } … }, par couleur.
local PLANCHE = "default:wood"
local lits
local function lits_a_faire()
	if lits then return lits end
	lits = {}
	for nom, d in pairs(core.registered_nodes) do
		if nom:find("^wool:") and ((d.groups or {}).wool or 0) > 0 then
			local s = core.get_craft_result({ method = "normal", width = 3, items = { nom, nom, nom, PLANCHE, PLANCHE,
				PLANCHE } })
			local lit = s and s.item and s.item:get_name() or ""
			lit = core.registered_aliases[lit] or lit
			if core.get_item_group(lit, "bed") == 1 and core.registered_nodes[lit] and amebots.garde.posable(lit) then
				lits[#lits + 1] = { lit = lit, laine = nom }
			end
		end
	end
	table.sort(lits, function(a, b) return a.laine < b.laine end)
	return lits
end

-- Le lit de ce bot et la laine qu'il y faut ; sans recette, le lit de base du serveur (il sera donné) ; ou nil : aucun.
function M.modele(bot)
	local l, rang = lits_a_faire(), 1
	for i, f in ipairs(amebots.fiches.liste) do if f.nom == bot then rang = i end end
	local x = l[(rang - 1) % math.max(1, #l) + 1]
	if x then return x.lit, x.laine end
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

-- Trois laines, trois planches : ce qui manque lui est donné, puis l'établi. Renvoie vrai, ou faux et la raison.
local function fabriquer(bot, objet, laine)
	if not laine then return false, S("rien ne permet de le fabriquer ici : @1", objet) end
	local etabli, inv = amebots.etabli, amebots.actions.inventaire
	if inv.porte(bot, PLANCHE) < 3 and not etabli.fabriquer(bot, PLANCHE, 3)
			and not etabli.donner(bot, PLANCHE, 3 - inv.porte(bot, PLANCHE)) then return false, S("ton sac est plein") end
	if inv.porte(bot, laine) < 3 and not etabli.donner(bot, laine, 3 - inv.porte(bot, laine)) then
		return false, S("ton sac est plein")
	end
	local grille = { laine, laine, laine, PLANCHE, PLANCHE, PLANCHE }
	local nom, raison = amebots.esprit.savoir.a_la_grille(bot, 3, grille, objet)
	return nom ~= nil, raison
end

-- Rien à faire à l'établi : Archi lui en donne un (administratrice : « au pire, Archi peut le donner si on demande »).
local function demander_a_archi(bot, objet, raison)
	local archi
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot and core.check_player_privs(f.nom, { give = true }) then archi = archi or f end
	end
	core.log("warning", ("[amebots] %s ne peut pas se fabriquer son lit (%s) : %s"):format(bot,
		core.get_translated_string("fr", tostring(raison)), archi and archi.surnom .. " lui en donne un" or "donné"))
	if not amebots.etabli.donner(bot, objet, 1) then return false, S("ton sac est plein") end
	if archi then
		local memoire = amebots.esprit.memoire
		memoire.ajouter(bot, ("Je n'arrivais pas à me faire un lit : %s m'en a donné un."):format(archi.surnom))
		memoire.ajouter(archi.nom, ("J'ai donné un lit à %s."):format(amebots.fiches.par_nom[bot].surnom))
	end
	return true
end

-- Le lit dans son sac : déjà là, offert, fabriqué, ou donné par Archi. Renvoie vrai, ou faux et la raison.
local function se_procurer(bot, objet, laine)
	if amebots.actions.inventaire.case_de(bot, objet) then return true end
	if amebots.fiches.par_nom[bot].lit == "offert" then
		return amebots.etabli.donner(bot, objet, 1), S("ton sac est plein")
	end
	local ok, raison = fabriquer(bot, objet, laine)
	if ok then return true end
	return demander_a_archi(bot, objet, raison)
end

-- Étape de tâche : à portée, il fabrique son lit et le pose.
local function etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > PORTEE then return "approcher" end
	amebots.etabli.faire_place(bot)
	local ok, raison = se_procurer(bot, e.nom, e.laine)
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
	local objet, laine = M.modele(bot)
	if not objet then return nil, S("aucun lit n'existe ici") end
	if M.position(bot) then return nil, S("tu as déjà ton lit à la base") end
	local pied, sens, tete = chercher(bot)
	if not pied then return nil, sens end
	reserves[bot] = pied
	return { op = "lit", pos = pied, tete = tete, sens = sens, nom = objet, laine = laine, faire = etape, fait = fait }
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
