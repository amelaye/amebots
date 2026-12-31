-- État des bots (présence, pause, arrêt d'urgence) et règles de pause et de reprise (docs/SPEC.md §9.2).
-- Logique pure : l'état est une table ; M.sauver / M.restaurer passent par un stockage injecté (mod storage en jeu).
local M = {}

-- Nouvel état vide : { urgence = nil | { par, qui }, bots = { [nom] = { present, renvoye, pos,
-- pause = nil | { par, qui } } } } ; renvoye : l'administratrice l'a renvoyé, il ne revient que sur /amebots invoquer.
function M.nouveau()
	return { bots = {} }
end

function M.bot(e, nom)
	e.bots[nom] = e.bots[nom] or { present = false }
	return e.bots[nom]
end

-- Le bot agit-il ? (présent, ni en pause, ni en quarantaine, ni arrêt d'urgence)
function M.actif(e, nom)
	local b = e.bots[nom]
	return b ~= nil and b.present and b.pause == nil and b.quarantaine == nil and e.urgence == nil
end

-- Quarantaine (disjoncteur, sentinelle) : seule l'administratrice la lève, bot par bot (docs/SPEC.md §10.7). rate : de
-- simples ratés (refus légers), sans rien de grave ; celle-là tombe au redémarrage.
function M.mettre_en_quarantaine(e, nom, raison, rate)
	M.bot(e, nom).quarantaine = { raison = raison, rate = rate or nil }
end

-- Au démarrage du serveur : les quarantaines pour de simples ratés sont levées (administratrice, 2026-12-31 : Sillon,
-- bloqué toute une nuit pour un champ trop loin). Une faute grave ou une alerte de la sentinelle attend toujours sa
-- décision. Les anciennes se reconnaissent à leur raison. Renvoie les noms, triés.
function M.lever_les_ratees(e)
	local t = {}
	for nom, b in pairs(e.bots) do
		local q = b.quarantaine
		if q and (q.rate == true or tostring(q.raison or ""):find("^%d+ refus légers en ")) then
			b.quarantaine = nil
			t[#t + 1] = nom
		end
	end
	table.sort(t)
	return t
end

-- Pause d'un bot. Une pause de l'admin n'est jamais remplacée par celle d'un joueur de confiance.
function M.pauser(e, nom, statut, qui)
	local b = M.bot(e, nom)
	if b.pause and b.pause.par == "ADMIN" and statut ~= "ADMIN" then return true end
	b.pause = { par = statut, qui = qui }
	return true
end

-- Reprise d'un bot : renvoie ok, raison.
--  * pendant un arrêt d'urgence, seule l'admin relance, et seulement « reprendre tous » ;
--  * un joueur de confiance ne reprend pas un bot mis en pause par l'admin, ni un bot en quarantaine.
function M.reprendre(e, nom, statut)
	local b = M.bot(e, nom)
	if e.urgence then return false, "urgence" end
	if b.quarantaine then
		if statut ~= "ADMIN" then return false, "quarantaine" end
		b.quarantaine, b.pause = nil, nil
		return true
	end
	if b.pause == nil then return false, "pas_en_pause" end
	if b.pause.par == "ADMIN" and statut ~= "ADMIN" then return false, "pause_admin" end
	b.pause = nil
	return true
end

function M.arreter_tout(e, statut, qui)
	if e.urgence and e.urgence.par == "ADMIN" and statut ~= "ADMIN" then return true end
	e.urgence = { par = statut, qui = qui }
	return true
end

-- « reprendre tous » : l'admin lève l'arrêt d'urgence et toutes les pauses ; un joueur de confiance ne lève que les
-- pauses de joueurs de confiance, et jamais un arrêt d'urgence. Aucune quarantaine n'est levée ainsi (bot par bot).
function M.reprendre_tout(e, statut)
	if e.urgence and statut ~= "ADMIN" then return false, "urgence" end
	e.urgence = nil
	for _, b in pairs(e.bots) do
		if b.pause and (statut == "ADMIN" or b.pause.par ~= "ADMIN") then b.pause = nil end
	end
	return true
end

function M.sauver(e, ecrire, encoder)
	ecrire(encoder(e))
end

function M.restaurer(lu, decoder)
	local e = lu and lu ~= "" and decoder(lu)
	if type(e) ~= "table" or type(e.bots) ~= "table" then return M.nouveau() end
	return e
end

return M
