-- Terrassement à plusieurs (demande de l'administratrice, 2026-12-24) : parcelles, partage, terre portée des bosses
-- vers les creux, fin annoncée. Le monde est simulé ; les vraies pelles : tests/integration (partie 12).
local T = ...
local ARCHI, PIOCHE = "AmeBot-Builder1", "AmeBot-Miner1"

-- Terrain : sol en y = 8, une bosse de 2 à l'ouest (x < 12), un creux de 2 à l'est (x >= 24).
local function banc()
	T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
	local b = { monde = {}, sac = {}, lancees = {}, evenements = {} }
	local function cle(p) return p.x .. "," .. p.y .. "," .. p.z end
	core.registered_nodes["default:dirt"] = { walkable = true, groups = { crumbly = 3, soil = 1 } }
	core.registered_nodes.air = { walkable = false, buildable_to = true, groups = {} }
	local function sol(x) return x < 12 and 10 or x >= 24 and 6 or 8 end
	core.get_node_or_nil = function(p)
		return { name = b.monde[cle(p)] or (p.y <= sol(p.x) and "default:dirt" or "air") }
	end
	core.get_node = core.get_node_or_nil
	core.load_area = function() end
	core.get_node_drops = function(n) return { n } end
	core.after = function(_, f, ...) f(...) end
	amebots.actions.inventaire.porte = function(bot) return b.sac[bot] or 0 end
	core.check_player_privs = function(bot, p) return not p.give or bot == ARCHI end
	amebots.zones.zones = function() return { ["7"] = { bot = ARCHI, invites = { [PIOCHE] = true } } } end
	amebots.esprit.declencher = function(bot, _, texte) b.evenements[#b.evenements + 1] = bot .. " : " .. texte end
	amebots.taches.lancer = function(bot, _, etapes, rappel)
		b.lancees[#b.lancees + 1] = { bot = bot, etapes = etapes, rappel = rappel }
	end
	function b.finir(ok) -- la tâche en tête s'exécute d'un coup
		local t = table.remove(b.lancees, 1)
		for _, e in ipairs(ok and t.etapes or {}) do
			if e.op == "creuser" then b.monde[cle(e.pos)] = "air"; b.sac[t.bot] = (b.sac[t.bot] or 0) + 1
			elseif e.op == "placer" then b.monde[cle(e.pos)] = e.nom; b.sac[t.bot] = (b.sac[t.bot] or 0) - 1 end
		end
		t.rappel(ok, ok and nil or "interrompu", {})
	end
	b.t = amebots.esprit.terrassement
	b.t.ouvrir({ nom = "l'essai", x0 = 0, z0 = 0, x1 = 35, z1 = 11, cible = 8, zone = 7, bot = ARCHI })
	return b
end

T.describe("terrassement à plusieurs", function()
	T.it("découpé en parcelles ; chacun la sienne ; la terre des bosses comble les creux ; Archi est prévenue", function()
		local b = banc()
		T.eq(b.t.reste(), 3)
		local dit = {}
		b.t.pelleter(PIOCHE, function(ok, r) dit[PIOCHE] = tostring(ok) .. r end)
		T.eq(b.lancees[1].etapes[1].op, "creuser", "Pioche, sans give, commence par la bosse")
		b.t.pelleter(ARCHI, function(ok, r) dit[ARCHI] = tostring(ok) .. r end)
		T.ok(b.lancees[2].etapes[1].op == "placer" and b.lancees[2].etapes[1].pos.x >= 24, "Archi prend le creux")
		b.finir(true)
		b.finir(true)
		T.eq(#b.lancees, 0)
		T.contains(dit[ARCHI], "tout le terrain est plat")
		T.eq(b.t.reste(), nil, "refermé")
		T.contains(table.concat(b.evenements, "|"), ARCHI .. " : Le terrain « l'essai » est tout plat")
	end)

	T.it("sans terre, un creux n'est pas pour lui ; avec celle de sa bosse, oui", function()
		local b = banc()
		b.t.pelleter(PIOCHE, function() end)
		b.finir(true) -- la bosse : 288 blocs de terre dans son sac, juste ce qu'il faut au creux
		T.eq(#b.lancees, 1)
		T.ok(b.lancees[1].etapes[1].pos.x >= 24)
	end)

	T.it("arrêté en route : la parcelle est rendue ; pas invité : refus ; rien d'ouvert : l'outil n'existe pas", function()
		local b, fin = banc(), nil
		b.t.pelleter(PIOCHE, function(ok) fin = ok end)
		b.finir(false)
		T.eq(fin, false)
		T.eq(select(2, b.t.reste()).parcelles[1].bot, nil)
		T.eq(b.t.pelleter("AmeBot-Fermier1", function() end).ok, false)
		T.ok(b.t.disponible())
		b.t.fermer()
		T.ok(not b.t.disponible())
	end)
end)
