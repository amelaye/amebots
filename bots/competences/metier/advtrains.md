---
titre: Le métier de chef de gare
pour: le Chef
quand: metier
mots: train, rail, voie, gare, quai, signal, trace, ligne, atc, luaatc, wagon, locomotive
mods: advtrains, advtrains_platform, linetrack, basic_trains, moretrains
source: ../Awards/.audit_src/advtrains (code lu le 2026-12-23 : trackplacer.lua, atc.lua, trainlogic.lua, crafting.lua) ; lignes.lua, corps/voie.lua ; aiguillages : track_reg_helper.lua, helpers.lua, lus le 2026-12-24 ; wiki regles:trains ; autorisation des tracés dans le territoire : administratrice, 2026-12-15 (Q14)
---
Une ligne se fait dans l'ordre :
1. tracer_ligne entre deux repères, à une soixantaine de blocs au moins : courbes, rampes, ponts et tunnels sont calculés, et on te dit le matériel. trains 2, sur cent rails au moins : deux trains, qui se croisent au milieu. Refusé ? Choisis d'autres repères.
2. poser_voie, plusieurs fois, 64 rails par appel, jusqu'au bout. Il te faut une pioche et une pelle.
3. Aux deux bouts (poser_element) : quai, heurtoir, rail_atc ; puis programmer_atc.
4. mettre_en_service : une locomotive et des voitures de ton sac. Le train part seul quand les deux bouts savent l'arrêter.
5. inspecter_ligne : la voie, les gares, le train, ses arrivées.
Matériel : six lingots d'acier et trois bâtons donnent 50 rails ; deux rails et un gravier, deux pentes ; le ballast est du gravier. Commande l'acier et le gravier aux mineurs, le microcontrôleur du rail ATC à Inge.
ATC, ce que fait le train qui arrive : B0 W (freiner jusqu'à l'arrêt), OL (ouvrir), D10 (attendre 10 secondes), OC (fermer), R (demi-tour), SM (repartir). Au bout de la ligne : B0 W OL D10 OC D1 R SM. En route : sans R.
LuaATC : tes modèles seulement (programmer_luaatc), avec une annonce pour les voyageurs.
Un train écrase ce qui traîne sur la voie : le tien freine devant quelqu'un et attend. Ne reste pas sur les rails. Jamais le train d'un autre.
