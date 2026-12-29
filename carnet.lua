-- Carnet d'un bot (docs/SPEC.md §4.4, §7.4, jalon J8) : ses projets (trois actifs au plus, une étape après l'autre),
-- ses envies (trois : SPEC §7.9), ce dont il aimerait parler (cinq sujets : §6.7) et les leçons qu'il a tirées de son
-- travail (trente). Les projets naissent d'une rêverie (esprit/vie.lua) ou de l'outil `projet`, les leçons d'un bilan,
-- les sujets des deux ; l'administratrice lit et efface
-- (/amebots carnet). Le carnet de conceptions d'Archi est à part (outils/conception.lua). Mod storage « vie:<bot> ».
local M = {}
local S = core.get_translator("amebots")

local ACTIFS_MAX, FINIS_MAX, LECONS_MAX = 3, 10, 30
local OUBLI = 3 * 86400 -- projet auquel il n'a pas touché depuis trois jours : laissé de côté
M.ETAPES_MAX, M.ETAPE_MAX, M.SUJET_MAX = 6, 80, 120

-- Texte du modèle gardé pour plus tard ou montré à d'autres : sans crochets, pour qu'il ne puisse pas imiter une marque
-- d'autorité ([ADMIN]) dans un prompt.
function M.propre(s, max)
	return amebots.esprit.decision.nettoyer((tostring(s or ""):gsub("[%[%]<>]", "")), max)
end

function M.lire(bot)
	local c = amebots.aides.lire("vie:" .. bot) or {}
	c.suivant, c.projets, c.lecons, c.envies = c.suivant or 1, c.projets or {}, c.lecons or {}, c.envies or {}
	c.sujets, c.methodes = c.sujets or {}, c.methodes or {}
	c.travaux = c.travaux or 0 -- actions réussies depuis toujours : une étape ne se coche pas sans rien faire
	return c
end

function M.ecrire(bot, c) amebots.aides.ecrire("vie:" .. bot, c) end

-- Projets -------------------------------------------------------------------------------------------------------------
-- etat : « actif », « attente » (validation de la Reine), « fini », « abandonne ».
local function vivant(p) return p.etat == "actif" or p.etat == "attente" end

function M.vivants(c, t)
	local l = {}
	for _, p in ipairs(c.projets) do
		if vivant(p) and t - p.maj > OUBLI then p.etat = "abandonne" end
		if vivant(p) then l[#l + 1] = p end
	end
	return l
end

local function elaguer(c)
	local finis = 0
	for i = #c.projets, 1, -1 do
		if not vivant(c.projets[i]) then
			finis = finis + 1
			if finis > FINIS_MAX then table.remove(c.projets, i) end
		end
	end
end

-- p : { nom, but, lieu, cote, avec, etapes }. Renvoie le projet, ou nil, raison.
function M.ajouter(bot, p)
	local c, t = M.lire(bot), os.time()
	local nom = M.propre(p.nom, 40)
	if nom == "" then return nil, S("il faut un nom à ce projet") end
	local l = M.vivants(c, t)
	for _, x in ipairs(l) do
		if amebots.normaliser(x.nom) == amebots.normaliser(nom) then return nil, S("tu as déjà ce projet") end
	end
	if #l >= ACTIFS_MAX then return nil, S("déjà @1 projets en cours : finis-en un, ou abandonne-le", ACTIFS_MAX) end
	local etapes = {}
	for _, e in ipairs(p.etapes or {}) do
		e = M.propre(e, M.ETAPE_MAX)
		if e ~= "" and #etapes < M.ETAPES_MAX then etapes[#etapes + 1] = e end
	end
	if #etapes == 0 then return nil, S("il faut au moins une étape") end
	local x = { id = c.suivant, nom = nom, but = M.propre(p.but, 160), etapes = etapes, fait = 0, etat = "actif", cree = t,
		maj = t, depuis = c.travaux, lieu = type(p.lieu) == "string" and M.propre(p.lieu, 40) or nil, avec = p.avec }
	-- grand projet : la Reine d'abord (SPEC §9.6)
	if (p.cote or 0) > amebots.zones.TYPES.chantier.cote then
		local id, err = amebots.validations.demander(bot, "projet : " .. nom, ("%s (%d blocs de côté)"):format(x.but,
			p.cote), x.lieu)
		if not id then return nil, err end
		x.etat, x.validation = "attente", id
	end
	c.suivant = c.suivant + 1
	c.projets[#c.projets + 1] = x
	elaguer(c)
	M.ecrire(bot, c)
	core.log("action", ("[amebots] %s : projet n° %d (%d étapes%s)"):format(bot, x.id, #etapes,
		x.etat == "attente" and ", validation demandée" or ""))
	return x
end

-- Projet désigné par son nom (ou un morceau), ou le seul en cours.
local function trouver(c, nom)
	local l, q = M.vivants(c, os.time()), amebots.normaliser(nom or "")
	if q == "" then return #l == 1 and l[1] or nil end
	for _, p in ipairs(l) do if amebots.normaliser(p.nom) == q then return p end end
	for _, p in ipairs(l) do if amebots.normaliser(p.nom):find(q, 1, true) then return p end end
end

function M.prochaine_etape(p) return p.etapes[p.fait + 1] end

-- L'étape en cours est faite. Renvoie le projet (fini avec sa dernière étape), ou nil, raison. Sans travail depuis la
-- précédente, un premier refus ; s'il le redit, il est cru : elle pouvait être vraie d'avance (« aller à la base »,
-- quand il y est ; vrai AI Horde, 2026-12-29 : Sillon y a passé sept minutes).
function M.avancer(bot, nom)
	local c = M.lire(bot)
	local p = trouver(c, nom)
	if not p then return nil, S("lequel ? tu n'as pas de projet de ce nom en cours") end
	if p.etat == "attente" then return nil, S("la Reine n'a pas encore donné son accord : fais autre chose") end
	if c.travaux <= p.depuis and not p.insiste then
		p.insiste = true
		M.ecrire(bot, c)
		return nil, S("tu n'as encore rien fait pour cette étape : @1 ; si c'était déjà vrai avant, redis-le et elle passe",
			M.prochaine_etape(p) or "?")
	end
	p.fait, p.depuis, p.maj, p.insiste = p.fait + 1, c.travaux, os.time(), nil
	if p.fait >= #p.etapes then p.etat = "fini" end
	M.ecrire(bot, c)
	core.log("action", ("[amebots] %s : projet n° %d, étape %d/%d%s"):format(bot, p.id, p.fait, #p.etapes,
		p.etat == "fini" and " (fini)" or ""))
	if p.etat == "fini" then
		amebots.humeur.evenement(bot, "projet_fini", p.nom)
		amebots.esprit.memoire.ajouter(bot, ("J'ai mené à bout mon projet « %s »."):format(p.nom))
	end
	return p
end

function M.abandonner(bot, nom)
	local c = M.lire(bot)
	local p = trouver(c, nom)
	if not p then return nil, S("lequel ? tu n'as pas de projet de ce nom en cours") end
	p.etat, p.maj = "abandonne", os.time()
	M.ecrire(bot, c)
	return p
end

-- Une action vient de réussir (esprit.lua) : de quoi cocher une étape.
function M.travail_fait(bot)
	local c = M.lire(bot)
	c.travaux = c.travaux + 1
	M.ecrire(bot, c)
end

-- La Reine a décidé d'une demande de validation : si c'était un projet, il démarre ou s'arrête là.
function M.validation(bot, id, ok)
	local c = M.lire(bot)
	for _, p in ipairs(c.projets) do
		if p.etat == "attente" and p.validation == id then
			p.etat, p.maj = ok and "actif" or "abandonne", os.time()
			M.ecrire(bot, c)
			return p
		end
	end
end

local function ligne(p)
	if p.etat == "attente" then return ("« %s » : attend l'accord de la Reine"):format(p.nom) end
	return ("« %s »%s : étape %d/%d : %s"):format(p.nom, p.but ~= "" and (" (" .. p.but .. ")") or "", p.fait + 1,
		#p.etapes, M.prochaine_etape(p) or "?")
end

-- Ses projets en cours, puis ceux d'un collègue qui compte sur lui.
function M.lignes(bot)
	local t, maintenant = {}, os.time()
	for _, p in ipairs(M.vivants(M.lire(bot), maintenant)) do t[#t + 1] = ligne(p) end
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot then
			for _, p in ipairs(M.vivants(M.lire(f.nom), maintenant)) do
				if p.avec == bot and p.etat == "actif" then
					t[#t + 1] = ("%s voudrait ton aide pour %s"):format(f.surnom, ligne(p))
				end
			end
		end
	end
	return t
end

-- Savoir-faire -------------------------------------------------------------------------------------------------------
-- Certains outils ne se comprennent pas du premier coup (la tronçonneuse) : à force d'essayer, selon sa débrouillardise
-- et son caractère, ou parce qu'un collègue lui a montré. Su une fois, su pour toujours.
function M.sait(bot, objet) return (M.lire(bot).sait or {})[objet] == true end

function M.apprendre(bot, objet)
	local c = M.lire(bot)
	c.sait = c.sait or {}
	if c.sait[objet] then return end
	c.sait[objet] = true
	M.ecrire(bot, c)
	core.log("action", ("[amebots] %s sait se servir de %s"):format(bot, objet))
	amebots.esprit.memoire.ajouter(bot, ("Je sais me servir de : %s."):format(amebots.savoir().nom(objet)))
end

-- Essais qu'il lui faut : un pour le plus débrouillard, cinq pour le moins ; un de plus pour un peureux.
function M.essais_voulus(fiche)
	return 6 - (fiche.debrouillardise or 3) + (((fiche.temperament or {}).peur or 1) >= 1.3 and 1 or 0)
end

-- Il essaie un outil qu'il ne connaît pas. Renvoie vrai s'il a compris (il le sait alors), et le numéro de l'essai.
function M.essayer(bot, objet)
	if M.sait(bot, objet) then return true, 0 end
	local c = M.lire(bot)
	c.essais = c.essais or {}
	c.essais[objet] = (c.essais[objet] or 0) + 1
	local n = c.essais[objet]
	M.ecrire(bot, c)
	if n < M.essais_voulus(amebots.fiches.par_nom[bot]) then return false, n end
	M.apprendre(bot, objet)
	amebots.humeur.evenement(bot, "compris", amebots.savoir().nom(objet))
	return true, n
end

function M.savoirs(bot)
	local t = {}
	for objet in pairs(M.lire(bot).sait or {}) do t[#t + 1] = amebots.savoir().nom(objet) end
	table.sort(t)
	return t
end

-- Envies ------------------------------------------------------------------------------------------------------------
-- Ce qu'il aimerait avoir : { id, objet, n, raison, avait (ce qu'il en portait déjà), t, dite }. Les autres le voient,
-- et donnent s'ils en ont envie. Une envie passe avec le temps, ou quand il a ce qu'il voulait.
local ENVIES_MAX = 3

local function reste(bot, e) return e.n - math.max(0, amebots.actions.inventaire.porte(bot, e.objet) - e.avait) end

local function envies(bot, c)
	local l, t = {}, os.time()
	for _, e in ipairs(c.envies) do
		if t - e.t <= OUBLI and reste(bot, e) > 0 then l[#l + 1] = e end
	end
	return l
end

function M.envies(bot) return envies(bot, M.lire(bot)) end

-- La même envie, dite à nouveau, remplace la précédente ; à la quatrième, la plus ancienne passe.
function M.envier(bot, objet, n, raison)
	local c = M.lire(bot)
	local l = {}
	for _, e in ipairs(envies(bot, c)) do if e.objet ~= objet then l[#l + 1] = e end end
	l[#l + 1] = { id = c.suivant, objet = objet, n = n, raison = M.propre(raison, 100), t = os.time(),
		avait = amebots.actions.inventaire.porte(bot, objet) }
	c.suivant = c.suivant + 1
	while #l > ENVIES_MAX do table.remove(l, 1) end
	c.envies = l
	M.ecrire(bot, c)
end

function M.envie_de(bot, objet)
	for _, e in ipairs(M.envies(bot)) do if e.objet == objet then return e end end
end

-- Combien il peut en laisser : ni les fournitures d'Archi, ni ce qu'il a promis de livrer.
function M.a_donner(bot, objet)
	local inv = amebots.actions.inventaire
	if inv.est_fourniture(bot, objet) then return 0 end
	return math.max(0, inv.porte(bot, objet) - amebots.collab.engage(bot, objet))
end

-- Un collègue présent qui a ce dont ce bot a envie, et l'envie ; celles qu'il n'a pas encore dites en causerie.
function M.envie_a_dire(bot)
	for _, e in ipairs(M.envies(bot)) do
		if not e.dite then
			for _, f in ipairs(amebots.fiches.liste) do
				if f.nom ~= bot and amebots.presence.entite.objet(f.nom) and M.a_donner(f.nom, e.objet) > 0 then
					return e, f.nom
				end
			end
		end
	end
end

function M.envie_dite(bot, id)
	local c = M.lire(bot)
	for _, e in ipairs(c.envies) do if e.id == id then e.dite = true end end
	M.ecrire(bot, c)
end

local function envie_en_clair(bot, e)
	return ("%d × %s%s"):format(reste(bot, e), amebots.savoir and amebots.savoir().nom(e.objet) or e.objet,
		e.raison ~= "" and (" (" .. e.raison .. ")") or "")
end

function M.envies_lignes(bot)
	local t = {}
	for i, e in ipairs(M.envies(bot)) do t[i] = envie_en_clair(bot, e) end
	return t
end

-- Ce que les autres aimeraient et que ce bot a dans son sac (quatre au plus).
function M.envies_des_autres(bot)
	local t = {}
	for _, f in ipairs(amebots.fiches.liste) do
		if f.nom ~= bot and amebots.presence.entite.objet(f.nom) then
			for _, e in ipairs(M.envies(f.nom)) do
				local n = M.a_donner(bot, e.objet)
				if n > 0 and #t < 4 then
					t[#t + 1] = ("%s aimerait %s ; tu en as %d"):format(f.surnom, envie_en_clair(f.nom, e), n)
				end
			end
		end
	end
	return t
end

-- Leçons --------------------------------------------------------------------------------------------------------------
local function mots(texte)
	local t, n = {}, 0
	for m in amebots.normaliser(texte):gmatch("%w+") do
		if #m >= 4 and not t[m] then t[m], n = true, n + 1 end
	end
	return t, n
end

-- Deux leçons disent-elles la même chose ? (les trois quarts des mots de la plus courte)
function M.semblables(a, b)
	local ma, na = mots(a)
	local mb, nb = mots(b)
	local communs = 0
	for m in pairs(ma) do if mb[m] then communs = communs + 1 end end
	return math.min(na, nb) > 0 and communs / math.min(na, nb) >= 0.75
end

-- Garde une leçon ; une leçon déjà connue est remplacée par sa nouvelle version. Renvoie son numéro, ou nil (vide).
function M.retenir(bot, texte)
	texte = M.propre(texte, 160)
	if texte == "" then return nil end
	local c = M.lire(bot)
	for i = #c.lecons, 1, -1 do
		if M.semblables(c.lecons[i].texte, texte) then table.remove(c.lecons, i) end
	end
	local id = c.suivant
	c.suivant = id + 1
	c.lecons[#c.lecons + 1] = { id = id, t = os.time(), texte = texte, importance = 1 }
	while #c.lecons > LECONS_MAX do table.remove(c.lecons, 1) end
	M.ecrire(bot, c)
	core.log("action", ("[amebots] %s : une leçon de plus à son carnet (%d)"):format(bot, #c.lecons))
	return id
end

function M.lecons(bot) return M.lire(bot).lecons end

-- Sujets de conversation ---------------------------------------------------------------------------------------------
-- Ce dont il aimerait parler, inventé par lui pendant une rêverie ou un bilan (esprit/vie.lua) : { id, texte }. Chacun
-- ne sert qu'une fois (causerie.lua) ; au sixième, le plus ancien passe.
local SUJETS_MAX = 5

function M.sujets(bot)
	local t = {}
	for i, s in ipairs(M.lire(bot).sujets) do t[i] = s.texte end
	return t
end

-- Renvoie vrai si le sujet est gardé : ni vide, ni déjà en tête.
function M.penser_a(bot, texte)
	texte = M.propre(texte, M.SUJET_MAX):gsub("[%s%.]+$", "")
	for _, f in ipairs(amebots.fiches.liste) do -- « @ Inge » : il a déjà choisi qui
		texte = texte:gsub("@%s+" .. f.surnom, f.surnom)
	end
	if texte == "" then return false end
	local c = M.lire(bot)
	for _, s in ipairs(c.sujets) do if s.texte == texte or M.semblables(s.texte, texte) then return false end end
	c.sujets[#c.sujets + 1] = { id = c.suivant, texte = texte }
	c.suivant = c.suivant + 1
	while #c.sujets > SUJETS_MAX do table.remove(c.sujets, 1) end
	M.ecrire(bot, c)
	return true
end

function M.sujet_dit(bot, texte)
	local c = M.lire(bot)
	for i, s in ipairs(c.sujets) do
		if s.texte == texte then
			table.remove(c.sujets, i)
			return M.ecrire(bot, c)
		end
	end
end

-- Méthodes ------------------------------------------------------------------------------------------------------------
-- Comment il s'y prend, écrit par lui après un travail réussi (bilan, esprit/vie.lua ; idée d'Hermes Agent,
-- administratrice, 2026-12-28) : { id, pour, etapes = { … }, t, versions }. Il la relit quand elle peut servir, et la
-- réécrit s'il trouve mieux. Des mots à lui, pas du code : c'est toujours lui qui décide de chaque action.
local METHODES_MAX, ETAPES_METHODE = 8, 6

-- pour : à quoi elle sert ; nouvelle : faux, seulement améliorer une méthode qu'il a déjà (il vient d'échouer). Renvoie
-- son numéro, ou nil.
function M.retenir_methode(bot, pour, etapes, nouvelle)
	pour = M.propre(pour, 60):gsub("[%s%.:]+$", "")
	local propres = {}
	for _, e in ipairs(etapes or {}) do
		e = M.propre(e, M.ETAPE_MAX):gsub("^%d+[%.%)]%s*", ""):gsub("[%s%.;]+$", "")
		if e ~= "" and #propres < ETAPES_METHODE then propres[#propres + 1] = e end
	end
	if pour == "" or #propres < 2 then return nil end
	local c = M.lire(bot)
	local ancienne
	for i, m in ipairs(c.methodes) do
		if amebots.normaliser(m.pour) == amebots.normaliser(pour) or M.semblables(m.pour, pour) then ancienne = i end
	end
	if not ancienne and not nouvelle then return nil end
	local m = ancienne and table.remove(c.methodes, ancienne) or { id = c.suivant, versions = 0 }
	if not ancienne then c.suivant = c.suivant + 1 end
	m.pour, m.etapes, m.t, m.versions = pour, propres, os.time(), m.versions + 1
	c.methodes[#c.methodes + 1] = m
	while #c.methodes > METHODES_MAX do table.remove(c.methodes, 1) end
	M.ecrire(bot, c)
	core.log("action", ("[amebots] %s : une méthode %s à son carnet (%d étapes)"):format(bot,
		ancienne and "améliorée" or "de plus", #propres))
	return m.id
end

local function methode_en_clair(m)
	local t = {}
	for i, e in ipairs(m.etapes) do t[i] = i .. ". " .. e end
	return m.pour .. " : " .. table.concat(t, " ")
end

function M.methodes(bot)
	local t = {}
	for i, m in ipairs(M.lire(bot).methodes) do t[i] = { t = m.t, texte = methode_en_clair(m) } end
	return t
end

-- Les deux qui servent ici, d'après ce à quoi elles servent (pas leurs étapes : « descendre » est partout).
function M.methodes_utiles(bot, evenement)
	local buts, clair = {}, {}
	for i, m in ipairs(M.lire(bot).methodes) do
		buts[i], clair[m.pour] = { t = m.t, texte = m.pour, importance = 1 }, methode_en_clair(m)
	end
	local t = amebots.esprit.memoire.selectionner(buts, evenement, os.time(), 2, true)
	for i, pour in ipairs(t) do t[i] = clair[pour] end
	return t
end

-- Administratrice --------------------------------------------------------------------------------------------------
local ETATS = { actif = "en cours", attente = "attend ton accord", fini = "fini", abandonne = "abandonné" }

function M.registre(bot)
	local c, t = M.lire(bot), {}
	M.vivants(c, os.time())
	for _, p in ipairs(c.projets) do
		t[#t + 1] = ("P%d projet « %s » : %s (%d/%d) — %s"):format(p.id, p.nom, ETATS[p.etat], p.fait, #p.etapes, p.but)
	end
	local su = M.savoirs(bot)
	if #su > 0 then t[#t + 1] = "sait se servir de : " .. table.concat(su, ", ") end
	for _, e in ipairs(envies(bot, c)) do t[#t + 1] = ("E%d envie : %s"):format(e.id, envie_en_clair(bot, e)) end
	for _, s in ipairs(c.sujets) do t[#t + 1] = ("S%d aimerait parler de : %s"):format(s.id, s.texte) end
	for _, m in ipairs(c.methodes) do
		t[#t + 1] = ("M%d méthode%s : %s"):format(m.id, m.versions > 1 and (" (version %d)"):format(m.versions) or "",
			methode_en_clair(m))
	end
	for _, l in ipairs(c.lecons) do t[#t + 1] = ("L%d leçon : %s"):format(l.id, l.texte) end
	return t
end

-- Efface « P3 » (projet), « E5 » (envie), « S6 » (sujet), « M8 » (méthode) ou « L7 »
-- (leçon). Renvoie vrai si c'est fait.
function M.effacer(bot, sorte, id)
	local c = M.lire(bot)
	local liste = sorte == "p" and c.projets or sorte == "l" and c.lecons or sorte == "e" and c.envies
		or sorte == "s" and c.sujets or sorte == "m" and c.methodes or {}
	for i, x in ipairs(liste) do
		if x.id == id then
			table.remove(liste, i)
			M.ecrire(bot, c)
			return true
		end
	end
	return false
end

return M
