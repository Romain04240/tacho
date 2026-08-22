# Écarts assumés par rapport à la spécification

Chaque écart est un choix, pas un oubli. Ils sont listés pour être discutés,
et le cas échéant annulés.

## 1. Schéma — résolution portée par une colonne (§6.2, §6.3)

La spec décrit des tables de repli 1 min / 5 min mais ne les déclare pas.
Les créer imposerait une `UNION` à chaque requête dès qu'une plage chevauche
deux résolutions, c'est-à-dire presque toujours. Une colonne `res` et une
colonne `span` dans `samples` donnent le même stockage, un repli en un seul
`INSERT … SELECT`, et des lectures triviales.

Les débits sont stockés en **octets cumulés** plutôt qu'en octets par seconde :
une somme se replie proprement, une moyenne de débits non. Le débit se dérive
par `bytes / span`.

## 2. Deux index supprimés (§6.2)

`idx_samples_ts` était redondant — `ts INTEGER PRIMARY KEY` est un alias de
rowid, déjà indexé. `idx_procsamp_ts` l'était aussi — la table est
`WITHOUT ROWID` avec la clé primaire `(ts, proc_id)`, donc déjà ordonnée par
`ts`. Les garder coûtait environ 20 % de taille de base pour rien.

## 3. Pas de scène SwiftUI `Window` (§8.1)

La spec demande une scène `Window`. Avec `LSUIElement`, l'ouverture depuis un
`NSMenu` n'a pas accès à `@Environment(\.openWindow)`, et la scène ne survit
pas à sa propre fermeture. La fenêtre est donc une `NSWindow` pilotée en
AppKit, ce qui donne exactement ce que le §8.1 demande — activation forcée
puis mise au premier plan — sans contorsion. L'intention est respectée :
une seule fenêtre, jamais dans le Dock, toujours retrouvable par le menu.

## 4. Tacho est une application ordinaire — `LSUIElement` abandonné

**Écart majeur par rapport au §8.1**, arrêté après trois tentatives ratées.

Le §8.1 demande `LSUIElement`, donc aucune icône dans le Dock. Conséquence non
prévue par la spécification : tant qu'une application est de type accessoire,
macOS traite ses fenêtres comme des palettes flottantes et les amène **sur le
bureau actif** — y compris par-dessus une application en plein écran. Il
n'existe aucune API publique pour assigner une fenêtre à un bureau donné.

Trois corrections ont échoué avant d'admettre la cause : fixer
`collectionBehavior`, puis mémoriser l'application précédente pour lui rendre le
premier plan, puis basculer la politique d'activation à l'ouverture de la
fenêtre. Aucune ne pouvait fonctionner, parce que le problème n'était pas dans
la fenêtre mais dans la nature de l'application.

Tacho est donc une application ordinaire, en permanence. Sa fenêtre appartient
au bureau où elle vit ; l'activer y fait basculer macOS, comme pour n'importe
quelle autre application. Le prix est une icône dans le Dock. En contrepartie,
l'inconvénient que le §8.1 signalait lui-même — « la fenêtre n'est pas
accessible via Cmd+Tab, beaucoup de gens s'y perdent » — disparaît, et
l'application a un vrai menu (Cmd+Q, Cmd+W, Cmd+M).

L'élément de barre de menus, lui, reste : c'est toujours par lui qu'on exporte
et qu'on envoie un rapport sans ouvrir la fenêtre.

Cmd+Q, désormais actif, passe par la même confirmation que le menu de la barre —
ce qui sert l'intention réelle du §8.2 : que la personne comprenne qu'elle
arrête l'enregistreur.

### Historique : bascule de politique d'activation (abandonnée)

Le §8.1 interdit explicitement toute bascule. Elle s'est révélée nécessaire.

Une application `.accessory` qu'on active ne fait pas basculer macOS vers son
propre bureau : sa fenêtre est posée sur le bureau **courant**. Si l'utilisateur
travaille dans une app en plein écran, la fenêtre de Tacho s'affiche par-dessus
— un comportement de palette flottante que le §8.1 ne demandait nulle part.

Le temps que la fenêtre est ouverte, Tacho est donc une application ordinaire :
elle a son bureau, on l'atteint par Cmd+Tab, elle passe derrière quand on la
quitte. Fenêtre fermée, elle redevient un élément de barre de menus et disparaît
du Dock. Cmd+Q, devenu actif, passe par la même confirmation que le menu — ce
qui sert l'intention réelle du §8.2.

Effet de bord favorable : l'inconvénient que le §8.1 signalait lui-même —
« la fenêtre n'est pas accessible via Cmd+Tab, beaucoup de gens s'y perdent » —
disparaît.

Deux garde-fous accompagnent la bascule :

- le retour en `.accessory` est différé d'un tour de boucle, sinon AppKit
  interprète la fermeture de la dernière fenêtre comme une demande d'arrêt ;
- `applicationShouldTerminate` refuse tout arrêt qui ne vient ni du menu ni
  d'une fenêtre ouverte — sauf extinction ou fermeture de session, qui ne se
  discutent pas.

## 5. `SMAppService.mainApp` et non `.agent` (§3)

`SMAppService.agent(plistName:)` sert à enregistrer un *autre* binaire livré
dans `Contents/Library/LaunchAgents/`. Pour enregistrer l'app elle-même au
démarrage, c'est `SMAppService.mainApp`.

## 6. Verrouillage de session (§4)

Ce n'est pas une notification `NSWorkspace` : `com.apple.screenIsLocked` passe
par le `DistributedNotificationCenter`. Veille et réveil, eux, sont bien sur
`NSWorkspace.shared.notificationCenter`.

## 7. Aire empilée monochrome (§7.2, §8.3)

Colorer les séries de contributeurs avec la rampe ferait apparaître de l'orange
dès qu'un processus domine, même sur une machine au repos — exactement ce que
le §7.2 cherche à éviter. La rampe reste à la frise, qui porte la charge
absolue ; la répartition par processus se lit en valeurs de gris ardoise.
Cinq bandes au maximum : au-delà, l'empilement ne renseigne plus sur rien.

## 8. Position sur la rampe explicite par état thermique (§7.2)

`rawValue / 3` plaçait `fair` à 0,33, encore dans le segment gris de la rampe :
la pastille « Tiède » était indiscernable de « Normal ». Les quatre états que
macOS rapporte produisent maintenant quatre couleurs distinctes
(0 · 0,66 · 0,86 · 1).

## 9. Budgets de performance révisés (§10)

Les cibles de la spec ne sont pas tenables telles quelles :

| Cible spec | Cible retenue | Raison |
|---|---|---|
| CPU < 0,5 % app + démon | < 0,5 % palier 1, < 2 % palier 2 | `powermetrics --samplers tasks` coûte 1 à 3 % par échantillon |
| Mémoire < 60 Mo | < 60 Mo fenêtre fermée, < 250 Mo ouverte | un processus SwiftUI démarre déjà autour de 50 Mo |
| Base < 50 Mo / 90 j | < 100 Mo / 90 j | les index ajoutent 30 à 40 % |

## 10. Le réseau par processus est masqué, pas dégradé (§13)

Le sélecteur de grandeur ne propose ni « Réseau » ni « Énergie » tant que la
donnée n'existe pas. Les proposer pour retomber sur un tri CPU serait mentir
sur la mesure.

## 11. Ajout : glossaire des processus

Hors spec. « WindowServer 4 % » ne dit rien à personne, et le §9.3 suppose
qu'un tiers puisse lire le rapport. Un clic sur une ligne du tableau explique
ce qu'est le processus, ce qui le fait monter, et qui l'a lancé.

## 12. Ajout : envoi du rapport par courriel

Demandé après coup. Accessible depuis la barre de menus sans ouvrir la fenêtre.
Tacho **prépare** le message — objet, texte d'accompagnement, PDF en pièce
jointe — et n'envoie rien : le destinataire et le départ restent à
l'utilisateur.


## 13. Ajout : identification locale des programmes

Hors spec, en réponse à « Tacho ne sait rien de ce programme ».

macOS conserve déjà localement, pour chaque binaire installé : son paquet, son
icône, sa version et **sa signature de code**. Cette dernière donne le nom légal
de l'éditeur tel qu'Apple l'a certifié — une source plus fiable qu'un annuaire
en ligne, vérifiable hors ligne, et impossible à usurper.

Tout est résolu à la demande, jamais pendant la collecte : lire une signature
coûte quelques millisecondes, ce qui serait rédhibitoire douze fois par minute
(§10) mais est sans conséquence à l'ouverture d'un panneau.

**Aucune requête réseau.** Interroger un service distant avec des noms de
processus reviendrait à publier la liste des logiciels installés sur la machine
— une empreinte identifiante — et détruirait l'argument de confiance sur lequel
repose tout le §11.

## 14. Ajout : disque interactif

Le disque de la barre latérale répond au survol : la position angulaire donne
l'instant, et le centre affiche l'heure, la charge et le contributeur principal.
Un clic isole la graduation visée. Le §7.1 décrivait un objet ; en faire une
surface de lecture ne coûte rien et évite qu'il ne soit qu'un logo.

## 15. Ajout : menu centré sous l'icône

`NSStatusItem` aligne son menu sur le bord gauche de l'icône. Le menu de Tacho
étant bien plus large, il partait en biais vers la droite. Il est donc présenté
manuellement, centré sous l'icône.


## 16. Correction : unité de `ri_user_time` (§4)

La spécification cite `ri_user_time` et `ri_system_time` sans préciser leur
unité. **Ce ne sont pas des nanosecondes** : ce sont des unités de *mach
absolute time*, dont la durée dépend de la machine. Sur Intel le rapport vaut 1
et la confusion passe inaperçue ; sur Apple Silicon il vaut 125/3, soit
41,67 ns par unité.

Lues comme des nanosecondes, toutes les consommations par processus étaient
divisées par 41,7. Les processus nommés tombaient sous le seuil de visibilité,
et la ligne de reste — calculée par différence avec la charge machine —
absorbait la quasi-totalité de la charge. Le tableau des responsables ne
désignait plus personne, et le menu de la barre affichait des listes de
« 0,0 % » sur une machine qui travaillait.

`ProcessSampler` applique désormais `mach_timebase_info`.

## 17. Deux lignes de reste au lieu d'une (§6.1)

Le §6.1 prévoit une seule ligne `__other__`. Deux sont nécessaires, parce
qu'elles ne disent pas la même chose :

- **`__other__`** — la queue réellement mesurée, au-delà du top 10.
- **`__unattributed__`** — la part de la charge que macOS ne rattache à aucun
  processus : temps noyau, interruptions, threads système.

Mesuré sur une machine de bureau au calme : 11,1 % de charge globale contre
3,9 % en sommant *tous* les processus mesurables. `top` annonce 13,2 % et la
somme des `%CPU` de `ps` donne 5,7 % — le même écart. Ce n'est donc pas un
défaut de mesure de Tacho, c'est une propriété de macOS.

Verser cette masse dans « autres processus » désignerait des coupables qui
n'existent pas, et ferait de la plus grosse ligne du tableau la plus fausse.

## 18. Deux unités, deux usages

- **En base et dans les agrégats** : pourcentages rapportés à la machine
  entière. La somme des contributeurs approche la charge globale, ce qui rend
  l'aire empilée lisible et permet de calculer les restes par différence.
- **À l'affichage par processus** : pourcentage d'un cœur, comme le Moniteur
  d'activité, `top` et `htop`. Sur dix cœurs, 1 % d'un cœur pèse 0,1 % de la
  machine et s'afficherait « 0,1 % » — autant dire zéro.

La **teinte**, elle, reste calculée sur la part de la machine : un processus
qui occupe quatre cœurs sur dix n'est pas « au maximum », il en prend 40 %.
Teinter sur un cœur mettait au rouge tout ce qui dépasse 100 %, ce qui arrive
constamment.


## 19. Ajout : garde-fous

Hors spec, mais rendu nécessaire par deux défauts qui ont atteint l'utilisateur
sans que rien ne proteste — l'erreur d'unité sur `ri_user_time`, qui produisait
des mesures fausses en silence, et une indexation croisée dans une vue SwiftUI,
qui a fait tomber l'application huit fois.

| Couche | Attrape |
|---|---|
| `Scripts/check.sh` (analyse statique) | l'indexation par variable dans les vues, les accès forcés, la lecture non convertie des temps CPU |
| `Sources/Core/Invariant.swift` | les valeurs impossibles, avant la base et avant l'écran |
| `CPUTimebase.verifyAtLaunch()` | une dérive du facteur de conversion, calibré contre le chronomètre |
| `Tests/` | 16 tests : justesse des mesures, robustesse, stockage |

Deux principes de conception :

- **Un invariant strict interrompt en debug, corrige en production.** Une
  mesure fausse qu'on corrige en silence pendant le développement est une
  mesure fausse qu'on livre ; mais un utilisateur n'a rien à faire d'un
  plantage parce qu'une API d'Apple a changé de comportement (§5, §14).
- **Les contrôles statistiques ne sont pas des invariants.** Comparer la charge
  machine à la somme des processus met en regard deux mesures prises à des
  instants différents : elles dérivent sans que rien ne soit cassé. Les traiter
  comme des invariants remplacerait un bug par un autre. Ils constatent et
  journalisent, ils n'interrompent jamais.

## 20. Correction : bordure de plage après repli

Les requêtes de série et de contributeurs testaient `ts >= from`. Après un
repli, une ligne d'une minute ou de cinq minutes peut commencer *avant* le début
de la plage demandée tout en la couvrant en partie : elle était exclue, et le
graphique perdait jusqu'à cinq minutes au bord. Le critère est devenu un
recouvrement : `ts + span > from`.

Défaut trouvé par le test « Le repli conserve les pics et la somme des octets ».


## 21. Palier 2 : `powermetrics` seul, sans `IOReport` (§5)

La spécification prévoit deux sources pour le palier 2 : `IOReport` — framework
privé — pour les watts, et `powermetrics --samplers tasks` pour l'énergie par
processus.

Le démon n'utilise que `powermetrics`, avec les échantillonneurs
`tasks,cpu_power,gpu_power` dans **une seule invocation continue**.

Raisons, dans l'ordre :

1. Le processus `powermetrics` tourne de toute façon, puisque le sampler
   `tasks` n'a pas d'équivalent. Lui ajouter deux échantillonneurs ne coûte
   rien.
2. `IOReport` est un framework privé aux canaux non documentés. Le §14 le
   classe lui-même comme le risque n° 1 du projet — « casse à une mise à jour
   de macOS ». Ne pas en dépendre supprime ce risque plutôt que de l'isoler.
3. Le §2 promet un logiciel libre et auditable. Deux fichiers lisibles pèsent
   plus, pour la confiance, qu'une couche de rétro-ingénierie même bien isolée.

Ce qu'on perd : `IOReport` peut être échantillonné plus finement que
`powermetrics`. Si une résolution de puissance inférieure à la seconde devient
nécessaire un jour, il pourra être ajouté à côté — l'architecture du §3 le
permet, puisque le démon est le seul à toucher ces sources.

## 22. Palier 2 : ce qui est vérifié et ce qui ne l'est pas

**Vérifié** — l'analyse du format `powermetrics` (8 tests : cumul par nom,
découpage sur l'octet nul, variantes de clés, unités, absence de donnée,
données corrompues), l'aller-retour du relevé par XPC, la forme de l'exigence
de signature, et l'intégration dans le paquet (`Contents/MacOS/tacho-helper` et
`Contents/Library/LaunchDaemons/`).

**Non vérifié de bout en bout** — l'installation réelle du démon. `SMAppService`
exige une application signée avec un Developer ID, et l'activation demande le
mot de passe de l'utilisateur puis une action dans les Réglages Système. Cela
ne peut être validé que sur une compilation signée, par la personne devant sa
machine. Le format exact que renvoie `powermetrics` sur cette machine reste donc
à confirmer au premier essai : les tests figent la structure documentée, pas la
sortie réelle.


## 23. Ajout : cinq grandeurs au-delà de la spécification

Toutes nullables, toutes en dégradation silencieuse.

| Grandeur | Source | Privilège | Pourquoi |
|---|---|---|---|
| Espace disque du volume de démarrage | `URLResourceValues` | aucun | **Prévu au §4 et resté non implémenté.** Un disque plein explique des ralentissements qu'aucune courbe de charge ne montre. |
| Qualité du lien Wi-Fi | CoreWLAN | aucun | Sépare « mon Mac rame » de « mon réseau rame ». Deux diagnostics opposés, indiscernables une heure après. |
| Ce qui empêche la veille | `IOPMCopyAssertionsByProcess` | aucun | Le cas le plus pur du §1 : au matin, l'assertion a disparu et il ne reste qu'une batterie vide. |
| Température de la puce | `IOHIDEventSystemClient` | aucun | Voir ci-dessous. |
| **Réseau par processus** | `nettop` | démon | **Lève la limite du §13.** |

### Le réseau par processus n'était pas hors de portée

Le §13 y renonçait parce que `NetworkStatistics` est un framework privé.
`nettop` est livré avec macOS, documenté par sa page de manuel, et donne la
même donnée — il fallait seulement un processus privilégié pour voir les
connexions des autres utilisateurs. Le démon du palier 2 en est un. La limite
tombe donc d'elle-même une fois le palier 2 livré, sans code fragile.

### La température : un écart au raisonnement qui a écarté `IOReport`

`IOHIDEventSystemClient` est une API privée. Je l'ai retenue alors que j'avais
écarté `IOReport` pour cette raison même. La différence tient en une phrase :
**les watts avaient une alternative publique, la température n'en a aucune.**

Or c'est la réponse la plus littérale à la question du §1 — « ma machine a
chauffé » — et la seule grandeur que l'utilisateur perçoit physiquement. C'est
aussi le déclencheur que `thermalState` aurait dû être : sur beaucoup de Mac
celui-ci ne quitte jamais `nominal` alors que la puce passe les 80 °C. La vue
Moments serait restée vide sans elle.

Les précautions du §5 s'appliquent intégralement : chargement dynamique par
`dlsym` — un symbole retiré par une mise à jour produit une absence de donnée,
pas un binaire qui ne se lance plus —, champ nullable, aucune dépendance
ailleurs dans l'app. Mesuré sur cette machine : 47 capteurs exposés, 44
exploitables ; seuls les `tdie` du SoC sont retenus, les autres — `tcal`
notamment, une référence d'étalonnage — affichent des valeurs plus élevées sans
décrire la chauffe.

## 24. Sélection : ce qui est exclu, plutôt que ce qui est retenu

La plage sélectionnée était teintée d'un voile clair, invisible sur une courbe
claire, et ne s'annulait que par une croix minuscule dans une pastille.

Désormais ce sont les périodes **exclues** qui sont assombries, avec deux
montants ambre aux bornes. L'annulation a trois gestes — Échap, double-clic
dans la frise, bouton « Tout afficher » nommé plutôt que symbolisé — plus un
quatrième dans la liste des moments, où recliquer sur le moment courant le
désélectionne.


## 25. Le tri du tableau interroge la base

Un clic sur un en-tête de colonne ne réordonne pas les quarante lignes déjà
rapatriées : il change la clause `ORDER BY` et relance la requête. Sans cela,
« trier par mémoire » aurait montré le plus gros consommateur de mémoire
*parmi ceux que le processeur avait sélectionnés* — un maximum sur un
sous-ensemble arbitraire, donc un chiffre faux.

Trois états par colonne : croissant, décroissant, retour à l'ordre naturel de
la grandeur affichée. Le troisième n'est pas un ornement — sans lui, on ne peut
plus revenir au classement par la grandeur sans changer de grandeur.

L'aire empilée fait l'objet d'une **requête distincte** : elle doit toujours
montrer les plus gros contributeurs de la grandeur affichée, même quand le
tableau est trié par nom. Et changer de grandeur relâche un tri devenu
étranger, plutôt que de laisser à l'écran un classement que rien n'explique.


## 26. Sept ajouts pour le scénario « client → technicien » (§9.3)

Le §9.3 décrit la scène : le client dit « mon Mac rame », le technicien arrive,
tout va bien. Ces ajouts servent tous ce scénario, et rien d'autre.

| Ajout | Pourquoi |
|---|---|
| **`app_launch` / `app_quit`** | Prévus au §6.2, jamais implémentés. Ce sont eux qui transforment une courbe en récit : « à 14 h 32 il a ouvert Photoshop, à 14 h 33 la mémoire a saturé ». |
| **Repère utilisateur** | Le chaînon manquant. Le client marque l'instant où ça rame, avec une note ; le technicien reçoit un instant nommé au lieu de 24 h à fouiller. |
| **Référence historique** | « 45 % de charge » ne dit rien tant qu'on ignore l'ordinaire. La médiane de la même heure sur quatorze jours donne « quatre fois plus que d'habitude ». |
| **Diagnostic** | Le rapport décrivait ; il conclut. Un technicien ne veut pas déduire la cause d'une courbe, il veut lire une hypothèse et la vérifier. |
| **Inventaire** | Modèle, système, temps allumé, santé de batterie, éléments de démarrage, incidents. Ce qu'un dépanneur demande en premier, et que le client ne sait pas trouver. |
| **Plantages et arrêts mémoire** | Comptés depuis `DiagnosticReports`. **Seuls les noms de fichiers sont lus, jamais leur contenu** : un rapport de plantage contient des adresses et parfois des fragments de données. |
| **Rapport chiffré** | Un rapport contient la liste des logiciels installés. L'anonymisation masque les noms ; le mot de passe décide de qui peut ouvrir. Deux questions différentes. |

### Ce qui n'a pas été fait, et pourquoi

**Les alertes.** Le §1 est catégorique : « Tacho regarde en arrière, il ne
surveille pas. » Une app qui notifie devient une app qu'on désactive.

**La comparaison entre machines** et la synchronisation iCloud. C'est un autre
produit, et cela détruirait l'argument de confiance payé au prix d'un démon
root.

### Une décision de conception : les Moments restent

La question s'est posée de remplacer les Moments par l'inventaire, au motif
qu'on sait sélectionner une plage au glissement. Les deux cohabitent, parce
qu'ils ne répondent pas à la même question : « quand est-ce arrivé » et « sur
quelle machine ». Et la raison d'être des Moments n'est pas de sélectionner une
plage — c'est d'en **trouver** une sans avoir à la chercher (§8.4 : « personne
ne veut faire défiler six heures de graphique »). Les repères posés par
l'utilisateur y figurent désormais en tête, ce qui renforce leur rôle plutôt
que de l'affaiblir.


## 27. Le rapport est paginé, plus découpé à l'emporte-pièce

Les vues étaient posées telles quelles sur des A4 : au-delà de la hauteur de
page, le contenu était **coupé sans que rien ne le signale**. Un tableau de
quarante contributeurs perdait la moitié de ses lignes — le pire défaut
possible pour un document de diagnostic.

`ReportLayout` calcule désormais la découpe **avant** que quoi que ce soit ne
soit dessiné : c'est la seule façon d'obtenir une numérotation juste et
d'ajouter autant de pages que le contenu en réclame. Dix pages ne sont pas un
problème ; une information manquante en est un.

Chaque page prend l'orientation qui lui convient :

| Page | Format | Pourquoi |
|---|---|---|
| Couverture | portrait | Titre, identité machine, tachygraphe et bande, puis la conclusion. |
| Chiffres, périodes, contexte, inventaire | portrait | Colonnes de texte et de valeurs. |
| Incident : graphique + contributeurs | paysage | Dix colonnes de chiffres. |
| Incident : suite des contributeurs | paysage | Autant de pages que nécessaire. |
| Ce qui s'est passé | **portrait** | C'est une colonne de texte : elle n'a rien à faire sur une page prévue pour dix colonnes. |
| Annexe | paysage, paginée | Idem. |

Deux corrections de fond au passage : la phrase d'ouverture annonçait « 3 points
méritent attention » puis n'en listait que deux — le premier ayant été consommé
par l'annonce — et le contexte de la période ne portait qu'une partie des
grandeurs mesurées.

## 28. Le marquage se fait en deux temps

Un repère ponctuel ne décrit pas un bug. Le marquage s'ouvre — on décrit ce
qu'on observe —, on laisse tourner, on le referme. La période est enregistrée
dans la table `incidents` du §6.2, restée inutilisée jusqu'ici.

## 29. L'historique passe à droite, replié par défaut

Les Moments vivaient dans la barre latérale et ne portaient que la plage
affichée. Leur intérêt est ailleurs : sur trente jours, ils disent « ça arrive
tous les lundis matin » au lieu de constater un incident isolé. Ils occupent
donc une colonne à droite, groupée par jour, chargée à la demande — c'est une
consultation occasionnelle, pas un tableau de bord permanent.

Les Moments de la plage courante restent dans la barre latérale : les deux
répondent à des questions différentes, « qu'est-ce qui s'est passé pendant ce
que je regarde » et « qu'est-ce qui s'est passé ce mois-ci ».


## 30. Une seule liste de moments, et une couleur propre au marquage

Les Moments figuraient à la fois dans la barre latérale et dans la colonne
d'historique — deux fois la même chose, dont l'une n'avait que la plage
affichée. Seule la colonne de droite subsiste, sur trente jours.

Le marquage a désormais **sa propre couleur, un vert franc**. Il partageait
l'ambre de la sélection, ce qui les rendait indiscernables sur la frise. Le
vert n'appartient ni à la rampe — qui possède le chaud et le gris — ni aux
séries de contributeurs — qui possèdent le froid. Une période marquée n'est pas
une période chargée : lui prêter l'orange de la rampe lui aurait donné une
gravité qu'elle n'a pas par elle-même.

Pendant un marquage, la frise se teinte de ce vert et une pastille rappelle
depuis quand il est ouvert — sans quoi on oublie de le refermer et la période
s'étire jusqu'au lendemain. Au survol d'une période marquée, la lecture affiche
la note écrite au moment des faits.

## 31. Les constats peuvent être marqués comme lus

Un plantage vieux de six jours reste signalé jusqu'à sortir de la fenêtre de
sept jours — juste, mais lassant quand on l'a déjà traité.

L'accusé de lecture range le **rappel**, pas le fait. Deux garde-fous :

1. L'acquittement porte sur une **empreinte** qui inclut ce qui rendrait le
   constat à nouveau digne d'attention — un plantage de plus, une batterie qui
   perd un point. L'empreinte change, le rappel revient.
2. **Le rapport exporté porte tous les constats, lus ou non.** Le technicien
   qui le reçoit ne les a pas lus, lui. Acquitter est un geste d'interface, pas
   une suppression de donnée.

Seuls les constats qui décrivent la machine — plantages, batterie — sont
acquittables. Ceux de la période disparaissent d'eux-mêmes dès qu'on change de
plage ; les acquitter n'aurait aucun sens.

## 32. Le rapport détaille les périodes marquées avant tout le reste

Le marquage existait dans l'application ; il n'arrivait pas dans le PDF. Le
rapport ne connaissait que les périodes **détectées** par `MomentDetector` —
c'est-à-dire les hypothèses de Tacho — et ignorait les bornes que l'utilisateur
avait lui-même posées.

C'est l'inverse de la hiérarchie du §9.3. « Mon Mac rame, mais quand on arrive
tout va bien » : une période marquée est un témoignage, une période détectée
est une conjecture. Le rapport ouvre donc sur les premières.

Chaque période marquée reçoit :

1. **Une page paysage** — charge, note écrite au moment des faits, processus
   responsables. Elle est relue à la résolution la plus fine disponible : sur
   dix minutes, les points de la vue d'ensemble seraient trop espacés.
2. **Une page portrait de relevé complet** — période, processeur, mémoire,
   stockage, réseau, énergie et chaleur. Tout ce que la base contient sur ces
   minutes-là, et non la seule charge.
3. Les pages de continuation nécessaires : contributeurs au-delà de dix,
   chronologie des événements.

Le **vert** les distingue partout d'une période détectée — liseré sur la bande
de couverture en première page, filet de titre, fond de courbe, intertitres du
relevé. Une grandeur absente de la base ne produit **aucune ligne** : un « — »
ferait croire à une mesure nulle, ce qui est un contresens sur un document de
diagnostic.

## 33. La machine est nommée comme elle est vendue, pas comme elle s'identifie

`hw.model` rend « Mac17,3 » : ni la gamme, ni la taille, ni le millésime. C'est
la première chose qu'un dépanneur demande et la première que le client ne sait
pas trouver.

Deux sources, dans cet ordre :

1. Le catalogue localisé d'Apple (`SIMachineAttributes.plist`), qui porte le
   millésime — « MacBook Pro 15 pouces avec écran Retina (mi-2015) ». Il n'est
   plus alimenté depuis les Mac à puce Apple.
2. L'arbre de périphériques (`IODeviceTree:/product`), qui porte le nom
   commercial actuel — « MacBook Air (13-inch, M5) ». Apple nomme désormais la
   gamme par génération de puce plutôt que par année : Tacho rapporte donc ce
   qu'Apple écrit, sans reconstituer un millésime que le système ne donne plus.

L'identifiant reste affiché — c'est lui qui commande une pièce détachée.

## 34. Les radios et l'écran entrent dans l'inventaire

Trois éléments décrivent la machine sans être mesurés dans le temps, et
expliquent des symptômes qu'aucune courbe ne montre :

- **Wi-Fi** : la norme *réellement en service* (`CWInterface.activePHYMode`),
  pas celle dont la carte est capable. Un Mac associé en Wi-Fi 4 sur une box
  Wi-Fi 6 explique à lui seul un « internet lent ». Nommée comme sur la box du
  client — « Wi-Fi 6 » — et non « 802.11ax ».
- **Bluetooth** : la puce, son micrologiciel et son transport. Aucune API
  publique ne donne la version du cœur Bluetooth ; Tacho ne l'invente pas. Un
  numéro fabriqué sur un document de diagnostic est pire qu'une ligne absente.
  Le relevé passe par `system_profiler`, qui met plusieurs secondes : il est
  fait **une fois**, en tâche de fond, borné dans le temps, et l'inventaire est
  relu quand il arrive. Le rapport, lui, l'attend ; la fenêtre, jamais.
- **Écran** : la définition **native** de la dalle, et entre parenthèses la
  définition logique quand elle diffère — c'est la mise à l'échelle qui coûte
  du GPU et adoucit le texte.

## 35. Une seule source pour les périodes marquées

Il y a deux façons de marquer, et elles n'étaient pas lues au même endroit :

- un **marquage en deux temps** — début, puis fin — enregistré comme incident ;
- un **repère ponctuel**, enregistré comme simple événement, qu'il faut
  entourer de cinq minutes pour qu'il ait une étendue.

Trois endroits les lisaient, chacun à sa façon : la frise, la colonne
d'historique et le rapport. Le rapport prenait les deux formes, la frise et
l'historique la première seulement — le PDF portait donc des périodes que
l'application ne montrait pas, puis la frise en montra une que l'historique
ignorait encore. Exactement le genre d'écart qui fait douter des trois.

Les trois passent désormais par `MomentDetector.marks(recorded:events:within:)`,
qui recadre sur la plage demandée et ne compte qu'une fois un repère posé à
l'ouverture d'un marquage. Un test compare explicitement les trois lectures sur
une même scène : elles doivent en trouver le même nombre.

## 36. Le panneau de gauche ne perd pas une ligne entre deux relevés

Le disque, le Wi-Fi et les verrous de veille ne sont relevés qu'un tick sur
douze — plusieurs minutes. Leur ligne apparaissait donc, puis disparaissait, et
l'inventaire posé en dessous sautait d'autant : le panneau bougeait sous la
souris.

Le modèle garde maintenant la **dernière valeur connue** de ces grandeurs. Une
ligne qui bouge est illisible, et une ligne qui disparaît laisse croire que la
mesure a cessé — alors que c'est seulement la cadence.

La puissance et la température ne sont **pas** figées : elles sont relevées à
chaque tick, et leur absence est un fait — palier 1, ou capteur muet — non un
creux de cadence. Figer une valeur qui n'a plus cours serait un mensonge, pas
une stabilisation.

Restait le défilement lui-même : l'inventaire glissait au moindre mouvement de
trackpad. Deux corrections. Les lignes Wi-Fi, Bluetooth et Écran sont
maintenant **courtes** — la forme complète, qui tenait sur deux ou trois
lignes, reste au survol et dans le rapport, où la place ne manque pas — de
sorte que la colonne tient en entier. Et le défilement n'opère plus que si le
contenu déborde vraiment (`scrollBounceBehavior(.basedOnSize)`) : un panneau
d'état qui bouge sous la souris est illisible, et rien ne justifie de le faire
rebondir quand il tient tout entier.

## 37. L'app parle français, anglais et espagnol

Le français reste la langue source : les clés du catalogue **sont** les phrases
françaises. C'est le choix qui rend le code lisible — `String(localized: "Mémoire
insuffisante")` se comprend sans aller chercher ce que vaut `alert.memory.title`
— et il n'a aucun coût : une langue non traduite retombe sur la clé, c'est-à-dire
sur du français correct plutôt que sur un identifiant technique.

Trois précautions valent d'être notées :

1. **Les chaînes ont été extraites par Xcode**, pas relevées à la main
   (`xcodebuild -exportLocalizations`). Un `grep` aurait manqué les
   interpolations de `Text("…\(valeur)…")`, que SwiftUI localise pourtant.
   Trois littéraux échappaient malgré tout à la traduction parce qu'ils étaient
   passés en `String` ordinaire et non en `LocalizedStringKey` — « 16 éléments »
   s'affichait en français dans une interface anglaise.
2. **Les unités d'octets ne sont plus écrites en dur.** « Go », « Mo », « ko »
   étaient des littéraux français, si bien que l'écran anglais mêlait
   « 18,83 GB » — venu du système — et « 1,1 Go » — venu de Tacho. Elles passent
   maintenant par `Measurement<UnitInformationStorage>`, comme le reste.
3. **Un test vérifie les espaces réservés**, dans les deux langues et pour les
   508 chaînes. Une phrase mal tournée se voit et se corrige ; un `%@` perdu en
   traduction fait lire à `String(format:)` un argument qui n'existe pas, dans
   une langue que personne dans l'équipe ne relit. Le test compare les types
   d'arguments, tolère leur réordonnancement — c'est l'intérêt des formes
   `%1$@` — et exige que les rangs forment une permutation complète.

## 38. La langue se change depuis l'app

macOS sait déjà régler la langue app par app, mais l'endroit est obscur —
Réglages Système › Langue et région › Apps. Le réglage est donc offert dans
Tacho, et il écrit exactement la même clé : `AppleLanguages` dans le domaine de
l'app. Les deux chemins restent cohérents, et « Langue du système » efface la
clé plutôt que d'y inscrire une langue.

La liste vient de `Bundle.main.localizations` : ajouter une langue au catalogue
la fait apparaître sans toucher au code, et une langue retirée disparaît au lieu
d'être proposée en vain. Chaque langue est nommée **dans sa propre langue** —
on ne cherche pas « Spanish » quand on lit l'espagnol.

Deux détails qui n'en sont pas :

- La lecture porte sur le domaine de l'app, jamais sur la valeur résolue :
  `UserDefaults.standard.array(forKey:)` remonte au domaine global, où macOS
  écrit toujours la langue du système. Le réglage aurait affiché « Français »
  sur une machine française qui n'a rien choisi — donc jamais « Langue du
  système ».
- La relance ne passe pas par `NSApp.terminate`, qui demanderait « arrêter
  l'enregistrement ? » alors qu'il s'agit de le reprendre une seconde plus
  tard, et que `applicationShouldTerminate` refuse un arrêt non demandé. Un
  petit veilleur attend la disparition du processus avant de rouvrir l'app :
  lancer la nouvelle instance d'abord laissait **deux** Tacho en mémoire, donc
  deux icônes dans la barre des menus, une par langue.

## 39. La Release se construit par un script, jamais à la main

La signature automatique choisit « Apple Development », avec laquelle
`SMAppService` refuse d'enregistrer le démon : « Codesigning failure loading
plist », code -67056. Seul un certificat **Developer ID Application** convient à
une app distribuée hors Mac App Store.

L'oubli ne se voit qu'au moment d'installer le composant, longtemps après la
compilation — et il s'est produit deux fois. `Scripts/release.sh` impose donc
l'identité, puis **vérifie** que l'app et le démon la portent bien et que le
plist du démon est en place, avant de proposer l'installation.

## 40. Une visite guidée, sur l'objet plutôt que dans un manuel

Tacho montre sept zones qui ne se ressemblent pas — un disque, une frise, une
aire empilée, un tableau, un inventaire, une colonne d'historique — et aucune
n'est évidente au premier regard. Une capture d'écran annotée dans un manuel que
personne n'ouvre ne règle rien : l'explication doit se donner **là où se trouve
la chose**.

D'où l'éclairage : tout s'assombrit sauf la zone dont on parle, une flèche la
désigne, le texte tient en trois phrases. On peut sortir à tout moment — un
tutoriel dont on ne peut pas sortir est une punition. La visite se lance au
premier démarrage seulement, et se rejoue depuis les réglages.

Trois décisions méritent d'être notées :

1. **Les rectangles ne sont écrits nulle part.** Chaque zone publie son `Anchor`
   par une préférence SwiftUI, et la superposition les relit. Une zone déplacée
   ou redimensionnée reste correctement désignée, sans coordonnées à maintenir
   en double — ce qu'aucune capture annotée ne peut promettre.
2. **Une zone absente se saute en silence** : la conclusion quand tout va bien,
   la colonne d'historique quand elle est repliée. Le compteur ne compte que les
   étapes réellement montrées — « 3 sur 9 » quand il n'y en a que huit serait
   faux. L'étape qui décrit l'historique ouvre la colonne, et la referme comme
   elle l'a trouvée.
3. **Le voile est un seul tracé en règle pair-impair** — le rectangle de la
   fenêtre moins celui de la zone. La première version composait un masque par
   `destinationOut` avec un décalage calculé depuis le centre : dès que le voile
   débordait de la géométrie, le trou se retrouvait plus haut que le cadre.
   Exprimer les deux rectangles dans le repère de l'ancre supprime le problème
   au lieu de le compenser.

## 41. Une version de développement dit pourquoi elle ne peut pas installer le composant

`SMAppService` refuse d'enregistrer un démon quand l'application n'est pas signée
par un certificat **Developer ID Application**, et rend -67056 — « Codesigning
failure loading plist ». Le message ne nomme pas la cause, et l'utilisateur vient
de saisir son mot de passe pour rien.

Tacho vérifie donc sa propre signature avant de proposer l'installation, avec
l'exigence même que le système appliquera (`anchor apple generic and certificate
leaf[field.1.2.840.113635.100.6.1.13]`). Une compilation de développement affiche
une phrase qui dit quoi faire au lieu d'un bouton qui ne peut pas aboutir.

## 42. Le palier se lit dans la fenêtre, pas seulement dans les réglages

Le palier 2 était une option qu'il fallait deviner : rien dans la fenêtre ne
disait qu'il existait, ni qu'on tournait sans lui. Les colonnes « Énergie »
vides avaient une explication et un remède, mais tous deux enterrés dans les
réglages — c'est-à-dire nulle part, pour qui ne fouille pas.

Une pastille d'une ligne, au-dessus du pied de page, dit donc en permanence ce
qui est mesuré. Elle **n'installe rien elle-même** : elle ouvre une fiche, et la
fiche mène à l'écran d'explication du §11 — « écran d'explication clair avant
toute demande ». Demander d'installer un composant qui tourne en root sans avoir
dit ce qu'il fait n'est pas un raccourci, c'est un abus de confiance.

Une ligne, et non trois : la barre latérale n'a pas de hauteur à donner. La
première version, en trois lignes, faisait déborder la colonne — donc redevenir
défilante, donc rebouger sous la souris, exactement le défaut corrigé au §36.

Deux conséquences ailleurs :

- **L'installation propose une relance.** La connexion privilégiée s'établit à
  l'ouverture de l'app : celle qui tourne n'a jamais vu le composant et resterait
  au palier 1 jusqu'au prochain lancement, en donnant l'impression que le mot de
  passe n'a servi à rien. La relance passe par le même veilleur que le changement
  de langue (§38).
- **L'ancre de la visite se pose sur la zone visible**, pas sur le contenu : un
  inventaire plus haut que son cadre débordait sur la pastille, et la visite
  éclairait une chose qu'elle ne décrivait pas.

Au passage, la légende du disque montrait « cliquez pour is… » : à deux cent
quatre-vingt-huit points de large, le conseil ne tient pas à côté de la plage.
Il la **remplace** au survol — la plage est de toute façon rappelée sur la frise.
