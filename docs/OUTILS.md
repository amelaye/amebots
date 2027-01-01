# Outils des bots — contrat entre l'Esprit (Ollama) et le Corps (Lua)

Version 0.5 du 2026-12-15 (territoire, Digtron ; `tracer_ligne` sans validation dans le territoire ;
outils génératifs : `concevoir_batiment`, `creer_style`, `concevoir_installation`, `projet` ; `se_fournir` sans
liste blanche ; ville : `concevoir_ville`, `ville`, lieu `parcelle:<id>` ; Sillon le fermier §9 ; Treuil et les télésièges §10). Implémenté jalon par jalon (`docs/PLAN.md`). Ce document est la **source de vérité** : le schéma envoyé à
Ollama, le catalogue injecté dans le prompt et la validation en Lua en seront dérivés. Procédure pour ajouter ou
modifier un outil : skill `bot-tools`.

## 1. La décision

Chaque appel au modèle renvoie **une** décision, contrainte par le champ `format` d'Ollama :

```json
{
  "pensee": "Pioche manque de torches, j'ai du charbon.",
  "dire": "Pioche, je t'apporte vingt torches avant la nuit !",
  "a": "AmeBot-Miner1",
  "action": { "outil": "fabriquer", "args": { "objet": "torche", "quantite": 20 } },
  "memoire": "",
  "emotion": "joie"
}
```

| Champ | Type | Règle |
|---|---|---|
| `pensee` | texte ≤ 120 car. | obligatoire ; une phrase ; journalisée, **jamais affichée** (courte : chaque token coûte sur CPU, SPEC §5.4) |
| `dire` | texte ≤ 240 car. | facultatif ; vide = se taire ; nettoyé (SPEC §6.4) |
| `a` | nom ou surnom | facultatif ; destinataire de `dire` (préfixe « Surnom, » ajouté si absent) |
| `action.outil` | énumération | **seulement les outils du bot** (l'enum du schéma est propre à chaque bot) |
| `action.args` | objet | validé par l'outil (types, bornes, valeurs permises) |
| `ensuite` | liste de { `outil`, `args` } | facultatif, demandé aux modèles hors du serveur : quatre à sept actions d'après, enchaînées sans rappeler le modèle tant qu'elles réussissent (SPEC §4.6) ; chacune validée comme `action`, la première fausse coupe la suite ; les consultations et `attendre` y sont sautées |
| `emotion` | énumération | ce que le bot montre (bulle, SPEC §7.7) : `neutre`, `peur`, `colere`, `tristesse`, `joie`, `fierte`, `ennui` ; valeur inconnue ignorée, jamais un motif de refus |
| `memoire` | texte ≤ 200 car. | facultatif ; devient un souvenir (importance 1, ou 2 si le texte contient un lieu ou un nom) |

Schéma (à générer par bot ; `args` libre dans le schéma, validé en Lua — décision du 2026-12-15 : un `anyOf` par
outil alourdit la grammaire et ralentit les petits modèles) :
```json
{ "type": "object", "required": ["pensee", "action"],
  "properties": {
    "pensee": { "type": "string" }, "dire": { "type": "string" }, "a": { "type": "string" },
    "memoire": { "type": "string" },
    "action": { "type": "object", "required": ["outil", "args"],
      "properties": { "outil": { "enum": ["attendre", "aller", "…outils du bot…"] },
                      "args": { "type": "object" } } } } }
```
L'ordre de `required` est celui dans lequel le modèle écrit : penser, (parler,) agir ; l'outil, puis ses arguments. Les
champs facultatifs viennent après (`esprit/ollama.lua`, `schema_json`).
Les longueurs ne sont pas garanties par la grammaire : **Lua tronque et revalide toujours**.

## 2. Le résultat

Chaque outil renvoie au Corps, et le prompt suivant montre au modèle :
```
{ ok = true|false, resume = "texte court en français", donnees = { … } (facultatif), duree = "instant"|"tache" }
```
- `duree = "instant"` (ex. `inventaire`, `chercher_recette`) : le résultat est montré dans le **prochain** prompt,
  qui est déclenché aussitôt (priorité 3) si l'outil est une consultation.
- `duree = "tache"` (ex. `creuser_galerie`) : `resume = "commencé"`, puis un événement `tache_terminee`,
  `tache_echouee (raison)` ou `bloque (raison)` déclenche la décision suivante.
- Un refus des garde-fous a toujours `ok = false` et une raison compréhensible (« zone protégée de quelqu'un
  d'autre », « c'est l'ouvrage de Archi », « interdit : lave »). Le modèle ne doit pas réessayer la même action (compétence
  `commun/securite`) ; un même refus deux fois de suite pour le même bot → `attendre` forcé 60 s.

## 3. Désigner un lieu

Paramètre `lieu` (et `cible`, `de`, `a`) : dans l'ordre de préférence
1. un **repère** : `"entrepot"`, `"base"` (la base du bot), `"chantier-nord"`, `"chantier:12"`, `"parcelle:12"` (parcelle de la ville, SPEC §7.5) ;
2. un **bot** : `"Pioche"`, `"AmeBot-Inge1"` (sa position actuelle) ;
3. `"ici"` (position du bot) ou relatif : `{ "devant": 5 }`, `{ "nord": 10, "haut": 2 }` ;
4. une coordonnée `{ "x": …, "y": …, "z": … }` — acceptée **seulement** dans le territoire des AmeBots (SPEC §12.1).
Toute cible hors du territoire est refusée (sauf `rentrer`).

Orientation : `"nord" | "sud" | "est" | "ouest"` (façade principale ou sens de marche). Les humains ne sont jamais
une cible de déplacement (pas de filature).

## 4. Outils communs (tous les bots)

| Outil | Arguments | Effet | Durée |
|---|---|---|---|
| `attendre` | `secondes` 5–600, `raison` | ne rien faire (aussi : « pas d'action ») | tâche |
| `aller` | `cible` (lieu) | se déplacer selon ses moyens (marche, vol, noclip) ; à plus de 96 blocs, la carte du trajet est lue d'abord (256 au plus) ; « ville » : au bord de sa place ; une parcelle finie : devant sa façade ; refus si la cible est dans la zone d'un humain | tâche |
| `rentrer` | — | retourner à sa base | tâche |
| `suivre` | — | rejoindre et suivre à pied la Reine ou le joueur de confiance qui vient de le demander (SPEC §6.8) ; refus sinon | tâche |
| `explorer` | `direction` nord\|est\|sud\|ouest, `distance` 20–160 (défaut 60) | vadrouiller à pied dans le territoire, et dire ce qu'il a vu et où (SPEC §7.9) ; rien n'est touché | tâche |
| `faire_lit` | — | fabrique son lit (vraie recette ; ce qui manque lui est donné ; Inge le reçoit tout fait) et le pose près de sa place, à la base (SPEC §4.7) | proposé seulement à qui n'a pas de lit ; zone `base` ouverte ; garde-fous sur les deux cases | tâche |
| `observer` | `rayon` 4–16 | description : biome, relief, nœuds notables **visibles**, bots et joueurs proches, ouvrages (« un chantier de Archi »), repères | instant |
| `regarder` | `lieu`, `question` ≤ 120 car. | prend du recul et **voit** l'endroit : photo faite par le mod, lue par un modèle qui voit (SPEC §4.5) ; réponse : ce qui se voit, ce qui est bien, ce qui est à reprendre, note sur 10 | lecture seule ; `amebots_vue_heure` regards par heure ; dans le territoire, ou en voyage | tâche |
| `pelleter` | | aide à aplanir le grand terrain commun (aéroport) : prend une parcelle de 12 × 12, puis la suivante, un quart d'heure durant | proposé seulement tant qu'un terrain est ouvert ; bots invités par Archi ; sans `give`, seulement une parcelle dont il a la terre ; terrain naturel seulement | tâche |
| `inventaire` | — | contenu résumé : chaque objet sous le nom qu'un joueur voit en jeu (traduit s'il existe une traduction), quantités, objets portés, outil en main et usure | instant |
| `jeter` | `objet` (identifiant ou nom en jeu d'un objet du sac), `quantite` 1–9999 (défaut : tout) | **détruit** l'objet, comme la poubelle d'unified_inventory ; **jamais posé au sol** (un joueur pourrait le ramasser : Archi « donnerait » ses fournitures, SPEC §10.6) ; quand et quoi jeter : au modèle de le décider, sauf la roche et les minerais d'un **mineur**, refusés tant que l'entrepôt a de la place, et sauf Archi, dont le sac plein s'allège tout seul de ses déblais, puis de ses fournitures (`inventaire.alleger`, J10b) ; l'état montre « Sac : n/32 cases » (« presque plein » à 2 cases près) ; nom ambigu → les candidats | instant |
| `chercher_recette` | `objet` (nom en jeu, en français ou en anglais, ou identifiant), `sens` (recette, usages ; défaut recette) | comme le guide d'unified_inventory : **recette** = 3 recettes au plus (celles qu'il indexe, types des mods compris : four, machines ; sinon celles du moteur), type en français, ingrédients comptés, groupes expliqués avec deux exemples, et pour l'établi ce qui manque dans l'inventaire (« tu as tout : fabriquer ») ; sans recette, d'où il vient (comme `chercher_savoir`) ; **usages** = 15 objets au plus qu'on fabrique avec lui ; nom ambigu → les candidats, à préciser | instant |
| `chercher_savoir` | `question` ≤ 200 car. | ce que le serveur sait des objets dont parle la question (3 au plus, désignés par les mots de leur nom en jeu, français ou anglais ; mots vides ignorés) : nature et mod, où le trouver (minerai : profondeurs et roche ; décor : sur quel sol ; bloc qu'on creuse pour l'avoir), première recette, usages ; **aucune base extérieure** (le mod est indépendant : sur AIM, les blocs d'AIM) ; rien d'inventé | instant |
| `parcourir_objets` | `categorie` (énumération : `tous`, puis celles d'unified_inventory en français — `plantes`, `construction`, `outils`, `mineraux`, `environnement`, `eclairage` —, celles des mods sous leur nom (`automation`…), `divers` pour les objets sans catégorie ; défaut `tous`), `recherche` ≤ 40 car. (facultatif), `page` 1–999 | comme l'inventaire d'unified_inventory d'un joueur : **sa liste** (objets avec description, hors `not_in_creative_inventory`, triés) et **ses catégories** ; recherche dans l'identifiant, la description et sa traduction, sans accents ni majuscules ; 20 objets par page (nom en jeu, identifiant), total et pages, page bornée ; **mods cachés et liste noire jamais montrés** ; sans unified_inventory, la même règle sur le registre, catégorie `tous` seulement | instant |
| `fabriquer` | `objet` (nom en jeu ou identifiant), `quantite` 1–99 (défaut 1) | fabrication **à l'établi** (recettes normales et sans forme) avec ce que le bot porte : chaque case servie (pour un groupe, l'objet du groupe qu'il a le plus), résultat donné par le moteur (`core.get_craft_result`), restes rendus (seau vide…) ; sans les rappels des mods (`on_craft`) ; refus avec la liste de ce qui manque, ou « ne se fabrique pas à l'établi (cuisson au four…) » ; un souvenir « J'ai fabriqué … » | instant |
| `cuire` | `objet` (nom en jeu ou identifiant), `quantite` 1–99 (défaut 1), `combustible` (facultatif : sinon celui du sac qui suffit en gaspillant le moins) | le vrai four du bot à sa base, en vrai temps : s'il n'en a pas, il pose celui de son sac à côté de sa place ; il charge, attend la cuisson, reprend tout. Ce qu'une cuisson coupée (`/stop`) a laissé dans le four est repris au `cuire` suivant. Seulement le four qu'il a posé (`corps/four.lua`, garde-fou « inventaire ») | tâche |
| `coffre` | `operation` voir\|deposer\|prendre, `objet` (identifiant ou nom en jeu), `quantite` 1–999 (défaut : tout) ; déposer sans `objet` : **tout ranger** en une fois (le bot garde outils, torches, cinq portions, 40 pavés contre la lave, et ce qu'on lui a remis) | l'**entrepôt des AmeBots**, qui est aussi le garde-manger : des coffres à la base, un **rayon** chacun, étiquetés et triés : vivres et divers (le premier, repères `entrepot` et `garde-manger`), minerais et métaux, roche et terre, bois et plantes ; six au plus par rayon, alignés, posés par celui qui dépose. Ce qui traîne dans le premier coffre rejoint son rayon. Le premier bot qui dépose pose le coffre de son sac (`corps/coffre.lua`, coffre fermé d'abord : un joueur ne s'y sert pas), ou l'administratrice en désigne un (`/amebots repere entrepot x,y,z`). Jamais le coffre d'un humain ; jamais les fournitures d'Archi (ses déblais, si) ; ce qui attend un collègue qui l'a commandé n'est pas à prendre, et un dépôt qui répond à une commande acceptée la livre (J8) ; un coffre plein n'est jamais défait par une annulation | voir : instant ; sinon tâche |
| `commander` | `a` (bot), `type` objets\|travaux\|aide, `objet`+`quantite` 1–999 (défaut 1) **ou** `travaux` (≤ 160 car.) + `lieu` ; aide : `objet` à lui montrer, ou `travaux` (+ `lieu`), `raison` ≤ 120 car. | crée une commande (SPEC §7.1) : l'autre est prévenu, et elle reste dans les deux prompts tant qu'elle est ouverte ; refus : objet inconnu, objet que l'autre ne pourra jamais livrer (d'après les recettes du serveur : il ne se fait que dans une machine et il n'en a pas, ou rien ne dit comment l'obtenir), lieu hors du territoire, demande en double, 5 déjà en cours, ou même demande refusée depuis moins d'une demi-heure | instant |
| `repondre_commande` | `id`, `accepte` bool, `raison` ≤ 120 car. | accepter ou refuser une commande reçue ; pour **la sienne**, `accepte` = non l'annule. Des travaux s'acceptent partout dans le territoire ; en ville, sur sa parcelle ou celle du client ; sur un ouvrage du client, celui-ci l'invite du même coup à y toucher | instant |
| `livrer` | `id`, `quantite` (défaut : tout ce qui manque) | porter les objets : en main propre si le client est présent, à 64 blocs au plus et là où le livreur peut aller, sinon à l'entrepôt, où ils lui sont **réservés** ; jamais les fournitures d'Archi ni ce qu'elle en a fabriqué. Pour des travaux : dire qu'ils sont finis, refusé si le bot n'a rien changé à moins de 24 blocs du lieu depuis qu'il a accepté (instant) | tâche |
| `voir_commandes` | — | commandes reçues et passées, 5 au plus (à livrer, puis à accepter, puis les siennes) ; elles sont aussi dans le prompt | instant |
| `partager` | `a` (bot), `objet`, `quantite` 1–99, `raison` ≤ 120 car. | donner à un collègue, sans commande (SPEC §7.9) : en main propre, sinon à l'entrepôt, réservé ; six par heure, pas de renvoi le jour même ; jamais ce qui est promis ni les fournitures d'Archi | tâche |
| `envie` | `objet`, `quantite` 1–99 (défaut 1), `raison` ≤ 100 car. | dire ce qu'il aimerait avoir (trois au plus) : ceux qui en ont le voient | instant |
| `abattre` | `lieu` (défaut : ici), `arbres` 1–4, `avec` (objet du sac, facultatif) | abattre des arbres sauvages, sinon des bambous, à 20 blocs du lieu ; s'il n'y en a pas, les plus proches jusqu'à 120 blocs, à pied ; à la hache en grimpant, ou à la tronçonneuse de technic s'il sait s'en servir ; replanter (SPEC §7.9) | tâche |
| `demander_validation` | `sujet` ≤ 80 car., `details` ≤ 300 car., `lieu` (facultatif) | demande à l'administratrice (SPEC §9.6) | instant |
| `noter_consigne` | `texte` ≤ 200 car. | **seulement** quand le déclencheur est un message `[ADMIN]` ; sinon refus | instant |
| `equiper` | `objet`, `retirer` (oui/non) | porte un objet de son inventaire (ou l'enlève) ; un seul par place (tête, doigt…), l'ancien revient au sac | seulement ce qui se porte (armures, bijoux) ; effets limités à ceux que le Corps sait reproduire sans risque (SPEC §3.8) | instant |
| `utiliser` | `objet` | utilise un objet de son inventaire (manger, activer…) | effets vérifiés et sûrs seulement (SPEC §3.8), sinon « cet objet ne te fait rien » ; jamais de changement de privilège | instant |
| `projet` | `operation` (voir, ajouter, avancer, abandonner), `nom`, `but` ≤ 160 car., `etapes` (≤ 6 lignes de 80 car.) | gère ses projets personnels (SPEC §4.4, §7.4) ; ils naissent aussi de la rêverie ; `avancer` : l'étape en cours est faite, refusé si le bot n'a rien réussi depuis la précédente ; ≤ 3 projets en cours ; plus de 32 blocs de côté (rêverie) → validation ; sans nouvelle trois jours : laissé de côté | instant |
| `ville` (proposé tant qu'une ville est en cours) | `operation` (voir, prendre, terminer, rendre), `parcelle` (id, sauf pour voir) | voir : plan, avancement, parcelles libres de ton métier, qui travaille où ; prendre : ouvre une zone de ton métier à la mesure de la parcelle, et dit comment la bâtir ; terminer : vérifiée (§5.4) ; rendre : la libère ; commencée, elle attend celui qui l'a commencée (SPEC §7.5) | ≤ `amebots_ville_parcelles_bot` (2) tenues ; fonction de la parcelle = ton métier ; un quartier avant l'autre ; instant |

### 4.1 Selon le caractère (hors « communs »)
| Outil | Arguments | Effet | Garde-fous |
|---|---|---|---|
| `donner` | `joueur` (nom d'un joueur connecté à ≤ 6 blocs), `objet`, `quantite` | offre un objet de son propre inventaire ; ajouté au sac du joueur | plafonds de la `generosite:` de la fiche (SPEC §10.6, `dons.lua`) ; **jamais Archi** (outil absent de son enum) ; jamais fournitures, entrepôt, arme, protection, monnaie, liste noire, mod caché ; sac plein → refus |

## 5. Archi — AmeBot-Builder1 (bâtisseuse)

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `etudier_terrain` | `lieu`, `largeur`, `profondeur` 3–32 (défaut 9) | rectangle centré sur le lieu : pente (écart des hauteurs du sol), sol dominant (nom en jeu), biome, eau, arbres, verdict « constructible » ou « pas constructible : … » (eau, sol inconnu, pente > 4, hors du territoire ou de ses zones, trop près d'un humain) | aucun bloc touché (lecture seule) |
| `se_fournir` | `objet` (identifiant, ou nom en jeu résolu comme `chercher_recette`), `quantite` 1–999 | ajoute l'objet à ses **fournitures** (privilège `give` vérifié à l'usage) | **tout sauf** corium, chernobylite et lave (SPEC §10.6) et les mods cachés ; fournitures jamais livrables ; plafond horaire |
| `concevoir_batiment` | `brief` ≤ 300 car. (intention : usage, ambiance, style ou « nouveau »), `lieu`, `largeur`, `profondeur` 7–32 | **dessine et bâtit d'un trait** (2026-12-31) : la place libre la plus proche du lieu, la zone, le terrain aplani se font seuls (`outils/place.lua`) ; la taille est une indication ; **appel génératif** dédié (plusieurs minutes, après toute décision plus urgente) : le modèle écrit un programme architectural (§5.3) avec les matériaux d'un catalogue de nœuds réels ; validé, compilé, noté sur 20 par les mesures ; gardé dans son carnet (§5.5) ; renvoie le numéro de la conception, son emprise, sa note et ses défauts | grammaire imposée ; emprise compilée ≤ 32 et ≤ demande + 4 ; matériaux du catalogue seulement ; aucun bloc touché |
| `construire_conception` | `conception` (numéro du carnet), `lieu`, `orientation` | recompile la conception et la construit, place comprise | comme `construire_plan` |
| `concevoir_ville` | `brief` ≤ 300 car. (caractère, ambiance), `lieu`, `cote` 48–`amebots_ville_cote_max` | **appel de conception** : le modèle écrit un programme urbain (§5.4) ; compilé sur le vrai relief en plan de ville (rues, place, parcelles) ; fonde la ville et sa zone, donne le ton de ses quartiers, prévient chacun (SPEC §7.5) | une seule ville à la fois ; aucun bloc posé ; marge des humains ; sans validation dans le territoire (Q20) ; `amebots_ville = false` : seulement si la Reine le demande |
| `paver` | `parcelle` (id d'une rue ou de la place, tenue) | bâtit la rue (asphalte, marquages, trottoirs et lampadaires de streets, en dalles dans les côtes : §5.8) ou la place (pavage, lanternes, massifs, son édifice au milieu), puis termine la parcelle | dans la zone de la parcelle ; ne reprend que ce qu'elle a posé elle-même ; plus de 5 % d'étapes sautées : à recommencer |
| `creer_style` | `nom` ≤ 24 car., `inspiration` (une ambiance connue), `materiaux` (rôle → n'importe quel bloc du serveur) | compose une ambiance à elle, gardée dans son carnet ; les conceptions la prennent par son nom, `construire_plan` et `construire_formes` par `style_carnet` | un bloc qui ne convient pas à son rôle est remplacé par le plus proche, et c'est dit (plein, façonné, ses pentes pour un toit) ; liste noire et mods cachés exclus ; 24 ambiances, la moins aimée part |
| `retenir_avis` | `conception`, `aime` (oui/non), `pourquoi` ≤ 80 car. | note ce que la Reine ou un ami dit d'un bâtiment : sa note et celle de son ambiance montent ou descendent, et l'avis est relu à la conception suivante | son carnet seulement |
| `batir_enceinte` | `lieu` (`installation:N`), `modele`, `ambiance`, `portail` (façade), `brief` | bâtit une usine autour des machines d'un collègue (§5.7) | dans une zone où elle est invitée ; aucune case d'une machine ni d'un câble n'est prise ; mêmes garde-fous qu'un chantier |
| `tracer_route` | `nom`, `de`, `vers`, `type` (rue, avenue, chemin) | une route droite de 8 à 96 blocs (§5.8), et ses carrefours | zone `route` ouverte par l'outil ; ni lac, ni bâtiment en travers ; 6 blocs de déblai ou de remblai au plus |
| `amenager_aeroport` | `operation` (proposer, batir, voir), `taille` (international, aerodrome), `lieu`, `ambiance` | un aéroport par étapes (§5.9) | **validation de la Reine** avant le premier bloc ; un seul |
| `voyager` | `destination` (réglage `amebots_voyages`) | téléportation hors du territoire, pour regarder (§5.6), **seulement si la Reine ou un joueur de confiance le demande** | privilège `teleport` vérifié à l'usage et tant que dure le voyage |
| `se_promener` | | en voyage : va voir à pied un bâtiment qu'elle ne connaît pas, l'étudie, en retient l'ambiance | lecture seule ; jamais chez un joueur |
| `donner_le_ton` | `nom`, `lieu`, `rayon` 16–160, `ambiance` (des siennes ; inconnue : la plus proche), `partage` (abords, toits, complet), `intention` | donne ou change la charte d'un quartier (§5.10) | dans le territoire ; 8 quartiers au plus |
| `tour_de_chantier` | `lieu` | ce que chacun bâtit dans ce quartier, ce qui jure, ce que l'œil a noté | lecture seule |
| `diriger` | `a`, `lieu`, `consigne` | ordre de chantier à un collègue : une commande de travaux acceptée d'office s'il a le droit de travailler là | 6 par heure, 2 en cours par bot ; aucun droit de plus pour l'autre, qui peut dire non |
| `terrasser` (à tous depuis le 2027-01-01) | `lieu`, `largeur`, `profondeur` 3–32, `niveau` (−3..+3 par rapport au sol au lieu demandé) | enlève buissons, arbres et bosses ; sans `give`, comble avec la terre du sac et du déblai ; refusé sur l'ouvrage d'un collègue ; aplanit le rectangle centré sur le lieu : au-dessus du niveau, le terrain naturel est creusé de haut en bas (arbres compris, sur 16 blocs) ; dessous, remblai avec ce que donne le sol dominant (terre pour de l'herbe), pris dans son sac puis ses fournitures | tâche ; rectangle dans ses zones de travail, loin des humains ; **1 024 blocs** au plus ; refus d'avance si un liquide ou autre chose que du terrain est dans le volume ; sac plein → le bloc n'est pas creusé (rien n'est jeté par terre) |
| `construire_plan` | `plan`, `style` ou `style_carnet`, `largeur`, `profondeur`, `hauteur` (étages 1–4), `lieu`, `orientation`, `options` | génère et construit un bâtiment paramétrique ; renvoie l'identifiant du chantier | côtés ≤ `amebots_cote_max_chantier` sans validation ; style du carnet absent → refus |
| `construire_formes` | `formes` (liste ≤ 30), `style` ou `style_carnet`, `lieu`, `orientation` | construction libre par formes simples (§5.2) ; pour un détail ou une retouche | volume total plafonné, palette du style |
| `decorer` | `chantier`, `theme` (interieur, jardin, eclairage, abords) | mobilier, plantes, lumières, chemins | dans l'emprise du chantier + 4 blocs |
| `reprendre_chantier` | `chantier` | finit un bâtiment interrompu (redémarrage, ordre) à la même place ; se fait aussi d'office, sans appel au modèle, à sa prise de poste et à ses moments creux |
| `inspecter_chantier` | `chantier` (numéro) | le plan du chantier comparé au monde : blocs en place, manquants ou remplacés ; matériaux de la structure (escaliers et dalles avec leur bloc) et part du dominant ; plus long mur plat par façade (> 7 signalé) ; fenêtres absentes ou irrégulières ; débord du toit ; colonnes du pourtour qui flottent ; lumières dedans et dehors ; abords (chemin, plantes) — en phrases courtes | aucun bloc touché (lecture seule) |
| `demolir_chantier` | `chantier` | défait **son** chantier via le journal d'annulation | jamais un bloc modifié depuis par quelqu'un d'autre |

### 5.1 Plans et styles
- `plan` : `maison`, `tour`, `pont`, `rempart`, `kiosque`, `fontaine`, `jardin`, `gare`, `entrepot`, `phare`,
  `temple`, `cabane_minier`, `entree_mine`.
- `style` : `medieval`, `colombages`, `roman`, `japonais`, `art_deco`, `moderne`, `rustique`, `desert`, `nordique`.
  Chaque style = une palette de nœuds **réels** (`palettes.lua`, vérifiée contre le registre au premier pas ; un nœud
  absent est remplacé par son repli et signalé dans le journal).
- `options` (selon le plan) : `toit` (deux_pans, croupe, plat, pagode), `porche` bool, `balcon` bool,
  `tourelles` 0–4, `arches` bool, `cheminee` bool.

### 5.2 Formes de `construire_formes`
Compilées par `plans/formes.lua` (logique pure, `.tests/test_formes.lua`). Liste de **1 à 30 formes**, chacune un objet
`{ "forme": …, … }` validé contre sa variante (grammaire imposée à Ollama, puis revalidé en Lua). Coordonnées
`{x, y, z}` entières **relatives à `lieu`** (le lieu est l'ancre : (0, 0, 0) ; y = 0 est la première rangée au-dessus
du sol), bornées à ±32 (y de −4 à 32), orientées selon `orientation` (repère local : sud = façade avant, z le plus
petit). 4 096 blocs au plus après compilation. `materiau` est un **rôle** de palette : `base`, `mur`, `mur2`,
`accent`, `poutre`, `toit`, `sol`, `verre`, `lumiere`, `haie`, ou `vide` (creuse ce que les formes précédentes ont
posé : une porte, une niche) ; jamais un identifiant de nœud. L'ordre compte : une forme peut en recouvrir une autre.
| Forme | Paramètres | Effet |
|---|---|---|
| `bloc` | `de`, `a`, `materiau` | pavé plein |
| `boite` | `de`, `a`, `materiau`, `creuse`, `sol`, `plafond` (oui/non) | boîte pleine, ou creuse (parois, et sol, plafond si demandés) ; devient la boîte de référence des `fenetres` qui suivent |
| `cylindre` | `centre`, `rayon` 1–12, `hauteur` 1–32, `materiau`, `creux` | tour ronde pleine ou creuse |
| `toit` | `de`, `a` (les murs, `de.y` = premier rang du toit), `type` (`deux_pans`, `croupe`, `pagode`, `plat`), `debord` 0–2, `materiau` (pignons) | toit avec les rôles de toit de la palette (pentes, angles, faîtage) : deux pans le long du plus long côté avec pignons, croupe en pyramide, pagode (avant-toit large, second étage en retrait), plat en dalles |
| `arche` | `de`, `a` (plan vertical), `materiau` | piliers, linteau, épaulements (largeur ≥ 5) ; **perce le passage** dans ce qui est déjà là |
| `colonnes` | `de`, `a`, `pas` 2–8, `materiau` | une colonne tous les `pas` blocs le long du segment |
| `fenetres` | `mur` (`nord`, `sud`, `est`, `ouest` de la dernière boîte), `pas` 2–6, `hauteur` 1–3, `rangee` 1–8 (au-dessus du bas de la boîte), `materiau` | fenêtres symétriques autour du milieu de la face, jamais dans un coin ; vitres dans le plan du mur |
| `escalier` | `de`, `a`, `materiau` | volée qui monte d'un bloc par marche, soutenue par `materiau` |
| `motif_sol` | `de`, `a` (un rang), `motif` (`damier`, `bordure`, `chemin`), `materiau`, `materiau2` | sol décoré ; `chemin` : une ligne au milieu, le long du plus long côté |
Le chantier est vérifié comme celui de `construire_plan` (zones, territoire, humains, place prise, eau), posé sur
le plus haut du terrain, des fondations sous chaque colonne bâtie, puis inspectable (`inspecter_chantier`).

### 5.3 Programme architectural (sortie de l'appel `concevoir_batiment`, SPEC §4.4)
Schéma JSON dédié, imposé à Ollama par `format` puis revalidé en Lua (`plans/conception.lua`, `M.defs`). Prompt :
`bots/generatif/conception.md`, suivi du catalogue, du brief, de l'emprise, de l'étude du terrain et des noms déjà
dans le carnet (« fais autre chose »). Exemple :
```json
{ "nom": "Maison du Tisserand",
  "materiaux": { "base": "<nœud>", "mur": "<nœud>", "accent": "<nœud>", "poutre": "<nœud>", "toit": "<nœud>",
                 "sol": "<nœud>", "verre": "<nœud>", "lumiere": "<nœud>" },
  "volumes": [ { "nom": "corps", "x": 0, "z": 0, "largeur": 11, "profondeur": 7, "etages": 2, "hauteur_etage": 4,
                 "toit": { "type": "deux_pans", "sens": "x", "debord": 1 },
                 "ouvertures": [ { "facade": "sud", "type": "porte", "position": "centre" },
                                 { "facade": "sud", "type": "fenetres", "etage": "tous" } ] } ],
  "ornements": [ { "type": "cheminee", "volume": 1, "facade": "nord" } ],
  "abords": [ { "type": "chemin", "cote": "sud" }, { "type": "lanternes", "cote": "sud" } ],
  "interieur": "atelier de tissage, cheminée, établi, lumière chaude" }
```
- `materiaux` : `base`, `mur`, `toit` requis ; `mur2`, `accent`, `sol`, `poutre`, `verre`, `lumiere` facultatifs.
  Chaque valeur est une **énumération** du catalogue (`plans/catalogue.lua`) : au plus 34 blocs (base, murs, accent,
  sol), 8 bois (poutre, accent), 24 matériaux de toit qui ont leurs pentes ou escaliers, 5 verres, 5 lumières ; des
  nœuds réels du registre, pleins, posables, ni meuble, ni machine, ni glace, ni minerai, ni liste noire, ni mod
  caché (`amebots_mods_caches`). Ici seulement des identifiants sont acceptés, car le schéma n'en laisse passer
  aucun autre. Les formes (pentes, angles, dalles, marches, appuis) sont tirées du toit, de l'accent et de la base ;
  les rôles absents (porte, lumières dehors, clôture, plantes) viennent du style `rustique`.
- `volumes` : 1 à 6 ; `x`, `z` (centre, −14..14), `largeur`, `profondeur` 5–27 (ramenées à un nombre impair),
  `etages` 1–7, `hauteur_etage` 4–6 (12 pour une halle d'un étage), `plan` (rectangle, rond), `facade` (travees,
  arcades, colombages, haussmann, brique, balcons, industrielle, steampunk, verriere, beton, futuriste), `fenetres`
  (droite, arc, fente, bandeau), `ouvert` (rez-de-chaussée ouvert entre ses poteaux : halle, pavillon),
  `toit` (`type` : `deux_pans`, `croupe`, `demi_croupe`, `mansarde`, `pagode`, `fleche`, `appentis`, `sheds`,
  `quinconce`, `voute`, `dome`, `plat` ; `sens` `x`/`z` ; `pente` ; `verriere` ; `debord` 0–2), `ouvertures` ≤ 8
  (`facade` : `sud`, `nord`, `est`, `ouest` ; `type` : `porte`, `portail`, `fenetres`, `arcades` ; `position` : `centre`,
  `gauche`, `droite` ; `etage` : `rdc`, `etages`, `tous`). Le volume 1 est le corps principal : sans porte
  demandée (et s'il n'est pas ouvert), il en reçoit une au sud.
- `ambiance` : un livre de départ (`palettes.lua`) ou une ambiance de son carnet ; `materiaux` : ce qu'elle y change ;
  `nom_ambiance` : le nom de ce qu'elle invente, gardé au carnet avec la note du bâtiment.
- `ornements` ≤ 12 (`volume`, `facade`, `position`) : `lucarnes`, `cheminee`, `tourelle`, `clocheton`, `balcon`,
  `oriel`, `porche`, `portique`, `auvent`, `corniche`, `lanterne`, `jardinieres` ; industrie : `cheminee_usine`,
  `engrenage`, `tuyaux`, `lanterneau`, `quai`, `passerelle`, `silo`, `chateau_eau`, `reacteur`, `tour_refroidissement`.
- `abords` ≤ 8, autour du volume 1 : `chemin`, `lanternes`, `haie`, `jardin`, `cloture`, `banc` ; `cote`.
- `interieur` ≤ 200 car. : gardé dans le carnet. `pieces` ≤ 12 (`usage` : salon, cuisine, chambre, salle_de_bain, bureau,
  bibliotheque, atelier, taverne, boutique, laboratoire, entree, attente) : distribuées étage par étage ; sans rien, un
  logement ordinaire. `plans/interieurs.lua` cloisonne les longs étages et meuble chaque pièce avec homedecor,
  ma_pops_furniture, xdecor, lrfurn, computers : adossé aux murs, autour d'une table, posé sur un comptoir ; jamais devant
  une porte, un passage ou un escalier, rien de haut devant une fenêtre. Un mod absent : le meuble manque, c'est tout.
- Compilation **déterministe** (`plans/conception.lua`) : façades en relief (`plans/facades.lua` : pilastres, appuis,
  volets, corniches en demi-blocs, arcs), toits (`plans/toits.lua` : arêtiers et noues trouvés tout seuls, lucarnes),
  ouvrages (`plans/ornements.lua`), escaliers intérieurs, lampes. Un sculpteur (`plans/coupes.lua`) choisit pour chaque
  case la coupe de moreblocks et son sens, parmi 24, qui épousent la forme voulue ; un matériau sans pentes se rabat
  sur des escaliers, puis sur le bloc entier. 8 000 blocs au plus ; emprise ≤ 32 et ≤ la demande + 4.
- **Note sur 20 avant toute construction** (relief, coupes, matériaux, murs plats, façades aveugles, abords), puis
  **regard** d'Archi sur le dessin de son plan (SPEC §4.5) : la moyenne des deux fait la note du carnet.
- Chantier : rangée par rangée, par carrés de 5 × 5 ; ce qui pend dans le vide s'appuie sur une motte de terre, reprise
  à la fin de la rangée (astuce de l'administratrice).

### 5.4 Programme urbain (sortie de l'appel `concevoir_ville`, SPEC §7.5)
```json
{ "nom": "Bourg-Galène",
  "caractere": "bourg de mineurs à flanc de colline, pierre grise et bois sombre",
  "trace": "rue_principale",
  "materiaux_place": { "pavage": "<nœud>", "bordure": "<nœud>" },
  "quartiers": [
    { "nom": "Le Carreau", "ambiance": "maisons de mineurs serrées, jardins à l'arrière",
      "parcelles": [ { "fonction": "maison", "nombre": 6, "taille": "petite", "style": "nouveau" },
                     { "fonction": "halle", "nombre": 1, "taille": "grande", "style": "Pierre du Nord" } ] } ],
  "place": { "taille": "moyenne", "centre": "fontaine" },
  "gare": true, "entree_mine": true }
```
- `trace` : grille | rue_principale | place_centrale | rive (sans eau : une rue principale, et c'est dit). `fonction` : maison, halle, tour, marche, entrepot,
  jardin, atelier, gare, entree_mine, ferme, station_telesiege (le métier en est déduit). `taille` : petite (13–15), moyenne (17–22),
  grande (23–28), abords compris. `style` : un style du carnet d'Archi ou « nouveau » (conçu à la construction).
- `style` d'un quartier (facultatif) : une ambiance qu'elle connaît ; elle fait sa charte (§5.10) : clôtures, lumières, pied
  des murs ; les chemins sont ceux des rues.
- Bornes : ≤ 4 quartiers, ≤ 40 parcelles ; `materiaux_place` pris dans le catalogue ; les rues, elles,
  sont toujours celles de streets (§5.8), le modèle n'en décide pas ; ce qui
  ne tient pas dans l'emprise est retiré et signalé à Archi : une grande parcelle s'en va dès que trois petites restent
  dehors ; pour une ou deux, elle reste, c'est elle qu'on voit de loin.
- Le compilateur ajoute ce que le modèle oublie, à partir de 88 blocs de côté : une parcelle pour chaque métier présent
  (atelier, ferme, gare, entrée de mine, station). Une gare, une entrée de mine, une station : une seule par ville, au bord,
  le grand côté vers le dehors.
- `ville(terminer)` vérifie : maison, halle… : un chantier fini dans la parcelle ; atelier : une machine posée ; ferme : un
  champ ou un enclos ; entrée de mine : un escalier de 8 blocs au moins ; gare : une ligne entière qui en part ; station :
  un câble bouclé. Rues et place se terminent en se pavant.
- Les bâtiments ne sont **pas** dans le programme urbain : chacun est conçu plus tard, parcelle par parcelle
  (`concevoir_batiment` avec `lieu = "parcelle:<id>"`), pour garder des appels courts.
- La place : à l'angle d'un carrefour quand c'est possible ; là où aucune rue ne la borde, une façade la ferme.
  `place_centrale` : quatre rues d'asphalte en font le tour (deux dans un village). Les rues s'arrêtent peu après leur
  dernière parcelle, un cul-de-sac est fermé d'un trottoir ; la première traverse toute l'emprise.
- `fonction` : l'énumération ne propose que ce que ce serveur sait faire (sans advtrains, pas de gare) ; demandée quand
  même, cette parcelle s'en va, la ville reste.
- Une maison, un jardin, un entrepôt sur sa parcelle : clôture ou haie (un quartier sur deux) sur trois côtés, à la hauteur
  du terrain, et l'allée menée au trottoir. Une allée trop longue pour la parcelle est raccourcie, le bâtiment jamais.
- Compilé par `plans/ville.lua` ; carnet des parcelles : `ville.lua` ; rendu vu de dessus (parcelles, rues, état) :
  `tools/ville.lua` hors du jeu, vue de dessus des scénarios en jeu (`docs/TOOLING.md`).

### 5.5 Carnet d'Archi
Gardé en mod storage (`carnet:<bot>`), lu par `outils/conception.lua` : **20 conceptions** au plus (programme validé,
brief, emprise, note estimée ; quand il est plein, la moins bien notée puis la plus ancienne part) et **24 ambiances**
(`creer_style`, `nom_ambiance`, voyages), et les 40 derniers bâtiments étudiés en voyage. Les numéros de conception ne sont jamais réutilisés. Un chantier de conception garde son numéro et
son programme : `inspecter_chantier` le recompile avec sa palette. Une conception se construit autant de fois qu'Archi
le veut, à des lieux et orientations différents.

### 5.6 Voyages (SPEC §12.6)
`voyager` puis `se_promener`, autant de fois qu'elle veut, puis `rentrer` (30 minutes au plus). Étudier un bâtiment :
le mod lit ses blocs (le plus haut de chaque colonne : le toit ; le pied : la base ; le reste : murs et accent), en fait
une ambiance (« Beauvallon 3 »), et son œil dit ce qui le rend beau. Les cinq dernières visites sont relues à chaque
conception.

### 5.7 Enceintes d'usine (`plans/usines.lua`, `outils/enceinte.lua`)
Inge finit une installation de deux machines au moins : il commande ses murs à Archi, d'office (`amebots_enceintes`).
Elle accepte (la voilà invitée dans son atelier), puis `batir_enceinte`. Modèles : `filature` (toit en quinconce),
`steampunk`, `centrale`, `verriere`, `manufacture`, `laboratoire`, `hangar`, ou `invention` : son propre programme, ramené
aux mesures de la halle. La graine (le lieu) fait varier toit, ouvrages et décors. Halle : deux blocs libres autour des
machines, trois au-dessus, portail de plain-pied. Un câble qui sort traverse le mur. Refus si un panneau solaire, un
détecteur de jour ou une flamme se trouve au milieu. La commande est finie avec les murs.

### 5.8 Routes et feux (`plans/routes.lua`, `outils/routes.lua` ; mod streets)
Aussi les rues de la ville. Des véhicules y roulent (règles de l'administratrice, 2026-12-24) : asphalte et marquages de
streets, axe et rives, jusque sur les dalles ; ses lampadaires à crosse, qui s'allument seuls la nuit ; **jamais de pente**.
Le niveau suit le terrain, d'un bloc tous les quatre au plus, par des dalles de plus en plus épaisses (1, 2, 4, 8, 12, 14,
15 seizièmes ; 4, 8, 12 quand la côte est raide) : aucune marche de plus d'un quart de bloc, trottoir compris. À plat autour
d'un carrefour, passages piétons compris. Une route qui en croise une autre s'y raccorde à sa hauteur : carrefour nu,
passages piétons, un poteau par angle, boîtiers digilines sous la chaussée, repère `carrefour:N`, et les feux sont
commandés à Inge (`poser_feux`, §6).

### 5.9 Aéroport (`plans/aeroport.lua`, `outils/aeroport.lua`)
D'un seul niveau, bâti étape par étape (chacune est un chantier). Deux tailles :
- `international` (224 × 184 blocs, 20 étapes, 69 000 blocs environ) : deux pistes parallèles de 224 blocs (15 de large,
  seuils, zones de toucher, balises, PAPI d'airutils, manche à air), un taxiway chacune ; trois terminaux différents (nef de
  verre, dents de scie, rotonde) avec leur jetée et leurs passerelles, reliés par des galeries ; tour de contrôle ;
  avenue, dépose-minute et parking ; côté nord, deux grands hangars (JU-52 : 29 d'ouverture), cinq hangars de deux PA
  (13 d'ouverture : un PA-28 fait 12 d'envergure), caserne ;
- `aerodrome` (128 × 76, 9 étapes) : une piste, un grand hangar, trois hangars de PA, une tour, une aérogare.
`proposer` cherche, à 320 blocs à la ronde, la place qui demande le moins de terre à remuer, et demande l'accord de la
Reine. Le premier `batir` ouvre le **terrassement à plusieurs** (`outils/terrassement.lua`) : Archi invite les bots
présents, chacun prend des parcelles (`pelleter`), la terre des bosses comble les creux, Archi remblaie où elle manque.
Terrain plat, `batir` fait ensuite une étape à la fois.

### 5.10 Cheffe de chantier (`charte.lua`, `outils/cheffe.lua`, SPEC §7.10)
Une **charte** par quartier : une ambiance d'Archi, un partage, une intention. Matériaux partagés : `abords` (clôtures,
lumières, chemins, haies, pied des murs), `toits` (les toits aussi), `complet` (murs, accents et poutres aussi). Sans
charte, le premier bâtiment d'un coin donne le ton de ses abords (rayon 64).
Appliquée par le Lua : bâtiments et enceintes d'Archi, pentes et dalles comprises ; clôtures de Sillon (s'il en a assez,
sinon le message dit laquelle prendre) ; ouvrages du Chef, en bois ou en pierre. Un aéroport garde sa propre ambiance.
Lue par tous : une ligne d'état dans le prompt, et l'œil note l'accord avec le quartier.

## 6. Inge — AmeBot-Inge1 (ingénieur)

Jalons J9 et J9c (techage), écrits dans `outils/machines.lua`. Partout, « sa machine » : posée par lui, d'après le registre de
`corps/machines.lua` (technic, mesecons et digilines ne notent pas de propriétaire).

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `poser_machine` | `machine` (catalogue), `lieu`, `orientation` | pose une machine de son sac, au sol, à la place libre la plus proche du lieu (3 blocs au plus) ; dit où | catalogue fermé ; plafond `amebots_max_machines_zone` ; pas à côté d'un circuit où elle se brancherait seule |
| `retirer_machine` | `lieu`, `fils` (oui/non) | vide puis reprend **sa** machine ; `fils` : aussi les câbles et fils qui en partent, s'ils sont à lui | registre des machines, sinon refus |
| `relier` | `liaison` (cable_lv, tube, fil_mesecons, fil_digiline ; techage : axe, cable_ta, tube_ta, tuyau_ta, commande), `de`, `a` | pose le chemin le plus court (≤ 48 blocs) entre deux de **ses** machines, ou jusqu'à une porte ; se raccorde à ses fils déjà là | dans sa zone ; matériaux dans le sac ; ne touche jamais un autre circuit ; ni machine, ni coffre, ni tronçon d'un autre, ni l'entrepôt |
| `configurer` | `lieu`, `canal`, `marche` (marche, arret) | règle le canal d'un écran, d'une horloge ou d'un capteur ; met en marche ou arrête une machine techage (vrais menus et clics du mod, avec le faux joueur) | sa machine ; canal : lettres, chiffres et tirets, 24 au plus |
| `programmer` | `lieu`, `modele`, `canal`, `canal_ecran`, `secondes` 2–600, `seuil` 1–14 | charge un programme luacontroller **depuis `modeles/luacontroller.lua`** | aucun code venant du modèle ; paramètres typés et bornés |
| `afficher` | `lieu`, `texte` ≤ 80 car. | texte sur un de ses écrans (60 signes visibles, sans accents : la police du mod n'en a pas) | texte nettoyé |
| `alimenter` | `lieu`, `objet`, `quantite`, `objet2`, `quantite2` | fait travailler sa machine et reprend le résultat (four à alliage, broyeur…) ; remplit un générateur ; recharge un outil électrique dans la boîte à batteries ; techage : charbon et seaux d'eau d'une machine à vapeur ou d'une centrale, qui chauffe puis démarre ; broyeur, tamis, four industriel ; usine d'électronique (`objet` = le produit voulu, ingrédients pris dans le sac) | sa machine ; vraies recettes de technic, vraie durée ; s'arrête et reprend tout si le courant manque 15 s |
| `installer_ascenseur` | `lieu` (devant la porte du bas), `etages` 2–8, `mur` (bloc plein de son sac), `hauteur` d'étage 4–6 (défaut 5), `cabine` (standard, dos_vitre, metal, metal_verre), `portes` (verre, acier), `orientation` (façade) | ascenseur celevator complet d'après `modeles/ascenseur.lua` : cabine, portes et boutons à chaque palier, treuil, variateur, contrôleur réglé, murs de la gaine là où il n'y en a pas ; rails et ruban s'il en a ; fini quand la cabine est montée tout en haut | 6 × 5 au sol, 6 blocs au-dessus du dernier palier ; toutes les cases contrôlées avant la première ; une machine au plafond de la zone ; ne se démonte que par l'administratrice (`/amebots annuler`) |
| `inspecter_machine` | `lieu` | ses machines à 16 blocs : position, état, courant, contenu | aucun bloc touché |
| `concevoir_installation` | `brief` ≤ 300 car. (but : « éclairer la base la nuit »), `lieu`, `filiere` (technic, techage : celles du serveur) | **appel de conception** : le modèle compose une installation ; compilée sur place, bilan d'énergie calculé ; renvoie l'id et ce qui manque | ≤ 12 éléments, ≤ 16 liaisons ; catalogue seulement ; plafond de machines ; pas de code |
| `construire_installation` | `installation` (id), `orientation` | pose et relie l'installation compilée, règle et programme ; repère `installation:<id>` | comme `poser_machine` et `relier` ; tout le matériel dans le sac avant la première pose |
| `poser_feux` | `carrefour` (numéro) | monte les quatre feux de streets d'un carrefour d'Archi (canaux a, b, c, d) et son contrôleur LTC-4000E, réglé en minuterie | feux et contrôleur dans son sac ; dans la zone de la route, où la commande d'Archi l'invite |

Catalogue (`plans/machines.lua` : rôle → nœud réel ; un rôle n'est proposé que si son nœud existe sur le serveur) :
- technic, basse tension : `generateur` (200 EU), `panneau_solaire`, `centrale_solaire`, `poste_commutation`,
  `batterie`, `four_electrique`, `broyeur`, `four_alliage`, `extracteur`, `compresseur`, `led` ; et
  `four_alliage_charbon`, sans électricité ;
- mesecons : `interrupteur`, `plaque_pression`, `detecteur_joueur`, `cellule_solaire`, `inverseur`, `porte_et`,
  `porte_ou`, `lampe`, `controleur` ;
- digilines : `ecran`, `horloge`, `capteur_lumiere` ; pipeworks : `coffre`, `injecteur` ; laptop : `ordinateur`.

Techage est une **filière à part** (`plans/techage.lua`) : ni les mêmes câbles, ni le même courant. Le modèle ne reçoit
que le catalogue de la filière demandée (`coffre` sert dans les deux) :
- premier âge : `meule` (neuf charbons de bois en vingt minutes, repris par `retirer_machine`), `haut_fourneau` (fer
  TA1, acier, bronze ; brûle vingt minutes ; `alimenter` avec du charbon de bois le rallume) ; il faut un briquet ;
- vapeur (TA2, l'axe) : `machine_vapeur` (+25 ku), `alternateur` ; électricité (TA3, TA4, `cable_ta`) :
  `centrale_charbon` (+80 ku), `champ_solaire` (15 ku au mieux, selon la chaleur du lieu), `accumulateur` ;
- ateliers `broyeur_ta2` à `_ta4`, `tamis_ta2` à `_ta4`, `electronique_ta2` à `_ta4`, `four_industriel` (électrique) ;
- objets : `pousseur_ta2` à `_ta4` (rien n'avance dans un tube sans pousseur) ; hydrogène : `electrolyseur`,
  `pompe_ta`, `reservoir_ta`, `pile_hydrogene` ;
- `lampe_ta`, `temoin_ta`, `bouton_ta`, `detecteur_joueur_ta`, `detecteur_lumiere_ta`, `ecran_ta` ; la liaison
  `commande` relie à distance, sans rien poser.

Une machine à vapeur, une centrale, un champ solaire et le four industriel sont des **assemblages** : leurs pièces
(11, 22, 16 et 2) se posent d'un seul tenant, à plat ; ils ne se démontent que par l'administratrice. La meule et le
haut fourneau, eux, se démontent (`retirer_machine`), une fois éteints.
**Exclu** : le réacteur nucléaire de technic (sa fusion produit du corium, exclu par l'administratrice) et tout ce qui
produit ou contient corium ou chernobylite ; et ce qui **change le monde de lui-même**, plus tard et sans repasser par
`garde.lua` : piston, bloc mobile, bloc de commande, déployeur, distributeur et casse-blocs de pipeworks, carrière,
constructeur, champ de force, moteurs de charpente, et la lampe LV de technic (elle remplit 147 cases de lumière
invisible). `garde.lua` refuse leur pose à tous les bots ; ils restent des ingrédients. De techage, exclus de même :
carrière, derrick et explorateur (donc le pétrole), contrôleurs de mouvement, de porte et de vol, `forceload`,
assécheur, écluse, treuil, réacteur chimique, laser, numériseur, téléporteurs, collisionneur et fusion (TA5) ; ce qui
prend du **code libre** (contrôleurs ICTA et Lua, blocs logiques à formule, terminaux). L'éolienne n'y est pas non
plus : elle veut 41 × 41 blocs d'océan.

Installation (sortie de l'appel `concevoir_installation`, SPEC §4.4) :
```json
{ "nom": "Éclairage du soir", "but": "allumer les lampes à la tombée de la nuit",
  "elements": [ { "id": "cellule", "machine": "cellule_solaire", "x": 0, "z": 0 },
                { "id": "non", "machine": "inverseur", "x": 4, "z": 0 },
                { "id": "lampe", "machine": "lampe", "x": 8, "z": 0 } ],
  "liaisons": [ { "de": "cellule", "a": "non", "type": "fil_mesecons" },
                { "de": "non", "a": "lampe", "type": "fil_mesecons" } ],
  "programmes": [ { "element": "ctrl", "modele": "bascule" } ],
  "reglages": [ { "element": "ecran", "canal": "accueil" } ] }
```
Machines, types de liaison et programmes en énumérations tirées du serveur ; positions relatives bornées (±12), `y`
seulement pour accrocher à un mur ou un plafond. Le compilateur (`installations.lua`, logique pure) décide des cases :
machines posées au sol, injecteur collé à son coffre, portes logiques tournées, poste de commutation ajouté, fils
tracés sans qu'un réseau en touche un autre. Il refuse avec une raison : courant insuffisant (dans technic, s'il en
manque, plus rien ne marche), machine oubliée, deux postes, lampe à moins de 4 blocs d'une cellule solaire (elle se
rallumerait), plafond de machines, pas de passage. Pour techage : les engrenages et les boîtes de jonction s'ajoutent
seuls (un tronçon n'a que deux bouts ; un axe veut un engrenage à chaque coude et tous les neuf blocs, chacun prend
1 ku), les machines se tournent dans le sens des tubes, et ce qui n'a pas pu démarrer est dit à la fin. Ce qui a été
fabriqué par `alimenter` avec des objets de l'entrepôt reste
« commun » (SPEC §10.6).

## 7. Le Chef — AmeBot-Cheminot1 (chef de gare)

Écrit au J10 (`outils/rail.lua`, `corps/voie.lua`, compilateur `lignes.lua`), avec le vrai modpack advtrains. Donnés
seulement si advtrains est là. `endroit` : `depart`, `arrivee`, `gare1`, `gare2` ; `pk` : rang du rail depuis le départ.

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `tracer_ligne` | `depart`, `arrivee` (lieux), `nom`, `vitesse` 4–10 (défaut 8), `gares` 0–2 en route, `trains` 1–2 (2 : avec une voie de croisement), `style` des ouvrages (pierre, bois) | essaie tous les tracés simples (droit, en S, en angle, en zigzag), garde le moins coûteux au vu du relief, avec ses rampes, ponts et tunnels ; ouvre son **couloir** (largeur 7) ; dit le matériel et ce qui manque ; repères `ligne:<n>:depart`, `ligne:<n>:arrivee`… ; une gare qui tomberait à la base ou chez un collègue se met au bord de la zone | aucun bloc touché ; chaque zone passe tous les contrôles ; ≤ `amebots_max_lignes` et `amebots_ligne_longueur_max` rails ; sans validation dans le territoire (Q14) |
| `poser_voie` | `ligne`, `de_pk`, `a_pk` (facultatifs : sinon la suite) | creuse, remblaie, pose tabliers, ballast, rails et piles, debout sur la voie déjà posée ; reprend où il s'était arrêté | dans le couloir ; ≤ 64 rails par appel ; tout le matériel d'abord ; jamais plus loin que la voie déjà posée ; vrai outil, vrai temps pour creuser |
| `poser_element` | `ligne`, `type` (heurtoir, quai, rail_atc, rail_luaatc, signal, passage_niveau), `endroit` ou `pk` | équipe une gare : l'emplacement et le sens sont calculés ; un rail ATC remplace le rail ordinaire ; un signal passe au vert ; une croix de passage à niveau, au pk voulu | voie d'un seul tenant ; aucun train n'arrive sur le rail remplacé |
| `retirer_element` | `ligne`, `type` (les mêmes, sauf quai ; ou `train`), `endroit`, `pk` | reprend **son** élément, et referme la voie ; `train` : le train au sac | à lui seulement ; pas un rail sous un train en service ; train vide de voyageurs et de marchandises |
| `mettre_en_service` | `ligne`, `locomotive`, `voiture` (objets de son sac), `voitures` 0–6 | un train à quai, au départ, à son nom ; il part dès que les deux bouts de la ligne savent l'arrêter | un train par ligne, deux avec une voie de croisement (le second attend que la gare soit libre), `amebots_max_trains` en tout ; voie à lui et libre ; pas plus long que le quai |
| `programmer_atc` | `ligne`, `endroit`, `commande` (≤ 60 car. ; vide : celle d'une gare ordinaire) | ce que fait le train qui **arrive** ; le train en attente part si tout est prêt | commande lue mot à mot : S, B, W, D (≤ 120), OL, OR, OC, R ; ni condition, ni couplage, ni expulsion ; au bout de la ligne, arrêt et demi-tour obligatoires ; portes à l'arrêt seulement, du côté du quai ; vitesse de la ligne au plus |
| `programmer_luaatc` | `ligne`, `endroit`, `modele` (terminus, passage), `annonce` ≤ 40 car., `attente` 3–120 s | programme un rail LuaATC **depuis `modeles/luaatc.lua`** : arrêt, annonce aux voyageurs, portes, départ | jamais de code libre ; annonce réduite à du texte et passée au filtre « jamais humain » ; privilège `atlatc` vérifié à l'usage |
| `inspecter_ligne` | `ligne` | voie d'un seul tenant ou pk où elle s'arrête, quais, arrêts, train (pk, vitesse, retenu), arrivées en gare | aucun bloc touché |

- **Faits du code** (advtrains 2.5, vérifiés dans le moteur le 2026-12-23) : seize directions, une courbe tourne d'un
  seizième de tour ; une rampe prend trois rails pour un bloc, dans les quatre directions franches seulement ; un train
  freine de 3 blocs par seconde chaque seconde (10 en urgence) ; un train roule même là où personne n'est, sa carte à lui
  (`ndb`) lui suffit. Un rail se pose un par un, le nœud du plan (`actions.poser_noeud`) : l'objet du mod choisirait la
  courbe d'après les rails voisins et les retoucherait, et pour un heurtoir ou un rail LuaATC il cherche un joueur
  **connecté** — pour un bot, il arrêterait le serveur.
- **Veille** : un train écrase ce qui est sur la voie (les bêtes toujours, un joueur au-dessus de 3 blocs/s). Toutes les
  0,5 s, le mod regarde devant ceux du Chef : quelqu'un, freinage d'urgence, puis il repart une fois la voie libre. Le Chef
  en pause, arrêté ou en quarantaine : ses trains s'arrêtent aussi. Rien de tout cela ne passe par le modèle.
- Démonter une ligne posée : par l'administratrice (`/amebots annuler_chantier` sur ses zones, ou `/amebots annuler`) ; le
  train rentre au sac, advtrains oublie les rails. Un tracé jamais posé est oublié quand un nouveau le remplace (au-delà d'`amebots_max_lignes`).
- **Gare perchée** : une gare peut se trouver jusqu'à deux blocs au-dessus du sol (la voie s'élève avant un pont). Le remblai
  descend alors en marches derrière chaque bout de la ligne, pour les voyageurs et pour le Chef ; elles comptent dans le
  matériel de `poser_voie`. Une gare **en route** perchée n'a pas de marches.
- **Deux trains** (`trains: 2`) : une voie de croisement au milieu de la ligne, entre deux aiguillages (sur un morceau droit
  et à peu près plat : la ligne fait une centaine de rails au moins). `poser_voie` la pose après la voie principale. Les
  aiguillages ne bougent jamais : à l'aller tout droit, au retour par la voie de croisement ; par le talon, un train
  d'advtrains passe toujours. Un tronçon (départ, chacune des deux voies, arrivée) ne porte qu'un train : la veille retient
  l'autre jusqu'à ce que la place soit libre, sans le modèle. Un aiguillage basculé par un passant est remis en place.
- Pas d'embranchement entre deux lignes : chaque ligne reste indépendante.

## 8. Pioche et Galène — AmeBot-Miner1, AmeBot-Miner2 (mineurs)

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `descendre` | `profondeur` (y visé), `type` (escalier_droit, colimacon), `direction` (facultatif : sinon la première qui reste dans la mine) | escalier d'une marche par bloc, 3 blocs de haut, 32 marches au plus par appel ; colimaçon : tourne toutes les 2 marches autour d'un pilier ; le chemin est gardé pour `remonter` | zone `mine` (tout l'escalier) ; jamais de puits sous les pieds |
| `creuser_galerie` | `direction` (nord, sud, est, ouest), `longueur` 1–32, `section` (1x2, 2x2, 2x3, 3x3 ; défaut 1x2) | galerie depuis les pieds du bot, du haut vers le bas de chaque tranche, une torche au sol tous les 8 blocs (si le sac en a) | zone `mine` ; vrai outil, vrai temps ; lave et eau bouchées avant ; `amebots_minage_heure` |
| `prospecter` | `rayon` 4–8 | minerais **visibles** (une face que son regard atteint en ligne droite, depuis sa place, sans traverser la roche) : nom en jeu, nombre, le plus proche et sa position ; plus les minerais que le générateur place à cette hauteur (`core.registered_ores`) | **aucune vision à travers la roche** |
| `extraire_filon` | `lieu` (un minerai visible) | mine le bloc, puis ses voisins du même minerai **à mesure qu'ils deviennent visibles** (64 blocs au plus) | zone `mine` ; jamais de bloc enfoui deviné |
| `eclairer` | — | jusqu'à 6 torches sur le sol, là où il fait sombre (lumière < 7) dans un rayon de 8, à 6 blocs au moins les unes des autres | torches en inventaire |
| `securiser` | — | bouche (pavé d'abord) la lave et l'eau qui touchent l'air dans un rayon de 4 ; signale le gravier et le sable suspendus au-dessus du vide | pierre en inventaire ; zone `mine` |
| `remonter` | — | retour à l'entrée par les marches de son escalier (`descendre`) | il faut être descendu par un escalier |
| `assembler_digtron` | `modele` (tunnelier_3x3, tunnelier_5x5), `orientation` | creuse la place devant le bot puis monte le tunnelier pièce par pièce, avec les composants de l'inventaire (liste de ce qui manque sinon) ; modèles dans `plans/digtron.lua` | zone `mine` ; face ≤ `amebots_digtron_section_max` (5 par défaut) ; un tunnelier par bot ; jamais de contrôleur automatique ; pas de 10×10 : un mineur ne vole pas, il ne peut pas poser des têtes à 10 blocs de haut |
| `forer_digtron` | `cycles` 1–32 | actionne le module de contrôle **cycle par cycle** (tunnel horizontal), en rechargeant le combustible depuis l'inventaire | chaque cycle : prédiction et contrôle de toutes les positions, personne devant, ni lave ni eau proche ; vérification après cycle par la sentinelle (SPEC §10.6–10.7) ; un seul Digtron en marche sur le serveur |
| `ranger_digtron` | — | vide le stockage et le combustible, puis démonte la machine pièce par pièce : tout revient dans le sac (pas de caisse Digtron) | sa machine seulement ; sac plein : la tâche s'arrête, la machine reste rangeable |

Chaque bloc est miné comme par un joueur (`corps/taches.lua`, étape « miner ») : le meilleur outil du sac (le plus
rapide, main nue comprise, usure comprise, `core.get_dig_params`) est tenu en main et s'use ; le bloc tombe au bout
du vrai temps de minage. Le moteur ne vérifie pas l'outil (`core.node_dig`) : le Corps le fait, et un outil trop
faible ne casse rien — la tâche s'arrête en nommant le plus modeste qui suffirait (« il te faut au moins Pioche en
pierre »). Lave ou eau sur place ou à côté : bouchées avec du pavé (ou un bloc de terrain plein) **avant** de
creuser ; rien pour boucher : la tâche s'arrête. Gravier ou sable au-dessus : il tombe dans le trou, le bot attend et
recreuse. Plafond `amebots_minage_heure` (1 500 blocs par heure et par bot). Les mineurs fabriquent et réparent leurs outils (`fabriquer`), et
fabriquent les composants de leur Digtron (le cœur demande du mese, les têtes de forage des diamants ; une tête en
acier existe pour les matériaux tendres).

## 9. Sillon — AmeBot-Fermier1 (fermier, éleveur)

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `cueillir` | `lieu`, `rayon` 4–16 (défaut 8), `quoi` (tout, graines, legumes, fleurs) | arrache les plantes les plus proches, 48 au plus : hautes herbes qui donnent des graines, légumes sauvages et champignons, fleurs, ou tout cela ; dit ce que le sac a gagné et ce qu'il peut semer ; rien tout près : va là où ça pousse, à 32 blocs au plus | jamais une plante posée par un collègue ou dans son emplacement ; jamais le sol, un arbre, ni une plante sur une terre labourée (la culture de quelqu'un) |
| `amenager_champ` | `lieu`, `largeur`, `profondeur` 3–16 | aplanit (2 blocs d'écart au plus), creuse les rigoles (une rangée d'eau pour 3 rangées de chaque côté), y verse un seau d'eau par rigole, laboure à la houe, pose l'épouvantail et la clôture **si le sac les a** ; renvoie le numéro du champ (repère `champ:<n>`) | houe et seau exigés ; terrain pris, en pente, dans la base, ou eau qui s'échapperait : **il prend tout seul le pré le plus proche** qui convient (40 blocs), sinon un champ plus petit, et dit où ; en ville, sur sa parcelle seulement ; eau d'un seau plein, sinon puisée à la source à l'air libre la plus proche (48 blocs) ; l'emplacement est noté |
| `semer` | `champ`, `culture` (graine ou légume, nom en jeu ou identifiant) | sème case par case (vraie pose), arrache les mauvaises herbes, relaboure une terre redevenue sèche | graines dans le sac ; pas les plantes à tuteur (haricot, raisin, cacao) |
| `recolter` | `champ` | récolte ce qui est mûr, replante aussitôt | son champ |
| `soigner` | `a` (bot) | porte à manger à un collègue blessé, avec ce que le sac contient, jusqu'à 20/20 | dans le territoire ; un mineur blessé au fond de sa mine se soigne au garde-manger en rentrant |
| `construire_enclos` | `lieu`, `largeur`, `profondeur` 5–16, `espece` | sur un enclos ou un champ à lui : refait la clôture avec celle du quartier (charte d'Archi), poteau par poteau, bêtes dedans ; ailleurs : **fait lui-même les clôtures et le portillon qui manquent avec le bois du sac**, prend la place demandée ou la plus proche qui convient (16 blocs, jamais la base), puis clôture et portillon (fermé : Sillon enjambe, les bêtes non), qui suivent le terrain (3 blocs d'écart au plus ; chaque poteau dépasse le sol de ses voisins) ; dit combien de bêtes sauvages sont dedans ; renvoie le numéro de l'enclos (repère `enclos:<n>`) | refus si une bête d'autrui est dans le pré, ou si rien ne convient autour (arbre, eau, construction, pente) ; pas assez de bois : il dit combien de troncs |
| `apprivoiser` | `espece` (vache, mouton, poule, lapin, phacochere), `rayon` 8–32 (défaut 16) | nourrit la bête **sauvage** adulte la plus proche jusqu'à l'apprivoiser (8 repas, 4 pour un lapin), deux par appel au plus ; les bêtes choisies l'attendent sur place, le temps de la tâche | dans ses zones, loin des humains ; jamais une bête qui a un maître, ni une bête apprivoisée sans maître connu ; plafonds du troupeau ; assez de nourriture dans le sac |
| `capturer` | `espece`, `enclos` | au lasso (`mobs:lasso`), sinon au filet (`mobs:net`) : quatre bêtes au plus à 16 blocs ; les sauvages sont nourries jusqu'à être siennes, puis prises dans le sac (chances et usure de mobs_redo) et lâchées au milieu de l'enclos ; une tâche coupée : elles restent dans le sac, l'appel suivant les lâche | jamais la bête d'un autre ni près d'un humain ; plafonds du troupeau ; la règle de `mobs:capture_mob` refaite par `corps/betes.lua` (elle exige un vrai joueur), le lâcher par le vrai `on_place` |
| `conduire` | `espece`, `enclos` | va chercher ses bêtes restées dehors (à 16 blocs, quatre au plus) ; chacune suit ses pas jusque dans l'enclos | ses bêtes seulement (`owner` = lui) ; elles sont relâchées si la tâche est coupée |
| `nourrir_betes` | `enclos`, `reproduire` (oui/non) | sans `reproduire` : un repas chacune, jamais celui qui leur ferait chercher un partenaire ; avec : deux couples au plus, nourris puis menés côte à côte, et les petits comptés | plafonds (SPEC §10.6) ; 5 minutes de repos entre deux petits ; **mobs_redo ne fait naître un petit que si un vrai joueur est dans les parages**, sauf les moutons : l'outil le dit et ne gaspille pas la nourriture |
| `recolter_betes` | `enclos`, `quoi` (lait, laine, oeufs) | trait au seau, tond aux ciseaux, ramasse œufs, plumes et laine tombés dans l'enclos | ses bêtes adultes ; seau vide, ciseaux de tonte dans le sac |
| `inspecter_ferme` | — | champs (mûrs, en croissance, libres), enclos (dernier compte des bêtes et des petits), garde-manger, blessés | aucun effet |

- **Vrais mécanismes, vérifiés dans les sources** : apprivoiser, traire et tondre appellent le vrai `on_rightclick`
  du mob avec le faux joueur tenant la nourriture, le seau ou les ciseaux ; `mobs:feed_tame` n'utilise que
  `get_player_name`, `get_wielded_item`, `set_wielded_item` et `get_player_control`
  (`../Awards/.audit_src/mobs/api.lua:4336`). Le petit hérite du propriétaire des parents (`api.lua:1394`).
- **Des enclos quoi qu'il arrive** (demande de l'administratrice : Sillon est « dégourdi »). Trois façons, dans
  cet ordre de sûreté ; la leçon de ce qui a marché va dans son carnet (bilan) :
  1. **Clôturer le pré** où paissent des bêtes sauvages, portillon fermé, puis les apprivoiser **dedans**. Ne dépend
     de rien d'incertain : un mob ne saute pas un nœud dont le nom contient « fence » ou « wall »
     (`mobs/api.lua:3136-3139`, `1007`).
  2. **`conduire`** une bête apprivoisée ailleurs : le Corps la déplace lui-même sur la trace de Sillon, car
     mobs_redo refuse la capture par un faux joueur (`is_player` exige un userdata, `api.lua:269`) et les bêtes ne
     suivent que les vrais joueurs. Vérifié dans le moteur au J7b (`make itest`, « les bêtes »).
  3. **Clôturer autour** d'une bête apprivoisée, là où elle est : `construire_enclos` accepte
     ses bêtes comme les sauvages.
- **Jamais** de `punch` sur une bête ; ni monnaie, ni boutique, ni animalerie : Sillon n'achète rien.
- Cuisine et fours : outils communs `fabriquer` et `cuire` (vraies recettes de farming : farine, pain…).

## 10. Treuil — AmeBot-Inge2 (ingénieur des télésièges)

Savoir tiré du **code** de chair_lift et de power_generators (le tutoriel du wiki est faux : SPEC §10.6, §11).
Privilèges par défaut, **sans vol** (Q24) : une action hors de portée échoue (« trop haut : tu ne voles pas ») ;
comment s'en sortir n'est écrit nulle part dans son prompt (SPEC §3.8).

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `etudier_trace` | `depart`, `arrivee` (lieux ; ≤ `amebots_telesiege_longueur_max`) | calcule la ligne : droite, ou tournant une fois à angle droit ; pylônes, dénivelé, hauteur du câble, arbres à couper, matériel et ce qui manque ; une station qui tomberait à la base ou chez un collègue se met au bord de la zone | aucun bloc touché |
| `tracer_telesiege` | `depart`, `arrivee`, `nom` | la même étude, puis ouvre les zones de la ligne et garde le plan ; repères `telesiege:<n>` (on y monte) et `telesiege:<n>:arrivee` | chaque zone passe tous les contrôles ; ≤ `amebots_max_telesieges` ; sans validation dans le territoire (Q24) |
| `construire_telesiege` | `telesiege` | coupe ce qui gêne, dresse les pylônes, raccorde roue et bouts de bras, tend le câble segment par segment par le vrai `on_place` du mod ; reprend où il s'était arrêté | tout le matériel d'abord ; chaque segment prédit et contrôlé avant, vérifié après ; ligne arrêtée et sans siège ; hors de portée : la tâche s'arrête et le dit |
| `motoriser` | `telesiege` | moteur électrique au sol derrière la roue (400 EU, ou 800 pour une longue ligne), renvois d'angle et arbre vertical ; **commande** le courant au bot qui sait relier (Inge) ; repère `telesiege:<n>:moteur` | machines plafonnées ; il ne se raccorde pas lui-même, sauf à la station d'une ville (§10.2) : rien n'est alors commandé à Inge |
| `piloter_telesiege` | `telesiege`, `operation` (marche, arret) | coup de poing sur le moteur ; attend que le câble file, ou qu'il s'arrête | marche : boucle fermée, courant suffisant, sinon le moteur est recoupé ; arrêt : attend que les passagers descendent |
| `poser_sieges` | `telesiege`, `nombre` 1–8 | le premier est un siège d'essai qui fait un tour complet, suivi case par case ; les autres suivent, répartis sur le tour ; puis il demande à un collègue d'y faire un tour : `commander(a, aide, travaux, lieu telesiege:<n>)`, que l'autre accepte et `livre` en s'asseyant | ligne en marche ; personne ne peut monter pendant l'essai ; essai interrompu : moteur coupé ; huit sièges au plus |
| `retirer_sieges` | `telesiege` | reprend ses sièges **vides** (coup de poing sur l'entité, seule exception) | ligne arrêtée ; seulement ceux qu'il a posés, reconnus un par un : celui d'un joueur reste |
| `entretenir` | `telesiege` | graisse roue, renvois et moteur, avec la graisse de son sac | ses machines seulement |
| `inspecter_telesiege` | `telesiege` | boucle fermée ou segment manquant, vitesse, courant reçu et demandé, graisse, sièges, passagers, chutes | aucun effet |

- **Faits du code**, vérifiés dans le moteur le 2026-12-23 : boucle de la roue à elle-même, moins de 1 000 segments
  (`chair_lift/functions.lua`, `find_limit`) ; le câble traverse roue et bouts de bras par les côtés ; une pente monte
  d'un bloc tous les **deux** blocs (pas 45°) et part toujours d'un bout de bras ; un virage est une pièce de coin posée
  depuis le bout de bras voisin ; un siège pend 2,3 blocs sous le câble (`chair_pos_offset`) ; vitesse = tours de la roue
  ÷ 120, plafonnée à 10 blocs/s ; énergie par l'arbre à l'**arrière** de la roue.
- **Moteurs**, mesurés : 200 EU cale sous le câble ; 400 EU tient une ligne de 64 blocs (3,8 blocs/s à sec, 8,5 graissée) ;
  800 EU, 4 blocs/s à sec. Le compilateur choisit d'après le frottement du câble. Le moteur **à combustion** n'est pas
  proposé : dans ce code, sa manivelle ne le lance pas, et lancé à 2 000 tours, graissé, il s'éteint en vingt secondes.
- Le modèle de langue ne dessine jamais le câble : `telesieges.lua` calcule chaque case d'après les tables de pose du mod
  (`_steel_rope_place`), et vérifie que la boucle se ferme avant la première pose.
- **Veille** : tant qu'une ligne tourne, un câble rompu ou un siège tombé coupe le moteur, sans passer par le modèle.
- Démonter une ligne bâtie : par l'administratrice (`/amebots annuler_chantier Treuil <zone>`), sièges rendus à Treuil. Un
  tracé jamais bâti est oublié quand un nouveau le remplace (au-delà d'`amebots_max_telesieges`).

### 10.2 Les équipements de la ville (décision de l'administratrice, 2026-12-24)

| Outil | Arguments | Effet | Garde-fous particuliers |
|---|---|---|---|
| `equiper_ville` | `equipement` (numéro ; sans lui : la liste) | proposé tant qu'une ville est en cours ou finie ; pose un équipement de la ville, de bout en bout, réglages et programme compris | tout le matériel d'abord ; parcelles concernées finies ; zone `equipement` ouverte le temps du travail, qui ne permet que les cases du plan et n'y creuse que du terrain naturel ; ville suspendue : refusé ; trois travaux manqués : l'équipement est laissé |

| Équipement | Où | Ce qui est posé | Mods |
|---|---|---|---|
| tableau | bord de la place, côté rue | borne de deux blocs, écran, contrôleur au sommet, horloge derrière ; modèle `accueil_ville` : « Bienvenue », le nom de la ville, l'heure | digilines, mesecons |
| feux | chaque vrai croisement (pas les T) | quatre feux et un contrôleur LTC-4000E en minuterie, sur les poteaux et boîtiers qu'Archi pose en pavant | streets, ltc4000e |
| portes | chaque marché, halle, entrepôt, tour, maison | une plaque de pression de chaque côté de chaque porte du rez-de-chaussée (4 au plus) | mesecons |
| tubes | de l'entrepôt au marché | coffre, injecteur, interrupteur au bord de la rue ; tubes dans la terre sous la chaussée (160 au plus) ; coffre au marché, servi par le dessous | pipeworks, mesecons |
| courant | autour du moteur, dans la zone de sa ligne | grands panneaux solaires, une ou deux batteries, poste de commutation, câbles (compilateur d'Inge, §6) | technic |

- La liste se déduit du plan de la ville (`plans/equipements.lua`), toujours dans le même ordre ; carnet : `v.equipements`.
  Un travail interrompu reprend aux mêmes cases. Une ville fondée avant le 2026-12-24 n'a pas les poteaux : pas de feux.
- **La nuit**, une batterie LV (40 000 EU) tient un moteur de 400 EU une centaine de secondes : le télésiège s'arrête peu
  après le coucher du soleil.
- Le nom de la ville entre dans le programme réduit à des lettres, chiffres, espaces et tirets, et cité ; `accueil_ville`
  n'est pas proposé au modèle.

## 11. Matrice des outils

| Outil | Archi | Inge | Chef | Pioche | Galène | Sillon | Treuil |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| communs (§4) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `terrasser` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `etudier_terrain`, `construire_plan`, `construire_formes`, `concevoir_batiment`, `construire_conception`, `creer_style`, `decorer`, `inspecter_chantier`, `demolir_chantier`, `concevoir_ville`, `paver` | ✓ | | | | | | |
| `pelleter` (terrain commun ouvert) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `retenir_avis`, `batir_enceinte`, `tracer_route`, `amenager_aeroport`, `voyager`, `se_promener`, `donner_le_ton`, `tour_de_chantier`, `diriger` | ✓ | | | | | | |
| `poser_feux` | | ✓ | | | | | |
| `se_fournir` | ✓ (`give`) | | | | | | |
| `donner` (§4.1) | ✗ (refus) | ✓ modérée | ✓ rare | ✓ rare | ✓ généreuse | ✓ généreuse | ✓ rare |
| `poser_machine`, `retirer_machine`, `relier`, `configurer`, `programmer`, `afficher`, `alimenter`, `installer_ascenseur`, `inspecter_machine`, `concevoir_installation`, `construire_installation` | | ✓ | | | | | |
| `tracer_ligne`, `poser_voie`, `poser_element`, `retirer_element`, `mettre_en_service`, `programmer_atc`, `programmer_luaatc`, `inspecter_ligne` | | | ✓ | | | | |
| `descendre`, `creuser_galerie`, `prospecter`, `extraire_filon`, `eclairer`, `securiser`, `remonter` | | | | ✓ | ✓ | | |
| `assembler_digtron`, `forer_digtron`, `ranger_digtron` | | | | ✓ | ✓ | | |
| `cueillir`, `amenager_champ`, `semer`, `recolter`, `soigner`, `construire_enclos`, `apprivoiser`, `capturer`, `conduire`, `nourrir_betes`, `recolter_betes`, `inspecter_ferme` | | | | | | ✓ | |
| `etudier_trace`, `tracer_telesiege`, `construire_telesiege`, `motoriser`, `piloter_telesiege`, `poser_sieges`, `retirer_sieges`, `entretenir`, `inspecter_telesiege`, `equiper_ville` | | | | | | | ✓ |

Aucun outil n'ouvre ni ne ferme de zone (administratrice, 2026-12-31) : le territoire est à tous (SPEC §12.2). Les
outils notent eux-mêmes l'emplacement de ce qu'ils bâtissent : chantier (Archi), atelier (Inge), mine (Pioche, Galène),
ferme (Sillon), couloir (le Chef), télésiège (Treuil). En ville, chacun travaille sur les parcelles prises avec `ville`.

Les privilèges (`give`, `fly`, `noclip`, advtrains) sont vérifiés **à l'usage** : un outil reste dans l'enum même si
l'admin révoque le privilège, et il est alors refusé avec la raison « privilège retiré par l'administratrice ».

## 12. Catalogue compact injecté dans le prompt (forme visée)

Une ligne par outil, ~60 caractères, exemple :
```
aller(cible) — te déplacer vers un repère, un bot ou « ici »
creuser_galerie(direction, longueur≤32, section) — galerie éclairée
commander(a, type, objet, quantite | travaux, lieu, raison) — demander à un autre bot
ville(operation voir|prendre|terminer|rendre, parcelle) — tes parcelles en ville
donner(joueur, objet, quantite) — offrir, selon ton caractère, un petit cadeau gagné par toi à un joueur proche
```
Généré depuis ce document (une seule source) ; taille vérifiée par les tests (3 100 octets au plus pour
un petit modèle, 3 700 pour un grand, depuis le J10b).
