# Peaux des AmeBots

Version 0.2 du 2026-12-15 (demande de l'administratrice). Cahier des charges des textures, **dessinées au jalon J2**
par `tools/make_skins.py` (`make skins`), contrôlées par `make check`, aperçus relus (`tests/_tmp/peaux/`). Reste à
voir en jeu avec un client : la couche « chapeau » (la coiffe est peinte à la fois sur la tête et sur cette
couche, pour être juste dans les deux cas). Détail : la lampe du casque de Treuil est d'un blanc chaud (`#FFF3B0`),
un blanc pur se confondait avec le visage.

## 1. Intention
Des **silhouettes humaines** en tenue de travail, une couleur par métier (celle de leur nametag), et un **visage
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
4. **Couleur de métier** : couleur du nametag de la fiche, dominante sur le haut du corps (t-shirt, veste) ; le bas
   (salopette, pantalon) en teinte neutre ou sombre pour que la couleur du métier se lise de loin.
5. **Pixel art lisible** : 3 à 4 tons par matière (clair, moyen, ombre), contour d'ombre d'un pixel sur les bords des
   vêtements, pas de dégradé bruité. Les détails (bretelles, boutons, bandes réfléchissantes) font 1 pixel.
6. **Originalité** : dessins originaux (aucune peau existante copiée), licence CC BY-SA 4.0 comme les données de chester.
7. Fichiers : `textures/amebots_<role>.png` (64 × 32, PNG avec transparence pour la couche chapeau inutilisée).

## 4. Tenues
| Bot | Coiffe | Haut | Bas | Mains, pieds | Détails |
|---|---|---|---|---|---|
| **Archi** (bâtisseuse) `#E8A33D` | casque de chantier ocre-jaune `#E8A33D`, bord plus foncé, petite crête sur le dessus | t-shirt ocre `#E8A33D` sous un gilet sans manches beige `#D8C8A8` | pantalon de travail beige-gris `#8A8070` | mains blanches, chaussures de sécurité brunes `#5A3E2B` | mètre ruban jaune et crayon dans la poche du gilet (centre du torse), coutures claires |
| **Inge** (ingénieur) `#3DA5E8` | casquette bleu électrique `#3DA5E8`, visière plus sombre, petit éclair blanc sur le devant | t-shirt bleu `#3DA5E8` | **salopette** gris anthracite `#3A3F47`, bretelles et poche ventrale | **gants jaunes isolants** `#F2C230`, chaussures noires | tournevis et fil de cuivre dans la poche ventrale, bandes réfléchissantes grises aux chevilles |
| **le Chef** (chef de gare) `#C0392B` | **casquette de chef de gare** rouge `#C0392B` à visière noire et galon doré `#D4AF37` | veste d'uniforme rouge bordeaux `#A93226`, double rangée de boutons dorés, col noir | pantalon bleu marine `#1F2A44` à liseré rouge | gants blancs (= mains), chaussures noires vernies `#111111` | sifflet doré au centre du torse, épaulettes dorées sur le dessus des bras |
| **Pioche** (mineur) `#8E7F6F` | **casque de mineur** gris-brun `#8E7F6F` cabossé, **lampe frontale** jaune `#FFE27A` sur le devant du casque | t-shirt gris `#7A7A7A` usé | **salopette** brune `#5C4A3A` élimée, genoux plus clairs | gants de cuir bruns `#6B4F3A`, bottes noires | taches de poussière grise sur la salopette, bretelles usées |
| **Galène** (mineuse) `#9B59B6` | casque de mineur violet améthyste `#9B59B6`, **lampe frontale** jaune `#FFE27A`, petit autocollant en forme de cristal | t-shirt violet `#9B59B6` | **salopette** en jean bleu `#3B5B92`, poche ventrale | gants gris clair `#B8B8B8`, bottes noires | éclat d'améthyste dans la poche ventrale, bretelles à boucles argentées |
| **Treuil** (ingénieur des télésièges) `#16A085` | **casque d'escalade** vert sarcelle `#16A085`, petite lampe blanche | t-shirt sarcelle `#16A085` sous un **harnais** jaune `#F1C40F` (sangles d'un pixel, mousquetons argent) | combinaison de travail grise `#5D6D7E` | gants noirs, chaussures de montagne brunes `#6E4B2A` | rouleau de câble en bandoulière, clé à molette à la ceinture |
| **Sillon** (fermier) `#6AA84F` | **chapeau de paille** `#E3C16F` à large bord, ruban vert `#6AA84F` | chemise à carreaux vert `#6AA84F` et vert foncé `#4E7F3A`, manches retroussées | pantalon de toile beige `#B8A47A` à bretelles | mains blanches, **bottes en caoutchouc** vert foncé `#2E4D2E` | épi de blé doré dans la poche de poitrine, un peu de terre sur les bottes |

Les tons exacts (ombre, clair) se dérivent de la couleur de base (−25 % / +20 % de luminosité) dans `make_skins.py`.

## 5. Vérification (headless)
1. `tools/make_skins.py` produit les sept PNG et un **aperçu** par bot : la texture agrandie ×8 et une planche
   « face / dos / profil » reconstituée à partir des zones du gabarit, dans `tests/_tmp/peaux/` (lisible avec Read).
2. Contrôles automatiques : 64 × 32 ; face de la tête blanche unie sous la coiffe (au plus 2 rangées colorées en
   haut) ; aucune couleur de peau ; couleur de métier dominante sur la face du torse.
3. Contrôle visuel en jeu au moins une fois par un client connecté au serveur de dev (le gabarit et la couche chapeau
   ne se vérifient vraiment que sur le modèle).
