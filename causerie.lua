-- Causeries entre bots (docs/SPEC.md §6.7) : de temps en temps (amebots_causerie), un bot a envie de parler à un autre
-- et lui pose une question ; ils se relancent, puis le fil se clôt (amebots_max_echanges_entre_bots, dialogue.lua).
-- Tous ont droit à la parole : la prend celui qui en a le plus envie, selon ce qu'il ressent et ce dont il a besoin ;
-- le temps passé sans parler compte aussi, donc un bot calme finit toujours par avoir son tour.
-- Le Lua choisit QUI et SUR QUOI, d'après des faits (humeur, besoin, travail, souvenir) ; le modèle invente les mots.
-- Pendant une causerie, seule la parole compte (esprit.lua) : jamais d'action, donc jamais de travail interrompu.
-- Logique pure : l'heure et les candidats sont passés en arguments.
local M = {}

local JAMAIS = -1e9
local PEINE = 3600 -- qui ne va pas bien passe devant : comme si on ne lui avait pas parlé depuis une heure de plus
M.VIVE = 60        -- envie de parler (0 à 100 et plus) qui n'attend pas l'heure de la prochaine causerie
M.SUR_LE_COEUR = 30 -- envie de confier une nouvelle à un ami (relations.lua)
local SE_CONFIER = 45 -- à partir de là, il parle de ce qu'il ressent plutôt que d'autre chose

-- Sujets de fond, à tour de rôle (@ : surnom de l'autre), quand il n'a plus d'idée à lui (moi.sujets : inventées par le
-- modèle, carnet.lua). Tout public ; rien sur le monde réel.
M.SUJETS = {
	"ce que @ préfère dans son métier, et ce qui lui fait peur",
	"un projet à faire à deux, qui mêlerait vos deux métiers",
	"le travail ici et la Reine, à demi-mot, entre vous",
	"le coin du territoire que @ préfère",
	"un conseil dont tu aurais besoin pour ton travail",
	"ce que @ ferait d'un jour de repos",
	"une taquinerie amicale sur son métier, puis une vraie question",
	"ce que @ a appris depuis son arrivée ici",
}

function M.nouvelle() return { paires = {}, initie = {}, vus = {}, n = 0 } end

local function cle(a, b) return a < b and (a .. "|" .. b) or (b .. "|" .. a) end

-- Une question qu'un humain lui a posée, et qu'il a trouvée bizarre (administratrice, 2026-12-28 : « pourquoi ils n'en
-- débattraient pas ? ») : ils en débattent, avec leurs mots. etrange : { qui, texte }.
-- Chacun y trouve sa répartie (memoire.lua) pour la prochaine fois (« ils apprendraient la répartie »).
local REPLIQUE = " Champ « replique » : ce que tu répondras, toi, au prochain qui te posera cette question ; "
	.. "une phrase qui lui est adressée, drôle ou maligne, sans dire que tu es humain."
local function net(s)
	return (s:gsub("@", ""):gsub("«", ""):gsub("»", ""):trim())
end
function M.debat(etrange)
	return ("une question bizarre que %s t'a posée : « %s ». Raconte-la à @, dis ce que tu en penses, et débattez-en : "
		.. "que cherche-t-on à savoir, et que fallait-il répondre ?"):format(net(etrange.qui), net(etrange.texte))
end

-- Sujets possibles entre moi et l'autre : mon besoin ou ce que je ressens (le plus fort des deux), sinon ce qui se voit
-- de lui, sinon à tour de rôle ses faits et les nôtres.
-- force : émotion la plus forte (0 à 100) ; besoin : { texte, force } ; lien : ce qu'il y a entre eux.
function M.sujet(n, moi, autre, lien)
	local force, besoin = moi.humeur and moi.force or 0, moi.besoin
	if besoin and besoin.force >= force then
		return ("ce dont tu as besoin (%s) : dis-le, et demande à @ un coup de main ou un conseil"):format(
			(besoin.texte:gsub("@", "")))
	end
	if force >= SE_CONFIER and force >= (autre.force or 0) then
		return ("ce que tu ressens (tu es %s) : raconte à @ ce qui t'arrive, et demande-lui son avis"):format(moi.humeur)
	end
	if autre.humeur then return ("@ a l'air %s : demande-lui pourquoi"):format(autre.humeur) end
	if lien and n % 2 == 0 then return lien.texte end -- une fois sur deux, ce qu'il y a entre eux (relations.lua)
	local t = {}
	if autre.travail then t[#t + 1] = ("le travail de @ en ce moment (%s)"):format((autre.travail:gsub("_", " "))) end
	if moi.humeur then t[#t + 1] = ("ton humeur : tu es %s ; raconte, et demande-lui son avis"):format(moi.humeur) end
	if moi.souvenir then t[#t + 1] = ("ce souvenir à toi : « %s »"):format(moi.souvenir) end
	local siens = moi.sujets or {}
	for _, s in ipairs(#siens > 0 and siens or M.SUJETS) do t[#t + 1] = s end
	return t[(n - 1) % #t + 1]
end

-- Cancaner pendant une pause (SPEC §4.6) : un absent de la conversation, d'après des faits (son humeur, son travail).
-- Chacun son tour d'être le sujet. nil si personne n'a rien fait de notable.
function M.cancan(c, candidats, moi, autre)
	local t = {}
	for _, x in ipairs(candidats) do
		if x.nom ~= moi.nom and x.nom ~= autre.nom and (x.humeur or x.travail) then t[#t + 1] = x end
	end
	if #t == 0 then return nil end
	c.cancans = (c.cancans or 0) + 1
	local x = t[(c.cancans - 1) % #t + 1]
	local faits = {}
	if x.travail then faits[#faits + 1] = "son dernier travail : " .. x.travail:gsub("_", " ") end
	if x.humeur then faits[#faits + 1] = "il paraît " .. x.humeur end
	return ("cancaner un peu sur %s (%s) : un petit potin amical et drôle, jamais méchant, sans rien inventer de grave")
		:format(x.surnom, (table.concat(faits, " ; "):gsub("@", "")))
end

-- Envie de parler : ce qu'il ressent, ce dont il a besoin, ce qu'il a sur le cœur.
function M.envie(x)
	return (x.etrange and M.VIVE or 0) + (x.humeur and x.force or 0) + (x.besoin and x.besoin.force or 0)
		+ (x.sur_le_coeur and M.SUR_LE_COEUR or 0)
end

-- Qui parle à qui. candidats (ordre fixe) : { nom, surnom, libre = peut prendre la parole, peine = ne va pas bien,
-- humeur, force, besoin = { texte, force, vers = nom de qui peut l'aider }, travail, souvenir, lien = fonction(nom de
-- l'autre) -> { force, texte, taquin } ou nil, etrange = question bizarre reçue (debat) ou nil,
-- confidence = fonction(nom) -> { texte, sur } ou nil, sur_le_coeur }.
-- Commence : celui qui en a le plus envie, un point de plus par minute sans avoir engagé de causerie. Il va vers celui
-- qui peut l'aider, puis vers l'ami à qui se confier, sinon vers celui à qui il a parlé il y a le plus longtemps (le
-- suivant de la liste à égalité) ; un lien fort, ami ou rival, vaut jusqu'à 50 minutes d'avance.
-- seuil (facultatif) : seulement si son envie l'atteint. Renvoie { de, a, evenement, taquin, sur } ou nil
-- (sur : de qui parle la confidence ; idee : le sujet, tel qu'il était dans sa liste).
-- o (facultatif), une pause : { qui = celui qui parle, a_table = ils mangent ensemble, parmi = à qui il peut parler }.
function M.lancer(c, candidats, t, seuil, o)
	o = o or {}
	local parmi = {}
	for _, nom in ipairs(o.parmi or {}) do parmi[nom] = true end
	local rang, fort
	for i, x in ipairs(candidats) do
		c.vus[x.nom] = c.vus[x.nom] or t - 60 -- jamais parlé : une minute d'avance sur qui vient de le faire
		local envie = M.envie(x)
		local score = envie + (t - (c.initie[x.nom] or c.vus[x.nom])) / 60
		local peut = x.libre and envie >= (seuil or 0) and (not o.qui or o.qui == x.nom)
		if peut and (not rang or score > fort) then rang, fort = i, score end
	end
	if not rang or #candidats < 2 then return nil end
	local moi, autre, mieux = candidats[rang], nil, nil
	local function confidence(x) return moi.confidence and moi.confidence(x.nom) or nil end
	local function lien_avec(x) return moi.lien and moi.lien(x.nom) or nil end
	for k = 1, #candidats - 1 do
		local x = candidats[(rang + k - 1) % #candidats + 1]
		local quand = (c.paires[cle(moi.nom, x.nom)] or JAMAIS) - (x.peine and PEINE or 0)
			- (moi.besoin and moi.besoin.vers == x.nom and 2 * math.abs(JAMAIS) or 0)
			- (lien_avec(x) or { force = 0 }).force * 30
			- (confidence(x) and PEINE * 4 or 0)
		if (not o.parmi or parmi[x.nom]) and (not mieux or quand < mieux) then autre, mieux = x, quand end
	end
	if not autre then return nil end
	c.n = c.n + 1
	c.initie[moi.nom], c.paires[cle(moi.nom, autre.nom)] = t, t
	local lien = lien_avec(autre)
	local debat = moi.etrange and (moi.besoin and moi.besoin.force or 0) < M.VIVE and M.debat(moi.etrange) or nil
	local secret = not debat and not moi.besoin and confidence(autre) or nil -- un ami, une nouvelle : il la lui confie
	local potin = o.qui and not debat and not secret and not moi.besoin and M.cancan(c, candidats, moi, autre)
	local brut = debat or secret and secret.texte or potin or M.sujet(c.n, moi, autre, lien)
	local s = autre.surnom:gsub("%%", "%%%%")
	local sujet = brut:gsub("@", s)
	if s:find("^le ") then sujet = sujet:gsub("à " .. s, "au " .. s:sub(4)):gsub("de " .. s, "du " .. s:sub(4)) end
	local taquin = lien ~= nil and brut == lien.texte and lien.taquin == true
	return { de = moi.nom, a = autre.nom, idee = brut, taquin = taquin, sur = secret and secret.sur,
		debat = debat and net(moi.etrange.texte), -- la question, telle qu'elle sera retenue
		evenement = ("CAUSERIE : " .. (o.a_table and "c'est la pause, vous mangez ensemble au garde-manger ; "
			or o.qui and "c'est ta pause ; " or "") .. "tu as envie de parler un moment avec %s. Sujet : %s. "
		.. "Pose-lui une vraie question, courte, avec ta voix ; reste dans ce que tu sais. Seul « dire » compte "
		.. "(action : attendre)."):format(autre.surnom, sujet) .. (debat and REPLIQUE or "") }
end

-- Ajouté à la phrase reçue pendant une causerie. derniere : plus personne ne répondra après ; debat : la question
-- bizarre dont ils débattent, redite : l'autre ne la raconte pas toujours (vrai Ollama, 2026-12-28).
function M.suite(derniere, debat)
	local avis = debat and ("vous débattez de cette question qu'on a posée à l'un de vous : « %s » ; donne ton avis à "
		.. "toi, même s'il n'est pas le sien, "):format(debat) or ""
	return " — CAUSERIE : réponds-lui avec ta voix, " .. avis
		.. (derniere and "puis conclus d'un mot, sans poser de question."
		or "puis pose-lui une question à ton tour si tu en as envie.") .. " Seul « dire » compte (action : attendre)."
		.. (debat and REPLIQUE or "")
end

return M
