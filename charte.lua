-- La cheffe de chantier (docs/SPEC.md §7.10 ; demande de l'administratrice, 2026-12-24) : Archi donne le ton d'un
-- quartier, une « charte » : une ambiance à elle et quelques matériaux que tout le monde y partage (clôtures, lumières,
-- chemins, pied des murs, parfois les toits). Le Lua l'applique lui-même là où il choisit un matériau ; les bots la
-- lisent dans leur prompt ; Archi est prévenue de ce qui se bâtit chez elle et fait reprendre ce qui jure
-- (outils/cheffe.lua). Première moitié : logique pure (tableau `d`). Seconde moitié : mod storage, événements. La
-- charte ne donne aucun droit : zones, garde-fous et ordres de l'administratrice passent avant.
local M = {}
local CLE = "charte"
M.MAX = 8
M.RAYON_OFFICE = 64    -- quartier né de son premier bâtiment
local SUIVI_MAX = 24
local ACCORD_BAS = 5   -- sur 10 : en dessous, la cheffe est appelée

local ABORDS = { "base", "chemin", "cloture", "haie", "lumiere_ext" }
local function avec(...)
	local t = {}
	for _, r in ipairs(ABORDS) do t[#t + 1] = r end
	for _, r in ipairs({ ... }) do t[#t + 1] = r end
	return t
end
-- Ce qu'un quartier partage : le minimum (chaque maison garde son style), les toits aussi, ou presque tout.
M.PARTAGES = { abords = ABORDS, toits = avec("toit"), complet = avec("toit", "mur", "mur2", "accent", "poutre") }
-- Zones dont ce qu'on y bâtit se voit de dehors.
local VISIBLES = { chantier = true, atelier = true, ferme = true, telesiege = true, couloir = true }
local NOMS = { chantier = "un chantier", atelier = "un atelier", ferme = "une ferme", telesiege = "un télésiège",
	couloir = "une ligne de train" }

-- Logique pure --------------------------------------------------------------------------------------------------------
function M.nouveau() return { suivant = 1, liste = {}, suivi = {} } end

function M.dedans(c, pos) return math.max(math.abs(pos.x - c.x), math.abs(pos.z - c.z)) <= c.rayon end

-- La charte d'un endroit : la plus petite qui le couvre (un quartier dans un quartier), ou nil.
function M.trouver(d, pos)
	local mieux
	for _, c in ipairs(d.liste) do
		if M.dedans(c, pos) and (not mieux or c.rayon < mieux.rayon or c.rayon == mieux.rayon and c.id < mieux.id) then
			mieux = c
		end
	end
	return mieux
end

-- Matériaux partagés, tirés d'une palette.
function M.extraire(palette, partage)
	local t = {}
	for _, role in ipairs(M.PARTAGES[partage] or ABORDS) do t[role] = palette[role] or nil end
	return t
end

-- Garde une charte : la même (par son nom) est remplacée. Renvoie la charte, ou nil, raison.
function M.ajouter(d, c, normaliser)
	for i, x in ipairs(d.liste) do
		if normaliser(x.nom) == normaliser(c.nom) then
			c.id = x.id
			d.liste[i] = c
			return c
		end
	end
	if #d.liste >= M.MAX then
		return nil, ("déjà %d quartiers : reprends la charte de l'un d'eux (même nom)"):format(M.MAX)
	end
	c.id, d.suivant = d.suivant, d.suivant + 1
	d.liste[#d.liste + 1] = c
	return c
end

local MOTS = { { "cloture", "clôtures" }, { "lumiere_ext", "lumières" }, { "chemin", "chemins" },
	{ "base", "pied des murs" }, { "toit", "toits" }, { "mur", "murs" } }
function M.phrase(c, nom_de)
	local t = {}
	for _, m in ipairs(MOTS) do
		if c.materiaux[m[1]] then t[#t + 1] = m[2] .. " : " .. nom_de(c.materiaux[m[1]]) end
	end
	return ("« %s », ambiance %s ; %s%s"):format(c.nom, c.ambiance, table.concat(t, ", "),
		(c.intention or "") ~= "" and " ; " .. c.intention or "")
end

function M.est_cloture(nom, groupe)
	return groupe(nom, "fence") > 0 and not nom:find("rail", 1, true) and not nom:find("gate", 1, true)
end

-- Ce qui jure parmi des blocs posés : { { role, nom, n } … }, les plus nombreux d'abord. noms : { [nœud] = nombre }.
function M.ecarts(noms, materiaux, groupe)
	local t = {}
	for nom, n in pairs(noms) do
		local role = M.est_cloture(nom, groupe) and "cloture" or nom:find("post_light", 1, true) and "lumiere_ext"
		if role and materiaux[role] and materiaux[role] ~= nom then t[#t + 1] = { role = role, nom = nom, n = n } end
	end
	table.sort(t, function(a, b)
		if a.n ~= b.n then return a.n > b.n end
		return a.nom < b.nom
	end)
	return t
end

-- Dans le moteur ------------------------------------------------------------------------------------------------------
local d
local function donnees()
	if not d then
		local lu = amebots.stockage:get_string(CLE)
		d = lu ~= "" and core.parse_json(lu) or M.nouveau()
		d.liste, d.suivi = d.liste or {}, d.suivi or {} -- le moteur écrit une liste vide en null
	end
	return d
end
local function sauver() amebots.stockage:set_string(CLE, core.write_json(donnees())) end
local function nom_de(id) return amebots.savoir and amebots.savoir().nom(id) or id end
local function surnom(bot) return (amebots.fiches.par_nom[bot] or { surnom = bot }).surnom end

-- La cheffe de chantier : le bot dont la fiche a l'outil `diriger`. nil si elle n'est pas là, ou si c'est coupé.
function M.cheffe()
	if not amebots.cfg.charte then return nil end
	for _, f in ipairs(amebots.fiches.liste) do
		for _, o in ipairs(f.outils) do
			if o == "diriger" then
				return amebots.presence.entite.objet(f.nom) and amebots.etat.actif(amebots.e, f.nom) and f.nom or nil
			end
		end
	end
end

function M.ici(pos) return amebots.cfg.charte and M.trouver(donnees(), pos) or nil end
function M.liste() return donnees().liste end
function M.suivi() return donnees().suivi end

-- Le nœud que la charte veut ici pour ce rôle, ou nil.
function M.voulu(pos, role)
	local c = M.ici(pos)
	return c and c.materiaux[role] or nil
end
function M.dire(c) return M.phrase(c, nom_de) end

function M.poser(c)
	local ok, raison = M.ajouter(donnees(), c, amebots.normaliser)
	if not ok then return nil, raison end
	sauver()
	core.log("action", ("[amebots] charte %d « %s » (%s, rayon %d) en (%d, %d) par %s"):format(ok.id, ok.nom,
		ok.ambiance, ok.rayon, ok.x, ok.z, ok.bot))
	return ok
end

-- L'administratrice a le dernier mot (/amebots charte effacer).
function M.effacer(id)
	for i, c in ipairs(donnees().liste) do
		if c.id == id then
			table.remove(donnees().liste, i)
			sauver()
			return true
		end
	end
	return false
end

-- Le premier bâtiment d'un coin sans charte en donne le ton (abords seulement) ; Archi le change quand elle veut.
function M.d_office(bot, lieu, nom, ambiance, palette)
	if not amebots.cfg.charte or M.cheffe() ~= bot or M.ici(lieu) or #donnees().liste >= M.MAX then return nil end
	return M.poser({ nom = ("Quartier %s"):format(nom), x = lieu.x, z = lieu.z, rayon = M.RAYON_OFFICE,
		ambiance = ambiance, partage = "abords", materiaux = M.extraire(palette, "abords"), intention = "", bot = bot,
		t = os.time(), d_office = true })
end

-- Un collègue ouvre une zone dans un quartier (zones.lua) : Archi le sait avant le premier bloc.
function M.installe(z)
	if not VISIBLES[z.type] or not amebots.fiches.par_nom[z.ouverte_par] then return end
	local centre = { x = math.floor((z.p1.x + z.p2.x) / 2), y = z.p1.y, z = math.floor((z.p1.z + z.p2.z) / 2) }
	local c, cheffe = M.ici(centre), M.cheffe()
	if not c or not cheffe or cheffe == z.bot then return end
	amebots.esprit.declencher(cheffe, 3, ("CHANTIER : %s ouvre %s dans ton quartier « %s », autour de %s (%d × %d). "
		.. "Si ça va, laisse faire ; sinon, diriger."):format(surnom(z.bot), NOMS[z.type], c.nom,
		core.pos_to_string(centre), z.p2.x - z.p1.x + 1, z.p2.z - z.p1.z + 1))
end

-- Ce que des bots ont posé entre a et b, compté par nœud.
function M.compter(a, b, garder)
	local noms = {}
	for k in pairs(amebots.annulation.poses_dans(a, b)) do
		local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
		local p = { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
		local n = core.get_node_or_nil(p)
		if n and (not garder or garder(p)) then noms[n.name] = (noms[n.name] or 0) + 1 end
	end
	return noms
end

function M.dire_ecarts(liste, materiaux)
	local t = {}
	for i = 1, math.min(3, #liste) do
		t[i] = ("%d × %s au lieu de %s"):format(liste[i].n, nom_de(liste[i].nom), nom_de(materiaux[liste[i].role]))
	end
	return #t > 0 and table.concat(t, ", ") or nil
end

-- Un ouvrage vient d'être fini par un collègue dans un quartier : noté au suivi ; s'il jure (ce que l'œil en dit, ou
-- les matériaux comptés), la cheffe est appelée. regard : esprit/oeil.lua, ou nil si personne ne voit.
function M.ouvrage(bot, quoi, a, b, regard)
	local centre = { x = math.floor((a.x + b.x) / 2), y = a.y + 1, z = math.floor((a.z + b.z) / 2) }
	local c, cheffe = M.ici(centre), M.cheffe()
	if not c or bot == c.bot or cheffe == bot then return end
	local jure = M.dire_ecarts(M.ecarts(M.compter(a, b), c.materiaux, core.get_item_group), c.materiaux)
	local accord = regard and (regard.accord or regard.note) or nil
	local suivi = donnees().suivi
	table.insert(suivi, { bot = bot, quoi = quoi, x = centre.x, y = centre.y, z = centre.z, accord = accord, jure = jure,
		t = os.time() })
	while #suivi > SUIVI_MAX do table.remove(suivi, 1) end
	sauver()
	if not cheffe or not jure and (not accord or accord > ACCORD_BAS) then return end
	local dit = {}
	if jure then dit[#dit + 1] = jure end
	if regard then dit[#dit + 1] = "vu : " .. amebots.oeil.dire(regard) end
	amebots.esprit.declencher(cheffe, 3, ("CHANTIER : %s a fini %s en %s, dans ton quartier « %s », et ça jure. %s. "
		.. "À toi de voir : diriger, ou laisse."):format(surnom(bot), quoi, core.pos_to_string(centre), c.nom,
		table.concat(dit, " ; ")))
end

-- Ligne d'état du prompt : la charte de l'endroit où il se trouve.
function M.etat(bot, pos)
	local c = M.ici(pos)
	if c then return ("Quartier %s."):format(M.dire(c)) end
	return amebots.cfg.charte and M.cheffe() == bot and "Pas de charte ici (donner_le_ton)." or nil
end

-- Pour /amebots charte.
function M.registre()
	local t = {}
	for _, c in ipairs(donnees().liste) do
		t[#t + 1] = ("%d %s — (%d, %d), rayon %d, par %s"):format(c.id, M.dire(c), c.x, c.z, c.rayon, surnom(c.bot))
	end
	return t
end

return M
