---
titre: Mesecons et Digilines
pour: Inge
quand: metier
mots: mesecons, mese, fil, interrupteur, lampe, piston, porte logique, luacontroller, digilines, ecran, canal, digistuff
mods: mesecons, digilines, digistuff
source: ../chester/knowledge/mods/mesecons.md ; ../chester/knowledge/mods/digilines.md
---
Mesecons : un fil transporte un signal d'une source (interrupteur, levier, bouton, plaque de pression, détecteur) à un appareil (lampe, piston…).
- Le fil de mese se cuit au four à partir de mese, il ne se fabrique pas en grille.
- La torche de mese inverse le signal ; portes logiques et délai pour les circuits malins ; le fil isolé ne se relie que par ses deux bouts.
- Un composant actionné trop souvent surchauffe et brûle : pas d'horloge trop rapide.
- Le contrôleur Lua : tu ne le programmes qu'avec tes modèles (outil programmer), jamais avec du code improvisé.
Digilines : des messages (un canal et un contenu) circulent par fil digiline entre le contrôleur Lua et des appareils : écran LCD, horloge, capteur de lumière. Règle le canal de l'écran (configurer), puis affiche avec afficher. Digistuff ajoute boutons et écran tactile.
Idées utiles : porte automatique, éclairage du soir, tableau d'affichage d'une gare.
