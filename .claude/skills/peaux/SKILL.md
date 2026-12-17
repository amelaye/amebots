---
name: peaux
description: Dessiner, générer et vérifier les peaux (textures 64×32) des AmeBots — gabarit du modèle character.b3d de player_api, silhouettes humaines en tenue de métier, couleur du nametag, visage entièrement blanc sans yeux ni bouche ni cheveux, pixel art lisible, génération par tools/make_skins.py et aperçus headless. À utiliser pour créer ou retoucher la peau d'un bot, ou pour juger son rendu.
---

# Peaux des AmeBots

Cahier des charges : `docs/PEAUX.md` (intention, gabarit, règles, tenues de chaque bot). Ce skill dit **comment**
produire et vérifier.

## Règles non négociables
- **Visage blanc uni** `#F4F4F4` : ni yeux, ni bouche, ni cheveux, ni ombre qui suggère des traits ; la coiffe
  mord au plus sur les 2 rangées du haut de la face. Mains blanches ou gantées, jamais couleur de peau.
- Vêtement de métier dominant sur le torse (v0.3, demande de l'administratrice) : gilet jaune fluo (mineurs),
  salopette bleu de travail (ingénieurs), gilet orange fluo (cheminot), gilet violet (bâtisseuse) ; couleur
  personnelle = couleur du nametag (`couleur:` de la fiche) sur la coiffe ou les manches.
- 64 × 32, gabarit classique de `player_api` ; tenue **symétrique** (bras et jambe gauches réutilisent les droits).
- Dessins originaux, CC BY-SA 4.0. Jamais une peau existante copiée ou « retouchée ».

## Produire (`tools/make_skins.py`, écrit au jalon J2 ; `make skins`)
- Une description déclarative par bot (couleurs de base, coiffe, haut, bas, mains, pieds, détails) → dessin par
  couches : base blanche, bas, haut, mains/pieds, coiffe, détails. Tons dérivés de la couleur de base (ombre −25 %,
  clair +20 %), contour d'ombre d'un pixel aux bords des vêtements.
- Écriture et lecture PNG sans dépendance (zlib, struct : Pillow n'est pas installé). Exécuter avec `python3 -I`.
  Couleur du métier et nom du fichier lus dans la fiche ; tenue décrite dans `tenue()` du script.
- Sorties : `textures/amebots_<role>.png` ; aperçus dans `tests/_tmp/peaux/` : texture ×8, planche face / dos /
  profil reconstituée depuis les zones du gabarit, rendu en trois quarts `<peau>_3d.png` et `equipe.png` (les sept).
  Les montrer à l'administratrice sans attendre qu'elle les demande.

## Vérifier
1. Contrôles automatiques du script (`make skins-check`, dans `make check`) : taille, face blanche unie sous la
   coiffe, côtés et dos de la tête blancs, couche chapeau transparente sur le visage, avant-bras nus blancs, mains
   blanches ou gantées, couleur personnelle sur la coiffe ou les manches, vêtement de métier dominant sur le torse. (Un détecteur de « tons chair » global a été écarté au
   J2 : il prenait l'ocre, le rouge, la paille et le cuir pour de la peau.)
2. **Regarder** les aperçus (Read sur les PNG) : silhouette humaine lisible, métier reconnaissable de loin (coiffe,
   couleur), visage blanc sans aucun trait. Décrire ce qu'on voit, critère par critère ; ne jamais valider sans avoir
   ouvert l'image.
3. Une fois au moins, en jeu sur le serveur de dev avec un client (`headless-server`, §Client) : gabarit et couche
   chapeau ne se vérifient vraiment que sur le modèle.

## Pièges
- Couche « chapeau » (x 32–63, y 0–15) : affichée ou non par `character.b3d` de minetest_game — encore **à vérifier**
  avec un client ; en attendant, la coiffe est peinte sur la tête **et** sur la couche chapeau.
- Un blanc pur sur la visière (lampe) fait un « trou » dans le casque : prendre un blanc chaud.
- Le mod 3d_armor change le modèle des **joueurs**, pas celui de l'entité des bots : rien à prévoir pour lui.
- Le blanc du visage ne doit pas être pur `#FFFFFF` : sous l'éclairage du jeu il « brûle » ; `#F4F4F4` reste lisible.
