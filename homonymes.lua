-- Un joueur arrive sous le prénom d'un bot (« Archi », « Pioche_59 »…). Rien n'est interdit : ils réagissent
-- (administratrice, 2026-12-29 : « ils pourraient réagir justement à ça », « voire le groupe ! » ; docs/SPEC.md §6.9).
-- Le premier concerné d'abord, puis ceux qui ont le plus fort lien avec lui, amis ou rivaux : une phrase chacun, avec
-- leurs mots, sans lâcher leur travail. Une fois par joueur et par jour. Le mod ne transmet que ce fait, jamais une
-- parole du joueur.
local M = {}
local COLLEGUES = 3                      -- au plus, après le premier concerné
local ATTENTE, ENTRE_DEUX = 8, 12        -- secondes : après l'arrivée, puis entre deux réactions

local function lettres(s) return (amebots.normaliser(s):gsub("[^%w]+", " "):trim()) end

-- Le bot dont ce joueur porte le prénom, et si c'est le même, au chiffre près ; ou nil. « chef » est un mot courant :
-- il faut « Chef », « le_chef », « LeChef12 », pas « chef_cuisinier ».
function M.qui(nom)
	local n = lettres(nom)
	local colle = n:gsub(" ", ""):gsub("%d+$", "")
	for _, f in ipairs(amebots.fiches.liste) do
		local prenom = lettres(f.surnom)
		local court = prenom:gsub("^le ", ""):gsub("^la ", "")
		if colle == prenom:gsub(" ", "") or colle == court then return f, true end
		if court == prenom then
			for mot in n:gmatch("%a+") do if mot == court then return f, false end end
		end
	end
end

local function peut_parler(f)
	return amebots.presence.entite.objet(f.nom) ~= nil and amebots.etat.actif(amebots.e, f.nom)
		and not amebots.sommeil.dort(f.nom)
end

-- Ce qui unit un collègue à lui, en bien ou en mal : la plus forte des deux.
local function lien(bot, autre)
	local fort = 0
	for _, s in ipairs(amebots.relations.SENTIMENTS) do
		fort = math.max(fort, amebots.relations.valeur(bot, autre, s.cle))
	end
	return fort
end

-- Les collègues présents les plus liés à ce bot (puis par nom : déterministe). Seulement ceux qui ont un modèle hors du
-- serveur : chez Ollama, chaque mot de plus prend des minutes à leur travail.
function M.collegues(f)
	local l = {}
	for _, x in ipairs(amebots.fiches.liste) do
		if x ~= f and peut_parler(x) and amebots.esprit.services.choisir(x.nom, 2) then
			l[#l + 1] = { fiche = x, lien = lien(x.nom, f.nom) }
		end
	end
	table.sort(l, function(a, b)
		if a.lien ~= b.lien then return a.lien > b.lien end
		return a.fiche.nom < b.fiche.nom
	end)
	while #l > COLLEGUES do table.remove(l) end
	return l
end

local REGLE = " Une seule phrase, dans le chat, pour tout le monde. Jamais méchant ni vexant pour ce joueur : c'est "
	.. "peut-être un enfant qui t'aime bien, et il a le droit de s'appeler ainsi."

local function reagir(bot, evenement, autre)
	amebots.esprit.declencher(bot, 2, evenement .. REGLE, { parole_seule = true, aparte = true, interlocuteur = autre })
end

-- Tout le monde y va de son mot. nom : le pseudo du joueur ; pareil : le prénom exact.
function M.fete(nom, f, pareil)
	local prenom, delai = amebots.aides.prenom(f), 0
	local ici = peut_parler(f)
	if ici then
		amebots.humeur.evenement(f.nom, "homonyme")
		amebots.esprit.memoire.ajouter(f.nom, "Un joueur se fait appeler comme moi.")
		reagir(f.nom, pareil and ("Un joueur vient d'arriver, et il porte TON prénom : « %s » ! Réagis à ta façon : fierté, "
			.. "amusement, panache, léger agacement…"):format(prenom) or ("Un joueur vient d'arriver, et ton prénom est dans "
			.. "son pseudo : « %s » ! Réagis à ta façon : fierté, amusement, panache…"):format(nom))
		delai = ENTRE_DEUX
	end
	for i, x in ipairs(M.collegues(f)) do
		core.after(delai + (i - 1) * ENTRE_DEUX, function()
			if not core.get_player_by_name(nom) or not peut_parler(x.fiche) then return end
			reagir(x.fiche.nom, ("Un joueur vient d'arriver avec le prénom de %s, %s collègue%s. Mets ton grain de sel : tu "
				.. "taquines %s, tu prends sa défense, tu fais semblant de t'y perdre… selon ce que vous êtes l'un pour "
				.. "l'autre, et sans répéter ce qui vient d'être dit."):format(prenom, f.genre == "féminin" and "ta" or "ton",
				ici and "" or ", qui n'est pas là", prenom), f.nom)
		end)
	end
end

function M.arrivee(nom)
	if not amebots.cfg.homonymes or amebots.fiches.par_nom[nom] or amebots.statut(nom) == "ADMIN" then return end
	local f, pareil = M.qui(nom)
	if not f then return end
	core.after(ATTENTE, function()
		if not core.get_player_by_name(nom) then return end
		local cle, jour = "homonyme:" .. nom, os.date("%Y-%m-%d")
		if (amebots.aides.lire(cle) or {}).jour == jour then return end
		amebots.aides.ecrire(cle, { jour = jour })
		core.log("action", ("[amebots] %s porte le prénom de %s"):format(nom, f.surnom))
		M.fete(nom, f, pareil)
	end)
end

core.register_on_joinplayer(function(joueur) M.arrivee(joueur:get_player_name()) end)

return M
