-- L'installation (docs/SPEC.md §3.9 ; administratrice, 2026-12-27 : « la base doit être ouverte dès l'installation du
-- mod, la première chose qu'ils doivent se faire sont les éléments basiques d'un joueur, je n'ai pas à intervenir »).
-- La base commune s'ouvre d'elle-même, une seule fois : si l'administratrice la ferme, elle reste fermée. Puis chaque
-- bot, avant sa prise de poste et sans appel au modèle : à sa toute première arrivée, les objets de départ que le
-- serveur donne à un nouveau joueur (administratrice, 2026-12-31) ; puis il se fait ce qui lui manque : pioche, hache,
-- pelle, torches, l'entrepôt (un pour tous), son four, son lit. Mod storage : « installe:base », « installe:<bot> » (ce
-- qu'il a eu).
local M = {}
local S = core.get_translator("amebots")

local RESSAI = 1800     -- secondes : ce qui n'a pas marché est retenté quand il est libre
local RESSAI_BASE = 86400
local PORTEE = 4
local COTE, SOUS, SUR = 32, 8, 23 -- la base : 32 × 32, de 8 sous le sol à 23 au-dessus

local essaye, prochain, courant = {}, {}, {} -- [bot]
local prochaine_base = 0
local coffre_a = nil -- le bot qui pose l'entrepôt en ce moment
local sans_base = false -- elle n'a pas pu s'ouvrir : ils travaillent quand même

local function lire(cle)
	return amebots.aides.lire("installe:" .. cle) or {}
end

local function porte_groupe(bot, groupe)
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		if core.get_item_group(p:get_name(), groupe) > 0 then return true end
	end
	return false
end

-- Pose l'objet du sac en pos. Renvoie vrai, ou faux et la raison.
local function poser(bot, objet, pos)
	if not pos then return false, S("pas de place à ta base") end
	return amebots.actions.placer(bot, pos, objet, 0)
end

local function outil(cle, nom, groupe, objet, n)
	return { cle = cle, nom = nom, la = function(bot) return porte_groupe(bot, groupe) end,
		faire = function(bot) return amebots.etabli.fabriquer(bot, objet, n or 1) end }
end

-- Ce qu'un joueur se fait en arrivant, dans l'ordre. la(bot) : il l'a déjà ; ou(bot) : la case où ça se pose ;
-- faire(bot, pos) -> vrai, ou faux et la raison.
M.ELEMENTS = {
	outil("pioche", "une pioche", "pickaxe", "default:pick_stone"),
	outil("hache", "une hache", "axe", "default:axe_stone"),
	outil("pelle", "une pelle", "shovel", "default:shovel_stone"),
	outil("torches", "des torches", "torch", "default:torch", 8),
	{ cle = "coffre", nom = "le coffre de l'entrepôt",
		la = function(bot) return amebots.coffre.position() ~= nil or coffre_a ~= nil and coffre_a ~= bot end,
		ou = function(bot) coffre_a = bot; return amebots.esprit.communs.pres_de_sa_place(bot) end,
		faire = function(bot, pos)
			local ok, raison = amebots.etabli.fabriquer(bot, "default:chest", 1)
			if ok then ok, raison = poser(bot, "default:chest", pos) end
			if ok then amebots.coffre.adopter(pos) end
			return ok, raison
		end },
	{ cle = "four", nom = "un four",
		la = function(bot)
			local p = amebots.four.position(bot)
			if not p then return false end
			core.load_area(p)
			return amebots.four.FOURS[core.get_node(p).name] == true
		end,
		ou = function(bot) return amebots.esprit.communs.pres_de_sa_place(bot) end,
		faire = function(bot, pos)
			local ok, raison = amebots.etabli.fabriquer(bot, amebots.four.OBJET, 1)
			if ok then ok, raison = poser(bot, amebots.four.OBJET, pos) end
			if ok then amebots.four.garder(bot, pos) end
			return ok, raison
		end },
}

-- Ce qui reste à faire à ce bot (sans son lit, qui a sa propre étape).
function M.manque(bot)
	local eu, t = lire(bot), {}
	for _, e in ipairs(M.ELEMENTS) do
		if not eu[e.cle] and not e.la(bot) then t[#t + 1] = e end
	end
	return t
end

local function sans_lit(bot) return amebots.lit.modele() ~= nil and not amebots.lit.position(bot) end

function M.fini(bot) return lire(bot).fini == true end

-- Sa première installation n'est pas passée : pas encore de prise de poste (esprit.lua).
function M.attend(bot)
	return amebots.cfg.installation and not sans_base and not essaye[bot] and not M.fini(bot)
end

local function noter(bot, cle)
	local eu = lire(bot)
	eu[cle] = true
	amebots.aides.ecrire("installe:" .. bot, eu)
end

-- Sa toute première arrivée : ce que le serveur donne à un nouveau joueur (give_initial_stuff de minetest_game, réglage
-- et liste de l'administratrice), une seule fois. Réglage éteint, mod absent, ou bot déjà installé : rien. Compté comme
-- une fourniture : ni livrable, ni à donner. Renvoie ce qu'il a reçu, ou nil.
function M.depart(bot)
	local mod = rawget(_G, "give_initial_stuff")
	if not core.settings:get_bool("give_initial_stuff") or not mod or not mod.get_list or next(lire(bot)) then
		return nil
	end
	noter(bot, "depart")
	local recu = {}
	for _, x in ipairs(mod.get_list()) do
		local pile = ItemStack(x)
		local nom, n = pile:get_name(), pile:get_count()
		nom = core.registered_aliases[nom] or nom
		if n > 0 and core.registered_items[nom] and not amebots.garde.en_liste_noire(nom)
				and amebots.etabli.donner(bot, nom, n) then
			recu[#recu + 1] = ("%d × %s"):format(n, amebots.aides.nom_de(nom))
		end
	end
	if #recu == 0 then return nil end
	amebots.actions.inventaire.sauver(bot)
	local dit = table.concat(recu, ", ")
	core.log("action", ("[amebots] %s reçoit les objets de départ : %s"):format(bot, dit))
	amebots.esprit.memoire.ajouter(bot, ("À mon arrivée, j'ai reçu comme tout nouveau venu : %s."):format(dit))
	return recu
end

local function etape(bot, t, e)
	local o = amebots.presence.entite.objet(bot)
	if not o then return "echec", S("tu n'es pas là") end
	-- la case se choisit au dernier moment : ce qu'il vient de poser compte
	if not e.choisi then
		e.choisi = true
		if e.element.la(bot) then return "suivante" end -- un collègue s'en est chargé
		if e.element.ou then e.cible = e.element.ou(bot) end
		e.pos = e.cible or e.pos
	end
	local p = o:get_pos()
	if vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, e.pos) > PORTEE then return "approcher" end
	amebots.etabli.faire_place(bot)
	local ok, raison = e.element.faire(bot, e.cible)
	amebots.etabli.remettre(bot)
	if e.element.cle == "coffre" then coffre_a = nil end
	if ok then
		noter(bot, e.element.cle)
		t.faits[#t.faits + 1] = e.element.nom
	else
		t.rates[#t.rates + 1] = e.element.nom
		core.log("warning", ("[amebots] installation de %s : %s : %s"):format(bot, e.element.nom,
			core.get_translated_string("fr", tostring(raison))))
	end
	return "suivante" -- un raté n'empêche pas la suite
end

local function clore(bot, t)
	courant[bot], essaye[bot] = nil, true
	if coffre_a == bot then coffre_a = nil end
	if #M.manque(bot) == 0 and not sans_lit(bot) then
		noter(bot, "fini")
		core.log("action", ("[amebots] %s est installé"):format(bot))
	else
		prochain[bot] = os.time() + RESSAI
	end
	if #t.faits == 0 then return end
	local dit = table.concat(t.faits, ", ")
	amebots.esprit.memoire.ajouter(bot, ("Je me suis installé à la base, je me suis fait : %s."):format(dit))
	amebots.soir.travail(bot, "s_installer", true, dit)
end

local function installer(bot)
	local place = amebots.presence.place_base(bot)
	if not place then return end
	core.load_area(vector.subtract(place, 12), vector.add(place, 12))
	M.depart(bot)
	local etapes = {}
	for _, e in ipairs(M.manque(bot)) do
		etapes[#etapes + 1] = { op = "s_installer", pos = place, element = e, faire = etape }
	end
	local lit, raison
	if sans_lit(bot) then lit, raison = amebots.lit.etape(bot, function(t) t.faits[#t.faits + 1] = "mon lit" end) end
	if lit then
		etapes[#etapes + 1] = lit
	elseif raison then
		core.log("warning", ("[amebots] installation de %s : son lit : %s"):format(bot,
			core.get_translated_string("fr", tostring(raison))))
	end
	local t
	t = amebots.taches.lancer(bot, "s'installer", etapes, function(ok, pourquoi, tache)
		-- jamais en silence (son serveur, 2026-12-31 : six lits manquaient depuis la nuit, et rien ne disait pourquoi)
		if not ok then
			core.log("warning", ("[amebots] installation de %s arrêtée : %s"):format(bot,
				core.get_translated_string("fr", tostring(pourquoi))))
		end
		clore(bot, tache)
	end)
	t.faits, t.rates = {}, {}
	courant[bot] = t
	core.log("action", ("[amebots] %s s'installe (%d chose(s) à se faire)"):format(bot, #etapes))
end

-- L'emprise de la base autour des places des bots : p1, p2, dans le territoire (pur).
function M.emprise(places, territoire)
	if #places == 0 then return nil end
	local x, z, bas = 0, 0, math.huge
	for _, p in ipairs(places) do x, z, bas = x + p.x / #places, z + p.z / #places, math.min(bas, p.y) end
	local function borner(c, a, b) return math.max(a, math.min(b - COTE + 1, math.floor(c + 0.5) - COTE / 2)) end
	local x0, z0 = borner(x, territoire.x1, territoire.x2), borner(z, territoire.z1, territoire.z2)
	return { x = x0, y = bas - SOUS, z = z0 }, { x = x0 + COTE - 1, y = bas + SUR, z = z0 + COTE - 1 }
end

local function base_ouverte()
	for _, z in pairs(amebots.zones.zones()) do if z.type == "base" then return true end end
	return false
end

-- La base, une seule fois. Renvoie vrai s'il n'y a plus rien à attendre d'elle.
local function assurer_base(t)
	if lire("base").faite then return true end
	if not base_ouverte() then
		if t < prochaine_base then return false end
		local places = {}
		for _, f in ipairs(amebots.fiches.liste) do places[#places + 1] = amebots.presence.place_base(f.nom) end
		if #places < #amebots.fiches.liste then return false end -- la carte se charge
		local p1, p2 = M.emprise(places, amebots.cfg.territoire)
		local premier, invites = amebots.fiches.liste[1], {}
		for i = 2, #amebots.fiches.liste do invites[#invites + 1] = amebots.fiches.liste[i].nom end
		local refus = amebots.zones.refus_ouverture(premier, "base", p1, p2, true)
		if refus then
			sans_base, prochaine_base = true, t + RESSAI_BASE
			amebots.disjoncteur.alerter(nil, "la base ne peut pas s'ouvrir d'elle-même : "
				.. core.get_translated_string("fr", tostring(refus)))
			return false
		end
		amebots.zones.ouvrir(premier, "base", p1, p2, invites, "installation")
	end
	sans_base = false
	amebots.aides.ecrire("installe:base", { faite = true })
	return true
end

-- Pour les tests : comme au premier démarrage.
function M.oublier()
	essaye, prochain, courant, prochaine_base, coffre_a, sans_base = {}, {}, {}, 0, nil, false
	amebots.stockage:set_string("installe:base", "")
	for _, f in ipairs(amebots.fiches.liste) do amebots.stockage:set_string("installe:" .. f.nom, "") end
end

-- Chaque seconde (boucle.lua) : la base, puis un bot à la fois.
function M.pas()
	if not amebots.cfg.installation or not amebots.cfg.territoire then return end
	local t = os.time()
	for bot, tache in pairs(courant) do -- un ordre, une pause : il s'y remettra
		if amebots.taches.en_cours[bot] ~= tache then clore(bot, tache) end
	end
	if not assurer_base(t) then return end
	for _, f in ipairs(amebots.fiches.liste) do
		local bot = f.nom
		if not courant[bot] and t >= (prochain[bot] or 0) and amebots.etat.actif(amebots.e, bot)
				and amebots.presence.entite.objet(bot) and not M.fini(bot) and amebots.esprit.libre(bot) then
			return installer(bot)
		end
	end
end

return M
