---
titre: Télésièges, d'après le code du mod
pour: Treuil
quand: metier
mots: telesiege, cable, pylone, roue, motrice, siege, station, poulie, boucle, remontee, bras, extremite
source: ../Awards/.audit_src/chair_lift (functions.lua, steel_rope.lua, powered_wheel.lua, chair_lift_entity.lua, crafting.lua), lu le 2026-12-15 ; le tutoriel du wiki est faux sur ces points
---
Ne crois pas le tutoriel du wiki : voici ce que fait vraiment le mod.
- Le câble forme une boucle fermée qui part de la roue motrice et y revient (moins de 1 000 segments). Sinon, la
  roue tourne et les sièges restent immobiles.
- Il traverse la roue et les extrémités de bras par leurs côtés. Un câble droit ne se prolonge que tout droit ;
  pentes à 45°, diagonales et virages partent d'une roue ou d'une extrémité de bras, puis continuent dans leur
  sens. Une portée est plate ou à 45° : les changements se font aux pylônes.
- Poser un câble sur une extrémité de bras ou sur la roue les raccorde (un câble consommé).
- Un siège se pose sur un segment et pend 2,3 blocs sous le câble : garde 5 blocs libres dessous.
- Un segment manquant, ou une zone non chargée devant lui, et le siège tombe avec son passager.
- La roue est entraînée par un arbre branché à l'arrière, pas par des EU. À puissance égale, un câble plus long
  va plus lentement. Un coup de poing la démarre ou l'arrête ; elle se graisse.
- Un siège vide se reprend d'un coup de poing.
- Toujours : boucle essayée à vide avec un siège d'essai avant tout passager ; aucun travail sur une ligne en
  marche ou occupée.
