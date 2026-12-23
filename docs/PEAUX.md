# Peaux des AmeBots

Version 0.4 du 2026-12-17 (demandes de l'administratrice : « les textures méritent mieux » ; mineurs en gilet jaune,
ingénieurs en salopette **et casquette** (Treuil aussi), cheminot en gilet orange **et casquette**, bâtisseuse en
gilet violet ; « les vêtements
manquent de détails et de texture », casque de mineur texturé, casquette pour l'ingénieur, chapeau de paille plus
détaillé). Version 0.2 du 2026-12-15. Cahier des charges des textures, **dessinées au jalon J2**
par `tools/make_skins.py` (`make skins`), contrôlées par `make check`, aperçus relus (`tests/_tmp/peaux/`). Reste à
voir en jeu avec un client : la couche « chapeau » (la coiffe est peinte à la fois sur la tête et sur cette
couche, pour être juste dans les deux cas). Détail : la lampe du casque de Treuil est d'un blanc chaud (`#FFF3B0`),
un blanc pur se confondait avec le visage.

## 1. Intention
Des **silhouettes humaines** en tenue de travail : un **vêtement par métier** sur le torse (gilet ou salopette), une
**couleur personnelle** (celle de leur nametag) sur la coiffe et les manches, et un **visage
entièrement blanc** : ni yeux, ni bouche, ni cheveux, ni sourcils, ni ombre qui suggère des traits. Ce visage lisse
dit, sans un mot, que ce sont des IA : reconnaissables au premier coup d'œil, jamais confondues avec un joueur.

## 2. Support technique
- Modèle : `character.b3d` de `player_api` (minetest_game), texture **64 × 32** au gabarit classique (vérifié : la
  texture d'origine `player_api/models/character.png` fait 64 × 32). Le gabarit exact des zones est à confirmer au
  jalon J2 en ouvrant cette texture, et en vérifiant si le modèle affiche la seconde couche de tête (« chapeau »,
  zone x 32–63, y 0–15).
- Gabarit classique (x, y en pixels ; côté droit du personnage = côté gauche de l'image) :

| Partie | Dessus | Dessous | Droite | Face | Gauche | Dos |
|---|---|---|---|---|---|---|
| Tête 8×8×8 | 8,0 | 16,0 | 0,8 | **8,8** | 16,8 | 24,8 |
| Couche chapeau | 40,0 | 48,0 | 32,8 | 40,8 | 48,8 | 56,8 |
| Corps 8×12×4 | 20,16 | 28,16 | 16,20 | 20,20 | 28,20 | 32,20 |
| Bras 4×12×4 | 44,16 | 48,16 | 40,20 | 44,20 | 48,20 | 52,20 |
| Jambe 4×12×4 | 4,16 | 8,16 | 0,20 | 4,20 | 8,20 | 12,20 |

- En 64 × 32, bras gauche et jambe gauche **réutilisent** la texture des droits : tenue symétrique (une poche, un
  outil à la ceinture apparaissent des deux côtés ; les placer au centre du torse ou dans le dos).
- Si la couche chapeau n'est pas affichée : casques et casquettes sont **peints sur la tête** (dessus, côtés, dos,
  et au plus les 2 rangées du haut de la face pour la visière).

## 3. Règles communes
1. **Visage** : la face de la tête (8,8)–(15,15) est **blanche unie** `#F4F4F4` sous la coiffe ; aucune autre couleur,
   aucun pixel isolé. Les côtés, le dessous et l'arrière de la tête sous la coiffe : même blanc (ni cheveux, ni nuque
   colorée). Le cou n'existe pas sur ce modèle.
2. **Mains** : blanches aussi (`#F4F4F4`), ou gantées selon le métier ; jamais une teinte de peau.
3. **Coiffe** : occupe le dessus de la tête, le haut des côtés et du dos ; sur la face, **au plus les 2 rangées du
   haut** (visière, bord du casque) ; la lampe frontale d'un mineur est sur le **casque**, pas sur le visage.
4. **Couleurs** (v0.3) : le **vêtement de métier** domine le torse (au moins 35 % de sa face, contrôlé) — gilet de
   sécurité jaune fluo `#F2E530` pour les mineurs, salopette bleu de travail `#2E4D86` pour les ingénieurs, gilet
   de sécurité orange fluo `#FF7B1C` pour le cheminot, gilet de chantier violet `#7B3FA6` pour la bâtisseuse ; la
   **couleur personnelle** (nametag de la fiche, inchangée) sur la coiffe ou les manches (au moins 50 % de l'une
   des deux, contrôlé), pour reconnaître chaque bot de loin. Le bas en teinte neutre ou sombre.
5. **Pixel art lisible et texturé** (v0.4) : chaque matière a son grain, discret et régulier, toujours dans ses
   propres tons (facteurs de luminosité 0,6 / 0,75 / 0,88 / 0,94 / 1 / 1,06 / 1,2 / 1,4) : coton, laine, toile
   sergée (salopette, jean : diagonales, surpiqûres orangées `#D08A3A`), toile de travail (points de trame), maille des
   gilets fluo (damier fin), cuir (gants, ceintures, chaussures), plastique des casques (grain, rayures), paille tressée
   (vannerie en damier), tartan. Le grain est calculé (même dessin à chaque génération), jamais un bruit criard ;
   contour d'ombre d'un pixel sur les bords des vêtements (ourlets, rebord des casques). Les détails (bretelles, boutons, bandes
   réfléchissantes `#C9CFD4`) font 1 pixel. Bras nus et mains blanches : `#F4F4F4` devant et dehors, `#E2E2E2`
   dedans et derrière (un peu de volume, jamais une teinte de peau) ; la tête reste blanche unie.
6. **Originalité** : dessins originaux (aucune peau existante copiée), licence CC BY-SA 4.0 comme les données de chester.
7. Fichiers : `textures/amebots_<role>.png` (64 × 32, PNG avec transparence pour la couche chapeau inutilisée).

## 4. Tenues (v0.3)
| Bot | Coiffe (couleur personnelle ; rebords en 3D : §6) | Haut | Vêtement de métier | Bas | Mains, pieds | Détails |
|---|---|---|---|---|---|---|
| **Archi** `#E8A33D` | casque de chantier ocre texturé, crête et nervures, bande réfléchissante à l'arrière | t-shirt ocre, manches courtes | **gilet de chantier violet** `#7B3FA6` : poches de poitrine à rabat, une bande réfléchissante | pantalon beige-gris `#8A8070`, genouillères | mains blanches, chaussures de sécurité brunes | crayon dans la poche, mètre ruban jaune à la ceinture de cuir |
| **Inge** `#3DA5E8` | **casquette** bleu électrique à six panneaux et bouton, visière bleu nuit (vue de dessus), éclair blanc et jaune, œillets, patte à boucle | t-shirt bleu, manches courtes | **salopette bleu de travail** `#2E4D86` : bretelles, boutons laiton, poche ventrale | jambes de la salopette, bandes réfléchissantes aux chevilles | gants isolants jaunes `#F2C230`, chaussures noires | tournevis orange et fil de cuivre dans la poche |
| **Treuil** `#16A085` | **casquette** sarcelle à six panneaux et bouton, visière sarcelle foncé, insigne jaune (comme son harnais), œillets, patte à boucle | manches longues sarcelle | **salopette bleu de travail** + **harnais** jaune `#F1C40F` (sangle de taille, cuissardes, mousqueton) | jambes de la salopette | gants noirs, chaussures de montagne brunes | corde de chanvre en bandoulière dans le dos, clé à molette |
| **le Chef** `#C0392B` | **casquette** rouge à galon doré, insigne doré, visière noire (vue de dessus), patte à boucle | veste d'uniforme en laine bordeaux `#A93226`, col noir à insignes, épaulettes à franges dorées, galon et bouton aux poignets | **gilet de sécurité orange fluo** `#FF7B1C` en maille, deux bandes devant, bretelles réfléchissantes dans le dos, fermeture éclair | pantalon de laine bleu marine `#1F2A44` à liseré rouge et pli | gants blancs (= mains), chaussures noires vernies (reflet) | sifflet doré au centre du torse |
| **Pioche** `#8E7F6F` | **casque de mineur texturé** gris-brun : grain, nervure moulée, rayures, bosse, salissures, lampe à lentille `#FFE27A` dans son boîtier, câble vers une batterie à la ceinture | t-shirt gris-brun, manches courtes | **gilet de sécurité jaune fluo** `#F2E530` en maille, deux bandes devant, bretelles réfléchissantes dans le dos, fermeture éclair, badge | pantalon de travail brun `#4E3F32`, poche cargo, genouillères à sangles | gants de cuir `#6B4F3A`, bottes hautes noires | poussière sur le gilet et le pantalon |
| **Galène** `#9B59B6` | **casque de mineur texturé** améthyste, lampe à lentille, autocollant cristal, câble vers la batterie | t-shirt violet, manches courtes | **gilet de sécurité jaune fluo** (comme Pioche) | jean `#3B5B92` surpiqué, poche arrière, genouillères | gants gris clair, bottes hautes noires | éclat d'améthyste sur le gilet |
| **Sillon** `#6AA84F` | **chapeau de paille** `#E3C16F` tressé en damier, calotte pincée, rebord effiloché, ruban vert noué avec un épi de blé glissé dedans | chemise en tartan vert, col, patte boutonnée, poche à rabat, manches retroussées | bretelles de cuir `#7A5A3A`, boutons dorés | pantalon de toile beige `#B8A47A`, pièce cousue au genou | mains blanches, bottes en caoutchouc vert foncé, hautes et brillantes, semelle crantée | épi de blé dans la poche, terre sur les bottes |

Les tons (ombre −25 %, clair +20 %, couture −10 %) se dérivent de la couleur de base dans `make_skins.py`.

## 5. Vérification (headless)
1. `tools/make_skins.py` produit les sept PNG et des **aperçus** par bot dans `tests/_tmp/peaux/` (lisibles avec
   Read) : la texture agrandie ×8, une planche « face / dos / profil » reconstituée à partir des zones du gabarit, et
   un **rendu en trois quarts** (`<peau>_3d.png` : face, côté, dessus ombrés, membres gauches en miroir comme le
   modèle) ; `equipe.png` réunit les sept rendus.
2. Contrôles automatiques : 64 × 32 ; face de la tête blanche unie sous la coiffe (au plus 2 rangées colorées en
   haut) ; aucune couleur de peau ; couleur personnelle sur la coiffe ou les manches ; vêtement de métier dominant sur
   la face du torse.
3. Contrôle visuel en jeu au moins une fois par un client connecté au serveur de dev (le gabarit et la couche chapeau
   ne se vérifient vraiment que sur le modèle).

## 6. Coiffes en 3D (v0.4)
La tête de `character.b3d` est un cube : une texture ne fait dépasser ni une visière ni un bord de chapeau
(« je ne vois pas les rebords des casquettes et chapeaux », 2026-12-17). Les rebords sont donc des **pièces en 3D** :
`models/amebots_coiffe_<rôle>.obj` et sa texture `textures/amebots_coiffe_<rôle>.png`, générées par
`tools/make_skins.py` à la même densité de pixels que la peau (1 pixel = 0,525 unité du modèle), accrochées à la
racine du corps par `corps/entite.lua` (entité `amebots:coiffe` : ni frappable, ni sauvegardée, supprimée avec le
corps, et d'elle-même si elle se retrouve orpheline).

| Bot | Pièces |
|---|---|
| Inge, Treuil, le Chef | visière de casquette (4 pixels devant, surpiqûres, bord éclairé) |
| Sillon | large bord de paille (17 pixels de diamètre, effiloché) et calotte haute (ruban, épi de blé) |
| Pioche, Galène | rebord du casque de mineur tout autour, lampe en saillie (lentille, boîtier) |
| Archi | rebord du casque de chantier, visière plus longue devant, crête |

Mesures relevées dans `character.b3d` (unités du modèle = 1/10 de bloc) : tête ±2,10 de y 12,6 à 16,8 ; couche
chapeau ±2,30 jusqu'à 17,0 (**le modèle affiche bien la couche chapeau**) ; visage vers +Z ; os `Head` à y 12,6 (os
`Body` tourné de 180°, d'où l'accrochage à la racine et non à l'os). Pièces symétriques gauche-droite (le chargeur OBJ
inverse l'axe X), faces visibles des deux côtés (`backface_culling = false`). `make skins-check` vérifie que les
fichiers livrés sont ceux que le script génère. **À voir en jeu** avec un client : orientation de la visière (devant)
et hauteur des rebords.

## 7. Bulles d'émotion
Le visage blanc ne change jamais. Une émotion se voit dans une bulle 16 × 16 au-dessus du nametag, avec un symbole et
jamais un visage : note (joie), étoile (fierté), éclats (colère), « !! » (peur), goutte (tristesse), points de
suspension (ennui) ; un cœur (rose) pour un tournant amoureux (`relations.lua`, SPEC §7.8). Dessinées
et contrôlées par `tools/make_skins.py` (`textures/amebots_humeur_<clé>.png`, aperçu
`tests/_tmp/peaux/bulles.png`) ; comportement : `docs/SPEC.md` §7.7.
