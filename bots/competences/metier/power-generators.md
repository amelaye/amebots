---
titre: Moteurs et arbres de transmission
pour: Treuil
quand: metier
mots: moteur, arbre, transmission, boite, vitesses, engrenage, graisse, carburant, biocarburant, demarreur, manivelle, alternateur, groupe, electrogene, courant, puissance
source: ../Awards/.audit_src/power_generators (shaft/, combustion_engine/, generators/, crafting.lua), lu le 2026-12-15 ; moteurs essayés dans le moteur du jeu le 2026-12-23 ; ../chester/knowledge/mods/power_generators.md (recoupé)
---
- Les arbres transmettent la rotation : horizontal (avant-arrière), vertical (haut-bas), avec un renvoi d'angle à
  gauche, en haut ou vers l'avant. Ton moteur est au sol : un renvoi, un arbre vertical et un second renvoi montent la
  rotation jusqu'à la roue.
- Trois moteurs électriques, en basse tension. 200 EU : trop faible, il cale sous le câble. 400 EU : le bon pour une
  ligne ordinaire. 800 EU : pour une très longue ligne, ou une ligne en équerre.
- Il faut tout le courant ou rien : à 399 EU, un moteur de 400 ne tourne pas. Deux générateurs LV y suffisent.
- Le raccordement au réseau, c'est Inge : la commande part quand tu poses ton moteur. Sauf à la station d'une ville :
  là, le courant est à toi (equiper_ville).
- Un coup de poing démarre ou arrête le moteur ; la roue met quelques secondes à prendre ou à perdre son élan, et rien
  ne se démonte tant qu'elle tourne.
- Moteur, renvois et roue se graissent : graisse idéale, ou huile de chanvre.
- Le moteur à combustion ne tient pas, même lancé et graissé : laisse-le de côté.
- Les recettes changent selon les mods présents : vérifie-les toujours (chercher_recette).
