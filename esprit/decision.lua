-- Décision du modèle (docs/OUTILS.md §1) : schéma envoyé à Ollama, validation, nettoyage. Logique pure.
-- La sortie du modèle est HOSTILE par défaut (CLAUDE.md §3.8) : JSON validé, outil dans la liste du bot, arguments
-- bornés et typés, textes nettoyés. Jamais exécutée comme code ni comme commande de chat.
local M = {}

M.LIMITES = { pensee = 120, dire = 240, a = 40, memoire = 200, emotion = 20, replique = 140 }

-- Coupe une chaîne UTF-8 à max octets sans casser un caractère.
local function couper(s, max)
	if #s <= max then return s end
	local i = max
	while i > 0 and s:byte(i + 1) and s:byte(i + 1) >= 0x80 and s:byte(i + 1) < 0xC0 do i = i - 1 end
	return s:sub(1, i)
end
M.couper = couper

-- Texte du modèle ou d'un joueur, avant tout usage : sans séquences d'échappement ni caractères de contrôle, espaces
-- réduits, jamais une commande (« / » ou « . » en tête retirés), borné.
function M.nettoyer(texte, max)
	local s = tostring(texte or ""):gsub("&#39;", "'"):gsub("&quot;", '"'):gsub("&amp;", "&") -- écrits ainsi par llama3.2
	s = s:gsub("\27%([^)]*%)", ""):gsub("\27.", ""):gsub("%c", " "):gsub("%s+", " ")
	s = s:match("^%s*(.-)%s*$")
	s = s:gsub("^[/%.]+%s*", "")
	return couper(s, max)
end

-- Schéma JSON de la décision pour ce bot : l'énumération des outils est la sienne (outils disponibles seulement).
-- La grammaire d'Ollama l'impose au modèle (vérifié le 2026-12-17) : ce qui n'y entre pas ne peut pas être produit.
-- repondre : un humain (administratrice, joueur de confiance) attend une réponse ; « dire » est alors exigé et non vide
-- (sans cela, un petit modèle laisse souvent « dire » vide).
-- defs, lieux (facultatifs) : arguments de chaque outil, et lieux connus du bot ; chaque outil a alors ses arguments
-- typés, et un lieu est un nom de la liste ou {x, y, z} (un petit modèle inventait « nord-est », « basement »).
-- emotions (facultatif) : valeurs permises du champ « emotion », alors exigé (ce que le bot montre, SPEC §7.7).
-- exige (facultatif) : « bizarre » (un humain lui pose une question : l'est-elle ?) ou « replique » (un débat : sa
-- meilleure réponse pour la prochaine fois), SPEC §6.7.
-- Jamais de liste vide : le moteur écrit une table vide en null, schéma refusé.
local schema_arg

-- Objet aux arguments typés (ceux d'un outil, ou d'une variante d'une liste d'objets).
local function schema_objet(defs, lieux, fixe)
	local o = { type = "object", additionalProperties = false, properties = {}, required = {} }
	local noms = {}
	for n in pairs(defs) do noms[#noms + 1] = n end
	table.sort(noms)
	for _, n in ipairs(noms) do
		o.properties[n] = schema_arg(defs[n], lieux)
		if defs[n].requis then o.required[#o.required + 1] = n end
	end
	for n, v in pairs(fixe or {}) do
		o.properties[n] = { type = "string", enum = { v } }
		table.insert(o.required, 1, n)
	end
	if #o.required == 0 then o.required = nil end
	return o
end

schema_arg = function(d, lieux)
	if d.type == "number" then return { type = "number" } end
	if d.type == "string" then return { type = "string", maxLength = d.max } end
	if d.type == "enum" then return { type = "string", enum = d.valeurs } end
	if d.type == "textes" then
		return { type = "array", minItems = 1, maxItems = d.max, items = { type = "string", maxLength = d.long } }
	end
	if d.type == "bool" then return { type = "boolean" } end
	if d.type == "vec" then
		return { type = "object", required = { "x", "y", "z" }, additionalProperties = false,
			properties = { x = { type = "number" }, y = { type = "number" }, z = { type = "number" } } }
	end
	if d.type == "objet" then return schema_objet(d.champs, lieux) end
	if d.type == "objets" then
		if d.element then -- liste homogène
			return { type = "array", minItems = 1, maxItems = d.max, items = schema_objet(d.element, lieux) }
		end
		-- liste typée : une variante par valeur de la clé (ex. « forme »)
		local noms, variantes = {}, {}
		for n in pairs(d.variantes) do noms[#noms + 1] = n end
		table.sort(noms)
		for _, n in ipairs(noms) do variantes[#variantes + 1] = schema_objet(d.variantes[n], lieux, { [d.cle] = n }) end
		return { type = "array", minItems = 1, maxItems = d.max, items = { anyOf = variantes } }
	end
	if d.type == "lieu" then
		return { anyOf = {
			{ type = "string", enum = lieux },
			{ type = "object", required = { "x", "y", "z" }, additionalProperties = false,
				properties = { x = { type = "number" }, y = { type = "number" }, z = { type = "number" } } } } }
	end
	return { type = "string" }
end

local function schema_action(outils, defs, lieux)
	if not defs then
		return { type = "object", required = { "outil", "args" },
			properties = { outil = { enum = outils }, args = { type = "object" } } }
	end
	local variantes = {}
	for _, nom in ipairs(outils) do
		local args = schema_objet(defs[nom].args or {}, lieux)
		if not next(args.properties) then args.properties = nil end
		variantes[#variantes + 1] = { type = "object", required = { "outil", "args" }, additionalProperties = false,
			properties = { outil = { type = "string", enum = { nom } }, args = args } }
	end
	return { anyOf = variantes }
end

function M.schema(outils, repondre, defs, lieux, emotions, exige)
	local requis = repondre and { "pensee", "dire", "action" } or { "pensee", "action" }
	if emotions then requis[#requis + 1] = "emotion" end
	if exige then requis[#requis + 1] = exige end
	-- Bornés dans la grammaire aussi : un 8 B écrit deux mots par seconde, ce que Lua coupe ensuite est du temps perdu.
	local L = M.LIMITES
	return {
		type = "object",
		required = requis,
		properties = {
			pensee = { type = "string", maxLength = L.pensee },
			dire = { type = "string", minLength = repondre and 2 or nil, maxLength = L.dire },
			a = { type = "string", maxLength = L.a },
			memoire = { type = "string", maxLength = L.memoire },
			emotion = emotions and { type = "string", enum = emotions } or nil,
			bizarre = exige == "bizarre" and { type = "boolean" } or nil,
			replique = exige == "replique" and { type = "string", minLength = 2, maxLength = L.replique } or nil,
			action = schema_action(outils, defs, lieux),
		},
	}
end

-- Schéma JSON d'un objet aux arguments typés (programme architectural d'un appel génératif, par exemple).
-- lieux (facultatif) : ceux que le bot peut nommer, si un argument est un lieu.
function M.schema_de(defs, lieux) return schema_objet(defs, lieux or {}) end

-- Arguments d'un outil contre leur définition : { nom = { type = "number"|"string"|"enum"|"lieu"|"bool"|"vec"|
-- "textes"|"objet"|"objets", min, max, long, valeurs, requis, (objet :) champs, (objets :) element, ou cle et
-- variantes } }. Un vecteur est arrondi et borné coordonnée par coordonnée ; un objet est validé contre ses champs ;
-- une liste d'objets est bornée, chaque objet validé contre l'élément ou sa variante ; « textes » : une liste de
-- phrases, max au plus, de long octets chacune.
-- tolerant : « souple » pour un programme (bâtiment, ville) : un nombre trop grand est ramené à sa borne, une valeur
-- inconnue ou un élément bancal est laissé de côté. Avant, un matériau hors de la liste du jour, ou « volume : 0 », et
-- tout le dessin était perdu (vrais programmes du 2026-12-28, rejoués le 2026-12-31).
-- Renvoie les arguments propres (seuls les arguments connus), ou nil, erreur.
function M.valider_args(defs, args, tolerant)
	local souple = tolerant == "souple"
	if type(args) ~= "table" then return nil, "args doit être un objet" end
	local propres = {}
	for nom, d in pairs(defs) do
		local v = args[nom]
		if v == nil then
			if d.requis then return nil, "argument manquant : " .. nom end
		elseif d.type == "number" then
			if tolerant and type(v) == "string" then v = tonumber(v) or tonumber(v:match(":(%d+)$")) end -- « zone:6 »
			if type(v) ~= "number" or v ~= v then return nil, nom .. " doit être un nombre" end
			if d.serrer or souple and d.min and d.max then -- une taille : la plus proche permise
				v = math.max(d.min, math.min(d.max, v))
			end
			if (d.min and v < d.min) or (d.max and v > d.max) then
				return nil, ("%s hors bornes (%s à %s)"):format(nom, tostring(d.min), tostring(d.max))
			end
			propres[nom] = math.floor(v + 0.5)
		elseif d.type == "string" then
			if souple and type(v) ~= "string" then v = "" end
			if type(v) ~= "string" then return nil, nom .. " doit être un texte" end
			propres[nom] = M.nettoyer(v, d.max or 120)
		elseif d.type == "enum" then
			local ok = false
			for _, val in ipairs(d.valeurs) do ok = ok or v == val end
			-- tolerant (arguments d'un outil, jamais un programme) : facultatif et inconnu (« type : mine »), comme s'il
			-- n'avait rien dit ; un modèle sans grammaire (Groq) en invente
			if not ok and (d.requis or not tolerant) then
				return nil, ("%s : une valeur parmi %s"):format(nom, table.concat(d.valeurs, ", "))
			end
			propres[nom] = ok and v or nil
		elseif d.type == "textes" then -- liste de phrases courtes ; les vides sont retirées
			if tolerant and type(v) == "string" then v = { v } end
			if type(v) ~= "table" then return nil, nom .. " : une liste de textes" end
			if #v > d.max then return nil, ("%s : %d au plus"):format(nom, d.max) end
			local liste = {}
			for _, s in ipairs(v) do
				if type(s) ~= "string" then return nil, nom .. " : des textes seulement" end
				s = M.nettoyer(s, d.long)
				if s ~= "" then liste[#liste + 1] = s end
			end
			if d.requis and #liste == 0 then return nil, nom .. " : une liste non vide" end
			propres[nom] = liste
		elseif d.type == "lieu" then
			local x, y, z
			if type(v) == "string" then
				-- « 91,15,90 », « le filon en (8,-22,10) », « {91,15,90} », « {x=87, y=16, z=91} »
				local n = v:gsub('"?%f[%w][xyz]"?%s*[=:]%s*', "")
				local trois = "%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*"
				x, y, z = n:match("^" .. trois .. "$")
				if not x then x, y, z = n:match("[%({%[]" .. trois .. "[%)}%]]") end
			elseif type(v) == "table" then
				x, y, z = v[1], v[2], v[3]
			end
			x, y, z = tonumber(x), tonumber(y), tonumber(z)
			if x and y and z then v = { x = x, y = y, z = z } end
			if type(v) == "string" then
				propres[nom] = M.nettoyer(v, 40)
			elseif type(v) == "table" and type(v.x) == "number" and type(v.y) == "number" and type(v.z) == "number" then
				propres[nom] = { x = math.floor(v.x + 0.5), y = math.floor(v.y + 0.5), z = math.floor(v.z + 0.5) }
			else
				return nil, nom .. " doit être un repère, un bot, « ici » ou {x, y, z}"
			end
		elseif d.type == "bool" then
			if souple and type(v) ~= "boolean" then v = v == 1 or v == "true" or v == "oui" end
			if type(v) ~= "boolean" then return nil, nom .. " doit être vrai ou faux" end
			propres[nom] = v
		elseif d.type == "vec" then
			if type(v) ~= "table" then return nil, nom .. " doit être {x, y, z}" end
			local p = {}
			for _, k in ipairs({ "x", "y", "z" }) do
				local c = v[k]
				if type(c) ~= "number" or c ~= c then return nil, nom .. " doit être {x, y, z}" end
				if (d.min and c < d.min) or (d.max and c > d.max) then
					return nil, ("%s hors bornes (%s à %s)"):format(nom, tostring(d.min), tostring(d.max))
				end
				p[k] = math.floor(c + 0.5)
			end
			propres[nom] = p
		elseif d.type == "objet" then
			local propre, err = M.valider_args(d.champs, v, souple and tolerant or nil)
			if not propre and (d.requis or not souple) then return nil, nom .. " : " .. err end
			propres[nom] = propre
		elseif d.type == "objets" then
			if souple and not d.requis and (type(v) ~= "table" or #v == 0) then v = nil end
			if v ~= nil and (type(v) ~= "table" or #v == 0) then return nil, nom .. " : une liste non vide" end
			if v and #v > d.max and not souple then return nil, ("%s : %d au plus"):format(nom, d.max) end
			local liste = {}
			for i, o in ipairs(v or {}) do
				if souple and #liste >= d.max then break end
				local variante = d.element or (type(o) == "table" and type(o[d.cle]) == "string" and d.variantes[o[d.cle]])
				if not variante then return nil, ("%s n° %d : %s inconnu"):format(nom, i, tostring(d.cle)) end
				local propre, err = M.valider_args(variante, o, souple and tolerant or nil)
				if not propre and not souple then return nil, ("%s n° %d : %s"):format(nom, i, err) end
				if propre and d.cle then propre[d.cle] = o[d.cle] end
				liste[#liste + 1] = propre
				if souple and #liste == 0 and i == #v and d.requis then return nil, ("%s : %s"):format(nom, err) end
			end
			propres[nom] = v and liste or nil
		end
	end
	return propres
end

-- Ses actions d'après (« ensuite »), qu'il fera sans qu'on le rappelle : ENSUITE_MAX au plus, chacune validée comme la
-- première ; la première fausse coupe la suite. Ce qui n'est là que pour le renseigner, ou pour attendre, n'y a pas de
-- sens : sauté. Un détail : jamais une raison de refuser la décision.
M.ENSUITE_MAX = 7
local HORS_SUITE = { attendre = true, suivre = true, inventaire = true, observer = true, regarder = true,
	voir_commandes = true, parcourir_objets = true, chercher_recette = true, chercher_savoir = true, prospecter = true,
	etudier_terrain = true, etudier_trace = true, inspecter_ferme = true, inspecter_chantier = true,
	inspecter_machine = true, inspecter_ligne = true, inspecter_telesiege = true, noter_consigne = true,
	demander_validation = true, donner = true, voyager = true, se_promener = true }
local function ensuite(liste, outils)
	if type(liste) ~= "table" then return nil end
	local t = {}
	for _, a in ipairs(liste) do
		if #t >= M.ENSUITE_MAX or type(a) ~= "table" or type(a.outil) ~= "string" or not outils[a.outil] then break end
		if not HORS_SUITE[a.outil] then
			local args = M.valider_args(outils[a.outil].args or {}, a.args or {}, true)
			if not args then break end
			t[#t + 1] = { outil = a.outil, args = args }
		end
	end
	return #t > 0 and t or nil
end

-- Valide le texte brut renvoyé par le modèle. outils = { [nom] = définition } (les outils DISPONIBLES du bot).
-- decoder(texte) -> table ou erreur. Renvoie la décision propre, ou nil, erreur (pour la réparation).
function M.valider(brut, outils, decoder)
	if type(brut) ~= "string" or brut == "" then return nil, "réponse vide" end
	local ok, d = pcall(decoder, brut)
	if not ok or type(d) ~= "table" then return nil, "ce n'est pas un objet JSON valide" end
	if type(d.pensee) ~= "string" then return nil, "champ « pensee » manquant" end
	if type(d.action) ~= "table" or type(d.action.outil) ~= "string" then return nil, "champ « action.outil » manquant" end
	local def = outils[d.action.outil]
	if not def then return nil, "outil inconnu ou interdit : " .. M.nettoyer(d.action.outil, 40) end
	local args, err = M.valider_args(def.args or {}, d.action.args or {}, true)
	if not args then return nil, d.action.outil .. " : " .. err end
	local propre = { pensee = M.nettoyer(d.pensee, M.LIMITES.pensee), action = { outil = d.action.outil, args = args } }
	for _, champ in ipairs({ "dire", "a", "memoire" }) do
		if d[champ] ~= nil and type(d[champ]) ~= "string" then return nil, "champ « " .. champ .. " » : texte attendu" end
		propre[champ] = M.nettoyer(d[champ] or "", M.LIMITES[champ])
	end
	-- émotion montrée : un détail, jamais une raison de refuser ; humeur.montrer ignore une valeur inconnue
	if type(d.emotion) == "string" then propre.emotion = M.nettoyer(d.emotion, M.LIMITES.emotion) end
	if type(d.replique) == "string" then propre.replique = M.nettoyer(d.replique, M.LIMITES.replique) end
	propre.bizarre = d.bizarre == true or nil -- un détail aussi
	if d.action.outil ~= "attendre" then propre.ensuite = ensuite(d.ensuite, outils) end
	return propre
end

return M
