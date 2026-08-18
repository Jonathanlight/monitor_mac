# Jalon 2 — l'application agit : plan d'implémentation

> **Pour les agents :** SOUS-COMPÉTENCE REQUISE : utiliser
> superpowers:subagent-driven-development (recommandé) ou
> superpowers:executing-plans pour dérouler ce plan tâche par tâche. Les étapes
> sont des cases à cocher (`- [ ]`).

**But :** donner à l'application les trois actions décidées — libérer la
mémoire, vider les caches disque, arrêter un processus — plus l'activation des
capteurs, chacune avec ses refus et ses garde-fous.

**Architecture :** tout ce qui décide vit dans `MonitorApp` et se teste sans
écran ni privilèges, grâce à l'injection : `KillAction` reçoit sa fonction
d'envoi de signal, `CacheCleaner` reçoit son répertoire, `PrivilegedRunner`
reçoit son exécuteur. `MonitorMac` ne porte que des boutons et des
confirmations.

**Technologies :** Swift 6, SwiftPM, SwiftUI, XCTest. Aucune dépendance externe.

**Spec :** `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` — §7
(privilèges), §16.5 (sémantique de l'arrêt), §16.8 (les trois boutons), §16.9
(propriété des processus, cycle de vie des capteurs). Le plan argumente depuis
la spec : les deux se lisent ensemble.

## Contraintes globales

- `swift-tools-version: 6.0`, plateforme `.macOS(.v13)`. **Aucune dépendance
  externe.**
- **Aucune saisie utilisateur, aucun nom de processus, aucun PID, aucun chemin
  n'est interpolé dans une chaîne passée à `osascript`** (spec §7). Les
  commandes élevées sont des constantes du code. Un nom de processus est une
  donnée non maîtrisée ; l'y injecter ouvrirait une exécution de commande
  arbitraire avec les droits administrateur. C'est la contrainte la plus
  importante de ce jalon.
- **Une mesure absente vaut `nil`, jamais zéro**, et s'affiche comme absente.
- **Aucun test ne tue de vrai processus, ne supprime de vrai fichier de cache,
  ni ne demande de privilèges.** Chaque composant reçoit sa dépendance
  dangereuse par injection.
- **Une action destructrice se confirme**, en nommant ce qu'elle va faire et ce
  qu'elle ne fera pas.
- Commentaires et messages de commit en français **sans accents** dans le code
  Swift ; les chaînes affichées à l'utilisateur portent leurs accents.
- TDD : le test échoue d'abord, toujours.
- `swift test` et `swift build` se lancent depuis `app/`, **au premier plan**,
  jamais en arrière-plan, avec un timeout large (600000 ms).
- État de départ : `main` à `ac4b7dc`, 111 tests Swift et 125 tests shell verts.

---

## Structure des fichiers

| Fichier | Responsabilité |
|---|---|
| `app/Sources/MonitorCore/ProcessSampler.swift` (modifié) | lit `uid` en plus, expose la propriété |
| `app/Sources/MonitorCore/Snapshot.swift` (modifié) | `ProcessSample.isOwned` |
| `app/Sources/MonitorApp/PrivilegedRunner.swift` (créé) | élévation par `osascript`, commandes constantes |
| `app/Sources/MonitorApp/KillAction.swift` (créé) | les quatre refus, puis SIGTERM/SIGKILL |
| `app/Sources/MonitorApp/CacheCleaner.swift` (créé) | mesure l'espace récupérable, puis supprime |
| `app/Sources/MonitorApp/SensorsReader.swift` (créé) | flux `powermetrics` privilégié, analyse |
| `app/Sources/MonitorMac/ActionBarView.swift` (créé) | les trois boutons et leurs confirmations |
| `app/Sources/MonitorMac/ProcessListView.swift` (modifié) | bouton d'arrêt ou cadenas selon la propriété |

---

## Tâche 1 : essai jetable — peut-on arrêter ce qu'on a élevé ?

**Cette tâche ne produit pas de code conservé. Elle produit une réponse.**

La spec §16.9 nomme deux inconnues qui décident de la forme de `SensorsReader`,
et il faut les lever avant d'écrire quoi que ce soit qui en dépende :

1. `osascript … with administrator privileges` capture la sortie de la commande
   et ne la diffuse pas. Un `powermetrics` continu doit donc probablement écrire
   dans un fichier que l'application relit par incréments.
2. **Un `powermetrics` lancé en root ne peut pas être tué par l'application**,
   qui tourne sans privilèges. Sans réponse à ce point, l'application laisserait
   derrière elle un processus root orphelin — exactement ce qu'un outil de
   surveillance ne doit pas produire.

**Fichiers :** aucun fichier conservé. Le rapport est le livrable.

- [ ] **Étape 1 : mesurer ce que `powermetrics` produit et à quel coût**

```bash
sudo /usr/bin/powermetrics --samplers smc -i 1000 -n 3
```

Consigner : le format exact des lignes de température et de vitesse de
ventilateur sur cette machine, et le délai avant le premier échantillon.

- [ ] **Étape 2 : vérifier qu'un flux privilégié peut écrire dans un fichier**

```bash
osascript -e 'do shell script "/usr/bin/powermetrics --samplers smc -i 1000 -n 5 > /tmp/mm_essai.txt 2>&1 &" with administrator privileges'
sleep 3
cat /tmp/mm_essai.txt
```

Répondre : la commande rend-elle la main immédiatement ? Le fichier se remplit-il
au fil de l'eau ou d'un bloc à la fin ?

- [ ] **Étape 3 : la question qui décide de tout — l'arrêt**

Lancer un `powermetrics` privilégié sans borne (`-i 1000` sans `-n`), puis
essayer de l'arrêter **sans privilèges** :

```bash
pkill -f powermetrics ; echo "code de retour : $?"
```

Puis vérifier s'il tourne encore : `pgrep -fl powermetrics`.

Répondre franchement à : un processus sans privilèges peut-il tuer ce
`powermetrics` ? Si non, tester les trois portes de sortie, dans cet ordre :

- **Auto-extinction bornée** : `-n <nombre>` termine le processus tout seul
  après N échantillons. Combien de temps peut-on couvrir raisonnablement ?
- **Sentinelle** : lancer `sh -c 'powermetrics … & pid=$!; while [ -e /tmp/mm_vivant ]; do sleep 1; done; kill $pid'`, l'application supprimant le fichier sentinelle pour demander l'arrêt. Est-ce que ça marche ?
- **Seconde authentification** : un `osascript … with administrator privileges`
  de plus au moment d'arrêter. Combien de dialogues l'utilisateur voit-il alors
  par session ?

- [ ] **Étape 4 : nettoyer derrière soi**

```bash
pgrep -fl powermetrics
```

S'il en reste, les arrêter, et le dire dans le rapport. Supprimer
`/tmp/mm_essai.txt` et toute sentinelle créée.

- [ ] **Étape 5 : écrire la recommandation**

Le rapport doit trancher, avec les preuves : quelle forme prend `SensorsReader`,
combien de dialogues d'authentification l'utilisateur voit par session, et ce
qui se passe si l'application est tuée brutalement (`kill -9`) pendant que les
capteurs tournent. Cette dernière question n'est pas théorique : c'est l'état
dans lequel une machine en détresse laisse ses applications.

**Aucun commit de code.** Le rapport suffit ; le coordinateur tranchera la forme
de la tâche 6 à partir de lui.

---

## Tâche 2 : `ps` lit la propriété

Sans l'`uid`, l'interface ne peut pas distinguer ce qu'elle peut arrêter de ce
qu'elle ne peut pas, et proposerait un bouton qui échouerait silencieusement.

**Fichiers :**
- Modifier : `app/Sources/MonitorCore/ProcessSampler.swift`
- Modifier : `app/Sources/MonitorCore/Snapshot.swift`
- Modifier : `app/Tests/MonitorCoreTests/ProcessSamplerTests.swift`

**Interfaces :**
- Produit : `RawProcess.uid: uid_t`, `ProcessRate.uid: uid_t`,
  `ProcessSample.isOwned: Bool` (clé JSON `owned`).

- [ ] **Étape 1 : écrire le test qui échoue**

Dans `ProcessSamplerTests.swift` :

```swift
    // L'uid numerique est compare, jamais le nom : `ps` tronque les noms
    // d'utilisateur longs, et deux comptes peuvent partager un prefixe.
    func testAnalyseLitLUid() {
        let sortie = """
        \u{20}\u{20}PID   UID  %CPU    RSS COMM
            1     0   0.0  12000 /sbin/launchd
          523   501   2.5  45000 /Applications/Safari.app/Contents/MacOS/Safari
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 2)
        XCTAssertEqual(procs[0].pid, 1)
        XCTAssertEqual(procs[0].uid, 0)
        XCTAssertEqual(procs[1].uid, 501)
        XCTAssertEqual(procs[1].name, "Safari")
    }

    // Un nom de processus peut contenir des espaces : le decoupage doit
    // s'arreter apres quatre colonnes et laisser le reste intact.
    func testAnalyseAvecUnNomAEspaces() {
        let sortie = """
        \u{20}\u{20}PID   UID  %CPU    RSS COMM
          900   501   1.0  10000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].name, "Google Chrome")
        XCTAssertEqual(procs[0].uid, 501)
    }

    // Integration : la machine doit rendre des processus a nous et des
    // processus root, sinon la distinction n'a pas de sens.
    func testLectureReelleDesProprietaires() throws {
        let sampler = ProcessSampler()
        _ = try sampler.sample()
        Thread.sleep(forTimeInterval: 0.3)
        let rates = try sampler.sample()
        let moi = getuid()
        XCTAssertTrue(rates.contains { $0.uid == moi }, "aucun processus a nous")
        XCTAssertTrue(rates.contains { $0.uid == 0 }, "aucun processus root")
    }
```

- [ ] **Étape 2 : lancer le test pour vérifier qu'il échoue**

```bash
cd app && swift test --filter ProcessSamplerTests
```

Attendu : ÉCHEC de compilation — `RawProcess` n'a pas d'`uid`.

- [ ] **Étape 3 : ajouter la colonne**

Dans `ProcessSampler.swift`, ajouter `uid` à `RawProcess` et à `ProcessRate`,
passer les arguments de `ps` de `pid,pcpu,rss,comm` à `pid,uid,pcpu,rss,comm`,
et porter le découpage de `maxSplits: 3` à `maxSplits: 4`. La colonne `uid`
s'insère en deuxième position, avant `%CPU`.

Attention : la détection d'en-tête existante teste la première ligne ; elle doit
continuer de fonctionner avec la colonne supplémentaire.

- [ ] **Étape 4 : exposer la propriété dans le contrat**

Dans `Snapshot.swift`, `ProcessSample` gagne :

```swift
    /// Le processus appartient-il a l'utilisateur courant ?
    ///
    /// Un `kill` sur un processus root ou d'un autre utilisateur echoue sans
    /// privileges. La v1 ne les eleve jamais pour tuer (spec 16.9) : ces
    /// processus portent un cadenas au lieu d'un bouton, comme les proteges,
    /// et les deux etats se cumulent.
    public let isOwned: Bool
```

avec sa clé `owned` dans les `CodingKeys` et son `encode`. `NativeSource` le
renseigne par `r.uid == getuid()`.

- [ ] **Étape 5 : lancer la suite**

```bash
cd app && swift test
```

Attendu : SUCCÈS. Le coût de `ps` peut monter légèrement avec la colonne
supplémentaire ; le noter dans le rapport s'il dépasse 10 %.

- [ ] **Étape 6 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorCore/ app/Tests/MonitorCoreTests/
git commit -m "feat: ps lit l'uid, le contrat porte la propriete

Sans elle, l'interface proposerait d'arreter des processus root et le bouton
echouerait en silence. L'uid numerique est compare plutot que le nom, que ps
tronque."
```

---

## Tâche 3 : `KillAction`

Le composant qui exécute l'arrêt, et surtout celui qui **refuse**. C'est ici
qu'atterrit la règle que `Scoring` avait délibérément refusé de porter : ne
jamais tuer le processus de l'application elle-même.

**Fichiers :**
- Créer : `app/Sources/MonitorApp/KillAction.swift`
- Créer : `app/Tests/MonitorAppTests/KillActionTests.swift`

**Interfaces :**
- Consomme : `Scoring.isProtected(name:pid:)`, `ProcessSample`.
- Produit : `KillAction`, `KillAction.Refus`, `KillAction.Resultat`.

- [ ] **Étape 1 : écrire les tests qui échouent**

`app/Tests/MonitorAppTests/KillActionTests.swift` :

```swift
import XCTest
@testable import MonitorApp
@testable import MonitorCore

@MainActor
final class KillActionTests: XCTestCase {

    /// Espion : aucun signal ne part vers un vrai processus.
    ///
    /// `@unchecked Sendable` avec verrou, et non une simple classe : les
    /// fermetures de `KillAction` sont `@Sendable`, donc Swift 6 en
    /// concurrence stricte refuse d'y capturer un objet mutable non protege.
    /// C'est le meme piege qui a mordu au jalon 1.
    final class Signaux: @unchecked Sendable {
        private let verrou = NSLock()
        private var _envoyes: [(pid: Int32, sig: Int32)] = []
        private var _vivantApres = false

        var envoyes: [(pid: Int32, sig: Int32)] {
            verrou.lock(); defer { verrou.unlock() }; return _envoyes
        }
        var vivantApres: Bool {
            get { verrou.lock(); defer { verrou.unlock() }; return _vivantApres }
            set { verrou.lock(); _vivantApres = newValue; verrou.unlock() }
        }
        func envoyer(_ pid: Int32, _ sig: Int32) {
            verrou.lock(); _envoyes.append((pid, sig)); verrou.unlock()
        }
        func estVivant(_ pid: Int32) -> Bool { vivantApres }
    }

    private func action(nomRelu: String?, signaux: Signaux,
                        pidCourant: Int32 = 999) -> KillAction {
        KillAction(nomDuProcessus: { _ in nomRelu },
                   envoyerSignal: signaux.envoyer,
                   estVivant: signaux.estVivant,
                   pidCourant: pidCourant,
                   delaiAvantKill: 0)
    }

    private func cible(pid: Int32 = 4242, name: String = "php-fpm",
                       protege: Bool = false, possede: Bool = true) -> ProcessSample {
        ProcessSample(pid: pid, name: name, cpu: 10, memMB: 100, score: 20,
                      guilty: true, isProtected: protege, isOwned: possede)
    }

    // Le PID a ete reattribue entre l'affichage et le clic : viser ce PID
    // reviendrait a tuer un processus tiers.
    func testRefusPidRecycle() {
        let s = Signaux()
        let r = action(nomRelu: "autre-chose", signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.pidRecycle))
        XCTAssertTrue(s.envoyes.isEmpty, "un signal est parti malgre le refus")
    }

    // Le processus a disparu de lui-meme : rien a faire, et surtout rien a
    // signaler a un PID qui peut deja avoir ete reattribue.
    func testRefusProcessusDisparu() {
        let s = Signaux()
        let r = action(nomRelu: nil, signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.disparu))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusProtege() {
        let s = Signaux()
        let r = action(nomRelu: "WindowServer", signaux: s)
            .arreter(cible(pid: 235, name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.protege))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusNonPossede() {
        let s = Signaux()
        let r = action(nomRelu: "mysqld", signaux: s)
            .arreter(cible(name: "mysqld", possede: false))
        XCTAssertEqual(r, .refuse(.nonPossede))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // La regle que Scoring avait refuse de porter parce qu'elle l'aurait rendu
    // impur : elle vit ici, dans le composant qui tue.
    func testRefusDeSeTuerSoiMeme() {
        let s = Signaux()
        let r = action(nomRelu: "MonitorMac", signaux: s, pidCourant: 777)
            .arreter(cible(pid: 777, name: "MonitorMac"))
        XCTAssertEqual(r, .refuse(.soiMeme))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Le cas nominal : SIGTERM suffit, le processus coopere.
    func testArretPropre() {
        let s = Signaux()
        s.vivantApres = false
        let r = action(nomRelu: "php-fpm", signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Le cas qui compte : une boucle de crash qui ignore SIGTERM. Sans
    // escalade, l'interface annoncerait un arret qui n'a pas eu lieu.
    func testEscaladeVersSigkill() {
        let s = Signaux()
        s.vivantApres = true
        let r = action(nomRelu: "php-fpm", signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: true))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM, SIGKILL])
    }

    // L'ordre des refus n'est pas indifferent : un processus protege ET
    // recycle doit signaler le recyclage, qui est le danger immediat.
    func testLeRecyclageEstVerifieEnPremier() {
        let s = Signaux()
        let r = action(nomRelu: "autre", signaux: s)
            .arreter(cible(name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.pidRecycle))
    }
}
```

- [ ] **Étape 2 : lancer les tests pour vérifier qu'ils échouent**

```bash
cd app && swift test --filter KillActionTests
```

Attendu : ÉCHEC — `KillAction` n'existe pas.

- [ ] **Étape 3 : écrire `KillAction`**

`app/Sources/MonitorApp/KillAction.swift` :

```swift
import Darwin
import Foundation
import MonitorCore

/// Arrete un processus, et refuse de le faire quatre fois sur cinq.
///
/// Les refus sont l'essentiel de ce composant. Un `kill` est irreversible, et
/// la liste sur laquelle l'utilisateur clique a ete mesuree quelques secondes
/// plus tot : entre les deux, le noyau a pu reattribuer le PID. Viser un PID
/// recycle revient a tuer un processus tiers choisi au hasard — ce que la liste
/// des processus proteges existe precisement pour empecher.
///
/// Toutes les dependances dangereuses sont injectees : aucun test ne tue jamais
/// de vrai processus.
public struct KillAction: Sendable {

    public enum Refus: Equatable, Sendable {
        /// Le nom relu ne correspond plus : le PID a ete reattribue.
        case pidRecycle
        /// Le processus n'existe plus du tout.
        case disparu
        /// Son arret casserait la session ou le systeme.
        case protege
        /// Il appartient a root ou a un autre utilisateur (spec 16.9).
        case nonPossede
        /// C'est nous.
        case soiMeme
    }

    public enum Resultat: Equatable, Sendable {
        case arrete(force: Bool)
        case refuse(Refus)
    }

    private let nomDuProcessus: @Sendable (Int32) -> String?
    private let envoyerSignal: @Sendable (Int32, Int32) -> Void
    private let estVivant: @Sendable (Int32) -> Bool
    private let pidCourant: Int32
    private let delaiAvantKill: TimeInterval

    public init(nomDuProcessus: @escaping @Sendable (Int32) -> String?,
                envoyerSignal: @escaping @Sendable (Int32, Int32) -> Void,
                estVivant: @escaping @Sendable (Int32) -> Bool,
                pidCourant: Int32 = ProcessInfo.processInfo.processIdentifier,
                delaiAvantKill: TimeInterval = 3) {
        self.nomDuProcessus = nomDuProcessus
        self.envoyerSignal = envoyerSignal
        self.estVivant = estVivant
        self.pidCourant = pidCourant
        self.delaiAvantKill = delaiAvantKill
    }

    public func arreter(_ cible: ProcessSample) -> Resultat {
        // Le recyclage se verifie EN PREMIER : c'est le seul refus dont
        // l'ignorance ferait tuer un processus tiers. Les autres protegent la
        // cible affichee, celui-ci protege un inconnu.
        guard let nomActuel = nomDuProcessus(cible.pid) else {
            return .refuse(.disparu)
        }
        guard nomActuel == cible.name else { return .refuse(.pidRecycle) }

        if cible.pid == pidCourant { return .refuse(.soiMeme) }
        if Scoring.isProtected(name: cible.name, pid: cible.pid) || cible.isProtected {
            return .refuse(.protege)
        }
        if !cible.isOwned { return .refuse(.nonPossede) }

        envoyerSignal(cible.pid, SIGTERM)
        if delaiAvantKill > 0 { Thread.sleep(forTimeInterval: delaiAvantKill) }
        guard estVivant(cible.pid) else { return .arrete(force: false) }

        // Un processus qui ignore SIGTERM est exactement celui qu'on veut
        // arreter — une boucle de crash ne cooperer pas. SIGKILL ne peut etre
        // ni ignore ni differe.
        envoyerSignal(cible.pid, SIGKILL)
        return .arrete(force: true)
    }

    /// Instance reelle, la seule qui touche au systeme.
    public static func reelle() -> KillAction {
        KillAction(
            nomDuProcessus: { pid in
                // Relecture bornee : un `ps` coince ne doit pas figer un clic.
                guard let data = GuardedProcess.run(
                        executable: "/bin/ps",
                        arguments: ["-p", String(pid), "-o", "comm="],
                        softTimeout: 2, hardTimeout: 3),
                      let texte = String(data: data, encoding: .utf8)
                else { return nil }
                let chemin = texte.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !chemin.isEmpty else { return nil }
                return String(chemin.split(separator: "/").last ?? "")
            },
            envoyerSignal: { pid, sig in _ = kill(pid, sig) },
            estVivant: { pid in kill(pid, 0) == 0 })
    }
}
```

`GuardedProcess` est aujourd'hui `internal` à `MonitorCore` : le passer en
`public` pour que `MonitorApp` puisse l'utiliser, en gardant son commentaire.

- [ ] **Étape 4 : lancer les tests**

```bash
cd app && swift test --filter KillActionTests
```

Attendu : SUCCÈS, 8 tests.

- [ ] **Étape 5 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/ app/Tests/MonitorAppTests/KillActionTests.swift
git commit -m "feat: KillAction, quatre refus avant tout signal

Le recyclage de PID se verifie en premier : c'est le seul refus dont
l'ignorance ferait tuer un processus tiers. La regle que Scoring avait refuse
de porter — ne jamais se tuer soi-meme — vit desormais dans le composant qui
tue, comme prevu."
```

---

## Tâche 4 : `PrivilegedRunner`

**Fichiers :**
- Créer : `app/Sources/MonitorApp/PrivilegedRunner.swift`
- Créer : `app/Tests/MonitorAppTests/PrivilegedRunnerTests.swift`

**Interfaces :**
- Produit : `PrivilegedRunner`, `PrivilegedRunner.Commande` (énumération fermée).

- [ ] **Étape 1 : écrire les tests qui échouent**

`app/Tests/MonitorAppTests/PrivilegedRunnerTests.swift` :

```swift
import XCTest
@testable import MonitorApp

final class PrivilegedRunnerTests: XCTestCase {

    // La contrainte de securite de la spec 7, verifiee mecaniquement : la
    // commande elevee est une constante, elle ne peut pas contenir de donnee
    // venue de l'exterieur.
    func testLesCommandesSontDesConstantes() {
        for commande in PrivilegedRunner.Commande.allCases {
            let ligne = commande.ligneDeCommande
            XCTAssertFalse(ligne.contains("\\("), "interpolation dans : \(ligne)")
            XCTAssertTrue(ligne.hasPrefix("/"), "chemin non absolu : \(ligne)")
            XCTAssertFalse(ligne.contains(";"), "enchainement de commandes : \(ligne)")
            XCTAssertFalse(ligne.contains("&&"), "enchainement de commandes : \(ligne)")
            XCTAssertFalse(ligne.contains("`"), "substitution de commande : \(ligne)")
            XCTAssertFalse(ligne.contains("$("), "substitution de commande : \(ligne)")
        }
    }

    func testPurgeUtiliseLeCheminAbsoluDApple() {
        XCTAssertEqual(PrivilegedRunner.Commande.purge.ligneDeCommande,
                       "/usr/sbin/purge")
    }

    // L'executeur est injecte : aucun test ne demande de privileges.
    func testExecutionDeleguee() throws {
        var recues: [String] = []
        let runner = PrivilegedRunner { ligne in recues.append(ligne); return "" }
        _ = try runner.executer(.purge)
        XCTAssertEqual(recues, ["/usr/sbin/purge"])
    }

    func testEchecRemonte() {
        struct Boum: Error {}
        let runner = PrivilegedRunner { _ in throw Boum() }
        XCTAssertThrowsError(try runner.executer(.purge))
    }
}
```

- [ ] **Étape 2 : lancer pour vérifier l'échec**

```bash
cd app && swift test --filter PrivilegedRunnerTests
```

Attendu : ÉCHEC — `PrivilegedRunner` n'existe pas.

- [ ] **Étape 3 : écrire `PrivilegedRunner`**

`app/Sources/MonitorApp/PrivilegedRunner.swift` :

```swift
import Foundation
import MonitorCore

/// Execute une commande avec les droits administrateur, apres authentification.
///
/// `osascript … with administrator privileges` declenche le dialogue natif de
/// macOS, qui accepte Touch ID. L'invite n'apparait qu'au moment de l'action.
///
/// **La contrainte de securite de la spec 7 est structurelle ici, pas
/// documentaire.** Les commandes elevees sont une enumeration fermee de
/// constantes : il n'existe aucun chemin de code par lequel un nom de
/// processus, un PID ou une saisie quelconque puisse entrer dans la chaine
/// passee a `osascript`. Un nom de processus est une donnee non maitrisee ;
/// l'y injecter ouvrirait une execution de commande arbitraire avec les droits
/// administrateur. C'est pour cela que `executer` prend une `Commande` et non
/// une `String`.
public struct PrivilegedRunner: Sendable {

    public enum Commande: CaseIterable, Sendable {
        case purge

        /// Constante, sans aucune interpolation. Tout ajout a cette liste doit
        /// le rester : le test `testLesCommandesSontDesConstantes` le verifie.
        public var ligneDeCommande: String {
            switch self {
            case .purge: return "/usr/sbin/purge"
            }
        }

        public var explication: String {
            switch self {
            case .purge:
                return "Vide le cache disque et les pages inactives. "
                     + "Demande votre mot de passe administrateur."
            }
        }
    }

    private let executeur: @Sendable (String) throws -> String

    public init(executeur: @escaping @Sendable (String) throws -> String = PrivilegedRunner.parOsascript) {
        self.executeur = executeur
    }

    @discardableResult
    public func executer(_ commande: Commande) throws -> String {
        try executeur(commande.ligneDeCommande)
    }

    public struct EchecDElevation: Error {}

    /// L'executeur reel. `ligne` ne vient jamais que de `Commande`.
    @Sendable
    public static func parOsascript(_ ligne: String) throws -> String {
        let script = "do shell script \"\(ligne)\" with administrator privileges"
        guard let data = GuardedProcess.run(executable: "/usr/bin/osascript",
                                            arguments: ["-e", script],
                                            softTimeout: 120, hardTimeout: 125),
              let texte = String(data: data, encoding: .utf8)
        else { throw EchecDElevation() }
        return texte
    }
}
```

Le délai de 120 s est volontairement long : l'utilisateur doit avoir le temps
de taper son mot de passe.

- [ ] **Étape 4 : lancer les tests**

```bash
cd app && swift test --filter PrivilegedRunnerTests
```

Attendu : SUCCÈS, 4 tests.

- [ ] **Étape 5 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorApp/PrivilegedRunner.swift app/Tests/MonitorAppTests/PrivilegedRunnerTests.swift
git commit -m "feat: PrivilegedRunner, commandes elevees en enumeration fermee

La contrainte de securite de la spec 7 devient structurelle : executer prend une
Commande et non une String, donc aucun nom de processus ne peut atteindre
osascript. Un test le verifie mecaniquement sur chaque cas."
```

---

## Tâche 5 : `CacheCleaner`

Le bouton le plus facile à rendre malhonnête : il libère du **disque**, pas de
la mémoire, et proposer de supprimer zéro octet serait un bouton qui ment.

**Fichiers :**
- Créer : `app/Sources/MonitorApp/CacheCleaner.swift`
- Créer : `app/Tests/MonitorAppTests/CacheCleanerTests.swift`

**Interfaces :**
- Produit : `CacheCleaner(racine: URL)`, `espaceRecuperable() -> Int64`,
  `vider() throws -> Int64`.

- [ ] **Étape 1 : écrire les tests qui échouent**

`app/Tests/MonitorAppTests/CacheCleanerTests.swift` :

```swift
import XCTest
@testable import MonitorApp

final class CacheCleanerTests: XCTestCase {

    private var racine: URL!

    override func setUpWithError() throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_cache_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine,
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: racine)
    }

    private func ecrire(_ chemin: String, octets: Int) throws {
        let url = racine.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0, count: octets).write(to: url)
    }

    func testMesureAvantDeSupprimer() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try ecrire("appB/sous/fichier.bin", octets: 2000)
        let cleaner = CacheCleaner(racine: racine)
        XCTAssertEqual(cleaner.espaceRecuperable(), 3000)
        // La mesure ne supprime rien.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("appA/fichier.bin").path))
    }

    // Un cache vide doit rendre zero, pour que l'interface puisse desactiver le
    // bouton plutot que proposer de supprimer zero octet.
    func testCacheVideRendZero() {
        XCTAssertEqual(CacheCleaner(racine: racine).espaceRecuperable(), 0)
    }

    func testViderSupprimeEtRendCeQuiAEteLibere() throws {
        try ecrire("appA/fichier.bin", octets: 1500)
        let cleaner = CacheCleaner(racine: racine)
        let libere = try cleaner.vider()
        XCTAssertEqual(libere, 1500)
        XCTAssertEqual(cleaner.espaceRecuperable(), 0)
        // La racine elle-meme survit : on vide, on ne supprime pas le dossier.
        XCTAssertTrue(FileManager.default.fileExists(atPath: racine.path))
    }

    // Un fichier impossible a supprimer ne doit pas faire echouer le reste :
    // vider un cache est une operation opportuniste, pas une transaction.
    func testUnEchecPartielNArretePasLeReste() throws {
        try ecrire("appA/fichier.bin", octets: 500)
        try ecrire("appB/fichier.bin", octets: 700)
        let protege = racine.appendingPathComponent("appA")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: protege.path)
        defer { try? FileManager.default.setAttributes([.immutable: false],
                                                       ofItemAtPath: protege.path) }

        let libere = try CacheCleaner(racine: racine).vider()
        XCTAssertEqual(libere, 700, "le cache supprimable devait l'etre malgre l'autre")
    }

    // Le repertoire par defaut est celui de l'utilisateur, jamais /System ni
    // /Library (spec 16.8).
    func testRacineParDefautEstLeCacheUtilisateur() {
        let chemin = CacheCleaner.racineParDefaut().path
        XCTAssertTrue(chemin.hasSuffix("/Library/Caches"))
        XCTAssertFalse(chemin.hasPrefix("/System"))
        XCTAssertFalse(chemin.hasPrefix("/Library"))
    }
}
```

- [ ] **Étape 2 : lancer pour vérifier l'échec**

```bash
cd app && swift test --filter CacheCleanerTests
```

Attendu : ÉCHEC — `CacheCleaner` n'existe pas.

- [ ] **Étape 3 : écrire `CacheCleaner`**

`app/Sources/MonitorApp/CacheCleaner.swift` :

```swift
import Foundation

/// Vide les caches de l'utilisateur, apres avoir dit combien ils pesent.
///
/// **Ce composant libere de l'espace disque, pas de la memoire.** Les deux sont
/// couramment confondus, et l'interface doit les distinguer explicitement
/// (spec 16.8) : un utilisateur qui clique ici pour desaturer sa RAM ne verra
/// aucune amelioration, et conclura que l'outil ment.
///
/// La racine est injectee, donc aucun test ne touche au vrai cache. Le defaut
/// est le cache de l'utilisateur : jamais `/System`, jamais `/Library`, qui
/// demanderaient des privileges et casseraient des composants systeme.
public struct CacheCleaner: Sendable {

    private let racine: URL
    private let fm = FileManager.default

    public init(racine: URL = CacheCleaner.racineParDefaut()) {
        self.racine = racine
    }

    public static func racineParDefaut() -> URL {
        // ~/Library/Caches, obtenu par l'API plutot qu'en composant un chemin.
        if let url = FileManager.default.urls(for: .cachesDirectory,
                                              in: .userDomainMask).first {
            return url
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Caches")
    }

    /// Somme des tailles de fichiers sous la racine. Ne supprime rien.
    ///
    /// Rendre 0 est une reponse utile : l'interface desactive alors le bouton
    /// plutot que de proposer une action sans effet.
    public func espaceRecuperable() -> Int64 {
        var total: Int64 = 0
        guard let it = fm.enumerator(at: racine,
                                     includingPropertiesForKeys: [.fileSizeKey,
                                                                  .isRegularFileKey],
                                     options: [.skipsHiddenFiles])
        else { return 0 }
        for cas in it {
            guard let url = cas as? URL,
                  let valeurs = try? url.resourceValues(forKeys: [.fileSizeKey,
                                                                 .isRegularFileKey]),
                  valeurs.isRegularFile == true,
                  let taille = valeurs.fileSize
            else { continue }
            total += Int64(taille)
        }
        return total
    }

    /// Supprime le contenu de la racine, pas la racine elle-meme.
    ///
    /// Operation opportuniste : un element verrouille ou en cours d'usage est
    /// saute, les autres sont supprimes. Echouer en bloc parce qu'une seule
    /// application tient un fichier ouvert serait inutilement rigide.
    ///
    /// - Returns: le nombre d'octets reellement liberes.
    @discardableResult
    public func vider() throws -> Int64 {
        let avant = espaceRecuperable()
        let contenu = try fm.contentsOfDirectory(at: racine,
                                                 includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])
        for element in contenu {
            try? fm.removeItem(at: element)
        }
        return avant - espaceRecuperable()
    }
}
```

- [ ] **Étape 4 : lancer les tests**

```bash
cd app && swift test --filter CacheCleanerTests
```

Attendu : SUCCÈS, 5 tests.

- [ ] **Étape 5 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorApp/CacheCleaner.swift app/Tests/MonitorAppTests/CacheCleanerTests.swift
git commit -m "feat: CacheCleaner, qui mesure avant de supprimer

Rendre 0 est une reponse utile : l'interface desactive le bouton plutot que de
proposer une action sans effet. La racine est injectee, aucun test ne touche au
vrai cache, et le defaut est celui de l'utilisateur — jamais /System."
```

---

## Tâche 6 : `SensorsReader`

**La forme de cette tâche dépend du résultat de la tâche 1.** Le coordinateur
tranche à partir du rapport d'essai et transmet sa décision dans le dispatch.
Trois formes possibles, toutes déjà argumentées :

- **Auto-extinction bornée** — `powermetrics -n N` s'arrête tout seul. Une
  authentification par session, aucun processus orphelin possible, mais les
  capteurs s'éteignent au bout de N échantillons et l'interface doit le dire.
- **Sentinelle** — un shell privilégié surveille un fichier que l'application
  supprime pour demander l'arrêt. Une authentification, arrêt propre, mais un
  shell de plus et un fichier d'état à nettoyer.
- **Seconde authentification** — un dialogue à l'allumage, un à l'extinction.
  Le plus simple, le plus lourd à l'usage.

Quelle que soit la forme retenue, ces exigences tiennent :

- `SensorsReader` vit dans `MonitorApp` et reçoit son lanceur par injection :
  **aucun test ne demande de privilèges ni ne lance `powermetrics`.**
- L'analyse du flux est une **fonction pure et testée séparément**, sur des
  extraits capturés à l'étape 1 de la tâche 1. C'est la partie qui casse quand
  Apple change son format, et elle doit être testable sans privilèges.
- Tant que les capteurs ne sont pas activés, `SensorsSample.available` reste
  `false` et les trois valeurs sont `nil` — jamais des zéros (spec §4.2).
- Une valeur qu'on n'a pas su analyser vaut `nil`, pas zéro.
- L'application ne doit **jamais** laisser un `powermetrics` root derrière elle.
  Si la forme retenue ne peut pas le garantir dans le cas d'un `kill -9` de
  l'application, le rapport doit le dire explicitement plutôt que de le taire.

---

## Tâche 7 : les vues

**Fichiers :**
- Créer : `app/Sources/MonitorMac/ActionBarView.swift`
- Modifier : `app/Sources/MonitorMac/ProcessListView.swift`

- [ ] **Étape 1 : la barre d'actions**

Trois boutons, et une phrase pour le swap qui n'en a pas.

- **Libérer la mémoire** — confirmation nommant `purge` et prévenant que le
  mot de passe administrateur sera demandé.
- **Vider les caches** — affiche l'espace récupérable mesuré (« 1,2 Go ») et
  reste **désactivé si la mesure vaut zéro**. La confirmation doit dire ce que
  l'action ne fait pas : « libère de l'espace disque, pas de la mémoire ».
- **Capteurs** — allume ou éteint selon la forme retenue en tâche 6.
- Sous la jauge SWAP, une phrase constante : macOS n'offre aucun moyen de
  libérer le swap ; seule la baisse de pression mémoire y contribue, et le swap
  déjà alloué ne rétrécit généralement qu'au redémarrage (spec §16.8).

L'espace récupérable se mesure **hors du fil principal** : parcourir
`~/Library/Caches` peut prendre plusieurs secondes.

- [ ] **Étape 2 : le bouton d'arrêt dans la liste**

Chaque ligne porte, dans cet ordre de priorité :

1. cadenas « processus protégé » si `isProtected` ;
2. cadenas « ne vous appartient pas » si `!isOwned` ;
3. sinon, un bouton **Arrêter**.

Les deux cadenas se cumulent avec la marque de coupable : un processus protégé
peut parfaitement être celui qui pèse.

Le clic ouvre une confirmation nommant le processus et son PID, puis appelle
`KillAction.reelle().arreter(...)` **hors du fil principal** (l'escalade dort
3 secondes). Chaque `Refus` a sa phrase :

| Refus | Phrase |
|---|---|
| `pidRecycle` | « Ce PID a été réattribué à un autre processus depuis l'affichage. La liste a été rafraîchie. » |
| `disparu` | « Ce processus s'est déjà terminé. » |
| `protege` | « Processus protégé : son arrêt casserait la session ou le système. » |
| `nonPossede` | « Ce processus ne vous appartient pas. Pour l'arrêter : `sudo kill <pid>` dans un terminal. » |
| `soiMeme` | « C'est le processus de cette application. » |

Le cas `nonPossede` **nomme la commande à taper** : refuser sans dire comment
faire autrement laisserait l'utilisateur devant une boucle de crash qu'il voit
et ne peut pas arrêter.

- [ ] **Étape 3 : vérifier la compilation, puis commiter**

```bash
cd app && swift build && swift test
```

---

## Tâche 8 : assemblage et vérification

- [ ] **Étape 1** : câbler `ActionBarView` dans `ContentView`, sous la liste.
- [ ] **Étape 2** : `swift test` et `bash tests/run_tests.sh` — les deux verts.
- [ ] **Étape 3** : `./make_app.sh && open "Monitor Mac.app"`.
- [ ] **Étape 4 — vérification manuelle, à consigner** :
  - le bouton « vider les caches » affiche une taille plausible, et est
    désactivé si elle vaut zéro ;
  - « libérer la mémoire » demande le mot de passe une fois et fait bouger la
    jauge mémoire ;
  - un processus root affiche un cadenas, pas un bouton ;
  - arrêter un processus à soi fonctionne (lancer `sleep 600` dans un terminal
    et l'arrêter depuis l'application) ;
  - après avoir quitté l'application, `pgrep -fl powermetrics` ne rend rien.

## Ce que ce jalon ne fait pas

Pas d'alertes, pas de détection de boucle de crash, pas d'historique sur disque,
pas d'export : jalon 3. Aucune élévation de privilèges pour arrêter un
processus, par décision explicite (spec §16.9).
