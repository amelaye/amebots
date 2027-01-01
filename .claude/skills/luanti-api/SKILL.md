---
name: luanti-api
description: Aide-mémoire de l'API Lua de Luanti 5.15 utile à amebots — comptes et privilèges des bots, nom réservé (prejoin), entités pilotées, faux joueur fakelib, placer/creuser via les callbacks des mods, forceload et emerge, chemins et raycast, protection (core.is_protected, areas, protector, voies d'advtrains), advtrains (privilèges, pose de voie, trains, ATC), Digtron (cycles, protection), callbacks de surveillance pour la sentinelle, lag serveur, chat, HTTP, mod storage, globalstep. À utiliser avant d'écrire ou de relire du code Lua du mod, ou pour vérifier qu'une fonction existe et se comporte comme supposé.
---

# API Luanti pour amebots

## Règle d'or
Ne jamais supposer une API. Vérifier dans l'ordre :
1. Les sources : `.deps/games/minetest/` (minetest_game, `player_api`), `.deps/mods/<mod>/`, sinon
   `../Awards/.audit_src/<mod>/` (lecture seule) ; le moteur : `builtin/` de `.deps/luanti` (auth, chat, privilèges).
2. Le skill de chester, vérifié en 5.15.1 pour le chat, le HTTP, le registre et les traductions :
   `../chester/.claude/skills/luanti-api/SKILL.md`.
3. La documentation : https://github.com/luanti-org/luanti/blob/5.15.1/doc/lua_api.md
4. Le moteur lui-même : un contrôle dans `amebots_itest` (`make itest`).
Ce qui est marqué **(à vérifier)** ci-dessous ne doit pas être codé sans ce contrôle. En cas de doute persistant :
protéger l'appel (`if core.xxx then … end`) et noter dans `docs/PLAN.md`.

## Comptes, privilèges, nom réservé
- Auth : `core.get_auth_handler()` → `get_auth(name)`, `create_auth(name, password)`, `set_privileges(name, privs)`…
  Vérifié dans `builtin/game/auth.lua` (5.15.1) : `create_auth(name, hash)` attend le mot de passe **haché**
  (`core.get_password_hash(name, mdp)`) et donne les privilèges de `default_privs`. Mot de passe aléatoire, jamais
  stocké ni journalisé. **Interdit pendant le chargement** (y compris `register_on_mods_loaded`) : « Calling this
  function during script init is disallowed » → créer les comptes dans `core.after(0, …)` (constaté au J1).
- `core.set_player_privs` appelé par un mod déclenche `register_on_priv_grant(name, granter, priv)` avec
  `granter = nil` (`builtin/game/auth.lua:104`) ; `/grant` appelle **d'abord** `set_player_privs` (donc un
  callback sans auteur) **puis** les callbacks avec le nom de la personne (`chat.lua:267`) : juger au pas suivant.
  Un callback d'octroi doit **renvoyer true**, sinon les suivants (autres mods) ne sont pas appelés
  (`core.run_priv_callbacks`, `register.lua:482`).
- `SecureRandom()` (générateur sûr du système) pour les mots de passe des bots ; `PcgRandom` en repli.
- `core.get_spawn_level(x, z)` : altitude de terre ferme d'après le générateur de carte (nil sur l'eau), sans
  charger la carte (`/dev_terre`).
- **Mod HTTP** (`secure.http_mods`) : interdit d'écrire dans son propre dossier ; en dev le monde est dans le dépôt
  → aucun fichier écrit par amebots, mod storage à la place (constaté au J3).
- **Blocs actifs** : une entité qui entre dans un bloc inactif est gelée ou effacée (`static_save = false`) : garder
  chargé le bloc où elle arrive ; une téléportation charge d'abord la destination (constaté au J3).
- `on_step(self, dtime, moveresult)` : `moveresult.collisions[i].old_velocity` donne la vitesse d'impact (chute).
- Pose : `def.on_place(stack, faux_joueur, { type = "node", under = pos, above = pos })` (ou `core.item_place`) ;
  fouille : `def.on_dig(pos, node, faux_joueur)` (`core.node_dig` par défaut, qui vérifie lui-même la protection et
  donne le butin à l'inventaire du faux joueur). Tous deux appellent `register_on_placenode`/`on_dignode` avec le
  faux joueur (`builtin/game/item.lua`, vérifié au J3).
- `areas:canInteract(pos, nom)` : vrai dès qu'UNE zone à cette position est au nom du joueur (ou ouverte), même si
  une autre appartient à quelqu'un d'autre (`areas/api.lua:157`, vérifié au J3).
- Traducteur : `S("… @1 … @1")` est refusé (« Escape sequences … not in the correct order ») : `@1`, `@2`, dans
  l'ordre. Les raisons renvoyées contiennent des séquences de traduction : `core.get_translated_string` ou les
  retirer avant de les montrer au modèle.
- Sans compte, `check_player_privs` est faux pour tout privilège, même pour l'admin du réglage `name` : l'admin
  reçoit tous les privilèges `give_to_admin` **seulement si son compte existe** (`builtin/game/auth.lua`).
- Les commandes de chat sont exécutées par un callback `register_on_chat_message` du moteur
  (`builtin/game/chat.lua`) qui vérifie `privs` : un outil de test passe par ce callback, jamais par `def.func`.
- `core.player_exists(name)`, `core.get_player_privs(name)`, `core.set_player_privs(name, privs)`,
  `core.check_player_privs(name, { give = true })` → `bool, manquants` : fonctionnent **par nom**, sans joueur connecté.
- `default_privs` (réglage serveur) = privilèges « par défaut » d'un nouveau compte.
- `core.register_on_prejoinplayer(function(name, ip) return "raison" end)` : refuser la connexion. Refuser
  `name:lower():sub(1, 7) == "amebot-"`.
- Les noms de joueurs : `[a-zA-Z0-9_-]`, 20 caractères au plus ; `AmeBot-Cheminot1` (16) est valide.

## Entité du corps
- `core.register_entity("amebots:corps", { initial_properties = { visual = "mesh", mesh = "character.b3d",
  textures = {…}, collisionbox = {…}, physical = true, collide_with_objects = false, static_save = false,
  nametag = …, nametag_color = … }, on_step = function(self, dtime, moveresult) … end })`.
  Préférer **un seul globalstep** qui pilote tous les corps à un `on_step` par entité qui réfléchit.
- `obj:set_velocity`, `set_acceleration` (gravité `{y = -9.81}` en marche, 0 en vol), `set_yaw`, `move_to`,
  `set_properties{ physical = false }` (noclip), `set_animation({x=…, y=…}, vitesse)` avec les plages de
  `player_api` (lire `.deps/games/minetest/mods/player_api/` pour les valeurs exactes de character.b3d).
- `obj:set_armor_groups({ immortal = 1 })` : le moteur ne blesse ni ne supprime jamais le corps. Les points de vie
  sont un compteur du mod (SPEC §7.6) : `on_punch(self, puncher, …)` → joueur : aucun dégât (retourner `true`) ;
  mob : dégâts calculés. Chute, `damage_per_second` et noyade ne s'appliquent qu'aux joueurs (**à vérifier** dans
  `lua_api.md` 5.15) : le Corps les calcule (`moveresult` pour la chute, nœud aux pieds et à la tête).
- Une entité vit dans un bloc **actif** : sans joueur proche ni forceload, elle est gelée ou déchargée.

## Faux joueur (`fakelib`, sur le serveur)
- `fakelib.create_player({ name = bot, position = pos, direction = dir, inventory = inv, … })` — options exactes dans
  `../Awards/.audit_src/fakelib/API.md`. `fakelib.is_player(x)` vrai pour les vrais et les faux joueurs.
- `ObjectRef:is_player()` sur le faux joueur, et ce que testent les mods (`placer:is_player()`) **(à vérifier dans
  `fakelib/player.lua`)** : des mods refusent les faux joueurs, d'autres les acceptent.
- À recréer (ou mettre à jour) avec position, direction et objet en main **avant chaque action**.

## Placer, creuser, utiliser (toujours derrière `garde.lua`)
- Pose avec la logique du mod : `def.on_place(itemstack, fakeplayer, pointed_thing)` de l'objet
  (`core.registered_items[name]`) — écrit le propriétaire (`after_place_node`), oriente les rails, etc. Retour :
  itemstack restant (+ position parfois).
- Pose simple : `core.place_node(pos, node[, placer])` ; creuser : `core.dig_node(pos[, digger])`. Paramètres
  `placer`/`digger` **(à vérifier en 5.15.1)**. `core.set_node` contourne les callbacks : seulement pour la
  restauration du journal d'annulation.
- Temps de minage : `core.get_dig_params(groups, tool_capabilities[, wear])` → `diggable`, `time`, `wear`.
  Ce qui tombe : `core.get_node_drops(node, toolname)`.
- Menus de machines : `def.on_receive_fields(pos, formname, fields, fakeplayer)` — champs autorisés seulement.
- Meta : `core.get_meta(pos):get_string("owner")`, `get_inventory()`.

## Carte chargée
- `core.forceload_block(pos[, transient])` / `core.forceload_free_block(pos[, transient])` ; limite serveur
  `max_forceloaded_blocks` (défaut 16) : compter et borner. Transitoire = non sauvegardé au redémarrage.
- `core.emerge_area(pos1, pos2, callback)` : génère/charge, asynchrone. `core.load_area(pos1, pos2)` synchrone.
- `core.get_node_or_nil(pos)` (nil si non chargé) ; `core.get_node` renvoie `ignore` hors chargement.
- Lecture de volumes : `VoxelManip` (`core.get_voxel_manip(p1, p2)`, `get_data`) — **lecture seulement** dans amebots ;
  `core.find_nodes_in_area(p1, p2, noms)` (volume limité : borner à ~32³).

## Chemins et vision
- `core.find_path(pos1, pos2, searchdistance, max_jump, max_drop, algorithm)` → liste de positions ou nil.
  Coûteux : distance ≤ 64, résultat mis en cache, jamais à chaque pas.
- `core.raycast(pos1, pos2, objects, liquids)` : ligne de vue (vol, « minerai visible »).
- `core.line_of_sight(pos1, pos2)`.

## Protection
- `core.is_protected(pos, name)` : chaîne des mods ; **areas**, **protector** (qui surcharge `core.is_protected` et
  appelle `protector.can_dig(r, pos, digger, onlyowner, infolevel)`) et advtrains (voies : 1 bloc autour et 4 au-dessus
  d'une voie sont protégés pour qui n'a pas `track_builder`).
- `core.record_protection_violation` : ne pas l'appeler pour un bot (il déclencherait les effets de protector).
- **areas** (`../Awards/.audit_src/areas/`) : `areas:getAreasAtPos(pos)`, `areas:getAreasIntersectingArea(p1, p2)`,
  `areas:canInteract(pos, name)`, `areas:canInteractInArea(p1, p2, name, allow_open)`, `areas:add(owner, name, p1,
  p2, parent)` → id, `areas:remove(id, recurse)`, `areas:isAreaOwner(id, name)`, `areas:save()`.
  Effet d'une sous-zone au nom d'un autre bot sur `canInteract` **(à vérifier dans `api.lua`)**.
- **protector** : rayon `protector.radius` ; blocs de protection = nœuds à trouver par nom dans un rayon pour la marge.

## Advtrains (`../Awards/.audit_src/advtrains/`)
- Privilèges (vérifiés) : `train_operator`, `train_admin`, `track_builder`, `railway_operator` (advtrains/protection.lua),
  `interlocking` (advtrains_interlocking), `atlatc` (advtrains_luaautomation). Guide : `privilege_guide.txt`.
- Pose de voie orientée : `trackplacer` (`tp.place_track(pos, tpg, pname, yaw)` dans `advtrains/trackplacer.lua`) ou
  `on_place` de l'objet rail avec le faux joueur.
- Trains : `advtrains.create_wagon(wtype, owner)`, `advtrains.create_new_train_at(pos, connid, ioff, trainparts)`
  (lire `wagons.lua`, `trainlogic.lua` avant usage). Propriétaire et liste blanche par wagon.
- ATC : syntaxe dans `atc_command.txt` (`S<v|M>`, `B<v>`, `W`, `D<s>`, `R`, `OL`, `OR`, `OC`, `K`…).
- Règles du serveur : voie ≥ 2 blocs au-dessus de l'eau ; circuits accordés d'avance dans le territoire des AmeBots.
- Commandes de chat : `core.registered_chatcommands[nom]` permet de vérifier qu'une commande (`/stop`) n'existe pas
  déjà avant de l'enregistrer (un nouvel enregistrement remplacerait l'ancien — **à vérifier** dans `builtin/`).

## Digtron (`../Awards/.audit_src/digtron/`, dépend de `fakelib`)
- Cycles (dans `util_execute_cycle.lua`) : `digtron.execute_dig_cycle(pos, clicker)`, `digtron.execute_move_cycle`,
  `digtron.execute_downward_dig_cycle` ; ils renvoient `pos, status_text, return_code` (nouvelle position du module
  de contrôle). amebots n'utilise que `execute_dig_cycle`, avec le faux joueur du mineur comme `clicker`.
- Protection : la disposition (`class_layout.lua`) teste `minetest.is_protected(pos, clicker:get_player_name())` sauf
  privilège `protection_bypass` (que les bots n'ont jamais) → Digtron respecte les zones des humains au nom du bot.
- Taille max d'une machine : réglage `digtron` `size_limit` (1000 nœuds par défaut) ; la face ≤ 10×10 est imposée par
  amebots (règle du serveur), pas par Digtron.
- Digtron déplace ses nœuds par son propre code : ni `register_on_placenode` ni `register_on_dignode` ne le voient
  **(à vérifier)** → contrôle avant/après chaque cycle (skill `garde-fous`).

## Bêtes et cultures (Sillon) — vérifié dans `../Awards/.audit_src/mobs`, `mobs_animal`, `farming`
- Apprivoiser, traire, tondre : appeler le vrai `on_rightclick(self, faux_joueur)` du mob, l'objet voulu en main.
  `mobs:feed_tame` (`mobs/api.lua:4336`) n'utilise que `get_player_name`, `get_wielded_item`, `set_wielded_item`,
  `get_player_control` (fakelib les fournit) ; il met `owner` au nom du faux joueur **seulement si** `owner` est vide
  (`api.lua:4421`) — mais il nourrit aussi la bête d'autrui : vérifier `owner` **avant** l'appel.
- Capture (main, filet, lasso) par `mobs:capture_mob` : **impossible** avec fakelib (refaite par `corps/betes.lua`, outil `capturer`) — `is_player` de mobs exige un userdata
  (`api.lua:269`), le faux joueur est une table. Les bêtes ne suivent que les vrais joueurs → `conduire` déplace
  la bête du bot pas à pas (à valider au J7b).
- Reproduction : `horny` après assez de repas ; le petit naît avec `owner = self.owner` (`api.lua:1394`) ;
  `mob_active_limit` bloque naissances et œufs (`api.lua:1376`).
- Repas pour apprivoiser (audit `ch06_ch09.md`) : vache, mouton 8 ; poule 8 ; lapin 4 ; phacochère 8.
- farming (redo) : `farming.hoe_on_use(itemstack, user, pointed_thing, uses)` (`hoes.lua:48`),
  `farming.place_seed(itemstack, placer, pointed_thing, plantname)` (`init.lua:445`) : passer par eux (ou par le
  `on_place` de la graine) derrière `garde.lua`, jamais `set_node` ; terre humide = eau à 3 blocs.
- Enclos : un mob ne saute pas un nœud dont le nom contient « fence » ou « wall » (`api.lua:3136-3139`, `1007`) ;
  `order = "stand"` l'immobilise (`api.lua:369`). `mobs_spawn_protected` vaut true par défaut (`api.lua:75`) : les
  bêtes sauvages apparaissent aussi dans les zones protégées, sauf réglage contraire du serveur.
- Jamais de `punch` sur une bête ni sur aucune entité, sauf un `chair_lift:seat` vide de la ligne de Treuil (test
  statique).

## Anneaux (`../Awards/.audit_src/rings`, mod `goops_rings`, dépend de moreores et 3d_armor)
- Anneau porté = élément d'armure « ring » de 3d_armor (`armor:get_weared_armor_elements(user).ring`) : n'existe
  que pour un joueur connecté. Activation par `goops_rings:activation_ring` (`on_use`), effet de l'anneau porté.
- Effet vol (`effects.lua`) : `set_player_privs(fly = true)`, retiré à la fin ; durée `rings_dur` × 2^(niveau − 1),
  recharge `rings_cooldown`. La boucle REFRESH (`activation.lua`) **efface le profil d'un joueur non connecté sans
  désactiver l'effet** → ne jamais l'appeler avec un faux joueur (SPEC §3.8).
- Recette de l'anneau céleste (niveau 1, `items.lua` ring_recipe) : améthystes, pépites d'argent et d'or ; anneau
  d'activation : or, émeraude, saphir, rubis, améthyste, topaze. Les gemmes viennent des minerais de glooptest
  (ou de ceux que le mod enregistre lui-même sans glooptest).

## Télésièges (`../Awards/.audit_src/chair_lift`, `power_generators`) — le tutoriel du wiki est faux
- Câble : `on_place` de `chair_lift:steel_rope` (`steel_rope.lua:129-205`) : sur une extrémité de bras ou la roue,
  `set_node` de la variante « avec câble » ; sur un segment, nouveau segment selon la face cliquée
  (`appliances.is_connected_to`) et, pour roue et extrémités, la variante la plus proche du **placeur**
  (`nearest`) ; case cible `buildable_to`. **Aucun contrôle de protection** dans le mod, et `set_node` ne déclenche
  pas `on_placenode` : prédire et contrôler avant, vérifier après.
- Boucle : `chair_lift.measure_rope` / `find_powered_wheel` (`functions.lua`) suivent `_steel_rope.forward/backward`
  jusqu'à une roue (`lift_powered_wheel`), `find_limit = 1000`.
- Roue : appliance `power_generators_shaft_power`, arbre acier à l'arrière (`power_connect_sides = {"back"}`),
  marche/arrêt au coup de poing, graisse ; `lift_speed = min(max(L/Isum/120, 0), 10)` (`powered_wheel.lua`).
- Siège : `on_place` sur un nœud `lift_steel_rope` → `add_entity` 2,3 blocs dessous ; chute (`cause_fall`) si le
  nœud devant n'a pas `_steel_rope` (y compris `ignore`) ; `on_punch` d'un siège sans passager → objet rendu.
- Moteurs électriques power_generators : `LV_power` (Technic), `techage_electric_power`, réseau PG ; moteur à
  combustion + réservoir + boîte à démarreur. `minerland_fix_powerg` (serveur) n'ajoute que cinq recettes.

## Callbacks de surveillance (sentinelle)
- `core.register_on_placenode(function(pos, newnode, placer, oldnode, itemstack, pointed_thing) … end)` et
  `core.register_on_dignode(function(pos, oldnode, digger) … end)` : appelés par `core.item_place_node` /
  `core.node_dig` du builtin ; pour `core.place_node`/`core.dig_node` avec placer/digger et pour les `on_place` des
  mods qui posent autrement, **à vérifier** dans `builtin/game/item.lua` 5.15.1 et par un test d'intégration.
- `core.get_server_max_lag()` : lag max récent du serveur, pour la soupape de charge.

## Chat
- `core.register_on_chat_message(f(name, message))` : retourner `false` (le message reste public). **Ne voit pas**
  `core.chat_send_all` : la parole des bots passe par le bus interne d'amebots.
- `core.format_chat_message(name, message)` **(à vérifier)** pour imiter le format d'un joueur.
- `core.register_chatcommand("amebots", { privs = {}, func = function(name, param) … end })` : vérifier le statut
  (admin, confiance) **dans** la fonction (les droits ne sont pas des privilèges).

## HTTP vers Ollama
Même contrat que chester (`request_http_api` au chargement, `http.fetch` asynchrone, `res.succeeded/code/data/timeout`,
`core.parse_json` protégé). Entiers écrits à la main dans le JSON envoyé. `secure.http_mods = amebots`.

## Mod storage, temps, performance
- `core.get_mod_storage()` : état sérialisé (`core.serialize` / `core.deserialize` sur des données du mod seulement).
- Fichiers : écriture seulement sous `core.get_worldpath()` (journaux) ; lecture des fiches `bots/` via
  `core.get_modpath("amebots")`. Lire les fichiers d'un autre mod (chester) **(à vérifier : sécurité des mods)** —
  préférer l'API Lua de chester.
- Un seul `core.register_globalstep` avec accumulateur ; `core.after` pour différer ; `core.get_us_time()` monotone.
- Traductions côté serveur : au premier pas (`core.after(0)`), jamais dans `register_on_mods_loaded` (piège trouvé
  dans chester).
