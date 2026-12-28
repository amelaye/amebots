-- Configuration luacheck (https://github.com/lunarmodules/luacheck)
std = "luajit"
max_line_length = 120
max_string_line_length = false
unused_args = false
allow_defined_top = false

-- seule globale du mod (CLAUDE.md §5)
globals = { "amebots" }

read_globals = {
	"core", "minetest", "vector", "dump", "ItemStack", "VoxelArea", "VoxelManip", "PseudoRandom", "PcgRandom", "SecureRandom",
	string = { fields = { "split", "trim" } },
	table = { fields = { "copy", "indexof", "insert_all", "key_value_swap" } },
	-- mods tiers (lecture seule, intégrations facultatives)
	"areas", "protector", "fakelib", "player_api", "default",
	"advtrains", "atlatc", "technic", "techage", "tubelib2", "networks", "mesecon", "digilines", "pipeworks", "celevator", "laptop",
	"digtron", "farming", "mobs", "chair_lift", "power_generators", "appliances", "chester",
}

-- la veille des trains tient les registres d'advtrains, comme le fait son propre code (corps/voie.lua)
files["corps/voie.lua"] = { globals = { "advtrains", "atlatc" } }
files["tests/"] = { globals = { "core", "minetest", "vector", "dump", "ItemStack", "os", "string", "table", "amebots", "fakelib",
	"areas", "player_api", "default", "advtrains" } }
files[".tests/"] = files["tests/"]
files["tools/amebots_dev/"] = { globals = { "core", "minetest" } }
files["tests/integration/amebots_itest/"] = { globals = { "core", "minetest", "advtrains" } }
exclude_files = { ".deps/", ".run/", "tests/_tmp/", "dist/" }
