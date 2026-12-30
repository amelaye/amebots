-- S'approcher pour parler (docs/SPEC.md §6.8, demande de l'administratrice) : un bot va vers celui à qui il parle,
-- s'arrête à deux pas, et ils se regardent ; vers un groupe, il rejoint le cercle. Seul le trajet est fait ici : jamais
-- un travail n'est interrompu (qui est occupé parle de loin), et corps/deplacement.lua garde toutes ses règles
-- (territoire, zones de travail, jamais chez un humain). Le chemin est vérifié AVANT de partir : une rencontre
-- impossible n'est pas une faute, elle ne compte donc pas comme un refus.
local M = {}

M.LOIN = 16          -- au-delà, on se parle de loin (l'administratrice : 32, c'est trop)
local PAS = 2        -- à deux blocs l'un de l'autre
local CERCLE = 4     -- un groupe : ceux qui sont à 4 blocs au plus de celui à qui il parle
local PRES = 4       -- et jamais plus loin que cela de celui-là (sinon des bots épars passaient pour un cercle)
local ESSAIS = 2     -- places essayées (un calcul de chemin chacune)
local PATIENCE = 20  -- secondes d'attente au plus avant de parler quand même

-- Logique pure ------------------------------------------------------------------------------------------------

-- Le groupe à rejoindre : celui à qui il parle (`principal`, ou le plus proche de `ici`), et ceux qui l'entourent.
-- positions : { { nom, pos } … }. Renvoie son centre, son rayon, ses membres et la place de celui à qui il parle ; ou
-- nil si personne n'est assez près.
function M.groupe(ici, positions, principal)
	local lui, d
	for _, p in ipairs(positions) do
		local dq = vector.distance(ici, p.pos)
		local convient = p.nom == principal or (not principal and (not d or dq < d))
		if convient and dq <= M.LOIN then lui, d = p, dq end
	end
	if not lui then return nil end
	local membres, places, somme = { lui.nom }, { lui.pos }, lui.pos
	for _, p in ipairs(positions) do
		if p.nom ~= lui.nom and vector.distance(lui.pos, p.pos) <= CERCLE then
			membres[#membres + 1], places[#places + 1] = p.nom, p.pos
			somme = vector.add(somme, p.pos)
		end
	end
	local centre, rayon = vector.multiply(somme, 1 / #places), 0
	for _, q in ipairs(places) do rayon = math.max(rayon, vector.distance(centre, q)) end
	return centre, rayon, membres, lui.pos
end

-- Cases à `r` blocs de `centre`, de la plus proche de `ici` à la plus lointaine (ordre déterministe).
function M.autour(centre, ici, r)
	local t, vues = {}, {}
	for k = 0, 15 do
		local a = k * math.pi / 8
		local p = { x = math.floor(centre.x + r * math.cos(a) + 0.5), y = math.floor(centre.y + 0.5),
			z = math.floor(centre.z + r * math.sin(a) + 0.5) }
		local cle = p.x .. "," .. p.z
		if not vues[cle] then
			vues[cle] = true
			p.d = (p.x - ici.x) ^ 2 + (p.z - ici.z) ^ 2
			t[#t + 1] = p
		end
	end
	table.sort(t, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	return t
end

-- Dans le jeu -------------------------------------------------------------------------------------------------
local en_route = {} -- [bot] = { trajet = son déplacement, rdv = { reste = nombre de bots attendus } }

local pieds = amebots.aides.pieds

local function occupe(bot)
	return amebots.taches.en_cours[bot] ~= nil or amebots.deplacement.en_cours[bot] ~= nil
		or not amebots.etat.actif(amebots.e, bot)
end

-- Il se tourne vers un autre, sauf s'il travaille ou marche.
function M.regarder(bot, autre)
	local moi, lui = amebots.presence.entite.objet(bot), amebots.presence.entite.objet(autre)
	if not moi or not lui or occupe(bot) then return end
	local a, b = moi:get_pos(), lui:get_pos()
	if a.x ~= b.x or a.z ~= b.z then moi:set_yaw(math.atan2(a.x - b.x, b.z - a.z)) end
end

-- `bot` parle à `autres` : ils le regardent, il regarde le premier.
local function se_regarder(bot, autres)
	for _, autre in ipairs(autres) do M.regarder(autre, bot) end
	if autres[1] then M.regarder(bot, autres[1]) end
end

-- Quelqu'un (bot ou joueur) est-il déjà à cette place, ou tout contre ?
local function prise(bot, p)
	for _, f in ipairs(amebots.fiches.liste) do
		local q = f.nom ~= bot and pieds(f.nom)
		if q and vector.distance(p, q) < 1.5 then return true end
	end
	for _, j in ipairs(core.get_connected_players()) do
		if vector.distance(p, j:get_pos()) < 1.5 then return true end
	end
	return false
end

-- Où se tenir pour remettre quelque chose à un bot en `centre` : la case la plus proche, à deux pas de lui, où l'on
-- tient debout et où personne n'est (sinon le livreur entrait dans le corps de l'autre, constaté au J8), ou nil.
function M.a_cote(bot, centre)
	local ici, libre = pieds(bot), amebots.deplacement.libre
	for _, p in ipairs(ici and M.autour(centre, ici, 2) or {}) do
		if libre(p) and not libre({ x = p.x, y = p.y - 1, z = p.z }) and not prise(bot, p)
				and amebots.zones.circule(bot, p) then
			return p
		end
	end
end

-- Où se tenir près de quelqu'un en `centre`, qu'il suit (corps/suite.lua) : trois places au plus, la plus proche de lui
-- d'abord, même hors de ses zones.
function M.pres_de(bot, centre)
	local ici, libre, t = pieds(bot), amebots.deplacement.libre, {}
	for r = 2, 3 do
		for _, p in ipairs(ici and M.autour(centre, ici, r) or {}) do
			for _, dy in ipairs({ 0, -1, 1 }) do
				local q = { x = p.x, y = p.y + dy, z = p.z }
				if #t < 3 and libre(q) and not libre({ x = q.x, y = q.y - 1, z = q.z }) and not prise(bot, q) then
					t[#t + 1] = q
					break
				end
			end
		end
	end
	return t
end

-- `bot` part se placer à `r` blocs de `centre`, tout près de `lui` (une position). Renvoie vrai s'il est en route.
local function partir(bot, centre, r, rdv, arrive, lui)
	local ici = pieds(bot)
	if not ici or occupe(bot) or vector.distance(ici, centre) > M.LOIN then return false end
	local zones, essais = amebots.zones, 0
	for _, p in ipairs(M.autour(centre, ici, r)) do
		if essais >= ESSAIS then return false end
		if (not zones.a_des_zones(bot) or zones.circule(bot, p)) and not prise(bot, p)
				and (not lui or vector.distance(p, lui) <= PRES) then
			essais = essais + 1
			if amebots.deplacement.chemin(bot, ici, p, "marche") then
				local moi = { rdv = rdv }
				local parti = amebots.deplacement.aller(bot, p, "marche", function()
					rdv.reste = rdv.reste - 1
					if en_route[bot] == moi then en_route[bot] = nil end
					arrive()
				end)
				if parti then
					rdv.reste = rdv.reste + 1
					moi.trajet = amebots.deplacement.en_cours[bot]
					en_route[bot] = moi
				end
				return parti
			end
		end
	end
	return false
end

-- `bot` s'adresse à `autres` (noms de bots) : il va vers eux. Sinon, à deux : l'autre vient à lui, ou ils se retrouvent
-- à la base. Sinon ils se parlent de loin. principal (facultatif) : celui à qui il parle parmi eux.
-- Renvoie "la", "en route" ou "de loin".
function M.vers(bot, autres, principal)
	local ici, positions = pieds(bot), {}
	for _, nom in ipairs(autres) do
		local p = nom ~= bot and pieds(nom)
		if p then positions[#positions + 1] = { nom = nom, pos = p } end
	end
	if not ici or #positions == 0 then return "de loin" end
	local function arrive() se_regarder(bot, autres) end
	local centre, rayon, membres, lui = M.groupe(ici, positions, principal)
	if not centre then return "de loin" end
	local r = math.max(PAS, rayon + 1)
	if vector.distance(ici, centre) <= r + 1.5 and vector.distance(ici, lui) <= PRES then
		se_regarder(bot, membres)
		return "la"
	end
	local venue = { reste = 0 }
	if partir(bot, centre, r, venue, arrive, lui) then return "en route" end
	if #positions == 1 and partir(positions[1].nom, ici, PAS, venue, arrive) then
		en_route[bot] = { rdv = venue } -- il l'attend pour parler
		return "en route"
	end
	local base = amebots.zones.reperes().base or amebots.presence.place_base(bot)
	if #positions == 1 and base and not occupe(bot) and not occupe(positions[1].nom) then
		local rdv = { reste = 0 }
		-- l'un puis l'autre : si le deuxième ne peut pas venir, le premier est au moins à la base commune
		if partir(bot, base, PAS, rdv, arrive) then
			partir(positions[1].nom, base, PAS + 1, rdv, arrive)
			return "en route"
		end
	end
	se_regarder(bot, autres)
	return "de loin"
end

M.se_regarder = se_regarder

-- `bot` vient manger près de `centre` (esprit/pause.lua), d'aussi loin que la ville. La carte est lue en tâche de fond,
-- le chemin vérifié avant de partir : un repas impossible n'est pas une faute. arrive() : une fois là, ou s'il renonce
-- en route. Renvoie vrai s'il vient.
function M.a_table(bot, centre, arrive)
	local ici = pieds(bot)
	if not ici or occupe(bot) then return false end
	if vector.distance(ici, centre) <= PRES then
		core.after(0, arrive)
		return true
	end
	amebots.deplacement.eveiller(ici, centre, "marche", function()
		local essais = 0
		for _, p in ipairs(not occupe(bot) and M.autour(centre, ici, PAS) or {}) do
			if essais >= ESSAIS then break end
			if (not amebots.zones.a_des_zones(bot) or amebots.zones.circule(bot, p)) and not prise(bot, p) then
				essais = essais + 1
				if amebots.deplacement.chemin(bot, ici, p, "marche")
						and amebots.deplacement.aller(bot, p, "marche", arrive) then return end
			end
		end
		arrive()
	end)
	return true
end

-- Celui à qui il parle, et ceux qui sont autour de lui : il rejoint leur cercle.
function M.entourage(bot, cible)
	local ici, t = pieds(cible), { cible }
	if not ici then return t end
	for _, f in ipairs(amebots.fiches.liste) do
		local p = f.nom ~= bot and f.nom ~= cible and pieds(f.nom)
		if p and vector.distance(ici, p) <= CERCLE then t[#t + 1] = f.nom end
	end
	return t
end

-- Une action commence : il laisse là sa conversation et y va.
function M.cesser(bot)
	local r = en_route[bot]
	en_route[bot] = nil
	if r and r.trajet and amebots.deplacement.en_cours[bot] == r.trajet then amebots.deplacement.annuler(bot) end
end

-- Appelle f() quand il est arrivé près de l'autre (tout de suite s'il n'est pas en route), au plus tard après PATIENCE.
function M.quand_la(bot, f)
	local r = en_route[bot]
	local attendu = 0
	local function voir()
		if not r or r.rdv.reste <= 0 or attendu >= PATIENCE then
			if en_route[bot] == r then en_route[bot] = nil end
			return f()
		end
		attendu = attendu + 0.5
		core.after(0.5, voir)
	end
	voir()
end

return M
