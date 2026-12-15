-- Corps d'un bot (docs/SPEC.md §3.3) : entité amebots:corps, modèle character.b3d de player_api, peau du bot,
-- nametag au nom du compte (« AmeBot-… » visible : on sait que c'est un AmeBot). static_save = false : le mod recrée
-- les corps à partir de l'état sauvegardé. Jamais de dégâts par le moteur (immortal) ; les points de vie sont un
-- compteur du mod (sante.lua, jalon J3), et un joueur qui frappe un bot ne lui fait rien.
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

function M.apparaitre(fiche, pos)
	local obj = core.add_entity(pos, NOM)
	if not obj then return nil end
	obj:get_luaentity()._bot = fiche.nom
	obj:set_properties({ textures = { peau(fiche) }, nametag = fiche.nom, nametag_color = fiche.couleur,
		infotext = fiche.surnom })
	obj:set_armor_groups({ immortal = 1 })
	obj:set_acceleration({ x = 0, y = -9.81, z = 0 })
	local anim, vitesse = animation("stand")
	if anim then obj:set_animation(anim, vitesse, 0, true) end
	M.objets[fiche.nom] = obj
	core.log("action", ("[amebots] %s apparaît en %s"):format(fiche.nom, core.pos_to_string(vector.round(pos))))
	return obj
end

function M.animer(bot, nom)
	local o = M.objet(bot)
	local anim, vitesse = animation(nom)
	if o and anim then o:set_animation(anim, vitesse, 0, true) end
end

function M.retirer(bot)
	local o = M.objet(bot)
	if o then o:remove() end
	M.objets[bot] = nil
end

return M
