-- Dessine un plan de ville hors du moteur, avec le vrai compilateur (plans/ville.lua), sur un terrain inventé : juger
-- un tracé sans rien bâtir. Écrit une carte que rend tools/render_carte.py (rues, place, parcelles).
-- Usage : luajit tools/ville.lua <programme.json> <carte.json> [cote] [relief] [graine] [tracé]
--         programme : comme la sortie de concevoir_ville (docs/OUTILS.md §5.4) ; relief : plaine | collines | rive
package.path = "./?.lua;" .. package.path
local json = dofile("tests/json.lua")
local ville = dofile("plans/ville.lua")
if not arg[2] then
	io.stderr:write("usage : luajit tools/ville.lua <programme.json> <carte.json> [cote] [plaine|collines|rive] "
		.. "[graine] [tracé]\n")
	os.exit(2)
end
local f = assert(io.open(arg[1]))
local prog = json.decode(f:read("*a"))
f:close()
local L, relief, graine = tonumber(arg[3] or 128), arg[4] or "collines", tonumber(arg[5] or 1)
prog.trace = arg[6] or prog.trace
local ampleur = relief == "plaine" and 1.2 or relief == "rive" and 3 or 7

local function sol(x, z)
	local a, b, g = x / 128, z / 128, graine * 1.7
	local y = math.sin(a * 5 + g) * math.cos(b * 4 - g) + 0.5 * math.sin(a * 11 - g * 2) * math.sin(b * 9 + g)
	if relief == "rive" then y = y + (z - L * 0.22) / 9 end
	return math.floor(12 + ampleur * y + 0.5)
end
local EAU = relief == "rive" and 9 or -100
local t0 = os.clock()
local plan, raison = ville.compiler(prog, { cote = L, sol = sol, eau = function(x, z) return sol(x, z) < EAU end,
	dues = { "atelier", "ferme", "station_telesiege" } })
local ms = (os.clock() - t0) * 1000
if not plan then io.stderr:write("impossible : " .. raison .. "\n") os.exit(1) end

local carte = { x1 = 0, z1 = 0, x2 = L - 1, z2 = L - 1, noeuds = { "default:dirt_with_grass", "default:water_source" },
	sol = {}, bots = {}, zones = {}, protecteurs = {}, reperes = {}, ville = plan }
for z = 0, L - 1 do for x = 0, L - 1 do
	local y = sol(x, z)
	carte.sol[#carte.sol + 1] = y < EAU and { EAU, 1 } or { y, 0 }
end end
f = assert(io.open(arg[2], "w"))
f:write(json.encode(carte))
f:close()
local n = {}
for _, p in ipairs(plan.parcelles) do n[p.fonction] = (n[p.fonction] or 0) + 1 end
local t = {}
for k, v in pairs(n) do t[#t + 1] = v .. " " .. k end
table.sort(t)
print(("%s, %s, %d × %d, %d ms : %s ; %d retirée(s)%s"):format(plan.nom, plan.trace, L, L, ms, table.concat(t, ", "),
	#plan.retirees, plan.remarques[1] and " ; " .. plan.remarques[1] or ""))
