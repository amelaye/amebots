---
name: bot-tools
description: Ajouter, modifier ou retirer un outil des AmeBots (ce que le modèle peut demander au Corps) — contrat dans docs/OUTILS.md, validation des arguments, résolution des lieux, programme de tâche, passage obligatoire par les garde-fous, résultat renvoyé au modèle, catalogue compact du prompt, tests. À utiliser pour toute évolution du catalogue d'outils ou de son implémentation.
---

# Outils des bots

`docs/OUTILS.md` est la **source unique** : schéma (enum par bot), catalogue compact du prompt et validation Lua en
dérivent. On modifie d'abord le document, ensuite le code, puis les tests.

## Anatomie d'un outil (`outils/<famille>.lua`)
```lua
M.creuser_galerie = {
	roles = { "mineur" },                 -- métiers (fiche : metier:) ; la fiche liste aussi l'outil dans outils:
	privileges = nil,                     -- ex. { give = true } : vérifié À L'USAGE, pas à l'enum
	args = {                              -- validation déclarative, rien d'autre n'est accepté
		direction = { type = "enum", valeurs = { "nord", "sud", "est", "ouest" } },
		longueur = { type = "int", min = 1, max = 32 },
		section = { type = "enum", valeurs = { "1x2", "2x2", "2x3", "3x3" }, defaut = "2x3" },
	},
	duree = "tache",                      -- "instant" | "tache"
	resume = "galerie éclairée (direction, longueur≤32, section)", -- ligne du catalogue (~60 car.)
	executer = function(bot, args) … return { ok = true, resume = "commencé" } end,
}
```
(Forme indicative : à fixer au jalon J4 et à garder identique pour tous les outils.)

## Règles
1. **Arguments** : type, bornes, énumérations ; texte libre tronqué et nettoyé ; jamais utilisé comme identifiant de
   nœud, pattern, commande ou code. Les noms d'objets en clair passent par `savoir.resoudre(nom)` (registre réel,
   mods cachés exclus) ; échec → `ok = false, resume = "je ne connais pas « … »"`.
2. **Lieux** : `zones.resoudre(bot, lieu)` (repère → bot → relatif → coordonnée dans une zone du bot). Jamais un
   humain comme cible.
3. **Monde** : un outil ne modifie rien lui-même ; il produit un **programme d'étapes** que le Corps exécute, chaque
   étape passant par `garde.verifier`. Un outil « instant » ne modifie jamais le monde.
4. **Coût** : borner le travail synchrone (scan ≤ 32³, chemin ≤ 64, formes ≤ 30) ; le reste en étapes.
5. **Résultat** : `{ ok, resume, donnees? }` en français, court, utile au modèle pour sa prochaine décision (« refusé :
   zone protégée de quelqu'un d'autre — choisis un autre lieu de ta zone »). Pas d'identifiant technique inutile.
6. **Privilège** : vérifié avec `core.check_player_privs(bot, …)` au moment d'exécuter ; refus explicite si retiré.
7. **Rôles** : un outil absent de la fiche du bot n'est pas dans son enum ; s'il arrive quand même (réparation
   ratée), refus.

## Ajouter un outil (procédure)
1. L'écrire dans `docs/OUTILS.md` (section du métier + matrice §9) : arguments, effet, garde-fous, durée.
2. L'ajouter dans `outils:` de la ou des fiches concernées (agent `prompt-designer`) ; si besoin, une ligne de
   compétence qui explique quand s'en servir.
3. Implémenter la validation et le programme ; réutiliser `corps/actions.lua` (jamais d'accès direct au monde).
4. Tests : validation (bornes, types, valeurs refusées), programme produit (simulé), refus des garde-fous
   (non-violation), exécution réelle (itest) si l'outil touche le monde, taille du catalogue (bloc 4 ≤ 1 800 car.).
5. Scénario qui l'utilise avec le faux Ollama.

## Outils à risque (relecture `security-reviewer` obligatoire)
`se_fournir` (give), `configurer` (menus de machines), `programmer` / `programmer_luaatc` (modèles de code),
`programmer_atc`, `mettre_en_service` (trains), `demolir_chantier`, `noter_consigne`, tout outil qui ouvre un
inventaire.
