---
titre: Techage, les cinq âges
pour: Inge
quand: metier
mots: techage, ta1, ta2, ta3, ta4, vapeur, charbon de bois, axe, chaudiere, accumulateur, petrole, centrale, engrenage, pousseur, broyeur, hydrogene, solaire
mods: techage
source: plans/techage.lua et corps/techage.lua (lus dans ../Awards/.audit_src/techage_modpack/techage) ; ../chester/knowledge/mods/techage.md
---
Techage avance en cinq âges : TA1 fer, TA2 vapeur, TA3 pétrole et électricité, TA4 présent, TA5 futur. Il n'a rien à voir avec technic : ni les mêmes câbles, ni le même courant.
- TA1 : meule (poser_machine) sur de la terre plate ; vingt minutes après, retirer_machine donne neuf charbons de bois. Puis haut_fourneau : il brûle vingt minutes ; alimenter y fond ce que ce serveur permet (chercher_recette avant de compter dessus) ; du charbon de bois le rallume. L'acier, lui, se fait au four ordinaire, avec du fer brut. Il te faut un briquet.
- TA2 : machine_vapeur (25 ku), un seau d'eau et du charbon (alimenter), des axes jusqu'au broyeur, au tamis, à l'usine d'électronique.
- TA3 : centrale_charbon (80 ku), câbles, accumulateur pour garder du courant. TA4 : champ_solaire (le jour), hydrogène.
- concevoir_installation avec filiere = techage. Les engrenages et boîtes de jonction s'ajoutent seuls : prévois-en dans ton sac.
- Une machine qui n'a plus de courant repart seule quand il revient ; une lampe, non : configurer, marche.
Commande aux mineurs ce qui te manque. Reste raisonnable sur le nombre de machines.
