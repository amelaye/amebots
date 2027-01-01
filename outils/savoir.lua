-- Outils communs du savoir (docs/OUTILS.md §4, docs/SPEC.md §11 ; jalon J6b) : parcourir_objets, chercher_recette,
-- chercher_savoir, fabriquer ; et cuire (J7). Tout vient de savoir.lua, donc du serveur où le mod tourne
-- (unified_inventory s'il est là, le registre, les minerais et décors du générateur) : aucune base extérieure.
-- fabriquer ne change que l'inventaire du bot, par une vraie recette du moteur (core.get_craft_result), sans rappel
-- des mods ; cuire est une tâche : le vrai four du bot à sa base (corps/four.lua), posé et rempli via garde.lua.
local mp = amebots.modpath
local savoir_mod = dofile(mp .. "/savoir.lua")

local M = {}
local FABRIQUER_MAX = 99 -- fabrications au plus par appel (chaque tour : une recette, quelques piles)

local aides = amebots.aides
local texte = aides.texte
local function brut(s)
	if core.strip_escapes then return core.strip_escapes(s) end
	return (tostring(s):gsub("\27%([^)]*%)", ""):gsub("\27.", ""))
end

-- Instance du savoir, créée au premier usage (tous les mods chargés). Mods cachés et liste noire : jamais montrés.
local instance
function M.savoir()
	if instance then return instance end
	local caches = amebots.cfg.mods_caches or {}
	instance = savoir_mod.nouveau({
		items = core.registered_items, aliases = core.registered_aliases, ui = rawget(_G, "unified_inventory"),
		recettes = core.get_all_craft_recipes, traduire = texte, brut = brut, normaliser = amebots.normaliser,
		minerais = core.registered_ores, decors = core.registered_decorations,
		exclu = function(n)
			return amebots.garde.en_liste_noire(n) or caches[n:match("^([^:]+):") or ""] == true
		end,
	})
	return instance
end

-- Ce que le bot porte : nom -> nombre.
local function porte(bot) return amebots.actions.inventaire.photo(bot) end

-- Une fabrication à l'établi : la grille du plan passée au moteur, qui donne le résultat et les restes (seau vide…).
-- Renvoie le nom fabriqué et le nombre, ou nil, raison.
local function fabriquer_une(bot, recette, plan, voulu)
	local w = recette.type == "shapeless" and 3 or math.max(1, recette.largeur)
	local cases = 0
	for i in pairs(plan.grille) do cases = math.max(cases, i) end
	local items = {}
	if recette.type == "shapeless" then -- sans forme : les objets tassés dans l'ordre de la recette
		local k = {}
		for i in pairs(plan.grille) do k[#k + 1] = i end
		table.sort(k)
		for j = 1, 9 do items[j] = k[j] and plan.grille[k[j]] or "" end
	else
		for i = 1, w * math.ceil(cases / w) do items[i] = plan.grille[i] or "" end
	end
	local sortie, restes = core.get_craft_result({ method = "normal", width = w, items = items })
	local nom = sortie and sortie.item and sortie.item:get_name() or ""
	if nom ~= voulu then return nil, "le moteur refuse cette recette" end
	local inv = amebots.actions.inventaire.get(bot)
	if not inv:room_for_item("main", sortie.item) then return nil, "ton sac est plein" end
	-- la provenance suit la matière : ce qu'Archi tire de ses fournitures en reste une, ni livrable ni à donner
	local prov, fourni, commun = amebots.actions.inventaire, false, false
	for _, n in ipairs(items) do
		if n ~= "" then
			fourni = fourni or prov.est_fourniture(bot, n)
			commun = commun or prov.propres(bot, n) < prov.porte(bot, n)
		end
	end
	for _, n in ipairs(items) do
		if n ~= "" then inv:remove_item("main", ItemStack(n .. " 1")) end
	end
	-- restes : dans la grille décrémentée, ou à part quand la grille n'a plus de place (sortie.replacements)
	for _, liste in ipairs({ restes and restes.items or {}, sortie.replacements or {} }) do
		for _, r in ipairs(liste) do
			if not r:is_empty() then inv:add_item("main", r) end
		end
	end
	inv:add_item("main", sortie.item)
	if fourni then prov.noter_fourniture(bot, nom, sortie.item:get_count()) end
	if commun then prov.noter_commun(bot, nom, sortie.item:get_count()) end
	return nom, sortie.item:get_count()
end

-- La même, d'une grille donnée (corps/lit.lua) : { objet, … }, de `largeur` cases de large.
function M.a_la_grille(bot, largeur, grille, voulu)
	return fabriquer_une(bot, { type = "normal", largeur = largeur }, { grille = grille }, voulu)
end

-- Une fabrication à l'établi, avec ce qu'il porte. Renvoie vrai, ou faux et la raison (corps/etabli.lua).
function M.a_l_etabli(bot, objet)
	local s = M.savoir()
	for _, r in ipairs(s.recettes(objet)) do
		if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == objet then
			local p = s.plan(r, porte(bot))
			if #p.manque == 0 then
				local nom, raison = fabriquer_une(bot, r, p, objet)
				return nom ~= nil, raison
			end
		end
	end
	return false, "il te manque des ingrédients"
end

-- Ce qui manque à ce bot pour fabriquer cet objet à l'établi : { { objet ou groupe, nombre } … }, vide s'il a tout ;
-- nil : pas de recette d'établi.
function M.manque(bot, objet)
	local s, mieux = M.savoir(), nil
	for _, r in ipairs(s.recettes(objet)) do
		if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == objet then
			local p = s.plan(r, porte(bot))
			if not mieux or #p.manque < #mieux then mieux = p.manque end
		end
	end
	return mieux
end

-- Du bois manque : où il s'en trouve, un fait (son serveur, 2026-12-30 : Sillon attendait qu'on lui en apporte).
local BOIS = { ["group:wood"] = true, ["group:stick"] = true, ["group:tree"] = true, ["default:stick"] = true,
	["default:wood"] = true, ["default:tree"] = true }
local function du_bois(manque)
	for _, e in ipairs(manque) do
		if BOIS[e[1]] then return " ; le bois se coupe : abattre, puis fabriquer" end
	end
	return ""
end

-- Qui en a : l'entrepôt (ce qui n'attend personne), sinon le collègue qui en porte le plus.
local function qui_en_a(bot, objet)
	local libre = (amebots.coffre.contenu()[objet] or 0) - amebots.collab.reserve_pour_autrui(objet, bot)
	if libre > 0 then return (" (l'entrepôt en a %d : coffre prendre)"):format(libre) end
	local mieux, n = nil, 0
	for _, f in ipairs(amebots.fiches.liste) do
		local k = f.nom ~= bot and amebots.presence.entite.objet(f.nom) and amebots.actions.inventaire.porte(f.nom, objet)
			or 0
		if k > n then mieux, n = f, k end
	end
	return mieux and (" (%s en porte %d)"):format(mieux.surnom, n) or ""
end

M.liste = { "parcourir_objets", "chercher_recette", "chercher_savoir", "fabriquer", "cuire" }

M.defs = {
	parcourir_objets = {
		args = { categorie = { type = "enum", valeurs = { "tous" } }, recherche = { type = "string", max = 40 },
			page = { type = "number", min = 1, max = 999 } },
		ligne = "parcourir_objets(categorie, recherche, page) — feuilleter les objets du serveur",
		executer = function(_, args)
			local s = M.savoir()
			local r, err = s.parcourir(args.categorie or "tous", args.recherche or "", args.page or 1)
			if not r then return { ok = false, resume = err, duree = "instant" } end
			local quoi = (args.categorie or "tous") .. ((args.recherche or "") ~= "" and
				(", « %s »"):format(args.recherche) or "")
			if r.total == 0 then
				return { ok = true, resume = quoi .. " : aucun objet ; essaie une autre recherche", duree = "instant" }
			end
			local l = {}
			for _, o in ipairs(r.objets) do l[#l + 1] = ("%s (%s)"):format(o.nom, o.id) end
			return { ok = true, duree = "instant", resume = ("%s : %d objet(s), page %d/%d : %s"):format(quoi, r.total,
				r.page, r.pages, table.concat(l, ", ")) }
		end,
	},
	chercher_recette = {
		args = { objet = { type = "string", max = 80, requis = true },
			sens = { type = "enum", valeurs = { "recette", "usages" } } },
		ligne = "chercher_recette(objet, sens recette|usages) — sa recette, ou à quoi il sert",
		executer = function(bot, args)
			local s = M.savoir()
			local id, err = s.resoudre(args.objet)
			if not id then return { ok = false, resume = err, duree = "instant" } end
			local r = args.sens == "usages" and s.texte_usages(id) or s.texte_recettes(id, porte(bot))
			return { ok = true, resume = r, duree = "instant" }
		end,
	},
	chercher_savoir = {
		args = { question = { type = "string", max = 200, requis = true } },
		ligne = "chercher_savoir(question) — où trouver un objet, à quoi il sert",
		executer = function(_, args)
			local s = M.savoir()
			local ids = s.chercher(args.question)
			if #ids == 0 then
				return { ok = true, resume = "tu ne connais aucun objet de ce nom ; essaie parcourir_objets",
					duree = "instant" }
			end
			local t = {}
			for _, id in ipairs(ids) do t[#t + 1] = s.fiche(id) end
			return { ok = true, resume = table.concat(t, " | "), duree = "instant" }
		end,
	},
	fabriquer = {
		args = { objet = { type = "string", max = 80, requis = true },
			quantite = { type = "number", min = 1, max = 99 } },
		ligne = "fabriquer(objet, quantite 1–99) — fabriquer avec ce que tu portes",
		executer = function(bot, args)
			local s = M.savoir()
			local id, err = s.resoudre(args.objet)
			if not id then return { ok = false, resume = err, duree = "instant" } end
			local voulu, fait, manque, autre, etapes = args.quantite or 1, 0, nil, nil, {}
			for _ = 1, FABRIQUER_MAX do
				if fait >= voulu then break end
				local recette, plan
				for _, r in ipairs(s.recettes(id)) do
					if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == id then
						local p = s.plan(r, porte(bot))
						if #p.manque == 0 then recette, plan = r, p; break end
						manque = manque or p.manque
					elseif r.sortie[1] == id then
						autre = autre or s.type_lisible(r.type)
					end
				end
				-- il porte de quoi en faire les ingrédients : il les fait d'abord
				local suite = recette and { { recette = recette, plan = plan, nom = id } } or manque and s.enchainer(id, porte(bot))
				if not suite then break end
				local n, raison = 0, nil
				for _, x in ipairs(suite) do
					local nom, k = fabriquer_une(bot, x.recette, x.plan, x.nom)
					if not nom then raison = k; break end
					if x.nom == id then n = n + k elseif not etapes[x.nom] then
						etapes[x.nom], etapes[#etapes + 1] = true, s.nom(x.nom)
					end
				end
				fait = fait + n
				if raison then
					if fait == 0 then return { ok = false, resume = raison, duree = "instant" } end
					break
				end
			end
			if fait > 0 then
				local phrase = ("tu as fabriqué %d × %s"):format(fait, s.nom(id))
					.. (#etapes > 0 and (" (en passant par : %s)"):format(table.concat(etapes, ", ")) or "")
				if not args.discret then -- (une étape d'un ouvrage : pas un souvenir à chaque recette)
					amebots.esprit.memoire.ajouter(bot, ("J'ai fabriqué %s (%s)."):format(s.nom(id), id))
				end
				return { ok = true, resume = phrase .. (fait < voulu and " (plus assez d'ingrédients)" or ""),
					duree = "instant" }
			end
			if manque then
				local l = {}
				for _, e in ipairs(manque) do
					l[#l + 1] = ("%d × %s"):format(e[2], s.ingredient(e[1]))
						.. (core.registered_items[e[1]] and qui_en_a(bot, e[1]) or "")
				end
				-- ce qui lui manque lui fait envie : un collègue qui en a le verra (SPEC §7.9) ; pas Archi, qui se fournit
				local spec = core.registered_items[manque[1][1]] and manque[1][1]
				if spec and not core.check_player_privs(bot, { give = true }) then
					amebots.carnet.envier(bot, spec, math.min(99, manque[1][2]), "pour fabriquer " .. s.nom(id))
				end
				return { ok = false, resume = "il te manque " .. table.concat(l, ", ") .. du_bois(manque), duree = "instant" }
			end
			return { ok = false, duree = "instant", resume = autre and
				("%s ne se fabrique pas à l'établi (%s)"):format(s.nom(id), autre) or
				("%s ne se fabrique pas : il se trouve ou se récolte"):format(s.nom(id)) }
		end,
	},
}

-- Cuire : le four du bot (celui qu'il a posé, sinon un four de son sac posé à côté de sa place à la base), puis une
-- étape « four » qui le charge, attend la vraie cuisson et reprend tout dans le sac.
local refus = aides.refus

local function place_du_four(bot)
	local four = amebots.four
	local p = four.position(bot)
	if p then
		core.load_area(p)
		if four.FOURS[core.get_node(p).name] then return p end
	end
	if not amebots.actions.inventaire.case_de(bot, four.OBJET) then
		return nil, "tu n'as ni four à ta base ni four dans ton sac"
	end
	local pos, raison = amebots.esprit.communs.pres_de_sa_place(bot)
	if not pos then return nil, raison or "pas de place pour ton four à ta base" end
	return pos, nil, true
end

M.defs.cuire = {
	args = { objet = { type = "string", max = 80, requis = true },
		quantite = { type = "number", min = 1, max = 99 },
		combustible = { type = "string", max = 80 } },
	ligne = "cuire(objet, quantite 1–99, combustible?) — au four de ta base, en vrai temps",
	executer = function(bot, args, fini)
		local s, four = M.savoir(), amebots.four
		local id, err = s.resoudre(args.objet)
		if not id then return refus(err) end
		local cuisson, sortie = four.temps_cuisson(id)
		if not cuisson then return refus(("%s ne se cuit pas au four"):format(s.nom(id))) end
		-- ce qui est resté dans son four (cuisson coupée par /stop) compte : l'étape le reprend avant de charger
		local reste = four.contenu(bot)
		local quantite = math.min(args.quantite or 1, (porte(bot)[id] or 0) + (reste[id] or 0))
		if quantite < 1 then
			if not next(reste) then return refus(("tu n'as pas de %s"):format(s.nom(id))) end
			amebots.taches.lancer(bot, "cuire", { { op = "four", pos = four.position(bot), objet = id, quantite = 0 } },
				function(ok, r) fini(ok, ok and "tu as repris ce qui restait dans ton four" or texte(tostring(r))) end)
			return { ok = true, duree = "tache", resume = ("tu n'as pas de %s, mais ton four n'est pas vide : tu vas "
				.. "reprendre ce qui y reste"):format(s.nom(id)) }
		end
		local fuel
		if args.combustible then
			fuel, err = s.resoudre(args.combustible)
			if not fuel then return refus(err) end
			if not porte(bot)[fuel] and not reste[fuel] then return refus(("tu n'as pas de %s"):format(s.nom(fuel))) end
			if four.temps_brule(fuel) <= 0 then return refus(("%s ne brûle pas"):format(s.nom(fuel))) end
		elseif not four.choisir_combustible(four.combustibles(bot, id), 1, cuisson) then
			return refus("rien pour chauffer le four (aucun combustible dans ton sac)")
		end
		local pos, raison, poser = place_du_four(bot)
		if not pos then return refus(raison) end
		local etapes = {}
		if poser then etapes[1] = { op = "placer", pos = pos, nom = four.OBJET, param2 = 0 } end
		etapes[#etapes + 1] = { op = "four", pos = pos, objet = id, quantite = quantite, combustible = fuel }
		local nom_sortie = s.nom(sortie:get_name())
		amebots.taches.lancer(bot, "cuire", etapes, function(ok, r, t)
			local cuit = t and t.cuit
			if cuit and cuit.n > 0 and amebots.actions.inventaire.est_fourniture(bot, id) then
				amebots.actions.inventaire.noter_fourniture(bot, cuit.nom, cuit.n)
			end
			local bilan = cuit and cuit.n > 0 and ("tu as cuit %d × %s"):format(cuit.n, s.nom(cuit.nom)) or nil
			if bilan then amebots.esprit.memoire.ajouter(bot, ("J'ai cuit %s au four."):format(s.nom(cuit.nom))) end
			fini(ok, ok and (bilan or "cuisson finie") or (texte(tostring(r)) .. (bilan and (" ; " .. bilan) or "")))
		end)
		return { ok = true, duree = "tache", resume = ("au four : %d × %s → %s (environ %d s)"):format(quantite,
			s.nom(id), nom_sortie, math.ceil(quantite * cuisson)) }
	end,
}

-- Catégories de unified_inventory, données au premier usage (sa liste n'existe qu'une fois le serveur démarré).
function M.preparer_defs()
	M.defs.parcourir_objets.args.categorie.valeurs = M.savoir().categories()
end

return M
