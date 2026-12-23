-- Conception générative d'Archi (docs/SPEC.md §4.4, docs/OUTILS.md §5.3 ; skill build-design) : concevoir_batiment,
-- construire_conception, creer_style, et son carnet (conceptions et styles gardés, bornés, en mod storage).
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
local CONCEPTIONS_MAX, STYLES_MAX = 20, 10 -- carnet borné : les moins bien notées partent d'abord
local MARGE = 4                            -- abords : l'emprise compilée peut dépasser la demande de si peu

local function texte(s) return core.get_translated_string("fr", s or "") end

-- Construction ----------------------------------------------------------------------------------------------------
local construction -- outils/construction.lua (pour lancer un chantier), donné par M.init

-- Liaison avec outils/construction.lua (qui ne peut pas charger ce module) : styles du carnet et conceptions pour
-- construire_plan, construire_formes et inspecter_chantier.
function M.init(c)
	construction = c
	c.palette_carnet = function(bot, nom) return M.palette_style(bot, nom) end
	c.plan_conception = function(fiche) return M.plan_et_palette(fiche) end
end

local function existe(n) return construction.reel(n) end
local function formes_de(n) return catalogue.formes_de(n, existe) end

-- Catalogue : construit une fois (le registre ne change plus après le chargement).
local cat
local function catalogue_courant()
	if cat then return cat end
	local noms = {}
	for n in pairs(core.registered_nodes) do noms[#noms + 1] = n end
	table.sort(noms)
	local caches = amebots.cfg.mods_caches or {}
	cat = catalogue.construire(noms, function(n) return core.registered_nodes[n] end,
		function(n) return formes_de(n) ~= nil end,
		function(n) return amebots.garde.en_liste_noire(n) or caches[n:match("^([^:]+):") or ""] end)
	return cat
end

-- Palette de repli pour les rôles que le programme ne donne pas (porte, lumières dehors, clôture, plantes…).
local function repli() return (palettes.resoudre("rustique", existe)) end

local function palette_de(materiaux) return conception.palette(materiaux, repli(), formes_de) end

-- Carnet --------------------------------------------------------------------------------------------------------------
local function cle(bot) return "carnet:" .. bot end

function M.carnet(bot)
	local lu = amebots.stockage:get_string(cle(bot))
	local c = lu ~= "" and core.parse_json(lu) or {}
	c.suivant, c.conceptions, c.styles = c.suivant or 1, c.conceptions or {}, c.styles or {}
	return c
end

local function ecrire(bot, c) amebots.stockage:set_string(cle(bot), core.write_json(c)) end

-- Pour /amebots carnet : conceptions et styles en clair, et effacer une conception.
function M.registre(bot)
	local c, t, ids, styles = M.carnet(bot), {}, {}, {}
	for _, v in pairs(c.conceptions) do ids[#ids + 1] = v end
	table.sort(ids, function(a, b) return a.id < b.id end)
	for _, v in ipairs(ids) do
		t[#t + 1] = ("C%d conception « %s » : %d × %d, note %d/20"):format(v.id, v.nom, v.largeur, v.profondeur, v.note or 0)
	end
	for n in pairs(c.styles) do styles[#styles + 1] = n end
	table.sort(styles)
	if #styles > 0 then t[#t + 1] = "styles : " .. table.concat(styles, ", ") end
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

-- Note estimée sur 20 (avant toute construction) et remarques : ce que les mesures disent du plan compilé.
function M.estimer(plan, palette)
	local bati = {}
	for _, n in ipairs(plan.noeuds) do bati[n[1] .. "," .. n[2] .. "," .. n[3]] = palette[n[4]] or "air" end
	local m = mesures.mesurer(plan, palette, function(x, y, z)
		return bati[x .. "," .. y .. "," .. z] or (y < 0 and "default:dirt" or "air")
	end, function(n) return n == "air" and { buildable_to = true } or { walkable = true } end,
		construction.lisible)
	local note, remarques = 20, {}
	local function retenir(points, phrase) note = note - points; remarques[#remarques + 1] = phrase end
	if m.materiaux > mesures.MATERIAUX_MAX then retenir(2, "trop de matériaux") end
	if m.mur_plat > mesures.MUR_PLAT_MAX then retenir(3, ("mur plat sur %d blocs"):format(m.mur_plat)) end
	local aveugles = 0
	for _, f in pairs(m.faces) do if f.fenetres == 0 and f.murs > 0 then aveugles = aveugles + 1 end end
	if aveugles > 0 then retenir(math.min(4, 2 * aveugles), ("%d façade(s) sans fenêtre"):format(aveugles)) end
	if m.lumieres_ext == 0 then retenir(1, "pas de lumière dehors") end
	if m.abords.chemin + m.abords.plante == 0 then retenir(1, "pas d'abords") end
	return math.max(0, note), remarques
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
		local l = {}
		for _, n in ipairs(c[classe]) do l[#l + 1] = n .. " (" .. construction.lisible(n) .. ")" end
		t[#t + 1] = ("%s : %s"):format(({ blocs = "base, mur, mur2, accent, sol", toits = "toit (il a ses pentes)",
			bois = "poutre, accent", verres = "verre", lumieres = "lumiere" })[classe], table.concat(l, ", "))
	end
	return table.concat(t, "\n")
end

M.liste = { "concevoir_batiment", "construire_conception", "creer_style" }

M.defs = {
	concevoir_batiment = {
		args = { brief = { type = "string", max = 300, requis = true }, lieu = { type = "lieu", requis = true },
			largeur = { type = "number", min = 7, max = 32, requis = true },
			profondeur = { type = "number", min = 7, max = 32, requis = true } },
		ligne = "concevoir_batiment(brief, lieu, largeur, profondeur ≤ 32) — inventer un bâtiment (long)",
		executer = function(bot, args, fini)
			local lieu, raison = communs.lieu(bot, args.lieu)
			if not lieu then return { ok = false, resume = texte(raison), duree = "instant" } end
			local c = catalogue_courant()
			local defs = conception.defs(c)
			local carnet = M.carnet(bot)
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
			-- carnet vide : pas de bloc (un nil au milieu de la liste ferait échouer table.concat)
			if #deja > 0 then
				blocs[#blocs + 1] = "# Déjà dans ton carnet (fais autre chose)\n" .. table.concat(deja, ", ")
			end
			blocs[#blocs + 1] = "Réponds par le programme JSON seul."
			local utilisateur = table.concat(blocs, "\n\n")
			amebots.esprit.generatif.demander(bot, "conception", systeme, utilisateur, decision.schema_de(defs),
				function(ok, contenu)
					if not ok then return fini(false, "conception impossible : " .. tostring(contenu)) end
					local lu_ok, brut = pcall(core.parse_json, contenu)
					local prog, err = decision.valider_args(defs, lu_ok and brut or nil)
					if not prog then return fini(false, "programme refusé : " .. tostring(err)) end
					local plan, err2 = conception.compiler(prog)
					if not plan then return fini(false, "programme impossible à bâtir : " .. err2) end
					if plan.largeur > args.largeur + MARGE or plan.profondeur > args.profondeur + MARGE then
						return fini(false, ("« %s » fait %d × %d : trop grand pour %d × %d"):format(prog.nom, plan.largeur,
							plan.profondeur, args.largeur, args.profondeur))
					end
					local note, remarques = M.estimer(plan, palette_de(prog.materiaux))
					local cn = M.carnet(bot)
					local id = cn.suivant
					cn.suivant = id + 1
					if compter(cn.conceptions) >= CONCEPTIONS_MAX then retirer_la_moindre(cn.conceptions) end
					cn.conceptions[tostring(id)] = { id = id, nom = prog.nom, brief = decision.nettoyer(args.brief, 300),
						programme = prog, largeur = plan.largeur, profondeur = plan.profondeur, note = note, t = os.time() }
					ecrire(bot, cn)
					core.log("action", ("[amebots] %s : conception %d « %s » (%d × %d, note estimée %d/20)"):format(bot,
						id, prog.nom, plan.largeur, plan.profondeur, note))
					fini(true, ("conception n° %d « %s » : %d × %d, note estimée %d/20%s ; construire_conception pour "
						.. "la bâtir"):format(id, prog.nom, plan.largeur, plan.profondeur, note,
						#remarques > 0 and (" (" .. table.concat(remarques, ", ") .. ")") or ""))
				end)
			return { ok = true, resume = "je conçois (plusieurs minutes)", duree = "tache" }
		end,
	},
	construire_conception = {
		args = { conception = { type = "number", min = 1, max = 100000, requis = true },
			lieu = { type = "lieu", requis = true }, orientation = { type = "enum", valeurs = orienter.ORIENTATIONS } },
		ligne = "construire_conception(conception, lieu, orientation) — bâtir une conception de ton carnet",
		executer = function(bot, args, fini)
			local c = M.carnet(bot).conceptions[tostring(args.conception)]
			if not c then return { ok = false, resume = ("pas de conception n° %d"):format(args.conception),
				duree = "instant" } end
			local plan, err = conception.compiler(c.programme)
			if not plan then return { ok = false, resume = err, duree = "instant" } end
			return construction.lancer_chantier(bot, args, fini, plan, { plan = "conception", style = c.nom,
				conception = c.id, programme = c.programme, largeur = plan.largeur, profondeur = plan.profondeur,
				etages = 1 }, palette_de(c.programme.materiaux))
		end,
	},
	creer_style = {
		args = { nom = { type = "string", max = 24, requis = true },
			materiaux = { type = "objet", requis = true, champs = {} } }, -- champs : le catalogue, à la première demande
		ligne = "creer_style(nom, materiaux) — composer un style de matériaux pour ton carnet",
		executer = function(bot, args)
			local cn = M.carnet(bot)
			local nom = decision.nettoyer(args.nom, 24)
			if nom == "" then return { ok = false, resume = "il faut un nom", duree = "instant" } end
			if not cn.styles[nom] and compter(cn.styles) >= STYLES_MAX then
				return { ok = false, resume = ("carnet plein : %d styles au plus"):format(STYLES_MAX), duree = "instant" }
			end
			cn.styles[nom] = args.materiaux
			ecrire(bot, cn)
			return { ok = true, resume = ("style « %s » gardé dans ton carnet : construire_plan ou construire_formes "
				.. "avec style_carnet = « %s »"):format(nom, nom), duree = "instant" }
		end,
	},
}

-- Un outil de conception n'est proposé que si le catalogue a des blocs et des toits (sinon le schéma n'aurait pas de
-- matériaux à offrir).
function M.disponible()
	local c = catalogue_courant()
	return #c.blocs > 0 and #c.toits > 0
end

-- Les matériaux d'un style : mêmes choix que ceux d'une conception (catalogue), donnés au premier usage (le
-- catalogue n'existe qu'une fois tous les mods chargés).
function M.preparer_defs()
	if next(M.defs.creer_style.args.materiaux.champs) then return end
	M.defs.creer_style.args.materiaux.champs = conception.defs(catalogue_courant()).materiaux.champs
end

-- Palette d'un style du carnet, ou nil.
function M.palette_style(bot, nom)
	local st = nom and M.carnet(bot).styles[nom]
	return st and palette_de(st)
end

-- Plan et palette d'un chantier de conception (pour l'inspecter).
function M.plan_et_palette(fiche)
	local plan = conception.compiler(fiche.programme)
	return plan, plan and palette_de(fiche.programme.materiaux)
end

return M
