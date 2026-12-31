-- La prochaine étape concrète d'un métier (docs/SPEC.md §4.4) : un mineur lisait « ta mine t'attend », les autres
-- « feuillette les objets de ton métier » ; les mineurs étaient dégourdis, pas les autres (elle, le 2026-12-30).
-- Des faits (ce qu'il a, ce qui lui manque, où ça se trouve) et les outils qui y servent ; à lui de choisir. Lecture
-- seule. M.invitation(bot) -> une phrase, ou nil : rien de particulier à lui dire.
local M = {}

local OUVERT = " À toi de choisir. Ce qui manque se cherche (explorer, à pied) ou se fabrique : n'attends pas les bras "
	.. "croisés."

local ferme, ateliers
function M.init(f, a) ferme, ateliers = f, a return M end -- outils/ferme.lua, outils/machines.lua

local function fermier(bot)
	if not ferme.disponible() then return nil end
	local houe, champs = amebots.actions.houe(bot) ~= nil, ferme.fiches(bot, "champs")
	if #champs == 0 and not houe then
		return "Tu n'as pas encore de champ, et il te faut une binette. Elle se fait en bois : abattre des arbres ou des "
			.. "bambous (même loin, tu marches jusqu'à eux), puis fabriquer. En chemin, cueillir des graines."
	end
	if #champs == 0 then
		return "Tu as ta binette, pas encore de champ : trouve un pré (ouvrir_zone, ferme), puis amenager_champ ; des "
			.. "graines, ça se trouve (cueillir)."
	end
	return ("Tu as %d champ(s) : inspecter_ferme dit ce qui est mûr (recolter) ou libre (semer) ; il manque des "
		.. "graines : cueillir. Des bêtes sauvages s'apprivoisent (apprivoiser), puis se clôturent "
		.. "(construire_enclos)."):format(#champs)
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
	return "Une idée à toi : concevoir_batiment la dessine et la bâtit d'un trait, près du lieu que tu dis ; la place, la "
		.. "zone et le terrain se préparent seuls. De quoi manquent la base, ou un collègue ?"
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
