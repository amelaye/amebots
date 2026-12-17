-- Tâches en étapes (docs/SPEC.md §4.3 ; skill bot-architecture) : un programme est une liste d'étapes élémentaires
-- { op = "creuser" | "placer", pos, nom, param2, depuis }, exécutées par la boucle du mod au rythme du budget de
-- blocs du bot (un peu sous celui de garde.lua : jamais de refus « trop vite » de notre fait). Chaque étape passe par
-- corps/actions.lua, donc par les garde-fous, le journal d'annulation et la sentinelle. Le bot se rapproche du bloc
-- (portée des actions), se fournit s'il en a le droit (fournir, donné par l'outil), creuse ce qui gêne s'il s'agit du
-- terrain naturel. Une pause, un arrêt ou une quarantaine coupent la tâche (taches.annuler, appelé par presence).
local M = { en_cours = {} } -- [bot] = { nom, etapes, i, rappel, fournir, budget, en_route, faites, sautees, refus }
local S = core.get_translator("amebots")

local PORTEE = 4      -- sous la portée de 4,5 des actions
local REFUS_MAX = 12  -- refus d'étapes tolérés avant d'abandonner (le disjoncteur compte de son côté)

local function oeil(bot)
	local o = amebots.presence.entite.objet(bot)
	if not o then return nil end
	local p = o:get_pos()
	return { x = p.x, y = p.y + 1.5, z = p.z }
end

-- Terrain naturel qu'un chantier peut creuser : sol, pierre, sable, arbres, feuilles, plantes.
function M.naturel(nom)
	local def = core.registered_nodes[nom]
	if not def then return false end
	local g = def.groups or {}
	return def.is_ground_content ~= false or (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.flora or 0) > 0
		or (g.grass or 0) > 0 or (g.snowy or 0) > 0
end

-- Lance une tâche ; rappel(ok, raison) à la fin. Remplace une tâche en cours du même bot.
function M.lancer(bot, nom, etapes, rappel, fournir)
	if M.en_cours[bot] then M.annuler(bot, S("autre tâche")) end
	M.en_cours[bot] = { nom = nom, etapes = etapes, i = 1, rappel = rappel, fournir = fournir, budget = 1,
		faites = 0, sautees = 0, refus = 0 }
end

local function finir(bot, ok, raison)
	local t = M.en_cours[bot]
	M.en_cours[bot] = nil
	if t and t.rappel then t.rappel(ok, raison, t) end
end

function M.annuler(bot, raison)
	if M.en_cours[bot] then
		amebots.deplacement.annuler(bot)
		finir(bot, false, raison or S("interrompu"))
	end
end

-- Point d'où travailler : le point « depuis » de l'étape (porte : devant), sinon deux blocs au-dessus du bloc.
local function poste(e)
	if e.depuis then return e.depuis end
	return { x = e.pos.x, y = e.pos.y + 2, z = e.pos.z }
end

-- Une étape : "suivante", "attendre" (en route, budget), "approcher", ou "echec", raison.
local function etape(bot, t, e)
	local n = core.get_node_or_nil(e.pos)
	if not n then return "approcher" end
	if e.op == "placer" and n.name == e.nom then return "suivante" end
	if e.op == "creuser" and n.name == "air" then return "suivante" end
	local o = oeil(bot)
	if not o then return "echec", S("tu n'es pas là") end
	if vector.distance(o, e.pos) > PORTEE or (e.depuis and vector.distance(o, e.depuis) > 1.5) then
		return "approcher"
	end
	local actions = amebots.actions
	if e.op == "creuser" then
		local ok, raison = actions.creuser(bot, e.pos)
		return ok and "suivante" or "echec", raison
	end
	local def = core.registered_nodes[n.name] or {}
	if not def.buildable_to then -- ce qui gêne : le terrain naturel se creuse, le reste n'est pas à nous
		if not M.naturel(n.name) then return "echec", S("la place est prise (@1)", n.name) end
		local ok, raison = actions.creuser(bot, e.pos)
		return ok and "attendre" or "echec", raison
	end
	if not actions.inventaire.case_de(bot, e.nom) then
		local ok, raison = (t.fournir or function() return false, S("tu n'as pas de @1", e.nom) end)(bot, e.nom)
		if not ok then return "echec", raison end
	end
	local ok, raison = actions.placer(bot, e.pos, e.nom, e.param2)
	return ok and "suivante" or "echec", raison
end

local function approcher(bot, t, e)
	t.en_route = true
	local ok, raison = amebots.deplacement.aller(bot, poste(e), "noclip", function(arrive, pourquoi)
		t.en_route = nil
		if not arrive then t.refus, t.derniere = t.refus + 1, pourquoi end
	end)
	if not ok then
		t.en_route = nil
		return false, raison
	end
	return true
end

-- Chaque pas (boucle.lua) : les bots en tâche, dans l'ordre des fiches.
function M.pas(dtime)
	if not next(M.en_cours) then return end
	local debit = amebots.cfg.blocs_par_seconde * 0.8
	for _, f in ipairs(amebots.fiches.liste) do
		local t = M.en_cours[f.nom]
		if t and not t.en_route then
			t.budget = math.min(2, t.budget + dtime * debit)
			while t.budget >= 1 and M.en_cours[f.nom] == t and not t.en_route do
				local e = t.etapes[t.i]
				if not e then
					finir(f.nom, true, nil)
					break
				end
				local quoi, raison = etape(f.nom, t, e)
				if quoi == "suivante" then
					t.i, t.faites = t.i + 1, t.faites + 1
					t.budget = t.budget - 1
				elseif quoi == "attendre" then
					t.budget = t.budget - 1
				elseif quoi == "approcher" then
					local ok, r = approcher(f.nom, t, e)
					if not ok then t.i, t.sautees, t.refus, t.derniere = t.i + 1, t.sautees + 1, t.refus + 1, r end
					break
				else
					t.i, t.sautees, t.refus, t.derniere = t.i + 1, t.sautees + 1, t.refus + 1, raison
					t.budget = t.budget - 1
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
