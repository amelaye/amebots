-- Causeries entre bots (docs/SPEC.md §6.7) : de temps en temps (amebots_causerie), un bot a envie de parler à un autre
-- et lui pose une question ; ils se relancent, puis le fil se clôt (amebots_max_echanges_entre_bots, dialogue.lua).
-- Le Lua choisit QUI et SUR QUOI, d'après des faits (humeur, travail, souvenir) ; le modèle invente la conversation.
-- Pendant une causerie, seule la parole compte (esprit.lua) : jamais d'action, donc jamais de travail interrompu.
-- Logique pure : l'heure et les candidats sont passés en arguments.
local M = {}

local JAMAIS = -1e9
local PEINE = 3600 -- qui ne va pas bien passe devant : comme si on ne lui avait pas parlé depuis une heure de plus

-- Sujets de fond, à tour de rôle (@ : surnom de l'autre). Tout public ; rien sur le monde réel.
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

function M.nouvelle() return { paires = {}, initie = {}, n = 0 } end

local function cle(a, b) return a < b and (a .. "|" .. b) or (b .. "|" .. a) end

-- Sujets possibles entre moi et l'autre : ce qui se voit de lui d'abord, sinon à tour de rôle ses faits et les nôtres.
function M.sujet(n, moi, autre)
	if autre.humeur then return ("@ a l'air %s : demande-lui pourquoi"):format(autre.humeur) end
	local t = {}
	if autre.travail then t[#t + 1] = ("le travail de @ en ce moment (%s)"):format((autre.travail:gsub("_", " "))) end
	if moi.humeur then t[#t + 1] = ("ton humeur : tu es %s ; raconte, et demande-lui son avis"):format(moi.humeur) end
	if moi.souvenir then t[#t + 1] = ("ce souvenir à toi : « %s »"):format(moi.souvenir) end
	for _, s in ipairs(M.SUJETS) do t[#t + 1] = s end
	return t[(n - 1) % #t + 1]
end

-- Qui parle à qui. candidats (ordre fixe) : { nom, surnom, libre = peut prendre la parole, peine = ne va pas bien,
-- humeur, travail, souvenir }. Commence : celui qui a lancé une causerie il y a le plus longtemps ; il va vers celui
-- à qui il a parlé il y a le plus longtemps (le suivant de la liste à égalité). Renvoie { de, a, evenement } ou nil.
function M.lancer(c, candidats, t)
	local rang
	for i, x in ipairs(candidats) do
		if x.libre and (not rang or (c.initie[x.nom] or JAMAIS) < (c.initie[candidats[rang].nom] or JAMAIS)) then
			rang = i
		end
	end
	if not rang or #candidats < 2 then return nil end
	local moi, autre, mieux = candidats[rang], nil, nil
	for k = 1, #candidats - 1 do
		local x = candidats[(rang + k - 1) % #candidats + 1]
		local quand = (c.paires[cle(moi.nom, x.nom)] or JAMAIS) - (x.peine and PEINE or 0)
		if not mieux or quand < mieux then autre, mieux = x, quand end
	end
	c.n = c.n + 1
	c.initie[moi.nom], c.paires[cle(moi.nom, autre.nom)] = t, t
	local sujet = M.sujet(c.n, moi, autre):gsub("@", (autre.surnom:gsub("%%", "%%%%")))
	return { de = moi.nom, a = autre.nom, evenement = ("CAUSERIE : tu as envie de parler un moment avec %s. Sujet : %s. "
		.. "Pose-lui une vraie question, courte, avec ta voix ; reste dans ce que tu sais. Seul « dire » compte "
		.. "(action : attendre)."):format(autre.surnom, sujet) }
end

-- Ajouté à la phrase reçue pendant une causerie. derniere : plus personne ne répondra après.
function M.suite(derniere)
	return " — CAUSERIE : réponds-lui avec ta voix, " .. (derniere and "puis conclus d'un mot, sans poser de question."
		or "puis pose-lui une question à ton tour si tu en as envie.") .. " Seul « dire » compte (action : attendre)."
end

return M
