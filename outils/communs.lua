-- Outils communs disponibles (docs/OUTILS.md §4). Jalon J4 : attendre, aller, rentrer, inventaire, observer ; les
-- autres arrivent avec leur jalon. Seuls les outils écrits ici entrent dans l'énumération du schéma et dans le
-- catalogue du prompt : le modèle ne peut demander que ce qui existe.
-- Chaque outil : args (définitions, esprit/decision.lua), ligne (catalogue), executer(bot, args, fini, ctx) -> résultat
-- { ok, resume, duree = "instant" | "tache" | "attente" } ; une tâche appelle fini(ok, resume) à la fin.
-- ctx.meta : contexte du déclencheur (statut de qui a parlé) — noter_consigne n'obéit qu'à l'administratrice.
local M = {}
local S = core.get_translator("amebots")

local function texte(s) return core.get_translated_string("fr", s or "") end

local function pos_bot(nom)
	local o = amebots.presence.entite.objet(nom)
	return o and vector.round(o:get_pos())
end

-- Lieu désigné par le modèle (docs/OUTILS.md §3) : « ici », « base », un repère, un bot, ou {x, y, z}. Jamais un
-- joueur : un humain n'est jamais une cible.
function M.lieu(bot, cible)
	if type(cible) == "table" then return cible end
	local c = amebots.normaliser(cible)
	if c == "ici" then return pos_bot(bot) end
	if c == "base" then -- « la base du bot » (docs/OUTILS.md §3) : sa place, là où il apparaît et revient
		local p = amebots.presence.place_base(bot)
		if p then return p end
	end
	local reperes = amebots.zones.reperes()
	for nom, p in pairs(reperes) do
		if amebots.normaliser(nom) == c then return p end
	end
	if c == "base" then return amebots.presence.centre() end -- sans repère « base » : amebots_base
	local f = amebots.trouver(cible)
	if f then
		local p = pos_bot(f.nom)
		return p and { x = p.x + 1, y = p.y, z = p.z } or nil, S("@1 n'est pas là", f.surnom)
	end
	return nil, S("lieu inconnu : @1", cible)
end

M.liste = { "attendre", "aller", "rentrer", "inventaire", "observer", "noter_consigne", "demander_validation" }

M.defs = {
	attendre = {
		args = { secondes = { type = "number", min = 5, max = 600, requis = true }, raison = { type = "string", max = 120 } },
		ligne = "attendre(secondes 5–600, raison) — ne rien faire un moment",
		executer = function(_, args)
			return { ok = true, resume = ("tu attends %d s"):format(args.secondes), duree = "attente",
				secondes = args.secondes }
		end,
	},
	aller = {
		args = { cible = { type = "lieu", requis = true } },
		ligne = "aller(cible) — aller à un repère, à la base, près d'un bot, ou à {x,y,z} dans tes zones",
		executer = function(bot, args, fini)
			local pos, raison = M.lieu(bot, args.cible)
			if not pos then return { ok = false, resume = texte(raison), duree = "instant" } end
			local ici = pos_bot(bot)
			if ici and math.abs(ici.x - pos.x) <= 1 and math.abs(ici.z - pos.z) <= 1 and math.abs(ici.y - pos.y) <= 2 then
				return { ok = true, resume = "tu y es déjà", duree = "instant" } -- pas de tâche : pas de relance sans fin
			end
			local f = amebots.fiches.par_nom[bot]
			local mode = table.concat(f.deplacement, ","):find("vol", 1, true) and "vol" or "marche"
			local ok, r = amebots.deplacement.aller(bot, pos, mode, fini)
			if not ok then return { ok = false, resume = texte(r), duree = "instant" } end
			return { ok = true, resume = "en route", duree = "tache" }
		end,
	},
	rentrer = {
		args = {},
		ligne = "rentrer() — retourner à la base",
		executer = function(bot, _, fini) return M.defs.aller.executer(bot, { cible = "base" }, fini) end,
	},
	inventaire = {
		args = {},
		ligne = "inventaire() — voir ce que tu portes",
		executer = function(bot)
			local t = {}
			for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
				if not pile:is_empty() then
					local def = core.registered_items[pile:get_name()] or {}
					local nom = texte(def.description or pile:get_name()):gsub("\n.*", "")
					t[#t + 1] = ("%s ×%d"):format(nom, pile:get_count())
				end
			end
			return { ok = true, resume = #t > 0 and table.concat(t, ", ") or "rien", duree = "instant" }
		end,
	},
	observer = {
		args = { rayon = { type = "number", min = 4, max = 16 } },
		ligne = "observer(rayon 4–16) — regarder autour de toi : bots, joueurs, zone, repères",
		executer = function(bot, args)
			local p = pos_bot(bot)
			if not p then return { ok = false, resume = "tu n'es pas là", duree = "instant" } end
			local r, t = args.rayon or 8, {}
			for _, f in ipairs(amebots.fiches.liste) do
				local q = f.nom ~= bot and pos_bot(f.nom)
				local d = q and vector.distance(p, q)
				if d and d <= r then t[#t + 1] = ("%s à %d blocs"):format(f.surnom, math.floor(d + 0.5)) end
			end
			for _, j in ipairs(core.get_connected_players()) do
				if vector.distance(p, j:get_pos()) <= r then t[#t + 1] = "joueur " .. j:get_player_name() end
			end
			local z = amebots.zones.zone_de_travail(bot, p)
			t[#t + 1] = z and ("tu es dans ta zone %d (%s)"):format(z.id, z.type) or "tu es hors de tes zones"
			for nom, q in pairs(amebots.zones.reperes()) do
				if vector.distance(p, q) <= r * 2 then t[#t + 1] = "repère " .. nom end
			end
			table.sort(t)
			return { ok = true, resume = table.concat(t, " ; "), duree = "instant" }
		end,
	},
	noter_consigne = {
		args = { texte = { type = "string", max = 200, requis = true } },
		ligne = "noter_consigne(texte) — retenir pour toujours une consigne que la Reine vient de te donner",
		executer = function(bot, args, _, ctx)
			local meta = ctx and ctx.meta or {}
			if meta.statut ~= "ADMIN" then
				return { ok = false, resume = "seulement quand la Reine elle-même te donne une consigne", duree = "instant" }
			end
			local id, err = amebots.consignes.ajouter(bot, args.texte, meta.interlocuteur)
			if not id then return { ok = false, resume = texte(err), duree = "instant" } end
			return { ok = true, resume = ("consigne n° %d notée"):format(id), duree = "instant" }
		end,
	},
	demander_validation = {
		args = { sujet = { type = "string", max = 80, requis = true }, details = { type = "string", max = 300 },
			lieu = { type = "lieu" } },
		ligne = "demander_validation(sujet, details, lieu) — demander l'accord de la Reine (grand chantier, grande zone)",
		executer = function(bot, args)
			local lieu = type(args.lieu) == "table" and core.pos_to_string(args.lieu) or args.lieu
			local id, err = amebots.validations.demander(bot, args.sujet, args.details or "", lieu)
			if not id then return { ok = false, resume = texte(err), duree = "instant" } end
			return { ok = true, resume = ("demande n° %d envoyée à la Reine ; en attendant, fais autre chose"):format(id),
				duree = "instant" }
		end,
	},
}

return M
