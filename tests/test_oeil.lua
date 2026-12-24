-- La vue et les voyages (décisions de l'administratrice, 2026-12-24) : lecture des PNG, photo, choix de l'œil, quota ;
-- destinations, limites d'une visite.
local T = ...
local ROOT = T.ROOT or "."
local rendu = dofile(ROOT .. "/rendu.lua")
local REGLAGES = { amebots_territoire = "-48,-48,48,48" }
local ARCHI, INGE, GALENE = "AmeBot-Builder1", "AmeBot-Inge1", "AmeBot-Miner2"

-- PNG de 2 × 2 (RVB, 8 bits), dont les données ne sont pas compressées (le faux « gonfler » les rend telles quelles).
local function png(type_, lignes, extra)
	local function u32(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
		math.floor(n / 256) % 256, n % 256) end
	local function bloc(t, d) return u32(#d) .. t .. d .. "CRC!" end
	return "\137PNG\r\n\26\n" .. bloc("IHDR", u32(2) .. u32(2) .. string.char(8, type_, 0, 0, 0)) .. (extra or "")
		.. bloc("IDAT", lignes) .. bloc("IEND", "")
end

T.describe("photo (rendu.lua)", function()
	T.it("PNG : RVB opaque, filtre « Sub » ; PNG illisible : nil, jamais d'erreur", function()
		local t = rendu.lire_png(png(2, "\0" .. "\200\10\10" .. "\10\200\10" .. "\1" .. "\5\6\7" .. "\1\1\1"),
			function(s) return s end)
		T.eq(t.l .. "×" .. t.h, "2×2")
		T.eq(t.r[1] .. "," .. t.v[2] .. "," .. t.r[4] .. "," .. t.b[4], "200,200,6,8")
		T.eq(t.a[1] .. "," .. t.a[2], "255,255", "sans canal alpha, tout est opaque")
		-- en gris, sans transparence : opaque (une telle texture arrêtait le serveur, constaté au J10b)
		local gris = rendu.moyenne(rendu.lire_png(png(0, "\0\100\120" .. "\0\100\120"), function(s) return s end))
		T.eq(gris and gris[1], 110)
		T.eq(rendu.lire_png("n'importe quoi", function(s) return s end), nil)
		T.eq(rendu.lire_png(png(2, "court"), function(s) return s end), nil)
		T.eq(rendu.lire_png(png(2, "x"), function() error("zlib") end), nil)
	end)

	T.it("un cube rouge sur fond de ciel : du rouge au milieu, du ciel au bord ; le travail cède la main", function()
		local rouge = { l = 1, h = 1, r = { 200 }, v = { 0 }, b = { 0 }, a = { 255 } }
		local m = { def = function() return { drawtype = "normal" } end, texture = function() return rouge end }
		local img = rendu.photographier({ { 0, 0, 0, "x", 0 } }, m, { l = 40, h = 30, azimut = 38, hauteur = 24 })
		T.eq(#img, 40 * 30 * 4)
		local function pixel(x, y) return img:byte((y * 40 + x) * 4 + 1, (y * 40 + x) * 4 + 3) end
		local r, v = pixel(20, 15)
		T.ok(r > 80 and v == 0, "milieu : " .. r .. "," .. v)
		local r2, _, b2 = pixel(0, 0)
		T.ok(b2 > r2, "le ciel")
		local avant = rendu.TRANCHE
		rendu.TRANCHE = -1
		local co = coroutine.create(function() return rendu.photographier({ { 0, 0, 0, "x", 0 } }, m,
			{ l = 40, h = 30 }) end)
		coroutine.resume(co)
		T.eq(coroutine.status(co), "suspended")
		rendu.TRANCHE = avant
	end)

	T.it("couleurs en mots", function()
		T.eq(rendu.nommer({ 30, 30, 32 }), "noir")
		T.eq(rendu.nommer({ 240, 240, 238 }), "blanc")
		T.eq(rendu.nommer({ 150, 40, 30 }), "rouge")
		T.eq(rendu.nommer({ 57, 33, 27 }), "rouge sombre")
	end)
end)

T.describe("l'œil des bots", function()
	T.it("qui regarde : soi-même si son modèle voit, sinon le plus petit modèle qui voit ; personne si aucun", function()
		T.env({ settings = REGLAGES })
		local o, tous = amebots.oeil, {}
		amebots.esprit.ollama.modele_pret = function(m) return tous[m] ~= nil end
		T.eq(o.modele(INGE), nil)
		for _, f in ipairs(amebots.fiches.liste) do tous[f.ollama] = true end
		T.eq(o.modele(ARCHI), amebots.fiches.par_nom[ARCHI].ollama)
		local premier = o.modele(INGE)
		local petits = {}
		for _, f in ipairs(amebots.fiches.liste) do if f.vue == "oui" and f.modele == "petit" then petits[f.ollama] = true
			end end
		T.ok(petits[premier], "un petit modèle qui voit : " .. tostring(premier))
		o.voit[premier] = false -- Ollama dit que non : un autre
		T.ok(petits[o.modele(INGE)] and o.modele(INGE) ~= premier)
		T.eq(o.modele(GALENE) == premier, false)
	end)

	T.it("un regard ne chasse pas une conception en attente ; une pause annule les deux", function()
		T.env({ settings = REGLAGES })
		local g, fins = amebots.esprit.generatif, {}
		g.demander(ARCHI, "conception", "s", "u", {}, function(ok) fins[#fins + 1] = "conception " .. tostring(ok) end)
		g.demander(ARCHI, "regard", "s", "u", {}, function(ok) fins[#fins + 1] = "regard " .. tostring(ok) end)
		T.eq(#fins, 0)
		g.annuler(ARCHI)
		table.sort(fins)
		T.eq(table.concat(fins, ", "), "conception false, regard false")
	end)

	T.it("regard en clair, pour le bot", function()
		T.env({ settings = REGLAGES })
		T.eq(amebots.oeil.dire({ vois = "une boîte grise", bien = {}, reprendre = { "le toit manque" }, note = 3 }),
			"une boîte grise ; à reprendre : le toit manque (3/10)")
	end)
end)

T.describe("voyages d'Archi", function()
	T.it("réglage : Beauvallon par défaut ; une destination mal écrite est ignorée et signalée", function()
		local env = T.env({ settings = REGLAGES })
		T.eq(env and amebots.cfg.voyages[1].nom, "Beauvallon")
		T.eq(amebots.cfg.voyages[1].x .. "," .. amebots.cfg.voyages[1].z, "-1109,-519")
		local config, erreurs = dofile(ROOT .. "/config.lua"), {}
		T.eq(#config.voyages("Ici:1,2 ; Là-bas:12 ; :3,4 ; Loin:99999,0", erreurs), 1)
		T.eq(#erreurs, 3)
	end)

	T.it("seule Archi a l'outil et le privilège ; en visite, dans le cercle seulement", function()
		T.env({ settings = REGLAGES })
		for _, f in ipairs(amebots.fiches.liste) do
			local outils, privs = table.concat(f.outils, " "), table.concat(f.privileges, " ")
			T.eq(outils:find("voyager", 1, true) ~= nil, f.nom == ARCHI, f.nom)
			T.eq(privs:find("teleport", 1, true) ~= nil, f.nom == ARCHI, f.nom)
		end
		local v = amebots.voyage
		T.ok(not v.en_visite(ARCHI, { x = -1109, z = -519 }), "sans voyage, non")
		v.visites[ARCHI] = { nom = "Beauvallon", x = -1109, z = -519, rayon = 100, fin = math.huge }
		T.ok(v.en_visite(ARCHI, { x = -1050, z = -500 }))
		T.ok(not v.en_visite(ARCHI, { x = -1000, z = -519 }), "au-delà de 100 blocs")
		T.ok(not v.en_visite(INGE, { x = -1050, z = -500 }), "un autre bot, jamais")
	end)

	T.it("sans le privilège teleport : refus, elle ne bouge pas", function()
		local env = T.env({ settings = REGLAGES })
		env.privs_test = { [ARCHI] = {} }
		local avant = core.check_player_privs
		core.check_player_privs = function(n, p) if p.teleport then return false end return avant(n, p) end
		local dit
		amebots.voyage.partir(ARCHI, amebots.cfg.voyages[1], function(ok, r) dit = tostring(ok) .. " " .. tostring(r) end)
		T.contains(dit, "false")
		T.eq(amebots.voyage.visite(ARCHI), nil)
	end)
	T.it("en voyage, garde.lua refuse toute modification, et les outils de chantier ne répondent plus", function()
		T.env({ settings = REGLAGES })
		local PERMIS = amebots.voyage.PERMIS
		for _, outil in ipairs({ "terrasser", "construire_plan", "construire_formes", "construire_conception",
			"batir_enceinte",
				"abattre", "coffre", "ouvrir_zone", "donner", "partager" }) do
			T.eq(PERMIS[outil], nil, outil)
		end
		T.ok(not amebots.presence.dans_territoire({ x = -1109, y = 10, z = -519 }), "Beauvallon n'est pas leur territoire")
	end)
end)
