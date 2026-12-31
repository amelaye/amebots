# Installer les AmeBots
## Avant de commencer
Il faut trois choses : le dossier du mod, ta clé Mammouth, et l'accès aux fichiers du serveur. Toujours sur le **serveur de test** d'abord.

## I. Copier le mod
- Pose le dossier **amebots** dans le dossier **mods** du serveur, sous ce nom exact.
- Le mod **fakelib** doit y être aussi.
- Dans le fichier **world.mt** du monde :

    load_mod_fakelib = true
    load_mod_amebots = true
---
## II. Régler minetest.conf
- Le droit d'aller sur internet. Si la ligne existe déjà, ajoute amebots au bout, après une virgule :

    secure.http_mods = amebots

- Ta clé, et ceux que les bots écoutent :

    amebots_mammouth_cle = (ta clé)
    amebots_admins = amelaye
    amebots_joueurs_confiance = Luffy0805,tanavit,turrican,Eolink
    max_forceloaded_blocks = 32

**Jamais** amebots dans secure.trusted_mods.
---
## III. Leur territoire
Les premiers jours, un petit carré d'essai :

    amebots_territoire = -5216,6709,-5017,6908

Quand tout va bien, tout le territoire :

    amebots_territoire = -5637,6228,-4596,7389

Le mod le réserve aux bots : les joueurs n'y construisent plus.

## IV. Démarrer
Redémarre le serveur. Son journal doit dire « [amebots] chargé ». En jeu, regarde qui est là, puis invoque **un seul bot** :

    /amebots status
    /amebots invoquer Pioche
---
## V. Les laisser vivre
Il se fait seul ses outils, son four, son lit et l'entrepôt : tu n'as rien à faire. Regarde-le une soirée, puis appelle les autres :

    /amebots invoquer tous

## Si ça coince
- **Personne ne réfléchit** : vérifie la clé, les crédits chez Mammouth, et la ligne secure.http_mods.
- **Mammouth injoignable** : avec bind_address = 127.0.0.1, le serveur ne peut pas sortir sur internet.
- **Un bot en quarantaine** : /amebots incidents dit pourquoi, /amebots reprendre le relance. Pour de simples ratés, le redémarrage du serveur suffit.
---
## Le secours, si tu veux
Quand Mammouth ne répond plus, chaque bot peut passer à un petit modèle gratuit, dans Ollama, sur le serveur. En attendant, il refait de lui-même ce qui lui a déjà réussi : miner, récolter, couper du bois, ranger.

    ollama pull ministral-3:8b
    ollama pull qwen2.5:7b
    ollama pull qwen2.5:3b
    ollama pull llama3.2:3b
    ollama pull gemma3:4b
    ollama pull ministral-3:3b
    ollama pull qwen3:4b-instruct-2507-q4_K_M

## Tout arrêter
/amebots stop, puis dans minetest.conf :

    amebots_actif = false

Leurs constructions restent.
