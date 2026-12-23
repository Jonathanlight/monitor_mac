# Logo de l'application — conception courte

**Date** : 23 décembre 2026 · **État** : approuvée par l'utilisateur

## Intention
L'utilisateur a ajouté son logo (`app/Ressources/logo.png`, 1254 × 1254, fond
transparent : un M en onde vert menthe à reflet cyan sur un carré arrondi bleu
nuit) et veut qu'il soit le logo de l'application, « en couverture même sur
l'application au launch ».

## Approches
| | Approche | Coût |
|---|---|---|
| ✅ | Icône générée depuis le PNG ; logo **redessiné en SwiftUI** (forme vectorielle) pour l'écran de lancement et l'interface | une forme à caler sur le PNG |
| | Charger le PNG dans l'app (ressource SwiftPM) | `Bundle.module` d'un exécutable cherche à la racine du `.app`, ce que la signature refuse ; et l'onde ne pourrait pas « se dessiner » |

## Décisions (approuvées)
1. **Icône** : `make_app.sh` produit `AppIcon.icns` (16 à 1024 px, @1x et @2x)
   depuis `Ressources/logo.png` avec `sips` et `iconutil`, et le déclare
   (`CFBundleIconFile`). Dock, Finder, ⌘⇥, « À propos ».
2. **Écran de lancement** : à l'ouverture, le logo au centre sur le fond du
   thème ; l'onde du M se dessine (0,9 s). Il reste le temps réel de la
   première mesure, **sans délai artificiel**, avec un minimum de 0,8 s (pas
   d'éclair) ; disparition en fondu (0,3 s). Si la première mesure échoue, il
   s'efface aussitôt (le bandeau d'échec du thème doit se voir) ; s'il n'y a
   ni mesure ni échec au bout de 10 s, il s'efface aussi (le squelette du
   thème prend le relais). « Réduire les animations » : logo fixe, pas de
   fondu.
3. **Dans l'interface** : le logo remplace le symbole de la barre latérale de
   Cartes sombres ; en petit dans la barre du haut de Clair épuré et de
   Console néon ; en tête de la fenêtre Réglages.

## Contraintes
Celles de l'étape 1 (performance : rien de continu après le lancement ; le
logo est statique hors de l'écran de lancement ; aucune observation du
`Sampler` ajoutée à `ContentView`).

## Laissé à l'implémenteur
Le tracé exact de l'onde et les dégradés, à caler visuellement sur le PNG.
