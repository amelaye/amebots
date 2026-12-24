---
titre: Feux de circulation
pour: Inge
quand: metier
mots: feu, feux, carrefour, route, rue, circulation, signalisation, Archi
source: streets/streets_trafficlight/init.lua (canal, états), streets/streets_poles/init.lua (les poteaux conduisent digilines), ltc4000e/fw.lua (canaux a, b, c, d ; mode Timer)
---
Archi trace les routes et pose les poteaux ; toi, tu montes les feux : poser_feux(carrefour). Il faut quatre feux
tricolores de streets et un contrôleur LTC-4000E pour poteau. Chaque feu a son canal, a et c dans un axe, b et d dans
l'autre ; les poteaux et les boîtiers sous la chaussée portent les ordres, pas un fil à tirer. Le contrôleur est réglé
en minuterie : il alterne seul, l'orange compris.
