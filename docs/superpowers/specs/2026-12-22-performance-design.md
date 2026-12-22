# Performance de Monitor Mac — conception

**Date** : 22 décembre 2026
**État** : livrée

## 1. Intention

Un moniteur qui pèse sur la machine qu'il observe fausse ce qu'il mesure, et ce
Mac a une batterie qui bride déjà le processeur à 20 %. L'utilisateur a demandé
que l'app soit « encore plus performante » et a laissé les choix techniques au
concepteur (« fonce »).

## 2. Constat (mesures du 22 décembre)

- Une instance lancée depuis 7 h 15 consommait environ 25 % de CPU en continu
  (72 min de CPU cumulé) et 118 Mo. Fraîchement lancée, la même app consomme
  5,5 à 7 % : **le coût augmente avec le temps**.
- Profil (`sample`) de l'instance ancienne : le fil principal passe l'essentiel
  de son temps dans le suivi d'observation de SwiftUI
  (`ObservationTracking`, `ObservationRegistrar`), pas dans le code de l'app.
- Photos du tas (`heap`) à 5 minutes d'écart : les registres de suivi
  (`ObservationRegistrar`) s'accumulent sans jamais être libérés.
  Isolement par variantes :
  - le `Picker` segmenté « Trier par », reconstruit à chaque seconde, en
    laissait environ deux par seconde (avec des `TagIndexProjection`) ;
  - le `TabView` en laissait environ deux par seconde à chaque mise à jour du
    contenu d'un onglet, quel que soit ce contenu ; le même contenu hors
    `TabView`, ou sans mise à jour, n'en laisse aucun ;
  - le sélecteur d'onglets qui le remplaçait fuyait de même, qu'il soit un
    `Picker` segmenté dans `.toolbar` ou en tête du contenu ; une barre de
    boutons dessinée en SwiftUI n'en laisse aucun.
- Le `Table` de dix processus (une `NSTableView`) refaisait toute sa mise en
  page chaque seconde : plus de la moitié du CPU de l'app.
- Sous-processus : `ps` (60 ms de CPU, toutes les 2 s au plus) et, tant que le
  CPU est bridé, `pmset -g therm` (environ 20 ms) à chaque seconde.

## 3. Objectifs, non-objectifs, anti-objectifs

**Objectifs** : un coût stable dans le temps ; un coût de base plus faible ;
aucun coût d'affichage quand personne ne regarde.

**Non-objectifs** : changer les cadences de mesure (1 s pour les jauges, 2 à
15 s pour les processus) ; refondre l'apparence (chantier suivant).

**Anti-objectifs** : une mesure qui s'arrête ou un historique troué pour
économiser du CPU ; une valeur présentée comme fraîche alors qu'elle ne l'est
pas.

## 4. Décisions

1. **Plus de `TabView`.** Une barre d'onglets dessinée en SwiftUI
   (`BarreOnglets`, des boutons simples), en tête du contenu, ni dans
   `.toolbar` ni en `Picker` segmenté ; les onglets restent vivants dans une `ZStack` (masqués, sans clic, clavier ni
   lecture d'écran), créés à leur première ouverture comme dans un `TabView`.
   Recréer un onglet à chaque retour relancerait la mesure du disque et
   annulerait celle en cours.
2. **Le `Picker` « Trier par » dans sa propre vue**, qui ne dépend que du
   critère de tri.
3. **Une grille au lieu du `Table`** pour les dix processus.
4. **Une notification par tour** : le `Sampler` n'a plus de `@Published` et
   envoie une seule fois `objectWillChange` par tour de jauge (sept avant).
   La scène est une `Window` unique : la pause est un seul état, une seconde
   fenêtre ne doit pas pouvoir exister.
5. **Pause de l'affichage, jamais de la mesure** : quand la fenêtre n'est pas
   visible (`NSWindow.occlusionState` : réduite, masquée, recouverte) ou qu'un
   autre onglet est affiché, le `Sampler` continue de mesurer et de remplir
   l'historique mais ne prévient plus l'interface ; au retour, une seule
   notification avec l'état courant. Le `ContentView` n'observe plus aucun
   modèle ; chaque onglet observe le sien.
6. **`pmset -g therm` gardé 30 s** (`ReponseMemorisee`) : il dit si une alerte
   thermique a été enregistrée, ce qui change rarement. Un échec n'est jamais
   gardé.
7. **Réserves d'autorelease** autour des sous-processus et de chaque tour de
   collecte. Mesuré sans effet dans l'app (les fils de la concurrence Swift
   vident déjà leurs réserves) mais gardé : sans coût, et protège tout appelant
   hors de ces fils.

## 5. Résultat

Même machine, fenêtre visible, 5 minutes après une minute de chauffe :

| | Avant | Après |
|---|---|---|
| CPU de l'app | 6,1 % | 3,3 % |
| Registres de suivi accumulés | +1 168 | 0 |
| Empreinte mémoire | 38,2 → 46,7 Mo | 29,0 → 31,1 Mo |

La pause d'affichage (fenêtre cachée, autre onglet) est couverte par des tests
du `Sampler`, pas par une mesure de l'app.

## 6. Risques acceptés

- Les onglets autres que la Surveillance, une fois ouverts puis masqués,
  continuent de se redessiner pendant leurs propres travaux (mesure du disque,
  parcours, calcul des tailles), là où le `TabView` les détachait. Leur coût
  n'existe que pendant ces travaux, jamais en continu.
- La cause du bridage peut afficher une alerte thermique jusqu'à 30 s après
qu'elle a été effacée, ou l'ignorer 30 s après son enregistrement.
