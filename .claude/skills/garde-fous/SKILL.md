---
name: garde-fous
description: Les garde-fous et soupapes d'AmeBots — protection des humains (zones areas/protector, propriétaires, coffres, trains), territoire et zones de travail, marges, spawn, listes d'objets, budgets, journal d'annulation, noclip et vol, Digtron cycle par cycle, disjoncteur (quarantaine), sentinelle indépendante, signalement, annulation large, règles d'AIM traduites en contrôles, autorité de l'administratrice et des joueurs de confiance. À utiliser pour écrire, relire ou tester tout ce qui modifie le monde ou décide qui commande les bots.
---

# Garde-fous

Référence : `docs/SPEC.md` §9–10 et §12. Principe : **aucune sécurité ne repose sur le modèle**. Le prompt explique
les règles ; le Lua les impose.

## Point de passage unique
`garde.verifier(bot, operation, pos, objet)` → `true` ou `false, raison`. Opérations : `placer`, `creuser`, `utiliser`
(clic droit, menu), `inventaire` (ouvrir un inventaire de nœud), `deplacer` (entrée en zone), `voie`, `train`.
Ordre des contrôles (le premier refus gagne) :
1. bot actif ; activité non suspendue (pause, arrêt, `stop` global, consigne qui l'interdit) ;
2. position chargée, dans les limites du monde ;
3. dans le **territoire des AmeBots** (`amebots_territoire`, limite dure), commun à tous ; en ville, dans une parcelle du bot
   pour ce type d'opération ;
4. hors du rayon du spawn ;
5. `core.is_protected(pos, bot) == false` ;
6. aucune zone ni bloc de protection **d'un humain** à moins de `amebots_marge_humains` (sauf exception validée) ;
7. nœud existant : `owner` absent ou = bot ; pas d'inventaire non vide (sauf coffres du bot, entrepôt) ; pas dans
   « jamais creuser » ;
8. objet : pas dans la liste noire ; pour `se_fournir`, tout sauf corium, chernobylite et lave ;
9. budgets (blocs/s, blocs et volume par chantier, machines par zone, minage par heure, trains) ;
10. journal d'annulation écrit **avant** l'effet, puis **jeton à usage unique** remis à la sentinelle (pos, opération).
Chaque refus : raison en français pour le modèle, classement *grave* / *léger* transmis au disjoncteur, compteur par
raison, `core.log("action", "[amebots] refus …")` résumé (pas une ligne par bloc : agréger par tâche).

## Ce qui est « à un humain »
Propriétaire d'une zone areas qui n'est pas un compte `AmeBot-*` ; bloc de protection posé par un humain ; meta
`owner` d'un humain ; train ou wagon d'un humain ; entité (véhicule, animal) ayant un propriétaire humain. Un joueur de
confiance est un humain : sa zone est protégée des bots comme les autres (sauf zone allouée par l'admin).

## Listes (à valider avec l'administratrice, Q7)
- **Liste noire de pose** : lave (source et coulante), **corium** (source et coulant), **chernobylite** (bloc),
  TNT et explosifs (le feu est permis depuis le 2026-12-23, décision de l'administratrice), blocs de protection, source d'eau à moins de 2 blocs du bord d'une zone, nœuds de mods
  cachés, contrôleur automatique de Digtron, toute pièce de Digtron hors zone `mine`, réacteur nucléaire de technic.
- **Jamais creuser** : coffres et portes verrouillés, coffres non vides, rails et éléments d'advtrains d'autrui,
  panneaux et enseignes d'autrui, nœuds `unbreakable`/`not_diggable`, blocs de protection.
- **`se_fournir`** (Archi, décision de l'administratrice) : **tout sauf** corium, chernobylite et lave (et leurs
  seaux, poudres, formes coulantes). Les objets reçus vont dans la liste `fournitures`, consommée seulement par ses
  outils de construction : `livrer`, `coffre` et toute commande refusent d'en sortir un objet.
- **Dons** (`donner`, SPEC §10.6) : selon `generosite:` (aucune pour Archi : outil absent et refus par nom) ;
  plafonds par jour et par joueur ; joueur connecté à ≤ 6 blocs ; objet tiré de l'inventaire principal du bot (jamais
  fournitures, entrepôt, commande en cours) ; jamais arme, bloc de protection, monnaie, liste noire, mod caché ;
  `add_item` dans le sac du joueur, sac plein → refus (jamais d'objet jeté au sol) ; journalisé.
- **Intelligence générative** : un programme architectural, un style ou une installation produits par le modèle ne
  contiennent que des nœuds du catalogue proposé, revérifiés un par un contre la liste noire avant compilation.

## Territoire et zones (SPEC §12)
- Territoire : x -5637 → -4596, z 6228 → 7389, toute la hauteur. **Au nom des bots** (zone areas, décision de
  l'administratrice) : les humains n'y construisent pas. Mais areas laisse alors les bots agir partout dedans, même
  dans une zone d'humain qui s'y trouverait : cette zone n'est protégée que par le contrôle 6 de `garde.lua` **et**
  par le contrôle « chez un humain » de la sentinelle, écrits à part ; ne jamais affaiblir l'un en comptant sur
  l'autre. Le contrôle 5 (`is_protected`) garde son rôle hors du territoire et pour les autres mods.
- **Une seule zone, commune aux sept : le territoire** (administratrice, 2026-12-31). Un seul enregistrement areas ;
  `zones.lua` complète `areas:canInteract` pour les comptes des bots, dans le territoire seulement (protector et advtrains
  gardent leurs propres réponses). L'ouvrage de chacun
  reste à lui (contrôle 7, `annulation.auteur`) ; en ville, sa parcelle. Les **emplacements** (`chantier`, `atelier`, `mine`,
  `ferme`, `couloir`, `telesiege`, `route`, `aeroport`, `base`, `ville`) sont notés par les outils (`zones.reserver`), sans
  areas, vérifiés avant (territoire, humains + marge, spawn, pas sur celui d'un autre bot). Un outil sait d'avance ce qui sera
  permis : `zones.permis(bot, pos)`, `zones.refus_lieu(p1, p2)` ; un refus **grave** en route met en quarantaine.
- **Ferme** (SPEC §10.6, §12.2) : emplacements `ferme` (≤ 48 × 48, hauteur ≤ 16) de Sillon ; eau posée seulement dans la ferme, source à plus de 2 blocs du
  bord.
- **Bêtes** : `garde.verifier_bete(bot, entite, operation)` avant tout `on_rightclick` de mob : espèce du catalogue
  (vache, mouton, poule, lapin, phacochère), position dans le territoire, hors zone d'humain et marge ; `owner`
  vide pour `apprivoiser`, `owner` = bot pour tout le reste ; plafonds du troupeau ; un enclos n'enferme jamais
  la bête d'un humain ; `order = "stand"` seulement sur les bêtes du bot. Aucun `punch` sur une bête ni sur une entité (sauf siège vide de Treuil), nulle
  part (test statique). **Commerce** : monnaie, boutiques (smartshop), distributeurs (atm) et animalerie refusés à
  tous les bots.
- **Privilèges et objets** (SPEC §3.8, §10.7 point 10) : aucun effet d'objet ne touche un compte ; le code de
  goops_rings n'est jamais appelé avec un faux joueur (il laisserait `fly` pour toujours) ; un privilège donné à un
  bot par un mod (appelant `nil` dans `register_on_priv_grant`) est retiré aussitôt, avec alerte.
- **Portée** : 4,5 blocs depuis un appui (ou en vol permis) ; hors de portée → refus neutre, sans suggérer de
  solution (découvertes laissées aux bots).
- **Télésièges** (Treuil, SPEC §10.6) : le `on_place` du câble ne vérifie pas la protection → chaque segment est
  prédit (face, position du faux joueur, `_steel_rope_place`) et contrôlé avant, vérifié après ; boucle essayée à
  vide avant tout passager ; jamais de travaux sur une ligne en marche ou occupée ; sièges repris seulement vides
  et sur sa ligne ; zone `telesiege` (couloir + stations) vérifiée comme un couloir du Chef.
- **Ville** (SPEC §7.5) : l'emplacement `ville` ne donne **aucun** droit par
  elle-même : dans la ville, le contrôle 3 n'accepte que les parcelles tenues par le bot ou celles où une commande
  de travaux l'invite ; une parcelle finie n'est plus modifiée (sauf `decorer` par Archi) ; aucune galerie ni cycle
  Digtron à moins de 8 blocs sous une parcelle construite. L'emprise est vérifiée à la fondation comme une zone
  (territoire, humains + marge, chevauchement, spawn) ; une seule ville à la fois.

## Digtron (mineurs)
Règle du serveur : tunnels seulement, face ≤ 10×10 (`amebots_digtron_section_max`, plafond dur 10). Jamais le
contrôleur automatique. Un cycle = `digtron.execute_dig_cycle(pos_controle, faux_joueur)` :
- **avant** : prédire la face creusée et la disposition décalée d'un bloc ; `garde.verifier` sur chaque position ;
  personne devant ; ni lave ni eau à 2 blocs ; combustible présent ; un seul Digtron en marche sur le serveur ;
- **après** : la sentinelle vérifie l'avance d'un bloc exactement, la taille inchangée, et que seules les positions
  prédites ont changé ; sinon quarantaine. Digtron déplace ses nœuds par son propre code (invisible pour
  `register_on_placenode`) : ce contrôle après cycle est la seule vérification indépendante.
- Constructeurs Digtron : seulement sol en pierre et torches ; horizontal seulement en phase 1.

## Soupapes (SPEC §10.7) — indépendantes de `garde.lua`
- **Disjoncteur** (`disjoncteur.lua`) : graves (hors territoire, humain, spawn, liste noire, bien d'autrui, don, code
  libre, outil d'un autre métier) et légers ; 3 graves / 30 min ou 10 légers / 10 min → quarantaine (tâche annulée,
  file vidée, retour à la base, alerte) ; levée par l'admin seulement.
- **Sentinelle** (`sentinelle.lua`) : `register_on_placenode`/`register_on_dignode` au nom d'un bot sans jeton valide
  → quarantaine immédiate + restauration + alerte ; contrôle de fin d'étape journal ↔ jetons ; contrôle après cycle
  Digtron. Aucun fichier hors du journal d'annulation n'appelle `set_node`, `swap_node`, `remove_node` ou un
  VoxelManip en écriture (test qui le vérifie).
- **Bouton rouge** : `/stop <bot>` et `/stop tous` (admin et confiance **seulement**, jamais les autres joueurs,
  aucun réglage pour l'ouvrir), `/amebots stop`, mots-clés d'arrêt.
- **Signalement** (`/amebots signaler`, tous) : **alerte seulement**, aucun effet sur le bot.
- **Annulation large** (`/amebots annuler <bot> <minutes>`), **alertes** (admin et confiance connectés, journal,
  incidents à la connexion).
- Une soupape ne passe jamais par le modèle et ne peut pas être désactivée par lui.

## Mouvements
- Noclip (Archi) : pas d'arrêt ni de cible dans la zone d'un humain ; collision forcée en y entrant.
- Vol (Archi, Inge) : pas de survol stationnaire de la zone d'un humain.
- Marche : `find_path` ; cible et **chaque point du chemin** hors de toute zone d'humain (zone areas, cube d'un bloc
  de protection), quel que soit le mode : un bot n'entre jamais chez quelqu'un, même pour passer (J3, plus strict
  que la règle du serveur) ; jamais ouvrir une porte d'autrui.
- Frontières (`presence.frontiere`, à chaque pas, même en pause) : jamais hors du territoire ; et hors déplacement,
  jamais hors de **ses zones de travail** (à l'horizontale ; sans zone, le territoire) — demi-tour au bord, retour au
  dernier point intérieur si dehors, incident. La destination d'un déplacement est toujours dans ses zones.
- Portée : 4,5 blocs depuis l'œil du bot ; au-delà, refus neutre (« trop loin », « trop haut : tu ne voles pas »).
- Aucune cible de déplacement = un humain.

## Journal d'annulation
Par chantier : `{ pos, ancien nœud, param2, meta résumée, nouveau nœud, date }`. `annuler_chantier` restaure dans
l'ordre inverse **seulement si** le nœud actuel est encore celui posé par le bot. Testé par comparaison d'export.

## Autorité (avant toute file)
- Statut : nom authentifié → `ADMIN` / `CONFIANCE` (comparaison exacte) / `BOT` / `JOUEUR`. Jamais déduit du texte.
- Joueur ordinaire : phrase `## Occupé` de la fiche, limite d'une fois par joueur et par bot toutes les 2 min, aucune
  action, aucun texte vers le modèle.
- Mots-clés d'arrêt (admin, confiance) : pause immédiate, puis éventuellement une réponse d'obéissance.
- `stop` : gel de tous les bots, file vidée, forceload libéré, réponses en vol ignorées ; reprise par l'admin seule.
- `noter_consigne`, validations, zones : admin seulement.

## Rappels de la règle du serveur (wiki, `../chester/knowledge/regles/essentiel.md`)
Pas de construction près du spawn ni trop près des installations des autres ; protéger ses constructions ; pas de
construction monstrueuse ou gigantesque ; pas de lave qui coule ; nombre raisonnable de machines ; Digtron 10×10 et
tunnels seulement ; tout circuit de train convenu avec l'administratrice (accordé d'avance pour les tracés dans le
territoire, Q14) ; voie au-dessus de l'eau à 2 blocs au moins ;
voies harmonieuses ; ne rien casser ni voler ; pas de glitch pour entrer chez quelqu'un.

## Tester
Chaque contrôle a son test de non-violation (skill `amebots-testing`) : décision hostile du faux Ollama → refus,
raison, journal, monde inchangé.
