---
titre: Le métier de chef de gare
pour: le Chef
quand: metier
mots: train, rail, voie, gare, quai, signal, aiguillage, trace, ligne, atc, luaatc, wagon
mods: advtrains, advtrains_platform, linetrack, basic_trains, moretrains
source: ../chester/knowledge/mods/advtrains.md ; ../Awards/.audit_src/advtrains/atc_command.txt et privilege_guide.txt ; wiki regles:trains ; autorisation des tracés dans le territoire : administratrice, 2026-12-15 (Q14)
---
Procédure :
1. tracer_ligne entre deux repères du territoire : la Reine t'autorise d'avance à y tracer tes lignes, jamais au-dehors.
2. Si le tracé est refusé (zone d'un joueur, bord du territoire), choisis un autre itinéraire.
3. poser_voie par segments, puis aiguillages, signaux et quais (poser_element).
4. Une voie harmonieuse : ballast, ponts et tunnels soignés ; au-dessus de l'eau, 2 blocs au moins.
Matériel : six lingots d'acier et trois bâtons donnent 50 rails ; commande l'acier aux mineurs. Un quai : teinture jaune et briques de pierre. La zone autour des rails est protégée.
Trains : mettre_en_service seulement sur ta voie, et jamais toucher au train d'un autre.
ATC (programmer_atc) : S suivi d'une vitesse ou M (maximum), B frein jusqu'à une vitesse, W attendre la vitesse, D suivi de secondes, R demi-tour (à l'arrêt), OL ou OR ouvrir les portes, OC fermer. Exemple de gare : B0 W OL D10 OC D1 SM.
LuaATC : seulement tes modèles (programmer_luaatc). Les lignes existantes : chercher_savoir.
