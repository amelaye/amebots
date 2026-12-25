-- Le lag (charge.lua, docs/SPEC.md §10.8) : frein, débit commun à tous les bots. Mesure réelle : tests/integration.
local T = ...
local ARCHI, INGE = "AmeBot-Builder1", "AmeBot-Inge1"

local function charge(reglages)
	T.env({ settings = reglages })
	return amebots.charge
end
local function pendant(c, secondes, pas)
	for _ = 1, math.ceil(secondes / pas) do c.pas(pas) end
end

T.describe("charge : les bots ne font pas ramer le serveur", function()
	T.it("plein débit, puis de moins en moins, puis l'arrêt ; ils ne repartent qu'à mi-chemin", function()
		local c = charge()
		T.eq(c.part(0.09, 0.2, 0.5), 1)
		T.near(c.part(0.35, 0.2, 0.5), 0.5, 1e-9)
		T.eq(c.part(0.6, 0.2, 0.5), 0)
		pendant(c, 10, 0.09)
		T.ok(c.calme() and c.debit() == 4)
		pendant(c, 30, 0.3)
		T.ok(c.frein() > 0.5 and c.frein() < 0.8, "freinés")
		pendant(c, 30, 0.8)
		T.eq(c.debit(), 0)
		T.eq(c.permis(), false)
		pendant(c, 30, 0.4)
		T.eq(c.debit(), 0, "encore trop lent pour repartir")
		pendant(c, 30, 0.3)
		T.ok(c.debit() > 0, "ils reprennent")
		T.contains(c.etat(), "freiné à")
	end)

	T.it("un seul à-coup (sauvegarde, carte générée) ne les arrête que quelques secondes", function()
		local c = charge()
		pendant(c, 10, 0.09)
		c.pas(3)
		T.ok(c.permis() and not c.calme(), "un peu freinés, pas arrêtés")
		pendant(c, 8, 0.09)
		T.ok(c.calme())
	end)

	T.it("débit commun, réglable ; il baisse dès qu'un joueur est là", function()
		local c = charge({ amebots_blocs_total = "30", amebots_blocs_total_joueurs = "4" })
		T.eq(c.debit(), 30)
		core.get_connected_players = function() return { {} } end
		T.eq(c.debit(), 4)
		T.eq(charge({ amebots_blocs_total = "0" }).debit(), 1, "borné")
	end)

	-- Deux bots au travail, 8 blocs par seconde chacun permis : combien en posent-ils en tout, et chacun ?
	local function travail(reglages, secondes, pas)
		local c = charge(reglages)
		local n = { [ARCHI] = 0, [INGE] = 0 }
		for _, bot in ipairs({ ARCHI, INGE }) do
			local etapes = {}
			for i = 1, 1000 do
				etapes[i] = { op = "test", pos = { x = 0, y = 0, z = 0 }, faire = function()
					n[bot] = n[bot] + 1
					return "suivante"
				end }
			end
			amebots.taches.lancer(bot, "test", etapes, function(ok) n.fin = ok end)
		end
		for _ = 1, math.floor(secondes / pas + 0.5) do
			c.pas(pas)
			amebots.taches.pas(pas)
		end
		return n
	end

	T.it("les tâches respectent le débit commun, partagé à parts égales", function()
		local libre = travail({ amebots_blocs_total = "350" }, 20, 0.1)
		T.near(libre[ARCHI] + libre[INGE], 2 * 8 * 0.8 * 20, 8, "le débit de chacun")
		local n = travail({ amebots_blocs_total = "5" }, 20, 0.1)
		T.near(n[ARCHI] + n[INGE], 100, 5)
		T.ok(math.abs(n[ARCHI] - n[INGE]) <= 4, "l'un n'affame pas l'autre")
	end)

	T.it("le serveur rame : une tâche attend, sans échouer ; elle reprend où elle en était", function()
		local n = travail({ amebots_blocs_total = "20" }, 60, 1)
		local fait = n[ARCHI]
		T.ok(fait < 60, "arrêtés après les premières secondes")
		for _ = 1, 20 do amebots.charge.pas(1); amebots.taches.pas(1) end
		T.eq(n[ARCHI], fait, "plus un bloc")
		T.eq(n.fin, nil, "ni échec ni fin")
		for _ = 1, 200 do amebots.charge.pas(0.1); amebots.taches.pas(0.1) end
		T.ok(n[ARCHI] > fait)
	end)
end)
