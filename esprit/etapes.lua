-- La prochaine étape concrète d'un métier (docs/SPEC.md §4.4) : un mineur lisait « ta mine t'attend », les autres
-- « feuillette les objets de ton métier » ; les mineurs étaient dégourdis, pas les autres (elle, le 2026-12-30).
-- Des faits (ce qu'il a, ce qui lui manque, où ça se trouve) et les outils qui y servent ; à lui de choisir. Lecture
-- seule. M.invitation(bot) -> une phrase, ou nil : rien de particulier à lui dire.
local M = {}

local OUVERT = " À toi de choisir. Ce qui manque se cherche (explorer, à pied) ou se fabrique : n'attends pas les bras "
	.. "croisés."

local ferme, ateliers, elevage
function M.init(f, a, e) ferme, ateliers, elevage = f, a, e return M end -- outils/ferme.lua, machines.lua, elevage.lua

-- Ce qu'il n'a pas encore pour élever, et comment l'avoir (administratrice, 2027-01-01 : « il ne prend pas
-- d'initiative : demander du fer pour des seaux, chercher de l'eau, capturer les poules au lasso »).
local function eleveur(bot)
	if not elevage or not elevage.disponible() then return "" end
	local t = {}
	if #ferme.fiches(bot, "enclos") == 0 then
		t[1] = "Tu n'as toujours pas d'enclos : construire_enclos fait les clôtures et le portillon avec le bois de ton sac "
			.. "(six à huit troncs de la même sorte : abattre) et trouve la place, près des bêtes que tu vois."
	else
		t[1] = "Ton enclos attend des bêtes : capturer (au lasso ou au filet), ou apprivoiser puis conduire."
	end
	if not elevage.a_un_seau(bot) then
		local r = elevage.recette("bucket:bucket_empty")
		t[#t + 1] = ("Il te manque un seau : sans lui, ni eau pour un champ, ni lait. %sL'acier se demande aux mineurs "
			.. "(commander), puis fabriquer ; l'eau, tu la puises à la mare en faisant le champ."):format(r and "Il faut " .. r
			.. ". " or "")
	end
	if not amebots.betes.prise(bot) then
		local l, n = elevage.recette("mobs:lasso"), elevage.recette("mobs:net")
		if l or n then
			t[#t + 1] = "Pour attraper les bêtes : " .. (l and "un lasso (" .. l .. ")" or "") .. (l and n and " ou " or "")
				.. (n and "un filet, assez pour les poules (" .. n .. ")" or "") .. "."
		end
	end
	return " " .. table.concat(t, " ")
end

local function fermier(bot)
	if not ferme.disponible() then return nil end
	local houe, champs = amebots.actions.houe(bot) ~= nil, ferme.fiches(bot, "champs")
	if #champs == 0 and not houe then
		return "Tu n'as pas encore de champ, et il te faut une binette. Elle se fait en bois : abattre des arbres ou des "
			.. "bambous (même loin, tu marches jusqu'à eux), puis fabriquer. En chemin, cueillir des graines."
	end
	if #champs == 0 then
		return "Tu as ta binette, pas encore de champ : amenager_champ trouve le pré le plus proche ; des graines, ça se "
			.. "trouve (cueillir)." .. eleveur(bot)
	end
	return ("Tu as %d champ(s) : inspecter_ferme dit ce qui est mûr (recolter) ou libre (semer) ; il manque des "
		.. "graines : cueillir."):format(#champs) .. eleveur(bot)
end

local function treuil(bot)
	local l
	for _, x in ipairs(amebots.telesiege.lignes(bot)) do if not x.essayee then l = l or x end end
	if l then
		return ("Ton télésiège « %s » n'est pas fini. La suite : %s."):format(l.nom, not l.batie and "construire_telesiege"
			or not l.motorisee and "motoriser" or "piloter_telesiege (marche), puis poser_sieges")
	end
	if #amebots.telesiege.lignes(bot) > 0 then
		return "Tes télésièges tournent : inspecter_telesiege, entretenir ; ou un nouveau tracé (etudier_trace)."
	end
	return "Tu n'as pas encore de télésiège : etudier_trace entre deux lieux te dit s'il passe et le matériel ; "
		.. "fabrique ce que tu peux, commande l'acier aux mineurs, et tracer_telesiege."
end

local function cheminot(bot)
	local lignes = amebots.voie.lignes(bot)
	if #lignes > 0 then
		return ("Ta ligne « %s » : inspecter_ligne dit ce qui lui manque ; puis poser_voie, poser_element, "
			.. "mettre_en_service."):format(lignes[#lignes].nom)
	end
	return "Tu n'as pas encore de ligne : tracer_ligne entre deux lieux te dit le parcours et le matériel ; fabrique "
		.. "ce que tu peux, commande l'acier aux mineurs, et poser_voie avance par morceaux."
end

local function ingenieur(bot)
	local prevues = {}
	for _, f in pairs(ateliers.carnet(bot).liste) do
		if (f.etat or "conçue") == "conçue" then prevues[#prevues + 1] = f end
	end
	table.sort(prevues, function(a, b) return a.id < b.id end)
	if prevues[1] then
		return ("Ton installation n° %d « %s » est conçue, pas montée : fabrique ses pièces, commande le métal aux "
			.. "mineurs, puis construire_installation."):format(prevues[1].id, prevues[1].nom)
	end
	return "Invente une installation utile à tous (concevoir_installation) : elle te dira ses pièces ; "
		.. "ou pose une première "
		.. "machine (poser_machine), que tu fabriques toi-même."
end

local function batisseuse()
	return "Une idée à toi : concevoir_batiment la dessine et la bâtit d'un trait, près du lieu que tu dis ; la place "
		.. "et le terrain se préparent seuls. De quoi manquent la base, ou un collègue ?"
end

-- Le métier se lit à ses outils, comme partout.
local METIERS = { { "semer", fermier }, { "etudier_trace", treuil }, { "tracer_ligne", cheminot },
	{ "concevoir_installation", ingenieur }, { "concevoir_batiment", batisseuse } }

function M.invitation(bot)
	local defs = amebots.esprit.outils(amebots.fiches.par_nom[bot]).defs -- le mod qu'il faut est peut-être absent
	for _, m in ipairs(METIERS) do
		if defs[m[1]] then
			local dit = m[2](bot)
			return dit and dit .. OUVERT
		end
	end
end

return M
