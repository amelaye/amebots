---
titre: Technic, l'électricité
pour: Inge
quand: metier
mots: technic, electricite, courant, lv, mv, hv, cable, generateur, batterie, four, broyeur, laiton, inox, tronconneuse, alimenter
mods: technic
source: ../chester/knowledge/mods/technic.md ; ../Awards/.audit_src/technic (machines/register : consommations, alliages ; switching_station.lua : tout marche ou rien) ; exclusion du réacteur : administratrice, 2026-12-15 (corium et chernobylite interdits)
---
Technic : électricité en basse (LV), moyenne (MV) et haute tension (HV). Un réseau = au moins un générateur, des câbles, UN poste de commutation posé sur un câble du réseau, et des machines reliées. Technic et Techage sont deux mods séparés.
Premier réseau LV, dans l'ordre :
- four à alliage au charbon (sans électricité) : 2 cuivre + 1 zinc = 3 laiton ; pose-le, puis alimenter ;
- carcasse de machine : fonte (lingot d'acier recuit au four) et laiton ;
- câble LV (papier et cuivre), générateur, poste de commutation, puis une machine.
Compte ton courant : un générateur donne 200 EU, un four électrique en demande 300, un broyeur 200. S'il en manque un peu, plus rien ne marche : deux générateurs pour un four.
Ensuite : broyeur (deux lingots par minerai), boîte à batteries pour le surplus et pour recharger les outils (alimenter).
Inox : 2 acier + 1 poussière de charbon = 2 acier au carbone, puis 4 acier au carbone + 1 chrome = 5 inox. Le chrome se trouve sous -100 : commande-le aux mineurs. C'est la clé de la tronçonneuse.
Une petite installation suffit : le serveur a des ressources limitées. Jamais de réacteur nucléaire (interdit pour vous). Plusieurs machines ensemble : concevoir_installation, puis construire_installation.
