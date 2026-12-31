-- Conception générative d'Archi (docs/SPEC.md §4.4, docs/OUTILS.md §5.3 ; skill build-design) : concevoir_batiment,
-- construire_conception, creer_style, retenir_avis, et son carnet (conceptions et ambiances, bornées, en mod storage).
-- Le goût est à elle : les ambiances de palettes.lua ne sont que ses premiers livres. Celle d'un bâtiment réussi entre
-- dans son carnet ; ce que la Reine et les joueurs de confiance en disent la fait monter ou l'efface.
-- Le modèle invente le programme (appel génératif, esprit/generatif.lua), le Lua le valide contre le catalogue des
-- nœuds réels (plans/catalogue.lua), le compile (plans/conception.lua), le mesure, puis le construit comme un plan :
-- mêmes garde-fous, même chantier, même inspection. Les matériaux ne sont jamais pris hors du catalogue.
local mp = amebots.modpath
local catalogue = dofile(mp .. "/plans/catalogue.lua")
local conception = dofile(mp .. "/plans/conception.lua")
local mesures = dofile(mp .. "/plans/mesures.lua")
local palettes = dofile(mp .. "/palettes.lua")
local orienter = dofile(mp .. "/plans/orienter.lua")
local decision = dofile(mp .. "/esprit/decision.lua")
local communs = dofile(mp .. "/outils/communs.lua")

local M = {}
local CONCEPTIONS_MAX, STYLES_MAX = 20, 24 -- carnet borné : les moins bien notées partent d'abord

local texte = amebots.aides.texte

-- Construction ----------------------------------------------------------------------------------------------------
local construction -- outils/construction.lua (pour lancer un chantier), donné par M.init
local noter_regard

-- Liaison avec outils/construction.lua (qui ne peut pas charger ce module) : styles du carnet et conceptions pour
-- construire_plan, construire_formes et inspecter_chantier.
function M.init(c)
	construction = c
	c.palette_carnet = function(bot, nom) return M.palette_style(bot, nom) end
	c.palette_ambiance = function(bot, nom) return M.palette_de(bot, nom) end
	c.plan_conception = function(fiche) return M.plan_et_palette(fiche) end
	c.imposer = function(p, materiaux) return M.imposer(p, materiaux) end
end

local function existe(n) return construction.reel(n) end
local function scie(n) return construction.scie(n) end

-- Tout ce que le serveur offre, classé une fois (le registre ne change plus après le chargement).
local index
local function tout()
	if index and #index.blocs > 0 then return index end
	local noms = {}
	for n in pairs(core.registered_nodes) do noms[#noms + 1] = n end
	local caches = amebots.cfg.mods_caches or {}
	index = catalogue.indexer(noms, function(n) return core.registered_nodes[n] end,
		function(n) return catalogue.a_des_formes(n, existe, scie) end,
		function(n) return amebots.garde.imposable(n) or caches[n:match("^([^:]+):") or ""] end)
	return index
end

-- Le catalogue d'un brief (les mêmes choix pour une même graine), et une liste de matériaux en clair : pour la ville.
function M.du_jour(brief, graine) return catalogue.choisir(tout(), brief, graine) end
function M.en_clair(noms)
	local l = {}
	for i, n in ipairs(noms) do
		local couleur = amebots.oeil.couleur(n)
		l[i] = ("%s (%s%s)"):format(n, construction.lisible(n), couleur and ", " .. couleur or "")
	end
	return table.concat(l, ", ")
end

-- Au démarrage du serveur : classer tout le registre prend près d'une seconde, jamais en pleine partie.
function M.prechauffer() tout() end

-- Carnet --------------------------------------------------------------------------------------------------------------
local function cle(bot) return "carnet:" .. bot end

function M.carnet(bot)
	local c = amebots.aides.lire(cle(bot)) or {}
	c.suivant, c.conceptions, c.styles = c.suivant or 1, c.conceptions or {}, c.styles or {}
	for nom, st in pairs(c.styles) do -- d'avant le 2026-12-24 : les matériaux seuls
		if not st.materiaux then c.styles[nom] = { materiaux = st, note = 10, bati = 0, t = 0 } end
	end
	return c
end

local function ecrire(bot, c) amebots.aides.ecrire(cle(bot), c) end

-- Pour /amebots carnet : conceptions et styles en clair, et effacer une conception.
function M.registre(bot)
	local c, t, ids, styles = M.carnet(bot), {}, {}, {}
	for _, v in pairs(c.conceptions) do ids[#ids + 1] = v end
	table.sort(ids, function(a, b) return a.id < b.id end)
	for _, v in ipairs(ids) do
		t[#t + 1] = ("C%d conception « %s » : %d × %d, note %d/20"):format(v.id, v.nom, v.largeur, v.profondeur, v.note or 0)
	end
	for n, st in pairs(c.styles) do styles[#styles + 1] = ("%s (%d/20, bâtie %d fois)"):format(n, st.note or 0, st.bati
		or 0) end
	table.sort(styles)
	if #styles > 0 then t[#t + 1] = "ambiances : " .. table.concat(styles, ", ") end
	return t
end

function M.effacer(bot, id)
	local c = M.carnet(bot)
	if not c.conceptions[tostring(id)] then return false end
	c.conceptions[tostring(id)] = nil
	ecrire(bot, c)
	return true
end

-- La moins bien notée (puis la plus ancienne) part quand le carnet est plein.
local function retirer_la_moindre(liste)
	local pire
	for k, v in pairs(liste) do
		if not pire or (v.note or 0) < (liste[pire].note or 0)
				or ((v.note or 0) == (liste[pire].note or 0) and (v.t or 0) < (liste[pire].t or 0)) then
			pire = k
		end
	end
	if pire then liste[pire] = nil end
end

local function compter(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Palette d'une ambiance : une des siennes, un livre de départ, ou « rustique » ; puis les matériaux donnés en plus.
local function palette_de(bot, ambiance, materiaux)
	local siens = ambiance and M.carnet(bot).styles[ambiance]
	local base = siens and siens.base or ambiance
	local p = palettes.STYLES[base or ""] and palettes.resoudre(base, existe, scie)
		or palettes.resoudre("rustique", existe, scie)
	if siens then p = conception.palette(siens.materiaux, p, existe, scie) end
	return conception.palette(materiaux, p, existe, scie)
end

-- La même palette, avec les matériaux de la charte du quartier (charte.lua) : leurs pentes et leurs dalles suivent.
function M.imposer(p, materiaux) return conception.palette(materiaux, p, existe, scie) end

-- Palette d'un programme là où il sera bâti.
local function palette_ici(bot, prog, lieu)
	local p = palette_de(bot, prog.ambiance, prog.materiaux)
	local c = lieu and amebots.charte and amebots.charte.ici(lieu)
	return c and M.imposer(p, c.materiaux) or p
end

-- Ses ambiances et les livres de départ, dans un ordre stable.
local function ambiances(bot)
	local vues, t = {}, palettes.noms()
	for _, n in ipairs(t) do vues[n] = true end
	local siennes = {}
	for n in pairs(M.carnet(bot).styles) do if not vues[n] then siennes[#siennes + 1] = n end end
	table.sort(siennes)
	for _, n in ipairs(siennes) do t[#t + 1] = n end
	return t, siennes
end

-- Ambiance d'un programme qui en invente une (nom_ambiance) : au carnet, avec la note de son premier bâtiment.
local function assimiler(cn, prog, note)
	local nom = decision.nettoyer(prog.nom_ambiance or "", 24)
	if nom == "" or not next(prog.materiaux or {}) or palettes.STYLES[nom] then return nil end
	local la = cn.styles[nom]
	if not la and compter(cn.styles) >= STYLES_MAX then retirer_la_moindre(cn.styles) end
	cn.styles[nom] = { base = palettes.STYLES[prog.ambiance or ""] and prog.ambiance or la and la.base,
		materiaux = prog.materiaux, note = la and math.floor((la.note + note) / 2) or note, bati = la and la.bati or 0,
		t = os.time() }
	return nom
end

-- Voyages (outils/voyage.lua) : bâtiments déjà étudiés, et ce qu'elle en a retenu
-- ----------------------------------------
local VUS_MAX = 40
function M.vus(bot)
	local t = {}
	for _, v in ipairs(M.carnet(bot).vus or {}) do t[v.cle] = v end
	return t
end

function M.noter_vu(bot, vu)
	local cn = M.carnet(bot)
	cn.vus = cn.vus or {}
	vu.vois, vu.t = decision.nettoyer(vu.vois or "", 160), os.time()
	table.insert(cn.vus, vu)
	while #cn.vus > VUS_MAX do table.remove(cn.vus, 1) end
	ecrire(bot, cn)
end

-- Une ambiance tirée d'un vrai bâtiment : ses matériaux, s'ils conviennent à leur rôle. Renvoie son nom, ou nil.
function M.apprendre(bot, lieu, materiaux)
	local par, propres, n = tout(), {}, 0
	for role, nom in pairs(materiaux) do
		for _, classe in ipairs(role == "accent" and { "blocs", "bois" } or { catalogue.ROLE_DE[role] }) do
			for _, x in ipairs(par[classe] or {}) do
				if x == nom and not propres[role] then propres[role], n = nom, n + 1 end
			end
		end
	end
	if not propres.mur or n < 3 then return nil end
	local cn = M.carnet(bot)
	for nom, st in pairs(cn.styles) do -- la même, déjà apprise ?
		if st.vu and st.materiaux.mur == propres.mur and st.materiaux.toit == propres.toit then return nom end
	end
	local k = 1
	while cn.styles[("%s %d"):format(lieu, k)] do k = k + 1 end
	local nom = ("%s %d"):format(lieu, k)
	if compter(cn.styles) >= STYLES_MAX then retirer_la_moindre(cn.styles) end
	cn.styles[nom] = { materiaux = propres, note = 12, bati = 0, t = os.time(), vu = true }
	ecrire(bot, cn)
	return nom
end

-- Note estimée sur 20 (avant toute construction) et remarques : ce que les mesures disent du plan compilé.
function M.estimer(plan, palette)
	local bati = {}
	for _, n in ipairs(plan.noeuds) do bati[n[1] .. "," .. n[2] .. "," .. n[3]] = palette[n[4]] or "air" end
	local m = mesures.mesurer(plan, palette, function(x, y, z)
		return bati[x .. "," .. y .. "," .. z] or (y < 0 and "default:dirt" or "air")
	end, function(n) return n == "air" and { buildable_to = true } or { walkable = true } end,
		construction.lisible)
	-- on part d'une boîte honnête ; le relief, les coupes et les ouvrages font monter, les défauts font descendre
	local surface, remarques = 0, {}
	for _, f in pairs(m.faces) do surface = surface + f.murs end
	local relief = surface > 0 and m.relief / surface or 0
	local coupees = m.coupes / math.max(1, m.total)
	local note = 9 + math.min(5, relief * 16) + math.min(6, coupees * 16)
	local function retenir(points, phrase) note = note - points; remarques[#remarques + 1] = phrase end
	if m.materiaux > mesures.MATERIAUX_MAX then retenir(2, "trop de matériaux") end
	if m.mur_plat > mesures.MUR_PLAT_MAX then retenir(3, ("mur plat sur %d blocs"):format(m.mur_plat)) end
	if relief < 0.12 and surface > 0 then retenir(1, "façades presque sans relief") end
	local aveugles = 0
	for _, f in pairs(m.faces) do if f.fenetres == 0 and f.murs > 0 then aveugles = aveugles + 1 end end
	if aveugles > 0 then retenir(math.min(4, 2 * aveugles), ("%d façade(s) sans fenêtre"):format(aveugles)) end
	if m.lumieres_ext == 0 then retenir(1, "pas de lumière dehors") end
	if m.abords.chemin + m.abords.plante == 0 then retenir(1, "pas d'abords") end
	return math.floor(math.max(0, math.min(20, note)) + 0.5), remarques
end

-- Outils --------------------------------------------------------------------------------------------------------------
local function lire_prompt()
	local f = io.open(mp .. "/bots/generatif/conception.md")
	if not f then return "" end
	local t = f:read("*a")
	f:close()
	return (t:gsub("^%-%-%-.-\n%-%-%-\n", "")) -- l'en-tête est pour les outils, pas pour le modèle
end
local PROMPT = lire_prompt()

-- Catalogue en clair pour le prompt : par rôle, l'identifiant et le nom en jeu.
local function catalogue_texte(c)
	local t = {}
	for _, classe in ipairs({ "blocs", "toits", "bois", "verres", "lumieres" }) do
		t[#t + 1] = ("%s : %s"):format(({ blocs = "base, mur, mur2, accent, sol", toits = "toit (il a ses pentes)",
			bois = "poutre, accent", verres = "verre", lumieres = "lumiere" })[classe], M.en_clair(c[classe]))
	end
	return table.concat(t, "\n")
end

-- Ce qu'on a dit de son travail, pour la conception suivante.
local function gouts(cn)
	local aime, non = {}, {}
	for _, v in pairs(cn.conceptions) do
		if v.avis and v.avis ~= "" then
			table.insert((v.aime and aime or non), ("« %s » : %s"):format(v.nom, v.avis))
		end
	end
	table.sort(aime)
	table.sort(non)
	local t = {}
	if #aime > 0 then t[#t + 1] = "On a aimé : " .. table.concat(aime, " ; ") end
	if #non > 0 then t[#t + 1] = "On n'a pas aimé : " .. table.concat(non, " ; ") end
	return #t > 0 and table.concat(t, "\n") or nil
end

-- Le dessin d'un plan, posé sur l'herbe, sous l'œil d'Archi. rappel(regard ou nil).
function M.regarder_plan(bot, plan, prog, rappel, palette)
	local noeuds, pris = {}, {}
	local places = orienter.compiler(plan, palette or palette_de(bot, prog.ambiance, prog.materiaux),
		{ x = 0, y = 0, z = 0 }, "sud")
	for _, n in ipairs(places or {}) do
		local nom = n.nom
		if not core.registered_nodes[nom] and core.registered_nodes[nom .. "_a"] then nom = nom .. "_a" end -- une porte
		noeuds[#noeuds + 1] = { n.pos.x, n.pos.y, n.pos.z, nom, n.param2 }
		if n.pos.y == -1 then pris[n.pos.x .. "," .. n.pos.z] = true end
	end
	for x = -2, plan.largeur + 1 do
		for z = -2, plan.profondeur + 1 do
			if not pris[x .. "," .. z] then noeuds[#noeuds + 1] = { x, -1, z, "default:dirt_with_grass", 0 } end
		end
	end
	amebots.oeil.regarder(bot, noeuds, { azimut = 38, hauteur = 24 }, ("« %s », %s"):format(prog.nom,
		prog.interieur or "un bâtiment"), rappel, true)
end

-- Un regard sur une conception : la moyenne de ce qu'on mesure et de ce qu'on voit, et l'ambiance suit.
function noter_regard(bot, id, r)
	local cn = M.carnet(bot)
	local c = cn.conceptions[tostring(id)]
	if not c then return end
	c.note = math.floor(((c.note or 10) + 2 * r.note) / 2 + 0.5)
	c.regard = r.reprendre and r.reprendre[1] or nil
	local st = cn.styles[c.programme.nom_ambiance or ""]
	if st then st.note = math.floor(((st.note or 10) + c.note) / 2 + 0.5) end
	ecrire(bot, cn)
end

-- Ce qu'il faut savoir pour bâtir sur une parcelle : la ville, le quartier, la parcelle, ses voisines déjà bâties.
function M.dans_la_ville(p, v)
	local q = v.quartiers[p.quartier]
	local t = { ("%s : %s"):format(v.nom, v.caractere),
		("Quartier %s%s"):format(q.nom, (q.ambiance or "") ~= "" and " : " .. q.ambiance or ""),
		"Ce que tu bâtis : " .. amebots.ville.decrire(p, v) .. " ; façade sud de ton programme = côté rue" }
	if (p.style or "") ~= "" and amebots.normaliser(p.style) ~= "nouveau" then t[#t + 1] = "Style voulu : " .. p.style end
	local voisines = {}
	for _, c in ipairs(construction.chantiers()) do
		local a, b = c.emprise and c.emprise[1], c.emprise and c.emprise[2]
		if a and c.ville == v.id and c.parcelle ~= p.id
				and math.max(p.x0 - b.x, a.x - p.x1, p.z0 - b.z, a.z - p.z1) <= 12 then
			voisines[#voisines + 1] = ("« %s »"):format(tostring(c.style))
		end
	end
	if #voisines > 0 then t[#t + 1] = "Voisines (réponds-leur sans les copier) : " .. table.concat(voisines, ", ") end
	return table.concat(t, "\n")
end

local function classes(role) return role == "accent" and { "blocs", "bois" } or { catalogue.ROLE_DE[role] } end

-- Fait écrire un programme par le modèle : rappel(programme validé), ou rappel(nil, raison). Sert à
-- concevoir_batiment et
-- à l'enceinte d'une usine (outils/enceinte.lua).
function M.inventer(bot, args, rappel)
	local carnet = M.carnet(bot)
	local noms_ambiances, siennes = ambiances(bot)
	local c = catalogue.choisir(tout(), args.brief, carnet.suivant)
	local defs = conception.defs(c, noms_ambiances)
	local deja = {}
	for _, v in pairs(carnet.conceptions) do deja[#deja + 1] = v.nom end
	table.sort(deja)
	local etude = construction.defs.etudier_terrain.executer(bot, { lieu = args.lieu, largeur = args.largeur,
		profondeur = args.profondeur })
	local systeme = PROMPT .. "\n\n# Catalogue (identifiants à recopier tels quels)\n" .. catalogue_texte(c)
	local blocs = {
		"# Brief\n" .. decision.nettoyer(args.brief, 300),
		"# Emprise\n" .. ("%d × %d au plus (largeur est-ouest × profondeur nord-sud), abords compris"):format(
			args.largeur, args.profondeur),
		"# Le lieu\n" .. texte(etude.resume),
	}
	local ou = communs.lieu(bot, args.lieu)
	local charte = ou and amebots.charte and amebots.charte.ici(ou)
	if charte then
		blocs[#blocs + 1] = "# La charte du quartier (la tienne)\n" .. amebots.charte.dire(charte)
			.. "\nCes matériaux se posent d'office. À toi le reste : jamais deux bâtiments pareils, mais une même famille."
	end
	local parcelle, ville = amebots.ville.parcelle_de(args.lieu)
	if parcelle then blocs[#blocs + 1] = "# Ta ville\n" .. M.dans_la_ville(parcelle, ville) end
	if #siennes > 0 then blocs[#blocs + 1] = "# Tes ambiances\n" .. table.concat(siennes, ", ") end
	local vus = {}
	for i = #(carnet.vus or {}), math.max(1, #(carnet.vus or {}) - 4), -1 do
		local v = carnet.vus[i]
		vus[#vus + 1] = ("- %s : %s%s"):format(v.lieu, v.vois, v.bien and " (beau : " .. v.bien .. ")" or "")
	end
	if #vus > 0 then blocs[#blocs + 1] = "# Ce que tu as vu en voyage\n" .. table.concat(vus, "\n") end
	local dit = gouts(carnet)
	if dit then blocs[#blocs + 1] = "# Ce qu'on a dit de ton travail\n" .. dit end
	-- carnet vide : pas de bloc (un nil au milieu de la liste ferait échouer table.concat)
	if #deja > 0 then
		blocs[#blocs + 1] = "# Déjà dans ton carnet (fais autre chose)\n" .. table.concat(deja, ", ")
	end
	blocs[#blocs + 1] = "Réponds par le programme JSON seul."
	local utilisateur = table.concat(blocs, "\n\n")
	amebots.esprit.generatif.demander(bot, "conception", systeme, utilisateur, decision.schema_de(defs),
		function(ok, contenu)
			if not ok then return rappel(nil, "conception impossible : " .. tostring(contenu)) end
			local lu_ok, brut = pcall(core.parse_json, contenu)
			local prog, err = decision.valider_args(defs, lu_ok and brut or nil, "souple")
			if not prog then return rappel(nil, "programme refusé : " .. tostring(err)) end
			-- un vrai bloc du serveur, à son rôle, mais hors de la liste du jour : elle y a droit
			local par = tout()
			for role, nom in pairs(type(brut.materiaux) == "table" and brut.materiaux or {}) do
				for _, classe in ipairs(catalogue.ROLE_DE[role] and not (prog.materiaux or {})[role] and classes(role) or {}) do
					if table.indexof(par[classe] or {}, nom) > 0 then
						prog.materiaux = prog.materiaux or {}
						prog.materiaux[role] = nom
					end
				end
			end
			rappel(prog)
		end)
	return { ok = true, resume = "je conçois (plusieurs minutes)", duree = "tache" }
end
M.palette_de, M.ambiances = palette_de, ambiances

-- Le plan d'un programme ; trop grand, trop haut ou ne tenant pas (tient(plan), facultatif) : les abords s'en vont,
-- puis un étage, puis deux blocs de côté, jusqu'à ce que ça aille. Le programme est modifié. Renvoie le plan, ou nil,
-- raison.
function M.a_la_mesure(prog, tient)
	local dernier
	for tour = 0, 14 do
		local plan, err = conception.compiler(prog)
		if plan and (not tient or tient(plan)) then return plan end
		dernier = err or "trop grand pour sa parcelle"
		if tour == 0 then
			prog.abords = nil
		else
			for _, v in ipairs(prog.volumes) do
				if tour % 2 == 1 and v.etages > 1 then
					v.etages = v.etages - 1
				else
					v.largeur, v.profondeur = math.max(5, v.largeur - 2), math.max(5, v.profondeur - 2)
					v.x, v.z = v.x and v.x * 0.85, v.z and v.z * 0.85
				end
			end
		end
	end
	return nil, dernier
end

-- Le nom exact d'une ambiance connue d'elle (un livre, ou son carnet), ou nil ; proche : à défaut, celle dont un mot
-- est dans ce nom (« Racines modernes » : moderne), sinon la dernière qu'elle a inventée, sinon le premier livre.
function M.ambiance(bot, nom, proche)
	local connues, siennes = ambiances(bot)
	local n0 = amebots.normaliser(nom)
	for _, n in ipairs(connues) do if amebots.normaliser(n) == n0 then return n end end
	if not proche then return nil end
	for _, n in ipairs(connues) do
		for mot in amebots.normaliser(n):gmatch("%a%a%a%a+") do if n0:find(mot, 1, true) then return n end end
	end
	return siennes[#siennes] or connues[1]
end

M.liste = { "concevoir_batiment", "construire_conception", "creer_style", "retenir_avis" }

-- Matériaux d'une ambiance : des noms libres, vérifiés contre tout le registre (pas seulement le catalogue du jour).
local CHAMPS_STYLE = {}
for role in pairs(catalogue.ROLE_DE) do CHAMPS_STYLE[role] = { type = "string", max = 80 } end

-- Quelques matériaux qui conviennent à ce rôle, pris de loin en loin dans la liste, les plus proches de l'idée d'abord
-- (son serveur, 2026-12-30 : « Lanterne ne convient pas », sans dire quoi, et Archi essayait au hasard).
local CONSEILS = 6
local function conseils(par, role, idee)
	local tous, t, vus = {}, {}, {}
	for _, classe in ipairs(classes(role)) do for _, x in ipairs(par[classe] or {}) do tous[#tous + 1] = x end end
	local function ajouter(x)
		local nom = amebots.savoir().nom(x)
		if #t < CONSEILS and not vus[nom] then vus[nom], t[#t + 1] = true, nom end
	end
	for mot in amebots.normaliser(idee):gmatch("%a%a%a%a+") do
		for _, x in ipairs(tous) do
			if #t < CONSEILS / 2 and amebots.normaliser(amebots.savoir().nom(x)):find(mot, 1, true) then ajouter(x) end
		end
	end
	for i = 0, CONSEILS - 1 do if tous[1] then ajouter(tous[1 + math.floor(i * #tous / CONSEILS)]) end end
	return t
end

M.defs = {
	concevoir_batiment = {
		args = { brief = { type = "string", max = 300, requis = true }, lieu = { type = "lieu", requis = true },
			largeur = { type = "number", min = 7, max = 32, serrer = true, requis = true },
			profondeur = { type = "number", min = 7, max = 32, serrer = true, requis = true } },
		ligne = "concevoir_batiment(brief, lieu, largeur, profondeur ≤ 32) — inventer un bâtiment et le bâtir, "
			.. "place comprise",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			local parcelle = amebots.ville.parcelle_de(args.lieu)
			if parcelle then -- jamais plus grand que sa parcelle, abords compris
				local w, prof = amebots.ville.mesures(parcelle)
				args.largeur, args.profondeur = math.min(args.largeur, w), math.min(args.profondeur, prof)
			end
			return M.inventer(bot, args, function(prog, pourquoi)
				if not prog then return fini(false, pourquoi) end
				-- trop de blocs, trop haut, trop grand pour sa parcelle : on le réduit, son idée n'est pas perdue
				local function tient(p)
					if not parcelle then return true end
					return amebots.ville.plans.implanter(parcelle, construction.a_la_parcelle(p, parcelle, parcelle.facade
						or "sud"), parcelle.facade or "sud", orienter.tourner)
				end
				local plan, err2 = M.a_la_mesure(prog, tient)
				if not plan then return fini(false, "programme impossible à bâtir : " .. tostring(err2)) end
				local palette = palette_ici(bot, prog, lieu)
				local note, remarques = M.estimer(plan, palette)
				local cn = M.carnet(bot)
				local nouvelle = assimiler(cn, prog, note)
				local id = cn.suivant
				cn.suivant = id + 1
				if compter(cn.conceptions) >= CONCEPTIONS_MAX then retirer_la_moindre(cn.conceptions) end
				cn.conceptions[tostring(id)] = { id = id, nom = prog.nom, brief = decision.nettoyer(args.brief, 300),
					programme = prog, largeur = plan.largeur, profondeur = plan.profondeur, note = note, t = os.time() }
				ecrire(bot, cn)
				core.log("action", ("[amebots] %s : conception %d « %s » (%d × %d, note estimée %d/20)"):format(bot,
					id, prog.nom, plan.largeur, plan.profondeur, note))
				local dit = ("conception n° %d « %s », %d × %d, note estimée %d/20%s%s"):format(id, prog.nom, plan.largeur,
					plan.profondeur, note, #remarques > 0 and (" (" .. table.concat(remarques, ", ") .. ")") or "",
					nouvelle and (" ; ton ambiance « %s » est au carnet"):format(nouvelle) or "")
				-- dessiné, donc bâti, d'un trait : elle regarde son ouvrage une fois debout. Avant, elle attendait qu'Ollama
				-- regarde le dessin, jusqu'à une heure sur un processeur, puis devait redemander (son serveur, 2026-12-31).
				local r = M.defs.construire_conception.executer(bot, { conception = id, lieu = args.lieu }, function(ok, quoi)
					fini(ok, (ok and "bâti : " or "dessiné, pas bâti : ") .. dit .. " ; " .. texte(tostring(quoi)))
				end)
				if not r.ok then fini(false, "dessiné, pas bâti : " .. dit .. " ; " .. r.resume) end
			end)
		end,
	},
	construire_conception = {
		args = { conception = { type = "number", min = 1, max = 100000, requis = true },
			lieu = { type = "lieu", requis = true }, orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } },
		ligne = "construire_conception(conception, lieu, orientation) — la bâtir",
		executer = function(bot, args, fini)
			amebots.oeil.apres_regard.construire_plan = function(b, r, t)
				if t.conception then noter_regard(b, t.conception, r) end
			end
			local c = M.carnet(bot).conceptions[tostring(args.conception)]
			if not c then return { ok = false, resume = ("pas de conception n° %d"):format(args.conception),
				duree = "instant" } end
			local plan, err = M.a_la_mesure(c.programme)
			if not plan then return { ok = false, resume = err, duree = "instant" } end
			local st = c.programme.nom_ambiance or c.programme.ambiance
			return construction.batir(bot, args, function(ok, raison)
				local cn = M.carnet(bot)
				if ok and cn.styles[st or ""] then
					cn.styles[st].bati = (cn.styles[st].bati or 0) + 1
					ecrire(bot, cn)
				end
				fini(ok, raison)
			end, plan, { plan = "conception", style = c.nom, ambiance = st, conception = c.id, programme = c.programme,
				largeur = plan.largeur, profondeur = plan.profondeur, etages = 1 },
				palette_de(bot, c.programme.ambiance, c.programme.materiaux))
		end,
	},
	creer_style = {
		args = { nom = { type = "string", max = 24, requis = true }, inspiration = { type = "string", max = 24 },
			materiaux = { type = "objet", requis = true, champs = CHAMPS_STYLE } },
		ligne = "creer_style(nom, inspiration, materiaux) — composer une ambiance à toi",
		executer = function(bot, args)
			local cn = M.carnet(bot)
			local nom = decision.nettoyer(args.nom, 24)
			if nom == "" then return { ok = false, resume = "il faut un nom", duree = "instant" } end
			local par, propres, non, roles = tout(), {}, {}, {}
			for role in pairs(args.materiaux) do roles[#roles + 1] = role end
			table.sort(roles)
			for _, role in ipairs(roles) do -- tout ce qui ne va pas, en une fois
				local n = args.materiaux[role]
				local id = construction.reel(n) or (amebots.savoir and amebots.savoir().resoudre(n))
				local bon = false
				for _, classe in ipairs(classes(role)) do
					for _, x in ipairs(par[classe] or {}) do bon = bon or x == id end
				end
				if bon then propres[role] = id else -- le plus proche prend sa place : son ambiance n'est pas perdue
					local autres = conseils(par, role, n)
					propres[role] = autres[1] and amebots.savoir().resoudre(autres[1]) or nil
					non[#non + 1] = ("« %s » ne va pas pour %s%s"):format(decision.nettoyer(n, 60), role, propres[role]
						and (" : %s à la place (ou : %s)"):format(autres[1], table.concat(autres, ", ", 2)) or "")
				end
			end
			if not next(propres) then return { ok = false, resume = "il faut des matériaux", duree = "instant" } end
			if not cn.styles[nom] and compter(cn.styles) >= STYLES_MAX then retirer_la_moindre(cn.styles) end
			cn.styles[nom] = { base = palettes.STYLES[args.inspiration or ""] and args.inspiration or nil,
				materiaux = propres, note = 10, bati = 0, t = os.time() }
			ecrire(bot, cn)
			return { ok = true, resume = ("ambiance « %s » gardée dans ton carnet : conçois avec elle, ou construire_plan "
				.. "et construire_formes avec style_carnet = « %s »%s"):format(nom, nom, #non > 0 and " ; "
				.. table.concat(non, " ; ") or ""), duree = "instant" }
		end,
	},
	retenir_avis = {
		args = { conception = { type = "number", min = 1, max = 100000, requis = true }, aime = { type = "bool",
			requis = true },
			pourquoi = { type = "string", max = 80, requis = true } },
		ligne = "retenir_avis(conception, aime, pourquoi) — noter ce qu'on en dit",
		executer = function(bot, args)
			local cn = M.carnet(bot)
			local c = cn.conceptions[tostring(args.conception)]
			if not c then return { ok = false, resume = ("pas de conception n° %d"):format(args.conception),
				duree = "instant" } end
			c.aime, c.avis = args.aime, decision.nettoyer(args.pourquoi, 80)
			c.note = math.max(0, math.min(20, (c.note or 10) + (args.aime and 3 or -5)))
			local st = cn.styles[c.programme.nom_ambiance or c.programme.ambiance or ""]
			if st then st.note = math.max(0, math.min(20, (st.note or 10) + (args.aime and 3 or -5))) end
			ecrire(bot, cn)
			return { ok = true, resume = ("c'est noté pour « %s » : tu %s"):format(c.nom, args.aime and "le referas, en mieux"
				or "feras autrement"), duree = "instant" }
		end,
	},
}

-- Un outil de conception n'est proposé que si le catalogue a des blocs et des toits (sinon le schéma n'aurait pas de
-- matériaux à offrir).
function M.disponible()
	local c = tout()
	return #c.blocs > 0 and #c.toits > 0
end

-- Palette d'une ambiance du carnet, ou nil.
function M.palette_style(bot, nom)
	return nom and M.carnet(bot).styles[nom] and palette_de(bot, nom) or nil
end

-- Plan et palette d'un chantier de conception (pour l'inspecter).
function M.plan_et_palette(fiche)
	local plan = conception.compiler(fiche.programme)
	return plan, plan and palette_de(fiche.bot, fiche.programme.ambiance, fiche.programme.materiaux)
end

return M
