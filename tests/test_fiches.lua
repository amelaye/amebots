-- Fiches des personnages (fiches.lua) : lecture, validation, recherche par nom, surnom ou appel.
local T = ...
package.path = T.Mock.ROOT .. "/?.lua;" .. package.path
local fiches = dofile(T.Mock.ROOT .. "/fiches.lua")

local function lire(chemin)
	local f = assert(io.open(chemin, "r"))
	local t = f:read("*a")
	f:close()
	return t
end

local function lister(dossier)
	local t = {}
	local p = io.popen('ls -1 "' .. dossier .. '"')
	for l in p:lines() do t[#t + 1] = l end
	p:close()
	return t
end

local tout = fiches.charger(T.Mock.ROOT .. "/bots/personas", lister, lire)

T.describe("fiches des bots", function()
	T.it("les 7 fiches se chargent sans erreur, triées par nom", function()
		local f, erreurs = fiches.charger(T.Mock.ROOT .. "/bots/personas", lister, lire)
		T.eq(#erreurs, 0, table.concat(erreurs, " ; "))
		T.eq(#f.liste, 7)
		T.eq(f.liste[1].nom, "AmeBot-Builder1")
		T.eq(f.liste[7].nom, "AmeBot-Miner2")
	end)

	T.it("champs : privilèges en liste, couleur sans guillemets, phrases « occupé » FR et EN", function()
		local archi = tout.par_nom["AmeBot-Builder1"]
		T.eq(archi.surnom, "Archi")
		T.eq(table.concat(archi.privileges, ","), "interact,shout,give,fly,noclip,teleport")
		T.eq(archi.couleur, "#E8A33D")
		T.ok(#archi.occupe >= 3 and #archi.occupe_en >= 3, "phrases occupé")
		T.contains(archi.sections.Voix, "Tu es AmeBot-Builder1")
	end)

	T.it("Sillon et Treuil : privilèges par défaut seulement (Q24)", function()
		T.eq(table.concat(tout.par_nom["AmeBot-Fermier1"].privileges, ","), "interact,shout")
		T.eq(table.concat(tout.par_nom["AmeBot-Inge2"].privileges, ","), "interact,shout")
	end)

	T.it("fiche invalide refusée (champ manquant, nom qui n'est pas un AmeBot, modèle sans étiquette)", function()
		local _, err = fiches.analyser("---\nnom: AmeBot-X\n---\n## Voix\n")
		T.contains(err, "champ manquant")
		local pioche = lire(T.Mock.ROOT .. "/bots/personas/AmeBot-Miner1.md")
		_, err = fiches.analyser((pioche:gsub("nom: AmeBot%-Miner1", "nom: alice")))
		T.contains(err, "nom invalide")
		_, err = fiches.analyser((pioche:gsub("\nollama: [^\n]+", "\nollama: mistral")))
		T.contains(err, "modèle Ollama invalide")
		_, err = fiches.analyser((pioche:gsub("\nollama: [^\n]+", "\nollama: \"a b:1\"")))
		T.contains(err, "modèle Ollama invalide")
	end)

	T.it("chaque bot a son propre modèle d'Ollama, différent des six autres (exigence, SPEC §5.4)", function()
		local vus = {}
		for _, f in ipairs(tout.liste) do
			T.ok(fiches.modele_valide(f.ollama), f.surnom .. " : " .. tostring(f.ollama))
			T.eq(vus[f.ollama], nil, f.surnom .. " : modèle déjà pris par " .. tostring(vus[f.ollama]))
			vus[f.ollama] = f.surnom
		end
	end)
end)

T.describe("désigner un bot", function()
	T.it("nom, surnom, appel ; casse et accents ignorés", function()
		T.eq(fiches.trouver(tout, "Pioche").nom, "AmeBot-Miner1")
		T.eq(fiches.trouver(tout, "AMEBOT-MINER1").nom, "AmeBot-Miner1")
		T.eq(fiches.trouver(tout, "galene").nom, "AmeBot-Miner2")
		T.eq(fiches.trouver(tout, "GALÈNE").nom, "AmeBot-Miner2")
		T.eq(fiches.trouver(tout, "le chef").nom, "AmeBot-Cheminot1")
		T.eq(fiches.trouver(tout, "  treuil ").nom, "AmeBot-Inge2")
	end)

	T.it("inconnu ou vide : nil", function()
		T.eq(fiches.trouver(tout, "alice"), nil)
		T.eq(fiches.trouver(tout, ""), nil)
	end)
end)
