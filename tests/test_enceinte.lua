-- Usines (demande de l'administratrice, 2026-12-24) : halle aux mesures des machines, modèles variés, chantier qui
-- contourne les machines, étais de terre, fondations seulement sous ce qui touche le sol.
local T = ...
local ROOT = T.ROOT or "."
local usines = dofile(ROOT .. "/plans/usines.lua")
local conception = dofile(ROOT .. "/plans/conception.lua")

T.describe("usines : modèles", function()
	T.it("mesures : deux blocs libres autour des machines, trois au-dessus ; trop étalé ou zone trop basse : refus",
		function()
		local m = usines.mesures(9, 6, 2, 32)
		T.eq(m.largeur .. "×" .. m.profondeur .. "×" .. m.hauteur, "15×13×6")
		T.eq(usines.mesures(24, 6, 2, 32), nil)
		T.eq(usines.mesures(9, 6, 8, 9), nil)
		T.eq(usines.mesures(9, 6, 4, 11).hauteur, 6, "sous un plafond bas, des murs plus bas")
	end)

	T.it("chaque modèle × graine × portail : compilé, l'intérieur libre à hauteur d'homme, un passage de plain-pied",
		function()
		for _, modele in ipairs(usines.MODELES) do
			for graine = 0, 5 do
				local portail = ({ "sud", "nord", "est", "ouest" })[graine % 4 + 1]
				local mes = usines.mesures(7 + graine, 5, 2, 32)
				local prog = usines.programme(modele, mes, { graine = graine, portail = portail, plafond = 32,
					place = { sud = 18, nord = 18, est = 18, ouest = 18 } })
				local plan = conception.compiler(prog)
				while not plan and usines.alleger(prog) do plan = conception.compiler(prog) end
				local quoi = modele .. " " .. graine .. " " .. portail
				T.ok(plan ~= nil, quoi)
				local pris, m = {}, plan.murs
				for _, n in ipairs(plan.noeuds) do pris[n[1] .. "," .. n[2] .. "," .. n[3]] = n[4] end
				for x = m.x0 + 2, m.x1 - 2 do
					for z = m.z0 + 2, m.z1 - 2 do
						for y = 0, 3 do T.eq(pris[x .. "," .. y .. "," .. z], nil, quoi .. " : intérieur libre") end
						T.eq(pris[x .. ",-1," .. z], "sol", quoi .. " : plancher au ras du sol")
					end
				end
				local cx, cz = (m.x0 + m.x1) / 2, (m.z0 + m.z1) / 2
				local px = portail == "est" and m.x1 or portail == "ouest" and m.x0 or cx
				local pz = portail == "nord" and m.z1 or portail == "sud" and m.z0 or cz
				for y = 0, 2 do T.eq(pris[px .. "," .. y .. "," .. pz], nil, quoi .. " : le portail est ouvert") end
			end
		end
	end)

	T.it("la graine fait varier : deux usines du même modèle ne se ressemblent pas", function()
		local vues, n = {}, 0
		for graine = 0, 7 do
			local p = usines.programme("manufacture", usines.mesures(9, 6, 2, 32), { graine = graine, plafond = 32,
				place = { sud = 18, nord = 18, est = 18, ouest = 18 } })
			local cle = p.volumes[1].toit.type
			for _, o in ipairs(p.ornements) do cle = cle .. o.type .. o.facade .. (o.position or "") end
			if not vues[cle] then vues[cle], n = true, n + 1 end
		end
		T.ok(n >= 4, "différentes : " .. n)
	end)

	T.it("un dessin d'Archi ajusté : la halle aux bonnes mesures, un portail, les ailes écartées ou retirées", function()
		local p = usines.ajuster({ nom = "x", volumes = { { x = 0, z = 0, largeur = 9, profondeur = 7, etages = 3,
			toit = { type = "croupe" }, ouvertures = { { facade = "sud", type = "porte" } } },
			{ x = 8, z = 0, largeur = 7, profondeur = 7, etages = 2, toit = { type = "plat" } },
			{ x = 0, z = 0, largeur = 5, profondeur = 5, etages = 4, toit = { type = "plat" } } } },
			{ largeur = 15, profondeur = 13, hauteur = 7 }, "est")
		T.eq(#p.volumes, 2, "l'aile posée sur la halle est retirée")
		T.eq(p.volumes[1].largeur .. "," .. p.volumes[1].etages .. "," .. p.volumes[1].hauteur_etage, "15,1,7")
		T.eq(p.volumes[2].x, 11)
		T.eq(p.volumes[1].ouvertures[1].type .. p.volumes[1].ouvertures[1].facade, "portailest")
	end)
end)

T.describe("chantier : autour des machines, étais", function()
	T.it("aucune case d'une machine n'est prise, ni le sol sous elle", function()
		T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		local c = dofile(ROOT .. "/outils/construction.lua")
		local function n(x, y, z) return { pos = { x = x, y = y, z = z }, nom = "a" } end
		local r = c.laisser({ n(1, 9, 1), n(1, 8, 1), n(2, 9, 1), n(2, 8, 1), n(1, 12, 1) },
			{ y0 = 9, cases = { ["1,9,1"] = true } })
		T.eq(#r, 3)
		T.eq(r[1].pos.x .. "," .. r[2].pos.x .. "," .. r[3].pos.y, "2,2,12")
	end)

	T.it("ordre de travail : par rangée, puis par carrés de 5 × 5 d'une seule place, tout à portée", function()
		T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		local c = dofile(ROOT .. "/outils/construction.lua")
		local e = {}
		for y = 1, 2 do for z = 0, 11 do for x = 0, 11 do
			e[#e + 1] = { op = "placer", pos = { x = x, y = y, z = z }, nom = "a" }
		end end end
		local t, places, avant = c.ranger(e), 0, nil
		T.eq(#t, #e)
		for i, x in ipairs(t) do
			local p = x.poste()
			T.ok(vector.distance({ x = p.x, y = p.y + 1.5, z = p.z }, x.pos) <= 4, "à portée")
			if i > 1 then T.ok(x.pos.y >= t[i - 1].pos.y, "de bas en haut") end
			if not avant or p.x ~= avant.x or p.z ~= avant.z or p.y ~= avant.y then places = places + 1 end
			avant = p
		end
		T.eq(places, 18, "neuf places par rangée")
	end)

	T.it("un bloc dans le vide s'appuie sur une motte de terre, reprise à la fin de sa rangée", function()
		T.env({ settings = { amebots_territoire = "-48,-48,48,48" } })
		local c = dofile(ROOT .. "/outils/construction.lua")
		local function placer(x, y, z) return { op = "placer", pos = { x = x, y = y, z = z }, nom = "default:brick" } end
		local t = c.etayer({ placer(0, 1, 0), placer(0, 2, 0), placer(4, 2, 0), placer(5, 2, 0), placer(0, 3, 0) },
			function(p) return p.y <= 0, p.y > 0 end)
		local s = {}
		for _, e in ipairs(t) do s[#s + 1] = e.op:sub(1, 1) .. e.pos.x .. e.pos.y .. (e.nom == "default:dirt" and "t"
			or "") end
		T.eq(table.concat(s, " "), "p01 p02 p41t p42 p52 c41 p03")
	end)
end)
