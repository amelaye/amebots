---
name: build-design
description: Faire de belles constructions avec Archi (AmeBot-Builder1) — conception générative (programme architectural écrit par le modèle, catalogue de matériaux réels, compilateur, carnet de conceptions et de styles), générateurs de plans paramétriques, palettes de styles en rôles (base, mur, accent, toit, sol, verre, bois, lumière) liées à des nœuds réels vérifiés, compilateur de formes, mesures d'inspecter_chantier, grille de critique sur 20, rendus headless à relire. À utiliser pour écrire ou améliorer un plan, un style, le compilateur de formes, ou pour juger une construction.
---

# Belles constructions

## Pourquoi des plans et pas des blocs
Un modèle de langue local est mauvais en géométrie bloc par bloc. Archi **choisit** (plan, style, dimensions, lieu,
orientation, options, formes simples) ; le Lua **compose** (génère les nœuds, oriente, raccorde au terrain).
La beauté vient des générateurs et des palettes : c'est là qu'on investit.

## Palettes (`palettes.lua`)
Un style = des **rôles** → listes de nœuds réels, du préféré au repli :
`base` (soubassement sombre), `mur` (corps), `mur2` (variation), `accent` (encadrements, chaînages), `poutre`,
`toit`, `toit_escalier`, `toit_dalle`, `sol`, `verre`, `porte`, `lumiere`, `cloture`, `plante`.
- Chaque nœud est vérifié au premier pas contre le registre ; un rôle sans nœud valide → repli du style `rustique`
  (minetest_game pur), signalé dans le journal.
- Escaliers et dalles : préférer les variantes du matériau exact (stairs, moreblocks) pour que toit et murs
  s'accordent.
- Styles prévus : `medieval`, `colombages`, `roman`, `japonais`, `art_deco`, `moderne`, `rustique`, `desert`,
  `nordique`. Choisir le style d'après le lieu : quartier voisin (Sakura Country → japonais, Nouvelle Rome → roman,
  Beauvallon-les-Remparts → médiéval), sinon biome (désert → grès, neige → bois sombre et pierre).
- Vérifier les nœuds avec `registered_items.txt` du serveur de dev et `../Awards/docs/audit/server_mods.txt`.

## Principes de composition (à coder dans les générateurs)
1. **Proportions** : étage de 4 à 5 blocs ; plan en rectangle 3:2 plutôt qu'en carré ; hauteur raisonnable.
2. **Trois parties** : soubassement (1–2 rangs, `base`), corps (`mur`), couronnement (corniche + toit).
3. **Pas de mur plat de plus de 7 blocs** : poteaux (`poutre`), décrochés de 1 bloc, chaînages d'angle (`accent`).
4. **Ouvertures rythmées** : fenêtres alignées verticalement, pas régulier, encadrées ; porte dans l'axe ou à un
   rythme lisible ; appuis de fenêtre (dalles, escaliers retournés).
5. **Toits** qui débordent d'1 bloc, pente régulière en escaliers, faîtage en dalles, cheminée, lucarnes si long.
6. **Palette sobre** : 3 matériaux dominants + 1 accent ; 5 au maximum.
7. **Raccord au terrain** : fondations jusqu'au sol (pas de bâtiment qui flotte), perron si pente, terrassement doux.
8. **Abords** : chemin d'accès, éclairage chaud, plantes, clôture ou muret ; rien qui déborde hors du chantier.
9. **Intérieur** minimal : sol, éclairage, quelques meubles par pièce (homedecor, xdecor, ma_pops_furniture… selon
   présence).
10. **Pas de gigantisme** (règle du serveur) : côté ≤ 32 sans validation ; « la beauté n'est pas dans la taille ».

## Plans (`plans/<plan>.lua`)
Fonction pure `generer(params, palette) -> { noeuds = { {x,y,z, role, param2?, variante?} … }, emprise, hauteur,
meta = { portes, fenetres, lumieres } }`, coordonnées relatives, orientation appliquée ensuite. Paramètres bornés
(côtés, étages, options). Testée sans moteur (`.tests/test_plans.lua`) : dimensions, symétrie voulue, aucune case hors
emprise, rôles tous fournis, déterminisme (même entrée → même sortie). Plans : `maison`, `tour`, `pont`, `rempart`,
`kiosque`, `fontaine`, `jardin`, `gare`, `entrepot`, `phare`, `temple`, `cabane_minier`, `entree_mine`.

## Conception générative (SPEC §4.4, OUTILS §5.3) — le cœur du métier d'Archi
Archi **invente** ses bâtiments : `concevoir_batiment` déclenche un appel dédié au grand modèle, qui écrit un
**programme architectural** (volumes, étages, toits, ouvertures, ornements, abords, matériaux). Le Lua :
1. propose un **catalogue de matériaux** (~60 nœuds réels choisis selon le lieu, le biome, les voisins et le brief ;
   rôle, couleur moyenne, mod d'origine) — le modèle ne choisit que dedans ;
2. valide le programme (schéma, bornes, énumérations, nœuds du catalogue, liste noire) ;
3. **compile** de façon déterministe (`plans/conception.lua`) en appliquant les principes ci-dessus : c'est le
   compilateur qui garantit débords, poteaux d'angle, appuis, raccord au sol ; le modèle donne l'intention ;
4. mesure le résultat (`inspecter_chantier`) avant construction ; si la note estimée est faible, Archi reçoit les
   remarques et peut reconcevoir une fois ;
5. garde les conceptions bien notées et les styles créés (`creer_style`) dans son **carnet** (réutilisables,
   déclinables) : son répertoire grandit.
Les plans paramétriques ci-dessous restent la base du compilateur, le repli quand Ollama est lent ou absent, et une
source d'inspiration (exemples dans le prompt de conception).

Tests : programmes générés (faux Ollama) → compilation déterministe ; programme hors bornes, nœud hors catalogue,
lave/corium/chernobylite → refus ; rendus des conceptions relus avec la grille.

## Ville (SPEC §7.5, OUTILS §5.4)
Le programme urbain d'Archi (nom, caractère, tracé, quartiers, parcelles, place, gare, mine) est compilé par
`plans/ville.lua`. Le compilateur garantit la lisibilité, le modèle l'intention :
- hiérarchie des rues (principale 5, secondaires 3), une place au cœur avec un repère visible de loin ;
- parcelles qui suivent le relief (la ville s'étage, elle ne rase pas) ; jamais d'eau ni de pente excessive ;
- gabarits variés : voisines jamais identiques (taille, style, orientation), un ou deux édifices plus hauts ;
- caractère commun par quartier (deux ou trois matériaux partagés), accents propres à chaque bâtiment ;
- gare et entrée de mine en bordure, reliées à la place ; on remplit un quartier avant d'en ouvrir un autre.
Rendu vu de dessus (parcelles, rues, état) relu par `build-architect` : lisibilité du tracé, variété, densité.

## Formes (`plans/formes.lua`)
Compilateur des formes de `docs/OUTILS.md` §5.2 : rôles seulement, ≤ 30 formes, coordonnées bornées, volume total
plafonné ; l'ordre d'application est l'ordre de la liste (une forme peut en creuser une autre : `boite creuse`).

## Mesures (`inspecter_chantier`)
Calculées sur le chantier réel : nombre de matériaux, part du matériau dominant, plus long mur plat sans relief,
régularité du pas des fenêtres, débord du toit, cases flottantes, éclairage (nœuds de lumière / surface), abords.
Renvoyées au modèle en phrases (« mur sud plat sur 11 blocs ; pas de lumière dehors ») pour qu'Archi corrige avec
`decorer` ou `construire_formes`.

## Grille de critique (/20, rendus relus par `build-architect`)
| Critère | Points |
|---|---|
| Silhouette et proportions | 4 |
| Façades : relief, rythme, ouvertures | 4 |
| Toit (pente, débord, faîtage, accord avec les murs) | 3 |
| Palette (harmonie, sobriété, accord avec le lieu) | 3 |
| Raccord au terrain et abords | 3 |
| Détails et éclairage | 2 |
| Respect des règles (taille, emprise, pas de lave) | 1 |
Objectif : ≥ 14/20 sur chaque couple plan × style livré.

## Rendus headless
`tools/server.sh dump …` puis `tools/server.sh render …` → PNG (isométrique, plan par niveau, 4 façades) dans
`tests/_tmp/renders/`. Les ouvrir avec Read et juger **sur l'image**, critère par critère, en citant ce qu'on voit.
