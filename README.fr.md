<div align="center">

[English](README.md) · **Français**

<img src="docs/captures/logo.png" width="128" alt="Logo de Monitor Mac">

# Monitor Mac

**Surveiller, comprendre et libérer son Mac, sans rien casser.**

Une application macOS native qui montre ce qui ralentit la machine, ce qui
remplit le disque, et qui désinstalle proprement les applications avec leurs
traces.

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-0D1020?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-natif-4351E0)
![Tests](https://img.shields.io/badge/tests-603-3DDC97)

[**⬇ Télécharger Monitor Mac**](https://github.com/Jonathanlight/monitor_mac/releases/latest)

<img src="docs/captures/cartesSombres-surveillance.jpg" width="820" alt="Onglet Surveillance, thème Cartes sombres">

</div>

---

## Sommaire

- [Fonctionnalités](#fonctionnalités)
- [Trois thèmes](#trois-thèmes)
- [Installation](#installation)
- [Autorisations](#autorisations)
- [Construire depuis les sources](#construire-depuis-les-sources)
- [Principes](#principes)
- [Version en ligne de commande](#version-en-ligne-de-commande)

---

## Fonctionnalités

### 📊 Surveillance

Un verdict clair en tête (**SAIN**, **CORRECT**, **TENDU**, **SURCHARGE**)
avec la raison, puis cinq jauges : processeur, charge, mémoire, swap et
bridage du processeur.

- Historique des cinq mesures, sous forme de courbe.
- Liste des processus triée par score, par processeur ou par mémoire, avec
  un bouton **Arrêter** (les processus système sont protégés).
- **Libérer la mémoire** en un clic, avec demande du mot de passe
  administrateur.
- Une explication honnête quand macOS ne permet pas d'agir (le swap, par
  exemple, ne se libère pas sur commande).

### 💽 Espace disque

Le volume en un coup d'œil, puis les emplacements qui grossissent en
silence, mesurés et triés par taille :

| Développement | Système et applications |
|---|---|
| Docker (images et conteneurs inutilisés) | Caches d'applications |
| Données dérivées Xcode, simulateurs iOS indisponibles, symboles d'appareils | Journaux |
| Caches npm, Bun, uv, Cargo, Gradle, Homebrew, Pub, CocoaPods | Corbeille |
| Modules Go, modèles Hugging Face | Téléchargements (affichage seul) |

Chaque ligne indique son niveau de risque (**sûr**, **à vérifier**,
**lecture seule**), explique ce qui partira et ce qui sera retéléchargé, et
propose l'action adaptée.

<img src="docs/captures/cartesSombres-espaceDisque.jpg" width="820" alt="Onglet Espace disque">

### 🗂️ Explorateur

Une analyse du dossier personnel façon `du`, qui affiche les plus gros
dossiers au fur et à mesure du parcours. On descend dans l'arborescence au
clic ou au clavier, et on repère d'un coup les `node_modules` oubliés.
Un élément sélectionné peut être mis à la Corbeille.

<img src="docs/captures/cartesSombres-explorateur.jpg" width="820" alt="Onglet Explorateur pendant une analyse">

### 🧹 Applications

La liste des applications installées, triée par taille. Pour chacune,
Monitor Mac retrouve ses **traces** : préférences, caches, supports
d'application, services de lancement, dans le compte et dans le système.

- Les traces sûres sont cochées d'office ; celles qui demandent un œil
  humain sont décochées, avec leur raison.
- La désinstallation arrête l'application, puis met **tout à la Corbeille** :
  rien n'est effacé définitivement, tout se récupère.
- Un bilan final dit ce qui est parti, ce qui a échoué et pourquoi, et
  conseille un redémarrage quand un service a été retiré.

<img src="docs/captures/cartesSombres-applications.jpg" width="820" alt="Onglet Applications">

### 🔝 Barre des menus

Une petite jauge à côté de l'horloge donne le CPU et l'état du Mac ; son
menu ajoute la mémoire et rouvre la fenêtre.

Fenêtre fermée, Monitor Mac reste là en veille légère : les jauges toutes
les 5 secondes, sans la liste des processus. Pour s'en passer : Réglages
(⌘ , → Général) ; fermer la fenêtre quitte alors l'application.

---

## Trois thèmes

Chaque onglet a une mise en page propre à chaque thème, pas une simple
couleur. Le thème se change à tout moment dans les Réglages (⌘ ,), sans
perdre ce qui est affiché ni relancer une analyse.

<table>
<tr>
<td align="center" width="33%"><b>Cartes sombres</b><br><sub>par défaut · accent indigo, violet ou cyan</sub></td>
<td align="center" width="33%"><b>Clair épuré</b><br><sub>clair, sombre ou selon le système</sub></td>
<td align="center" width="33%"><b>Console néon</b><br><sub>vert, ambre ou bleu · chasse fixe</sub></td>
</tr>
<tr>
<td><img src="docs/captures/cartesSombres-surveillance.jpg" alt="Thème Cartes sombres"></td>
<td><img src="docs/captures/clairEpure-surveillance.jpg" alt="Thème Clair épuré"></td>
<td><img src="docs/captures/consoleNeon-surveillance.jpg" alt="Thème Console néon"></td>
</tr>
</table>

<div align="center">
<img src="docs/captures/consoleNeon-explorateur.jpg" width="820" alt="Explorateur en thème Console néon">
<br><sub>L'Explorateur en Console néon, avec son curseur pendant l'analyse.</sub>
</div>

Les animations (squelettes de chargement, jauges qui glissent, curseur
clignotant) s'arrêtent d'elles-mêmes quand la fenêtre est cachée ou quand
« Réduire les animations » est activé dans macOS.

---

## Installation

1. Télécharger **[le fichier `.dmg`](https://github.com/Jonathanlight/monitor_mac/releases/latest)**
   depuis la dernière release (ou le construire, voir plus bas).
2. Ouvrir l'image disque et glisser **Monitor Mac** sur **Applications**.
3. Lancer Monitor Mac depuis le Launchpad ou le dossier Applications.

Ou avec Homebrew :

```bash
brew trust jonathanlight/tap
brew install --cask jonathanlight/tap/monitor-mac
```

Homebrew 7 demande une fois de faire confiance à un tap non officiel : c'est la première ligne.

**Mises à jour :** Monitor Mac vérifie une fois par jour s'il existe une
nouvelle version et propose de l'installer en un clic (menu **Monitor Mac →
Rechercher les mises à jour…** pour vérifier tout de suite). Elles
commencent avec la version 1.3 : depuis la 1.2 ou avant, retélécharger le
`.dmg` une dernière fois.

**Désinstaller Monitor Mac :** le glisser des Applications vers la Corbeille
(avec Homebrew : `brew uninstall --cask monitor-mac`).

> L'application est signée avec un certificat Developer ID et **notarisée par
> Apple** : elle s'ouvre sans avertissement sur n'importe quel Mac.

**Configuration requise :** macOS 13 Ventura ou plus récent. Binaire
universel : natif sur Apple Silicon comme sur Intel.

## Autorisations

| Autorisation | Pourquoi | Où l'accorder |
|---|---|---|
| Accès complet au disque | Mesurer les caches, les journaux et les traces des applications | Réglages Système → Confidentialité et sécurité → Accès complet au disque |
| Automatisation du Finder | Mettre à la Corbeille les fichiers système d'une application désinstallée | Demandée à la première désinstallation |
| Mot de passe administrateur | Libérer la mémoire | Demandé à chaque fois, jamais conservé |

Sans l'accès complet au disque, l'application fonctionne, mais certaines
tailles restent inconnues ; elle l'affiche au lieu d'inventer un chiffre.

---

## Construire depuis les sources

Aucun projet Xcode : SwiftPM suffit. Seule dépendance :
[Sparkle](https://sparkle-project.org), pour les mises à jour.

```bash
cd app
./make_app.sh     # construit « Monitor Mac.app » (universel) et le signe
./make_dmg.sh     # construit l'app, l'image disque, et les fait notariser
swift test        # lance la suite de tests (603 tests)
```

La signature utilise le certificat « Developer ID Application » du trousseau
s'il existe (sinon une signature ad hoc, pour un usage personnel). La
notarisation demande un profil enregistré une fois avec
`xcrun notarytool store-credentials monitor-mac`.

Pour publier une version : `./make_dmg.sh`, puis `./make_appcast.sh
notes.html` (signe l'image avec la clé Sparkle du trousseau et écrit
`appcast.xml`). Publier d'abord la release GitHub, puis commiter
`appcast.xml` : les apps installées le lisent sur `main`.

Après une reconstruction, macOS considère l'app comme nouvelle : il faut
lui redonner l'accès complet au disque.

<details>
<summary><b>Organisation du code</b></summary>

| Module | Rôle |
|---|---|
| `MonitorCore` | Mesures système et lancement sûr des commandes |
| `MonitorApp` | Modèles et présentations testés : surveillance, espace disque, explorateur, désinstallation, thèmes |
| `MonitorMac` | Interface SwiftUI : une vue par onglet et par thème |

Les spécifications et plans de chaque étape sont dans
[`docs/superpowers/specs`](docs/superpowers/specs) et
[`docs/superpowers/plans`](docs/superpowers/plans).

</details>

---

## Principes

- **Ne jamais mentir sur une mesure.** Une taille inconnue s'affiche « — »,
  un minimum s'écrit « ≥ X », une mesure partielle est signalée.
- **Rien d'irréversible en silence.** Tout ce qui est supprimé passe par la
  Corbeille ou par une confirmation qui dit exactement ce qui part.
- **Léger au repos.** Fenêtre cachée, l'écran ne se redessine plus ; fermée,
  seules les jauges sont relevées, toutes les 5 secondes, pour la barre des
  menus. Un script mesure la consommation de chaque thème
  (`app/scripts/mesure-perf.sh`).
- **Rien sur votre Mac ne sort de votre Mac.** Seule connexion : la lecture
  quotidienne, sur GitHub, du numéro de la dernière version (désactivable
  dans les Réglages).
- **En français et en anglais**, menus compris : l'app suit la langue du Mac,
  et se change à tout moment dans les Réglages (⌘ , → Langue), sans
  redémarrer.

---

## Version en ligne de commande

Le dépôt contient aussi `monitor_mac.sh`, l'ancêtre de l'application : un
moniteur façon `htop` dans le terminal, compatible avec le bash livré par
macOS.

```bash
sudo ./monitor_mac.sh                # interface interactive
./monitor_mac.sh --report --no-sudo  # rapport ponctuel
./monitor_mac.sh --json              # sortie JSON
./monitor_mac.sh --help              # toutes les options
```
