# Désinstallation complète d'applications — conception

**Date** : 22 décembre 2026
**État** : validée et livrée

## 1. Intention

L'utilisateur veut retirer une application « sans laisser de trace » : l'app,
ses réglages, caches et données, et les services qu'elle a installés dans le
système, y compris quand l'app n'a pas de désinstalleur ou tourne encore.
C'est un outil général de ménage, dans la lignée des onglets Espace disque et
Explorateur.

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Lister les applications installées par l'utilisateur, avec leur taille.
- Pour une app choisie : trouver ses traces dans le compte et dans `/Library`,
  les montrer avec leur taille et une case à cocher, et tout mettre à la
  Corbeille en une action confirmée.
- Quitter l'app si elle tourne, de force si elle refuse.
- Dire après coup ce qui a été déplacé, ce qui a échoué, et quand un
  redémarrage est nécessaire.

**Non-objectifs**
- Les apps d'Apple, celles de `/System`, et Monitor Mac lui-même.
- Arrêter un service système déjà lancé (`launchctl bootout`) : il faudrait
  passer son nom dans une commande élevée, ce que la conception générale (§7)
  interdit. Le service s'arrête au redémarrage, que l'app propose.
- Les éléments d'ouverture gérés par macOS (Réglages › Ouverture), les reçus
  d'installation (`pkgutil`), les extensions noyau et système.
- Suppression définitive : tout passe par la Corbeille.

**Anti-objectifs**
- Déplacer une trace qui appartient à une autre app (correspondance trop large).
- Annoncer « désinstallée » alors qu'un élément a échoué ou qu'un service tourne
  encore.
- Construire une commande élevée à partir d'un chemin ou d'un nom trouvé sur le
  disque.

## 3. Approches

| | Portée | Choix |
|---|---|---|
| a | App + traces du compte ; services système seulement signalés | — |
| **b** ✅ | App + traces du compte + services et fichiers dans `/Library`, à la Corbeille avec authentification macOS ; redémarrage proposé | utilisateur |

Corbeille plutôt que suppression : choix concepteur, cohérent avec l'Explorateur ;
« sans trace » est atteint en vidant la Corbeille (ligne Corbeille de l'onglet
Espace disque).

## 4. Liste des applications

- Sources : `/Applications` et `~/Applications`, un niveau (plus les dossiers
  d'un niveau, comme `/Applications/Utilities`), paquets `.app` seulement.
- Pour chaque app : nom affiché, identifiant de bundle (`CFBundleIdentifier`),
  version, taille allouée (mesure de A), icône, et l'équipe de signature
  (Team ID) si lisible.
- Exclues : identifiant commençant par `com.apple.`, identifiant de Monitor Mac,
  app sans identifiant (affichée grisée, « identifiant illisible »).
- Tri par taille décroissante, champ de recherche sur le nom.
- La mesure des tailles se fait hors du fil principal, ligne par ligne.

## 5. Recherche des traces

Emplacements fixes, relatifs au compte (`~`) et au système (`/`) :

| Emplacement | Compte | Système |
|---|---|---|
| `Library/Application Support` | ✓ | ✓ |
| `Library/Caches` | ✓ | ✓ |
| `Library/Preferences` (plists) | ✓ | ✓ |
| `Library/Containers` | ✓ | — |
| `Library/Group Containers` | ✓ | — |
| `Library/Saved Application State` | ✓ | — |
| `Library/Logs` | ✓ | ✓ |
| `Library/HTTPStorages`, `Library/WebKit`, `Library/Cookies` | ✓ | — |
| `Library/LaunchAgents` | ✓ | ✓ |
| `Library/LaunchDaemons` | — | ✓ |
| `Library/PrivilegedHelperTools` | — | ✓ |

Seuls les éléments **directement** dans ces dossiers sont examinés (un niveau),
jamais en profondeur. Règles de correspondance, sur le nom de l'élément :

- **Sûre** : le nom est égal à l'identifiant, ou commence par
  `identifiant.` (ex. `com.x.app.plist`, `com.x.app.helper`,
  `com.x.app.savedState`) ; voir aussi `group.<identifiant>` (§9.7). Seules les
  traces **du compte** d'une app dont la signature est vérifiée (§9.8) sont
  cochées d'avance ; une trace sûre peut encore être décochée par les §9.1
  (identifiant imbriqué), §9.2 (autre copie) et §9.9 (identifiant inhabituel).
  Les traces système ne sont jamais cochées d'avance.
- **À vérifier (décochée)** :
  - le nom est égal au nom de l'app (ex. `Application Support/Slack`) ;
  - dans `Group Containers`, le nom commence par `TEAMID.` (conteneur partagé par
    les apps d'un même éditeur).
- Aucune autre correspondance (pas de sous-chaîne, pas de nom partiel).
- Un élément qui est un lien symbolique est listé comme lien (la Corbeille
  déplace le lien, pas sa cible).
- Un dossier système illisible est signalé (« /Library/… : accès refusé »), pas
  ignoré en silence.

Chaque trace : chemin, taille (même règles de mesure que A ; « ≥ » si partielle),
emplacement compte/système, sûre/à vérifier, et pour un `.plist` de
`LaunchAgents`/`LaunchDaemons` la mention « service ».

## 6. Désinstallation

1. Confirmation qui liste le nombre d'éléments cochés, leur taille totale, et
   dit : éléments système → mot de passe demandé par macOS ; services → actifs
   jusqu'au redémarrage ; tout va à la Corbeille.
2. Si l'app tourne (`NSRunningApplication` par identifiant) : demande de fermeture,
   attente bornée (10 s), puis arrêt forcé via `KillAction` (ses refus
   s'appliquent ; un refus arrête la désinstallation avec son message).
3. Mise à la Corbeille de l'app puis des traces cochées, selon le §9.3.
4. Un échec n'arrête pas les suivants. Bilan : « n éléments déplacés, m échecs »,
   liste des échecs avec leur raison, mention « redémarrez pour arrêter les
   services » si un `.plist` de service a été déplacé, et la phrase sur la
   Corbeille.
5. Juste avant chaque déplacement, le chemin est revérifié : il est toujours
   directement dans un des emplacements du §5 (ou est l'app choisie), n'a pas
   changé de nature (fichier/dossier/lien).

## 7. Interface

Quatrième onglet **Applications** : liste à gauche (icône, nom, version,
taille), détail à droite (traces groupées « Votre compte » / « Système »,
cases, tailles, bouton « Désinstaller… »). Bilan affiché à la place du bouton
après l'action. Une app désinstallée disparaît de la liste.

## 8. Contraintes

- Conventions du dépôt ; aucune commande élevée construite à partir de données
  du disque ; `PrivilegedRunner` n'est pas modifié.
- Racines (`/Applications`, `~`, `/`) injectables : aucun test ne lit le vrai
  `/Library`, ne déplace un vrai fichier ni n'arrête un vrai processus ; la
  Corbeille et l'arrêt passent par des protocoles injectés.
- Réutiliser la mesure de A et `KillAction`.

## 9. Décisions issues de la relecture

Toutes *appel du concepteur*.

### 9.1 Identifiants imbriqués

Une trace « sûre » pour `com.x.app` qui correspond aussi à l'identifiant **plus
long** d'une autre app installée (`com.x.app.pro`, `com.google.Chrome.canary`)
devient « à vérifier » (décochée), avec la mention « appartient peut-être à
<autre app> ». La recherche reçoit donc la liste de tous les identifiants
installés.

### 9.2 Plusieurs copies d'une même app

La liste regroupe par identifiant ; une ligne par copie (chemin affiché). Si une
autre copie reste installée après celle choisie, **toutes** les traces sont
décochées avec l'avertissement « une autre copie de cette app reste installée ;
ses réglages sont partagés ».

### 9.3 Mécanisme de Corbeille

- Éléments du compte : `FileManager.trashItem` (comme l'Explorateur), un par un.
- Éléments système (`/Library`, et l'app si elle n'appartient pas à
  l'utilisateur) : **un seul** appel au Finder par `osascript` non élevé, tous les
  chemins passés en **arguments** (`on run argv` … `tell application "Finder" to
  delete (every POSIX file of argv)`), jamais dans le texte du script. Le Finder
  demande le mot de passe une fois. Le texte du script est une constante.
- Conséquences : ajout de `NSAppleEventsUsageDescription` à l'Info.plist
  (`make_app.sh`) ; macOS demande l'autorisation de piloter le Finder la première
  fois, et à nouveau après chaque reconstruction (signature ad hoc, limite déjà
  documentée). Un refus de cette autorisation est un échec explicite du lot
  système, les éléments du compte restent traités.
- La revérification du §6.5 se fait juste avant l'appel groupé, sur chaque chemin.
- Le §6.3 (`NSWorkspace.recycle`) est remplacé par ce qui précède.

### 9.4 Vider la Corbeille ensuite

Les éléments système restent à `root` dans la Corbeille ; la ligne Corbeille de
l'onglet Espace disque ne peut pas les supprimer (échec partiel, déjà signalé
honnêtement par A). Le bilan de désinstallation le dit : « Pour les éléments
système, videz la Corbeille depuis le Finder : il demandera votre mot de passe. »

### 9.5 Processus de l'app

- On cherche tous les processus dont l'exécutable est **dans** le paquet `.app`
  (chemin via `proc_pidpath`), pas seulement l'app principale : helpers Electron,
  services XPC embarqués.
- L'app principale reçoit une demande de fermeture (`terminate`), attente bornée
  10 s ; ensuite tout processus restant est arrêté par `KillAction`, avec un
  `ProcessSample` lu comme le fait déjà l'échantillonneur (`ps` sur le PID).
- Si un processus refuse ou survit, la désinstallation s'arrête **avant** toute
  mise à la Corbeille, avec le message de `KillAction`.

### 9.6 Dossiers du compte illisibles

Un emplacement du compte refusé par macOS (Containers, Group Containers,
Cookies…) est signalé comme un emplacement système illisible, avec le bouton
« Accès complet au disque… » de l'onglet Espace disque.

### 9.7 `group.<identifiant>`

Dans `Group Containers`, un nom égal à `group.<identifiant>` ou commençant par
`group.<identifiant>.` est une correspondance **sûre**.

### 9.8 Signature

*Décision du 22 décembre, revues.*

- La signature n'est vérifiée que pour l'app choisie, avec
  `kSecCSDoNotValidateResources` (pas de relecture de tout le paquet).
- Elle est « vérifiée » si et seulement si : l'exigence `anchor apple generic`
  est satisfaite ; le Team ID est non vide ; la signature n'est pas ad hoc ;
  l'identifiant de signature est égal à l'identifiant de bundle.
- Signature non vérifiée : toute trace qui aurait été sûre devient « à
  vérifier », avec la raison « signature de l'app non vérifiée ». Rien n'est
  coché d'avance.
- Les traces système ne sont jamais cochées d'avance, signature vérifiée ou
  non. La confirmation liste les chemins système qui partiront.
- Risque résiduel : une app Developer ID peut se déclarer l'identifiant d'un
  autre éditeur. Le risque est limité aux traces du compte (les traces système
  ne sont jamais pré-cochées) et récupérable (tout va à la Corbeille).

### 9.9 Identifiants et noms Apple

*Décision du 22 décembre, revues.*

- Un identifiant de moins de 3 composantes, ou dont une composante sort de
  `[A-Za-z0-9-]`, est « inhabituel » : ses traces sont « à vérifier », avec la
  raison « identifiant inhabituel ».
- Un élément nommé `com.apple`, `com.apple.*` ou `group.com.apple.*` n'est
  jamais listé, sans tenir compte de la casse.
- L'inventaire des applications exclut les identifiants `com.apple` et
  `com.apple.*`, sans tenir compte de la casse.

### 9.10 Liens

*Décision du 22 décembre, revues.*

- Un `.app` qui est un lien symbolique n'est pas listé dans l'inventaire.
- Un lien symbolique système n'est jamais envoyé au Finder (on ne sait pas
  s'il le suit) : il est rapporté en échec, « lien système non déplacé — à
  retirer à la main ». Les liens du compte vont à la Corbeille (le lien, pas sa
  cible).
- Après le lot Finder, le sort de chaque élément est relu par `lstat` : seule
  une absence constatée compte comme déplacée, l'échec du lot pouvant être
  partiel.

### 9.11 Ordre

*Décision du 22 décembre, revues.*

- Aucune trace du compte n'est retirée tant que l'app reste installée.
- App qui n'appartient pas à l'utilisateur (elle part dans le lot Finder) : le
  lot système est envoyé **d'abord**, après revérification. Si l'app existe
  encore après le lot (`lstat` ; mot de passe annulé, refus…), aucune trace du
  compte n'est déplacée : chacune des traces cochées est un échec « non tentée :
  l'application est restée ». Si l'app est partie, les traces du compte suivent,
  une par une.
- App qui appartient à l'utilisateur : l'app par la Corbeille d'abord, puis les
  traces du compte, puis le lot système. Si l'app elle-même n'a pas pu être mise
  à la Corbeille (refus, ou changée depuis la recherche), aucune trace n'est
  déplacée, ni du compte ni du système : le Finder n'est pas appelé, aucun mot
  de passe n'est demandé, et chaque trace cochée est un échec « non tentée :
  l'application est restée ».
- Risque résiduel : la revérification a lieu juste avant l'appel au Finder,
  mais le Finder n'agit qu'après la saisie du mot de passe. Pendant cette
  fenêtre, un chemin peut encore changer ; le Finder déplace alors ce qu'il
  trouve. Ce risque est accepté : tout reste dans la Corbeille et le sort de
  chaque élément est relu ensuite (§9.10).

## 10. Laissé à l'implémenteur

Découpage en types, lecture de l'icône et du Team ID, mise en page.
