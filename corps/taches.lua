-- Tâches en étapes (docs/SPEC.md §4.3 ; skill bot-architecture) : un programme est une liste d'étapes élémentaires
-- { op = "creuser" | "placer", pos, nom, param2, depuis }, exécutées par la boucle du mod au rythme du budget de
-- blocs du bot (un peu sous celui de garde.lua : jamais de refus « trop vite » de notre fait). Chaque étape passe par
-- corps/actions.lua, donc par les garde-fous, le journal d'annulation et la sentinelle. Le bot se rapproche du bloc
-- (portée des actions), se fournit s'il en a le droit (fournir, donné par l'outil), creuse ce qui gêne s'il s'agit du
-- terrain naturel. Une pause, un arrêt ou une quarantaine coupent la tâche (taches.annuler, appelé par presence).
-- Une étape peut aussi porter sa propre action, « faire(bot, tâche, étape) » (coffre, bêtes : J7b), qui renvoie les
-- mêmes réponses ; tâche.tenir : positions à garder chargées toute la tâche ; tâche.nettoyer() : appelé à la fin,
-- quelle qu'elle soit.
-- e.poste(bot, e) (J9b) : d'où travailler, calculé au moment d'y aller -> position ; ou nil, raison (la tâche
-- s'arrête), et vrai s'il suffit d'attendre un peu. e.portee : portée de cette étape, si ce n'est pas celle de tous.
local M = { en_cours = {} } -- [bot] = { nom, etapes, i, rappel, fournir, budget, en_route, faites, sautees, refus,
                            --           approches }
local S = core.get_translator("amebots")

local PORTEE = 4      -- sous la portée de 4,5 des actions
local PREVOIR = 300   -- étapes d'avance pour lesquelles on se fournit
local REFUS_MAX = 12  -- refus d'étapes tolérés avant d'abandonner (le disjoncteur compte de son côté)
-- Arrivées au poste d'une même étape sans pouvoir agir (poussé hors du poste en retombant : constaté au J6, la porte
-- d'une maison), avant de sauter l'étape : une tâche finit toujours.
local APPROCHES_MAX = 3

local aides = amebots.aides
local pieds = aides.position

local terrain = dofile(amebots.modpath .. "/plans/terrain.lua")
local FACES = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
local BOUCHAGES_MAX = 12 -- liquides bouchés pour un même bloc, au plus (une source qu'on n'arrive pas à fermer)
local mines = {}         -- [bot] = { t0, n } : blocs minés dans l'heure (amebots_minage_heure)

-- Terrain naturel qu'un chantier peut creuser : sol, pierre, sable, arbres, feuilles, plantes (plans/terrain.lua).
function M.naturel(nom) return terrain.naturel(core.registered_nodes[nom]) end

-- Lance une tâche ; rappel(ok, raison) à la fin. Remplace une tâche en cours du même bot. Renvoie la tâche.
function M.lancer(bot, nom, etapes, rappel, fournir)
	if M.en_cours[bot] then M.annuler(bot, S("autre tâche")) end
	M.en_cours[bot] = { nom = nom, etapes = etapes, i = 1, rappel = rappel, fournir = fournir, budget = 1,
		faites = 0, sautees = 0, refus = 0, approches = 0 }
	return M.en_cours[bot]
end

local function finir(bot, ok, raison)
	local t = M.en_cours[bot]
	M.en_cours[bot] = nil
	if t and t.nettoyer then t.nettoyer() end
	if t and t.rappel then t.rappel(ok, raison, t) end
	if t and ok then amebots.oeil.apres_ouvrage(bot, t) end
end

function M.annuler(bot, raison)
	if M.en_cours[bot] then
		amebots.deplacement.annuler(bot)
		finir(bot, false, raison or S("interrompu"))
	end
end

-- Postes possibles autour d'un bloc (pieds du bot), du préféré au dernier recours : tous gardent ses yeux à portée.
local POSTES = { { 0, 2, 0 }, { 1, 2, 0 }, { -1, 2, 0 }, { 0, 2, 1 }, { 0, 2, -1 }, { 0, 1, 0 }, { 1, 1, 0 },
	{ -1, 1, 0 }, { 0, 1, 1 }, { 0, 1, -1 }, { 1, 1, 1 }, { -1, 1, -1 }, { 1, 1, -1 }, { -1, 1, 1 }, { 2, 1, 0 },
	{ -2, 1, 0 }, { 0, 1, 2 }, { 0, 1, -2 }, { 1, 2, 1 }, { -1, 2, -1 }, { 1, 2, -1 }, { -1, 2, 1 } }

-- Au bord d'une zone, le poste reste dedans : un pas dehors serait refusé, et dix refus mettent en quarantaine
-- (constaté au bout d'une route, 2026-12-24). Renvoie p lui-même s'il est déjà dans une zone du bot.
local function au_bord(bot, p, e)
	local zones = amebots.zones
	if zones.circule(bot, p) then return p end
	local z = zones.zone_de_travail(bot, e.pos)
	if not z then return p end
	return { x = math.max(z.p1.x, math.min(z.p2.x, p.x)), y = p.y, z = math.max(z.p1.z, math.min(z.p2.z, p.z)) }
end

-- Point d'où travailler : le point « depuis » de l'étape (porte : devant ; les pieds du bot y sont, à 1,5 près),
-- sinon le premier poste libre (pieds et tête dégagés) autour du bloc : en forêt ou sous un toit, le point juste
-- au-dessus est souvent dans des feuilles ou des blocs déjà posés, d'où le corps serait expulsé (constaté au J6).
local function poste(bot, e)
	if e.depuis then return e.depuis end
	if e.poste then
		local p, non, attendre = e.poste(bot, e)
		if p then return au_bord(bot, p, e) end
		-- la recherche continue au pas suivant : surtout pas un poste au hasard, il serait en l'air (constaté le
		-- 2026-12-24, Treuil au pied d'un versant)
		if non or attendre then return nil, non, attendre end
	end
	for _, d in ipairs(POSTES) do
		local p = { x = e.pos.x + d[1], y = e.pos.y + d[2], z = e.pos.z + d[3] }
		if amebots.deplacement.libre(p) and au_bord(bot, p, e) == p then return p end
	end
	return { x = e.pos.x, y = e.pos.y + 2, z = e.pos.z }
end

local maintenant = aides.maintenant
local function cle_de(p) return p.x .. "," .. p.y .. "," .. p.z end
local function liquide(nom) return terrain.liquide(core.registered_nodes[nom]) end
local function lisible(nom)
	local d = core.registered_items[nom]
	return (core.get_translated_string("fr", d and d.description or nom):gsub("\n.*", ""))
end

-- De quoi boucher un liquide : du pavé d'abord, sinon un bloc plein de terrain naturel qui ne tombe pas.
local function bouchon(bot)
	local liste = amebots.actions.inventaire.get(bot):get_list("main")
	for _, p in ipairs(liste) do if p:get_name() == "default:cobble" then return "default:cobble" end end
	for _, p in ipairs(liste) do
		local d = not p:is_empty() and core.registered_nodes[p:get_name()]
		if d and d.walkable ~= false and (d.drawtype == nil or d.drawtype == "normal") and not liquide(p:get_name())
				and ((d.groups or {}).falling_node or 0) == 0 and terrain.naturel(d) then
			return p:get_name()
		end
	end
end

-- Blocs minés dans l'heure (amebots_minage_heure) : en reste-t-il n ? Si oui, comptés si `prendre`.
local function quota(bot, n, prendre)
	local h = mines[bot]
	if not h or os.time() - h.t0 >= 3600 then h = { t0 = os.time(), n = 0 }; mines[bot] = h end
	if h.n + n > amebots.cfg.minage_heure then return false end
	if prendre then h.n = h.n + n end
	return true
end
function M.quota(bot, n) return quota(bot, n, true) end -- un cycle de tunnelier

-- Sous terre, ce qui n'est pas du terrain et se casse quand même : ce qu'un bot a posé (une brèche bouchée, une
-- marche), et les murs d'une oubliette du générateur, dans une mine. Sans cela, Pioche restait muré sous son propre
-- pavé (son serveur, 2026-12-31 : « pas du terrain naturel (Pavé) », sans fin).
local oubliettes
local function a_nous(bot, pos, nom)
	for _, f in ipairs(amebots.fiches.liste) do if amebots.annulation.pose_par(f.nom, pos) then return true end end
	if not oubliettes then
		oubliettes = { ["default:cobble"] = true, ["default:mossycobble"] = true }
		for _, b in pairs(core.registered_biomes or {}) do
			for _, k in ipairs({ "node_dungeon", "node_dungeon_alt", "node_dungeon_stair" }) do
				if b[k] then oubliettes[b[k]] = true end
			end
		end
	end
	local z = oubliettes[nom] and amebots.zones.zone_de_travail(bot, pos)
	return z and z.type == "mine" and pos.y < z.p2.y - 12 or false -- (une mine dépasse du sol de 8 blocs)
end

-- Miner un bloc (outils de mine, J7) : comme un joueur. Lave et eau, sur place ou à côté, sont bouchées d'abord
-- (jamais dans la galerie) ; le meilleur outil du sac, en vrai temps de minage, ou un refus qui dit l'outil qu'il
-- faudrait ; gravier ou sable au-dessus : il tombe dans le trou, on attend et on recreuse. "patienter" : le temps de
-- minage court, sans dépenser de budget.
local function miner(bot, t, e, n)
	local cle = cle_de(e.pos)
	-- le bloc et ses voisins connus : on ne creuse pas à côté d'un terrain que le moteur n'a pas encore généré
	local carte = amebots.presence.carte.generer(t, { x = e.pos.x - 1, y = e.pos.y - 1, z = e.pos.z - 1 },
		{ x = e.pos.x + 1, y = e.pos.y + 1, z = e.pos.z + 1 })
	if carte == "attendre" then return "patienter" end
	if carte == "absente" then return "arret", S("carte pas chargée là-bas") end
	if n.name == "air" then
		if t.chute and maintenant() < t.chute then return "patienter" end
		t.chute = nil
		return "suivante"
	end
	local function boucher(q)
		t.bouchages = (t.bouchages or 0) + 1
		if t.bouchages > BOUCHAGES_MAX then return false, S("trop de liquide ici : ça ne se bouche pas") end
		local b = bouchon(bot)
		if not b then return false, S("lave ou eau à côté, et rien pour la boucher : il te faut de la pierre") end
		local ok, raison = amebots.actions.placer(bot, q, b)
		if ok then t.bouches = t.bouches or {}; t.bouches[cle_de(q)] = true end
		return ok, raison
	end
	for _, q in ipairs({ e.pos, { x = e.pos.x + 1, y = e.pos.y, z = e.pos.z }, { x = e.pos.x - 1, y = e.pos.y,
		z = e.pos.z }, { x = e.pos.x, y = e.pos.y + 1, z = e.pos.z }, { x = e.pos.x, y = e.pos.y - 1, z = e.pos.z },
		{ x = e.pos.x, y = e.pos.y, z = e.pos.z + 1 }, { x = e.pos.x, y = e.pos.y, z = e.pos.z - 1 } }) do
		local m = core.get_node_or_nil(q)
		if m and liquide(m.name) then
			local ok, raison = boucher(q)
			if not ok then return "arret", raison end
			return "attendre"
		end
	end
	t.bouchages = nil
	if not terrain.naturel(core.registered_nodes[n.name]) and not (t.bouches or {})[cle]
			and not a_nous(bot, e.pos, n.name) then
		return "echec", S("pas du terrain naturel (@1)", lisible(n.name))
	end
	local outil, besoin = amebots.actions.meilleur_outil(bot, n.name)
	if not outil and amebots.etabli and amebots.etabli.repiocher(bot) then return "attendre" end
	if not outil then
		return "arret", besoin and S("il te faut au moins @1 pour @2", lisible(besoin), lisible(n.name))
			or S("rien ne creuse @1", lisible(n.name))
	end
	if not quota(bot, 1) then return "arret", S("assez creusé pour cette heure") end
	if not t.minage or t.minage.cle ~= cle then
		t.minage = { cle = cle, fin = maintenant() + outil.temps }
		amebots.en_main.servir(bot, amebots.actions.inventaire.get(bot):get_stack("main", outil.index):get_name(),
			outil.temps + 0.5)
	end
	if maintenant() < t.minage.fin then return "patienter" end
	t.minage = nil
	-- lu AVANT de creuser : le moteur change aussitôt ce gravier en entité qui tombe, après il n'y a plus que de l'air
	-- (constaté le 2026-12-22 : le gravier retombait derrière Pioche et l'enfermait au bout de sa galerie)
	local haut = core.get_node_or_nil({ x = e.pos.x, y = e.pos.y + 1, z = e.pos.z })
	local dh = haut and core.registered_nodes[haut.name]
	local ok, raison, plein = amebots.actions.creuser(bot, e.pos, outil.index)
	-- inutile de sauter les blocs un à un : à lui de décider quoi faire de son sac (son serveur, 2026-12-31 : Pioche)
	if plein then
		return "arret", S("ton sac est plein : coffre(deposer) sans objet remonte et range tout à l'entrepôt")
	end
	if not ok then return "echec", raison end
	quota(bot, 1, true)
	if e.apres and not e.suivi then
		e.suivi = true -- une fois : pas pour le gravier recreusé au même endroit
		e.apres(bot, t, e, n.name)
	end
	if dh and ((dh.groups or {}).falling_node or 0) > 0 then
		t.chute = maintenant() + 1.5
		return "attendre"
	end
	return "suivante"
end
M.FACES = FACES
M.bouchon = bouchon

-- Position à garder chargée pour l'étape en cours, ou nil : le tunnelier, ou le four (son node timer ne tourne que
-- dans un bloc actif, et il peut être dans le bloc voisin de celui du bot).
function M.a_tenir(bot)
	local t = M.en_cours[bot]
	local e = t and t.etapes[t.i]
	return e and (e.op == "four" or e.op == "cycle") and e.pos or nil
end

-- Positions que la tâche garde chargées tout du long (un enclos : ses bêtes n'existent que dans un bloc actif).
function M.tenir(bot)
	local t = M.en_cours[bot]
	return t and t.tenir or {}
end

-- Une étape : "suivante", "attendre" (en route, budget), "patienter" (minage en cours), "approcher", "arret" (la
-- tâche s'arrête : outil, lave), ou "echec", raison.
local function etape(bot, t, e)
	if e.faire then return e.faire(bot, t, e) end
	local n = core.get_node_or_nil(e.pos)
	if not n then -- bloc de carte déchargé (personne autour) : on le relit, sans rien générer (constaté au J6)
		core.load_area(e.pos)
		n = core.get_node_or_nil(e.pos)
	end
	if not n then return "approcher" end
	if e.op == "placer" and amebots.machines.catalogue.meme(n.name, e.attendu or e.nom) then return "suivante" end
	if e.op == "creuser" and n.name == "air" then return "suivante" end
	-- un appui sous le pied : seulement s'il n'y a rien (plans/mine.lua, montee)
	if e.appui and (core.registered_nodes[n.name] or {}).walkable ~= false then return "suivante" end
	local p = pieds(bot)
	if not p then return "echec", S("tu n'es pas là") end
	if e.op == "passer" then -- un point du chemin (remonter) : y être, à 1,5 près
		return vector.distance(p, e.pos) <= 1.5 and "suivante" or "approcher"
	end
	local oeil = { x = p.x, y = p.y + 1.5, z = p.z }
	-- miner : arrivé au plus près de son poste, il creuse, même un peu plus bas que prévu (son serveur, 2026-12-31 :
	-- Galène, une marche sous son escalier, voulait remonter sur du vide)
	local au_poste = not e.depuis or vector.distance(p, e.depuis) <= 1.5 or e.op == "miner" and t.arrive == e
	if vector.distance(oeil, e.pos) > (e.portee or PORTEE) or not au_poste then return "approcher" end
	local actions = amebots.actions
	if e.op == "creuser" then
		local ok, raison = actions.creuser(bot, e.pos)
		return ok and "suivante" or "echec", raison
	end
	if e.op == "miner" then return miner(bot, t, e, n) end
	if e.op == "labourer" then
		if not actions.houe(bot) then return "arret", S("ta binette est usée : il t'en faut une autre") end
		local ok, raison = actions.labourer(bot, e.pos)
		return ok and "suivante" or "echec", raison
	end
	if e.op == "four" then return amebots.four.etape(bot, t, e) end
	if e.op == "cycle" or e.op == "vider_digtron" then return amebots.digtron.etape(bot, t, e) end
	if e.facultatif and not actions.inventaire.case_de(bot, e.nom) and not t.fournir then
		return "facultatif", S("tu n'as pas de @1", lisible(e.nom))
	end
	local def = core.registered_nodes[n.name] or {}
	if not def.buildable_to then -- ce qui gêne : le terrain naturel se creuse, le reste n'est pas à nous
		if not M.naturel(n.name) then return "echec", S("la place est prise (@1)", n.name) end
		local ok, raison = actions.creuser(bot, e.pos)
		return ok and "attendre" or "echec", raison
	end
	if not actions.inventaire.case_de(bot, e.nom) then
		-- juste ce qui va servir de ce nœud dans les étapes à venir : une pile entière à chaque fois laissait des restes,
		-- et le sac d'Archi était plein au 4e chantier (constaté le 2026-12-21) ; et pas tout le chantier d'avance, un
		-- bâtiment taillé dans moreblocks a une cinquantaine de blocs différents
		local restant = 0
		for j = t.i, math.min(#t.etapes, t.i + PREVOIR) do
			if t.etapes[j].op == "placer" and t.etapes[j].nom == e.nom then restant = restant + 1 end
		end
		local ok, raison = (t.fournir or function() return false, S("tu n'as pas de @1", e.nom) end)(bot, e.nom,
			math.max(1, restant))
		if not ok then return "echec", raison end
		-- reçu sous un autre nom (alias) : on ne redemande pas sans fin, le sac se remplirait (constaté au J6)
		if not actions.inventaire.case_de(bot, e.nom) then return "echec", S("tu n'as pas de @1", e.nom) end
	end
	local ok, raison = actions.placer(bot, e.pos, e.nom, e.param2, e.attendu, e.sur)
	return ok and "suivante" or "echec", raison
end

local function approcher(bot, t, e)
	local ou, non, attendre = poste(bot, e)
	if not ou then return false, non, attendre and "patienter" or "arret" end
	t.en_route = true
	-- loin (son champ, à cent blocs) : la carte d'abord, sinon il n'y a « pas de chemin »
	local ici, depl = pieds(bot), amebots.deplacement
	if ici and depl.loin(ici, ou) and t.lu ~= e then
		t.lu = e
		depl.eveiller(ici, ou, "marche", function() t.en_route = nil end)
		return true
	end
	local ok, raison = depl.aller(bot, ou, "noclip", function(arrive, pourquoi)
		t.en_route = nil
		t.barrage = not arrive and pourquoi or nil -- dit au modèle s'il n'arrive pas à approcher
		t.arrive = arrive and e or nil
		if not arrive then t.refus, t.derniere = t.refus + 1, pourquoi end
	end)
	if not ok then
		t.en_route = nil
		return false, raison
	end
	return true
end

-- quoi : « sautée », ou « arrêt » (la tâche s'arrête là).
local function noter(bot, t, e, quoi, raison)
	core.log("action", ("[amebots] %s : %s, étape %d %s (%s %s, lui en %s) : %s"):format(bot, t.nom, t.i, quoi, e.op,
		core.pos_to_string(e.pos), core.pos_to_string(pieds(bot) or e.pos, 1),
		core.get_translated_string("fr", tostring(raison))))
end

local function sauter(bot, t, e, raison)
	noter(bot, t, e, "sautée", raison)
	t.i, t.sautees, t.refus, t.derniere, t.approches = t.i + 1, t.sautees + 1, t.refus + 1, raison, 0
end

-- Chaque pas (boucle.lua) : les bots en tâche. Le débit commun (charge.lua) se partage : le tour commence par celui qui
-- suit le dernier servi, dans l'ordre des fiches.
local dernier = 0
function M.pas(dtime)
	if not next(M.en_cours) then return end
	local debit, charge, liste = amebots.cfg.blocs_par_seconde * 0.8, amebots.charge, amebots.fiches.liste
	charge.crediter(dtime)
	local avant = dernier
	for k = 1, #liste do
		local rang = (avant + k - 1) % #liste + 1
		local f = liste[rang]
		local t = M.en_cours[f.nom]
		if t and not t.en_route then
			t.budget = math.min(2, t.budget + dtime * debit)
			while t.budget >= 1 and M.en_cours[f.nom] == t and not t.en_route and charge.permis() do
				dernier = rang
				local e = t.etapes[t.i]
				if not e then
					finir(f.nom, true, nil)
					break
				end
				local quoi, raison = etape(f.nom, t, e)
				if quoi == "suivante" then
					t.i, t.faites, t.approches = t.i + 1, t.faites + 1, 0
					t.budget = t.budget - 1
					charge.compter(e.op)
				elseif quoi == "attendre" then
					t.budget = t.budget - 1
					charge.compter(e.op)
				elseif quoi == "patienter" then
					break
				elseif quoi == "facultatif" then -- une torche qui manque : notée, pas un refus
					t.i, t.manques = t.i + 1, t.manques or raison
				elseif quoi == "arret" then
					finir(f.nom, false, raison)
					break
				elseif quoi == "approcher" then
					t.approches = t.approches + 1
					local ok, r, suite
					if t.approches <= APPROCHES_MAX then
						ok, r, suite = approcher(f.nom, t, e)
					else
						local p = pieds(f.nom) or e.pos
						ok, r = false, S("impossible d'approcher (à @1 blocs)",
							("%.1f"):format(vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos)))
						if t.barrage then r = S("@1 : @2", r, t.barrage) end
					end
					if suite == "patienter" then
						t.approches = t.approches - 1
					elseif suite == "arret" then
						noter(f.nom, t, e, "arrêt", r)
						finir(f.nom, false, r)
					elseif not ok and e.op == "passer" then -- insister ne sert à rien : dix refus, et c'est la quarantaine
						core.log("action", ("[amebots] %s : %s, passage bouché de %s à %s : %s (%s)"):format(f.nom, t.nom,
							core.pos_to_string(pieds(f.nom) or e.pos, 1), core.pos_to_string(e.pos),
							core.get_translated_string("fr", tostring(r)),
							core.get_translated_string("fr", tostring(t.derniere))))
						finir(f.nom, false, S("le passage est bouché : creuse-le (creuser_galerie)"))
					elseif not ok and e.op ~= "miner" and t.coupe == t.i - 1 and (t.bouche or 0) >= 2 then -- trois de suite
						noter(f.nom, t, e, "arrêt", r)
						finir(f.nom, false, S("tu ne peux pas y aller (@1)", r))
					elseif not ok and e.op == "miner" and t.coupe == t.i - 1 then -- déjà la précédente : la galerie est coupée
						noter(f.nom, t, e, "arrêt", r)
						finir(f.nom, false, S("tu ne peux plus avancer (@1) : essaie ailleurs", r))
					elseif not ok then
						t.bouche = t.coupe == t.i - 1 and (t.bouche or 0) + 1 or 0
						t.coupe = t.i
						sauter(f.nom, t, e, r)
					end
					break
				else
					sauter(f.nom, t, e, raison)
					t.budget = t.budget - 1
					charge.compter(e.op)
				end
				if t.refus > REFUS_MAX then
					finir(f.nom, false, S("trop de refus (dernier : @1)", tostring(t.derniere)))
					break
				end
			end
		end
	end
end

return M
