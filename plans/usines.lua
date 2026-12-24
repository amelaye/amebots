-- Enceintes d'usine (docs/OUTILS.md §5.7 ; demande de l'administratrice du 2026-12-24) : logique pure. Un programme de
-- conception (plans/conception.lua) bâti AUTOUR de machines déjà posées : une halle d'un seul volume, assez haute et
-- assez
-- large pour qu'on circule, un portail, et un modèle qui lui donne son allure. La graine fait varier chaque usine :
-- façade
-- du portail, ouvrages, proportions. Archi peut aussi dessiner la sienne (modèle « invention ») : son programme passe
-- alors par M.ajuster, qui remet la halle aux bonnes mesures.
local M = {}
M.MODELES = { "filature", "steampunk", "centrale", "verriere", "manufacture", "laboratoire", "hangar" }
M.MARGE = 2      -- blocs libres entre les machines et les murs
M.COTE_MAX = 27

local OPPOSE = { sud = "nord", nord = "sud", est = "ouest", ouest = "est" }

-- modèle -> { ambiance, façade, toit(sens), ornements : { ouvrages au dehors (il faut de la place), décors } }
local ALLURES = {
	filature = { "industriel", "industrielle", { "quinconce", "sheds" }, { "cheminee_usine", "chateau_eau", "quai" },
		{ "tuyaux", "passerelle" } },
	steampunk = { "steampunk", "steampunk", { "deux_pans", "croupe" }, { "cheminee_usine", "chateau_eau" },
		{ "engrenage", "tuyaux", "lanterneau" } },
	centrale = { "nucleaire", "beton", { "plat" }, { "tour_refroidissement", "reacteur" }, { "tuyaux" } },
	verriere = { "verriere", "verriere", { "voute" }, { "quai" }, { "lanterne" } },
	manufacture = { "industriel", "brique", { "deux_pans", "croupe" }, { "cheminee_usine", "silo", "quai" },
		{ "lanterneau", "passerelle", "tuyaux" } },
	laboratoire = { "futuriste", "futuriste", { "plat", "dome" }, { "silo" }, { "auvent" } },
	hangar = { "moderne", "beton", { "voute" }, { "quai", "silo" }, { "auvent" } },
}
local PLACE = { cheminee_usine = 8, chateau_eau = 9, silo = 9, quai = 4, tour_refroidissement = 16, reacteur = 13 }

local function impair(n) return n % 2 == 1 and n or n + 1 end

-- Mesures de la halle pour des machines occupant l × p au sol et h de haut (blocs), plafond : hauteur libre dans la
-- zone.
-- Renvoie { largeur, profondeur, hauteur }, ou nil, raison.
function M.mesures(l, p, h, plafond)
	local L, P = math.max(9, impair(l + 2 * M.MARGE + 2)), math.max(9, impair(p + 2 * M.MARGE + 2))
	if L > M.COTE_MAX or P > M.COTE_MAX then
		return nil, ("l'installation est trop étalée : %d × %d, %d au plus avec ses murs"):format(L, P, M.COTE_MAX)
	end
	local H = math.max(6, math.min(12, h + 3))
	if H + 5 > plafond then H = math.max(h + 2, math.min(H, plafond - 5)) end
	if H + 3 > plafond then return nil, ("la zone n'est pas assez haute (%d blocs libres)"):format(plafond) end
	return { largeur = L, profondeur = P, hauteur = H }
end

-- Le programme d'un modèle. o : { graine, ambiance (au lieu de celle du modèle), portail (façade), place = { sud = n…
-- } :
-- blocs libres au-delà de chaque mur dans la zone, plafond, nom }.
function M.programme(modele, mes, o)
	local a = ALLURES[modele]
	if not a then return nil, "modèle inconnu : " .. tostring(modele) end
	local g = o.graine or 0
	local function tirer(liste, sel) return liste[(g * 7 + sel * 13 + math.floor(g / 3)) % #liste + 1] end
	local portail = o.portail or "sud"
	local toit = { type = tirer(a[3], 1), debord = 1 }
	if toit.type == "deux_pans" then toit.pente = "douce" end
	if toit.type == "voute" and modele == "verriere" then toit.verriere = true end
	if toit.type == "dome" and (mes.largeur ~= mes.profondeur or mes.largeur > 15) then toit.type = "plat" end
	local ornements, pris = {}, { [portail] = true }
	-- un ou deux ouvrages au dehors, là où la zone laisse la place, jamais devant le portail
	for i = 1, #a[4] do
		local quoi = a[4][(g + i) % #a[4] + 1]
		for _, cote in ipairs({ OPPOSE[portail], "est", "ouest", "nord", "sud" }) do
			local dehors = (o.place or {})[cote] or 0
			local double = modele == "centrale" and cote == OPPOSE[portail] and mes.largeur >= 17
			if #ornements < 2 and dehors >= PLACE[quoi] and (not pris[cote] or double and cote ~= portail)
					and (o.plafond or 32) >= (quoi == "quai" and 6 or 18) then
				ornements[#ornements + 1] = { type = quoi, facade = cote, position = pris[cote] and "gauche"
					or double and "droite" or (g % 2 == 0 and "droite" or "gauche") }
				pris[cote] = true
				break
			end
		end
	end
	for i = 1, math.min(2, #a[5]) do
		local quoi = a[5][(g + i) % #a[5] + 1]
		local cote = quoi == "engrenage" and portail or i == 1 and portail or OPPOSE[portail]
		if not (quoi == "lanterneau" and toit.type ~= "deux_pans") and not (quoi ~= "lanterneau" and quoi ~= "engrenage"
				and pris[cote] and cote ~= portail) then
			ornements[#ornements + 1] = { type = quoi, facade = cote, position = g % 2 == 0 and "gauche" or "droite" }
		end
	end
	local ouvertures = { { facade = portail, type = "portail", position = "centre" } }
	for _, cote in ipairs({ "sud", "nord", "est", "ouest" }) do
		ouvertures[#ouvertures + 1] = { facade = cote, type = "fenetres" }
	end
	return { nom = o.nom or modele, ambiance = o.ambiance or a[1], autour = true,
		volumes = { { largeur = mes.largeur, profondeur = mes.profondeur, etages = 1, hauteur_etage = mes.hauteur,
			facade = a[2], toit = toit, ouvertures = ouvertures } },
		ornements = #ornements > 0 and ornements or nil,
		abords = { { type = "chemin", cote = portail }, { type = "lanternes", cote = portail } } }
end

-- Un programme trop large pour le terrain, sans son plus gros ouvrage du dehors ; nil s'il n'en a plus.
function M.alleger(prog)
	local pire
	for i, o in ipairs(prog.ornements or {}) do
		if PLACE[o.type] and (not pire or PLACE[o.type] > PLACE[prog.ornements[pire].type]) then pire = i end
	end
	if not pire then return nil end
	table.remove(prog.ornements, pire)
	return prog
end

-- Le programme inventé par Archi, ramené autour des machines : son premier volume devient la halle (sans étage),
-- centrée,
-- avec un portail ; ses autres volumes restent s'ils ne la recouvrent pas.
function M.ajuster(prog, mes, portail)
	local v = prog.volumes[1]
	local dx, dz = (mes.largeur - (v.largeur or 0)) / 2, (mes.profondeur - (v.profondeur or 0)) / 2
	for i = 2, #prog.volumes do -- les ailes s'écartent d'autant que la halle s'agrandit
		local w = prog.volumes[i]
		w.x = (w.x or 0) - (v.x or 0) + ((w.x or 0) > (v.x or 0) and dx or (w.x or 0) < (v.x or 0) and -dx or 0)
		w.z = (w.z or 0) - (v.z or 0) + ((w.z or 0) > (v.z or 0) and dz or (w.z or 0) < (v.z or 0) and -dz or 0)
	end
	v.x, v.z, v.largeur, v.profondeur, v.etages, v.hauteur_etage = 0, 0, mes.largeur, mes.profondeur, 1, mes.hauteur
	v.plan, v.ouvert = "rectangle", nil
	local ouvertures = { { facade = portail, type = "portail", position = "centre" } }
	for _, o in ipairs(v.ouvertures or {}) do
		if o.type == "fenetres" or o.type == "arcades" then ouvertures[#ouvertures + 1] = o end
	end
	if #ouvertures == 1 then
		for _, cote in ipairs({ "sud", "nord", "est", "ouest" }) do
			ouvertures[#ouvertures + 1] = { facade = cote, type = "fenetres" }
		end
	end
	v.ouvertures, prog.autour = ouvertures, true
	local garde = { v }
	for i = 2, #prog.volumes do
		local w = prog.volumes[i]
		if math.abs(w.x) * 2 >= mes.largeur + w.largeur - 1 or math.abs(w.z) * 2 >= mes.profondeur + w.profondeur - 1 then
			garde[#garde + 1] = w
		end
	end
	prog.volumes = garde
	return prog
end

return M
