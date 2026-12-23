-- Techage dans le monde (docs/OUTILS.md §6 ; jalon J9c) : ce que tubelib2 et networks savent des branchements, la mise
-- en marche, l'eau et le charbon d'une machine à vapeur, le travail d'un broyeur, l'état en clair. Tout passe par les
-- menus et les clics du mod, avec le faux joueur du bot, et par corps/machines.lua (registre, garde.verifier).
local catalogue = dofile(amebots.modpath .. "/plans/machines.lua")

local M = {}
local S = core.get_translator("amebots")

local EAUX = { "bucket:bucket_water", "bucket:bucket_river_water" }
local LIGNE_ECRAN = 11  -- caractères par ligne de l'écran TA4, cinq lignes
local SANS_COURANT = 15 -- secondes sans courant avant d'abandonner
local ATTENTE = 10      -- secondes laissées à une machine en attente pour se réveiller (elle regarde toutes les 6 s)
local MARGE = 30        -- secondes de plus que prévu avant d'abandonner
local EN_MARCHE, FAULT = 1, 5
local ETATS = { "en marche", "bloquée : sa sortie est pleine", "en attente, rien à faire", "pas de courant",
	"en défaut", "arrêtée" }

-- Messages que techage n'a pas en français.
local FRANCAIS = { ["no hydrogen"] = "pas d'hydrogène", ["no solar power"] = "pas de soleil",
	["Storage full"] = "réservoir plein" }

local function maintenant() return core.get_us_time() / 1e6 end
local function texte(s)
	local t = core.get_translated_string("fr", tostring(s or ""))
	return FRANCAIS[t] or t
end
local function nvm(pos) return techage.get_nvm(pos) end

function M.present() return rawget(_G, "techage") ~= nil and rawget(_G, "tubelib2") ~= nil end

-- Branchements -------------------------------------------------------------------------------------------------------
local function reseau(type)
	local l = catalogue.LIAISONS[type]
	return l and l.ligne and techage[l.ligne]
end

-- Bornes d'un nœud, d'après le mod lui-même : les côtés qu'il accepte, tournés comme lui.
function M.bornes(type, nom, param2)
	local r = M.present() and reseau(type)
	if not r or not r.secondary_node_names[nom] or catalogue.liaison_de(nom) == type then return {} end
	local def = core.registered_nodes[nom]
	local nature = ((def.networks or {})[r.tube_type] or {}).ntype
	local faces, node = {}, { name = nom, param2 = (param2 or 0) % 32 }
	for dir = 1, 6 do
		if r:is_valid_dir(node, dir) ~= false then
			local v = tubelib2.Dir6dToVector[dir]
			faces[#faces + 1] = { cote = tubelib2.dir_to_side(dir, node.param2), v = { v.x, v.y, v.z } }
		end
	end
	-- une machine prend ses objets à gauche (ou au-dessus) et les rend à droite ; une pompe aussi, pour les liquides.
	-- Un tube s'accroche parfois aux autres côtés, pour rien : « mur », on ne fait que les éviter.
	if (type == "tube_ta" and def.consumer) or nature == "pump" then
		local t, sens = {}, { R = "sortie", L = "entree", U = nature ~= "pump" and "entree" or nil }
		table.sort(faces, function(x, y) return x.cote < y.cote end)
		for _, f in ipairs(faces) do
			t[#t + 1] = { sens = sens[f.cote] or "mur", nom = f.cote, nature = nature, voisins = { f.v } }
		end
		return t
	end
	local v = {}
	for i, f in ipairs(faces) do v[i] = f.v end
	return #v > 0 and { { voisins = v, nature = nature } } or {}
end

function M.touche(type, nom)
	local r = M.present() and reseau(type)
	return r and (r.primary_node_names[nom] or r.secondary_node_names[nom]) == true or false
end

function M.jonction(type, nom)
	local l = catalogue.LIAISONS[type]
	return l.jonction ~= nil and nom ~= nil and catalogue.meme(nom, l.jonction)
end

-- Assemblages --------------------------------------------------------------------------------------------------------
-- Position d'une case de l'assemblage (relative à sa première pièce), d'après la pièce qui le désigne au registre,
-- posée en pos, et son orientation dans le monde. (Une maçonnerie est la même des quatre côtés, à sa prise d'air près.)
local function case_de(pos, def, c)
	local un = def.pieces[def.nomme or 1]
	local v = catalogue.tourner({ c[1] - un[2], c[2] - un[3], c[3] - un[4] },
		un[5] and (core.get_node(pos).param2 - un[5]) % 4 or 0)
	return { x = pos.x + v[1], y = pos.y + v[2], z = pos.z + v[3] }
end

function M.piece(pos, def, i)
	if not def.pieces or not i then return pos end
	local x = def.pieces[i]
	return case_de(pos, def, { x[2], x[3], x[4] })
end
local function moteur(pos, def) return M.piece(pos, def, def.moteur) end

-- D'où travailler sur une pièce : le premier poste libre (plans/machines.lua, postes), ou nil.
function M.poste(pos, def, i)
	for _, c in ipairs(catalogue.postes(def, i)) do
		local p = case_de(pos, def, c)
		if amebots.deplacement.libre(p) then return p end
	end
end

local function a_portee(bot, pos)
	local o = amebots.presence.entite.objet(bot)
	local p = o and o:get_pos()
	return p ~= nil and vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, pos) <= 4
end

-- Mise en marche -----------------------------------------------------------------------------------------------------
function M.en_marche(pos, def)
	if def.marche == "foyer" then return core.get_meta(moteur(pos, def)):get_int("burn_time") > 0 end
	local n = nvm(moteur(pos, def))
	if def.marche == "lampe" then return n.turned_on == true end
	return (n.techage_state or 6) < FAULT -- sans courant ou en attente, elle repart d'elle-même
end

-- Un clic, ou le bouton de son menu : comme un joueur. Renvoie vrai si elle est maintenant dans l'état voulu, sinon
-- faux, raison.
local coups = {} -- [position] = dernier coup de briquet : l'allumeur met une seconde à prendre
function M.mettre(bot, pos, def, allumer)
	if M.en_marche(pos, def) == allumer then return true end
	local p = moteur(pos, def)
	if def.marche == "foyer" then
		local k, ici = core.pos_to_string(p), maintenant()
		if core.get_node(p).name ~= "techage:lighter" or ici - (coups[k] or -99) < 4 then
			return false, S("le feu couve")
		end
		coups[k] = ici
		local ok, raison = M.allumer(bot, p)
		return false, ok and S("le feu couve") or raison -- il prend une seconde plus tard : on regardera
	end
	local n = nvm(p)
	if allumer and def.marche == "vapeur" and (n.firebox_trigger or 0) <= 0 then
		return false, S("pas encore de vapeur")
	end
	local function appuyer()
		if def.marche ~= "clic" and def.marche ~= "lampe" then
			return amebots.machines.saisir(bot, p, { state_button = "x" })
		end
		local node, d = amebots.machines.autorise(bot, "regler", p)
		if not node then return false, d end
		d.on_rightclick(p, node, amebots.machines.joueur(bot, p), ItemStack(""), { type = "node", under = p, above = p })
		return true
	end
	-- en défaut, le premier appui l'arrête seulement
	if allumer and n.techage_state == FAULT then
		local ok, raison = appuyer()
		if not ok then return false, raison end
	end
	local ok, raison = appuyer()
	if not ok then return false, raison end
	if M.en_marche(pos, def) == allumer then return true end
	if def.marche == "lampe" then return false, S("pas de courant") end
	local dit = texte(n.ta_state_tooltip)
	return false, dit ~= "" and dit or S("elle ne démarre pas")
end

-- Étape de mise en marche (ou d'arrêt) de la machine posée en `pos`. delai : passé ce temps, on note ce qui n'a pas
-- démarré et on continue.
function M.marche(pos, def, allumer, delai)
	return { op = "marche", pos = moteur(pos, def), base = pos, def = def, allumer = allumer ~= false, delai = delai,
		depuis = M.poste(pos, def, def.moteur), faire = M.etape_marche }
end

function M.etape_marche(bot, t, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	if not amebots.machines.a_lui(bot, e.pos) then return "echec", S("la machine n'est plus là") end
	local ici = maintenant()
	e.fin = e.fin or ici + (e.delai or 6)
	if ici < (e.regard or 0) then return "patienter" end
	e.regard = ici + 1
	local ok, raison = M.mettre(bot, e.base, e.def, e.allumer)
	if ok then return "suivante" end
	if ici < e.fin then return "patienter" end
	t.a_lancer = t.a_lancer or {}
	t.a_lancer[#t.a_lancer + 1] = ("%s (%s)"):format(e.def.nom, texte(raison))
	return "suivante"
end

-- Feu du premier âge ------------------------------------------------------------------------------------------------
local BRIQUET = "fire:flint_and_steel"
local PRENDRE = 40 -- secondes laissées à une meule pour prendre (techage la compte vingt secondes après l'allumage)

-- Le vrai coup de briquet, sur un allumeur à lui. Renvoie vrai, ou faux, raison.
function M.allumer(bot, pos)
	local inv = amebots.actions.inventaire
	local case = inv.case_de(bot, BRIQUET)
	if not case then return false, S("il te faut un briquet (@1)", BRIQUET) end
	local node, raison = amebots.machines.autorise(bot, "allumer", pos)
	if not node then return false, raison end
	local rendu = core.registered_items[BRIQUET].on_use(inv.get(bot):get_stack("main", case),
		inv.faux_joueur(bot, pos, nil, case), { type = "node", under = pos, above = pos })
	if rendu then inv.get(bot):set_stack("main", case, rendu) end
	inv.sauver(bot)
	core.log("action", ("[amebots] %s : feu allumé en %s"):format(bot, core.pos_to_string(pos)))
	return true
end

-- Étape : allume une meule par son ouverture, et attend que le feu ait pris (une seconde) avant qu'on la referme.
function M.etape_allumer(bot, _, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	local nom, ici = core.get_node(e.pos).name, maintenant()
	if nom == "techage:lighter_burn" then return "suivante" end
	if nom ~= "techage:lighter" then return "arret", S("la machine n'est plus là") end
	if not e.fin then
		local ok, raison = M.allumer(bot, e.pos)
		if not ok then return "arret", raison end
		e.fin = ici + 5
	end
	if ici > e.fin then return "arret", S("le feu n'a pas pris") end
	return "patienter"
end

-- Étape : la meule refermée fume-t-elle ? Mal bâtie, techage la fait s'effondrer.
function M.etape_meule(_, _, e)
	local ici = maintenant()
	e.fin = e.fin or ici + PRENDRE
	if core.get_node(e.pos).name ~= "techage:lighter_burn" then return "arret", S("la meule s'est effondrée") end
	if core.get_meta(e.pos):get_int("running") == 1 then return "suivante" end
	return ici > e.fin and "arret" or "patienter", S("le feu n'a pas pris")
end

-- Ce qui reste à brûler, en minutes : une meule, un haut fourneau ; nil si c'est éteint ou fini.
function M.reste_a_bruler(pos, def)
	local p = def.moteur and moteur(pos, def) or pos
	local nom, meta = core.get_node(p).name, core.get_meta(p)
	if nom == "techage:coal_lighter_burn" and meta:get_int("burn_time") > 0 then
		return math.ceil(meta:get_int("burn_time") / 60)
	elseif nom == "techage:lighter_burn" and def.brule then
		return math.max(1, math.ceil((meta:get_int("ignite") + def.brule - core.get_gametime()) / 60))
	end
end

-- Le creuset : charger, laisser fondre, reprendre. e = { pos, objets, duree }.
function M.etape_creuset(bot, t, e)
	if not t.marche and not a_portee(bot, e.pos) then return "approcher" end
	local def = core.registered_nodes[core.get_node(e.pos).name]
	if not catalogue.meme(core.get_node(e.pos).name, "techage:meltingpot") then
		return "arret", S("la machine n'est plus là")
	end
	if not t.marche then
		if not amebots.machines.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
		local suite, raison = M.remplir_src(bot, t, e)
		if suite ~= "patienter" then return suite, raison end
		def.on_metadata_inventory_put(e.pos, "src", 1, ItemStack(e.objets[1].nom), amebots.machines.joueur(bot, e.pos))
		return "patienter"
	end
	local m, ici = t.marche, maintenant()
	if ici < (m.regard or 0) then return "patienter" end
	m.regard = ici + 0.5
	local reste = M.reste_dedans(e.pos)
	if reste == 0 then return M.finir(bot, t, e) end
	if core.get_node(e.pos).name == "techage:meltingpot_active" then m.bon = ici end
	if ici - m.bon > 3 then
		return M.finir(bot, t, e, S("le creuset ne sait rien faire de ça, ou n'est pas assez chaud"))
	end
	if ici > m.fin then return M.finir(bot, t, e, S("la machine n'a pas fini à temps")) end
	return "patienter"
end

-- Ordres à distance --------------------------------------------------------------------------------------------------
local function numero(pos)
	local n = core.get_meta(pos):get_string("node_number")
	return n:find("^%d+$") and n or nil
end

-- Étape : e = { pos (bouton ou détecteur), cibles = { positions } }.
function M.etape_commande(bot, _, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	if not amebots.machines.a_lui(bot, e.pos) then return "echec", S("la machine n'est plus là") end
	local numeros = {}
	for i, p in ipairs(e.cibles) do
		numeros[i] = amebots.machines.a_lui(bot, p) and numero(p) or nil
		if not numeros[i] then return "echec", S("cette machine ne reçoit pas d'ordre à distance") end
	end
	local node, def = amebots.machines.autorise(bot, "regler", e.pos)
	if not node then return "echec", def end
	local liste, ok = table.concat(numeros, " "), nil
	if catalogue.meme(node.name, "techage:ta3_button_off") then -- un interrupteur, que tout le monde peut toucher
		ok = amebots.machines.saisir(bot, e.pos, { numbers = liste, type = "switch", access = "public", exit = "true" })
	elseif def.techage_set_numbers then
		ok = def.techage_set_numbers(e.pos, liste, bot)
	end
	if not ok or core.get_meta(e.pos):get_string("numbers") ~= liste then
		return "echec", S("rien à régler sur cette machine")
	end
	return "suivante"
end

-- Eau et charbon -----------------------------------------------------------------------------------------------------
function M.eau(bot)
	for _, o in ipairs(EAUX) do
		if amebots.actions.inventaire.case_de(bot, o) then return o end
	end
end
function M.est_combustible(objet) return M.present() and techage.firebox.Burntime[objet] ~= nil end
function M.est_eau(objet) return objet == EAUX[1] or objet == EAUX[2] end

-- Étape : e = { pos (chaudière), n } : verse n seaux d'eau, un clic par seau comme un joueur.
function M.etape_eau(bot, t, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	if not amebots.machines.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
	local ici = maintenant()
	if ici < (e.regard or 0) then return "patienter" end
	e.regard, e.verses = ici + 0.5, e.verses or 0
	if e.verses >= e.n then return "suivante" end
	local node, def = amebots.machines.autorise(bot, "regler", e.pos)
	if not node then return "arret", def end
	local seau = M.eau(bot)
	if not seau then return "arret", S("tu n'as pas de @1", "bucket:bucket_water") end
	local inv = amebots.actions.inventaire
	local avant = nvm(e.pos).num_water or 0
	def.on_punch(e.pos, node, inv.faux_joueur(bot, e.pos, nil, inv.case_de(bot, seau)),
		{ type = "node", under = e.pos, above = e.pos })
	inv.sauver(bot)
	if (nvm(e.pos).num_water or 0) == avant then -- pleine : dix seaux au plus
		if avant >= 10 then return "suivante" end
		return "arret", S("la chaudière n'a pas pris l'eau")
	end
	e.verses = e.verses + 1
	t.eau = e.verses
	return "patienter"
end

-- Étape : e = { pos (foyer), objet = { nom, n } } : du combustible dans le foyer, qui s'allume.
function M.etape_foyer(bot, _, e)
	if not a_portee(bot, e.pos) then return "approcher" end
	if not amebots.machines.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
	local node, def = amebots.machines.autorise(bot, "inventaire", e.pos)
	if not node then return "arret", def end
	local inv, joueur = core.get_meta(e.pos):get_inventory(), amebots.machines.joueur(bot, e.pos)
	local pile = ItemStack(e.objet.nom .. " " .. e.objet.n)
	if (def.allow_metadata_inventory_put(e.pos, "fuel", 1, pile, joueur) or 0) == 0 then
		return "arret", S("ce foyer brûle du charbon, rien d'autre")
	end
	local deja = inv:get_stack("fuel", 1)
	if not deja:is_empty() and deja:get_name() ~= e.objet.nom then return "arret", S("il y a déjà autre chose dedans") end
	pile:set_count(math.min(e.objet.n, pile:get_stack_max() - deja:get_count()))
	if pile:get_count() < 1 then return "suivante" end -- plein
	local pris = amebots.actions.inventaire.get(bot):remove_item("main", pile)
	amebots.actions.inventaire.sauver(bot)
	if pris:is_empty() then return "arret", S("tu n'as pas de @1", e.objet.nom) end
	pris:set_count(pris:get_count() + deja:get_count())
	inv:set_stack("fuel", 1, pris)
	-- (une boîte à feu déjà allumée n'a pas ce rappel : elle brûle, il suffit d'ajouter)
	if def.on_metadata_inventory_put then def.on_metadata_inventory_put(e.pos, "fuel", 1, pris, joueur) end
	return "suivante"
end

-- Ce qui manque à une machine à vapeur pour partir, en clair, ou nil.
function M.manque_vapeur(pos, def)
	local n = nvm(M.piece(pos, def, def.chaudiere))
	if (n.num_water or 0) == 0 and (n.water_level or 0) == 0 then return "eau" end
	local foyer = M.piece(pos, def, def.foyer)
	if core.get_meta(foyer):get_inventory():is_empty("fuel") and not nvm(foyer).running then return "charbon" end
end

-- Un atelier : broyeur, tamis, four industriel, usine d'électronique -------------------------------------------------
-- Recette d'une usine d'électronique pour cet objet : { rang, recette } ; ou nil. La liste du mod, telle qu'il la
-- montre au propriétaire de la machine.
function M.recette(bot, noeud, objet)
	local genre = noeud:match("^techage:(ta%d_electronic_fab)")
	if not genre then return nil end
	local premiere
	for rang = 1, 200 do
		local r = techage.recipes.get({ recipe_idx = rang }, genre, bot)
		if not r or (rang > 1 and r == premiere) then return nil end
		premiere = premiere or r
		if r.output.name == objet then return { rang = rang, recette = r } end
	end
end

local function choisir_recette(bot, pos, rang)
	for _ = 1, 200 do
		local ici = nvm(pos).recipe_idx or 1
		if ici == rang then return true end
		local ok = amebots.machines.saisir(bot, pos, ici < rang and { next = ">>" } or { priv = "<<" })
		if not ok then return false end
	end
	return false
end

-- Vide la machine, puis y met les objets du sac, comme un joueur. Renvoie « patienter », ou « arret », raison.
function M.remplir_src(bot, t, e)
	local pris, tout = amebots.machines.vider(bot, e.pos)
	if not pris or not tout then return "arret", pris and S("ton sac est plein") or tout end
	local inv, sac = core.get_meta(e.pos):get_inventory(), amebots.actions.inventaire.get(bot)
	local total, d = 0, core.registered_nodes[core.get_node(e.pos).name]
	for _, o in ipairs(e.objets) do
		-- le mod réveille ici une machine en attente, comme quand un joueur y pose un objet (constaté le 2026-12-23 : sans
		-- cela, elle dormait encore plusieurs secondes et l'on croyait qu'elle ne savait rien faire)
		d.allow_metadata_inventory_put(e.pos, "src", 1, ItemStack(o.nom), amebots.machines.joueur(bot, e.pos))
		local pile = sac:remove_item("main", ItemStack(o.nom .. " " .. o.n))
		total = total + pile:get_count()
		local reste = inv:add_item("src", pile)
		sac:add_item("main", reste)
	end
	amebots.actions.inventaire.sauver(bot)
	if total == 0 then return "arret", S("tu n'as pas de @1", e.objets[1].nom) end
	local ici = maintenant()
	t.marche = { bon = ici, fin = ici + e.duree + MARGE }
	return "patienter"
end

local function charger(bot, t, e, def)
	if e.rang and not choisir_recette(bot, e.pos, e.rang) then return "arret", S("elle ne démarre pas") end
	local suite, raison = M.remplir_src(bot, t, e)
	if suite ~= "patienter" then return suite, raison end
	if def.pieces then -- le four industriel propose ce qu'on peut faire de ces ingrédients : avec deux, le plus riche
		amebots.machines.saisir(bot, e.pos, { priv = "<<" })
		for _ = 2, #e.objets > 1 and (nvm(e.pos).rp_num or 1) or 1 do
			amebots.machines.saisir(bot, e.pos, { next = ">>" })
		end
	end
	return "patienter"
end

local function finir(bot, t, e, raison)
	local fait, inv = {}, core.get_meta(e.pos):get_inventory()
	for _, p in ipairs(inv:get_list("dst")) do
		if not p:is_empty() then fait[p:get_name()] = (fait[p:get_name()] or 0) + p:get_count() end
	end
	local pris, tout = amebots.machines.vider(bot, e.pos)
	if not pris then return "arret", tout end
	t.produit = fait
	if not tout then return "arret", S("ton sac est plein") end
	if raison and not next(fait) then return "arret", raison end
	t.reserve = raison
	return "suivante"
end

M.finir = finir

local function reste_dedans(pos)
	local n = 0
	for _, p in ipairs(core.get_meta(pos):get_inventory():get_list("src")) do n = n + p:get_count() end
	return n
end
M.reste_dedans = reste_dedans

-- Étape : e = { pos, def, objets = { { nom, n } }, rang (recette), duree } : charger, mettre en marche, attendre le
-- vrai travail de la machine, tout reprendre.
function M.etape_atelier(bot, t, e)
	if not amebots.presence.entite.objet(bot) then return "arret", S("tu n'es pas là") end
	if not t.marche and not a_portee(bot, e.pos) then return "approcher" end
	if not t.marche then
		if not amebots.machines.a_lui(bot, e.pos) then return "arret", S("la machine n'est plus là") end
		e.nom = core.get_node(e.pos).name
		return charger(bot, t, e, e.def)
	end
	if not catalogue.meme(core.get_node(e.pos).name, e.nom) then return "arret", S("la machine n'est plus là") end
	local m, ici = t.marche, maintenant()
	if ici < (m.regard or 0) then return "patienter" end
	m.regard = ici + 0.5
	local n = nvm(e.pos)
	local reste = reste_dedans(e.pos)
	if reste == 0 then return finir(bot, t, e) end
	if reste ~= m.reste then m.reste, m.bon = reste, ici end
	local etat = n.techage_state or 6
	if etat >= FAULT then
		if m.lancee then return finir(bot, t, e, S("elle ne sait rien en faire")) end
		-- le four ne part que si son chauffage a du courant : on insiste un peu
		local ok, raison = M.mettre(bot, e.pos, { marche = "menu" }, true)
		if ok then m.lancee = true
		elseif ici - m.bon > 6 then return finir(bot, t, e, raison) end
		return "patienter"
	end
	m.lancee = true
	if etat == 2 then return finir(bot, t, e, S("sa sortie est pleine")) end
	if etat == 3 and ici - m.bon > ATTENTE then return finir(bot, t, e, S("elle ne sait rien faire du reste")) end
	if ici - m.bon > math.max(SANS_COURANT, 2 * (e.cycle or 0)) and etat ~= EN_MARCHE then
		return finir(bot, t, e, S("pas assez de courant"))
	end
	if ici > m.fin then return finir(bot, t, e, S("la machine n'a pas fini à temps")) end
	return "patienter"
end

-- Durée d'un travail, d'après le rythme de la machine : { duree, cycle } en secondes.
function M.rythme(pos, n)
	local c = (core.registered_nodes[core.get_node(pos).name] or {}).consumer or {}
	local cycle = math.max(2, c.cycle_time or 4)
	return math.ceil(n / math.max(1, c.num_items or 1)) * cycle + cycle, cycle
end

-- Écran --------------------------------------------------------------------------------------------------------------
function M.afficher(pos, node, dit)
	local lignes, courante = {}, ""
	for mot in dit:gmatch("%S+") do
		mot = mot:sub(1, LIGNE_ECRAN)
		if courante ~= "" and #courante + 1 + #mot > LIGNE_ECRAN then
			lignes[#lignes + 1], courante = courante, mot
		else
			courante = courante == "" and mot or courante .. " " .. mot
		end
	end
	lignes[#lignes + 1] = courante
	local recevoir = techage.NodeDef[node.name].on_recv_message
	recevoir(pos, "0", "clear")
	for i = 1, math.min(5, #lignes) do recevoir(pos, "0", "add", lignes[i]) end
end

-- État en clair ------------------------------------------------------------------------------------------------------
-- Un réseau : ce qui y entre, ce qui en sort, ce qu'il garde.
local function courant(p, type)
	local r, node = reseau(type), core.get_node(p)
	if not ((core.registered_nodes[node.name] or {}).networks or {})[r.tube_type] then return nil end
	local d = networks.power.get_network_data(p, r)
	if (d.max_capa or 0) <= 1 and (d.available or 0) == 0 then return "réseau sans courant" end
	return ("réseau : %d ku au plus, réserve %d %%"):format(math.floor(d.available + 0.5),
		math.floor(100 * d.curr_load / math.max(1, d.max_capa)))
end

function M.etat(pos, def)
	if def.allume then
		local minutes = M.reste_a_bruler(pos, def)
		if minutes then return ("brûle encore %d minute(s)"):format(minutes) end
		if def.marche then return "éteint : il lui faut du charbon de bois (alimenter)" end
		return core.get_node(pos).name == def.devient and "finie : le charbon de bois est à reprendre (retirer_machine)"
			or "pas allumée"
	end
	local p = moteur(pos, def)
	local n, t = nvm(p), {}
	if def.marche == "lampe" then t[1] = n.turned_on and "allumée" or "éteinte"
	elseif def.marche then t[1] = ETATS[n.techage_state or 6] or "?" end
	if n.techage_state == FAULT then t[1] = t[1] .. " (" .. texte(n.ta_state_tooltip) .. ")" end
	if def.chaudiere then
		local c = nvm(M.piece(pos, def, def.chaudiere))
		t[#t + 1] = ("%d seau(x) d'eau, %d degrés"):format((c.num_water or 0) + ((c.water_level or 0) > 0 and 1 or 0),
			c.temperature or 20)
		local f = core.get_meta(M.piece(pos, def, def.foyer)):get_inventory():get_stack("fuel", 1)
		t[#t + 1] = f:is_empty() and "foyer vide" or ("foyer : %d × %s"):format(f:get_count(),
			amebots.savoir().nom(f:get_name()))
	end
	if n.liquid and n.liquid.name and (n.liquid.amount or 0) > 0 then
		t[#t + 1] = ("%d × %s"):format(n.liquid.amount, amebots.savoir().nom(n.liquid.name))
	end
	for _, type in ipairs({ "axe", "cable_ta" }) do
		if (def.ku or {})[type] then t[#t + 1] = courant(p, type) end
	end
	local num = def.numero and numero(p)
	if num then t[#t + 1] = "numéro " .. num end
	return table.concat(t, ", ")
end

-- Bloc retiré par l'annulation, sans passer par la main d'un joueur : tubelib2 et networks doivent l'apprendre, sinon
-- les tronçons voisins se croient encore reliés.
function M.apres_annulation(bot, pos, node, meta)
	if not node.name:find("^techage:") then return end
	local def = core.registered_nodes[node.name] or {}
	if def.after_dig_node then def.after_dig_node(pos, node, meta, amebots.machines.joueur(bot, pos)) end
end

-- Un bloc de techage remis par l'annulation : son mod le rebranche, comme à la pose.
function M.apres_remise(bot, pos, node)
	local def = core.registered_nodes[node.name] or {}
	if not node.name:find("^techage:") or not def.after_place_node then return end
	def.after_place_node(pos, amebots.machines.joueur(bot, pos), ItemStack(node.name),
		{ type = "node", under = pos, above = pos })
end

return M
