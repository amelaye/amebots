-- Outils de voyage d'Archi (docs/OUTILS.md §5.6, docs/SPEC.md §12.6) : voyager (téléportation vers une destination de
-- l'administratrice), se_promener (aller voir un bâtiment qu'elle ne connaît pas encore, l'étudier, en retenir une
-- ambiance). Étudier, c'est lire : rien n'est touché. Le choix du bâtiment, le chemin à pied et la lecture des
-- matériaux
-- sont faits ici ; ce qu'elle en pense vient de son œil (esprit/oeil.lua), ce qu'elle en garde va dans son carnet.
local mp = amebots.modpath
local terrain = dofile(mp .. "/plans/terrain.lua")
local M = {}
local S = core.get_translator("amebots")
local AUTOUR, HAUT, BAS = 44, 48, 8 -- blocs regardés autour d'elle
local PAS = 2                       -- une colonne sur deux
local CASES_MIN = 14                -- en dessous, ce n'est pas un bâtiment
local COTE_MAX = 40

local conception
function M.init(c) conception = c return M end

local pieds = amebots.aides.position

-- Le nom du matériau d'un nœud, même taillé (moreblocks:slope_brick_outer -> default:brick).
local blocs_de
local function materiau(nom)
	if not blocs_de then
		blocs_de = {}
		local scie = rawget(_G, "circular_saw")
		for bloc, s in pairs(scie and scie.known_nodes or {}) do blocs_de[s[1] .. ":" .. s[2]] = bloc end
	end
	local d = core.registered_nodes[nom]
	if d and (d.drawtype == nil or d.drawtype == "normal") then return nom end
	local mod, fin = nom:match("^([^:]+):%a+_(.+)$")
	while fin do
		local b = blocs_de[mod .. ":" .. fin] or (core.registered_nodes["default:" .. fin] and "default:" .. fin)
		if b then return b end
		fin = fin:match("^(.+)_[^_]+$")
	end
end

-- Bâtiments autour d'un point : amas de colonnes couvertes d'un bloc façonné, au moins 4 au-dessus de la rue.
function M.batiments(p, dedans)
	local a = { x = math.floor(p.x) - AUTOUR, y = math.floor(p.y) - BAS, z = math.floor(p.z) - AUTOUR }
	local b = { x = a.x + 2 * AUTOUR, y = a.y + BAS + HAUT, z = a.z + 2 * AUTOUR }
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(a, b)
	local zone, data, bati = VoxelArea:new({ MinEdge = e1, MaxEdge = e2 }), vm:get_data(), {}
	local function est_bati(c)
		if bati[c] == nil then
			local d = core.registered_nodes[core.get_name_from_content_id(c)]
			bati[c] = d ~= nil and d.walkable ~= false and not terrain.naturel(d) and (d.liquidtype or "none") == "none"
		end
		return bati[c]
	end
	local cases = {}
	for x = a.x, b.x, PAS do for z = a.z, b.z, PAS do
		if dedans({ x = x, z = z }) then
			for y = b.y, math.floor(p.y) + 4, -1 do
				local c = data[zone:index(x, y, z)]
				if c ~= core.CONTENT_AIR and c ~= core.CONTENT_IGNORE then
					if est_bati(c) then cases[x .. "," .. z] = { x, y, z } end
					break
				end
			end
		end
	end end
	local t = {}
	for x = a.x, b.x, PAS do for z = a.z, b.z, PAS do -- ordre stable
		local depart = cases[x .. "," .. z]
		if depart then
			local pile, amas = { depart }, { x0 = x, x1 = x, z0 = z, z1 = z, y1 = depart[2], n = 0 }
			cases[x .. "," .. z] = nil
			while #pile > 0 do
				local q = table.remove(pile)
				amas.n = amas.n + 1
				amas.x0, amas.x1 = math.min(amas.x0, q[1]), math.max(amas.x1, q[1])
				amas.z0, amas.z1, amas.y1 = math.min(amas.z0, q[3]), math.max(amas.z1, q[3]), math.max(amas.y1, q[2])
				for _, d in ipairs({ { PAS, 0 }, { -PAS, 0 }, { 0, PAS }, { 0, -PAS } }) do
					local k = (q[1] + d[1]) .. "," .. (q[3] + d[2])
					if cases[k] then pile[#pile + 1] = cases[k]; cases[k] = nil end
				end
			end
			if amas.n >= CASES_MIN then
				amas.x, amas.z = math.floor((amas.x0 + amas.x1) / 2), math.floor((amas.z0 + amas.z1) / 2)
				amas.cle = math.floor(amas.x / 8) .. "," .. math.floor(amas.z / 8)
				t[#t + 1] = amas
			end
		end
	end end
	table.sort(t, function(u, v)
		local du, dv = (u.x - p.x) ^ 2 + (u.z - p.z) ^ 2, (v.x - p.x) ^ 2 + (v.z - p.z) ^ 2
		if du ~= dv then return du < dv end
		return u.cle < v.cle
	end)
	return t
end

-- Matériaux d'un bâtiment, par rôle, d'après la place des blocs : le plus haut de chaque colonne est le toit, le pied
-- la
-- base, le reste les murs (le second fait l'accent). noeuds : sortie de oeil.lire_zone ; rue : hauteur du sol.
function M.etudier(noeuds, rue)
	local dessus, votes = {}, { toit = {}, base = {}, mur = {}, verre = {}, lumiere = {} }
	for _, n in ipairs(noeuds) do
		local k = n[1] .. "," .. n[3]
		if not dessus[k] or n[2] > dessus[k][2] then dessus[k] = n end
	end
	local pentes, total, haut = 0, 0, rue
	for _, n in ipairs(noeuds) do
		local d = core.registered_nodes[n[4]] or {}
		if not terrain.naturel(d) and d.walkable ~= false then
			total, haut = total + 1, math.max(haut, n[2])
			if n[4]:find("slope_") or n[4]:find("stair_") then pentes = pentes + 1 end
			local role
			if (d.light_source or 0) >= 8 then role = "lumiere" elseif (d.drawtype or ""):find("^glasslike") then role = "verre"
			elseif dessus[n[1] .. "," .. n[3]] == n and n[2] > rue + 3 then role = "toit"
			elseif n[2] <= rue + 1 then role = "base" else role = "mur" end
			local m = (role == "verre" or role == "lumiere") and n[4] or materiau(n[4])
			if m then votes[role][m] = (votes[role][m] or 0) + 1 end
		end
	end
	local function rangs(v)
		local t = {}
		for m, c in pairs(v) do t[#t + 1] = { m, c } end
		table.sort(t, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
		return t
	end
	local mur = rangs(votes.mur)
	local r = { mur = mur[1] and mur[1][1], accent = mur[2] and mur[2][1], mur2 = mur[3] and mur[3][1] }
	for _, role in ipairs({ "toit", "base", "verre", "lumiere" }) do
		local t = rangs(votes[role])
		r[role] = t[1] and t[1][1]
	end
	return r, { haut = haut - rue, pentes = total > 0 and pentes / total or 0, blocs = total }
end

-- Une place d'où regarder, à pied, devant le bâtiment : le côté le plus proche d'abord.
local function places(p, m)
	local t = {}
	for _, c in ipairs({ { m.x, m.z0 - 7 }, { m.x, m.z1 + 7 }, { m.x0 - 7, m.z }, { m.x1 + 7, m.z } }) do
		t[#t + 1] = { x = c[1], y = math.floor(p.y + 0.5), z = c[2] }
	end
	table.sort(t, function(a, b) return vector.distance(a, p) < vector.distance(b, p) end)
	return t
end

M.liste = { "voyager", "se_promener" }
M.defs = {
	voyager = {
		args = { destination = { type = "enum", valeurs = {}, requis = true } }, -- valeurs : amebots_voyages
		ligne = "voyager(destination) — partir en ville si on te l'a demandé (rentrer)",
		executer = function(bot, args, fini, ctx)
			-- le téléport, c'est pour les demandes des humains (administratrice, 2026-12-28)
			local statut = ctx and ctx.meta and ctx.meta.statut
			if statut ~= "ADMIN" and statut ~= "CONFIANCE" then
				return { ok = false, resume = "tu ne pars que si la Reine ou un joueur de confiance te le demande",
					duree = "instant" }
			end
			local d = amebots.voyage.destination(args.destination)
			if not d then return { ok = false, resume = "destination inconnue", duree = "instant" } end
			if amebots.voyage.visite(bot) then return { ok = false, resume = "tu y es déjà", duree = "instant" } end
			amebots.voyage.partir(bot, d, function(ok, raison)
				fini(ok, ok and ("te voilà à %s ; promène-toi (se_promener), regarde, ne touche à rien ; rentrer pour "
					.. "revenir"):format(d.nom) or raison)
			end)
			return { ok = true, resume = "tu pars pour " .. d.nom, duree = "tache" }
		end,
	},
	se_promener = {
		args = {},
		ligne = "se_promener() — en voyage : étudier un bâtiment",
		executer = function(bot, _, fini)
			local v, p = amebots.voyage.visite(bot), pieds(bot)
			if not v or not p then return { ok = false, resume = "tu n'es pas en voyage : voyager d'abord",
				duree = "instant" } end
			local connus, choix = conception.vus(bot), nil
			for _, m in ipairs(M.batiments(p, function(q) return amebots.voyage.en_visite(bot, q) end)) do
				if not connus[m.cle] then choix = m break end
			end
			if not choix then
				return { ok = true, resume = "tu as déjà étudié tout ce qui se voit d'ici ; va un peu plus loin (aller)",
					duree = "instant" }
			end
			local function etudier()
				local ici = pieds(bot)
				if not ici then return fini(false, S("interrompu")) end
				local rue = math.floor(ici.y)
				local a = { x = math.max(choix.x0 - 2, choix.x - COTE_MAX / 2), y = rue - 1,
					z = math.max(choix.z0 - 2, choix.z - COTE_MAX / 2) }
				local b = { x = math.min(choix.x1 + 2, choix.x + COTE_MAX / 2), y = choix.y1 + 1,
					z = math.min(choix.z1 + 2, choix.z + COTE_MAX / 2) }
				local noeuds = amebots.oeil.lire_zone(a, b)
				local materiaux, faits = M.etudier(noeuds, rue)
				local ambiance = conception.apprendre(bot, v.nom, materiaux)
				local dit = ("un bâtiment de %d × %d, %d de haut%s"):format(choix.x1 - choix.x0 + 1, choix.z1 - choix.z0 + 1,
					faits.haut, faits.pentes > 0.12 and ", plein de pentes et d'escaliers" or "")
				local azimut = math.deg(math.atan2(ici.x - choix.x, -(ici.z - choix.z)))
				amebots.oeil.regarder(bot, noeuds, { azimut = azimut, hauteur = 20 }, ("%s, à %s, que tu étudies pour apprendre : "
					.. "bien = ce qui le rend beau ; reprendre = ce que tu ferais autrement chez toi"):format(dit, v.nom), function(r)
						conception.noter_vu(bot, { cle = choix.cle, lieu = v.nom, vois = r and r.vois or dit,
							bien = r and r.bien and r.bien[1] or nil, ambiance = ambiance })
						fini(true, ("tu as étudié %s%s%s"):format(dit, r and " ; tu vois : " .. amebots.oeil.dire(r) or "",
							ambiance and (" ; ambiance « %s » dans ton carnet"):format(ambiance) or ""))
					end)
			end
			-- à pied jusque devant, si un chemin y mène ; sinon elle regarde d'où elle est
			local liste, i = places(p, choix), 0
			local function essayer()
				i = i + 1
				if not liste[i] then return etudier() end
				if amebots.voyage.en_visite(bot, liste[i]) and amebots.deplacement.chemin(bot, p, liste[i], "marche") then
					return amebots.deplacement.aller(bot, liste[i], "marche", etudier)
				end
				essayer()
			end
			essayer()
			return { ok = true, resume = "tu vas voir un bâtiment de plus près", duree = "tache" }
		end,
	},
}

function M.disponible()
	M.defs.voyager.args.destination.valeurs = amebots.voyage.destinations()
	return #M.defs.voyager.args.destination.valeurs > 0
end

return M
