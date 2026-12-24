-- Intérieurs (demande de l'administratrice, 2026-12-24) : pièces, meubles adossés, passages libres, orientation.
local T = ...
local ROOT = T.ROOT or "."
local interieurs = dofile(ROOT .. "/plans/interieurs.lua")
local conception = dofile(ROOT .. "/plans/conception.lua")
local orienter = dofile(ROOT .. "/plans/orienter.lua")
local DOS = { [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } }

local function maison(facade, etages, pieces)
	return conception.compiler({ nom = "x", pieces = pieces, volumes = { { largeur = 15, profondeur = 11, etages = etages,
		facade = facade, toit = { type = "croupe" }, ouvertures = { { facade = "sud", type = "porte" } } } } })
end
local function index(plan)
	local t = {}
	for _, n in ipairs(plan.noeuds) do t[n[1] .. "," .. n[2] .. "," .. n[3]] = n end
	return t
end
local function meubles(plan)
	local t, n = {}, 0
	for _, x in ipairs(plan.noeuds) do
		local cle = x[4]:match("^meuble%.(.+)$")
		if cle then t[cle], n = (t[cle] or 0) + 1, n + 1 end
	end
	return t, n
end

T.describe("intérieurs", function()
	T.it("un logement : salon et cuisine en bas, chambre et salle de bain en haut, chacun ses meubles", function()
		local m, n = meubles(maison("travees", 2))
		for _, cle in ipairs({ "canape", "evier", "table", "chaise", "lit", "baignoire", "toilettes" }) do
			T.ok((m[cle] or 0) > 0, cle)
		end
		T.ok(n >= 14, "meubles : " .. n)
	end)

	T.it("les pièces demandées par le programme sont celles qu'on meuble", function()
		local m = meubles(maison("travees", 1, { { usage = "taverne" }, { usage = "bibliotheque" } }))
		T.ok((m.biere or 0) > 0 and (m.bibliotheque or 0) > 0 and not m.lit)
	end)

	T.it("chaque façade × étages : un sol sous chaque meuble, un mur derrière les hauts, la porte dégagée", function()
		for _, facade in ipairs(conception.STYLES_FACADE) do
			for etages = 1, 4 do
				local plan = maison(facade, etages)
				local c, quoi = index(plan), facade .. " " .. etages
				local porte
				for _, n in ipairs(plan.noeuds) do if n[4] == "porte" and not porte then porte = n end end
				for _, n in ipairs(plan.noeuds) do
					local cle = n[4]:match("^meuble%.(.+)$")
					local m = cle and interieurs.MEUBLES[cle]
					if m then
						T.ok(c[n[1] .. "," .. (n[2] - 1) .. "," .. n[3]] ~= nil, quoi .. " : " .. cle .. " dans le vide")
						if m.haut then
							local d = DOS[n[5] % 4]
							local dos = c[(n[1] + d[1]) .. "," .. (n[2] + 1) .. "," .. (n[3] + d[2])]
							T.ok(dos ~= nil and dos[4] ~= "verre", quoi .. " : " .. cle .. " bouche une fenêtre")
						end
						if n[2] == 1 then
							T.ok(math.abs(n[1] - porte[1]) + math.abs(n[3] - porte[3]) > 2, quoi .. " : " .. cle .. " devant la porte")
						end
					end
				end
			end
		end
	end)

	T.it("rien autour de machines ; sans mod de meubles, tout manque sans erreur (sauf les livres)", function()
		local p = interieurs.palette(function(n) return n == "default:bookshelf" and n or nil end, 3)
		T.eq(p["meuble.lit"], false)
		T.eq(p["meuble.bibliotheque"], "default:bookshelf")
		local usine = conception.compiler({ nom = "u", autour = true, volumes = { { largeur = 15, profondeur = 13, etages = 1,
			hauteur_etage = 6, facade = "beton", toit = { type = "plat" } } } })
		T.eq(select(2, meubles(usine)), 0)
	end)

	T.it("le bâtiment tourne, ses meubles aussi ; le lit suit la règle de homedecor", function()
		local plan = { noeuds = { { 0, 1, 0, "meuble.four", 0 }, { 0, 1, 2, "meuble.lit", 0 } } }
		local p = { ["meuble.four"] = "f", ["meuble.lit"] = "l" }
		local est = orienter.compiler(plan, p, { x = 0, y = 0, z = 0 }, "est")
		T.eq(est[1].param2 .. "," .. est[2].param2, "3,5")
		T.eq(orienter.compiler(plan, p, { x = 0, y = 0, z = 0 }, "sud")[2].param2, 3)
	end)
end)
