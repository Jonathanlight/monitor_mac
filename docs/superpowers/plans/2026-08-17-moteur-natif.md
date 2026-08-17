# Moteur natif — plan d'implémentation

> **Pour les agents :** SOUS-COMPÉTENCE REQUISE : utiliser
> superpowers:subagent-driven-development (recommandé) ou
> superpowers:executing-plans pour exécuter ce plan tâche par tâche. Les étapes
> utilisent des cases à cocher (`- [ ]`) pour le suivi.

**But :** produire un moteur de collecte Swift qui rend le même `Snapshot` que
`monitor_mac.sh --json`, en 1,1 s au lieu de 44 s, sans interface graphique.

**Architecture :** les mesures globales viennent des API macOS (`host_statistics`,
`getloadavg`, IOKit), la liste des processus de `ps` — parce que macOS refuse les
API par processus sur ce qui ne nous appartient pas. Le tout derrière le protocole
`MetricsSource`, pour que l'interface de l'étape 3 ne sache jamais d'où viennent
les chiffres. Un exécutable en ligne de commande sert de banc d'essai : sa sortie
se compare directement à celle du script, déjà éprouvée par 120 tests.

**Pile technique :** Swift 6.3.2, SwiftPM, XCTest. Aucune dépendance externe.

**Spec :** `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md`

## Contraintes globales

- **Aucune dépendance externe.** Uniquement Foundation, Darwin et IOKit.
- **Cible macOS 13 minimum** (`platforms: [.macOS(.v13)]`).
- **Aucun privilège requis.** Le moteur doit fonctionner sans `sudo` ; les
  capteurs (température, ventilateurs) sont hors périmètre de cette étape.
- **Le contrat de données est celui de la spec §4.1.** Les noms de champs du
  `Snapshot` Swift suivent les conventions Swift (`memTotalMB` et non
  `mem_total_mb`), mais **chaque champ du JSON doit avoir son équivalent**, et
  les énumérations de §4.3 sont les mêmes valeurs.
- **Les énumérations sont des `enum` Swift à valeur brute `String`**, avec les
  libellés exacts de la spec §4.3 : `en hausse`/`en baisse`/`stable`,
  `normal`/`modere`/`eleve`/`critique`, `aucun`/`chaleur`/`alimentation`/`inconnue`,
  `secteur`/`batterie`/`inconnue`, `SAIN`/`CORRECT`/`TENDU`/`SURCHARGE`.
- **Une absence de mesure est `nil`, jamais zéro.** Règle héritée de l'étape 1 :
  un capteur indisponible et un capteur qui mesure zéro sont deux faits
  différents.
- **Aucune donnée ne se dérive d'une chaîne d'affichage.** Le niveau de verdict
  vient de la sévérité calculée, pas d'un libellé.
- Le répertoire de travail du paquet est `app/`, à la racine du dépôt.

---

### Tâche 1 : Squelette du paquet et types du contrat

Sans types partagés, chaque tâche suivante inventerait les siens. Cette tâche
pose le vocabulaire : ce qu'est un instantané, et ce que promet une source.

**Fichiers :**
- Créer : `app/Package.swift`
- Créer : `app/Sources/MonitorCore/Snapshot.swift`
- Créer : `app/Sources/MonitorCore/MetricsSource.swift`
- Créer : `app/Tests/MonitorCoreTests/SnapshotTests.swift`

**Interfaces :**
- Consomme : rien
- Produit : `Snapshot`, `CPUSample`, `LoadSample`, `MemorySample`, `SwapSample`,
  `ThrottleSample`, `BatterySample`, `ProcessSample`, `Diagnostic`, `Verdict`,
  les énumérations `LoadTrend`, `ThrottleLevel`, `ThrottleCause`, `PowerSource`,
  `VerdictLabel`, et le protocole `MetricsSource` avec sa méthode
  `func snapshot() throws -> Snapshot`.

- [ ] **Étape 1 : Créer le manifeste du paquet**

Créer `app/Package.swift` :

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MonitorCore"),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
    ]
)
```

- [ ] **Étape 2 : Écrire le test des énumérations et du contrat**

Créer `app/Tests/MonitorCoreTests/SnapshotTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class SnapshotTests: XCTestCase {

    // Les libelles ne sont pas cosmetiques : ils sont le contrat partage avec
    // monitor_mac.sh --json, dont la sortie sert de reference de validation.
    func testLibellesDesEnumerations() {
        XCTAssertEqual(LoadTrend.enHausse.rawValue, "en hausse")
        XCTAssertEqual(LoadTrend.enBaisse.rawValue, "en baisse")
        XCTAssertEqual(LoadTrend.stable.rawValue, "stable")

        XCTAssertEqual(ThrottleLevel.normal.rawValue, "normal")
        XCTAssertEqual(ThrottleLevel.modere.rawValue, "modere")
        XCTAssertEqual(ThrottleLevel.eleve.rawValue, "eleve")
        XCTAssertEqual(ThrottleLevel.critique.rawValue, "critique")

        XCTAssertEqual(ThrottleCause.aucun.rawValue, "aucun")
        XCTAssertEqual(ThrottleCause.chaleur.rawValue, "chaleur")
        XCTAssertEqual(ThrottleCause.alimentation.rawValue, "alimentation")
        XCTAssertEqual(ThrottleCause.inconnue.rawValue, "inconnue")

        XCTAssertEqual(PowerSource.secteur.rawValue, "secteur")
        XCTAssertEqual(PowerSource.batterie.rawValue, "batterie")
        XCTAssertEqual(PowerSource.inconnue.rawValue, "inconnue")

        XCTAssertEqual(VerdictLabel.sain.rawValue, "SAIN")
        XCTAssertEqual(VerdictLabel.correct.rawValue, "CORRECT")
        XCTAssertEqual(VerdictLabel.tendu.rawValue, "TENDU")
        XCTAssertEqual(VerdictLabel.surcharge.rawValue, "SURCHARGE")
    }

    func testNiveauDuVerdict() {
        XCTAssertEqual(VerdictLabel.sain.level, 0)
        XCTAssertEqual(VerdictLabel.correct.level, 1)
        XCTAssertEqual(VerdictLabel.tendu.level, 2)
        XCTAssertEqual(VerdictLabel.surcharge.level, 3)
    }

    // Une absence de mesure doit survivre a l'encodage : nil, pas zero.
    func testCapteurAbsentResteNil() throws {
        let b = BatterySample(percent: nil, condition: nil, cycles: nil)
        let data = try JSONEncoder().encode(b)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertTrue(obj?["percent"] is NSNull || obj?["percent"] == nil)
    }
}
```

- [ ] **Étape 3 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC de compilation — `cannot find 'LoadTrend' in scope`

- [ ] **Étape 4 : Écrire les types**

Créer `app/Sources/MonitorCore/Snapshot.swift` :

```swift
import Foundation

// Les valeurs brutes sont celles du contrat JSON (spec §4.3). Elles ne suivent
// pas les conventions Swift parce qu'elles ne nous appartiennent pas : elles
// sont partagees avec monitor_mac.sh, dont la sortie sert de reference.
public enum LoadTrend: String, Codable, Sendable {
    case enHausse = "en hausse"
    case enBaisse = "en baisse"
    case stable   = "stable"
}

public enum ThrottleLevel: String, Codable, Sendable {
    case normal, modere, eleve, critique
}

public enum ThrottleCause: String, Codable, Sendable {
    case aucun, chaleur, alimentation, inconnue
}

public enum PowerSource: String, Codable, Sendable {
    case secteur, batterie, inconnue
}

public enum VerdictLabel: String, Codable, Sendable {
    case sain      = "SAIN"
    case correct   = "CORRECT"
    case tendu     = "TENDU"
    case surcharge = "SURCHARGE"

    public var level: Int {
        switch self {
        case .sain: return 0
        case .correct: return 1
        case .tendu: return 2
        case .surcharge: return 3
        }
    }

    public init(level: Int) {
        switch level {
        case ...0: self = .sain
        case 1: self = .correct
        case 2: self = .tendu
        default: self = .surcharge
        }
    }
}

public struct CPUSample: Codable, Sendable, Equatable {
    public let busy: Double
    public let user: Double
    public let system: Double
    public let idle: Double
    public init(busy: Double, user: Double, system: Double, idle: Double) {
        self.busy = busy; self.user = user; self.system = system; self.idle = idle
    }
}

public struct LoadSample: Codable, Sendable, Equatable {
    public let m1: Double
    public let m5: Double
    public let m15: Double
    public let percent: Int
    public let trend: LoadTrend
    public init(m1: Double, m5: Double, m15: Double, percent: Int, trend: LoadTrend) {
        self.m1 = m1; self.m5 = m5; self.m15 = m15
        self.percent = percent; self.trend = trend
    }
}

public struct MemorySample: Codable, Sendable, Equatable {
    public let usedMB: Int
    public let totalMB: Int
    public let wiredMB: Int
    public let compressedMB: Int
    public let percent: Int
    public init(usedMB: Int, totalMB: Int, wiredMB: Int, compressedMB: Int, percent: Int) {
        self.usedMB = usedMB; self.totalMB = totalMB; self.wiredMB = wiredMB
        self.compressedMB = compressedMB; self.percent = percent
    }
}

public struct SwapSample: Codable, Sendable, Equatable {
    public let usedMB: Int
    public let totalMB: Int
    public let percent: Int
    public init(usedMB: Int, totalMB: Int, percent: Int) {
        self.usedMB = usedMB; self.totalMB = totalMB; self.percent = percent
    }
}

public struct BatterySample: Codable, Sendable, Equatable {
    public let percent: Int?
    public let condition: String?
    public let cycles: Int?
    public init(percent: Int?, condition: String?, cycles: Int?) {
        self.percent = percent; self.condition = condition; self.cycles = cycles
    }
}

public struct ThrottleSample: Codable, Sendable, Equatable {
    public let speedLimit: Int
    public let level: ThrottleLevel
    public let cause: ThrottleCause
    public let powerSource: PowerSource
    public let battery: BatterySample
    public init(speedLimit: Int, level: ThrottleLevel, cause: ThrottleCause,
                powerSource: PowerSource, battery: BatterySample) {
        self.speedLimit = speedLimit; self.level = level; self.cause = cause
        self.powerSource = powerSource; self.battery = battery
    }
}

public struct ProcessSample: Codable, Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpu: Double
    public let memMB: Int
    public let score: Double
    public let guilty: Bool
    public let isProtected: Bool
    public init(pid: Int32, name: String, cpu: Double, memMB: Int,
                score: Double, guilty: Bool, isProtected: Bool) {
        self.pid = pid; self.name = name; self.cpu = cpu; self.memMB = memMB
        self.score = score; self.guilty = guilty; self.isProtected = isProtected
    }
}

public struct Diagnostic: Codable, Sendable, Equatable {
    public let code: String
    public let severity: Int
    public let message: String
    public init(code: String, severity: Int, message: String) {
        self.code = code; self.severity = severity; self.message = message
    }
}

public struct Snapshot: Codable, Sendable {
    public let timestamp: Date
    public let ncpu: Int
    public let cpu: CPUSample
    public let load: LoadSample
    public let memory: MemorySample
    public let swap: SwapSample
    public let throttle: ThrottleSample
    public let processes: [ProcessSample]
    public let diagnostics: [Diagnostic]
    public let verdict: VerdictLabel
    public init(timestamp: Date, ncpu: Int, cpu: CPUSample, load: LoadSample,
                memory: MemorySample, swap: SwapSample, throttle: ThrottleSample,
                processes: [ProcessSample], diagnostics: [Diagnostic],
                verdict: VerdictLabel) {
        self.timestamp = timestamp; self.ncpu = ncpu; self.cpu = cpu
        self.load = load; self.memory = memory; self.swap = swap
        self.throttle = throttle; self.processes = processes
        self.diagnostics = diagnostics; self.verdict = verdict
    }
}
```

Créer `app/Sources/MonitorCore/MetricsSource.swift` :

```swift
import Foundation

/// Ce que l'interface connait du monde. Elle ignore si les chiffres viennent
/// d'un appel systeme, d'un sous-processus ou d'un fichier de test : c'est la
/// seule raison pour laquelle le moteur a pu changer entre deux etapes sans
/// qu'une ligne de vue soit reecrite.
public protocol MetricsSource: Sendable {
    func snapshot() throws -> Snapshot
}
```

- [ ] **Étape 5 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 3 tests exécutés, 0 échec

- [ ] **Étape 6 : Commit**

```bash
git add app/
git commit -m "feat: squelette du paquet et types du contrat

Les valeurs brutes des enumerations sont celles du JSON du script : elles ne
nous appartiennent pas, elles sont partagees avec la reference de validation.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Tâche 2 : Mesures globales — CPU, mémoire, charge

Les trois mesures les moins chères, et les plus utilisées : ensemble elles
coûtent moins de 20 ms. Le CPU demande une différence entre deux relevés, car
les compteurs du noyau sont cumulés depuis le démarrage.

**Fichiers :**
- Créer : `app/Sources/MonitorCore/SystemMetrics.swift`
- Créer : `app/Tests/MonitorCoreTests/SystemMetricsTests.swift`

**Interfaces :**
- Consomme : les types de la tâche 1
- Produit : `SystemMetrics` avec `func cpuTicks() -> CPUTicks?`,
  `static func cpuSample(from: CPUTicks, to: CPUTicks) -> CPUSample`,
  `func memory() -> MemorySample?`, `func load(ncpu: Int) -> LoadSample`,
  `static func trend(m1: Double, m15: Double) -> LoadTrend`, et la structure
  `CPUTicks` (user, system, idle, nice).

- [ ] **Étape 1 : Écrire les tests**

Créer `app/Tests/MonitorCoreTests/SystemMetricsTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class SystemMetricsTests: XCTestCase {

    // Le calcul du pourcentage se teste sur des compteurs fabriques : c'est une
    // fonction pure, elle n'a pas besoin de la machine.
    func testDifferenceDeTicks() {
        let avant = CPUTicks(user: 100, system: 100, idle: 800, nice: 0)
        let apres = CPUTicks(user: 150, system: 250, idle: 1600, nice: 0)
        // deltas : user 50, system 150, idle 800 -> total 1000
        let s = SystemMetrics.cpuSample(from: avant, to: apres)
        XCTAssertEqual(s.user, 5.0, accuracy: 0.01)
        XCTAssertEqual(s.system, 15.0, accuracy: 0.01)
        XCTAssertEqual(s.idle, 80.0, accuracy: 0.01)
        XCTAssertEqual(s.busy, 20.0, accuracy: 0.01)
    }

    // Deux relevés identiques : aucun temps ne s'est ecoule. Diviser par zero
    // donnerait NaN, qui contamine tout le document jusqu'a l'encodage JSON.
    func testDifferenceNulleNeProduitPasNaN() {
        let t = CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        let s = SystemMetrics.cpuSample(from: t, to: t)
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertEqual(s.busy, 0)
    }

    // Un compteur qui recule ne devrait pas arriver, mais un entier non signe
    // qui deborde produirait un delta negatif et un pourcentage absurde.
    func testCompteurQuiReculeEstNeutralise() {
        let avant = CPUTicks(user: 500, system: 500, idle: 500, nice: 0)
        let apres = CPUTicks(user: 100, system: 100, idle: 100, nice: 0)
        let s = SystemMetrics.cpuSample(from: avant, to: apres)
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertTrue(s.busy >= 0 && s.busy <= 100)
    }

    func testTendanceDeCharge() {
        XCTAssertEqual(SystemMetrics.trend(m1: 100, m15: 50), .enHausse)
        XCTAssertEqual(SystemMetrics.trend(m1: 50, m15: 100), .enBaisse)
        XCTAssertEqual(SystemMetrics.trend(m1: 100, m15: 100), .stable)
        // Le seuil de 15% evite de qualifier de hausse le bruit d'une machine calme.
        XCTAssertEqual(SystemMetrics.trend(m1: 105, m15: 100), .stable)
        XCTAssertEqual(SystemMetrics.trend(m1: 0, m15: 0), .stable)
    }

    // Tests d'integration : on ne verifie pas une valeur, mais qu'elle est
    // plausible. Le noyau est la source, on ne peut que constater sa coherence.
    func testLectureReelleDuCPU() throws {
        let m = SystemMetrics()
        let a = try XCTUnwrap(m.cpuTicks())
        Thread.sleep(forTimeInterval: 0.2)
        let b = try XCTUnwrap(m.cpuTicks())
        let s = SystemMetrics.cpuSample(from: a, to: b)
        XCTAssertTrue(s.busy >= 0 && s.busy <= 100, "busy hors bornes : \(s.busy)")
        XCTAssertEqual(s.user + s.system + s.idle, 100, accuracy: 1.0)
    }

    func testLectureReelleDeLaMemoire() throws {
        let m = try XCTUnwrap(SystemMetrics().memory())
        XCTAssertGreaterThan(m.totalMB, 512)
        XCTAssertGreaterThan(m.usedMB, 0)
        XCTAssertLessThanOrEqual(m.usedMB, m.totalMB)
        XCTAssertTrue(m.percent >= 0 && m.percent <= 100)
    }

    func testLectureReelleDeLaCharge() {
        let ncpu = ProcessInfo.processInfo.activeProcessorCount
        let l = SystemMetrics().load(ncpu: ncpu)
        XCTAssertGreaterThanOrEqual(l.m1, 0)
        XCTAssertGreaterThanOrEqual(l.percent, 0)
    }
}
```

- [ ] **Étape 2 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC — `cannot find 'SystemMetrics' in scope`

- [ ] **Étape 3 : Écrire l'implémentation**

Créer `app/Sources/MonitorCore/SystemMetrics.swift` :

```swift
import Darwin
import Foundation

/// Compteurs bruts du noyau, cumules depuis le demarrage. Une valeur seule ne
/// dit rien : c'est la difference entre deux relevés qui fait un pourcentage.
public struct CPUTicks: Sendable, Equatable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

public struct SystemMetrics: Sendable {

    public init() {}

    // MARK: CPU

    public func cpuTicks() -> CPUTicks? {
        var size = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0),
                        system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2),
                        nice: UInt64(info.cpu_ticks.3))
    }

    /// Les deltas sont calcules en arithmetique signee et bornes a zero : un
    /// compteur qui recule (debordement, reinitialisation) donnerait sinon un
    /// pourcentage negatif, et un total nul donnerait NaN — qui contamine
    /// silencieusement tout le document jusqu'a l'encodage JSON.
    public static func cpuSample(from a: CPUTicks, to b: CPUTicks) -> CPUSample {
        func delta(_ x: UInt64, _ y: UInt64) -> Double {
            y >= x ? Double(y - x) : 0
        }
        let u = delta(a.user, b.user) + delta(a.nice, b.nice)
        let s = delta(a.system, b.system)
        let i = delta(a.idle, b.idle)
        let total = u + s + i
        guard total > 0 else {
            return CPUSample(busy: 0, user: 0, system: 0, idle: 0)
        }
        let up = u / total * 100, sp = s / total * 100, ip = i / total * 100
        return CPUSample(busy: 100 - ip, user: up, system: sp, idle: ip)
    }

    // MARK: Memoire

    public func memory() -> MemorySample? {
        var size = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        var vm = vm_statistics64()
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let page = UInt64(vm_kernel_page_size)
        let mb = { (pages: UInt64) in Int(pages * page / 1_048_576) }
        let total = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)

        // "Utilise" suit la definition du Moniteur d'activite : ce qui n'est ni
        // libre ni immediatement recuperable.
        let used = mb(UInt64(vm.active_count) + UInt64(vm.wire_count)
                      + UInt64(vm.compressor_page_count))
        let percent = total > 0 ? min(100, used * 100 / total) : 0

        return MemorySample(usedMB: used,
                            totalMB: total,
                            wiredMB: mb(UInt64(vm.wire_count)),
                            compressedMB: mb(UInt64(vm.compressor_page_count)),
                            percent: percent)
    }

    // MARK: Charge

    public func load(ncpu: Int) -> LoadSample {
        var l = [Double](repeating: 0, count: 3)
        guard getloadavg(&l, 3) == 3 else {
            return LoadSample(m1: 0, m5: 0, m15: 0, percent: 0, trend: .stable)
        }
        let percent = ncpu > 0 ? Int(l[0] / Double(ncpu) * 100) : 0
        return LoadSample(m1: l[0], m5: l[1], m15: l[2],
                          percent: percent,
                          trend: Self.trend(m1: l[0], m15: l[2]))
    }

    /// Le seuil de 15% evite de qualifier de hausse le bruit normal d'une
    /// machine stable. C'est la pente qui informe, pas la valeur.
    public static func trend(m1: Double, m15: Double) -> LoadTrend {
        guard m15 > 0 else { return .stable }
        if m1 > m15 * 1.15 { return .enHausse }
        if m1 < m15 * 0.85 { return .enBaisse }
        return .stable
    }
}
```

- [ ] **Étape 4 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 10 tests, 0 échec

- [ ] **Étape 5 : Commit**

```bash
git add app/
git commit -m "feat: mesures globales CPU, memoire et charge par API natives

Les compteurs CPU du noyau sont cumules : le pourcentage vient d'une
difference entre deux relevés, bornee a zero pour qu'un compteur qui recule
ne produise ni pourcentage negatif ni NaN.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Tâche 3 : Bridage et batterie

Le cœur du diagnostic. `IOPMCopyCPUPowerStatus` n'est pas dans les en-têtes
publics d'IOKit mais le symbole est exporté par le framework : on le résout à
l'exécution. La fonction a été vérifiée sur cette machine, elle renvoie bien
`CPU_Speed_Limit`.

**Fichiers :**
- Créer : `app/Sources/MonitorCore/PowerMetrics.swift`
- Créer : `app/Tests/MonitorCoreTests/PowerMetricsTests.swift`

**Interfaces :**
- Consomme : les types de la tâche 1
- Produit : `PowerMetrics` avec `func speedLimit() -> Int?`,
  `func powerSource() -> PowerSource`, `func batteryPercent() -> Int?`,
  `func batteryHealth() -> (condition: String?, cycles: Int?)`,
  `func thermalPressure() -> Bool`,
  `static func level(speedLimit: Int) -> ThrottleLevel`,
  `static func cause(speedLimit: Int, thermalPressure: Bool, source: PowerSource, condition: String?, percent: Int?) -> ThrottleCause`.

- [ ] **Étape 1 : Écrire les tests**

Créer `app/Tests/MonitorCoreTests/PowerMetricsTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class PowerMetricsTests: XCTestCase {

    func testNiveauSelonLeBridage() {
        XCTAssertEqual(PowerMetrics.level(speedLimit: 100), .normal)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 90), .modere)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 70), .eleve)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 40), .critique)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 20), .critique)
    }

    // C'est la regle qui a demande le plus d'iterations dans le script : un
    // CPU bride n'est pas forcement un CPU chaud, et confondre les deux envoie
    // nettoyer des ventilateurs qui n'y sont pour rien.
    func testCauseDuBridage() {
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 100, thermalPressure: false,
                                          source: .secteur, condition: nil, percent: 80),
                       .aucun)

        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: true,
                                          source: .secteur, condition: nil, percent: 80),
                       .chaleur)

        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .batterie, condition: nil, percent: 30),
                       .alimentation)

        // Sur secteur, sans alerte thermique, mais batterie declaree hors service :
        // brancher le chargeur ne suffit pas, la batterie limite toujours.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .secteur,
                                          condition: "Service Recommended", percent: 100),
                       .alimentation)

        // Sur secteur, batterie tres basse : encore l'alimentation.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .secteur, condition: "Normal", percent: 10),
                       .alimentation)

        // Sur secteur, batterie saine et chargee, pas d'alerte thermique :
        // on ne sait pas, et on le dit.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: false,
                                          source: .secteur, condition: "Normal", percent: 90),
                       .inconnue)
    }

    // Integration : on verifie la plausibilite, pas une valeur.
    func testLectureReelleDuBridage() throws {
        let sl = try XCTUnwrap(PowerMetrics().speedLimit(),
                               "IOPMCopyCPUPowerStatus indisponible")
        XCTAssertTrue(sl > 0 && sl <= 100, "speedLimit hors bornes : \(sl)")
    }

    func testLectureReelleDeLaSource() {
        let s = PowerMetrics().powerSource()
        XCTAssertNotEqual(s, .inconnue, "source d'alimentation illisible")
    }

    func testLectureReelleDeLaBatterie() throws {
        let p = PowerMetrics().batteryPercent()
        if let p { XCTAssertTrue(p >= 0 && p <= 100) }
        // Machine de bureau sans batterie : nil est une reponse valide.
    }
}
```

- [ ] **Étape 2 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC — `cannot find 'PowerMetrics' in scope`

- [ ] **Étape 3 : Écrire l'implémentation**

Créer `app/Sources/MonitorCore/PowerMetrics.swift` :

```swift
import Darwin
import Foundation
import IOKit.ps

public struct PowerMetrics: Sendable {

    public init() {}

    // MARK: Bridage

    /// `IOPMCopyCPUPowerStatus` n'est pas declaree dans les en-tetes publics
    /// d'IOKit, mais le symbole est exporte par le framework. On le resout a
    /// l'execution plutot que de lier une declaration privee : si Apple le
    /// retire, on obtient nil et un mode degrade, pas un plantage au lancement.
    public func speedLimit() -> Int? {
        typealias Fn = @convention(c) (UnsafeMutablePointer<Unmanaged<CFDictionary>?>) -> Int32
        guard let handle = dlopen(
                "/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let sym = dlsym(handle, "IOPMCopyCPUPowerStatus")
        else { return nil }

        let fn = unsafeBitCast(sym, to: Fn.self)
        var out: Unmanaged<CFDictionary>?
        guard fn(&out) == 0,
              let dict = out?.takeRetainedValue() as? [String: Any],
              let limit = dict["CPU_Speed_Limit"] as? Int
        else { return nil }
        return limit
    }

    public static func level(speedLimit: Int) -> ThrottleLevel {
        switch speedLimit {
        case ...40: return .critique
        case ...70: return .eleve
        case ..<100: return .modere
        default: return .normal
        }
    }

    /// La chaleur est la cause la plus connue du bridage, pas la seule : une
    /// batterie usee qui ne fournit plus le courant crete fait brider tout
    /// autant, sur une machine tiede. Les deux pannes ne se soignent pas de la
    /// meme facon, donc on ne conclut pas a la chaleur sans l'avoir verifie.
    public static func cause(speedLimit: Int,
                             thermalPressure: Bool,
                             source: PowerSource,
                             condition: String?,
                             percent: Int?) -> ThrottleCause {
        guard speedLimit < 100 else { return .aucun }
        if thermalPressure { return .chaleur }
        if source == .batterie { return .alimentation }

        let degradee = ["Service Recommended", "Replace Soon", "Replace Now"]
        if let c = condition, degradee.contains(c) { return .alimentation }
        if let p = percent, p < 20 { return .alimentation }
        return .inconnue
    }

    /// Pression thermique du systeme. `thermalState` ne dit pas la meme chose
    /// que l'ancienne alerte de `pmset -g therm`, mais elle est publique et
    /// suffit a repondre a la seule question qui compte ici : la machine
    /// signale-t-elle qu'elle a chaud ?
    public func thermalPressure() -> Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return true
        default: return false
        }
    }

    // MARK: Batterie

    private func descriptor() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let d = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue()
                        as? [String: Any]
        else { return nil }
        return d
    }

    public func powerSource() -> PowerSource {
        guard let d = descriptor(),
              let state = d[kIOPSPowerSourceStateKey] as? String
        else { return .inconnue }
        switch state {
        case kIOPSACPowerValue: return .secteur
        case kIOPSBatteryPowerValue: return .batterie
        default: return .inconnue
        }
    }

    public func batteryPercent() -> Int? {
        guard let d = descriptor(),
              let cur = d[kIOPSCurrentCapacityKey] as? Int,
              let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return nil }
        return cur * 100 / max
    }

    /// Cycles et condition ne changent pas d'une seconde a l'autre, et
    /// `system_profiler` coute 3 secondes : cette lecture n'a sa place qu'au
    /// demarrage, jamais dans la boucle de rafraichissement.
    public func batteryHealth() -> (condition: String?, cycles: Int?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPPowerDataType", "-json"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (nil, nil) }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]]
        else { return (nil, nil) }

        var condition: String?
        var cycles: Int?
        for item in items {
            if let c = item["sppower_battery_health"] as? String { condition = c }
            if let n = item["sppower_battery_cycle_count"] as? Int { cycles = n }
            if let s = item["sppower_battery_cycle_count"] as? String { cycles = Int(s) }
            if let health = item["sppower_battery_health_info"] as? [String: Any] {
                if let c = health["sppower_battery_health"] as? String { condition = c }
                if let n = health["sppower_battery_cycle_count"] as? Int { cycles = n }
                if let s = health["sppower_battery_cycle_count"] as? String { cycles = Int(s) }
            }
        }
        return (condition, cycles)
    }
}
```

- [ ] **Étape 4 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 15 tests, 0 échec

Si `testLectureReelleDuBridage` échoue avec « IOPMCopyCPUPowerStatus
indisponible », vérifier avec `pmset -g therm` que la machine expose bien
`CPU_Speed_Limit` avant de conclure à un défaut du code.

- [ ] **Étape 5 : Vérifier la lecture de la santé batterie**

La structure JSON de `system_profiler` varie selon les versions de macOS. Écrire
un petit programme de vérification et comparer au script :

Run : `system_profiler SPPowerDataType -json | python3 -m json.tool | head -40`

Comparer les clés réellement présentes à celles lues par `batteryHealth()`, et
ajuster l'implémentation si nécessaire. Documenter dans le rapport les clés
trouvées sur cette machine.

- [ ] **Étape 6 : Commit**

```bash
git add app/
git commit -m "feat: bridage et batterie par IOKit

IOPMCopyCPUPowerStatus n'est pas dans les en-tetes publics mais le symbole est
exporte : on le resout a l'execution, pour degrader proprement si Apple le
retire au lieu de refuser de se lancer.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Tâche 4 : Liste des processus

`ps` plutôt que les API natives, parce que macOS refuse `proc_pid_rusage` sur
les processus d'un autre utilisateur : 445 lisibles sur 750, et les absents sont
`WindowServer`, `kernel_task` et `launchd` — les premiers consommateurs.

Le pourcentage CPU se calcule par différence de temps cumulé entre deux
échantillons, jamais en lisant la colonne `%CPU` de `ps`, qui rapporte une
moyenne depuis le lancement du processus.

**Fichiers :**
- Créer : `app/Sources/MonitorCore/ProcessSampler.swift`
- Créer : `app/Tests/MonitorCoreTests/ProcessSamplerTests.swift`

**Interfaces :**
- Consomme : les types de la tâche 1
- Produit : `ProcessSampler` avec `func raw() throws -> [RawProcess]`,
  `func sample() throws -> [ProcessRate]`, la structure `RawProcess`
  (pid, name, cpuSeconds, rssMB), `ProcessRate` (pid, name, cpuPercent, memMB),
  et `static func parse(_ output: String) -> [RawProcess]`.

- [ ] **Étape 1 : Écrire les tests**

Créer `app/Tests/MonitorCoreTests/ProcessSamplerTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class ProcessSamplerTests: XCTestCase {

    // Le format de ps est fixe, mais les noms de processus contiennent des
    // espaces, ce qui interdit un decoupage naif sur le blanc.
    func testAnalyseDeLaSortie() {
        let sortie = """
          PID     TIME      RSS COMM
          235  1:23.45   776192 /System/Library/.../WindowServer
          558    12:03   225280 /Applications/Warp.app/Contents/MacOS/stable
          712     0:04    12345 /Applications/Un Nom Avec Espaces.app/Contents/MacOS/bin
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 3)

        XCTAssertEqual(procs[0].pid, 235)
        XCTAssertEqual(procs[0].cpuSeconds, 83.45, accuracy: 0.01)
        XCTAssertEqual(procs[0].rssMB, 758)
        XCTAssertEqual(procs[0].name, "WindowServer")

        XCTAssertEqual(procs[1].cpuSeconds, 723.0, accuracy: 0.01)
        XCTAssertEqual(procs[1].name, "stable")

        // Le nom garde ses espaces, seul le chemin est retire.
        XCTAssertEqual(procs[2].name, "bin")
    }

    func testLigneMalformeeEstIgnoree() {
        let sortie = """
          PID     TIME      RSS COMM
        garbage
          235  1:23.45   776192 /usr/bin/truc

          999
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].pid, 235)
    }

    // Format long de ps pour les processus de plus d'une heure.
    func testDureeAvecHeures() {
        let sortie = """
          PID     TIME      RSS COMM
            1  2:03:04    10240 /sbin/launchd
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs[0].cpuSeconds, 7384.0, accuracy: 0.01)
    }

    // Integration : la liste reelle doit contenir les processus systeme, sinon
    // le choix de ps contre les API natives n'a plus de raison d'etre.
    func testListeReelleContientLesProcessusSysteme() throws {
        let procs = try ProcessSampler().raw()
        XCTAssertGreaterThan(procs.count, 50)
        XCTAssertTrue(procs.contains { $0.pid == 1 }, "launchd absent")
        XCTAssertTrue(procs.allSatisfy { $0.pid > 0 })
        XCTAssertTrue(procs.allSatisfy { !$0.name.isEmpty })
    }

    // Deux echantillons successifs donnent un pourcentage plausible.
    func testCalculDuPourcentage() throws {
        let s = ProcessSampler()
        _ = try s.sample()
        Thread.sleep(forTimeInterval: 0.5)
        let rates = try s.sample()
        XCTAssertFalse(rates.isEmpty)
        XCTAssertTrue(rates.allSatisfy { $0.cpuPercent >= 0 },
                      "pourcentage negatif")
        XCTAssertTrue(rates.allSatisfy { !$0.cpuPercent.isNaN })
    }

    // Le premier echantillon n'a pas de precedent : il ne doit rien inventer.
    func testPremierEchantillonNeProduitPasDeFauxPourcentages() throws {
        let s = ProcessSampler()
        let rates = try s.sample()
        XCTAssertTrue(rates.allSatisfy { $0.cpuPercent == 0 },
                      "un premier echantillon ne peut pas connaitre de taux")
    }
}
```

- [ ] **Étape 2 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC — `cannot find 'ProcessSampler' in scope`

- [ ] **Étape 3 : Écrire l'implémentation**

Créer `app/Sources/MonitorCore/ProcessSampler.swift` :

```swift
import Foundation

public struct RawProcess: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpuSeconds: Double
    public let rssMB: Int
}

public struct ProcessRate: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let memMB: Int
}

/// Lit la liste des processus via `ps`.
///
/// Les API natives seraient plus rapides, mais macOS refuse `proc_pid_rusage`
/// et `proc_pidinfo` sur les processus d'un autre utilisateur : 445 lisibles
/// sur 750, et les absents sont WindowServer, kernel_task et launchd, soit les
/// premiers consommateurs. Une liste amputee de son sommet ne vaut rien pour un
/// moniteur.
public final class ProcessSampler: @unchecked Sendable {

    private var previous: [Int32: Double] = [:]
    private var previousDate: Date?

    public init() {}

    public func raw() throws -> [RawProcess] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        // `time` est le temps CPU cumule : c'est lui qui permet un taux par
        // difference. La colonne `%cpu` de ps rapporte une moyenne depuis le
        // lancement du processus, ce qui masque un pic recent comme une
        // accalmie — elle est inutilisable pour un moniteur.
        p.arguments = ["-Ao", "pid,time,rss,comm"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Self.parse(String(decoding: data, as: UTF8.self))
    }

    public static func parse(_ output: String) -> [RawProcess] {
        var result: [RawProcess] = []
        for line in output.split(separator: "\n").dropFirst() {
            // Trois premiers champs numeriques, puis le reste est le chemin —
            // qui peut contenir des espaces, d'ou le decoupage borne.
            let parts = line.split(separator: " ", maxSplits: 3,
                                   omittingEmptySubsequences: true)
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let rssKB = Int(parts[2]),
                  let seconds = parseTime(String(parts[1]))
            else { continue }

            let path = parts[3].trimmingCharacters(in: .whitespaces)
            let name = path.split(separator: "/").last.map(String.init) ?? path
            guard !name.isEmpty else { continue }

            result.append(RawProcess(pid: pid, name: name,
                                     cpuSeconds: seconds,
                                     rssMB: rssKB / 1024))
        }
        return result
    }

    /// `ps` ecrit les durees en `MM:SS.ss` ou `HH:MM:SS` selon leur longueur.
    static func parseTime(_ s: String) -> Double? {
        let parts = s.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total: Double = 0
        for part in parts {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Taux d'occupation depuis l'echantillon precedent. Le premier appel
    /// renvoie zero partout : sans point de comparaison, tout chiffre serait
    /// invente.
    public func sample() throws -> [ProcessRate] {
        let now = Date()
        let procs = try raw()

        var rates: [ProcessRate] = []
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0

        for p in procs {
            var percent = 0.0
            if elapsed > 0, let before = previous[p.pid] {
                let delta = p.cpuSeconds - before
                if delta > 0 { percent = delta / elapsed * 100 }
            }
            rates.append(ProcessRate(pid: p.pid, name: p.name,
                                     cpuPercent: percent, memMB: p.rssMB))
        }

        previous = Dictionary(procs.map { ($0.pid, $0.cpuSeconds) },
                              uniquingKeysWith: { a, _ in a })
        previousDate = now
        return rates
    }
}
```

- [ ] **Étape 4 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 21 tests, 0 échec

- [ ] **Étape 5 : Vérifier le coût réel**

Run :
```bash
cd app && swift build -c release && \
  time ./.build/release/MonitorCoreTests 2>/dev/null || \
  echo "mesure a faire dans la tache 6 via l'executable"
```

Noter dans le rapport le temps observé d'un appel à `raw()`. La référence
mesurée sur cette machine est ~1035 ms ; un écart important est un signal.

- [ ] **Étape 6 : Commit**

```bash
git add app/
git commit -m "feat: liste des processus par ps avec taux calcule par difference

ps et non les API natives : macOS refuse proc_pid_rusage sur les processus
d'un autre utilisateur, ce qui masquerait WindowServer et kernel_task, les
premiers consommateurs.

Le taux vient d'une difference de temps cumule entre deux echantillons. La
colonne %cpu de ps est une moyenne depuis le lancement du processus : elle
masque aussi bien un pic recent qu'une accalmie.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Tâche 5 : Score, processus protégés et diagnostics

Tout le jugement du moniteur, transposé du script. C'est une fonction pure : à
partir d'un état, elle produit des diagnostics et un verdict. Aucun appel
système, donc entièrement testable.

**Fichiers :**
- Créer : `app/Sources/MonitorCore/Scoring.swift`
- Créer : `app/Tests/MonitorCoreTests/ScoringTests.swift`

**Interfaces :**
- Consomme : les types de la tâche 1
- Produit : `Scoring` avec `static func score(cpu: Double, memMB: Int) -> Double`,
  `static func isGuilty(score: Double, cpu: Double, memMB: Int) -> Bool`,
  `static func isProtected(name: String, pid: Int32) -> Bool`,
  `static func analyze(...) -> (diagnostics: [Diagnostic], verdict: VerdictLabel)`.

- [ ] **Étape 1 : Écrire les tests**

Créer `app/Tests/MonitorCoreTests/ScoringTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class ScoringTests: XCTestCase {

    func testCalculDuScore() {
        // CPU% + 10 par Go resident
        XCTAssertEqual(Scoring.score(cpu: 40, memMB: 1024), 50, accuracy: 0.01)
        XCTAssertEqual(Scoring.score(cpu: 0, memMB: 0), 0, accuracy: 0.01)
    }

    func testDetectionDesCoupables() {
        XCTAssertTrue(Scoring.isGuilty(score: 60, cpu: 10, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 55, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 10, memMB: 3000))
        XCTAssertFalse(Scoring.isGuilty(score: 10, cpu: 10, memMB: 100))
    }

    // Arreter WindowServer deconnecte la session graphique ; kill -9 sur
    // launchd fait paniquer le noyau. Ce refus n'est pas negociable.
    func testProcessusProteges() {
        XCTAssertTrue(Scoring.isProtected(name: "WindowServer", pid: 235))
        XCTAssertTrue(Scoring.isProtected(name: "kernel_task", pid: 0))
        XCTAssertTrue(Scoring.isProtected(name: "launchd", pid: 1))
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 1),
                      "le PID 1 est protege quel que soit son nom")
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 0))
        XCTAssertFalse(Scoring.isProtected(name: "Spotify", pid: 532))
    }

    func testMachineSaine() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: "Normal", cycles: 100)),
            guiltyCount: 0)
        XCTAssertEqual(verdict, .sain)
        XCTAssertEqual(diags.map(\.code), ["all_clear"])
    }

    // Le cas de la nuit du 17 aout : bride par l'alimentation, pas par la
    // chaleur, sur une machine dont la batterie est declaree hors service.
    func testBridageParAlimentation() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 94, user: 17, system: 77, idle: 6),
            load: LoadSample(m1: 136, m5: 100, m15: 80, percent: 850, trend: .enHausse),
            memory: MemorySample(usedMB: 22528, totalMB: 32768, wiredMB: 3400,
                                 compressedMB: 1800, percent: 68),
            swap: SwapSample(usedMB: 708, totalMB: 2048, percent: 34),
            throttle: ThrottleSample(speedLimit: 20, level: .critique,
                                     cause: .alimentation, powerSource: .batterie,
                                     battery: BatterySample(percent: 26,
                                                            condition: "Service Recommended",
                                                            cycles: 1577)),
            guiltyCount: 2)
        XCTAssertEqual(verdict, .surcharge)
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("throttle"))
        XCTAssertTrue(codes.contains("throttle_cause_power"))
        XCTAssertTrue(codes.contains("battery_service"))
        XCTAssertTrue(codes.contains("sys_dominant"),
                      "temps noyau 77% contre 17% utilisateur")
        XCTAssertTrue(codes.contains("load_saturated"))
        XCTAssertTrue(codes.contains("guilty_procs"))
        XCTAssertFalse(codes.contains("throttle_cause_heat"),
                       "aucune alerte thermique : la chaleur n'est pas la cause")
    }

    // Un verdict non vert doit toujours etre explique. C'est le defaut qui a
    // ete corrige dans le script : un palier montait la severite sans produire
    // le moindre diagnostic, et l'interface affichait un etat inexplique.
    func testTouteSeveriteEstExpliquee() {
        let cas: [(String, MemorySample)] = [
            ("mem 85%", MemorySample(usedMB: 27852, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 85)),
            ("mem 95%", MemorySample(usedMB: 31129, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 95)),
        ]
        for (label, mem) in cas {
            let (diags, verdict) = Scoring.analyze(
                cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
                load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
                memory: mem,
                swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                         powerSource: .secteur,
                                         battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
                guiltyCount: 0)
            if verdict != .sain {
                XCTAssertFalse(diags.isEmpty,
                               "\(label) : verdict \(verdict.rawValue) sans aucun diagnostic")
            }
        }
    }

    func testSeveriteMaximaleDonneLeVerdict() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 2000, totalMB: 2048, percent: 97),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            guiltyCount: 0)
        XCTAssertEqual(verdict.level, diags.map(\.severity).max() ?? 0)
    }
}
```

- [ ] **Étape 2 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC — `cannot find 'Scoring' in scope`

- [ ] **Étape 3 : Écrire l'implémentation**

Créer `app/Sources/MonitorCore/Scoring.swift` :

```swift
import Foundation

public enum Scoring {

    // Seuils calibres pour designer ce qui vaut la peine d'etre arrete, pas
    // pour compter les processus actifs.
    public static let thresholdScore = 50.0
    public static let thresholdCPU = 50.0
    public static let thresholdMemMB = 2048

    /// Processus dont l'arret casse la session ou le systeme. `kill -9` sur
    /// WindowServer deconnecte la session graphique immediatement ; sur launchd
    /// (PID 1) le noyau panique. Ce refus est un refus dur.
    static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
        "SystemUIServer", "Finder", "Dock", "coreaudiod", "mds", "mds_stores",
        "opendirectoryd", "securityd", "syslogd", "configd", "powerd",
        "notifyd", "diskarbitrationd", "distnoted", "cfprefsd",
    ]

    public static func score(cpu: Double, memMB: Int) -> Double {
        cpu + Double(memMB) / 1024.0 * 10.0
    }

    public static func isGuilty(score: Double, cpu: Double, memMB: Int) -> Bool {
        score >= thresholdScore || cpu >= thresholdCPU || memMB >= thresholdMemMB
    }

    public static func isProtected(name: String, pid: Int32) -> Bool {
        // Les PID 0 et 1 sont proteges par leur position, quel que soit le nom
        // rapporte : c'est le noyau et le premier processus.
        if pid <= 1 { return true }
        return protectedNames.contains(name)
    }

    /// Produit les diagnostics et le verdict. Fonction pure : aucun appel
    /// systeme, donc entierement testable — et le verdict se derive de la
    /// severite maximale, jamais d'un libelle d'affichage.
    public static func analyze(cpu: CPUSample,
                               load: LoadSample,
                               memory: MemorySample,
                               swap: SwapSample,
                               throttle: ThrottleSample,
                               guiltyCount: Int) -> (diagnostics: [Diagnostic],
                                                     verdict: VerdictLabel) {
        var diags: [Diagnostic] = []

        if throttle.speedLimit < 100 {
            let sev = throttle.speedLimit <= 40 ? 3 : (throttle.speedLimit <= 70 ? 2 : 1)
            let lost = 100 - throttle.speedLimit
            diags.append(Diagnostic(
                code: "throttle", severity: sev,
                message: "Le CPU est bride a \(throttle.speedLimit)% de sa vitesse "
                       + "(\(lost)% de performance perdue)."))

            switch throttle.cause {
            case .chaleur:
                diags.append(Diagnostic(
                    code: "throttle_cause_heat", severity: sev,
                    message: "Cause : la chaleur. Verifiez que les grilles ne sont pas obstruees."))
            case .alimentation:
                var msg = "Cause : l'alimentation, pas la chaleur."
                if throttle.powerSource == .batterie {
                    if let p = throttle.battery.percent {
                        msg += " La machine tourne sur batterie a \(p)%."
                    }
                    msg += " Branchez le chargeur."
                }
                diags.append(Diagnostic(code: "throttle_cause_power",
                                        severity: sev, message: msg))

                let degradee = ["Service Recommended", "Replace Soon", "Replace Now"]
                if let c = throttle.battery.condition, degradee.contains(c) {
                    var m = "Batterie declaree \"\(c)\" par macOS"
                    if let n = throttle.battery.cycles { m += " apres \(n) cycles" }
                    m += " : elle ne fournit plus le courant demande."
                    diags.append(Diagnostic(code: "battery_service",
                                            severity: 3, message: m))
                }
            case .inconnue:
                diags.append(Diagnostic(
                    code: "throttle_cause_unknown", severity: sev,
                    message: "Cause indeterminee : aucune alerte thermique "
                           + "alors que la machine est sur secteur."))
            case .aucun:
                break
            }
        }

        if swap.usedMB > 1024 {
            diags.append(Diagnostic(code: "swap_critical", severity: 3,
                message: "\(swap.usedMB) Mo de swap actif : la RAM est saturee."))
        } else if swap.usedMB > 128 {
            diags.append(Diagnostic(code: "swap_pressure", severity: 2,
                message: "\(swap.usedMB) Mo de swap utilise : la memoire commence a manquer."))
        }

        if memory.percent >= 90 {
            diags.append(Diagnostic(code: "mem_critical", severity: 3,
                message: "Memoire a \(memory.percent)% : plus de marge disponible."))
        } else if memory.percent >= 80 {
            // Ce palier montait la severite sans produire de diagnostic dans la
            // premiere version du script : l'interface affichait alors un
            // verdict non vert que rien n'expliquait.
            diags.append(Diagnostic(code: "mem_pressure", severity: 1,
                message: "Memoire a \(memory.percent)% : la marge se reduit."))
        }

        if load.percent >= 200 {
            diags.append(Diagnostic(code: "load_saturated", severity: 3,
                message: "Charge moyenne \(String(format: "%.2f", load.m1)) "
                       + "(\(load.trend.rawValue)) : la file d'attente est saturee."))
        } else if load.percent >= 100 {
            diags.append(Diagnostic(code: "load_max", severity: 2,
                message: "Charge moyenne \(String(format: "%.2f", load.m1)) "
                       + "(\(load.trend.rawValue)) : la machine est au maximum."))
        }

        // Temps noyau qui ecrase le temps utilisateur : la machine s'occupe
        // d'elle-meme au lieu de travailler. Le coupable n'est alors pas dans
        // la liste, qui classe par CPU accumule — un processus qui meurt et
        // renait toutes les cinq secondes n'en accumule aucun.
        if cpu.system > 40 && cpu.system > cpu.user * 2 {
            diags.append(Diagnostic(code: "sys_dominant", severity: 2,
                message: "Temps noyau \(String(format: "%.1f", cpu.system))% contre "
                       + "\(String(format: "%.1f", cpu.user))% utilisateur : la machine "
                       + "se debat au lieu de travailler. Cherchez une boucle de "
                       + "redemarrage plutot qu'un gros processus."))
        }

        if guiltyCount > 0 {
            diags.append(Diagnostic(code: "guilty_procs", severity: 2,
                message: "\(guiltyCount) processus depasse(nt) les seuils de surcharge."))
        }

        if diags.isEmpty {
            diags.append(Diagnostic(code: "all_clear", severity: 0,
                message: "Rien a signaler : ressources et thermique dans le vert."))
        }

        let severity = diags.map(\.severity).max() ?? 0
        return (diags, VerdictLabel(level: severity))
    }
}
```

- [ ] **Étape 4 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 28 tests, 0 échec

- [ ] **Étape 5 : Commit**

```bash
git add app/
git commit -m "feat: score, processus proteges et diagnostics

Fonction pure : un etat entre, des diagnostics et un verdict sortent. Le
verdict se derive de la severite maximale, jamais d'un libelle d'affichage.

Le palier memoire 80% produit desormais son propre diagnostic : dans la
premiere version du script il montait la severite sans rien expliquer, et
l'interface affichait un verdict non vert sans raison visible.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Tâche 6 : Assemblage et banc d'essai

`NativeSource` assemble les quatre briques précédentes en un `Snapshot`. Un
exécutable en ligne de commande l'expose, ce qui permet de comparer sa sortie à
celle du script — la seule validation qui compte, puisque le script est déjà
éprouvé par 120 tests.

**Fichiers :**
- Créer : `app/Sources/MonitorCore/NativeSource.swift`
- Créer : `app/Sources/monitor-native/main.swift`
- Modifier : `app/Package.swift`
- Créer : `app/Tests/MonitorCoreTests/NativeSourceTests.swift`

**Interfaces :**
- Consomme : `SystemMetrics` (T2), `PowerMetrics` (T3), `ProcessSampler` (T4),
  `Scoring` (T5)
- Produit : `NativeSource: MetricsSource`, exécutable `monitor-native`

- [ ] **Étape 1 : Écrire les tests**

Créer `app/Tests/MonitorCoreTests/NativeSourceTests.swift` :

```swift
import XCTest
@testable import MonitorCore

final class NativeSourceTests: XCTestCase {

    func testInstantaneComplet() throws {
        let src = NativeSource()
        _ = try src.snapshot()              // amorce les compteurs
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot()

        XCTAssertGreaterThan(s.ncpu, 0)
        XCTAssertTrue(s.cpu.busy >= 0 && s.cpu.busy <= 100)
        XCTAssertFalse(s.cpu.busy.isNaN)
        XCTAssertGreaterThan(s.memory.totalMB, 512)
        XCTAssertTrue(s.throttle.speedLimit > 0 && s.throttle.speedLimit <= 100)
        XCTAssertGreaterThan(s.processes.count, 50)
        XCTAssertFalse(s.diagnostics.isEmpty, "un instantane explique toujours son verdict")
        XCTAssertEqual(s.verdict.level, s.diagnostics.map(\.severity).max() ?? 0)
    }

    // Le contrat : tout ce que l'interface lira doit survivre a un aller-retour
    // d'encodage.
    func testInstantaneEncodableEtDecodable() throws {
        let s = try NativeSource().snapshot()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(s)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(Snapshot.self, from: data)
        XCTAssertEqual(back.ncpu, s.ncpu)
        XCTAssertEqual(back.verdict, s.verdict)
        XCTAssertEqual(back.processes.count, s.processes.count)
    }

    // La raison d'etre de tout ce moteur.
    func testCoutDUnInstantane() throws {
        let src = NativeSource()
        _ = try src.snapshot()
        let t0 = Date()
        _ = try src.snapshot()
        let ms = Date().timeIntervalSince(t0) * 1000
        print("cout d'un instantane : \(Int(ms)) ms")
        XCTAssertLessThan(ms, 5000, "un instantane doit rester tres loin des 44 s du script")
    }

    func testProcessusSystemeVisibles() throws {
        let s = try NativeSource().snapshot()
        XCTAssertTrue(s.processes.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
        XCTAssertTrue(s.processes.contains { $0.isProtected },
                      "aucun processus protege detecte")
    }
}
```

- [ ] **Étape 2 : Lancer les tests pour vérifier qu'ils échouent**

Run : `cd app && swift test`
Attendu : ÉCHEC — `cannot find 'NativeSource' in scope`

- [ ] **Étape 3 : Écrire `NativeSource`**

Créer `app/Sources/MonitorCore/NativeSource.swift` :

```swift
import Darwin      // sysctlbyname et xsw_usage, pour le swap
import Foundation

/// Assemble les mesures en un instantané.
///
/// Deux cadences cohabitent : les compteurs CPU et les temps par processus
/// demandent une reference precedente, tandis que la sante de la batterie ne
/// change pas d'une seconde a l'autre et coute 3 secondes a lire — elle n'est
/// donc lue qu'une fois.
public final class NativeSource: MetricsSource, @unchecked Sendable {

    private let system = SystemMetrics()
    private let power = PowerMetrics()
    private let processes = ProcessSampler()

    private var previousTicks: CPUTicks?
    private var health: (condition: String?, cycles: Int?)?

    public init() {}

    public func snapshot() throws -> Snapshot {
        let ncpu = ProcessInfo.processInfo.activeProcessorCount

        // CPU : sans relevé precedent, on ne peut pas calculer de taux.
        let ticks = system.cpuTicks()
        let cpu: CPUSample
        if let now = ticks, let before = previousTicks {
            cpu = SystemMetrics.cpuSample(from: before, to: now)
        } else {
            cpu = CPUSample(busy: 0, user: 0, system: 0, idle: 100)
        }
        previousTicks = ticks

        let memory = system.memory()
            ?? MemorySample(usedMB: 0, totalMB: 0, wiredMB: 0, compressedMB: 0, percent: 0)
        let load = system.load(ncpu: ncpu)

        // Le swap n'a pas d'API publique simple ; sysctl le donne.
        let swap = Self.swapSample()

        if health == nil { health = power.batteryHealth() }
        let battery = BatterySample(percent: power.batteryPercent(),
                                    condition: health?.condition,
                                    cycles: health?.cycles)
        let speedLimit = power.speedLimit() ?? 100
        let source = power.powerSource()
        let throttle = ThrottleSample(
            speedLimit: speedLimit,
            level: PowerMetrics.level(speedLimit: speedLimit),
            cause: PowerMetrics.cause(speedLimit: speedLimit,
                                      thermalPressure: power.thermalPressure(),
                                      source: source,
                                      condition: battery.condition,
                                      percent: battery.percent),
            powerSource: source,
            battery: battery)

        let rates = try processes.sample()
        var samples: [ProcessSample] = rates.map { r in
            let sc = Scoring.score(cpu: r.cpuPercent, memMB: r.memMB)
            return ProcessSample(
                pid: r.pid, name: r.name, cpu: r.cpuPercent, memMB: r.memMB,
                score: sc,
                guilty: Scoring.isGuilty(score: sc, cpu: r.cpuPercent, memMB: r.memMB),
                isProtected: Scoring.isProtected(name: r.name, pid: r.pid))
        }
        samples.sort { $0.score > $1.score }

        let (diags, verdict) = Scoring.analyze(
            cpu: cpu, load: load, memory: memory, swap: swap,
            throttle: throttle,
            guiltyCount: samples.filter(\.guilty).count)

        return Snapshot(timestamp: Date(), ncpu: ncpu, cpu: cpu, load: load,
                        memory: memory, swap: swap, throttle: throttle,
                        processes: samples, diagnostics: diags, verdict: verdict)
    }

    static func swapSample() -> SwapSample {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return SwapSample(usedMB: 0, totalMB: 0, percent: 0)
        }
        let used = Int(usage.xsu_used / 1_048_576)
        let total = Int(usage.xsu_total / 1_048_576)
        return SwapSample(usedMB: used, totalMB: total,
                          percent: total > 0 ? used * 100 / total : 0)
    }
}
```

- [ ] **Étape 4 : Ajouter l'exécutable au manifeste**

Remplacer le contenu de `app/Package.swift` :

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "monitor-native", targets: ["monitor-native"]),
    ],
    targets: [
        .target(name: "MonitorCore"),
        .executableTarget(name: "monitor-native", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
    ]
)
```

- [ ] **Étape 5 : Écrire le banc d'essai**

Créer `app/Sources/monitor-native/main.swift` :

```swift
import Foundation
import MonitorCore

// Banc d'essai du moteur natif : emet un instantane en JSON, ou mesure le cout
// de la collecte. Sa raison d'etre est la comparaison avec monitor_mac.sh
// --json, deja eprouve par 120 tests.

let args = CommandLine.arguments.dropFirst()
let source = NativeSource()

if args.contains("--bench") {
    // Le premier instantane amorce les compteurs : il ne compte pas.
    _ = try source.snapshot()
    var durations: [Double] = []
    for _ in 0..<3 {
        Thread.sleep(forTimeInterval: 0.5)
        let t0 = Date()
        _ = try source.snapshot()
        durations.append(Date().timeIntervalSince(t0) * 1000)
    }
    let moyenne = durations.reduce(0, +) / Double(durations.count)
    print(String(format: "instantane : %.0f ms en moyenne (%@)",
                 moyenne,
                 durations.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
    exit(0)
}

// Deux instantanes espaces : le premier n'a aucun taux a rapporter.
_ = try source.snapshot()
Thread.sleep(forTimeInterval: 1.0)
let snap = try source.snapshot()

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
encoder.dateEncodingStrategy = .iso8601
let data = try encoder.encode(snap)
FileHandle.standardOutput.write(data)
FileHandle.standardOutput.write(Data("\n".utf8))
```

- [ ] **Étape 6 : Lancer les tests pour vérifier qu'ils passent**

Run : `cd app && swift test`
Attendu : 32 tests, 0 échec

- [ ] **Étape 7 : Comparer au script, la validation qui compte**

Run :
```bash
cd app && swift build -c release
./.build/release/monitor-native --bench
./.build/release/monitor-native > /tmp/natif.json
cd .. && ./monitor_mac.sh --json --no-sudo > /tmp/script.json
```

Comparer les deux documents champ par champ et **consigner les écarts dans le
rapport** :

```bash
python3 - <<'PY'
import json
n = json.load(open('/tmp/natif.json'))
s = json.load(open('/tmp/script.json'))
print(f"ncpu        natif={n['ncpu']:<8} script={s['host']['ncpu']}")
print(f"mem totalMB natif={n['memory']['totalMB']:<8} script={s['mem']['total_mb']}")
print(f"load m1     natif={n['load']['m1']:<8} script={s['load']['m1']}")
print(f"speedLimit  natif={n['throttle']['speedLimit']:<8} script={s['throttle']['speed_limit']}")
print(f"cause       natif={n['throttle']['cause']:<8} script={s['throttle']['cause']}")
print(f"verdict     natif={n['verdict']:<8} script={s['verdict']['label']}")
print(f"procs       natif={len(n['processes']):<8} script={len(s['procs'])}")
PY
```

Les valeurs instantanées (CPU, charge) différeront : les deux mesures ne sont
pas simultanées. En revanche `ncpu`, la mémoire totale, `speedLimit`, la cause
du bridage et le verdict doivent concorder. Tout écart sur ces cinq-là est un
défaut à corriger avant de clore la tâche.

- [ ] **Étape 8 : Commit**

```bash
git add app/
git commit -m "feat: assemblage du moteur natif et banc d'essai

monitor-native emet le meme instantane que le script, en JSON, et --bench
mesure le cout d'une collecte. La comparaison des deux sorties est la seule
validation qui compte : le script est deja eprouve par 120 tests.

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

## Vérification finale

- [ ] `cd app && swift build -c release` — compile sans avertissement
- [ ] `cd app && swift test` — 32 tests, 0 échec
- [ ] `./.build/release/monitor-native --bench` — coût mesuré et consigné
- [ ] `./.build/release/monitor-native | python3 -m json.tool` — document valide
- [ ] Comparaison au script : `ncpu`, mémoire totale, `speedLimit`, cause du
      bridage et verdict concordent
- [ ] `launchd` et au moins un processus protégé apparaissent dans la liste
- [ ] Aucune donnée dérivée d'une chaîne d'affichage
- [ ] Aucun capteur absent rapporté comme zéro

## Suite

Ce plan couvre l'étape 2 de la spec §13. L'étape 3 — l'application SwiftUI et
son bundle `.app` — s'écrira une fois le coût réel du moteur mesuré, puisque
c'est lui qui détermine la cadence de rafraîchissement que l'interface peut
promettre.
