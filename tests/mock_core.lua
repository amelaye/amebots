-- Mock MINIMAL de l'API Luanti pour charger amebots hors moteur (LuaJIT). Il grandit jalon par jalon avec ce que le
-- mod utilise vraiment (skill amebots-testing : entités, comptes, protection, forceload… aux jalons J2 et J3). Ce
-- n'est PAS le moteur : seuls les tests d'intégration (tests/integration/) prouvent le comportement réel.
--
-- Utilisation (voir tests/harness.lua) :
--   local env = Mock.new({ settings = {...} })
--   env.http_handler = function(req) return { succeeded = true, code = 200, data = "..." } end
--   env:load()                       -- exécute init.lua d'amebots dans ce mock
--   env:say("alice", "Archi, ...")   -- callbacks de chat ; env:command("dev", "amebots", "status")
--   env:step(1)                      -- avance le temps : timers, réponses HTTP, globalsteps
local json = require("tests.json")

-- Aides du moteur (builtin/common/misc_helpers.lua), présentes avant tout chargement : les modules purs s'en servent.
function string.split(str, delim) -- ici sans motif ni morceau vide, comme le moteur par défaut
	local t = {}
	for m in str:gmatch("[^" .. (delim or ","):gsub("%W", "%%%0") .. "]+") do t[#t + 1] = m end
	return t
end
function string.trim(str) return (str:match("^%s*(.-)%s*$")) end
function table.copy(t)
	local c = {}
	for k, v in pairs(t) do c[k] = type(v) == "table" and table.copy(v) or v end
	return c
end
function table.indexof(list, val)
	for i, v in ipairs(list) do if v == val then return i end end
	return -1
end

local Mock = {}
Mock.__index = Mock

local ROOT = (arg and arg[0] and arg[0]:match("^(.*)/tests/run%.lua$")) or "."
Mock.ROOT = ROOT

local function plain(text) return (tostring(text):gsub("\27%([^)]*%)", ""):gsub("\27.", "")) end

function Mock.new(opts)
	opts = opts or {}
	local env = setmetatable({
		opts = opts,
		time = 0,
		timers = {},
		http_queue = {},
		http_requests = {},
		chat = {},          -- { to = "*" | nom, text = brut, plain = sans couleurs }
		logs = {},          -- { level, text }
		storage = {},
		settings = opts.settings or {},
		http_api_requested = 0,
	}, Mock)
	env.http_handler = opts.http_handler

	local core = {
		registered_nodes = {}, registered_items = {}, registered_aliases = {}, registered_chatcommands = {},
		registered_ores = {}, registered_decorations = {},
		registered_on_chat_messages = {}, registered_globalsteps = {}, registered_entities = {},
		registered_on_joinplayers = {}, registered_on_leaveplayers = {}, registered_privileges = {},
	}
	env.core = core
	local modpaths = { amebots = ROOT, default = "/mock/default", player_api = "/mock/player_api",
		fakelib = "/mock/fakelib" }
	for name, path in pairs(opts.mods or {}) do modpaths[name] = path end
	env.modpaths = modpaths

	function core.get_modpath(name) return modpaths[name] end
	function core.get_modnames()
		local t = {}
		for k in pairs(modpaths) do t[#t + 1] = k end
		table.sort(t)
		return t
	end
	function core.get_current_modname() return "amebots" end
	function core.get_worldpath() return ROOT .. "/tests/_tmp/world" end
	function core.log(level, text)
		if text == nil then level, text = "none", level end
		env.logs[#env.logs + 1] = { level = level, text = tostring(text) }
	end
	core.settings = {
		get = function(_, k) return env.settings[k] end,
		get_bool = function(_, k, default)
			local v = env.settings[k]
			if v == nil then return default end
			return v == true or v == "true"
		end,
		set = function(_, k, v) env.settings[k] = v end,
	}
	function core.get_mod_storage()
		local s = env.storage
		return {
			get_string = function(_, k) return s[k] or "" end,
			set_string = function(_, k, v) s[k] = (v ~= "" and v or nil) end,
			get_int = function(_, k) return tonumber(s[k]) or 0 end,
			set_int = function(_, k, v) s[k] = tostring(v) end,
			contains = function(_, k) return s[k] ~= nil end,
			get_keys = function()
				local t = {}
				for k in pairs(s) do t[#t + 1] = k end
				table.sort(t)
				return t
			end,
		}
	end
	-- HTTP : asynchrone comme le moteur ; les réponses arrivent au pas suivant (env:step), via env.http_handler.
	function core.request_http_api()
		env.http_api_requested = env.http_api_requested + 1
		if opts.http == false then return nil end
		return {
			fetch = function(req, callback)
				env.http_requests[#env.http_requests + 1] = req
				env.http_queue[#env.http_queue + 1] = { req = req, callback = callback }
			end,
		}
	end
	-- Comme le moteur : tout nombre écrit en décimal (8192 -> 8192.0), vérifié par tests/integration.
	function core.write_json(v) return json.encode(v, true) end
	function core.serialize(v) return "return " .. json.encode(v, true) end -- (lisible, c'est tout)
	function core.parse_json(s)
		local v, err = json.decode(s)
		if err then core.log("error", "parse_json: " .. err) end
		return v
	end
	function core.chat_send_all(text)
		env.chat[#env.chat + 1] = { to = "*", text = text, plain = plain(text) }
	end
	function core.chat_send_player(name, text)
		env.chat[#env.chat + 1] = { to = name, text = text, plain = plain(text) }
	end
	function core.colorize(color, text)
		return "\27(c@" .. color .. ")" .. text .. "\27(c@#ffffff)"
	end
	function core.after(delay, fn, ...)
		local t = { at = env.time + delay, fn = fn, args = { ... }, n = select("#", ...) }
		env.timers[#env.timers + 1] = t
		return { cancel = function() t.cancelled = true end }
	end
	function core.register_on_joinplayer(f) table.insert(core.registered_on_joinplayers, f) end
	function core.register_on_leaveplayer(f) table.insert(core.registered_on_leaveplayers, f) end
	core.registered_on_receive_fields = {}
	function core.register_on_player_receive_fields(f) table.insert(core.registered_on_receive_fields, f) end
	function core.register_on_chat_message(f) table.insert(core.registered_on_chat_messages, f) end
	function core.register_globalstep(f) table.insert(core.registered_globalsteps, f) end
	function core.register_on_mods_loaded(f)
		env.on_mods_loaded = env.on_mods_loaded or {}
		table.insert(env.on_mods_loaded, f)
	end
	function core.register_chatcommand(name, def) core.registered_chatcommands[name] = def end
	function core.register_privilege(name, def) core.registered_privileges[name] = def end
	function core.register_entity(name, def) core.registered_entities[name] = def end
	function core.hash_node_position(p)
		return (p.z + 32768) * 65536 * 65536 + (p.y + 32768) * 65536 + p.x + 32768
	end
	function core.get_us_time() return math.floor(env.time * 1e6) end
	function core.get_translator(domain)
		return function(s, ...)
			local args = { ... }
			s = s:gsub("@(%d)", function(n) return tostring(args[tonumber(n)] or "") end)
			return "\27(T@" .. domain .. ")" .. s .. "\27E"
		end
	end
	-- Comme le moteur : le texte traduit (ici, l'original) sans les marqueurs de traduction.
	function core.get_translated_string(_, s) return plain(s) end
	-- Paramètres de minage, simplifiés comme le moteur : un groupe du nœud que l'outil sait creuser (groupcaps, niveau
	-- maxlevel ≥ level du nœud), le plus rapide l'emporte.
	core.registered_tools = {}
	function core.get_dig_params(groupes, tc)
		local mieux
		for g, cap in pairs(tc and tc.groupcaps or {}) do
			local r = groupes[g]
			if r and r > 0 and (cap.maxlevel or 0) >= (groupes.level or 0) and cap.times and cap.times[r] then
				if not mieux or cap.times[r] < mieux then mieux = cap.times[r] end
			end
		end
		return { diggable = mieux ~= nil, time = mieux or 0, wear = 0 }
	end
	-- Recettes du moteur : celles que le test range dans env.recettes[nom] (aucune sinon).
	env.recettes = {}
	function core.get_all_craft_recipes(nom) return env.recettes[nom] end
	env.lag = 0
	function core.get_server_uptime() return env.uptime or env.time end
	function core.get_server_max_lag() return env.lag end
	function core.formspec_escape(s) return (s:gsub("[%[%];,\\]", "\\%0")) end
	function core.pos_to_string(p) return ("(%d,%d,%d)"):format(p.x, p.y, p.z) end
	function core.register_on_shutdown(f) env.on_shutdown = f end
	core.registered_on_placenodes, core.registered_on_dignodes = {}, {}
	function core.register_on_placenode(f) table.insert(core.registered_on_placenodes, f) end
	function core.register_on_dignode(f) table.insert(core.registered_on_dignodes, f) end
	function core.mkdir(path) os.execute('mkdir -p "' .. path .. '"') end

	-- Fichiers réels du disque (fiches des bots) : un seul appel à ls par dossier.
	function core.get_dir_list(path, dirs)
		local out = {}
		local p = io.popen('ls -1p "' .. path .. '" 2>/dev/null')
		for name in p:lines() do
			local is_dir = name:sub(-1) == "/"
			if (dirs and is_dir) or (not dirs and not is_dir) then out[#out + 1] = is_dir and name:sub(1, -2) or name end
		end
		p:close()
		return out
	end

	-- Comptes et privilèges, comme builtin/game/auth.lua (5.15.1) : create_auth donne default_privs ;
	-- set_player_privs appelle les callbacks d'octroi avec un auteur nil (c'est ce que fait le moteur pour un mod).
	env.auth = {}
	core.registered_on_prejoinplayers, core.registered_on_priv_grant = {}, {}
	for _, priv in ipairs({ "interact", "shout", "fly", "fast", "give", "noclip", "server", "privs", "basic_privs" }) do
		core.registered_privileges[priv] = { description = priv }
	end
	function core.register_on_prejoinplayer(f) table.insert(core.registered_on_prejoinplayers, f) end
	function core.register_on_priv_grant(f) table.insert(core.registered_on_priv_grant, f) end
	function core.get_password_hash(name, pw) return "#hash#" .. name .. "#" .. #pw end
	function core.string_to_privs(s)
		local p = {}
		for priv in (s or ""):gmatch("[^,%s]+") do p[priv] = true end
		return p
	end
	function core.privs_to_string(privs, sep)
		local t = {}
		for k, v in pairs(privs) do if v then t[#t + 1] = k end end
		table.sort(t)
		return table.concat(t, sep or ",")
	end
	core.get_auth_handler = function()
		return {
			get_auth = function(name) return env.auth[name] end,
			create_auth = function(name, password)
				env.auth[name] = { password = password,
					privileges = core.string_to_privs(env.settings.default_privs or "interact, shout") }
				return env.auth[name]
			end,
		}
	end
	function core.get_player_privs(name)
		local a = env.auth[name]
		local p = {}
		if a then for k in pairs(a.privileges) do p[k] = true end end
		return p
	end
	function core.check_player_privs(name, privs)
		local ont = core.get_player_privs(name)
		for k in pairs(privs) do if not ont[k] then return false end end
		return true
	end
	function core.set_player_privs(name, privs)
		local a = env.auth[name] or core.get_auth_handler().create_auth(name, "")
		local avant = a.privileges
		a.privileges = {}
		for k, v in pairs(privs) do if v then a.privileges[k] = true end end
		for k in pairs(a.privileges) do
			if not avant[k] then
				for _, f in ipairs(core.registered_on_priv_grant) do if not f(name, nil, k) then break end end
			end
		end
	end
	function core.get_connected_players() return {} end

	-- Piles et inventaires détachés (le strict nécessaire : tailles, piles, listes).
	local Pile = {}
	Pile.__index = Pile
	function Pile:is_empty() return self.nom == "" or self.n == 0 end
	function Pile:get_name() return self.nom end
	function Pile:get_count() return self.n end
	function Pile:to_string() return self:is_empty() and "" or (self.nom .. " " .. self.n) end
	function Pile:get_wear() return self.usure or 0 end
	function Pile:add_wear(k) self.usure = (self.usure or 0) + k end
	function Pile:get_meta() -- une seule valeur, « » : ce que les œufs de mobs_redo y gardent
		return { get_string = function() return self.meta or "" end, set_string = function(_, _, v) self.meta = v end }
	end
	function Pile:take_item(k)
		k = math.min(k or 1, self.n)
		local pris = ItemStack(self.nom .. " " .. k)
		self.n = self.n - k
		if self.n == 0 then self.nom = "" end
		return pris
	end
	ItemStack = function(s)
		local de = type(s) == "table" and s or {}
		if type(s) == "table" then s = s:to_string() end
		local nom, n = tostring(s or ""):match("^(%S*)%s*(%d*)")
		return setmetatable({ nom = nom or "", n = tonumber(n) or (nom ~= "" and 1 or 0), usure = de.usure,
			meta = de.meta }, Pile)
	end
	function core.create_detached_inventory()
		local listes = {}
		local inv = {}
		function inv:set_size(l, n)
			listes[l] = listes[l] or {}
			for i = 1, n do listes[l][i] = listes[l][i] or ItemStack("") end
		end
		function inv:get_list(l)
			local t = {}
			for i, p in ipairs(listes[l] or {}) do t[i] = ItemStack(p) end
			return t
		end
		function inv:get_size(l) return #(listes[l] or {}) end
		function inv:is_empty(l)
			for _, p in ipairs(listes[l] or {}) do if not p:is_empty() then return false end end
			return true
		end
		function inv:remove_item(l, p)
			p = ItemStack(p)
			local n = p:get_count()
			for i = #listes[l], 1, -1 do
				local q = listes[l][i]
				local k = q:get_name() == p:get_name() and math.min(n, q:get_count()) or 0
				if k > 0 then listes[l][i], n = ItemStack(q:get_name() .. " " .. (q:get_count() - k)), n - k end
			end
			return ItemStack(p:get_name() .. " " .. (p:get_count() - n))
		end
		function inv:get_stack(l, i) return ItemStack(listes[l][i]) end
		function inv:set_stack(l, i, p) listes[l][i] = ItemStack(p) end
		-- piles de 99, comme le moteur par défaut
		function inv:add_item(l, p)
			p = ItemStack(p)
			local nom, n = p:get_name(), p:get_count()
			for tour = 1, 2 do -- les piles entamées d'abord, puis les cases vides
				for i, q in ipairs(listes[l]) do
					local place = (tour == 1 and q:get_name() == nom and not q:is_empty()) and 99 - q:get_count()
						or (tour == 2 and q:is_empty()) and 99 or 0
					local k = math.min(n, math.max(0, place))
					if k > 0 then listes[l][i], n = ItemStack(nom .. " " .. (q:get_count() + k)), n - k end
				end
			end
			return ItemStack(n > 0 and (nom .. " " .. n) or "")
		end
		function inv:set_list(l, t)
			for i = 1, #listes[l] do listes[l][i] = ItemStack(t[i] or "") end
		end
		function inv:room_for_item(l, p)
			p = ItemStack(p)
			local libre = 0
			for _, q in ipairs(listes[l]) do
				libre = libre + (q:is_empty() and 99 or q:get_name() == p:get_name() and 99 - q:get_count() or 0)
			end
			return libre >= p:get_count()
		end
		return inv
	end

	-- Monde plat : sol (default:dirt) jusqu'à y = 8, air au-dessus ; carte toujours chargée ; forceload compté.
	core.registered_nodes["default:dirt"] = { walkable = true, groups = {} }
	core.registered_nodes.air = { walkable = false, groups = {} }
	env.forceloads = 0
	function core.get_node(pos) return { name = pos.y <= 8 and "default:dirt" or "air" } end
	function core.get_node_or_nil(pos) return core.get_node(pos) end
	function core.get_item_group(nom, groupe)
		return ((core.registered_items[nom] or core.registered_nodes[nom] or {}).groups or {})[groupe] or 0
	end
	function core.find_path() return nil end -- les tests qui marchent donnent le leur
	function core.emerge_area(_, _, callback) if callback then callback(nil, nil, 0) end end
	function core.load_area() end
	function core.compare_block_status() return true end
	function core.forceload_block() env.forceloads = env.forceloads + 1; return true end
	function core.forceload_free_block() env.forceloads = env.forceloads - 1 end
	core.luaentities = {}
	function core.add_entity(pos, name)
		local def = core.registered_entities[name] or {}
		local ent = setmetatable({ name = name }, { __index = def })
		local obj = { _pos = { x = pos.x, y = pos.y, z = pos.z } }
		function obj.get_pos(o) return o._removed == nil and o._pos or nil end
		function obj.set_pos(o, p) o._pos = { x = p.x, y = p.y, z = p.z } end
		function obj.get_velocity(o) return o._vel or { x = 0, y = 0, z = 0 } end
		function obj.set_velocity(o, v) o._vel = v end
		function obj.set_yaw() end
		function obj.remove(o) o._removed = true; core.luaentities[o] = nil end
		function obj.is_valid(o) return o._removed == nil end
		function obj.set_attach(o, parent, bone, position, rotation)
			o._attach = { parent = parent, bone = bone, position = position, rotation = rotation }
			parent._enfants = parent._enfants or {}
			if table.indexof(parent._enfants, o) < 1 then table.insert(parent._enfants, o) end -- raccroché : un seul
		end
		function obj.get_attach(o)
			local a = o._attach
			if a and a.parent._removed == nil then return a.parent, a.bone, a.position, a.rotation end
		end
		function obj.get_children(o)
			local t = {}
			for _, e in ipairs(o._enfants or {}) do if e._removed == nil then t[#t + 1] = e end end
			return t
		end
		function obj.get_luaentity() return ent end
		function obj.set_properties(o, p) o.props = p end
		function obj.set_armor_groups() end
		function obj.set_acceleration() end
		function obj.set_animation() end
		ent.object = obj
		core.luaentities[obj] = ent
		return obj
	end
	return env
end

-- Chargement d'amebots ----------------------------------------------------------------------------------------------
function Mock:load()
	_G.core, _G.minetest = self.core, self.core
	_G.vector = {
		new = function(x, y, z) -- ou la copie d'un vecteur, comme le moteur
			if type(x) == "table" then return { x = x.x, y = x.y, z = x.z } end
			return { x = x, y = y, z = z }
		end,
		add = function(a, b) -- un vecteur ou un nombre, comme le moteur
			if type(b) == "number" then b = { x = b, y = b, z = b } end
			return { x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }
		end,
		subtract = function(a, b)
			if type(b) == "number" then b = { x = b, y = b, z = b } end
			return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }
		end,
		multiply = function(a, s) return { x = a.x * s, y = a.y * s, z = a.z * s } end,
		length = function(v) return math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2) end,
		normalize = function(v)
			local l = math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2)
			return l == 0 and { x = 0, y = 0, z = 0 } or { x = v.x / l, y = v.y / l, z = v.z / l }
		end,
		equals = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
		distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
	}
	_G.dump = function(v) return tostring(v) end
	_G.vector.offset = function(v, x, y, z) return { x = v.x + x, y = v.y + y, z = v.z + z } end
	_G.vector.round = function(p)
		local function rond(x) return x >= 0 and math.floor(x + 0.5) or math.ceil(x - 0.5) end -- loin de zéro
		return { x = rond(p.x), y = rond(p.y), z = rond(p.z) }
	end
	_G.player_api = { registered_models = { ["character.b3d"] = { animation_speed = 30,
		animations = { stand = { x = 0, y = 79 } } } } }
	-- Générateur sûr du moteur (mots de passe des bots) : octets fixes dans le mock.
	_G.SecureRandom = function() return { next_bytes = function(_, n) return ("\1"):rep(n or 1) end } end
	_G.amebots = nil
	dofile(Mock.ROOT .. "/init.lua")
	for _, f in ipairs(self.on_mods_loaded or {}) do f() end
	self:step(0) -- premier pas du serveur : exécute les core.after(0, …)
	return self
end

-- Actions -----------------------------------------------------------------------------------------------------------
function Mock:say(name, message)
	for _, f in ipairs(self.core.registered_on_chat_messages) do
		if f(name, message) then return true end
	end
	return false
end

function Mock:command(name, cmd, param)
	local def = assert(self.core.registered_chatcommands[cmd], "commande inconnue : " .. cmd)
	return def.func(name, param or "")
end

-- Avance le temps par pas de 0,1 s : timers échus, puis réponses HTTP en attente, puis globalsteps.
function Mock:step(seconds)
	local target = self.time + (seconds or 0.1)
	repeat
		self.time = math.min(self.time + 0.1, target)
		local due = {}
		for i = #self.timers, 1, -1 do
			local t = self.timers[i]
			if t.at <= self.time + 1e-9 then
				table.remove(self.timers, i)
				if not t.cancelled then due[#due + 1] = t end
			end
		end
		table.sort(due, function(a, b) return a.at < b.at end)
		for _, t in ipairs(due) do t.fn(unpack(t.args, 1, t.n)) end
		local queue = self.http_queue
		self.http_queue = {}
		for _, q in ipairs(queue) do
			local result = self.http_handler and self.http_handler(q.req)
				or { succeeded = false, code = 0, data = "", timeout = false }
			result.completed = true
			q.callback(result)
		end
		for _, f in ipairs(self.core.registered_globalsteps) do f(0.1) end
	until self.time >= target - 1e-9
end

-- Lecture -----------------------------------------------------------------------------------------------------------
function Mock:messages(to)
	local t = {}
	for _, m in ipairs(self.chat) do
		if to == nil or m.to == to then t[#t + 1] = m end
	end
	return t
end

function Mock:logs_matching(pattern, level)
	local t = {}
	for _, l in ipairs(self.logs) do
		if (level == nil or l.level == level) and l.text:find(pattern, 1, true) then t[#t + 1] = l end
	end
	return t
end

-- Réponse Ollama factice (/api/chat, stream false) : `content` est le texte renvoyé par le modèle.
function Mock.ollama_body(content, done_reason)
	return json.encode({ model = "amebots-petit:fake", message = { role = "assistant", content = content },
		done = true, done_reason = done_reason or "stop" })
end

return Mock
