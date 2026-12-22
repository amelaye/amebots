-- Tunneliers Digtron (jalon J7, partie B), logique pure : modèles, prédiction exacte d'un cycle, comparaison après.
local T = ...
local ROOT = T.ROOT or "."
local d = dofile(ROOT .. "/plans/digtron.lua")

local function machine(modele, direction) return assert(d.machine(modele, { x = 0, y = 10, z = 0 }, direction)) end
local function tombe(n) return n == "default:gravel" end

T.describe("digtron : modèles", function()
	T.it("tunnelier 3 × 3 : 9 têtes et 4 pièces derrière, une seule machine d'un tenant", function()
		for _, modele in ipairs({ "tunnelier_3x3", "tunnelier_5x5" }) do
			local m = machine(modele, "nord")
			T.eq(#m.pieces, m.cote * m.cote + 4)
			local la, vus, file = {}, {}, { m.controle }
			for _, p in ipairs(m.pieces) do
				T.ok(not la[d.cle(p.pos)], "jamais deux pièces à la même place")
				la[d.cle(p.pos)] = true
			end
			local n = 0
			while #file > 0 do -- de proche en proche par les faces, comme Digtron
				local p = table.remove(file)
				local k = d.cle(p)
				if la[k] and not vus[k] then
					vus[k], n = true, n + 1
					for _, f in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
						file[#file + 1] = { x = p.x + f[1], y = p.y + f[2], z = p.z + f[3] }
					end
				end
			end
			T.eq(n, #m.pieces, modele .. " : tout se touche")
		end
	end)

	T.it("les têtes devant, le contrôle derrière, dans les quatre directions", function()
		for direction, a in pairs({ nord = { 0, 1, 0 }, est = { 1, 0, 1 }, sud = { 0, -1, 2 }, ouest = { -1, 0, 3 } }) do
			local m = machine("tunnelier_3x3", direction)
			T.eq(m.dir.x, a[1])
			T.eq(m.dir.z, a[2])
			T.eq(m.controle.x, -a[1], direction)
			T.eq(m.controle.z, -a[2], direction)
			for _, p in ipairs(m.pieces) do T.eq(p.param2, p.nom == d.LUMIERE and 1 or a[3], p.nom) end
			for _, p in ipairs(m.pieces) do -- posées depuis le poste : à portée des yeux (corps/taches.lua : 4 blocs)
				local dx, dy, dz = p.pos.x - m.poste.x, p.pos.y - m.poste.y - 1.5, p.pos.z - m.poste.z
				T.ok(math.sqrt(dx * dx + dy * dy + dz * dz) <= 4, "à portée")
			end
		end
	end)

	T.it("plafond : jamais plus que le réglage ; modèles connus seulement", function()
		T.ok(d.machine("tunnelier_5x5", { x = 0, y = 0, z = 0 }, "nord", 3) == nil)
		T.ok(d.machine("tunnelier_5x5", { x = 0, y = 0, z = 0 }, "nord", 50) ~= nil)
		T.ok(d.machine("tunnelier_11x11", { x = 0, y = 0, z = 0 }, "nord") == nil)
		T.ok(d.machine("tunnelier_3x3", { x = 0, y = 0, z = 0 }, "bas") == nil, "horizontal seulement")
	end)

	T.it("matériel : compté et trié", function()
		local t = {}
		for _, e in ipairs(d.materiel(machine("tunnelier_3x3", "est").pieces)) do t[#t + 1] = e.nom .. " " .. e.n end
		T.eq(table.concat(t, ","),
			"digtron:controller 1,digtron:digger 9,digtron:fuelstore 1,digtron:inventory 1,digtron:light 1")
	end)
end)

T.describe("digtron : un cycle", function()
	T.it("prédit exactement la face creusée, les places prises et celles laissées vides", function()
		local m = machine("tunnelier_3x3", "nord")
		local c = d.cycle(m.pieces, m.dir)
		T.eq(#c.creuses, 9, "la face des têtes, rien d'autre")
		for _, p in ipairs(c.creuses) do
			T.eq(p.z, 1)
			T.ok(p.x >= -1 and p.x <= 1 and p.y >= 10 and p.y <= 12)
		end
		T.eq(c.attendu["0,11,0"], "digtron:controller", "le contrôle a pris la place d'une tête")
		T.eq(c.attendu["0,11,-1"], "air", "et laisse la sienne")
		T.eq(c.attendu["1,10,0"], "air")
		T.eq(c.attendu["1,10,1"], "digtron:digger")
		T.eq(c.attendu["2,10,1"], nil, "à côté de la face : rien ne doit changer")
		T.eq(#c.changent, 13 + 9)
	end)

	T.it("après : conforme, ou la première différence nommée", function()
		local m = machine("tunnelier_3x3", "nord")
		local c = d.cycle(m.pieces, m.dir)
		local avant_monde, apres_monde = {}, {}
		for _, p in ipairs(m.pieces) do avant_monde[d.cle(p.pos)] = p.nom end
		for _, p in ipairs(c.apres) do apres_monde[d.cle(p.pos)] = p.nom end
		for _, p in ipairs(m.pieces) do
			local k = d.cle(p.pos)
			apres_monde[k] = apres_monde[k] or "air"
		end
		avant_monde["0,13,0"], apres_monde["0,13,0"] = "default:gravel", "default:gravel"
		local p1, p2 = d.boite(c.changent, 2)
		local avant = d.photo(p1, p2, function(p) return avant_monde[d.cle(p)] or "default:stone" end)
		local function apres(autre)
			return d.photo(p1, p2, function(p)
				local k = d.cle(p)
				return (autre or {})[k] or apres_monde[k] or "default:stone"
			end)
		end
		T.ok(d.ecart(avant, apres(), c.attendu, tombe) == nil, "conforme")
		T.contains(d.ecart(avant, apres({ ["2,10,1"] = "air" }), c.attendu, tombe), "(2,10,1)", "un bloc de trop")
		T.contains(d.ecart(avant, apres({ ["0,11,0"] = "air" }), c.attendu, tombe), "(0,11,0)", "le contrôle a disparu")
		T.contains(d.ecart(avant, apres({ ["1,10,1"] = "default:stone" }), c.attendu, tombe), "(1,10,1)", "pas avancé")
		T.ok(d.ecart(avant, apres({ ["0,13,0"] = "air" }), c.attendu, tombe) == nil, "le gravier du plafond tombe : toléré")
		T.ok(d.ecart(avant, apres({ ["-2,13,0"] = "air" }), c.attendu, tombe) ~= nil, "la pierre du plafond : non")
	end)
end)
