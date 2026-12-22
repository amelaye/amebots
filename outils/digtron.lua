-- Outils du tunnelier (docs/OUTILS.md §8 ; jalon J7, partie B) : assembler_digtron, forer_digtron, ranger_digtron.
-- Donnés seulement si le mod digtron est là. La machine (corps/digtron.lua) est posée, avancée cycle par cycle et
-- démontée par corps/taches.lua ; tout se fait dans la mine du bot, une machine par bot.
local M = {}
local S = core.get_translator("amebots")
local mine

function M.init(outils_mine)
	mine = outils_mine
	return M
end

function M.disponible() return amebots.digtron.disponible() end

local function texte(s) return core.get_translated_string("fr", s or "") end
local function nom_de(n) return amebots.savoir and amebots.savoir().nom(n) or n end
local function refus(r) return { ok = false, resume = texte(r), duree = "instant" } end
local function plan() return amebots.digtron.plan end

-- Ce qui manque dans le sac pour monter cette machine : « nom × n, … », ou nil.
local function manque(bot, pieces)
	local porte, t = {}, {}
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		porte[p:get_name()] = (porte[p:get_name()] or 0) + p:get_count()
	end
	for _, e in ipairs(plan().materiel(pieces)) do
		local n = e.n - (porte[e.nom] or 0)
		if n > 0 then t[#t + 1] = ("%s ×%d"):format(nom_de(e.nom), n) end
	end
	return #t > 0 and table.concat(t, ", ") or nil
end

-- Le tunnelier du bot, s'il en reste une pièce en place (sinon l'état est oublié).
local function le_sien(bot)
	local m = amebots.digtron.machine(bot)
	if not m then return nil end
	local la = amebots.digtron.presentes(m)
	if #la == 0 then
		amebots.digtron.retenir(bot, nil)
		return nil
	end
	return m, la
end

M.liste = { "assembler_digtron", "forer_digtron", "ranger_digtron" }

M.defs = {
	assembler_digtron = {
		args = { modele = { type = "enum", valeurs = { "tunnelier_3x3", "tunnelier_5x5" }, requis = true },
			orientation = { type = "enum", valeurs = { "nord", "est", "sud", "ouest" }, requis = true } },
		ligne = "assembler_digtron(modele tunnelier_3x3|tunnelier_5x5, orientation) — le monter devant toi",
		executer = function(bot, args, fini)
			local p = mine.pieds(bot)
			if not p then return refus(S("tu n'es pas là")) end
			if le_sien(bot) then return refus(S("tu as déjà un tunnelier : range-le d'abord")) end
			-- le bot se tient au poste : la place de la machine est creusée devant lui, puis elle y est posée
			local d = mine.DIRECTIONS[args.orientation]
			local pied = { x = p.x + 2 * d[1], y = p.y, z = p.z + 2 * d[2] }
			local m, raison = plan().machine(args.modele, pied, args.orientation, amebots.cfg.digtron_section_max)
			if not m then return refus(raison) end
			local etapes = {}
			for arriere = 1, 0, -1 do -- du poste vers la face, du haut vers le bas
				for i = #m.pieces, 1, -1 do
					local q = m.pieces[i]
					if q.nom == plan().TETE then
						etapes[#etapes + 1] = { op = "miner", depuis = m.poste,
							pos = { x = q.pos.x - arriere * d[1], y = q.pos.y, z = q.pos.z - arriere * d[2] } }
					end
				end
			end
			for _, q in ipairs(m.pieces) do
				etapes[#etapes + 1] = { op = "placer", pos = q.pos, nom = q.nom, param2 = q.param2, depuis = m.poste }
			end
			raison = mine.hors_mine(bot, etapes)
			if raison then return refus(raison) end
			local absent = manque(bot, m.pieces)
			if absent then return refus(S("il te manque : @1", absent)) end
			-- retenu dès maintenant : une machine à moitié montée se range aussi
			amebots.digtron.retenir(bot, { modele = args.modele, direction = args.orientation, pied = pied })
			return mine.lancer(bot, "assembler_digtron", etapes, fini, ("tunnelier %d × %d vers %s : %d pièces"):format(
				m.cote, m.cote, args.orientation, #m.pieces))
		end,
	},
	forer_digtron = {
		args = { cycles = { type = "number", min = 1, max = 32, requis = true } },
		ligne = "forer_digtron(cycles 1–32) — avancer d'un bloc par cycle, tout droit",
		executer = function(bot, args, fini)
			local m = le_sien(bot)
			if not m then return refus(S("tu n'as pas de tunnelier monté")) end
			local etapes = {}
			for k = 0, math.floor(args.cycles) - 1 do
				local function avance(p) return { x = p.x + k * m.dir.x, y = p.y, z = p.z + k * m.dir.z } end
				etapes[#etapes + 1] = { op = "cycle", pos = avance(m.controle), depuis = avance(m.poste) }
			end
			local n = #etapes
			local bout = {} -- la dernière face : tout le tunnel reste dans la mine
			for i, q in ipairs(m.pieces) do
				bout[i] = { pos = { x = q.pos.x + n * m.dir.x, y = q.pos.y, z = q.pos.z + n * m.dir.z } }
			end
			local raison = mine.hors_mine(bot, bout)
			if raison then return refus(raison) end
			return mine.lancer(bot, "forer_digtron", etapes, fini, ("%d cycle(s), tunnel de %d × %d"):format(n, m.cote,
				m.cote))
		end,
	},
	ranger_digtron = {
		args = {},
		ligne = "ranger_digtron() — démonter ton tunnelier, tout revient dans ton sac",
		executer = function(bot, _, fini)
			local m, la = le_sien(bot)
			if not m then return refus(S("tu n'as pas de tunnelier monté")) end
			local etapes = { { op = "vider_digtron", pos = m.controle, depuis = m.poste } }
			for i = #la, 1, -1 do etapes[#etapes + 1] = { op = "creuser", pos = la[i].pos, depuis = m.poste } end
			return mine.lancer(bot, "ranger_digtron", etapes, function(ok, raison)
				le_sien(bot) -- plus une pièce en place : oublié
				fini(ok, raison)
			end, ("%d pièces à ranger"):format(#la))
		end,
	},
}

return M
