-- Corps d'un bot (docs/SPEC.md §3.3) : entité amebots:corps, modèle character.b3d de player_api, peau du bot,
-- nametag au prénom (administratrice, 2026-12-29) ; le compte « AmeBot-… » se lit en le visant.
-- static_save = false : le mod recrée les corps à partir de l'état sauvegardé. Jamais de dégâts par le moteur
-- (immortal) ; les points de vie sont un compteur du mod (sante.lua, jalon J3), et un joueur qui frappe un bot ne lui
-- fait rien.
local M = { objets = {} } -- [bot] = ObjectRef

local NOM = "amebots:corps"
local MODELE = "character.b3d"

core.register_entity(NOM, {
	initial_properties = {
		visual = "mesh",
		mesh = MODELE,
		textures = { "character.png" },
		visual_size = { x = 1, y = 1 },
		collisionbox = { -0.3, 0.0, -0.3, 0.3, 1.7, 0.3 },
		selectionbox = { -0.3, 0.0, -0.3, 0.3, 1.7, 0.3 },
		stepheight = 0.6,
		physical = true,
		collide_with_objects = false,
		static_save = false,
		makes_footstep_sound = true,
	},
	-- Chute : vitesse d'impact au sol donnée par le moteur (moveresult), plus fiable qu'un suivi de hauteur.
	on_step = function(self, _, moveresult)
		if not self._bot or not moveresult then return end
		for _, c in ipairs(moveresult.collisions) do
			if c.axis == "y" and c.old_velocity.y < 0 then amebots.sante.impact(self._bot, -c.old_velocity.y) end
		end
	end,
	-- Jamais de dégâts par le moteur (immortal) : sante.lua décide (un joueur ne fait rien, une bête blesse).
	on_punch = function(self, frappeur, temps, outil)
		if self._bot then amebots.sante.coup(self._bot, frappeur, temps, outil) end
		return true
	end,
})

-- Coiffe en 3D (docs/PEAUX.md §6) : la tête du modèle est un cube ; visière, bord de chapeau, rebord et lampe de
-- casque sont un maillage généré par tools/make_skins.py (models/amebots_coiffe_<rôle>.obj et sa texture), accroché à
-- la racine du corps (le modèle n'anime jamais la tête seule). Ni frappable, ni sauvegardée ; orpheline, elle s'en va.
local COIFFE = "amebots:coiffe"

core.register_entity(COIFFE, {
	initial_properties = {
		visual = "mesh",
		mesh = "amebots_coiffe_inge.obj",
		textures = { "amebots_coiffe_inge.png" },
		visual_size = { x = 1, y = 1 },
		physical = false,
		collide_with_objects = false,
		pointable = false,
		static_save = false,
		backface_culling = false,
	},
	on_punch = function() return true end,
	on_step = function(self, dtime)
		self._t = (self._t or 0) + dtime
		if self._t < 5 then return end
		self._t = 0
		if not self.object:get_attach() then self.object:remove() end
	end,
})

-- Bulle d'émotion (docs/SPEC.md §7.7) : le visage reste blanc et sans traits (docs/PEAUX.md) ; un symbole flotte
-- quelques secondes au-dessus du nametag, accroché au corps. Une seule par bot.
local BULLE, BULLE_DUREE = "amebots:bulle", 6
local bulles = {} -- [bot] = ObjectRef

core.register_entity(BULLE, {
	initial_properties = {
		visual = "sprite",
		textures = { "amebots_humeur_joie.png" },
		visual_size = { x = 0.6, y = 0.6 },
		physical = false,
		collide_with_objects = false,
		pointable = false,
		static_save = false,
		glow = 8,
	},
	on_punch = function() return true end,
	on_step = function(self, dtime)
		self._t = (self._t or 0) + dtime
		if self._t >= BULLE_DUREE or not self.object:get_attach() then self.object:remove() end
	end,
})

-- Nom de base des fichiers de la coiffe 3D d'un bot (d'après sa peau), ou nil si le fichier manque.
local coiffes = {}
local function coiffe(fiche)
	if coiffes[fiche.nom] == nil then
		local base = fiche.peau:gsub("^amebots_", "amebots_coiffe_"):gsub("%.png$", "")
		local f = io.open(amebots.modpath .. "/models/" .. base .. ".obj", "rb")
		if f then f:close() end
		coiffes[fiche.nom] = f and base or false
	end
	return coiffes[fiche.nom] or nil
end

M.coiffe = coiffe

local function animation(nom)
	local modele = player_api.registered_models[MODELE]
	return modele and modele.animations[nom], modele and modele.animation_speed or 30
end

-- Peau de la fiche si le fichier existe, sinon la peau par défaut (journalisé).
local function peau(fiche)
	local f = io.open(amebots.modpath .. "/textures/" .. fiche.peau, "rb")
	if f then f:close(); return fiche.peau end
	core.log("warning", ("[amebots] peau absente pour %s : %s (tools/make_skins.py)"):format(fiche.nom, fiche.peau))
	return "character.png"
end

function M.objet(bot)
	local o = M.objets[bot]
	if o and o:get_pos() then return o end
	M.objets[bot] = nil
end

-- Le bloc où sont les pieds. Debout sur un bloc, ils sont pile sur l'arête (y = -2,5) et vector.round arrondit loin de
-- zéro : sous y = 0 il donnait le bloc de roche d'en dessous, et « pas de chemin à pied » (constaté le 2026-12-22 :
-- Pioche ne remontait plus de sa mine).
function M.noeud(p)
	return { x = math.floor(p.x + 0.5), y = math.floor(p.y + 0.55), z = math.floor(p.z + 0.5) }
end

function M.apparaitre(fiche, pos)
	local obj = core.add_entity(pos, NOM)
	if not obj then return nil end
	obj:get_luaentity()._bot = fiche.nom
	obj:set_properties({ textures = { peau(fiche) }, nametag = amebots.aides.prenom(fiche),
		nametag_color = fiche.couleur, infotext = fiche.nom })
	obj:set_armor_groups({ immortal = 1 })
	obj:set_acceleration({ x = 0, y = -9.81, z = 0 })
	local anim, vitesse = animation("stand")
	if anim then obj:set_animation(anim, vitesse, 0, true) end
	local base = coiffe(fiche)
	local c = base and core.add_entity(pos, COIFFE)
	if c then
		c:set_properties({ mesh = base .. ".obj", textures = { base .. ".png" } })
		c:set_attach(obj, "", { x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 0 })
	end
	M.objets[fiche.nom] = obj
	core.log("action", ("[amebots] %s apparaît en %s"):format(fiche.nom, core.pos_to_string(vector.round(pos))))
	return obj
end

-- emotion : une clé de humeur.lua (déjà vérifiée), qui a sa texture amebots_humeur_<clé>.png (tools/make_skins.py).
function M.bulle(bot, emotion)
	local corps = M.objet(bot)
	if not corps then return end
	if bulles[bot] and bulles[bot]:get_pos() then bulles[bot]:remove() end
	local o = core.add_entity(corps:get_pos(), BULLE)
	bulles[bot] = o
	if not o then return end
	o:set_properties({ textures = { "amebots_humeur_" .. emotion .. ".png" } })
	o:set_attach(corps, "", { x = 0, y = 26, z = 0 }, { x = 0, y = 0, z = 0 })
end

function M.animer(bot, nom)
	local o = M.objet(bot)
	local anim, vitesse = animation(nom)
	if o and anim then o:set_animation(anim, vitesse, 0, true) end
end

function M.retirer(bot)
	local o = M.objet(bot)
	if o then
		for _, enfant in ipairs(o:get_children()) do enfant:remove() end -- la coiffe, la bulle
		o:remove()
	end
	M.objets[bot] = nil
end

return M
