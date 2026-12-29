-- Réglages amebots_* (settingtypes.txt), lus une fois au chargement et bornés. Logique pure : M.lire(get) se teste
-- sans moteur (get(nom) renvoie la chaîne du réglage ou nil).
local M = {}

M.TERRITOIRE_PRODUCTION = "-5637,6228,-4596,7389"

-- "a, b,c" -> { "a", "b", "c" } (casse gardée : les noms de joueurs se comparent exactement, docs/SPEC.md §9.1)
function M.liste(s)
	local t = {}
	for _, item in ipairs((s or ""):split(",")) do
		item = item:trim()
		if item ~= "" then t[#t + 1] = item end
	end
	return t
end

local function nombres(s, n) -- « 1,2,3 », « (1, 2, 3) » (format de static_spawnpoint)
	local t = {}
	for v in (s or ""):gsub("[()%s]", ""):gmatch("[^,]+") do t[#t + 1] = tonumber(v) end
	if #t ~= n then return nil end
	for i = 1, n do if not t[i] then return nil end end
	return t
end

-- "x1,z1,x2,z2" -> { x1, z1, x2, z2 } ordonné (x1 <= x2, z1 <= z2), ou nil si invalide
function M.rectangle(s)
	local t = nombres(s, 4)
	if not t then return nil end
	return { x1 = math.min(t[1], t[3]), z1 = math.min(t[2], t[4]), x2 = math.max(t[1], t[3]),
		z2 = math.max(t[2], t[4]) }
end

-- "x,y,z" -> { x, y, z }, ou nil
function M.point(s)
	local t = nombres(s, 3)
	return t and { x = t[1], y = t[2], z = t[3] } or nil
end

-- Nom d'un modèle d'Ollama (réglage de l'administratrice) : « qwen3:4b », « hf.co/org/modele:Q4_K_M »… ; "" si vide,
-- nil s'il est invalide.
-- Destinations d'Archi : « Nom:x,z » ou « Nom:x,z,rayon », séparées par des points-virgules. Une entrée mal écrite est
-- ignorée et signalée.
function M.voyages(s, erreurs)
	local t = {}
	for item in (s or ""):gmatch("[^;]+") do
		local nom, reste = item:match("^%s*([^:]-)%s*:%s*(.-)%s*$")
		local n = {}
		for v in (reste or ""):gmatch("[^,]+") do n[#n + 1] = tonumber(v) end
		if nom and nom ~= "" and #nom <= 30 and #n >= 2 and math.abs(n[1]) < 30900 and math.abs(n[2]) < 30900 then
			t[#t + 1] = { nom = nom, x = math.floor(n[1]), z = math.floor(n[2]), rayon = math.max(16, math.min(200, n[3]
				or 100)) }
		elseif item:match("%S") then
			erreurs[#erreurs + 1] = "amebots_voyages : destination ignorée (Nom:x,z,rayon attendu)"
		end
	end
	return t
end

function M.nom_de_modele(s)
	s = (s or ""):trim()
	if s == "" then return "" end
	if #s <= 100 and s:match("^[%w][%w%._:/%-]*$") then return s end
	return nil
end

-- Clé du réglage propre à un bot : son surnom sans accents ni espaces (« le Chef » -> le_chef, « Galène » -> galene).
function M.cle_bot(surnom, normaliser)
	return (normaliser(surnom):gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", ""))
end

-- Modèle de chaque bot (docs/SPEC.md §5.4) : chaque personnage a le sien, différent des autres (champ ollama: de
-- sa fiche). Les réglages de l'administratrice passent avant : amebots_ollama_modele_<clé> pour un bot précis, puis
-- amebots_ollama_modele_grand / _petit, qui imposent un même modèle à tout un gabarit (essais, faux Ollama, mémoire).
-- Renvoie { [nom] = modèle ou "" }, erreurs.
function M.modeles(get, cfg, fiches, normaliser)
	local t, erreurs = {}, {}
	for _, f in ipairs(fiches) do
		local cle = "amebots_ollama_modele_" .. M.cle_bot(f.surnom, normaliser)
		local propre = M.nom_de_modele(get(cle))
		if not propre then erreurs[#erreurs + 1] = cle .. " invalide : réglage ignoré" end
		local gabarit = f.modele == "grand" and cfg.modele_grand or cfg.modele_petit
		if propre and propre ~= "" then
			t[f.nom] = propre
		elseif gabarit ~= "" then
			t[f.nom] = gabarit
		else
			t[f.nom] = f.ollama or ""
		end
	end
	return t, erreurs
end

-- Modèles débridés, jamais sur un serveur où jouent des mineurs, même si un réglage en nomme un.
local DEBRIDES = { "heretic", "uncensored", "abliterat", "unfiltered", "nsfw", "lewd", "erotic" }

-- Modèles d'un service hors du serveur (« groq », « horde ») : { [bot] = { modele, effort, modeles } }. Ceux de la
-- fiche (« fournisseur/modele low » : le modèle, et l'effort de réflexion s'il en a un ; plusieurs, séparés par des
-- virgules, si le service sait choisir), sauf amebots_<service>_modele_<surnom> ; « aucun » : il s'en passe.
function M.service(cle, get, fiches, normaliser)
	local t, erreurs = {}, {}
	for _, f in ipairs(fiches) do
		local reglage = "amebots_" .. cle .. "_modele_" .. M.cle_bot(f.surnom, normaliser)
		local s = (get(reglage) or ""):trim()
		if s == "" then s = f[cle] or "" end
		if s ~= "" and s ~= "aucun" then
			local noms, effort = s:match("^(.-)%s+(%a+)$")
			local modeles, ok = {}, #s <= 300
			for m in (noms or s):gmatch("[^,]+") do
				m = m:trim()
				ok = ok and m:match("^[%w][%w%._/%-]*$") ~= nil
				for _, mot in ipairs(DEBRIDES) do ok = ok and not m:lower():find(mot, 1, true) end
				modeles[#modeles + 1] = m
			end
			if ok and modeles[1] and #modeles <= (cle == "horde" and 5 or 1) then
				t[f.nom] = { modele = modeles[1], effort = effort, modeles = modeles[2] and modeles or nil }
			else
				erreurs[#erreurs + 1] = ("%s ou champ %s: refusé (nom invalide ou modèle débridé) : %s s'en passe"):format(
					reglage, cle, f.surnom)
			end
		end
	end
	return t, erreurs
end

local function borne(v, min, max) return math.max(min, math.min(max, v)) end

-- Secondes entre deux causeries : 0 = jamais, sinon au moins une minute.
local function causerie(s)
	local n = math.floor(tonumber(s) or 900)
	return n <= 0 and 0 or borne(n, 60, 86400)
end

-- Secondes entre deux appels de même sorte d'un bot (rêverie, bilan) : 0 = jamais, sinon une minute au moins.
local function intervalle(s, defaut)
	local n = math.floor(tonumber(s) or defaut)
	return n <= 0 and 0 or borne(n, 60, 604800)
end

-- Heure du journal du soir : −1 = jamais ; avant midi, il raconte la veille (soir.lua).
local function heure_du_soir(s)
	local n = math.floor(tonumber(s) or 1)
	return n < 0 and -1 or borne(n, 0, 23)
end

local function booleen(s, defaut)
	if s == nil or s == "" then return defaut end
	return s == "true" or s == "1"
end

-- Renvoie la configuration et la liste des erreurs (réglage invalide : valeur sûre, et erreur journalisée).
function M.lire(get)
	local erreurs = {}
	local territoire = M.rectangle(get("amebots_territoire") or M.TERRITOIRE_PRODUCTION)
	if not territoire then
		erreurs[#erreurs + 1] = "amebots_territoire invalide (x1,z1,x2,z2 attendu) : aucun bot ne sera invoqué"
	end
	local base_brute = get("amebots_base")
	local base = M.point(base_brute)
	if base_brute and base_brute ~= "" and not base then
		erreurs[#erreurs + 1] = "amebots_base invalide (x,y,z attendu) : centre du territoire utilisé"
	end
	local modeles = {}
	for _, gabarit in ipairs({ "grand", "petit" }) do
		modeles[gabarit] = M.nom_de_modele(get("amebots_ollama_modele_" .. gabarit))
		if not modeles[gabarit] then
			erreurs[#erreurs + 1] = "amebots_ollama_modele_" .. gabarit .. " invalide : gabarit sans modèle"
			modeles[gabarit] = ""
		end
	end
	local admins = get("amebots_admins")
	local confiance = get("amebots_joueurs_confiance")
	return {
		actif = booleen(get("amebots_actif"), true),
		invoques = M.liste(get("amebots_invoques_au_demarrage")),
		admins = M.liste(admins == nil and "amelaye" or admins),
		confiance = M.liste(confiance == nil and "Luffy0805,tanavit,turrican,Eolink" or confiance),
		territoire = territoire,
		base = base,
		max_blocs_forces = borne(tonumber(get("amebots_max_blocs_forces")) or 24, 1, 64),
		max_zones_bot = borne(tonumber(get("amebots_max_zones_bot")) or 4, 1, 16),
		max_machines_zone = math.floor(borne(tonumber(get("amebots_max_machines_zone")) or 12, 0, 60)),
		max_telesieges = math.floor(borne(tonumber(get("amebots_max_telesieges")) or 2, 0, 8)),
		telesiege_longueur_max = math.floor(borne(tonumber(get("amebots_telesiege_longueur_max")) or 64, 16, 96)),
		max_trains = math.floor(borne(tonumber(get("amebots_max_trains")) or 2, 0, 8)),
		max_lignes = math.floor(borne(tonumber(get("amebots_max_lignes")) or 3, 0, 12)),
		ligne_longueur_max = math.floor(borne(tonumber(get("amebots_ligne_longueur_max")) or 240, 60, 600)),
		marge_humains = borne(tonumber(get("amebots_marge_humains")) or 12, 4, 64),
		rayon_spawn = borne(tonumber(get("amebots_rayon_spawn")) or 200, 0, 5000),
		spawn = M.point(get("static_spawnpoint")),
		blocs_par_seconde = borne(tonumber(get("amebots_blocs_par_seconde")) or 8, 1, 50),
		blocs_total = borne(tonumber(get("amebots_blocs_total")) or 4, 1, 350),
		blocs_total_joueurs = borne(tonumber(get("amebots_blocs_total_joueurs")) or 2, 1, 350),
		lag_frein = borne(tonumber(get("amebots_lag_frein")) or 0.2, 0.1, 5),
		disjoncteur_graves = borne(tonumber(get("amebots_disjoncteur_graves")) or 3, 1, 20),
		disjoncteur_legers = borne(tonumber(get("amebots_disjoncteur_legers")) or 10, 2, 100),
		sante_soin = borne(tonumber(get("amebots_sante_soin")) or 10, 1, 19),
		emotions = booleen(get("amebots_emotions"), true),
		malaises_max = borne(tonumber(get("amebots_malaises_max")) or 3, 1, 20),
		annulation_jours = borne(tonumber(get("amebots_annulation_jours")) or 30, 1, 365),
		territoire_areas = booleen(get("amebots_territoire_areas"), true),
		voyages = M.voyages(get("amebots_voyages") or "Beauvallon:-1109,-519,100", erreurs),
		enceintes = booleen(get("amebots_enceintes"), true),
		charte = booleen(get("amebots_charte"), true),
		ville = booleen(get("amebots_ville"), true),
		ville_cote_max = math.floor(borne(tonumber(get("amebots_ville_cote_max")) or 128, 48, 128)),
		ville_parcelles_bot = math.floor(borne(tonumber(get("amebots_ville_parcelles_bot")) or 2, 1, 6)),
		vue = booleen(get("amebots_vue"), true),
		vue_heure = math.floor(borne(tonumber(get("amebots_vue_heure")) or 4, 0, 60)),
		oeil = M.nom_de_modele(get("amebots_oeil")) or "",
		mammouth_url = (get("amebots_mammouth_url") or "https://api.mammouth.ai/v1"):gsub("/+$", ""),
		mammouth_delai = 120,
		mammouth_intervalle = borne(tonumber(get("amebots_mammouth_intervalle")) or 5, 0, 1440) * 60,
		mammouth_appels_bot = math.floor(borne(tonumber(get("amebots_mammouth_appels_bot")) or 80, 0, 100000)),
		groq_url = (get("amebots_groq_url") or "https://api.groq.com/openai/v1"):gsub("/+$", ""),
		mammouth_modeles = {}, groq_modeles = {}, horde_modeles = {}, -- init.lua
		groq_delai = 60,
		groq_intervalle = borne(tonumber(get("amebots_groq_intervalle")) or 10, 0, 1440) * 60,
		groq_appels_bot = math.floor(borne(tonumber(get("amebots_groq_appels_bot")) or 40, 0, 100000)),
		groq_appels_jour = math.floor(borne(tonumber(get("amebots_groq_appels_jour")) or 95, 1, 100000)),
		groq_jetons_minute = math.floor(borne(tonumber(get("amebots_groq_jetons_minute")) or 8000, 5000, 10000000)),
		groq_jetons_jour = math.floor(borne(tonumber(get("amebots_groq_jetons_jour")) or 190000, 5000, 100000000)),
		horde_url = (get("amebots_horde_url") or "https://oai.aihorde.net/v1"):gsub("/+$", ""),
		horde_delai = borne(tonumber(get("amebots_horde_delai")) or 180, 30, 600),
		horde_intervalle = borne(tonumber(get("amebots_horde_intervalle")) or 3, 0, 1440) * 60,
		horde_appels_bot = math.floor(borne(tonumber(get("amebots_horde_appels_bot")) or 200, 0, 100000)),
		ollama_url = (get("amebots_ollama_url") or "http://127.0.0.1:11434"):gsub("/+$", ""),
		modele_grand = modeles.grand,
		modele_petit = modeles.petit,
		ollama_timeout = borne(tonumber(get("amebots_ollama_timeout")) or 360, 3, 900),
		ollama_timeout_premier = borne(tonumber(get("amebots_ollama_timeout_premier")) or 1200, 60, 1800),
		mods_caches = (function()
			local t = {}
			for m in (get("amebots_mods_caches") or "friandises,paleocave"):gmatch("[^,%s]+") do t[m] = true end
			return t
		end)(),
		minage_heure = math.floor(borne(tonumber(get("amebots_minage_heure")) or 1500, 100, 20000)),
		troupeau_espece_max = math.floor(borne(tonumber(get("amebots_troupeau_espece_max")) or 8, 0, 30)),
		troupeau_max = math.floor(borne(tonumber(get("amebots_troupeau_max")) or 24, 0, 100)),
		digtron_section_max = math.floor(borne(tonumber(get("amebots_digtron_section_max")) or 5, 3, 10)),
		ollama_timeout_generatif = borne(tonumber(get("amebots_ollama_timeout_generatif")) or 1800, 60, 3600),
		ollama_num_predict_generatif = math.floor(borne(tonumber(get("amebots_ollama_num_predict_generatif")) or 1500,
			200, 4000)),
		ollama_num_ctx = math.floor(borne(tonumber(get("amebots_ollama_num_ctx")) or 8192, 2048, 32768)),
		ollama_num_predict = math.floor(borne(tonumber(get("amebots_ollama_num_predict")) or 300, 50, 2000)),
		ollama_threads = math.floor(borne(tonumber(get("amebots_ollama_threads")) or 2, 1, 16)),
		ollama_temperature = borne(tonumber(get("amebots_ollama_temperature")) or 0.6, 0, 1.5),
		ollama_paralleles = math.floor(borne(tonumber(get("amebots_ollama_paralleles")) or 1, 1, 4)),
		ollama_part = borne(tonumber(get("amebots_ollama_part")) or 25, 5, 100),
		max_appels_minute = borne(tonumber(get("amebots_max_appels_minute")) or 3, 1, 60),
		lag_max = borne(tonumber(get("amebots_lag_max")) or 0.5, 0.1, 5),
		reflexion_inactif = borne(tonumber(get("amebots_reflexion_inactif")) or 900, 30, 3600),
		homonymes = booleen(get("amebots_homonymes"), true),
		actif_sans_joueur = booleen(get("amebots_actif_sans_joueur"), true),
		max_messages_bots_minute = borne(tonumber(get("amebots_max_messages_bots_minute")) or 6, 1, 60),
		causerie = causerie(get("amebots_causerie")),
		suites = math.floor(borne(tonumber(get("amebots_suites")) or 1, 0, 10)),
		pause = borne(tonumber(get("amebots_pause")) or 120, 0, 1800),
		repas = borne(tonumber(get("amebots_repas")) or 2400, 0, 86400),
		reverie = intervalle(get("amebots_reverie"), 1200),
		bilan = intervalle(get("amebots_bilan"), 1800),
		installation = booleen(get("amebots_installation"), true),
		soir_heure = heure_du_soir(get("amebots_soir_heure")),
		soir_jours = math.floor(borne(tonumber(get("amebots_soir_jours")) or 14, 1, 90)),
		arbres_jour = math.floor(borne(tonumber(get("amebots_arbres_jour")) or 12, 0, 200)),
		dons_actifs = booleen(get("amebots_dons_actifs"), true),
		max_echanges_entre_bots = borne(tonumber(get("amebots_max_echanges_entre_bots")) or 4, 0, 20),
		longueur_max_message = math.floor(borne(tonumber(get("amebots_longueur_max_message")) or 240, 40, 400)),
		journal_entrees = math.floor(borne(tonumber(get("amebots_journal_entrees")) or 100, 10, 1000)),
	}, erreurs
end

return M
