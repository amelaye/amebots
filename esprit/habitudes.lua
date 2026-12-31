-- Les habitudes d'un bot (docs/SPEC.md §4.6 ; administratrice, 2026-12-31 : « il a fallu que je mette des commandes
-- pour qu'ils agissent alors qu'ils doivent être AUTONOMES »).
-- Ses appels du jour finis, il n'a plus qu'Ollama, qui rend une décision toutes les vingt minutes pour les sept : sans
-- ordre, il attendait. Ici, ce qu'il refait en attendant : les décisions que LE MODÈLE a prises pour lui et qui ont
-- marché (descendre là, récolter ce champ, couper du bois…), la plus ancienne d'abord. LE MODÈLE PRIME (« attention,
-- c'est le modèle et non pas le Lua qui PRIME ») : rien ici ne part s'il peut penser, et sa décision interrompt
-- l'habitude. Le Lua n'invente rien, sauf vider un sac plein, et le b.a.-ba de qui n'a encore jamais rien décidé.
-- Exécutées par esprit.lua comme toute décision : mêmes outils, mêmes garde-fous. Mod storage : « habitudes:<bot> ».
local M = {}

-- Ce qui se refait sans y penser : jamais une création, un don, une commande, une parole.
M.OUTILS = { descendre = true, creuser_galerie = true, eclairer = true, recolter = true, semer = true, cueillir = true,
	nourrir_betes = true, recolter_betes = true, abattre = true, explorer = true, coffre = true, cuire = true,
	poser_voie = true, entretenir = true, pelleter = true }
local MAX = 14          -- habitudes gardées par bot, les plus récentes
local RATE = 1800       -- secondes avant de retenter ce qui vient de rater
local RANGER = 600      -- secondes entre deux rangements forcés par un sac plein
local PLEIN = 0.8       -- part des cases du sac prises : il va d'abord ranger
local SENS = { "nord", "est", "sud", "ouest" }

-- Le b.a.-ba, s'il a l'outil : seulement pour qui n'a aucune habitude à lui.
local RANGEMENT = { outil = "coffre", args = { operation = "deposer" } }
local BASE = { RANGEMENT, { outil = "abattre", args = {} },
	{ outil = "cueillir", args = { lieu = "ici", quoi = "tout" } }, { outil = "descendre", args = { profondeur = -20 } },
	{ outil = "creuser_galerie", args = { longueur = 16 }, tourne = true },
	{ outil = "explorer", args = { distance = 60 }, tourne = true } }

-- Le nom d'une habitude : l'outil et ses arguments, toujours dans le même ordre.
local function dire(v)
	if type(v) ~= "table" then return tostring(v) end
	local k, t = {}, {}
	for n in pairs(v) do k[#k + 1] = n end
	table.sort(k, function(a, b) return tostring(a) < tostring(b) end)
	for i, n in ipairs(k) do t[i] = n .. "=" .. dire(v[n]) end
	return "{" .. table.concat(t, ",") .. "}"
end
function M.cle(outil, args) return outil .. dire(args or {}) end

-- Un choix (pur). liste : { { outil, args, rang (de sa dernière fois), t (quand), rate (pas avant), d (décidée) } … } ;
-- o : { outils = { [nom] = vrai }, plein = 0 à 1, consigne = date de la dernière consigne de la Reine, ou nil,
-- decalage = son rang }.
-- Une consigne vaut mieux qu'une habitude : seules restent celles décidées depuis, par le modèle qui l'avait lue.
function M.choisir(liste, t, o)
	local par_cle, l = {}, {}
	local function ajouter(h)
		local k = M.cle(h.outil, h.args)
		if par_cle[k] or not o.outils[h.outil] or o.consigne and (h.d or 0) <= o.consigne then return end
		par_cle[k] = h
		if t >= (h.rate or 0) then l[#l + 1] = h end
	end
	local siennes = false
	for _, h in ipairs(liste) do
		if not h.base then
			siennes = true
			ajouter(h)
		end
	end
	for i, x in ipairs(BASE) do
		local h = { outil = x.outil, args = table.copy(x.args), base = i }
		-- déjà fait : sa place dans la ronde
		for _, y in ipairs(liste) do if y.base == i then h.rang, h.t, h.rate = y.rang, y.t, y.rate end end
		if x.tourne then h.args.direction = SENS[math.floor(t / 600) % 4 + 1] end
		if not siennes then
			ajouter(h)
		elseif x == RANGEMENT and not par_cle[M.cle(h.outil, h.args)] and o.outils[h.outil] and not o.consigne then
			par_cle[M.cle(h.outil, h.args)] = h -- hors de la ronde : pour un sac plein seulement
		end
	end
	if (o.plein or 0) >= PLEIN then
		local r = par_cle[M.cle(RANGEMENT.outil, RANGEMENT.args)]
		if r and t >= (r.rate or 0) and t - (r.t or 0) >= RANGER then return r end
	end
	table.sort(l, function(a, b)
		if (a.rang or 0) ~= (b.rang or 0) then return (a.rang or 0) < (b.rang or 0) end
		if a.base and b.base then -- le b.a.-ba : chacun par un autre bout
			return (a.base + (o.decalage or 0)) % #BASE < (b.base + (o.decalage or 0)) % #BASE
		end
		return M.cle(a.outil, a.args) < M.cle(b.outil, b.args)
	end)
	return l[1]
end

-- Mémoire ------------------------------------------------------------------------------------------------------------
local function cle(bot) return "habitudes:" .. bot end
-- fait (facultatif) : celle qui vient de servir passe en dernier dans la ronde.
local function ecrire(bot, l, fait)
	local dernier = 0
	for _, h in ipairs(l) do dernier = math.max(dernier, h.rang or 0) end
	if fait then fait.rang = dernier + 1 end
	table.sort(l, function(a, b) return (a.rang or 0) > (b.rang or 0) end)
	while #l > MAX do table.remove(l) end
	amebots.aides.ecrire(cle(bot), { liste = l })
end

local function retenable(outil, args)
	return M.OUTILS[outil] and (outil ~= "coffre" or args.operation == "deposer" and not args.objet)
end

-- Les siennes ; la première fois, celles de son journal de décisions : il ne repart pas de rien.
function M.liste(bot)
	local lu = amebots.aides.lire(cle(bot))
	if lu then return lu.liste or {} end
	local l, vues = {}, {}
	for _, e in ipairs(amebots.journal.derniers(bot, 100)) do
		local a = e.decision and e.decision.action
		if a and not e.suite and type(a.args) == "table" and retenable(a.outil, a.args)
				and not tostring(e.resultat or "refus"):find("^refus") and not vues[M.cle(a.outil, a.args)] then
			vues[M.cle(a.outil, a.args)] = true
			l[#l + 1] = { outil = a.outil, args = a.args, t = e.t, d = e.t }
		end
	end
	for i, h in ipairs(l) do h.rang = #l - i + 1 end -- le journal va du plus récent au plus ancien
	ecrire(bot, l)
	return l
end

-- Une de ses décisions vient de réussir.
function M.noter(bot, outil, args)
	args = args or {}
	if not retenable(outil, args) then return end
	local l, t = M.liste(bot), os.time()
	for _, h in ipairs(l) do
		if M.cle(h.outil, h.args) == M.cle(outil, args) then
			h.t, h.d, h.rate = t, t, nil
			return ecrire(bot, l, h)
		end
	end
	l[#l + 1] = { outil = outil, args = args, t = t, d = t }
	ecrire(bot, l, l[#l])
end

-- Celle qu'il a refaite : réussie, elle reprend sa place dans la ronde ; ratée, elle attend une demi-heure.
function M.resultat(bot, h, ok)
	local l, t, la = M.liste(bot), os.time(), nil
	for _, x in ipairs(l) do
		if h.base and x.base == h.base or not h.base and M.cle(x.outil, x.args) == M.cle(h.outil, h.args) then la = x end
	end
	if not la then
		la = { outil = h.outil, args = h.args, base = h.base }
		l[#l + 1] = la
	end
	la.t, la.rate = t, not ok and t + RATE or nil
	ecrire(bot, l, la)
end

function M.suivante(bot, outils)
	local pleines, cases, consigne = 0, 0, nil
	for _, p in ipairs(amebots.actions.inventaire.get(bot):get_list("main")) do
		cases = cases + 1
		if not p:is_empty() then pleines = pleines + 1 end
	end
	for _, c in ipairs(amebots.consignes.liste(bot)) do consigne = math.max(consigne or 0, c.t or 0) end
	local rang = 0
	for i, f in ipairs(amebots.fiches.liste) do if f.nom == bot then rang = i end end
	return M.choisir(M.liste(bot), os.time(), { outils = outils, consigne = consigne, decalage = rang,
		plein = cases > 0 and pleines / cases or 0 })
end

return M
