-- Décision du modèle (docs/OUTILS.md §1) : schéma envoyé à Ollama, validation, nettoyage. Logique pure.
-- La sortie du modèle est HOSTILE par défaut (CLAUDE.md §3.8) : JSON validé, outil dans la liste du bot, arguments
-- bornés et typés, textes nettoyés. Jamais exécutée comme code ni comme commande de chat.
local M = {}

M.LIMITES = { pensee = 120, dire = 240, a = 40, memoire = 200 }

-- Coupe une chaîne UTF-8 à max octets sans casser un caractère.
local function couper(s, max)
	if #s <= max then return s end
	local i = max
	while i > 0 and s:byte(i + 1) and s:byte(i + 1) >= 0x80 and s:byte(i + 1) < 0xC0 do i = i - 1 end
	return s:sub(1, i)
end

-- Texte du modèle ou d'un joueur, avant tout usage : sans séquences d'échappement ni caractères de contrôle, espaces
-- réduits, jamais une commande (« / » ou « . » en tête retirés), borné.
function M.nettoyer(texte, max)
	local s = tostring(texte or "")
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
-- Jamais de liste vide : le moteur écrit une table vide en null, schéma refusé.
local function schema_arg(d, lieux)
	if d.type == "number" then return { type = "number" } end
	if d.type == "string" then return { type = "string", maxLength = d.max } end
	if d.type == "enum" then return { type = "string", enum = d.valeurs } end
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
		local args = { type = "object", additionalProperties = false }
		local noms = {}
		for n in pairs(defs[nom].args or {}) do noms[#noms + 1] = n end
		table.sort(noms)
		for _, n in ipairs(noms) do
			local d = defs[nom].args[n]
			args.properties = args.properties or {}
			args.properties[n] = schema_arg(d, lieux)
			if d.requis then
				args.required = args.required or {}
				args.required[#args.required + 1] = n
			end
		end
		variantes[#variantes + 1] = { type = "object", required = { "outil", "args" }, additionalProperties = false,
			properties = { outil = { type = "string", enum = { nom } }, args = args } }
	end
	return { anyOf = variantes }
end

function M.schema(outils, repondre, defs, lieux)
	return {
		type = "object",
		required = repondre and { "pensee", "dire", "action" } or { "pensee", "action" },
		properties = {
			pensee = { type = "string" }, dire = repondre and { type = "string", minLength = 2 } or { type = "string" },
			a = { type = "string" },
			memoire = { type = "string" },
			action = schema_action(outils, defs, lieux),
		},
	}
end

-- Arguments d'un outil contre leur définition : { nom = { type = "number"|"string"|"enum"|"lieu", min, max, valeurs,
-- requis } }.
-- Renvoie les arguments propres (seuls les arguments connus), ou nil, erreur.
function M.valider_args(defs, args)
	if type(args) ~= "table" then return nil, "args doit être un objet" end
	local propres = {}
	for nom, d in pairs(defs) do
		local v = args[nom]
		if v == nil then
			if d.requis then return nil, "argument manquant : " .. nom end
		elseif d.type == "number" then
			if type(v) ~= "number" or v ~= v then return nil, nom .. " doit être un nombre" end
			if (d.min and v < d.min) or (d.max and v > d.max) then
				return nil, ("%s hors bornes (%s à %s)"):format(nom, tostring(d.min), tostring(d.max))
			end
			propres[nom] = math.floor(v + 0.5)
		elseif d.type == "string" then
			if type(v) ~= "string" then return nil, nom .. " doit être un texte" end
			propres[nom] = M.nettoyer(v, d.max or 120)
		elseif d.type == "enum" then
			local ok = false
			for _, val in ipairs(d.valeurs) do ok = ok or v == val end
			if not ok then return nil, ("%s : une valeur parmi %s"):format(nom, table.concat(d.valeurs, ", ")) end
			propres[nom] = v
		elseif d.type == "lieu" then
			if type(v) == "string" then
				propres[nom] = M.nettoyer(v, 40)
			elseif type(v) == "table" and type(v.x) == "number" and type(v.y) == "number" and type(v.z) == "number" then
				propres[nom] = { x = math.floor(v.x + 0.5), y = math.floor(v.y + 0.5), z = math.floor(v.z + 0.5) }
			else
				return nil, nom .. " doit être un repère, un bot, « ici » ou {x, y, z}"
			end
		end
	end
	return propres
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
	local args, err = M.valider_args(def.args or {}, d.action.args or {})
	if not args then return nil, d.action.outil .. " : " .. err end
	local propre = { pensee = M.nettoyer(d.pensee, M.LIMITES.pensee), action = { outil = d.action.outil, args = args } }
	for _, champ in ipairs({ "dire", "a", "memoire" }) do
		if d[champ] ~= nil and type(d[champ]) ~= "string" then return nil, "champ « " .. champ .. " » : texte attendu" end
		propre[champ] = M.nettoyer(d[champ] or "", M.LIMITES[champ])
	end
	return propre
end

return M
