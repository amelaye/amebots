-- Tables de pose du câble (_steel_rope, _steel_rope_place, _friction), lues dans le vrai chair_lift par le moteur le
-- 2026-12-23 : données de .tests/test_telesieges.lua, jamais lues par le mod. L'itest (partie 9) utilise le vrai mod.
return {
	["chair_lift:pole_arm_end_rope"] = { cable = { backward = { "left" }, backward_offset = { x = 0.5, y = 0, z = 0
		}, forward = { "right" }, forward_offset = { x = -0.5, y = 0, z = 0 } }, frottement = 0.75, pose = { back = {
		back_left = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 2, [1] = 3, [2] = 0, [3] = 1 }, sides = {
		"left" } }, back_right = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 3, [1] = 0, [2] = 1, [3] = 2
		}, sides = { "right" } }, left = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 21, [1] = 20, [2] =
		23, [3] = 22 }, sides = { "left" } }, nearest = { [1] = "right", [2] = "left", back_left = { "back", "left" },
		back_right = { "back", "right" } }, right = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 1, [1] = 2,
		[2] = 3, [3] = 0 }, sides = { "right" } } }, bottom = { left = { name = "chair_lift:steel_rope_ver", param2 =
		{ [0] = 3, [1] = 0, [2] = 1, [3] = 2 }, sides = { "left" } }, nearest = { "right", "left" }, right = { name =
		"chair_lift:steel_rope_ver", param2 = { [0] = 1, [1] = 2, [2] = 3, [3] = 0 }, sides = { "right" } } }, front =
		{ front_left = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 1, [1] = 2, [2] = 3, [3] = 0 }, sides
		= { "left" } }, front_right = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 0, [1] = 1, [2] = 2,
		[3] = 3 }, sides = { "right" } }, left = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 3, [1] = 0,
		[2] = 1, [3] = 2 }, sides = { "left" } }, nearest = { [1] = "right", [2] = "left", front_left = { "front",
		"left" }, front_right = { "front", "right" } }, right = { name = "chair_lift:steel_rope_hor", param2 = { [0] =
		23, [1] = 22, [2] = 21, [3] = 20 }, sides = { "right" } } }, left = { name = "chair_lift:steel_rope", param2 =
		{ [0] = 3, [1] = 2, [2] = 1, [3] = 0 }, sides = { "left" } }, right = { name = "chair_lift:steel_rope", param2
		= { [0] = 1, [1] = 0, [2] = 3, [3] = 2 }, sides = { "right" } }, top = { left = { name =
		"chair_lift:steel_rope_ver", param2 = { [0] = 21, [1] = 20, [2] = 23, [3] = 22 }, sides = { "left" } },
		nearest = { "right", "left" }, right = { name = "chair_lift:steel_rope_ver", param2 = { [0] = 23, [1] = 22,
		[2] = 21, [3] = 20 }, sides = { "right" } } } } },
	["chair_lift:steel_rope"] = { cable = { backward = { "back" }, backward_offset = { x = 0, y = 0, z = 0.5 },
		forward = { "front" }, forward_offset = { x = 0, y = 0, z = -0.5 } }, frottement = 0.01, pose = { back = {
		name = "chair_lift:steel_rope", param2 = { [0] = 0, [1] = 1, [2] = 2, [3] = 3 }, sides = { "back" } }, front =
		{ name = "chair_lift:steel_rope", param2 = { [0] = 0, [1] = 1, [2] = 2, [3] = 3 }, sides = { "front" } } } },
	["chair_lift:steel_rope_hor"] = { cable = { backward = { "back" }, backward_offset = { x = 0, y = 0, z = 0.5 },
		forward = { "front", "right" }, forward_offset = { x = -0.5, y = 0, z = -0.5 } }, frottement = 0.01, pose = {
		back = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 2, [1] = 3, [2] = 0, [20] = 22, [21] = 23, [22]
		= 20, [23] = 21, [3] = 1 }, sides = { "back" } }, front = { name = "chair_lift:steel_rope_hor", param2 = { [0]
		= 2, [1] = 3, [2] = 0, [20] = 22, [21] = 23, [22] = 20, [23] = 21, [3] = 1 }, sides = { "front", "right" } } }
		},
	["chair_lift:steel_rope_hor_2"] = { cable = { backward = { "left" }, backward_offset = { x = 0.5, y = 0, z = 0
		}, forward = { "front" }, forward_offset = { x = 0, y = 0, z = -0.5 } }, frottement = 0.01, pose = { front = {
		name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 2, [1] = 3, [2] = 0, [3] = 1 }, sides = { "front" } },
		left = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 2, [1] = 3, [2] = 0, [3] = 1 }, sides = {
		"left" } } } },
	["chair_lift:steel_rope_ver"] = { cable = { backward = { "back" }, backward_offset = { x = 0, y = 0, z = 0.5 },
		forward = { "front", "bottom" }, forward_offset = { x = 0, y = -0.5, z = -0.5 }, offset = { x = 0, y = 0.25, z
		= 0 } }, frottement = 0.02, pose = { back = { name = "chair_lift:steel_rope_ver", param2 = { [0] = 22, [1] =
		21, [2] = 20, [20] = 2, [21] = 1, [22] = 0, [23] = 3, [3] = 23 }, sides = { "back" } }, front = { name =
		"chair_lift:steel_rope_ver", param2 = { [0] = 22, [1] = 21, [2] = 20, [20] = 2, [21] = 1, [22] = 0, [23] = 3,
		[3] = 23 }, sides = { "front", "bottom" } } } },
	["chair_lift:wheel_powered_rope"] = { cable = { backward = { "left" }, backward_offset = { x = 0.5, y = 0, z =
		0 }, forward = { "right" }, forward_offset = { x = -0.5, y = 0, z = 0 } }, frottement = 5, pose = { back = {
		back_left = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 2, [1] = 3, [2] = 0, [3] = 1 }, sides = {
		"left" } }, back_right = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 3, [1] = 0, [2] = 1, [3] = 2
		}, sides = { "right" } }, left = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 21, [1] = 20, [2] =
		23, [3] = 22 }, sides = { "left" } }, nearest = { [1] = "right", [2] = "left", back_left = { "back", "left" },
		back_right = { "back", "right" } }, right = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 1, [1] = 2,
		[2] = 3, [3] = 0 }, sides = { "right" } } }, bottom = { left = { name = "chair_lift:steel_rope_ver", param2 =
		{ [0] = 3, [1] = 0, [2] = 1, [3] = 2 }, sides = { "left" } }, nearest = { "right", "left" }, right = { name =
		"chair_lift:steel_rope_ver", param2 = { [0] = 1, [1] = 2, [2] = 3, [3] = 0 }, sides = { "right" } } }, front =
		{ front_left = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 1, [1] = 2, [2] = 3, [3] = 0 }, sides
		= { "left" } }, front_right = { name = "chair_lift:steel_rope_hor_2", param2 = { [0] = 0, [1] = 1, [2] = 2,
		[3] = 3 }, sides = { "right" } }, left = { name = "chair_lift:steel_rope_hor", param2 = { [0] = 3, [1] = 0,
		[2] = 1, [3] = 2 }, sides = { "left" } }, nearest = { [1] = "right", [2] = "left", front_left = { "front",
		"left" }, front_right = { "front", "right" } }, right = { name = "chair_lift:steel_rope_hor", param2 = { [0] =
		23, [1] = 22, [2] = 21, [3] = 20 }, sides = { "right" } } }, left = { name = "chair_lift:steel_rope", param2 =
		{ [0] = 3, [1] = 2, [2] = 1, [3] = 0 }, sides = { "left" } }, right = { name = "chair_lift:steel_rope", param2
		= { [0] = 1, [1] = 0, [2] = 3, [3] = 2 }, sides = { "right" } }, top = { left = { name =
		"chair_lift:steel_rope_ver", param2 = { [0] = 21, [1] = 20, [2] = 23, [3] = 22 }, sides = { "left" } },
		nearest = { "right", "left" }, right = { name = "chair_lift:steel_rope_ver", param2 = { [0] = 23, [1] = 22,
		[2] = 21, [3] = 20 }, sides = { "right" } } } } } }
