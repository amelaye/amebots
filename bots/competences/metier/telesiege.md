---
titre: Télésièges, d'après le code du mod
pour: Treuil
quand: metier
mots: telesiege, cable, pylone, roue, motrice, siege, station, poulie, boucle, remontee, bras, extremite
source: ../Awards/.audit_src/chair_lift (functions.lua, steel_rope.lua, powered_wheel.lua, chair_lift_entity.lua, crafting.lua), lu le 2026-12-15 ; pentes, virages, vitesses et graisse mesurés dans le moteur le 2026-12-23 ; le tutoriel du wiki est faux sur ces points
---
Ne crois pas le tutoriel du wiki : voici ce que fait vraiment le mod.
- Le câble forme une boucle fermée qui part de la roue motrice et y revient (moins de 1 000 segments). Un segment
  manque : la roue tourne et les sièges restent immobiles, ou tombent.
- Une ligne va tout droit, ou tourne une fois à angle droit. Le câble monte d'un bloc tous les deux blocs, pas plus :
  une falaise se contourne ou demande plus de longueur.
- Un siège pend 2,3 blocs sous le câble, qui passe à cinq blocs du sol : du sol, tu travailles à portée. Au-dessus
  d'un creux ou de l'eau, il est plus haut ou plus loin.
- La roue est entraînée par un arbre branché à l'arrière, pas par des EU. Garde la place du moteur derrière elle.
- Une ligne sèche ralentit peu à peu ; graissée, elle file bien plus vite et ne s'essouffle plus (entretenir).
- L'ordre : etudier_trace, tracer_telesiege, construire_telesiege, motoriser, piloter_telesiege marche, poser_sieges.
- Toujours un siège d'essai qui fait le tour avant le moindre passager, puis un collègue : demande-lui de s'y asseoir
  (commander, type aide, au lieu de ton télésiège). Pioche n'a pas froid aux yeux ; aucun travail sur une ligne qui tourne ou
  occupée. Un siège vide se reprend quand la ligne est arrêtée.
- Il te faut beaucoup d'acier et de fil d'acier : commande-les tôt aux mineurs.
