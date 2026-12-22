# Catalogue étendu et dossiers reconnus — conception (chantier C)

**Date** : 22 décembre 2026
**État** : validée et livrée
**Précèdent** : `2026-12-22-diagnostic-espace-disque-design.md` (A), `2026-12-22-explorateur-disque-design.md` (B)

## 1. Intention

A nettoie onze emplacements connus ; B montre tout le reste. Un relevé du
22 décembre 2026 sur cette machine trouve, hors du catalogue de A :

- des caches retéléchargés par leur outil : `~/.gradle`, `~/.cargo/registry`,
  `~/.pub-cache`, `~/.cocoapods`, `~/.bun/install/cache`, `~/go/pkg/mod`,
  `~/.cache/huggingface`, `~/Library/Developer/Xcode/iOS DeviceSupport` ;
- des données d'outil qui **ne sont pas** des caches : `~/.rustup`,
  `~/.nvm/versions`, `~/.ollama/models`, `~/.android`, `~/Library/Developer/Xcode/Archives` ;
- au moins 18 dossiers `node_modules` dans Bureau et Documents (4 niveaux de
  profondeur seulement).

L'utilisateur veut que ce relevé enrichisse l'outil de ménage, **les
emplacements étant choisis et vérifiés une fois par le concepteur** (choix a),
pas ajoutés librement depuis l'interface.

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Ajouter au catalogue de A des entrées fixes pour les caches du relevé (§4).
- Sortir `~/.cache/huggingface` de l'entrée « Autres caches d'outils », qui le
  vidait sans le dire, et en faire une entrée « à vérifier ».
- Dans l'explorateur (B), reconnaître les données d'outil sensibles et les
  `node_modules`, avec une explication (§5).
- Une vue « node_modules » dans l'explorateur : tous ceux trouvés, triés par
  taille, avec mise à la Corbeille un par un ou en une fois (§6).

**Non-objectifs**
- Aucun ajout d'emplacement par l'utilisateur (choix b écarté).
- Pas d'entrée de catalogue pour `~/.rustup`, `~/.nvm/versions`,
  `~/.ollama/models`, `~/.android`, `Xcode/Archives` : ce sont des installations
  ou des données, pas des caches ; l'explorateur les explique et indique comment
  les retirer (voir §8.3 pour ceux que B protège déjà).
- Pas de recherche de `node_modules` hors du dossier personnel.

**Anti-objectifs**
- Une suppression définitive (A) sur autre chose qu'un contenu retéléchargé
  automatiquement par son outil.
- Une entrée qui vide un dossier en lecture seule à moitié (cas du cache de
  modules Go) et annonce un succès.
- Un `node_modules` invisible dans la vue parce qu'il pèse moins que le seuil de
  100 Mo de l'explorateur.

## 3. Approches

| | Approche | Gain | Coût |
|---|---|---|---|
| **a** ✅ | Entrées fixes vérifiées par le concepteur + reconnaissance dans l'explorateur | sûr, revu une fois | ne couvre que ce qui a été relevé |
| b | Bouton « Ajouter à Espace disque » sur tout dossier, entrées persistées | souple | une erreur de clic devient une suppression définitive répétée |
| c | a puis b | les deux | idem b |

Choix de l'utilisateur : **a**.

## 4. Nouvelles entrées du catalogue (A)

| id | racines | action | risque | outil |
|---|---|---|---|---|
| `gradle` | `.gradle/caches`, `.gradle/wrapper/dists` | supprimer le contenu | sûr | — |
| `cargo` | `.cargo/registry`, `.cargo/git` | supprimer le contenu | sûr | — |
| `pubCache` | `.pub-cache/hosted`, `.pub-cache/git` | supprimer le contenu | sûr | — |
| `cocoapods` | `.cocoapods/repos` | supprimer le contenu | à vérifier | — |
| `bun` | `.bun/install/cache` | supprimer le contenu | sûr | — |
| `goModules` | `go/pkg/mod` | outil : `go clean -modcache` | sûr | `go` |
| `huggingface` | `.cache/huggingface/hub`, `.cache/huggingface/datasets`, `.cache/huggingface/xet` | supprimer le contenu | à vérifier | — |
| `deviceSupport` | `Library/Developer/Xcode/iOS DeviceSupport` | supprimer le contenu | sûr | — |

- `cachesOutils` (`~/.cache`) exclut désormais aussi `.cache/huggingface`.
- Explications (une phrase « ce que c'est », une « ce que ça coûte ») :
  - Gradle : dépendances et distributions Gradle retéléchargées à la prochaine compilation.
  - Cargo : sources et archives de crates, retéléchargées au prochain `cargo build`.
  - Pub : paquets Dart/Flutter, retéléchargés au prochain `pub get`.
  - CocoaPods : copie locale des spécifications de pods ; la prochaine
    `pod install` la recrée, plus lentement.
  - Bun : paquets téléchargés par Bun, retéléchargés au prochain `bun install`.
  - Go : modules Go téléchargés ; le cache est en lecture seule, d'où la commande
    officielle ; retéléchargés à la prochaine compilation.
  - Hugging Face : modèles et jeux de données téléchargés par les bibliothèques
    Hugging Face ; souvent plusieurs Go, retéléchargés au prochain usage.
  - DeviceSupport : symboles copiés depuis vos iPhone/iPad ; Xcode les recopie à
    la prochaine connexion de l'appareil.
- Commande Go : `go clean -modcache`, constante, sans coquille, comme les autres
  outils ; ajout de `/usr/local/go/bin` aux répertoires candidats. Délais :
  300 s / 330 s.
- Les entrées suivent toutes les règles de A (absente → non proposée, mesure
  avant/après, rien à 0 sans mesure).

## 5. Reconnaissance dans l'explorateur (B)

Un nœud dont le chemin correspond à une **règle de reconnaissance** porte une
étiquette et une explication sous sa ligne ; la politique d'actions ne change
pas (la Corbeille reste permise ou non selon les règles de B).

| Règle | Étiquette | Explication |
|---|---|---|
| `~/.rustup` | Installations Rust | Versions de Rust installées ; à retirer avec `rustup toolchain uninstall`. |
| `~/.nvm/versions` | Versions de Node | Versions de Node installées par nvm ; à retirer avec `nvm uninstall`. |
| `~/.ollama/models` | Modèles Ollama | Modèles téléchargés ; à retirer avec `ollama rm`. |
| `~/.android` | Données Android | Émulateurs et réglages d'Android Studio ; à gérer depuis son gestionnaire d'appareils. |
| `~/Library/Developer/Xcode/Archives` | Archives Xcode | Versions publiées de vos apps ; utiles pour lire les rapports de plantage. |
| tout dossier nommé `node_modules` | Dépendances npm | Retéléchargées par `npm install` (ou yarn, pnpm, bun). |
| une racine du catalogue | Géré dans Espace disque | (inchangé, B §8.1) |

Les cinq premières règles sont des chemins exacts relatifs à la racine ; la
dernière porte sur le nom du dossier, sous les mêmes réserves que le relevé (§8.1) :
pas d'étiquette sous un élément caché de premier niveau, sous `~/Library`, dans un
paquet ni hors de la racine.

## 6. Vue « node_modules »

- Pendant le parcours de B, tout dossier nommé `node_modules` est relevé (chemin,
  taille) **quelle que soit sa taille**, et le parcours ne descend pas dans un
  `node_modules` imbriqué dans un autre (le parent seul est relevé ; sa taille
  inclut tout). Les `node_modules` d'un paquet (`.app`) ne sont pas relevés.
- Accès : un bouton « node_modules (n) — X » dans l'en-tête de l'explorateur, actif
  quand l'analyse est terminée ou arrêtée et que n > 0.
- La vue liste chaque `node_modules` avec le chemin de son projet relatif à la
  racine (`Desktop/projet-x`), sa taille, « Afficher » et « Mettre à la Corbeille ».
- « Tout mettre à la Corbeille » : une confirmation qui annonce le nombre et la
  taille totale ; envoi un par un ; un échec n'arrête pas les suivants ; résumé
  final « n déplacés, m échecs » et la phrase sur la Corbeille.
- Après chaque mise à la Corbeille, l'arbre de B est mis à jour comme pour une
  action de B (taille soustraite des ancêtres si le nœud y figure) et la ligne
  quitte la vue.
- Les `node_modules` sous un élément protégé par B restent listés et jetables :
  ce sont des dépendances, pas l'élément protégé lui-même. Seuls ceux hors racine
  ou passant par un lien sont refusés (mêmes contrôles que `jeter` de B).

## 7. Contraintes

- Mêmes conventions que A et B. Aucun test ne lance de vrai outil, ne parcourt le
  vrai dossier personnel ou n'utilise la vraie Corbeille.
- Le relevé des `node_modules` ne doit pas casser la borne mémoire de B : une
  liste plate (chemin + taille), une entrée par `node_modules` de premier rang.

## 8. Décisions issues de la relecture

Toutes *appel du concepteur*.

### 8.1 Quels `node_modules` sont relevés

Seulement des dépendances de projet. Ne sont **pas** relevés les `node_modules`
situés sous un élément caché de premier niveau (`~/.nvm`, `~/.vscode`, `~/.npm`,
`~/.cursor`…), sous `~/Library`, ou dans un paquet : ce sont des outils installés
(npm global, extensions d'éditeur), les jeter les casserait. Le texte de la vue le dit.

### 8.2 Petits `node_modules` et arbre de B

Chaque entrée relevée garde l'id de son **ancêtre conservé le plus proche** dans
l'arbre de B. Après une mise à la Corbeille, la taille est soustraite de cet
ancêtre et de tous les siens, et de sa ligne « Autres éléments » (taille, et
nombre − 1) si le `node_modules` y était fondu. L'arbre reste juste sans nouveau
parcours.

### 8.3 `~/.rustup` et `~/.android` restent protégés

Ce sont des éléments cachés de premier niveau : B les protège, la Corbeille n'y
est pas offerte. C n'ajoute pas d'exception ; l'explication de la ligne indique la
commande ou l'outil de retrait (`rustup toolchain uninstall`, gestionnaire
d'appareils d'Android Studio). `~/.nvm/versions` et `~/.ollama/models` sont sous
un élément caché protégé mais eux-mêmes jetables selon les règles de B.

### 8.4 `node_modules` incomplets

Un `node_modules` refusé ou illisible n'est pas relevé. Un `node_modules` non
terminé (analyse arrêtée) est listé avec « ≥ X », jetable un par un, mais
**exclu** de « Tout mettre à la Corbeille » et du total du bouton.

### 8.5 Go : `GOMODCACHE` forcé

`go clean -modcache` est lancé avec `GOMODCACHE` = la racine de l'entrée
(`~/go/pkg/mod`) dans son environnement, pour que la commande vide exactement
ce qui est mesuré. Si l'utilisateur a déplacé son cache ailleurs, la racine
`~/go/pkg/mod` est absente et l'entrée n'est pas proposée.

### 8.5 Racines de `pubCache` et `huggingface` (Ruling 6)

Décision du 22 décembre, revue finale : `pubCache` ne vide que `hosted` et `git`
(jamais `bin`, `global_packages`, `credentials.json`) et `huggingface` que `hub`,
`datasets` et `xet` (jamais `token`, `stored_tokens`, `accelerate`) : seul ce que
l'outil retélécharge est supprimé définitivement. `cachesOutils` continue
d'exclure tout `.cache/huggingface`.

## 9. Laissé à l'implémenteur

Le découpage en types (règles de reconnaissance, liste des `node_modules`), la
mise en page de la vue `node_modules` (feuille, ou mode de la liste existante).
