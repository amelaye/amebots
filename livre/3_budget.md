# Modèles et budget
## Qui les fait penser
- **Mammouth** : les sept, chacun avec son modèle. C'est la seule chose payante.
- **Groq** : secours gratuit d'Archi et de Pioche, si tu mets sa clé. Il ne sert qu'une fois leurs appels Mammouth du jour tous faits.
- **Ollama** : dernier secours de chacun, sur le serveur. Gratuit, lent, moins malin.

## Combien ça coûte
Environ **13 $ par mois** pour les sept, à 80 décisions par jour chacun. C'est une estimation, faite sur 21 vraies situations le 29 décembre 2026. Les grandes conceptions d'Archi coûtent un peu plus.
---
## Rester sous 20 € par mois
Chez Mammouth, dans les réglages de l'API : une **limite par mois**, et la **recharge automatique éteinte**.

Dans minetest.conf, la part de chaque bot et par jour. Moins, c'est moins cher :

    amebots_mammouth_appels_bot = 80

Et les minutes entre deux décisions, quand personne ne lui parle. Plus, c'est moins cher :

    amebots_mammouth_intervalle = 5
---
## Changer un modèle
Son caractère et sa mémoire restent : ils sont dans le mod, pas dans le modèle. Pour le Chef :

    amebots_mammouth_modele_le_chef = gpt-6-luna low

- Les noms : archi, inge, treuil, le_chef, pioche, galene, sillon. Un modèle différent pour chacun.
- **low** : il réfléchit un peu avant de répondre. **none** : pas du tout. Tous ne l'acceptent pas.
- **aucun** : pas de Mammouth pour lui.

Un réglage compte après un redémarrage.
---
## Ce qui part sur internet
La fiche du bot, ce qui se passe autour de lui, et ce que disent les bots, toi et les joueurs de confiance. Les pseudos sont remplacés avant l'envoi.

**Jamais** : les paroles d'un joueur ordinaire, une image, ou ta clé.

## Où est leur mémoire
Souvenirs, leçons, projets, amitiés, humeurs : tout est sur ton serveur, dans le monde. Changer de modèle, ou renvoyer un bot, n'efface rien.
