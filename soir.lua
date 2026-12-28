-- Journal du soir (docs/SPEC.md §4.7 ; demande de l'administratrice, 2026-12-27) : chaque jour réel, à
-- amebots_soir_heure (1 h du matin ; l'heure du jeu n'y change rien), une page par bot, puis au lit
-- (corps/sommeil.lua). La page : ce qu'il a fait (compté par le mod), ce qu'il en raconte (le modèle, avec sa
-- voix, esprit/vie.lua) et un portrait de lui là où il est (esprit/oeil.lua). Elle se lit dans unified_inventory
-- (page_soir.lua), par l'administratrice seule. La page est gardée tout de suite avec les faits ; l'image puis le récit
-- s'y ajoutent quand ils arrivent, et elle reste lisible sans eux (Ollama absent, bot en pause).
-- Mod storage : « soir:<bot> » (la journée en cours, la liste des pages), « soir:<bot>:<n> », « soir:<bot>:<n>:img ».
-- ecrit[bot] = n : son récit attend le modèle ; change(bot, n) : remplacé par la page ouverte, s'il y en a une
local M = { ecrit = {}, change = function() end }
local TRAVAUX_MAX, FAITS_MAX = 20, 12
-- Un récit coupé (redémarrage du serveur à 2 h, Ollama en panne) est redemandé après une heure, trois essais en tout.
local RESSAI, ESSAIS_MAX = 3600, 3
local demandes = {} -- bots dont l'administratrice veut une page tout de suite
local faite = {}    -- [bot] = période de sa dernière page d'office (pour ne pas relire le stockage chaque seconde)
local prochaine_reprise = 0
-- Avant sa page, chacun a un lit : { periode, t, pret } (corps/sommeil.lua, preparer). Au-delà, tant pis : il écrit.
local preparatifs = {}
local PREPARATIFS_MAX = 600 -- secondes

local function cle(bot, n) return "soir:" .. bot .. (n and ":" .. n or "") end
local function charger(k)
	return amebots.aides.lire(k)
end
local function garder(k, v) amebots.aides.ecrire(k, v) end

-- { suivant, depuis, dernier (période de la dernière page d'office), travaux = { { outil, ok, n, dit } … },
--   pages = { { n, t } … }, la plus ancienne d'abord }
function M.lire(bot)
	local c = charger(cle(bot)) or {}
	c.suivant, c.depuis, c.travaux, c.pages = c.suivant or 1, c.depuis or os.time(), c.travaux or {}, c.pages or {}
	return c
end

function M.page(bot, n)
	local p = charger(cle(bot, n))
	if not p then return nil end
	for _, k in ipairs({ "travaux", "souvenirs", "lecons" }) do p[k] = p[k] or {} end -- le moteur garde {} comme null
	return p
end

-- Octets du PNG, ou nil.
function M.image(bot, n)
	local b64 = amebots.stockage:get_string(cle(bot, n) .. ":img")
	return b64 ~= "" and core.decode_base64(b64) or nil
end

-- Un travail vient de finir (esprit.lua) : compté par outil, réussi ou raté, avec ce qui en a été dit en dernier.
function M.travail(bot, outil, ok, dit)
	if amebots.cfg.soir_heure < 0 then return end
	local c, trouve = M.lire(bot), nil
	for _, w in ipairs(c.travaux) do if w.outil == outil and w.ok == ok then trouve = w end end
	if not trouve then
		if #c.travaux >= TRAVAUX_MAX then return end
		trouve = { outil = outil, ok = ok, n = 0 }
		c.travaux[#c.travaux + 1] = trouve
	end
	trouve.n, trouve.dit = trouve.n + 1, amebots.carnet.propre(dit, 160)
	garder(cle(bot), c)
end

local function depuis(liste, t)
	local r = {}
	for i = #liste, 1, -1 do
		if liste[i].t >= t and #r < FAITS_MAX then table.insert(r, 1, amebots.carnet.propre(liste[i].texte, 200)) end
	end
	return r
end

local function travaux_dits(c)
	local r = {}
	for _, w in ipairs(c.travaux) do
		r[#r + 1] = ("%s : %s%s%s"):format((w.outil:gsub("_", " ")), w.ok and "réussi" or "raté",
			w.n > 1 and (" %d fois"):format(w.n) or "", w.dit ~= "" and (" (%s)"):format(w.dit) or "")
	end
	return r
end

-- Les faits, pour le prompt : une ligne chacun.
function M.faits(p)
	local t = {}
	for _, bloc in ipairs({ { "Tes travaux", p.travaux }, { "Ce que tu as retenu", p.souvenirs },
		{ "Tes leçons", p.lecons } }) do
		if #bloc[2] > 0 then t[#t + 1] = bloc[1] .. " :\n- " .. table.concat(bloc[2], "\n- ") end
	end
	if p.humeur then t[#t + 1] = "Ton humeur ce soir : " .. p.humeur end
	return #t > 0 and table.concat(t, "\n") or "Rien de marquant : une journée calme."
end

local function purger(bot, c)
	local limite = os.time() - amebots.cfg.soir_jours * 86400
	while c.pages[1] and c.pages[1].t < limite do
		local n = table.remove(c.pages, 1).n
		amebots.stockage:set_string(cle(bot, n), "")
		amebots.stockage:set_string(cle(bot, n) .. ":img", "")
	end
end

local function completer(bot, n, champs)
	local p = M.page(bot, n)
	if not p then return end
	for k, v in pairs(champs) do p[k] = v end
	garder(cle(bot, n), p)
	M.change(bot, n)
end

-- Une journée va d'amebots_soir_heure à la même heure le lendemain. periode : son nom (le jour où elle commence).
-- raconte : un instant du jour que raconte la page écrite à son début (à 1 h du matin, la veille).
local function periode(t)
	local h = math.max(0, amebots.cfg.soir_heure)
	return os.date("%Y-%m-%d", t - h * 3600), t - h * 3600 - (h < 12 and 86400 or 0)
end

-- Le serveur tournait-il déjà à l'heure du journal ? Sinon il vient de redémarrer : on écrit la page en retard, mais on
-- ne se recouche pas.
local function a_l_heure(t)
	local heure = os.date("*t", t - math.max(0, amebots.cfg.soir_heure) * 3600)
	return core.get_server_uptime() >= heure.hour * 3600 + heure.min * 60 + heure.sec
end

-- Demande au modèle le récit d'une page déjà gardée.
local function raconter(bot, n)
	local p = M.page(bot, n)
	if not p then return end
	p.essais, p.essai_t = (p.essais or 0) + 1, os.time()
	garder(cle(bot, n), p)
	M.ecrit[bot] = n
	amebots.esprit.vie.raconter(bot, M.faits(p), function(recit)
		if M.ecrit[bot] == n then M.ecrit[bot] = nil end
		completer(bot, n, recit or {})
	end)
end

-- Écrit la page de ce bot. office : la page du soir ; sinon, une page demandée par l'administratrice, en plus.
-- Renvoie son numéro, ou nil s'il n'est pas là.
function M.clore(bot, office)
	if not amebots.presence.entite.objet(bot) then return nil end
	local c, t = M.lire(bot), os.time()
	local n = c.suivant
	local nom_periode, raconte = periode(t)
	local p = { n = n, t = t, jour = office and raconte or t, humeur = amebots.humeur.phrase(bot, true),
		travaux = travaux_dits(c),
		souvenirs = depuis(amebots.esprit.memoire.liste(bot), c.depuis),
		lecons = depuis(amebots.carnet.lire(bot).lecons, c.depuis) }
	c.suivant, c.depuis, c.travaux = n + 1, t, {}
	c.pages[#c.pages + 1] = { n = n, t = t }
	if office then c.dernier = nom_periode end
	purger(bot, c)
	garder(cle(bot, n), p)
	garder(cle(bot), c)
	amebots.oeil.portrait(bot, function(png, raison)
		if not png then
			return core.log("warning", ("[amebots] journal du soir de %s : pas d'image (%s)"):format(bot, tostring(raison)))
		end
		amebots.stockage:set_string(cle(bot, n) .. ":img", core.encode_base64(png))
		completer(bot, n, { image = true })
	end)
	if office and a_l_heure(t) then amebots.sommeil.coucher(bot) end -- le portrait est déjà pris
	raconter(bot, n)
	core.log("action", ("[amebots] journal du soir de %s : page %d"):format(bot, n))
	M.change(bot, n)
	return n
end

-- Une page sans attendre le soir. Renvoie faux s'il n'est pas là.
function M.demander(bot)
	if not amebots.presence.entite.objet(bot) then return false end
	demandes[#demandes + 1] = bot
	return true
end

-- Ce bot est-il prêt à écrire ? Sinon il s'y prépare. Au retour d'un redémarrage, on écrit tout de suite.
local function pret(bot, jour, t)
	if not a_l_heure(t) then return true end
	local p = preparatifs[bot]
	if not p or p.periode ~= jour then
		p = { periode = jour, t = t }
		preparatifs[bot] = p
		amebots.sommeil.preparer(bot, function() p.pret = true end)
	end
	return p.pret or t - p.t > PREPARATIFS_MAX
end

-- Un récit qui n'est jamais venu : redemandé, un bot par minute. Les faits et l'image sont déjà gardés.
local function reprendre(t)
	if t < prochaine_reprise then return end
	prochaine_reprise = t + 60
	for _, f in ipairs(amebots.fiches.liste) do
		local pages = M.lire(f.nom).pages
		local p = #pages > 0 and not M.ecrit[f.nom] and M.page(f.nom, pages[#pages].n)
		if p and not p.texte and (p.essais or 0) < ESSAIS_MAX and t - (p.essai_t or 0) >= RESSAI
				and amebots.etat.actif(amebots.e, f.nom) then
			return raconter(f.nom, p.n)
		end
	end
end

-- Chaque seconde (boucle.lua) : un bot à la fois, quand aucune photo n'est en cours ; les demandes d'abord. Serveur
-- éteint à l'heure dite : la page s'écrit à son retour.
function M.pas()
	if #amebots.oeil.travaux > 0 then return end
	if demandes[1] then return M.clore(table.remove(demandes, 1)) end
	if amebots.cfg.soir_heure < 0 then return end
	local jour = periode(os.time())
	for _, f in ipairs(amebots.fiches.liste) do
		if (amebots.e.bots[f.nom] or {}).present and faite[f.nom] ~= jour then
			local c = M.lire(f.nom)
			if not c.dernier then -- il vient d'arriver : sa première journée commence
				c.dernier = jour
				garder(cle(f.nom), c)
			end
			if c.dernier == jour or pret(f.nom, jour, os.time()) and M.clore(f.nom, true) then
				faite[f.nom] = jour
				return
			end
		end
	end
	reprendre(os.time())
end

return M
