-- JSON minimal (encodage/décodage) pour le mock : imite core.write_json / core.parse_json (repris de chester).
local M = {}

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r",
	["\t"] = "\\t" }

local function encode_string(s)
	return '"' .. s:gsub('[%c"\\]', function(c)
		return escapes[c] or ("\\u%04x"):format(c:byte())
	end) .. '"'
end

local function is_array(t)
	local n = 0
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
		n = n + 1
	end
	for i = 1, n do if t[i] == nil then return false end end
	return true, n
end

-- moteur = true : imite core.write_json du moteur, qui écrit tout nombre en décimal (8192 -> 8192.0 ; vérifié par
-- tests/integration). C'est le piège des options entières d'Ollama (docs/SPEC.md §5.1).
function M.encode(v, moteur)
	local tv = type(v)
	if tv == "nil" then return "null"
	elseif tv == "boolean" then return tostring(v)
	elseif tv == "number" then
		if v ~= v or v == math.huge or v == -math.huge then error("nombre non représentable en JSON") end
		if v % 1 == 0 then return (moteur and "%d.0" or "%d"):format(v) end
		return ("%.14g"):format(v)
	elseif tv == "string" then return encode_string(v)
	elseif tv == "table" then
		local arr, n = is_array(v)
		local out = {}
		if arr and n > 0 then
			for i = 1, n do out[i] = M.encode(v[i], moteur) end
			return "[" .. table.concat(out, ",") .. "]"
		end
		local keys = {}
		for k in pairs(v) do keys[#keys + 1] = tostring(k) end
		table.sort(keys)
		for _, k in ipairs(keys) do
			local val = v[k]
			if val == nil then val = v[tonumber(k)] end
			out[#out + 1] = encode_string(k) .. ":" .. M.encode(val, moteur)
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	error("type non sérialisable en JSON : " .. tv)
end

function M.decode(s)
	local pos = 1
	local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
	local value
	local function str()
		local out, i = {}, pos + 1
		while true do
			local c = s:sub(i, i)
			if c == "" then error("chaîne non terminée") end
			if c == '"' then pos = i + 1; return table.concat(out) end
			if c == "\\" then
				local e = s:sub(i + 1, i + 1)
				local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
				if e == "u" then
					local code = tonumber(s:sub(i + 2, i + 5), 16)
					if code < 0x80 then out[#out + 1] = string.char(code)
					elseif code < 0x800 then
						out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
					else
						out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64,
							0x80 + code % 64)
					end
					i = i + 6
				else
					out[#out + 1] = map[e] or e
					i = i + 2
				end
			else
				out[#out + 1] = c
				i = i + 1
			end
		end
	end
	function value()
		ws()
		local c = s:sub(pos, pos)
		if c == "{" then
			pos = pos + 1
			local t = {}
			ws()
			if s:sub(pos, pos) == "}" then pos = pos + 1; return t end
			while true do
				ws()
				local k = str()
				ws()
				assert(s:sub(pos, pos) == ":", "':' attendu")
				pos = pos + 1
				t[k] = value()
				ws()
				local d = s:sub(pos, pos)
				pos = pos + 1
				if d == "}" then return t end
				assert(d == ",", "',' attendu")
			end
		elseif c == "[" then
			pos = pos + 1
			local t = {}
			ws()
			if s:sub(pos, pos) == "]" then pos = pos + 1; return t end
			while true do
				t[#t + 1] = value()
				ws()
				local d = s:sub(pos, pos)
				pos = pos + 1
				if d == "]" then return t end
				assert(d == ",", "',' attendu")
			end
		elseif c == '"' then return str()
		elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
		elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
		elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
		else
			local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
			assert(num and num ~= "", "JSON invalide à la position " .. pos)
			pos = pos + #num
			return tonumber(num)
		end
	end
	local ok, v = pcall(value)
	if not ok then return nil, v end
	return v
end

return M
