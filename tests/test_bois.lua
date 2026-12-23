-- Abattre des arbres (demande de l'administratrice, 2026-12-23) : reconnaître un arbre sauvage, ne jamais toucher une
-- poutre, un jardin, l'arbre d'un humain ou d'un autre bot. La vraie coupe : tests/integration.
local T = ...
local B = dofile(T.Mock.ROOT .. "/plans/bois.lua")
local PIOCHE, SILLON = "AmeBot-Miner1", "AmeBot-Fermier1"

-- Une petite forêt en table : sol en y = 8.
local function monde()
	local m = { n = {} }
	function m.poser(x, y, z, nom, param2) m.n[B.cle(x, y, z)] = { nom, param2 or 0 } end
	function m.arbre(x, z, haut, param2)
		for y = 9, 8 + haut do m.poser(x, y, z, "default:tree") end
		for dx = -1, 1 do
			for dz = -1, 1 do
				if dx ~= 0 or dz ~= 0 then m.poser(x + dx, 8 + haut, z + dz, "default:leaves", param2) end
			end
		end
		m.poser(x, 9 + haut, z, "default:leaves", param2)
	end
	function m.lire(x, y, z)
		local n = m.n[B.cle(x, y, z)]
		if n then return n[1], n[2] end
		return y <= 8 and "default:dirt" or "air", 0
	end
	function m.troncs()
		local t = {}
		for x = -30, 30 do
			for y = 9, 40 do
				for z = -30, 30 do
					local n = m.n[B.cle(x, y, z)]
					if n and n[1] == "default:tree" then t[#t + 1] = { x = x, y = y, z = z } end
				end
			end
		end
		return t
	end
	return m
end
local EST = { feuille = function(n) return n == "default:leaves" end,
	terre = function(n) return n == "default:dirt" end }

T.describe("arbres sauvages (logique pure)", function()
	local function un(m, poses)
		local g = B.groupes(m.troncs())
		return g[1] and B.arbre(g[1], m.lire, EST, poses or {}), #g
	end

	T.it("un vrai arbre : son pied, ses troncs du haut vers le bas, son feuillage", function()
		local m = monde()
		m.arbre(3, 3, 5)
		local a, n = un(m)
		T.eq(n, 1)
		T.eq(a.base.y .. "," .. a.troncs[1].y .. "," .. a.haut, "9,13,5")
		T.eq(#a.feuilles, 9)
	end)

	T.it("ni une poutre nue, ni un jardin (feuilles posées), ni un tronc posé par un bot, ni sur un socle", function()
		local m = monde()
		for y = 9, 13 do m.poser(0, y, 0, "default:tree") end
		T.eq(un(m), nil, "poutre")
		m = monde()
		m.arbre(0, 0, 5, 1)
		T.eq(un(m), nil, "jardin")
		m = monde()
		m.arbre(0, 0, 5)
		T.eq(un(m, { ["0,10,0"] = true }), nil, "posé par un bot")
		m = monde()
		m.arbre(0, 0, 5)
		m.poser(0, 8, 0, "default:brick")
		T.eq(un(m), nil, "pas sur de la terre")
	end)

	T.it("deux arbres voisins sont deux groupes ; un géant reste debout", function()
		local m = monde()
		m.arbre(0, 0, 4)
		m.arbre(5, 0, 4)
		T.eq(#B.groupes(m.troncs()), 2)
		m = monde()
		for x = 0, 2 do for z = 0, 2 do m.arbre(x, z, 6) end end
		T.eq(un(m), nil)
	end)
end)

-- Pioche au milieu d'une forêt, sans zone ; la forêt en table remplace la carte.
local function banc(m)
	T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
	core.registered_nodes["default:tree"] = { walkable = true, groups = { tree = 1, choppy = 2 } }
	core.registered_nodes["default:leaves"] = { walkable = true, groups = { leaves = 1 } }
	core.registered_nodes["default:dirt"].groups = { soil = 1 }
	core.registered_nodes["default:brick"] = { walkable = true, groups = {} }
	core.registered_items["default:sapling"] = { groups = { sapling = 1 } }
	core.registered_items["default:brick"] = { groups = {} }
	core.get_item_group = function(n, g)
		return ((core.registered_nodes[n] or core.registered_items[n] or {}).groups or {})[g] or 0
	end
	core.get_node = function(p) local n, p2 = m.lire(p.x, p.y, p.z); return { name = n, param2 = p2 } end
	core.get_node_or_nil = core.get_node
	core.find_nodes_in_area = function() return m.troncs() end
	core.is_protected = function() return false end
	core.get_meta = function() return { get_string = function() return "" end, to_table = function() return {} end,
		get_inventory = function() return { get_lists = function() return {} end } end } end
	for _, n in ipairs({ PIOCHE, SILLON }) do amebots.etat.bot(amebots.e, n).present = true end
	return dofile(T.Mock.ROOT .. "/outils/bois.lua")
end

T.describe("abattre : ce qui est permis", function()
	T.it("l'arbre le plus proche ; un géant : laissé, avec un conseil ; chez un autre bot : laissé", function()
		local m = monde()
		m.arbre(3, 3, 26)
		m.arbre(8, 0, 5)
		local M = banc(m)
		local c = { x = 0, y = 9, z = 0 }
		local l = M.choisir(PIOCHE, c, 1)
		T.eq(#l, 1)
		T.eq(l[1].base.x, 8, "le plus proche monte à plus de 24 blocs")
		T.ok(l[1].place, "une place à côté du pied")
		amebots.zones.ouvrir(amebots.fiches.par_nom[SILLON], "ferme", { x = 5, y = 4, z = -5 }, { x = 15, y = 19, z = 5 },
			{}, "t")
		local rien, raison = M.choisir(PIOCHE, c, 1)
		T.eq(#rien, 0)
		T.contains(raison, "trop hauts pour toi")
		m.n = {}
		m.arbre(8, 0, 12)
		T.contains(select(2, M.choisir(PIOCHE, c, 1)), "chevauche une zone")
		T.eq(#M.choisir(SILLON, c, 1), 1, "chez lui, il peut")
	end)

	T.it("la zone de coupe : une par bot, hors du plafond de zones ; troncs, feuilles et pousses seulement", function()
		local m = monde()
		m.arbre(3, 3, 5)
		banc(m)
		local z, f = amebots.zones, amebots.fiches.par_nom[PIOCHE]
		z.ouvrir_bois(f, { x = 20, y = 5, z = 20 }, { x = 28, y = 15, z = 28 })
		z.ouvrir_bois(f, { x = -2, y = 5, z = -2 }, { x = 8, y = 18, z = 8 })
		local n = 0
		for _, x in pairs(z.zones()) do if x.type == "bois" then n = n + 1 end end
		T.eq(n, 1)
		z.humain_proche = function() return false end
		local g = amebots.garde
		T.ok(g.verifier(PIOCHE, "creuser", { x = 3, y = 10, z = 3 }))
		T.ok(g.verifier(PIOCHE, "placer", { x = 5, y = 9, z = 5 }, "default:sapling") ~= nil)
		T.eq(g.verifier(PIOCHE, "creuser", { x = 5, y = 8, z = 5 }), false, "pas la terre")
		T.eq(g.verifier(PIOCHE, "placer", { x = 6, y = 9, z = 5 }, "default:brick"), false, "pas de construction")
	end)

	T.it("tous les bots ont l'outil ; amebots_arbres_jour = 0 : personne ; ouvrir_zone ne propose pas « bois »", function()
		T.env()
		for _, f in ipairs(amebots.fiches.liste) do T.ok(amebots.esprit.outils(f).defs.abattre, f.surnom) end
		local types = amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs.ouvrir_zone.args.type.valeurs
		T.not_contains(table.concat(types, ","), "bois")
		T.env({ settings = { amebots_arbres_jour = "0" } })
		T.eq(amebots.esprit.outils(amebots.fiches.par_nom[PIOCHE]).defs.abattre, nil)
	end)
end)

T.describe("tronçonneuse, débrouillardise, aide", function()
	local function cout(n) return n == "default:tree" and 28 or n == "default:leaves" and 6 or nil end

	T.it("la coupe est connue d'avance : tout ce qui se touche, vers le haut ; un bloc posé à la main l'arrête", function()
		local m = monde()
		m.arbre(0, 0, 6)
		m.arbre(8, 0, 6) -- ne touche pas le premier
		local c = B.coupe({ x = 0, y = 9, z = 0 }, m.lire, cout, true, 800)
		T.eq(#c.positions, 6 + 9)
		T.eq(c.cout, 6 * 28 + 9 * 6)
		T.eq(B.coupe({ x = 0, y = 9, z = 0 }, m.lire, cout, true, 10), nil, "trop de blocs : la forêt entière")
		m.poser(0, 11, 0, "default:tree", 2)
		T.eq(#B.coupe({ x = 0, y = 9, z = 0 }, m.lire, cout, true, 800).positions, 2, "elle s'arrête à la poutre")
		T.eq(B.coupe({ x = 0, y = 9, z = 0 }, m.lire, cout, false, 800).naturel, false, "sans sûreté : c'est signalé")
	end)

	T.it("comprendre seul : au premier essai pour Inge, au quatrième pour Pioche ; un peureux met un essai de plus",
		function()
		T.env()
		amebots.savoir = function() return { nom = function(n) return n end } end
		local c, f = amebots.carnet, amebots.fiches.par_nom
		T.eq(c.essais_voulus(f["AmeBot-Inge1"]), 1)
		T.eq(c.essais_voulus(f[PIOCHE]), 4)
		T.eq(c.essais_voulus(f["AmeBot-Miner2"]), 3, "Galène : débrouillarde, mais peureuse")
		for i = 1, 3 do T.eq(c.essayer(PIOCHE, "technic:chainsaw"), false, "essai " .. i) end
		T.eq(c.sait(PIOCHE, "technic:chainsaw"), false)
		T.eq(c.essayer(PIOCHE, "technic:chainsaw"), true)
		T.ok(c.sait(PIOCHE, "technic:chainsaw"))
		T.contains(amebots.esprit.etat_texte(PIOCHE), "Tu sais te servir de : technic:chainsaw.")
	end)

	T.it("garde-fous : une coupe n'est autorisée que si chaque bloc a été vérifié, dans l'ordre", function()
		local m = monde()
		m.arbre(3, 3, 5)
		banc(m)
		amebots.zones.humain_proche = function() return false end
		amebots.zones.ouvrir_bois(amebots.fiches.par_nom[PIOCHE], { x = -2, y = 5, z = -2 }, { x = 8, y = 18, z = 8 })
		local g, l = amebots.garde, { { x = 3, y = 9, z = 3 }, { x = 3, y = 10, z = 3 }, { x = 3, y = 11, z = 3 } }
		T.eq(g.autoriser_coupe(PIOCHE, l), nil, "rien n'a été vérifié")
		T.ok(g.verifier_coupe(PIOCHE, l, 1, 2))
		T.eq(g.autoriser_coupe(PIOCHE, l), nil, "il en manque un")
		T.ok(g.verifier_coupe(PIOCHE, l, 1, 2) and g.verifier_coupe(PIOCHE, l, 3, 3))
		T.eq(#g.autoriser_coupe(PIOCHE, l), 3)
		T.eq(g.autoriser_coupe(PIOCHE, l), nil, "une seule fois")
		l[2] = { x = 3, y = 8, z = 3 }
		T.eq(g.verifier_coupe(PIOCHE, l, 1, 3), nil, "de la terre : toute la coupe est refusée")
	end)
end)
