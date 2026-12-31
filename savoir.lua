-- Savoir des bots (docs/SPEC.md §11, docs/OUTILS.md §4 ; jalon J6b) : logique pure, testable sans moteur.
-- Les objets du serveur tels qu'un joueur les voit dans unified_inventory (même liste, mêmes catégories, même
-- recherche, lues dans son code : internal.lua is_itemdef_listable et apply_filter, category.lua), leurs recettes et
-- leurs usages (ceux que unified_inventory indexe, types ajoutés par les mods compris : fours, machines), les noms en
-- jeu en français, les groupes expliqués, et le plan d'une fabrication avec ce que le bot porte. Sans
-- unified_inventory : la même règle sur le registre, les recettes du moteur, sans catégories.
-- Les mods cachés et la liste noire ne sont jamais montrés, jamais résolus, jamais cités dans une recette.
-- src (accès au monde, donnés par l'appelant) :
--   items        nom -> définition (registre des objets ; parcouru par pairs, lu par rawget)
--   aliases      alias -> nom
--   ui           unified_inventory, ou nil
--   recettes     function(nom) -> recettes du moteur (core.get_all_craft_recipes)
--   traduire     function(texte) -> texte en français (sans les marqueurs de traduction)
--   brut         function(texte) -> texte sans séquences d'échappement (core.strip_escapes)
--   normaliser   function(texte) -> minuscules sans accents
--   exclu        function(nom) -> vrai si mod caché ou liste noire
--   minerais     liste des minerais du générateur (core.registered_ores), ou nil
--   decors       liste des décorations du générateur (core.registered_decorations), ou nil
-- Aucune base extérieure : tout vient du serveur où le mod tourne (sur AIM, les blocs d'AIM ; demande de
-- l'administratrice, 2026-12-21 : « le mod doit être indépendant mais connaître les blocs d'AIM »).
local M = {}

M.PAGE = 20
-- Catégories de unified_inventory (default-categories.lua), en français ; celles des mods gardent leur nom.
M.CATEGORIES = { plants = "plantes", building = "construction", tools = "outils", minerals = "mineraux",
	environment = "environnement", lighting = "eclairage", uncategorized = "divers" }
-- Types de recettes du moteur et de unified_inventory (api.lua register_craft_type), en français.
M.TYPES = { normal = "fabrication", shapeless = "fabrication (sans forme)", cooking = "cuisson au four",
	fuel = "combustible", digging = "en creusant", digging_chance = "en creusant (parfois)",
	mapgen_ore = "minerai naturel", mapgen_deco = "pousse dans la nature" }

-- « mod:nom 3 » ou une pile -> nom, nombre.
local function pile(s)
	if type(s) ~= "string" then
		if type(s) == "table" or type(s) == "userdata" then return s:get_name(), s:get_count() end
		return "", 0
	end
	local nom, n = s:match("^%s*(%S*)%s*(%d*)")
	return nom or "", tonumber(n) or 1
end

local function trier_cles(t)
	local k = {}
	for c in pairs(t) do k[#k + 1] = c end
	table.sort(k, function(a, b) return tostring(a) < tostring(b) end)
	return k
end

function M.nouveau(src)
	local S = {}
	local cache -- { liste, rang, categories, membres } : construit une fois unified_inventory prêt
	local usages_moteur -- index inverse des recettes du moteur (sans unified_inventory), construit à la demande

	local function def(nom) return rawget(src.items, nom) end
	local function ui_pret() return src.ui and src.ui.items_list and #src.ui.items_list > 0 end

	-- Règle de unified_inventory (internal.lua) : une description, pas « not_in_creative_inventory ».
	local function listable(d)
		local g = d and d.groups or {}
		return d ~= nil and (g.not_in_creative_inventory or 0) == 0 and d.description ~= nil and d.description ~= ""
	end

	local function index()
		if cache then return cache end
		local liste, ui = {}, ui_pret() and src.ui
		if ui then
			for _, n in ipairs(ui.items_list) do if not src.exclu(n) then liste[#liste + 1] = n end end
		else
			for n, d in pairs(src.items) do
				if listable(d) and not src.exclu(n) then liste[#liste + 1] = n end
			end
			table.sort(liste)
		end
		local rang = {}
		for i, n in ipairs(liste) do rang[n] = i end
		local categories, membres = {}, {}
		if ui then
			local dans_une = {}
			for _, c in ipairs(ui.category_list or {}) do
				if c.name ~= "all" and c.name ~= "uncategorized" then
					local t = {}
					for n, oui in pairs((ui.registered_category_items or {})[c.name] or {}) do
						if oui and rang[n] then t[#t + 1] = n; dans_une[n] = true end
					end
					table.sort(t)
					local nom = M.CATEGORIES[c.name] or src.normaliser(c.name):gsub("[^%w]+", "_")
					categories[#categories + 1] = nom
					membres[nom] = t
				end
			end
			local divers = {}
			for _, n in ipairs(liste) do if not dans_une[n] then divers[#divers + 1] = n end end
			categories[#categories + 1] = M.CATEGORIES.uncategorized
			membres[M.CATEGORIES.uncategorized] = divers
		end
		local c = { liste = liste, rang = rang, categories = categories, membres = membres }
		if not src.ui or ui then cache = c end -- unified_inventory pas encore prêt : on recommencera
		return c
	end

	-- Nom en jeu, en français, première ligne.
	function S.nom(n)
		local d = def(n)
		local t = d and d.description and src.brut(src.traduire(d.description)) or ""
		t = t:gsub("\n.*", "")
		return t ~= "" and t or n
	end

	-- Objets que le bot peut voir (triés comme unified_inventory) ; catégories (« tous » en tête).
	function S.objets() return index().liste end
	function S.categories()
		local t = { "tous" }
		for _, c in ipairs(index().categories) do t[#t + 1] = c end
		return t
	end

	-- Textes d'un objet, normalisés une fois : { fr, en (premières lignes), tout (identifiant, description, traduction) }.
	local textes = {}
	local function texte_de(n)
		local t = textes[n]
		if t then return t end
		local desc = (def(n) or {}).description or ""
		local en, fr = src.normaliser(src.brut(desc)), src.normaliser(src.brut(src.traduire(desc)))
		t = { fr = src.normaliser(S.nom(n)), en = (en:gsub("\n.*", "")),
			tout = src.normaliser(n) .. "\n" .. en .. "\n" .. fr }
		textes[n] = t
		return t
	end

	-- Recherche de unified_inventory (apply_filter) : dans l'identifiant, la description et sa traduction ; ici sans
	-- accents ni majuscules, en français comme en anglais.
	local function correspond(n, q) return q == "" or texte_de(n).tout:find(q, 1, true) ~= nil end

	-- Une page d'objets : { total, page, pages, objets = { { id, nom } } } ou nil, raison.
	function S.parcourir(categorie, recherche, page)
		local ix = index()
		local base = ix.liste
		if categorie and categorie ~= "" and categorie ~= "tous" then
			base = ix.membres[categorie]
			if not base then return nil, ("pas de catégorie « %s »"):format(categorie) end
		end
		local q = src.normaliser(recherche or "")
		local trouves = {}
		for _, n in ipairs(base) do if correspond(n, q) then trouves[#trouves + 1] = n end end
		local pages = math.max(1, math.ceil(#trouves / M.PAGE))
		page = math.max(1, math.min(pages, math.floor(tonumber(page) or 1)))
		local objets = {}
		for i = (page - 1) * M.PAGE + 1, math.min(#trouves, page * M.PAGE) do
			objets[#objets + 1] = { id = trouves[i], nom = S.nom(trouves[i]) }
		end
		return { total = #trouves, page = page, pages = pages, objets = objets }
	end

	-- « torches », « lingots de fer » : au singulier (un modèle écrit volontiers le pluriel : vrai Ollama, J11).
	local function singulier(q)
		return (q:gsub("(%w%w%w+)", function(mot) return (mot:gsub("([^s])[sx]$", "%1")) end))
	end

	-- Objet désigné en clair ou par son identifiant -> identifiant visible, ou nil, raison (candidats nommés).
	function S.resoudre(texte)
		local t = tostring(texte or ""):match("^%s*(.-)%s*$")
		local ix = index()
		if t:find(":", 1, true) then
			local n = src.aliases[t] or t
			if ix.rang[n] then return n end
			return nil, ("je ne connais pas « %s »"):format(t)
		end
		local q = src.normaliser(t)
		if q == "" then return nil, "quel objet ?" end
		local exacts, partiels = {}, {}
		for _, n in ipairs(ix.liste) do
			local tx = texte_de(n)
			if tx.fr == q or tx.en == q then exacts[#exacts + 1] = n
			elseif tx.fr:find(q, 1, true) or tx.en:find(q, 1, true) then partiels[#partiels + 1] = n end
		end
		local choix = #exacts > 0 and exacts or partiels
		if #choix == 1 then return choix[1] end
		if #choix == 0 then
			local seul = singulier(q)
			if seul ~= q then
				local n, raison = S.resoudre(seul)
				if n or raison:find("plusieurs objets", 1, true) then return n, raison end
			end
			return nil, ("je ne connais pas « %s »"):format(t)
		end
		local noms = {}
		for i = 1, math.min(5, #choix) do noms[i] = ("%s (%s)"):format(S.nom(choix[i]), choix[i]) end
		return nil, ("plusieurs objets : %s%s ; donne l'identifiant"):format(table.concat(noms, ", "),
			#choix > 5 and ", …" or "")
	end

	-- Groupes ---------------------------------------------------------------------------------------------------------
	local function dans_groupes(n, groupes)
		local g = (def(n) or {}).groups or {}
		for _, gr in ipairs(groupes) do if (g[gr] or 0) == 0 then return false end end
		return true
	end

	local function groupes_de(spec)
		local t = {}
		for gr in spec:sub(7):gmatch("[^,]+") do t[#t + 1] = gr end
		return t
	end

	-- « group:wood » -> « n'importe quel « wood » (ex. Planches de pommier, Planches de pin) » ; un objet -> son nom.
	function S.ingredient(spec)
		if spec:sub(1, 6) ~= "group:" then return S.nom(src.aliases[spec] or spec) end
		local gr, ex = groupes_de(spec), {}
		for _, n in ipairs(index().liste) do
			if dans_groupes(n, gr) then ex[#ex + 1] = S.nom(n) end
			if #ex >= 2 then break end
		end
		return ("n'importe quel « %s »%s"):format(table.concat(gr, ", "),
			#ex > 0 and (" (ex. " .. table.concat(ex, ", ") .. ")") or "")
	end

	-- Recettes ----------------------------------------------------------------------------------------------------------
	-- Recette normalisée : { type, largeur, grille = { [i] = spec }, sortie = { nom, n }, ingredients = { {spec, n} } }
	-- ou nil si elle touche un objet exclu (jamais citée).
	local function normaliser_recette(r)
		local typ = r.type or r.method or "normal"
		if typ == "normal" and (r.width or 0) == 0 then typ = "shapeless" end
		local sorties = type(r.output) == "table" and not r.output.get_name and r.output or { r.output }
		local nom, n = pile(sorties[1] or "")
		if nom ~= "" and src.exclu(nom) then return nil end
		local grille, compte = {}, {}
		for i, spec in pairs(r.items or {}) do
			local s, k = pile(spec)
			if s ~= "" then
				if s:sub(1, 6) ~= "group:" and src.exclu(src.aliases[s] or s) then return nil end
				grille[i] = s
				compte[s] = (compte[s] or 0) + k
			end
		end
		local ingredients = {}
		for _, s in ipairs(trier_cles(compte)) do ingredients[#ingredients + 1] = { s, compte[s] } end
		return { type = typ, largeur = r.width or 0, grille = grille, sortie = { nom, n }, ingredients = ingredients }
	end

	-- Ordre montré : l'établi avec forme, puis sans forme, puis le reste (four, machines, nature), chacun dans l'ordre
	-- d'unified_inventory (constaté au scénario decouverte : « 8 microblocs » de moreblocks passaient avant les
	-- briques d'argile pour le bloc de brique).
	-- Une recette qui refait un bloc avec ses formes découpées (dalles, microblocs de moreblocks ou stairs) passe
	-- après les autres : « 2 demi-dalles » n'apprend rien sur le bloc de brique.
	local RANG = { normal = 1, shapeless = 2 }
	local DECOUPES = { moreblocks = true, stairs = true }
	local function mod(nom) return nom:match("^([^:]+):") or "" end
	-- moreblocks range aussi ses coupes sous le nom du mod du bloc (« ethereal:slab_bamboo_wood ») : le nom le dit.
	local FORMES = { "^micro_", "^panel_", "^slab_", "^slope_", "^stair_" }
	local function decoupe(nom)
		if DECOUPES[mod(nom)] then return true end
		local fin = nom:match(":(.*)$") or ""
		for _, f in ipairs(FORMES) do if fin:find(f) then return true end end
		return false
	end
	local function inverse(r)
		if decoupe(r.sortie[1]) then return false end
		for _, e in ipairs(r.ingredients) do if decoupe(src.aliases[e[1]] or e[1]) then return true end end
		return false
	end
	local function liste_recettes(brutes)
		local t, ordre, inv = {}, {}, {}
		for _, r in ipairs(brutes or {}) do
			local n = normaliser_recette(r)
			if n then t[#t + 1] = n; ordre[n], inv[n] = #t, inverse(n) and 1 or 0 end
		end
		table.sort(t, function(a, b)
			local ra, rb = (RANG[a.type] or 3) + 3 * inv[a], (RANG[b.type] or 3) + 3 * inv[b]
			if ra ~= rb then return ra < rb end
			return ordre[a] < ordre[b]
		end)
		return t
	end

	function S.recettes(n)
		if ui_pret() then return liste_recettes(src.ui.crafts_for.recipe[n]) end
		return liste_recettes(src.recettes(n))
	end

	-- Recettes où l'objet entre (nommé ou par un de ses groupes).
	function S.usages(n)
		if ui_pret() then return liste_recettes(src.ui.crafts_for.usage[n]) end
		if not usages_moteur then
			usages_moteur = {}
			for _, sortie in ipairs(index().liste) do
				for _, r in ipairs(src.recettes(sortie) or {}) do
					local vus = {}
					for _, spec in pairs(r.items or {}) do
						local s = pile(spec)
						if s ~= "" and not vus[s] then
							vus[s] = true
							usages_moteur[s] = usages_moteur[s] or {}
							table.insert(usages_moteur[s], r)
						end
					end
				end
			end
		end
		local brutes, d = {}, def(n) or {}
		for _, r in ipairs(usages_moteur[n] or {}) do brutes[#brutes + 1] = r end
		for _, s in ipairs(trier_cles(usages_moteur)) do
			if s:sub(1, 6) == "group:" and dans_groupes(n, groupes_de(s)) and d.groups then
				for _, r in ipairs(usages_moteur[s]) do brutes[#brutes + 1] = r end
			end
		end
		return liste_recettes(brutes)
	end

	function S.type_lisible(typ)
		if M.TYPES[typ] then return M.TYPES[typ] end
		local t = src.ui and src.ui.registered_craft_types and src.ui.registered_craft_types[typ]
		return t and t.description and src.brut(src.traduire(t.description)) or typ
	end

	-- Fabrication ---------------------------------------------------------------------------------------------------
	-- Plan d'une fabrication à l'établi avec ce que le bot porte (porte : nom -> nombre). Chaque case de la recette
	-- prend un objet : le nom demandé (alias suivi), ou pour un groupe celui du groupe que le bot a le plus.
	-- Renvoie { grille = { [i] = nom }, manque = { { spec, n } } } (manque vide : tout y est).
	function S.plan(recette, porte)
		local reste, grille, manque = {}, {}, {}
		for n, k in pairs(porte) do reste[n] = k end
		local noms = trier_cles(reste)
		for _, i in ipairs(trier_cles(recette.grille)) do
			local spec = recette.grille[i]
			local choisi
			if spec:sub(1, 6) == "group:" then
				local gr, mieux = groupes_de(spec), nil
				for _, n in ipairs(noms) do
					if reste[n] > 0 and dans_groupes(n, gr) and (not mieux or reste[n] > reste[mieux]) then mieux = n end
				end
				choisi = mieux
			else
				local n = src.aliases[spec] or spec
				if (reste[n] or 0) > 0 then choisi = n end
			end
			if choisi then
				grille[i], reste[choisi] = choisi, reste[choisi] - 1
			else
				manque[spec] = (manque[spec] or 0) + 1
			end
		end
		local m = {}
		for _, s in ipairs(trier_cles(manque)) do m[#m + 1] = { s, manque[s] } end
		return { grille = grille, manque = m }
	end

	-- Les fabrications à l'établi qui mènent à un exemplaire de `voulu`, dans l'ordre, avec ce que le bot porte : du
	-- bambou, des planchers, des blocs, des bâtons, une binette (son serveur, 2026-12-30 : chaque étape lui coûtait une
	-- décision). Rien n'est fabriqué ici. Renvoie { { recette, plan, nom } … }, ou nil. Borné : PROFONDEUR étapes l'une
	-- dans l'autre, ESSAIS_MAX recettes regardées ; un bloc à démonter (moreblocks) n'est pas une matière première.
	local PROFONDEUR, ESSAIS_MAX, TOURS_MAX = 5, 1200, 12
	local membres = {} -- [« group:… »] = objets de ce groupe
	local function du_groupe(spec, sac) -- ceux des mods de ce qu'il porte d'abord
		if not membres[spec] then
			local gr, t = groupes_de(spec), {}
			for _, n in ipairs(index().liste) do if dans_groupes(n, gr) then t[#t + 1] = n end end
			membres[spec] = t
		end
		local mods, t = {}, {}
		for n, k in pairs(sac) do if k > 0 then mods[mod(n)] = true end end
		for _, n in ipairs(membres[spec]) do if mods[mod(n)] then t[#t + 1] = n end end
		for _, n in ipairs(membres[spec]) do if not mods[mod(n)] then t[#t + 1] = n end end
		return t
	end
	-- Une de ses recettes part-elle de quelque chose qu'il porte ? Sinon ce membre du groupe ne mène nulle part.
	local function a_portee(n, sac)
		for _, r in ipairs(S.recettes(n)) do
			if (r.type == "normal" or r.type == "shapeless") and not inverse(r) then
				for _, e in ipairs(r.ingredients) do
					local groupe = e[1]:sub(1, 6) == "group:" and groupes_de(e[1])
					if not groupe and (sac[src.aliases[e[1]] or e[1]] or 0) > 0 then return true end
					for m, k in pairs(groupe and sac or {}) do if k > 0 and dans_groupes(m, groupe) then return true end end
				end
			end
		end
		return false
	end
	-- La recette la plus courte n'est pas toujours celle qui prend le moins (9 bambous le bloc, ou 4 par les planchers) :
	-- directe : d'abord ce qui se fait d'une seule recette ; envers : les recettes dans l'autre sens.
	local function chercher_suite(voulu, porte, directe, envers)
		local sac, faits, essais, rates = {}, {}, 0, {}
		for n, k in pairs(porte) do sac[n] = k end
		local faire
		local function procurer(spec, chaine, prof)
			if spec:sub(1, 6) ~= "group:" then return faire(src.aliases[spec] or spec, chaine, prof) end
			local candidats = {}
			for _, n in ipairs(du_groupe(spec, sac)) do
				if chaine[n] == nil and (a_portee(n, sac) or n == "default:stick") then candidats[#candidats + 1] = n end
			end
			for _, p in ipairs(directe and { math.max(prof, PROFONDEUR), prof } or { prof }) do
				for _, n in ipairs(candidats) do if faire(n, chaine, p) then return true end end
			end
			return false
		end
		function faire(nom, chaine, prof)
			if prof > PROFONDEUR or chaine[nom] or (rates[nom] or math.huge) <= prof then return false end
			chaine[nom] = true
			local recettes = S.recettes(nom)
			for i = 1, #recettes do
				local r = recettes[envers and #recettes + 1 - i or i]
				if (r.type == "normal" or r.type == "shapeless") and r.sortie[1] == nom and not inverse(r) then
					essais = essais + 1
					local avant, n_faits, p = {}, #faits, nil
					for n, k in pairs(sac) do avant[n] = k end
					for _ = 1, TOURS_MAX do
						p = S.plan(r, sac)
						if #p.manque == 0 or essais > ESSAIS_MAX then break end
						-- ce qui sert déjà est mis de côté : des bâtons se remettent en planches (moreblocks), sans fin
						for _, n in pairs(p.grille) do sac[n] = sac[n] - 1 end
						local trouve = procurer(p.manque[1][1], chaine, prof + 1)
						for _, n in pairs(p.grille) do sac[n] = (sac[n] or 0) + 1 end
						if not trouve then break end
					end
					if #p.manque == 0 then
						for _, n in pairs(p.grille) do sac[n] = sac[n] - 1 end
						sac[nom] = (sac[nom] or 0) + r.sortie[2]
						faits[#faits + 1] = { recette = r, plan = p, nom = nom }
						chaine[nom], rates = nil, {}
						return true
					end
					sac = avant
					while #faits > n_faits do table.remove(faits) end
					if essais > ESSAIS_MAX then break end
				end
			end
			chaine[nom], rates[nom] = nil, prof
			return false
		end
		return faire(voulu, {}, 1) and faits or nil
	end
	function S.enchainer(voulu, porte)
		return chercher_suite(voulu, porte, true) or chercher_suite(voulu, porte)
			or chercher_suite(voulu, porte, false, true)
	end

	-- Textes pour le modèle -----------------------------------------------------------------------------------------
	local function liste_ingredients(t)
		local l = {}
		for _, e in ipairs(t) do l[#l + 1] = ("%d × %s"):format(e[2], S.ingredient(e[1])) end
		return table.concat(l, ", ")
	end

	-- Recettes d'un objet (3 au plus), et ce qui manque au bot pour la première qu'il peut faire à l'établi.
	function S.texte_recettes(n, porte)
		local rs = S.recettes(n)
		local tete = ("%s (%s)"):format(S.nom(n), n)
		if #rs == 0 then
			local o = S.origine(n)
			return tete .. " : aucune recette" .. (o and (" ; " .. o) or " connue (il se trouve ou se récolte)")
		end
		local l = {}
		for i = 1, math.min(3, #rs) do
			local r = rs[i]
			local quoi = #r.ingredients > 0 and liste_ingredients(r.ingredients) or "rien"
			local ligne = ("%s : %s"):format(S.type_lisible(r.type), quoi)
			if r.sortie[1] == n then ligne = ligne .. (" → %d"):format(r.sortie[2])
			elseif r.sortie[1] ~= "" then ligne = ligne .. (" → %s"):format(S.nom(r.sortie[1])) end
			if (r.type == "normal" or r.type == "shapeless") and porte then
				local p = S.plan(r, porte)
				ligne = ligne .. (#p.manque == 0 and " (tu as tout : fabriquer)" or
					(" (il te manque %s)"):format(liste_ingredients(p.manque)))
			end
			l[#l + 1] = ligne
		end
		return tete .. " — " .. table.concat(l, " ; ") .. (#rs > 3 and (" ; et %d autre(s)"):format(#rs - 3) or "")
	end

	-- Ce qu'on fait avec un objet (15 au plus, sans doublon).
	function S.texte_usages(n)
		local vus, l, total = {}, {}, 0
		for _, r in ipairs(S.usages(n)) do
			local s = r.sortie[1]
			if s ~= "" and not vus[s] then
				vus[s], total = true, total + 1
				if #l < 15 then l[#l + 1] = S.nom(s) end
			end
		end
		local tete = ("%s (%s)"):format(S.nom(n), n)
		if total == 0 then return tete .. " : n'entre dans aucune recette connue" end
		return ("%s sert à faire : %s%s"):format(tete, table.concat(l, ", "),
			total > #l and (" ; et %d autre(s)"):format(total - #l) or "")
	end

	-- Savoir des blocs du serveur ------------------------------------------------------------------------------------
	local origines -- [nom] = { minerais = { … }, decors = { … }, de = { nœuds qui le donnent en les creusant } }

	local function liste(v)
		if type(v) == "string" then return { v } end
		return type(v) == "table" and v or {}
	end

	-- Ce qu'un nœud donne quand on le creuse (champ drop), sans lui-même.
	local function donne(nom, d)
		local t = {}
		if type(d.drop) == "string" then
			local x = pile(d.drop)
			if x ~= "" and x ~= nom then t[#t + 1] = x end
		elseif type(d.drop) == "table" then
			for _, e in ipairs(d.drop.items or {}) do
				for _, it in ipairs(e.items or {}) do
					local x = pile(it)
					if x ~= "" and x ~= nom then t[#t + 1] = x end
				end
			end
		end
		return t
	end

	local function index_origines()
		if origines then return origines end
		origines = {}
		local function o(n)
			origines[n] = origines[n] or { minerais = {}, decors = {}, de = {} }
			return origines[n]
		end
		-- core.registered_ores et registered_decorations sont indexées par nom (ou par identifiant) : pairs, puis
		-- tout ce qui en sort est trié (constaté par l'itest : ipairs n'y voyait rien)
		for _, m in pairs(src.minerais or {}) do
			if type(m.ore) == "string" then table.insert(o(m.ore).minerais, m) end
		end
		for _, dd in pairs(src.decors or {}) do
			if dd.deco_type == nil or dd.deco_type == "simple" then
				for _, n in ipairs(liste(dd.decoration)) do table.insert(o(n).decors, dd) end
			end
		end
		for n, d in pairs(src.items) do
			if not src.exclu(n) then
				for _, x in ipairs(donne(n, d)) do table.insert(o(x).de, n) end
			end
		end
		for _, e in pairs(origines) do table.sort(e.de) end
		return origines
	end

	-- Noms en jeu, sans doublon de nom (fougères 1 à 5 : une seule « Fougère »).
	local function noms_de(t, max)
		local l, vus = {}, {}
		for _, n in ipairs(t) do
			local nom = S.nom(n)
			if not vus[nom] and #l < max then vus[nom] = true; l[#l + 1] = nom end
		end
		return table.concat(l, ", ")
	end

	-- Où et comment on trouve un objet dans ce monde : minerai (profondeurs, roche), décor (sur quel sol), bloc qu'on
	-- creuse pour l'avoir. nil si le générateur et les blocs n'en disent rien.
	function S.origine(n, profondeur)
		local e = index_origines()[n]
		if not e then return nil end
		local t = {}
		if #e.minerais > 0 then
			-- chaque couche à part, la plus haute d'abord : fusionnées, celles du fer de minetest_game donnaient
			-- « entre -31000 et 31000 », inutile à un mineur
			local couches, vues, dans = {}, {}, {}
			for _, m in ipairs(e.minerais) do
				local a, b = m.y_min or m.height_min or -31000, m.y_max or m.height_max or 31000
				if not vues[a .. ":" .. b] then vues[a .. ":" .. b] = true; couches[#couches + 1] = { a, b } end
				for _, w in ipairs(liste(m.wherein)) do dans[#dans + 1] = w end
			end
			table.sort(couches, function(x, y)
				if x[2] ~= y[2] then return x[2] > y[2] end
				return x[1] > y[1]
			end)
			local l = {}
			for i = 1, math.min(4, #couches) do
				local a, b = couches[i][1], couches[i][2]
				if a <= -30000 and b >= 30000 then l[i] = "partout"
				elseif a <= -30000 then l[i] = ("sous y = %d"):format(b)
				elseif b >= 30000 then l[i] = ("au-dessus de y = %d"):format(a)
				else l[i] = ("entre y = %d et %d"):format(a, b) end
			end
			table.sort(dans)
			t[#t + 1] = ("minerai naturel %s, dans %s"):format(table.concat(l, ", ou "), noms_de(dans, 3))
		end
		if #e.decors > 0 then
			local sol = {}
			for _, dd in ipairs(e.decors) do
				for _, p in ipairs(liste(dd.place_on)) do sol[#sol + 1] = p end
			end
			table.sort(sol)
			t[#t + 1] = "pousse dans la nature" .. (#sol > 0 and (" sur " .. noms_de(sol, 3)) or "")
		end
		local de = e.de
		if #de > 0 then
			local phrase = "en creusant " .. noms_de(de, 2)
			-- le bloc qu'on creuse : où il se trouve (un niveau)
			local sous = (profondeur or 0) == 0 and S.origine(de[1], 1)
			if sous then phrase = phrase .. " (" .. sous .. ")" end
			t[#t + 1] = phrase
		end
		return #t > 0 and table.concat(t, " ; ") or nil
	end

	-- Nature d'un objet, en quelques mots.
	local function nature(n)
		local d = def(n) or {}
		local t = {}
		if d.liquidtype == "source" or d.liquidtype == "flowing" then t[#t + 1] = "liquide"
		elseif d.type == "tool" or d.tool_capabilities then t[#t + 1] = "outil"
		elseif d.type == "node" or d.drawtype then t[#t + 1] = "bloc"
		else t[#t + 1] = "objet" end
		if (d.light_source or 0) > 0 then t[#t + 1] = ("éclaire (%d)"):format(d.light_source) end
		return table.concat(t, ", ")
	end

	-- Recettes de unified_inventory qui décrivent la nature, pas une fabrication : l'origine les dit déjà.
	local NATURE = { digging = true, digging_chance = true, mapgen_ore = true, mapgen_deco = true }

	-- Fiche courte d'un objet : ce que c'est, d'où il vient, comment l'obtenir, à quoi il sert.
	function S.fiche(n)
		local t = { ("%s (%s) : %s du mod %s"):format(S.nom(n), n, nature(n), n:match("^([^:]+):") or "?") }
		local o = S.origine(n)
		if o then t[#t + 1] = o end
		for _, r in ipairs(S.recettes(n)) do
			if not NATURE[r.type] then
				t[#t + 1] = ("%s : %s"):format(S.type_lisible(r.type), #r.ingredients > 0 and
					liste_ingredients(r.ingredients) or "rien")
				break
			end
		end
		local vus, us = {}, {}
		for _, r in ipairs(S.usages(n)) do
			local x = r.sortie[1]
			if x ~= "" and not vus[x] and #us < 4 then vus[x] = true; us[#us + 1] = S.nom(x) end
		end
		if #us > 0 then t[#t + 1] = "sert à faire " .. table.concat(us, ", ") end
		return table.concat(t, " ; ")
	end

	-- Mots vides d'une question (français, anglais) : ils ne désignent aucun objet.
	local VIDES = {}
	for m in ("ou comment quoi quel quelle quels quelles est sont faire fait fabriquer trouver trouve trouvent "
		.. "obtenir avoir sert servir pour avec dans des les une un le la de du et en a au aux on il elle ce cette "
		.. "where how what which find get make made craft the and for with from is are can do does"):gmatch("%S+") do
		VIDES[m] = true
	end

	-- Mots d'une question qui demandent un lieu : les objets que le monde donne (minerai, bloc creusé, plante) passent
	-- devant (constaté par l'itest : « où trouver du fer ? » donnait le verre de fer de moreblocks, pas le minerai).
	local LIEU = { ou = true, trouver = true, trouve = true, trouvent = true, creuser = true, miner = true,
		where = true, find = true, dig = true, mine = true }

	local function naturel(n)
		local e = index_origines()[n]
		return e ~= nil and (#e.minerais > 0 or #e.decors > 0 or #e.de > 0)
	end
	S.naturel = naturel -- le monde le donne : on le mine, le creuse ou le cueille

	-- Objets dont parle une question libre (« où trouver du fer ? ») : les mots du nom en jeu (français ou anglais) et
	-- de l'identifiant ; un mot entier compte plus qu'un morceau de mot ; à égalité, l'objet qui sert dans le plus de
	-- recettes (un matériau de base plutôt qu'une décoration). 3 au plus, du plus au moins proche.
	function S.chercher(question)
		local mots, lieu = {}, false
		for m in src.normaliser(question or ""):gmatch("[%w_]+") do
			if LIEU[m] then lieu = true end
			if #m >= 3 and not VIDES[m] then mots[#mots + 1] = singulier(m) end
		end
		if #mots == 0 then return {} end
		local notes = {}
		for _, n in ipairs(index().liste) do
			local tx = texte_de(n)
			local nom = " " .. tx.fr:gsub("[^%w]+", " ") .. " " .. tx.en:gsub("[^%w]+", " ") .. " "
				.. src.normaliser(n):gsub("[^%w]+", " ") .. " "
			local note, touches, entiers = 0, 0, 0
			for _, m in ipairs(mots) do
				if nom:find(" " .. m .. " ", 1, true) then note, touches, entiers = note + 3, touches + 1, entiers + 1
				elseif nom:find(m, 1, true) then note, touches = note + 1, touches + 1 end
			end
			if touches > 0 then
				-- le bonus de lieu suppose un mot entier : « fern » contient « fer », la fougère n'est pas du fer
				if lieu and entiers > 0 and naturel(n) then note = note + 4 end
				notes[#notes + 1] = { n = n, note = note + touches * 2, long = #tx.fr }
			end
		end
		local function avant(a, b)
			if a.note ~= b.note then return a.note > b.note end
			if (a.usages or 0) ~= (b.usages or 0) then return (a.usages or 0) > (b.usages or 0) end
			if a.long ~= b.long then return a.long < b.long end
			return a.n < b.n
		end
		table.sort(notes, avant)
		-- départage par les usages, seulement parmi les meilleurs (le compte coûte une lecture des recettes)
		local tete = {}
		for i = 1, math.min(20, #notes) do
			notes[i].usages = #S.usages(notes[i].n)
			tete[i] = notes[i]
		end
		table.sort(tete, avant)
		local t = {}
		for i = 1, math.min(3, #tete) do t[i] = tete[i].n end
		return t
	end

	function S.vider() cache, usages_moteur, textes, origines = nil, nil, {}, nil end
	return S
end

return M
