-- Ce qu'un bot tient en main (administratrice, 2026-12-30 : « on ne voit pas les outils qu'ils ont en mains » ;
-- docs/SPEC.md §3.3) : l'objet de sa dernière action, et son bras qui travaille ; au repos, l'outil de son métier s'il
-- l'a dans son sac ; rien au lit. Accroché à la main droite du corps, comme pour un joueur : au même endroit que
-- visible_wielditem quand il est là. Pour l'œil seulement : l'action se fait avec le faux joueur (inventaire.lua).
local M = {}
local ENTITE = "amebots:en_main"
local REPOS = 20       -- secondes sans rien faire avant de reprendre l'outil du métier
local GESTE = 0.7      -- durée d'un geste (poser, semer, labourer)
local tenus = {}       -- [bot] = { objet, obj, corps, vu, geste (fin du mouvement du bras) }

local maintenant = amebots.aides.maintenant

core.register_entity(ENTITE, {
	initial_properties = { visual = "wielditem", wield_item = "", visual_size = { x = 0.25, y = 0.25 }, physical = false,
		collide_with_objects = false, pointable = false, static_save = false, backface_culling = false },
	on_punch = function() return true end,
	on_step = function(self, dtime) -- orpheline, elle s'en va
		self._t = (self._t or 0) + dtime
		if self._t < 5 then return end
		self._t = 0
		if not self.object:get_attach() then self.object:remove() end
	end,
})

-- L'outil de chaque métier : le premier groupe d'objets, ou nom (une clé n'a pas de groupe), trouvé dans le sac.
local METIERS = {
	mineur = { "pickaxe" }, fermier = { "hoe", "shovel" }, batisseuse = { "axe" }, cheminot = { "shovel" },
	ingenieur = { "wrench", "screwdriver", "pickaxe" },
}
local SANS_GROUPE = { wrench = true, screwdriver = true }
function M.du_metier(fiche, noms)
	for _, sorte in ipairs(METIERS[fiche.metier] or {}) do
		for _, nom in ipairs(noms) do
			if core.get_item_group(nom, sorte) > 0 or SANS_GROUPE[sorte] and nom:find(sorte, 1, true) then return nom end
		end
	end
	return ""
end

-- Où et comment l'objet se tient : { os, position, rotation, taille }.
local function prise(objet)
	local vw = rawget(_G, "visible_wielditem")
	local ok, a = pcall(function() return vw and vw.get_attachment("character.b3d", objet) end)
	if ok and a and a.position and a.rotation then
		local p, s = a.position, a.scale or 0.25
		return a.bonename or "Arm_Right", { x = p.x * 10, y = (p.y + s / 2) * 10, z = p.z * 10 }, a.rotation, s
	end
	return "Arm_Right", { x = 0, y = 5.5, z = 3 }, { x = -90, y = 225, z = 90 }, 0.25
end

local function lacher(e)
	if e.obj and e.obj:get_pos() then e.obj:remove() end
	e.obj, e.objet, e.corps = nil, "", nil
end

-- Met cet objet dans sa main (« » : rien). Sans effet s'il le tient déjà.
local function mettre(bot, objet)
	local corps = amebots.presence.entite.objet(bot)
	local e = tenus[bot] or { objet = "" }
	tenus[bot] = e
	if not corps then return lacher(e) end
	if objet ~= "" and not core.registered_items[objet] then objet = "" end
	if e.objet == objet and (objet == "" or e.corps == corps and e.obj and e.obj:get_pos()) then return end
	if objet == "" then return lacher(e) end
	if e.corps ~= corps or not (e.obj and e.obj:get_pos()) then
		lacher(e)
		e.obj = core.add_entity(corps:get_pos(), ENTITE)
		if not e.obj then return end
	end
	local os_, position, rotation, taille = prise(objet)
	e.obj:set_properties({ wield_item = objet, visual_size = { x = taille, y = taille, z = taille },
		glow = core.registered_items[objet].light_source or 0 })
	e.obj:set_attach(corps, os_, position, rotation)
	e.objet, e.corps = objet, corps
end

-- Il pourrait bouger le bras : ni en route, ni assis, ni couché (leurs propres animations).
local function debout(bot)
	return not amebots.deplacement.en_cours[bot] and not amebots.telesiege.assis(bot) and not amebots.sommeil.dort(bot)
end

-- Il se sert de cet objet, pendant `duree` secondes (un geste, si absent).
function M.servir(bot, objet, duree)
	if not amebots.presence.entite.objet(bot) then return end
	mettre(bot, objet or "")
	local e, t = tenus[bot], maintenant()
	e.vu = t
	if not e.geste and debout(bot) then amebots.presence.entite.animer(bot, "mine") end
	e.geste = math.max(e.geste or 0, t + (duree or GESTE))
end

-- Toutes les demi-secondes (boucle.lua) : le bras retombe, puis l'outil du métier revient.
function M.pas()
	local t = maintenant()
	for _, f in ipairs(amebots.fiches.liste) do
		local bot = f.nom
		local e = tenus[bot]
		if not amebots.presence.entite.objet(bot) then
			if e then lacher(e) end
			tenus[bot] = nil
		else
			if e and e.geste and t >= e.geste then
				e.geste = nil
				if debout(bot) then amebots.presence.entite.animer(bot, "stand") end
			end
			if amebots.sommeil.dort(bot) then
				mettre(bot, "")
			elseif not e or not e.geste and t - (e.vu or 0) >= REPOS then
				local noms = {}
				for _, pile in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
					if not pile:is_empty() then noms[#noms + 1] = pile:get_name() end
				end
				mettre(bot, M.du_metier(f, noms))
				tenus[bot].vu = t - REPOS / 2 -- son sac est relu toutes les dix secondes, pas à chaque pas
			end
		end
	end
end

-- Pour les tests : ce qu'il tient.
function M.tenu(bot) return tenus[bot] and tenus[bot].objet or "" end

return M
