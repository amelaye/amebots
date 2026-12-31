-- La place d'un chantier d'Archi (docs/OUTILS.md §5.11 ; administratrice, 2026-12-31 : « Archi parle mais ne pose
-- rien », « enlève les bloquantes »). Elle dit quoi bâtir, et près d'où ; le reste est de la routine, le modèle n'y
-- pense pas : le terrain libre le plus proche, la zone à la bonne taille, l'aplanissement, puis le chantier. Avant, il
-- fallait cinq ou six décisions de suite, et la première erreur de taille faisait tout perdre (42 vraies décisions le
-- 2026-12-28, pas un bloc posé). Chaque bloc passe par garde.lua, comme toujours.
local orienter = dofile(amebots.modpath .. "/plans/orienter.lua")
local communs = dofile(amebots.modpath .. "/outils/communs.lua")
local M = {}
local S = core.get_translator("amebots")
local aides = amebots.aides
local texte, refus = aides.texte, aides.refus

local MARGE = 1                    -- blocs autour du bâtiment
local LOIN = 60                    -- rien autour du lieu demandé : on cherche à cette distance, dans huit directions
local HUIT = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }
local PENTE_DOUCE = 3              -- au-delà, elle aplanit avant de bâtir
local SOUS, HAUT = 10, 47          -- la zone : sous le sol, et sa hauteur en tout moins un
local COTE_MAX = 32

local construction
function M.init(c) construction = c return M end

-- Largeur et profondeur d'un plan une fois tourné.
local function mesures(plan, orientation)
	if orientation == "est" or orientation == "ouest" then return plan.profondeur, plan.largeur end
	return plan.largeur, plan.profondeur
end

-- Le lieu à donner au chantier pour que le plan soit centré en c (il vient par son ancre).
local function lieu_pour(plan, orientation, c)
	local ax = plan.ancre and plan.ancre.x or (plan.largeur - 1) / 2
	local az = plan.ancre and plan.ancre.z or (plan.profondeur - 1) / 2
	local mx, mz = orienter.tourner(orientation, (plan.largeur - 1) / 2, (plan.profondeur - 1) / 2)
	local cx, cz = orienter.tourner(orientation, ax, az)
	return { x = c.x - mx + cx, y = c.y, z = c.z - mz + cz }
end

-- Ouvre une zone de chantier autour de c. Trop de zones : une vieille, où rien n'est bâti, se ferme. Renvoie vrai, ou
-- faux et la raison.
local function ouvrir(bot, c, larg, prof)
	local fiche = amebots.fiches.par_nom[bot]
	local l, p = math.min(COTE_MAX, larg + 2 * MARGE), math.min(COTE_MAX, prof + 2 * MARGE)
	local x0, z0 = c.x - math.floor((l - 1) / 2), c.z - math.floor((p - 1) / 2)
	local p1 = { x = x0, y = c.y - SOUS, z = z0 }
	local p2 = { x = x0 + l - 1, y = c.y - SOUS + HAUT, z = z0 + p - 1 }
	for _ = 1, 8 do
		local non = amebots.zones.refus_ouverture(fiche, "chantier", p1, p2)
		if not non then
			local z = amebots.zones.ouvrir(fiche, "chantier", p1, p2, {}, bot)
			amebots.zones.repere(("chantier:%d"):format(z.id), { x = c.x, y = c.y, z = c.z })
			return true
		end
		non = texte(non)
		if non:find("sers-t'en", 1, true) then return true end -- déjà ouverte
		if not non:find("zones ouvertes", 1, true) or not amebots.zones.liberer(bot, true) then return false, non end
	end
	return false, "pas de zone libre"
end

-- Le terrain libre le plus proche de `lieu`, de plus en plus loin, une recherche par pas du serveur. suite(place, nil).
local function chercher(bot, lieu, larg, prof, toujours, suite)
	local function essayer(i)
		if not toujours() then return suite(nil) end
		if not HUIT[i] then return suite(nil) end
		local ici = { x = lieu.x + HUIT[i][1] * LOIN, y = lieu.y, z = lieu.z + HUIT[i][2] * LOIN }
		if not amebots.presence.dans_territoire(ici) then return essayer(i + 1) end
		local function lire()
			local p = construction.chercher_place(bot, ici, larg + 2 * MARGE, prof + 2 * MARGE)
			if p then return suite(p) end
			core.after(0, essayer, i + 1)
		end
		local a, b = vector.subtract(ici, 57), vector.add(ici, 57)
		core.emerge_area(a, b, function(_, _, reste) if reste == 0 then core.after(0, lire) end end)
	end
	essayer(1)
end

-- Dans la base, on ne bâtit pas au milieu des lits et des coffres.
local function a_la_base(p)
	for _, z in pairs(amebots.zones.zones()) do
		if z.type == "base" and p.x >= z.p1.x and p.x <= z.p2.x and p.z >= z.p1.z and p.z <= z.p2.z then return true end
	end
	return false
end

-- Bâtit `plan` là où le demande args.lieu, ou au plus près. Renvoie le résultat de l'outil ; fini(ok, texte).
function M.batir(bot, args, fini, plan, fiche, palette)
	local lieu, raison = communs.lieu(bot, args.lieu)
	if not lieu then return refus(raison) end
	lieu = vector.round(lieu)
	local parcelle = amebots.ville.parcelle_de(args.lieu)
	local orientation = args.orientation or parcelle and parcelle.facade or "sud"
	if parcelle or not a_la_base(lieu) then -- tout va déjà bien là où elle le veut ?
		local r = construction.lancer_chantier(bot, args, fini, plan, fiche, palette)
		if r.ok then return r end
		raison = r.resume
		if parcelle and not raison:find("en pente", 1, true) then return r end
	end
	local lance = amebots.esprit.generation(bot)
	local function toujours() return amebots.etat.actif(amebots.e, bot) and amebots.esprit.generation(bot) == lance end
	local function lancer(ou)
		local a = table.copy(args)
		a.lieu, a.orientation = ou, orientation
		local r = construction.lancer_chantier(bot, a, fini, plan, fiche, palette)
		if not r.ok then fini(false, r.resume) end
	end
	-- aplanir ce rectangle, puis la suite ; un raté n'empêche pas d'essayer de bâtir
	local function aplanir(c, larg, prof, niveau, suite)
		local r = construction.defs.terrasser.executer(bot, { lieu = c, largeur = larg, profondeur = prof, cible = niveau },
			function() if toujours() then suite() else fini(false, S("interrompu")) end end)
		if r.duree ~= "tache" then suite() end
	end
	if parcelle then
		local w, p = parcelle.x1 - parcelle.x0 + 1, parcelle.z1 - parcelle.z0 + 1
		aplanir(lieu, w, p, nil, function() lancer(args.lieu) end)
		return { ok = true, resume = "tu aplanis la parcelle, puis tu bâtis", duree = "tache" }
	end
	local larg, prof = mesures(plan, orientation)
	chercher(bot, lieu, larg, prof, toujours, function(p)
		if not toujours() then return fini(false, S("interrompu")) end
		if not p then
			return fini(false, ("aucun terrain libre pour %d × %d à moins de %d blocs%s"):format(larg, prof, LOIN + 40,
				raison and (" (" .. raison .. ")") or ""))
		end
		local ok, non = ouvrir(bot, p, larg, prof)
		if not ok then return fini(false, non) end
		core.log("action", ("[amebots] %s : place trouvée pour %d × %d en %s, pente de %d"):format(bot, larg, prof,
			core.pos_to_string(p), p.pente))
		local ou = lieu_pour(plan, orientation, p)
		if p.pente <= PENTE_DOUCE then return lancer(ou) end
		aplanir({ x = p.x, y = p.niveau, z = p.z }, math.min(COTE_MAX, larg + 2 * MARGE),
			math.min(COTE_MAX, prof + 2 * MARGE), p.niveau, function()
				lancer(lieu_pour(plan, orientation, { x = p.x, y = p.niveau + 1, z = p.z }))
			end)
	end)
	return { ok = true, resume = "tu cherches la place, tu la prépares, puis tu bâtis", duree = "tache" }
end

return M
