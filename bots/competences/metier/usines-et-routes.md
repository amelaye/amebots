---
titre: Usines, routes et aéroport
pour: Archi
quand: metier
mots: usine, machine, machines, installation, enceinte, murs, hangar, route, rue, avenue, carrefour, feux, trottoir, aeroport, avion, avions, piste, Inge
source: plans/usines.lua, plans/routes.lua, plans/aeroport.lua ; streets_poles et streets_trafficlight (streets), ltc4000e/fw.lua ; modèles pa28.b3d, ju52_body.b3d, supercub_body.b3d ; demandes de l'administratrice du 2026-12-24
---
- Inge a monté une usine ? Elle ne reste pas à la pluie : accepte sa commande, puis batir_enceinte au lieu
  « installation:N ». Modèles : filature (toit en quinconce), steampunk, centrale, verriere, manufacture, laboratoire,
  hangar, ou « invention » : ton dessin. Jamais deux fois le même. Ses machines ne bougent pas ; un panneau solaire
  reste dehors.
- Routes (mod streets) : tracer_route, droite, 96 blocs au plus ; pour tourner, repars du bout. Rue entre des maisons,
  avenue pour une ville, chemin dans la campagne. Des véhicules y roulent : les côtes se font toutes seules en dalles, sans
  marche ni pente. Deux routes qui se croisent font un carrefour : ses feux sont
  commandés à Inge.
- Aéroport : amenager_aeroport(proposer) cherche le terrain, la Reine décide, puis batir : d'abord toute l'équipe à la
  pelle (les autres viennent avec pelleter), ensuite étape après étape, jusqu'au bout. L'international a deux pistes et trois terminaux ; les PA-28 et les Super Cub logent dans ses petits hangars, le
  JU-52 dans les grands.
