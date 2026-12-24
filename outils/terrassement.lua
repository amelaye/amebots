-- Terrassement à plusieurs (demande de l'administratrice, 2026-12-24 : « Archi terraformera avec l'aide de ses
-- copains ») : un grand terrain (aéroport, plus tard une ville) se découpe en parcelles de 12 × 12 ; Archi y invite les
-- bots présents, et chacun en prend une, puis la suivante (outil pelleter). Qui n'a pas le privilège give creuse
-- d'abord les bosses et garde la terre pour les creux ; Archi remblaie où la terre manque. Chaque bloc passe par
-- garde.lua.
local mp = amebots.modpath
local terrain = dofile(mp .. "/plans/terrain.lua")
local M = {}
local CLE = "terrassement"
local COTE = 12
local DUREE = 900        -- secondes de pelle par demande : on lève la tête de temps en temps
local ABANDON = 1200     -- une parcelle prise depuis plus longtemps est à reprendre
local ESSAIS = 3
local TERRE = "default:dirt"

local construction
function M.init(c) construction = c return M end

local function lire() local s = amebots.stockage:get_string(CLE) return s ~= "" and core.parse_json(s) or nil end
local function ecrire(d) amebots.stockage:set_string(CLE, d and core.write_json(d) or "") end
local function def(nom) return core.registered_nodes[nom] end
local function noeud(x, y, z)
	local n = core.get_node_or_nil({ x = x, y = y, z = z })
	return n and n.name
end

-- Ouvre un terrassement : t = { nom, x0, z0, x1, z1, cible (hauteur du sol fini), zone }. Un seul à la fois.
function M.ouvrir(t)
	local d = { nom = t.nom, cible = t.cible, zone = t.zone, bot = t.bot, parcelles = {} }
	for x = t.x0, t.x1, COTE do
		for z = t.z0, t.z1, COTE do
			d.parcelles[#d.parcelles + 1] = { x0 = x, z0 = z, x1 = math.min(t.x1, x + COTE - 1),
				z1 = math.min(t.z1, z + COTE - 1), essais = 0 }
		end
	end
	ecrire(d)
	return #d.parcelles
end

-- Parcelles qui restent, ou nil s'il n'y a pas de terrassement en cours.
function M.reste()
	local d = lire()
	if not d then return nil end
	local n = 0
	for _, p in ipairs(d.parcelles) do if not p.faite then n = n + 1 end end
	return n, d
end
function M.fermer() ecrire(nil) end

-- Travail d'une parcelle : étapes, { creuses, remblais, terre (ce que le déblai donnera de terre) } ; ou nil, raison.
local function travail(p, cible)
	core.load_area({ x = p.x0, y = cible - terrain.HAUT, z = p.z0 }, { x = p.x1, y = cible + terrain.HAUT, z = p.z1 })
	local etapes, stats = terrain.terrasser(noeud, def, p, cible, TERRE)
	if not etapes then return nil, stats end
	etapes = construction.ranger(etapes)
	stats.terre = 0
	for _, e in ipairs(etapes) do
		local donne = e.op == "creuser" and core.get_node_drops(noeud(e.pos.x, e.pos.y, e.pos.z), "")[1] or ""
		if donne:find(TERRE, 1, true) then stats.terre = stats.terre + 1 end
	end
	return etapes, stats
end

-- La prochaine parcelle pour ce bot : { i, étapes }. Celles qui sont déjà plates se cochent au passage.
local function choisir(bot, d, donne)
	local maintenant, change = os.time(), false
	local en_sac = amebots.actions.inventaire.porte(bot, TERRE)
	local choix
	for i, p in ipairs(d.parcelles) do
		if not p.faite and (not p.bot or p.bot == bot or maintenant - (p.t or 0) > ABANDON) then
			local etapes, stats = travail(p, d.cible)
			if not etapes or #etapes == 0 or p.essais >= ESSAIS then
				p.faite, p.bot, p.ratee, change = true, nil, (not etapes and stats) or (p.essais >= ESSAIS and "reste") or nil, true
			elseif donne or stats.remblais <= stats.terre + en_sac then
				choix = { i = i, etapes = etapes }
				break
			end
		end
	end
	if choix then
		local p = d.parcelles[choix.i]
		p.bot, p.t, p.essais = bot, maintenant, p.essais + 1
	end
	if choix or change then ecrire(d) end
	return choix
end

-- Le sac se remplit de pierre et de sable : on garde de quoi remblayer, le reste s'en va (comme l'outil jeter).
local function alleger(bot)
	local inv = amebots.actions.inventaire.get(bot)
	local liste, vides, garde = inv:get_list("main"), 0, {}
	for _, pile in ipairs(liste) do if pile:is_empty() then vides = vides + 1 end end
	if vides >= 6 then return "suivante" end
	for i, pile in ipairs(liste) do
		local nom = pile:get_name()
		if nom ~= "" and terrain.naturel(def(nom)) and core.get_item_group(nom, "tree") == 0 then
			garde[nom] = (garde[nom] or 0) + 1
			if garde[nom] > (nom == TERRE and 8 or 1) then liste[i] = ItemStack("") end
		end
	end
	inv:set_list("main", liste)
	amebots.actions.inventaire.sauver(bot)
	return "suivante"
end

local function pelleter(bot, fini)
	local d = lire()
	if not d then return { ok = false, resume = "pas de grand terrain à aplanir", duree = "instant" } end
	local z = amebots.zones.zones()[tostring(d.zone)]
	if not z or (z.bot ~= bot and not (z.invites or {})[bot]) then
		return { ok = false, resume = "tu n'es pas invité sur ce terrain", duree = "instant" }
	end
	local donne = core.check_player_privs(bot, { give = true })
	local debut, faites = os.time(), 0
	local function suivante()
		local ici = lire()
		local c = ici and os.time() - debut < DUREE and choisir(bot, ici, donne)
		if not c then
			local reste = M.reste() or 0
			if ici and reste == 0 then
				M.fermer()
				amebots.esprit.declencher(ici.bot, 3, ("Le terrain « %s » est tout plat : tu peux bâtir."):format(ici.nom))
			end
			return fini(true, ("%d parcelle(s) aplanie(s) par toi ; %s"):format(faites, reste == 0 and "tout le terrain est plat"
				or ("il en reste %d"):format(reste)))
		end
		local etapes = {}
		for i, e in ipairs(c.etapes) do
			etapes[#etapes + 1] = e
			if i % 300 == 0 then etapes[#etapes + 1] = { op = "alleger", pos = e.pos, faire = alleger } end
		end
		etapes[#etapes + 1] = { op = "alleger", pos = c.etapes[#c.etapes].pos, faire = alleger }
		amebots.taches.lancer(bot, "terrasser", etapes, function(ok, raison)
			local apres = lire()
			local p = apres and apres.parcelles[c.i]
			if p then
				p.bot = nil
				local encore = ok and travail(p, apres.cible) -- nil : carte illisible, elle reste à faire
				if encore and #encore == 0 then p.faite, faites = true, faites + 1 end
				ecrire(apres)
			end
			if not ok then return fini(false, raison) end -- arrêté : on n'enchaîne pas
			core.after(0, suivante)
		end, donne and function(b, objet, n) return construction.fournir(b, objet, n, true) end or nil)
	end
	core.after(0, suivante)
	return { ok = true, resume = ("tu prends ta pelle : %s"):format(d.nom), duree = "tache" }
end
M.pelleter = pelleter

-- Appelle les bots présents : invités sur la zone, prévenus. Renvoie leurs surnoms.
function M.appeler(bot, d)
	local t = {}
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot and amebots.presence.entite.objet(f.nom) and amebots.etat.actif(amebots.e, f.nom) then
			amebots.zones.inviter(d.zone, f.nom)
			amebots.esprit.declencher(f.nom, 3, ("%s a besoin de bras : un grand terrain à aplanir (%s). Viens si tu veux : "
				.. "pelleter."):format(amebots.fiches.par_nom[bot].surnom, d.nom))
			t[#t + 1] = f.surnom
		end
	end
	return t
end

-- L'outil n'apparaît que tant qu'un terrain est ouvert : il ne pèse rien le reste du temps.
M.liste = { "pelleter" }
M.defs = { pelleter = { args = {}, ligne = "pelleter() — aider à aplanir le grand terrain commun",
	executer = function(bot, _, fini) return pelleter(bot, fini) end } }
function M.disponible() return amebots.stockage:get_string(CLE) ~= "" end

return M
