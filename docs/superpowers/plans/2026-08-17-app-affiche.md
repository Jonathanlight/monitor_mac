# Jalon 1 — l'application affiche : plan d'implémentation

> **Pour les agents :** SOUS-COMPÉTENCE REQUISE : utiliser
> superpowers:subagent-driven-development (recommandé) ou
> superpowers:executing-plans pour dérouler ce plan tâche par tâche. Les étapes
> sont des cases à cocher (`- [ ]`).

**But :** une application macOS double-cliquable qui affiche en continu l'état
de la machine — jauges avec sparklines, bandeau de diagnostic, liste de
processus triable — sans aucune action ni alerte.

**Architecture :** trois couches. `MonitorCore` (livré) mesure et juge.
`MonitorApp`, bibliothèque sans SwiftUI, porte l'échantillonnage et l'anneau
d'historique mémoire. `MonitorMac`, exécutable mince, ne contient que le point
d'entrée et les vues. Tout ce qui a une logique se teste sans écran.

**Technologies :** Swift 6, SwiftPM, SwiftUI, XCTest. Aucune dépendance
externe — les sparklines sont dessinées à la main avec `Path`, pas avec Swift
Charts, pour garder le contrôle du rendu et zéro dépendance.

**Spec :** `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md`,
amendement §16 compris. Le plan argumente depuis la spec : les deux se lisent
ensemble.

## Contraintes globales

- `swift-tools-version: 6.0`, plateforme `.macOS(.v13)`.
- **Aucune dépendance externe.** Le paquet n'en déclare aucune aujourd'hui et
  n'en déclarera aucune.
- **Ne jamais analyser de l'affichage** (spec §3) : les mesures se lisent là où
  le système les publie. Seules exceptions déjà actées : `ps`, `pmset -g therm`,
  `system_profiler`, faute d'autre source accessible sans privilèges.
- **Une mesure absente vaut `nil`, jamais zéro.** Un zéro se lit comme une
  machine saine.
- **Un verdict se dérive du maximum des sévérités**, jamais d'un compteur tenu
  en parallèle.
- Commentaires et libellés en français sans accents dans le code Swift
  (convention du dépôt) ; les chaînes affichées à l'utilisateur portent leurs
  accents.
- TDD : le test échoue d'abord, toujours.
- `swift test` se lance **au premier plan**, jamais en arrière-plan : la
  compilation dépasse la minute sur machine bridée et les notifications de tâche
  de fond se perdent.

---

## Structure des fichiers

| Fichier | Responsabilité |
|---|---|
| `app/Sources/MonitorCore/Snapshot.swift` (modifié) | contrat : encodage au schéma §4.1, `sensors`, `procsSampledAt` |
| `app/Sources/MonitorCore/MetricsSource.swift` (modifié) | `snapshot(refreshingProcesses:)` |
| `app/Sources/MonitorCore/NativeSource.swift` (modifié) | cache de la liste de processus, liste complète |
| `app/Sources/MonitorApp/MetricsRing.swift` (créé) | anneau de 360 points pour les sparklines |
| `app/Sources/MonitorApp/Sampler.swift` (créé) | deux horloges, état publié, résilience aux erreurs |
| `app/Sources/MonitorMac/MonitorMacApp.swift` (créé) | point d'entrée `@main`, fenêtre |
| `app/Sources/MonitorMac/GaugesView.swift` (créé) | cinq jauges + sparklines |
| `app/Sources/MonitorMac/Sparkline.swift` (créé) | tracé `Path` réutilisable |
| `app/Sources/MonitorMac/DiagnosticView.swift` (créé) | bandeau, couleur par sévérité |
| `app/Sources/MonitorMac/ProcessListView.swift` (créé) | liste triable, âge de la mesure |
| `app/make_app.sh` (créé) | assemblage du bundle `.app`, signature ad-hoc |

---

## Tâche 1 : le contrat s'encode au schéma §4.1

Le `Snapshot` encode en `camelCase` à plat là où §4.1 définit un schéma
`snake_case` imbriqué. Cette tâche aligne l'encodage — c'est le socle que
l'historique (jalon 3) écrira sur disque, et ce qui rend les deux moteurs
comparables clé par clé.

**Deux points de conception à respecter :**

1. **Les nuls sont explicites.** `JSONEncoder` omet les clés nulles ; le script
   écrit `null`. Un document d'historique doit être lisible par les mêmes outils
   qu'une sortie de script, donc on encode `null` explicitement avec
   `encodeIfPresent` remplacé par `encode` sur des optionnels.
2. **Deux clés en plus du schéma, assumées.** `procs_available` et
   `procs_sampled_at` n'existent pas dans §4.1 parce que le script n'a pas ces
   notions. Le moteur natif les émet en supplément ; le décodeur les accepte
   absentes (défauts : `true` et la valeur de `timestamp`). C'est un surensemble
   documenté, pas une divergence silencieuse.

**Fichiers :**
- Modifier : `app/Sources/MonitorCore/Snapshot.swift`
- Modifier : `app/Tests/MonitorCoreTests/SnapshotTests.swift`
- Modifier : `app/Tests/MonitorCoreTests/ConcordanceTests.swift`

**Interfaces :**
- Consomme : les types existants `CPUSample`, `LoadSample`, `MemorySample`,
  `SwapSample`, `ThrottleSample`, `BatterySample`, `ProcessSample`,
  `Diagnostic`, `VerdictLabel`.
- Produit : `SensorsSample(tempC: Double?, fanRPM: Int?, powerW: Double?,
  available: Bool)` ; `Snapshot.sensors: SensorsSample` ;
  `Snapshot.procsSampledAt: Date` ; l'encodage §4.1 pour tout `Snapshot`.

- [ ] **Étape 1 : écrire le test qui échoue**

Dans `app/Tests/MonitorCoreTests/SnapshotTests.swift`, ajouter :

```swift
    // Le document produit doit etre celui de la spec 4.1, cle pour cle : c'est
    // le meme schema que monitor_mac.sh --json, et l'historique du jalon 3
    // l'ecrira tel quel sur disque.
    func testEncodageAuSchemaDeLaSpec() throws {
        let data = try JSONEncoder().encode(exempleSnapshot())
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Set(obj.keys), [
            "version", "timestamp", "host", "cpu", "load", "mem", "swap",
            "throttle", "sensors", "verdict", "procs", "diagnostics",
            "procs_available", "procs_sampled_at",
        ])

        let host = try XCTUnwrap(obj["host"] as? [String: Any])
        XCTAssertEqual(host["ncpu"] as? Int, 8)
        XCTAssertEqual(host["mem_total_mb"] as? Int, 16384)
        XCTAssertEqual(host["os"] as? String, "14.5")
        XCTAssertEqual(host["arch"] as? String, "arm64")

        let cpu = try XCTUnwrap(obj["cpu"] as? [String: Any])
        XCTAssertEqual(Set(cpu.keys), ["busy", "usr", "sys", "idle"])

        let mem = try XCTUnwrap(obj["mem"] as? [String: Any])
        XCTAssertEqual(mem["used_mb"] as? Int, 4096)
        XCTAssertEqual(mem["compressed_mb"] as? Int, 512)

        let throttle = try XCTUnwrap(obj["throttle"] as? [String: Any])
        XCTAssertEqual(throttle["speed_limit"] as? Int, 100)
        XCTAssertEqual(throttle["power_source"] as? String, "secteur")

        let sensors = try XCTUnwrap(obj["sensors"] as? [String: Any])
        XCTAssertEqual(sensors["available"] as? Bool, false)
        XCTAssertTrue(sensors["temp_c"] is NSNull,
                      "un capteur absent s'ecrit null, pas une cle manquante")
    }

    // Une mesure absente s'ecrit null explicitement. JSONEncoder omet les cles
    // nulles par defaut ; le script, lui, ecrit null. Deux representations de
    // la meme absence obligeraient le lecteur a tester les deux formes.
    func testLesAbsencesSEcriventNull() throws {
        let degrade = Snapshot(
            timestamp: Date(), ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .inconnue,
                                     battery: BatterySample(percent: nil,
                                                            condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: false, procsSampledAt: Date(),
            diagnostics: [], verdict: .correct)

        let data = try JSONEncoder().encode(degrade)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(obj["load"] is NSNull)
        XCTAssertTrue(obj["mem"] is NSNull)
        XCTAssertTrue(obj["swap"] is NSNull)

        let host = try XCTUnwrap(obj["host"] as? [String: Any])
        XCTAssertTrue(host["mem_total_mb"] is NSNull,
                      "memoire illisible : la taille totale l'est aussi")

        let throttle = try XCTUnwrap(obj["throttle"] as? [String: Any])
        XCTAssertTrue(throttle["speed_limit"] is NSNull)
        XCTAssertTrue(throttle["level"] is NSNull)
        XCTAssertTrue(throttle["cause"] is NSNull)
    }

    // L'aller-retour reste vrai apres le changement de schema : ce qui est
    // ecrit doit pouvoir etre relu, sinon l'historique du jalon 3 est un
    // fichier mort.
    func testRoundTripAuNouveauSchema() throws {
        let original = exempleSnapshot()
        let data = try JSONEncoder().encode(original)
        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertEqual(back.ncpu, original.ncpu)
        XCTAssertEqual(back.os, original.os)
        XCTAssertEqual(back.verdict, original.verdict)
        XCTAssertEqual(back.memory?.totalMB, original.memory?.totalMB)
        XCTAssertEqual(back.sensors.available, original.sensors.available)
        XCTAssertEqual(back.procsAvailable, original.procsAvailable)
    }
```

Adapter `exempleSnapshot()` pour qu'il passe `procsSampledAt` :

```swift
    private func exempleSnapshot() -> Snapshot {
        let t = Date()
        return Snapshot(
            timestamp: t,
            ncpu: 8,
            os: "14.5",
            arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: LoadSample(m1: 1.0, m5: 1.2, m15: 1.1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 4096, totalMB: 16384, wiredMB: 1024,
                                 compressedMB: 512, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [], verdict: .sain)
    }
```

- [ ] **Étape 2 : lancer le test pour vérifier qu'il échoue**

```bash
cd app && swift test --filter SnapshotTests
```

Attendu : ÉCHEC de compilation — `Snapshot` n'a ni `sensors` ni
`procsSampledAt`, et l'initialiseur ne prend pas ces arguments.

- [ ] **Étape 3 : ajouter `SensorsSample` et les deux champs**

Dans `app/Sources/MonitorCore/Snapshot.swift`, avant `ProcessSample` :

```swift
/// Temperature, ventilateurs et puissance instantanee.
///
/// Ces trois mesures viennent de `powermetrics`, qui exige des privileges. Tant
/// que l'utilisateur ne les a pas accordes, `available` vaut `false` et les
/// trois valeurs restent nulles — jamais des zeros, qui se liraient comme une
/// machine froide, ventilateurs a l'arret (spec 4.2).
public struct SensorsSample: Codable, Sendable, Equatable {
    public let tempC: Double?
    public let fanRPM: Int?
    public let powerW: Double?
    public let available: Bool

    public init(tempC: Double? = nil, fanRPM: Int? = nil,
                powerW: Double? = nil, available: Bool = false) {
        self.tempC = tempC; self.fanRPM = fanRPM
        self.powerW = powerW; self.available = available
    }

    private enum CodingKeys: String, CodingKey {
        case tempC = "temp_c", fanRPM = "fan_rpm", powerW = "power_w", available
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // `encode` et non `encodeIfPresent` : l'absence s'ecrit null.
        try c.encode(tempC, forKey: .tempC)
        try c.encode(fanRPM, forKey: .fanRPM)
        try c.encode(powerW, forKey: .powerW)
        try c.encode(available, forKey: .available)
    }
}
```

- [ ] **Étape 4 : réécrire l'encodage de `Snapshot`**

Remplacer la déclaration de `Snapshot` par :

```swift
/// Instantane complet de la machine.
///
/// L'encodage suit le schema de la spec 4.1 terme a terme, parce que c'est le
/// document qu'emet deja `monitor_mac.sh --json` : une ligne d'historique et
/// une sortie de script doivent se lire avec les memes outils. Deux cles s'y
/// ajoutent, `procs_available` et `procs_sampled_at`, que le script n'a pas les
/// moyens de produire ; un decodeur qui ne les trouve pas prend leurs defauts.
public struct Snapshot: Codable, Sendable {
    public let version: Int
    public let timestamp: Date
    public let ncpu: Int
    public let os: String
    public let arch: String
    public let cpu: CPUSample
    public let load: LoadSample?
    public let memory: MemorySample?
    public let swap: SwapSample?
    public let throttle: ThrottleSample
    public let sensors: SensorsSample
    public let processes: [ProcessSample]
    public let procsAvailable: Bool
    /// Date de l'echantillon `ps` dont provient `processes`. Les jauges et la
    /// liste ne battent pas a la meme cadence (spec 16.3) : sans cette date,
    /// une liste vieille de cinq secondes passerait pour aussi fraiche que le
    /// reste.
    public let procsSampledAt: Date
    public let diagnostics: [Diagnostic]
    public let verdict: VerdictLabel

    public init(version: Int = 1, timestamp: Date, ncpu: Int, os: String, arch: String,
                cpu: CPUSample, load: LoadSample?,
                memory: MemorySample?, swap: SwapSample?, throttle: ThrottleSample,
                sensors: SensorsSample = SensorsSample(),
                processes: [ProcessSample], procsAvailable: Bool = true,
                procsSampledAt: Date,
                diagnostics: [Diagnostic],
                verdict: VerdictLabel) {
        self.version = version
        self.timestamp = timestamp; self.ncpu = ncpu; self.os = os; self.arch = arch
        self.cpu = cpu
        self.load = load; self.memory = memory; self.swap = swap
        self.throttle = throttle; self.sensors = sensors
        self.processes = processes
        self.procsAvailable = procsAvailable
        self.procsSampledAt = procsSampledAt
        self.diagnostics = diagnostics; self.verdict = verdict
    }

    private enum CodingKeys: String, CodingKey {
        case version, timestamp, host, cpu, load, mem, swap, throttle
        case sensors, verdict, procs, diagnostics
        case procsAvailable = "procs_available"
        case procsSampledAt = "procs_sampled_at"
    }

    private enum HostKeys: String, CodingKey {
        case ncpu, os, arch
        case memTotalMB = "mem_total_mb"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(timestamp, forKey: .timestamp)

        var host = c.nestedContainer(keyedBy: HostKeys.self, forKey: .host)
        try host.encode(ncpu, forKey: .ncpu)
        // Memoire illisible : sa taille totale l'est aussi. Annoncer 0 Mo de
        // RAM serait pire que ne rien annoncer.
        try host.encode(memory?.totalMB, forKey: .memTotalMB)
        try host.encode(os, forKey: .os)
        try host.encode(arch, forKey: .arch)

        try c.encode(cpu, forKey: .cpu)
        try c.encode(load, forKey: .load)
        try c.encode(memory, forKey: .mem)
        try c.encode(swap, forKey: .swap)
        try c.encode(throttle, forKey: .throttle)
        try c.encode(sensors, forKey: .sensors)
        try c.encode(verdict, forKey: .verdict)
        try c.encode(processes, forKey: .procs)
        try c.encode(diagnostics, forKey: .diagnostics)
        try c.encode(procsAvailable, forKey: .procsAvailable)
        try c.encode(procsSampledAt, forKey: .procsSampledAt)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        timestamp = try c.decode(Date.self, forKey: .timestamp)

        let host = try c.nestedContainer(keyedBy: HostKeys.self, forKey: .host)
        ncpu = try host.decode(Int.self, forKey: .ncpu)
        os = try host.decode(String.self, forKey: .os)
        arch = try host.decode(String.self, forKey: .arch)

        cpu = try c.decode(CPUSample.self, forKey: .cpu)
        load = try c.decodeIfPresent(LoadSample.self, forKey: .load) ?? nil
        memory = try c.decodeIfPresent(MemorySample.self, forKey: .mem) ?? nil
        swap = try c.decodeIfPresent(SwapSample.self, forKey: .swap) ?? nil
        throttle = try c.decode(ThrottleSample.self, forKey: .throttle)
        sensors = try c.decodeIfPresent(SensorsSample.self, forKey: .sensors)
                  ?? SensorsSample()
        verdict = try c.decode(VerdictLabel.self, forKey: .verdict)
        processes = try c.decode([ProcessSample].self, forKey: .procs)
        diagnostics = try c.decode([Diagnostic].self, forKey: .diagnostics)
        // Absentes d'un document produit par le script : defauts honnetes.
        procsAvailable = try c.decodeIfPresent(Bool.self, forKey: .procsAvailable) ?? true
        procsSampledAt = try c.decodeIfPresent(Date.self, forKey: .procsSampledAt)
                         ?? timestamp
    }
}
```

- [ ] **Étape 5 : renommer les clés des types imbriqués**

Les quatre premiers n'ont que des champs non optionnels : des `CodingKeys`
suffisent, l'encodage synthétisé fait le reste. Les trois derniers portent des
optionnels et exigent un `encode(to:)` explicite, sinon leurs absences
disparaîtraient du document au lieu de s'y écrire `null`.

`CPUSample` :

```swift
    private enum CodingKeys: String, CodingKey {
        case busy, idle
        case user = "usr"
        case system = "sys"
    }
```

`MemorySample` :

```swift
    private enum CodingKeys: String, CodingKey {
        case usedMB = "used_mb", totalMB = "total_mb", wiredMB = "wired_mb"
        case compressedMB = "compressed_mb", percent = "pct"
    }
```

`SwapSample` :

```swift
    private enum CodingKeys: String, CodingKey {
        case usedMB = "used_mb", totalMB = "total_mb", percent = "pct"
    }
```

`LoadSample` :

```swift
    private enum CodingKeys: String, CodingKey {
        case m1, m5, m15, trend
        case percent = "pct"
    }
```

`BatterySample` — les trois champs sont optionnels et s'écrivent `null` :

```swift
    private enum CodingKeys: String, CodingKey {
        case percent = "pct", condition, cycles
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(percent, forKey: .percent)
        try c.encode(condition, forKey: .condition)
        try c.encode(cycles, forKey: .cycles)
    }
```

`ThrottleSample` — même traitement, trois champs optionnels :

```swift
    private enum CodingKeys: String, CodingKey {
        case level, cause, battery
        case speedLimit = "speed_limit"
        case powerSource = "power_source"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(speedLimit, forKey: .speedLimit)
        try c.encode(level, forKey: .level)
        try c.encode(cause, forKey: .cause)
        try c.encode(powerSource, forKey: .powerSource)
        try c.encode(battery, forKey: .battery)
    }
```

`ProcessSample` — `power` est toujours nul côté natif (spec §3.2) et doit
pourtant figurer, sinon le document n'est pas celui du script :

```swift
    private enum CodingKeys: String, CodingKey {
        case pid, name, cpu, score, guilty, power
        case memMB = "mem_mb"
        case isProtected = "protected"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pid, forKey: .pid)
        try c.encode(name, forKey: .name)
        try c.encode(cpu, forKey: .cpu)
        try c.encode(memMB, forKey: .memMB)
        // L'impact energetique n'existe que dans `top -stats power`, dont ce
        // moteur s'eloigne (spec 3.2). La cle existe, sa valeur est nulle : le
        // document reste celui du script, sans mesure inventee.
        try c.encodeNil(forKey: .power)
        try c.encode(score, forKey: .score)
        try c.encode(guilty, forKey: .guilty)
        try c.encode(isProtected, forKey: .isProtected)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = try c.decode(Int32.self, forKey: .pid)
        name = try c.decode(String.self, forKey: .name)
        cpu = try c.decode(Double.self, forKey: .cpu)
        memMB = try c.decode(Int.self, forKey: .memMB)
        score = try c.decode(Double.self, forKey: .score)
        guilty = try c.decode(Bool.self, forKey: .guilty)
        isProtected = try c.decode(Bool.self, forKey: .isProtected)
    }
```

- [ ] **Étape 6 : lancer les tests**

```bash
cd app && swift test --filter SnapshotTests
```

Attendu : SUCCÈS. Corriger les appels d'initialiseur devenus incomplets dans
`NativeSource.swift` (ajouter `procsSampledAt: Date()` provisoirement — la
tâche 2 le rendra juste) et dans les autres tests.

- [ ] **Étape 7 : renforcer le test de concordance**

Les deux moteurs émettant désormais le même schéma, remplacer les comparaisons
champ par champ de `ConcordanceTests` par une comparaison structurelle. Ajouter
à `app/Tests/MonitorCoreTests/ConcordanceTests.swift` :

```swift
    // Les deux moteurs emettent le meme schema (spec 16.1) : leurs documents
    // doivent avoir exactement la meme forme, aux deux cles supplementaires du
    // moteur natif pres. Un champ renomme d'un cote se voit ici, pas six mois
    // plus tard dans l'application.
    func testLesDeuxDocumentsOntLaMemeForme() throws {
        let script = try sortieDuScript()

        let source = NativeSource()
        _ = try source.snapshot(refreshingProcesses: true)
        Thread.sleep(forTimeInterval: 0.5)
        let natif = try source.snapshot(refreshingProcesses: true)

        let encodeur = JSONEncoder()
        encodeur.dateEncodingStrategy = .iso8601
        let data = try encodeur.encode(natif)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        let supplements: Set<String> = ["procs_available", "procs_sampled_at"]
        XCTAssertEqual(Set(obj.keys).subtracting(supplements),
                       Set(script.keys),
                       "les deux documents n'ont pas les memes cles de premier niveau")

        for bloc in ["host", "cpu", "mem", "swap", "throttle", "sensors", "verdict"] {
            guard let cote = script[bloc] as? [String: Any] else { continue }
            let natif = try XCTUnwrap(obj[bloc] as? [String: Any],
                                      "bloc \(bloc) absent du document natif")
            XCTAssertEqual(Set(natif.keys), Set(cote.keys),
                           "le bloc \(bloc) n'a pas les memes cles des deux cotes")
        }

        if let procScript = (script["procs"] as? [[String: Any]])?.first,
           let procNatif = (obj["procs"] as? [[String: Any]])?.first {
            XCTAssertEqual(Set(procNatif.keys), Set(procScript.keys),
                           "une entree de procs n'a pas les memes cles")
        }
    }
```

- [ ] **Étape 8 : lancer toute la suite**

```bash
cd app && swift test
```

Attendu : SUCCÈS, 78 tests environ (71 avant, plus les nouveaux).

- [ ] **Étape 9 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorCore/Snapshot.swift app/Tests/MonitorCoreTests/
git commit -m "feat: encoder le Snapshot au schema de la spec 4.1

Le contrat emettait du camelCase a plat la ou la spec 4.1 definit un schema
snake_case imbrique, celui que le script produit deja. Les deux documents
n'etaient pas interchangeables. Les nuls sont desormais explicites, comme cote
script, et ConcordanceTests compare les deux formes cle par cle.

sensors et procsSampledAt entrent dans le contrat."
```

---

## Tâche 2 : liste complète, cache de processus, fraîcheur

`NativeSource` tronque la liste à dix entrées et relance `ps` à chaque
instantané. Le jalon 1 a besoin de l'inverse : la liste complète pour que la vue
puisse trier (spec §16.2), et un cache pour que les jauges ne paient pas `ps`
(spec §16.3/§16.4).

**Fichiers :**
- Modifier : `app/Sources/MonitorCore/MetricsSource.swift`
- Modifier : `app/Sources/MonitorCore/NativeSource.swift`
- Modifier : `app/Tests/MonitorCoreTests/NativeSourceTests.swift`

**Interfaces :**
- Consomme : `Snapshot(... procsSampledAt:)` de la tâche 1 ;
  `ProcessSampler.sample()`, `Scoring.rankingSize`, `Scoring.analyze`.
- Produit : `MetricsSource.snapshot(refreshingProcesses: Bool) throws ->
  Snapshot`. `Snapshot.processes` porte tous les processus lus par `ps`, triés
  par score décroissant. `guiltyCount` reste calculé sur les
  `Scoring.rankingSize` premiers.

- [ ] **Étape 1 : écrire le test qui échoue**

Dans `app/Tests/MonitorCoreTests/NativeSourceTests.swift`, remplacer
`testClassementTronqueEtCoherentAvecGuiltyProcs` par :

```swift
    // La vue doit pouvoir trier par memoire ou par CPU (spec 16.2), ce qu'un
    // top-10 deja trie par score interdit. Le Snapshot porte donc tout.
    func testLaListeEstComplete() throws {
        let src = NativeSource()
        _ = try src.snapshot(refreshingProcesses: true)
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot(refreshingProcesses: true)

        XCTAssertGreaterThan(s.processes.count, 50,
                             "la liste est tronquee : le tri par memoire serait faux")
        XCTAssertTrue(s.processes.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
        XCTAssertEqual(s.processes, s.processes.sorted { $0.score > $1.score })
    }

    // Le comptage des coupables reste sur le top-10 par score : c'est ce que la
    // vue montrera par defaut, et un coupable compte mais jamais montre est un
    // diagnostic que l'utilisateur ne peut pas verifier.
    func testGuiltyProcsCompteSurLeTopDix() throws {
        let src = NativeSource()
        _ = try src.snapshot(refreshingProcesses: true)
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot(refreshingProcesses: true)

        let attendu = s.processes.prefix(Scoring.rankingSize).filter(\.guilty).count
        let annonce = s.diagnostics.first { $0.code == "guilty_procs" }
        if attendu > 0 {
            XCTAssertTrue(try XCTUnwrap(annonce).message.hasPrefix("\(attendu) processus"))
        } else {
            XCTAssertNil(annonce)
        }
    }

    // Sans rafraichissement, ps n'est pas relance : la liste et sa date ne
    // bougent pas, tout le reste est neuf. C'est ce qui permet aux jauges de
    // battre a 1 s pendant que la liste coute une seconde.
    func testSansRafraichissementLaListeEstReutilisee() throws {
        let src = NativeSource()
        _ = try src.snapshot(refreshingProcesses: true)
        Thread.sleep(forTimeInterval: 0.3)
        let avec = try src.snapshot(refreshingProcesses: true)

        Thread.sleep(forTimeInterval: 0.3)
        let debut = Date()
        let sans = try src.snapshot(refreshingProcesses: false)
        let cout = Date().timeIntervalSince(debut)

        XCTAssertEqual(sans.processes.map(\.pid), avec.processes.map(\.pid),
                       "la liste a change alors qu'on ne l'a pas rafraichie")
        XCTAssertEqual(sans.procsSampledAt, avec.procsSampledAt,
                       "la date de l'echantillon doit rester celle du dernier ps")
        XCTAssertGreaterThan(sans.timestamp, avec.timestamp,
                             "le reste de l'instantane, lui, est neuf")
        XCTAssertLessThan(cout, 0.5,
                          "un instantane sans ps doit couter bien moins qu'avec")
    }

    // Premier instantane sans liste demandee : il n'y a rien en cache. Une
    // liste vide doit alors s'annoncer indisponible, pas calme.
    func testPremierInstantaneSansListeEstAnnonceIndisponible() throws {
        let s = try NativeSource().snapshot(refreshingProcesses: false)
        XCTAssertTrue(s.processes.isEmpty)
        XCTAssertFalse(s.procsAvailable)
        XCTAssertTrue(s.diagnostics.map(\.code).contains("procs_unavailable"))
    }
```

- [ ] **Étape 2 : lancer le test pour vérifier qu'il échoue**

```bash
cd app && swift test --filter NativeSourceTests
```

Attendu : ÉCHEC de compilation — `snapshot(refreshingProcesses:)` n'existe pas.

- [ ] **Étape 3 : changer le protocole**

`app/Sources/MonitorCore/MetricsSource.swift` :

```swift
import Foundation

/// Seule couche qui sache comment les mesures sont obtenues.
public protocol MetricsSource: Sendable {
    /// - Parameter refreshingProcesses: relancer `ps` ou reutiliser le dernier
    ///   echantillon. Les jauges coutent ~100 ms, `ps` de 250 ms a 1,5 s : les
    ///   deux cadences sont decouplees (spec 16.3), et l'appelant dit laquelle
    ///   il sert. Un conformant incapable de dissocier les deux — `ScriptSource`,
    ///   dont le script fait tout ou rien — ignore le drapeau et rafraichit
    ///   toujours.
    func snapshot(refreshingProcesses: Bool) throws -> Snapshot
}
```

- [ ] **Étape 4 : cacher la liste dans `NativeSource`**

Dans `app/Sources/MonitorCore/NativeSource.swift`, ajouter aux propriétés :

```swift
    private var lastProcesses: [ProcessSample]?
    private var lastProcessesAt: Date?
```

Remplacer la signature et le bloc des processus :

```swift
    public func snapshot(refreshingProcesses: Bool) throws -> Snapshot {
```

```swift
        // `ps` n'est relance que si on le demande. Entre deux echantillons, la
        // liste precedente est rendue telle quelle avec sa date : une mesure
        // reutilisee est une mesure datee, jamais une mesure presentee comme
        // neuve.
        if refreshingProcesses {
            if let rates = try? processes.sample() {
                var samples: [ProcessSample] = rates.map { r in
                    let sc = Scoring.score(cpu: r.cpuPercent, memMB: r.memMB)
                    return ProcessSample(
                        pid: r.pid, name: r.name, cpu: r.cpuPercent, memMB: r.memMB,
                        score: sc,
                        guilty: Scoring.isGuilty(score: sc, cpu: r.cpuPercent,
                                                 memMB: r.memMB),
                        isProtected: Scoring.isProtected(name: r.name, pid: r.pid))
                }
                samples.sort { $0.score > $1.score }
                lastProcesses = samples
                lastProcessesAt = Date()
            } else {
                lastProcesses = nil
                lastProcessesAt = Date()
            }
        }

        let samples = lastProcesses
        let sampledAt = lastProcessesAt ?? Date()

        // Le comptage porte sur le classement montre par defaut, pas sur les
        // 780 processus de la machine : un coupable annonce doit etre trouvable
        // dans la liste que l'interface affiche.
        let guiltyCount = samples.map {
            $0.prefix(Scoring.rankingSize).filter(\.guilty).count
        }
```

Et l'assemblage final :

```swift
        let (diagnostics, verdict) = Scoring.analyze(
            cpu: cpu, load: load, memory: memory, swap: swap,
            throttle: throttle, guiltyCount: guiltyCount, ncpu: ncpu)

        return Snapshot(timestamp: Date(), ncpu: ncpu, os: os, arch: arch,
                        cpu: cpu, load: load,
                        memory: memory, swap: swap, throttle: throttle,
                        processes: samples ?? [], procsAvailable: samples != nil,
                        procsSampledAt: sampledAt,
                        diagnostics: diagnostics, verdict: verdict)
```

- [ ] **Étape 5 : lancer les tests**

```bash
cd app && swift test --filter NativeSourceTests
```

Attendu : SUCCÈS. Mettre à jour les appels `snapshot()` de
`ConcordanceTests.swift` et de `Sources/monitor-native/main.swift` en
`snapshot(refreshingProcesses: true)`.

- [ ] **Étape 6 : lancer toute la suite**

```bash
cd app && swift test
```

Attendu : SUCCÈS.

- [ ] **Étape 7 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorCore/ app/Sources/monitor-native/ app/Tests/
git commit -m "feat: liste complete, cache de processus et date d'echantillon

La vue doit pouvoir trier par CPU ou memoire (spec 16.2), ce qu'un top-10 deja
trie par score interdit : le Snapshot porte desormais tout, et le comptage des
coupables reste sur les dix premiers par score.

snapshot(refreshingProcesses:) permet aux jauges de battre a 1 s sans payer la
seconde de ps, et procsSampledAt dit l'age reel de la liste plutot que de la
faire passer pour neuve."
```

---

## Tâche 3 : l'anneau des sparklines

Six minutes de mesures en mémoire, à 1 s. Structure pure, sans horloge : elle
reçoit des points, elle en rend au plus 360.

**Fichiers :**
- Créer : `app/Sources/MonitorApp/MetricsRing.swift`
- Créer : `app/Tests/MonitorAppTests/MetricsRingTests.swift`
- Modifier : `app/Package.swift`

**Interfaces :**
- Consomme : rien.
- Produit : `MetricsRing<T>` avec `capacity: Int`, `append(_ value: T)`,
  `values: [T]` (du plus ancien au plus récent), `count: Int`.

- [ ] **Étape 1 : déclarer les nouvelles cibles**

`app/Package.swift` :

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
        .target(name: "MonitorApp", dependencies: ["MonitorCore"]),
        .executableTarget(name: "monitor-native", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorAppTests", dependencies: ["MonitorApp"]),
    ]
)
```

- [ ] **Étape 2 : écrire le test qui échoue**

`app/Tests/MonitorAppTests/MetricsRingTests.swift` :

```swift
import XCTest
@testable import MonitorApp

final class MetricsRingTests: XCTestCase {

    func testRemplissageSimple() {
        var ring = MetricsRing<Double>(capacity: 3)
        ring.append(1); ring.append(2)
        XCTAssertEqual(ring.values, [1, 2])
        XCTAssertEqual(ring.count, 2)
    }

    // Le depassement est le cas normal, pas le cas limite : l'anneau tourne en
    // permanence des la sixieme minute.
    func testDebordementGardeLesPlusRecents() {
        var ring = MetricsRing<Double>(capacity: 3)
        for v in 1...5 { ring.append(Double(v)) }
        XCTAssertEqual(ring.values, [3, 4, 5])
        XCTAssertEqual(ring.count, 3)
    }

    func testAnneauVide() {
        let ring = MetricsRing<Double>(capacity: 3)
        XCTAssertTrue(ring.values.isEmpty)
        XCTAssertEqual(ring.count, 0)
    }

    // Une capacite nulle ou negative ne doit pas produire un anneau qui plante
    // a la premiere ecriture : elle est ramenee a 1.
    func testCapaciteDegenereeEstBornee() {
        var ring = MetricsRing<Double>(capacity: 0)
        ring.append(1); ring.append(2)
        XCTAssertEqual(ring.values, [2])
    }
}
```

- [ ] **Étape 3 : lancer le test pour vérifier qu'il échoue**

```bash
cd app && swift test --filter MetricsRingTests
```

Attendu : ÉCHEC — `MetricsRing` n'existe pas.

- [ ] **Étape 4 : écrire l'anneau**

`app/Sources/MonitorApp/MetricsRing.swift` :

```swift
import Foundation

/// Fenetre glissante de mesures, du plus ancien au plus recent.
///
/// Les sparklines montrent six minutes a 1 s, soit 360 points (spec 16.3). Un
/// tableau qu'on tronque par la tete recopie tout a chaque ecriture ; un
/// tampon circulaire ecrit a un seul endroit. A 360 points la difference est
/// theorique, mais l'ecriture a lieu chaque seconde pendant des heures.
struct MetricsRing<T> {
    private var storage: [T] = []
    private var head = 0
    let capacity: Int

    init(capacity: Int) {
        // Une capacite nulle rendrait `append` indefini ; on la ramene a 1
        // plutot que de faire echouer un appelant qui aurait mal calcule.
        self.capacity = max(1, capacity)
    }

    var count: Int { storage.count }

    /// Du plus ancien au plus recent — l'ordre du trace.
    var values: [T] {
        guard storage.count == capacity else { return storage }
        return Array(storage[head...] + storage[..<head])
    }

    mutating func append(_ value: T) {
        if storage.count < capacity {
            storage.append(value)
        } else {
            storage[head] = value
            head = (head + 1) % capacity
        }
    }
}
```

- [ ] **Étape 5 : lancer les tests**

```bash
cd app && swift test --filter MetricsRingTests
```

Attendu : SUCCÈS, 4 tests.

- [ ] **Étape 6 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Package.swift app/Sources/MonitorApp/ app/Tests/MonitorAppTests/
git commit -m "feat: anneau de mesures et cible MonitorApp

Fenetre glissante de 360 points pour les sparklines. Cible MonitorApp creee :
tout ce qui a une logique vit hors de l'executable, pour se tester sans ecran
(spec 16.6)."
```

---

## Tâche 4 : le `Sampler`

Deux horloges, un état publié, aucune vue. C'est le composant qui porte la
décision de cadence auto-limitée (§16.3) et la résilience aux erreurs.

**Fichiers :**
- Créer : `app/Sources/MonitorApp/Sampler.swift`
- Créer : `app/Tests/MonitorAppTests/SamplerTests.swift`

**Interfaces :**
- Consomme : `MetricsSource.snapshot(refreshingProcesses:)`, `MetricsRing`.
- Produit : `@MainActor final class Sampler: ObservableObject` avec
  `@Published private(set) var latest: Snapshot?`,
  `@Published private(set) var lastError: String?`,
  `@Published private(set) var cpuHistory: [Double]`,
  `@Published private(set) var memHistory: [Double]`,
  `@Published private(set) var loadHistory: [Double]`,
  `start()`, `stop()`, et `nextProcessDelay(cost: TimeInterval) -> TimeInterval`
  (statique, testable seule).

- [ ] **Étape 1 : écrire le test qui échoue**

`app/Tests/MonitorAppTests/SamplerTests.swift` :

```swift
import XCTest
@testable import MonitorApp
@testable import MonitorCore

/// Source de test : rend ce qu'on lui dit, compte ce qu'on lui demande.
final class FakeSource: MetricsSource, @unchecked Sendable {
    var refreshCount = 0
    var totalCount = 0
    var erreurALaProchaine = false

    struct Boom: Error {}

    func snapshot(refreshingProcesses: Bool) throws -> Snapshot {
        totalCount += 1
        if refreshingProcesses { refreshCount += 1 }
        if erreurALaProchaine {
            erreurALaProchaine = false
            throw Boom()
        }
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 42, user: 30, system: 12, idle: 58),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024,
                                 compressedMB: 512, percent: 50),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [Diagnostic(code: "all_clear", severity: 0, message: "ok")],
            verdict: .sain)
    }
}

@MainActor
final class SamplerTests: XCTestCase {

    // La regle de la spec 16.3 : jamais plus d'un quart du temps passe dans ps,
    // jamais moins de 2 s entre deux listes, jamais plus de 15 s.
    func testCadenceDesProcessusSAutoLimite() {
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 0.25), 2.0, accuracy: 0.001,
                       "machine saine : le plancher de 2 s s'applique")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 1.3), 5.2, accuracy: 0.001,
                       "machine bridee : quatre fois le cout mesure")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 10), 15.0, accuracy: 0.001,
                       "machine tres lente : le plafond evite que la liste derive")
    }

    func testLEtatEstPublieApresLePremierEchantillon() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertNotNil(sampler.latest)
        XCTAssertEqual(sampler.latest?.cpu.busy, 42)
        XCTAssertGreaterThan(source.totalCount, 0)
    }

    // Les sparklines se nourrissent des jauges, une valeur par tour.
    func testLHistoriqueSeRemplit() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertGreaterThan(sampler.cpuHistory.count, 1)
        XCTAssertEqual(sampler.cpuHistory.last, 42)
        XCTAssertEqual(sampler.memHistory.last, 50)
    }

    // Un echantillon en echec ne casse pas la boucle et n'efface rien : une
    // fenetre vide serait indiscernable d'une machine eteinte.
    func testUneErreurNEffacePasLEtat() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(150))
        source.erreurALaProchaine = true
        try await Task.sleep(for: .milliseconds(200))
        sampler.stop()

        XCTAssertNotNil(sampler.latest, "l'etat precedent a ete efface par une erreur")
        XCTAssertNotNil(sampler.lastError, "l'erreur n'est pas signalee")
    }

    func testStopArreteLesHorloges() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(200))
        sampler.stop()
        let apresArret = source.totalCount
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(source.totalCount, apresArret,
                       "les horloges tournent encore apres stop()")
    }
}
```

- [ ] **Étape 2 : lancer le test pour vérifier qu'il échoue**

```bash
cd app && swift test --filter SamplerTests
```

Attendu : ÉCHEC — `Sampler` n'existe pas.

- [ ] **Étape 3 : écrire le `Sampler`**

`app/Sources/MonitorApp/Sampler.swift` :

```swift
import Foundation
import MonitorCore

/// Boucle de rafraichissement : deux cadences, un seul etat publie.
///
/// Les jauges coutent ~100 ms et battent a 1 s. La liste de processus coute de
/// 250 ms a 1,5 s et se replanifie apres chaque echantillon a quatre fois son
/// cout mesure : le moniteur ne peut jamais occuper plus d'un quart du temps.
/// C'est la seule garantie qui l'empeche de devenir une part du probleme au
/// moment ou la machine souffre — et c'est exactement ce moment qu'il existe
/// pour observer.
///
/// La collecte tourne hors du fil principal ; seul l'etat publie revient
/// dessus. Une seconde de `ps` ne peut donc jamais figer l'interface.
@MainActor
public final class Sampler: ObservableObject {

    @Published public private(set) var latest: Snapshot?
    @Published public private(set) var lastError: String?
    @Published public private(set) var cpuHistory: [Double] = []
    @Published public private(set) var memHistory: [Double] = []
    @Published public private(set) var loadHistory: [Double] = []

    /// Six minutes a 1 s (spec 16.3).
    public static let historyCapacity = 360

    /// Plancher, plafond et facteur de la cadence des processus.
    static let minProcessDelay: TimeInterval = 2
    static let maxProcessDelay: TimeInterval = 15
    static let costFactor: Double = 4

    private let source: MetricsSource
    private let gaugeInterval: TimeInterval

    private var gaugeTask: Task<Void, Never>?
    private var processTask: Task<Void, Never>?

    private var cpuRing = MetricsRing<Double>(capacity: Sampler.historyCapacity)
    private var memRing = MetricsRing<Double>(capacity: Sampler.historyCapacity)
    private var loadRing = MetricsRing<Double>(capacity: Sampler.historyCapacity)

    public init(source: MetricsSource, gaugeInterval: TimeInterval = 1.0) {
        self.source = source
        self.gaugeInterval = gaugeInterval
    }

    /// Delai avant le prochain echantillon de processus.
    ///
    /// Quatre fois le cout mesure, borne entre 2 et 15 secondes. Le plancher
    /// evite de relancer `ps` plus souvent qu'utile sur machine rapide ; le
    /// plafond evite qu'une machine tres lente ne fasse deriver la liste vers
    /// l'oubli.
    public static func nextProcessDelay(cost: TimeInterval) -> TimeInterval {
        min(maxProcessDelay, max(minProcessDelay, cost * costFactor))
    }

    public func start() {
        guard gaugeTask == nil else { return }

        gaugeTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.tick(refreshingProcesses: false)
                try? await Task.sleep(for: .seconds(self.gaugeInterval))
            }
        }

        processTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let debut = Date()
                await self.tick(refreshingProcesses: true)
                let cout = Date().timeIntervalSince(debut)
                try? await Task.sleep(for: .seconds(Self.nextProcessDelay(cost: cout)))
            }
        }
    }

    public func stop() {
        gaugeTask?.cancel(); gaugeTask = nil
        processTask?.cancel(); processTask = nil
    }

    private func tick(refreshingProcesses: Bool) async {
        let source = self.source
        // La collecte quitte le fil principal ; l'etat y revient.
        let resultat = await Task.detached(priority: .utility) { () -> Result<Snapshot, Error> in
            do { return .success(try source.snapshot(refreshingProcesses: refreshingProcesses)) }
            catch { return .failure(error) }
        }.value

        switch resultat {
        case .success(let snap):
            latest = snap
            lastError = nil
            record(snap)
        case .failure(let error):
            // On n'efface rien : l'interface continue d'afficher le dernier
            // etat valable, avec son age.
            lastError = String(describing: error)
        }
    }

    private func record(_ snap: Snapshot) {
        cpuRing.append(snap.cpu.busy)
        cpuHistory = cpuRing.values
        if let mem = snap.memory {
            memRing.append(Double(mem.percent))
            memHistory = memRing.values
        }
        if let load = snap.load {
            loadRing.append(Double(load.percent))
            loadHistory = loadRing.values
        }
    }
}
```

- [ ] **Étape 4 : lancer les tests**

```bash
cd app && swift test --filter SamplerTests
```

Attendu : SUCCÈS, 5 tests.

- [ ] **Étape 5 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorApp/Sampler.swift app/Tests/MonitorAppTests/SamplerTests.swift
git commit -m "feat: Sampler a deux cadences dont une auto-limitee

Les jauges battent a 1 s, la liste de processus se replanifie a quatre fois son
cout mesure, entre 2 et 15 s : le moniteur ne peut jamais occuper plus d'un
quart du temps, ce qui l'empeche de peser au moment ou la machine souffre.

Un echantillon en echec n'efface pas l'etat precedent : une fenetre vide serait
indiscernable d'une machine eteinte."
```

---

## Tâche 5 : la sparkline et les jauges

**Fichiers :**
- Créer : `app/Sources/MonitorMac/Sparkline.swift`
- Créer : `app/Sources/MonitorMac/GaugesView.swift`
- Modifier : `app/Package.swift`

**Interfaces :**
- Consomme : `Sampler.cpuHistory`, `Sampler.memHistory`, `Sampler.loadHistory`,
  `Snapshot`.
- Produit : `Sparkline(values: [Double], maximum: Double)` ;
  `GaugesView(snapshot: Snapshot, cpu: [Double], mem: [Double], load: [Double])`.

- [ ] **Étape 1 : déclarer la cible exécutable**

Dans `app/Package.swift`, ajouter au tableau `products` :

```swift
        .executable(name: "MonitorMac", targets: ["MonitorMac"]),
```

et aux `targets` :

```swift
        .executableTarget(name: "MonitorMac", dependencies: ["MonitorApp", "MonitorCore"]),
```

- [ ] **Étape 2 : écrire la sparkline**

`app/Sources/MonitorMac/Sparkline.swift` :

```swift
import SwiftUI

/// Trace une serie sur toute la largeur disponible.
///
/// Dessinee a la main plutot qu'avec Swift Charts : la courbe n'a ni axes, ni
/// legende, ni interaction, et le paquet ne declare aucune dependance. Un
/// `Path` fait exactement ce qu'il faut en vingt lignes.
struct Sparkline: View {
    let values: [Double]
    /// Echelle fixe, jamais l'auto-echelle : une courbe qui se remet a l'echelle
    /// a chaque point fait paraitre identiques 3 % et 90 % de charge.
    let maximum: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            Path { path in
                guard values.count > 1, maximum > 0 else { return }
                let pas = geo.size.width / CGFloat(values.count - 1)
                for (i, v) in values.enumerated() {
                    let ratio = min(1, max(0, v / maximum))
                    let point = CGPoint(x: CGFloat(i) * pas,
                                        y: geo.size.height * (1 - ratio))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(height: 28)
        .accessibilityHidden(true)
    }
}
```

- [ ] **Étape 3 : écrire les jauges**

`app/Sources/MonitorMac/GaugesView.swift` :

```swift
import MonitorCore
import SwiftUI

/// Cinq jauges : CPU, charge, memoire, swap, bridage.
///
/// Chaque jauge affiche une mesure absente comme absente. Une barre a zero et
/// une mesure illisible se ressemblent trop pour partager le meme rendu — la
/// seconde ecrit un tiret cadratin.
struct GaugesView: View {
    let snapshot: Snapshot
    let cpu: [Double]
    let mem: [Double]
    let load: [Double]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            gauge("CPU", value: snapshot.cpu.busy, unit: "%",
                  detail: String(format: "usr %.0f · sys %.0f",
                                 snapshot.cpu.user, snapshot.cpu.system),
                  history: cpu, maximum: 100)

            gauge("CHARGE", value: snapshot.load.map { Double($0.percent) }, unit: "%",
                  detail: snapshot.load.map {
                      String(format: "%.2f pour %d threads", $0.m1, snapshot.ncpu)
                  } ?? "getloadavg muet",
                  history: load, maximum: 200)

            gauge("MÉMOIRE", value: snapshot.memory.map { Double($0.percent) }, unit: "%",
                  detail: snapshot.memory.map { "\($0.usedMB) / \($0.totalMB) Mo" }
                          ?? "host_statistics64 muet",
                  history: mem, maximum: 100)

            gauge("SWAP", value: snapshot.swap.map { Double($0.percent) }, unit: "%",
                  detail: snapshot.swap.map { "\($0.usedMB) Mo actifs" }
                          ?? "vm.swapusage muet",
                  history: [], maximum: 100)

            gauge("BRIDAGE", value: snapshot.throttle.speedLimit.map(Double.init), unit: "%",
                  detail: snapshot.throttle.cause?.rawValue ?? "IOPM muet",
                  history: [], maximum: 100)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func gauge(_ title: String, value: Double?, unit: String,
                       detail: String, history: [Double], maximum: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let value {
                Text(String(format: "%.0f%@", value, unit))
                    .font(.system(.title2, design: .rounded).monospacedDigit())
            } else {
                // Mesure absente : un tiret, jamais un zero.
                Text("—").font(.system(.title2, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Sparkline(values: history, maximum: maximum)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
```

Une seule fonction `gauge`, dont le paramètre est optionnel : Swift promeut
automatiquement `Double` en `Double?` à l'appel, donc `snapshot.cpu.busy` passe
sans conversion explicite. Ne pas ajouter de surcharge non optionnelle — les
deux se disputeraient chaque appel.

- [ ] **Étape 4 : vérifier que ça compile**

```bash
cd app && swift build
```

Attendu : SUCCÈS.

- [ ] **Étape 5 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Package.swift app/Sources/MonitorMac/
git commit -m "feat: jauges et sparklines

Cinq jauges avec courbe sur six minutes, tracee a la main plutot qu'avec Swift
Charts — pas d'axes, pas de legende, pas de dependance. L'echelle est fixe : une
courbe auto-echellee fait paraitre identiques 3 % et 90 % de charge.

Une mesure absente ecrit un tiret, jamais un zero."
```

---

## Tâche 6 : le bandeau de diagnostic

**Fichiers :**
- Créer : `app/Sources/MonitorMac/DiagnosticView.swift`

**Interfaces :**
- Consomme : `Snapshot.diagnostics`, `Snapshot.verdict`, `Diagnostic.severity`.
- Produit : `DiagnosticView(verdict: VerdictLabel, diagnostics: [Diagnostic])`.

- [ ] **Étape 1 : écrire la vue**

`app/Sources/MonitorMac/DiagnosticView.swift` :

```swift
import MonitorCore
import SwiftUI

/// Le verdict et les phrases qui l'expliquent.
///
/// Le verdict se derive du maximum des severites : un bandeau non vert a donc
/// toujours au moins un diagnostic pour le justifier, par construction. On
/// affiche les deux ensemble parce que l'un sans l'autre a deja fait des
/// degats — un bandeau inexplique dans le script, un diagnostic invisible dans
/// le verdict.
struct DiagnosticView: View {
    let verdict: VerdictLabel
    let diagnostics: [Diagnostic]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(couleur(verdict.level)).frame(width: 10, height: 10)
                Text(verdict.rawValue)
                    .font(.headline)
                    .foregroundStyle(couleur(verdict.level))
            }

            ForEach(diagnostics, id: \.code) { d in
                HStack(alignment: .top, spacing: 6) {
                    Text(d.code)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: 160, alignment: .leading)
                    Text(d.message)
                        .font(.callout)
                        .foregroundStyle(couleur(d.severity))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private func couleur(_ severity: Int) -> Color {
        switch severity {
        case 0: return .green
        case 1: return .primary
        case 2: return .orange
        default: return .red
        }
    }
}
```

- [ ] **Étape 2 : vérifier que ça compile**

```bash
cd app && swift build
```

Attendu : SUCCÈS.

- [ ] **Étape 3 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorMac/DiagnosticView.swift
git commit -m "feat: bandeau de diagnostic

Le verdict et les phrases qui l'expliquent, jamais l'un sans l'autre : chacun
seul a deja fait des degats dans ce projet."
```

---

## Tâche 7 : la liste de processus

Triable par trois clés — le tri par énergie a disparu, la mesure n'existe pas
(spec §16.2). L'en-tête affiche l'âge réel de l'échantillon.

**Fichiers :**
- Créer : `app/Sources/MonitorMac/ProcessListView.swift`

**Interfaces :**
- Consomme : `Snapshot.processes`, `Snapshot.procsAvailable`,
  `Snapshot.procsSampledAt`, `Scoring.rankingSize`.
- Produit : `ProcessListView(snapshot: Snapshot)`.

- [ ] **Étape 1 : écrire la vue**

`app/Sources/MonitorMac/ProcessListView.swift` :

```swift
import MonitorCore
import SwiftUI

/// `Table` exige des lignes identifiables. Le PID est unique a l'interieur d'un
/// instantane, ce qui suffit ici — la conformance vit dans la couche vue plutot
/// que dans le contrat, parce que c'est une exigence de SwiftUI, pas du modele.
extension ProcessSample: Identifiable {
    public var id: Int32 { pid }
}

/// Le classement des processus, trie a l'affichage.
///
/// Le `Snapshot` porte les ~780 processus de la machine ; la vue trie et
/// n'affiche que les dix premiers selon la cle choisie (spec 16.2). Trier ici
/// plutot que dans le moteur est ce qui rend le tri par memoire honnete : un
/// top-10 par score reordonne par memoire ne serait pas le top-10 par memoire.
///
/// L'age de l'echantillon est affiche en permanence, pas au-dela d'un seuil :
/// un seuil creerait deux regimes d'affichage dont l'un ment par omission.
struct ProcessListView: View {
    let snapshot: Snapshot

    enum Cle: String, CaseIterable, Identifiable {
        case score = "Score", cpu = "CPU", memoire = "Mémoire"
        var id: String { rawValue }
    }

    @State private var cle: Cle = .score

    private var classement: [ProcessSample] {
        let tries: [ProcessSample]
        switch cle {
        case .score:   tries = snapshot.processes.sorted { $0.score > $1.score }
        case .cpu:     tries = snapshot.processes.sorted { $0.cpu > $1.cpu }
        case .memoire: tries = snapshot.processes.sorted { $0.memMB > $1.memMB }
        }
        return Array(tries.prefix(Scoring.rankingSize))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Trier par", selection: $cle) {
                    ForEach(Cle.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Spacer()

                Text(ageDeLaMesure)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if !snapshot.procsAvailable {
                Text("Liste des processus illisible (ps n'a pas répondu).")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Table(classement) {
                TableColumn("PID") { p in
                    Text("\(p.pid)").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(60)

                TableColumn("Processus") { p in
                    HStack(spacing: 6) {
                        if p.isProtected {
                            // Protege et coupable se cumulent : un processus
                            // protege peut parfaitement etre celui qui pese.
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .help("Processus protégé : son arrêt casserait la session")
                        }
                        if p.guilty {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help("Dépasse les seuils de surcharge")
                        }
                        Text(p.name)
                    }
                }

                TableColumn("CPU") { p in
                    Text(String(format: "%.1f %%", p.cpu)).monospacedDigit()
                }
                .width(70)

                TableColumn("Mémoire") { p in
                    Text("\(p.memMB) Mo").monospacedDigit()
                }
                .width(90)

                TableColumn("Score") { p in
                    Text(String(format: "%.1f", p.score)).monospacedDigit()
                }
                .width(70)
            }
            .frame(minHeight: 240)
        }
        .padding(.horizontal)
    }

    private var ageDeLaMesure: String {
        let age = Int(Date().timeIntervalSince(snapshot.procsSampledAt).rounded())
        let total = snapshot.processes.count
        return "\(total) processus · mesurés il y a \(max(0, age)) s"
    }
}
```

- [ ] **Étape 2 : vérifier que ça compile**

```bash
cd app && swift build
```

Attendu : SUCCÈS.

- [ ] **Étape 3 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorMac/ProcessListView.swift
git commit -m "feat: liste de processus triable par trois cles

Le tri se fait a l'affichage sur la liste complete : un top-10 par score
reordonne par memoire ne serait pas le top-10 par memoire. Le tri par energie a
disparu, la mesure n'existe pas dans ce moteur (spec 3.2).

L'age de l'echantillon est affiche en permanence plutot qu'au-dela d'un seuil,
qui creerait un regime d'affichage qui ment par omission."
```

---

## Tâche 8 : la fenêtre, le bundle, et l'essai des notifications

**Fichiers :**
- Créer : `app/Sources/MonitorMac/MonitorMacApp.swift`
- Créer : `app/make_app.sh`

**Interfaces :**
- Consomme : `Sampler`, `GaugesView`, `DiagnosticView`, `ProcessListView`,
  `NativeSource`.
- Produit : `Monitor Mac.app`, double-cliquable.

- [ ] **Étape 1 : écrire le point d'entrée**

Le fichier ne doit **pas** s'appeler `main.swift` : `@main` et un fichier
`main.swift` sont incompatibles dans une même cible.

`app/Sources/MonitorMac/MonitorMacApp.swift` :

```swift
import MonitorApp
import MonitorCore
import SwiftUI

@main
struct MonitorMacApp: App {
    @StateObject private var sampler = Sampler(source: NativeSource())

    var body: some Scene {
        WindowGroup("Monitor Mac") {
            ContentView(sampler: sampler)
                .frame(minWidth: 900, minHeight: 640)
                .onAppear { sampler.start() }
                .onDisappear { sampler.stop() }
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @ObservedObject var sampler: Sampler

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snap = sampler.latest {
                GaugesView(snapshot: snap,
                           cpu: sampler.cpuHistory,
                           mem: sampler.memHistory,
                           load: sampler.loadHistory)
                Divider()
                DiagnosticView(verdict: snap.verdict, diagnostics: snap.diagnostics)
                Divider()
                ProcessListView(snapshot: snap)
            } else {
                // Premier instantane : les compteurs CPU ont besoin d'une
                // reference precedente, il n'y a rien a montrer avant.
                ProgressView("Première mesure…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let erreur = sampler.lastError {
                Text("Dernière mesure en échec : \(erreur)")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
            }
        }
        .padding(.vertical)
    }
}
```

- [ ] **Étape 2 : vérifier que ça compile et tourne**

```bash
cd app && swift build && swift run MonitorMac
```

Attendu : une fenêtre s'ouvre, les jauges se remplissent après une seconde, la
liste après deux. Fermer la fenêtre pour rendre la main.

- [ ] **Étape 3 : écrire `make_app.sh`**

`app/make_app.sh` :

```bash
#!/bin/bash
#
# Assemble Monitor Mac.app a partir du binaire compile par SwiftPM.
#
# Aucune etape ne demande Xcode : le resultat est une application
# double-cliquable, signee ad-hoc, suffisante pour un usage personnel (spec 10).
set -euo pipefail

cd "$(dirname "$0")"

CONFIG=release
BUILD_DIR=".build/${CONFIG}"
APP="Monitor Mac.app"

swift build -c "$CONFIG" --product MonitorMac

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BUILD_DIR/MonitorMac" "$APP/Contents/MacOS/MonitorMac"

# L'identifiant de bundle n'est pas cosmetique : les notifications du jalon 3
# en dependent, et elles ne partent pas depuis un binaire nu.
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>Monitor Mac</string>
    <key>CFBundleDisplayName</key>       <string>Monitor Mac</string>
    <key>CFBundleIdentifier</key>        <string>local.monitormac</string>
    <key>CFBundleVersion</key>           <string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleExecutable</key>        <string>MonitorMac</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>LSApplicationCategoryType</key> <string>public.app-category.utilities</string>
    <key>LSUIElement</key>               <false/>
    <key>NSHighResolutionCapable</key>   <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

echo "OK : $(pwd)/$APP"
```

```bash
chmod +x app/make_app.sh
```

- [ ] **Étape 4 : construire et lancer le bundle**

```bash
cd app && ./make_app.sh && open "Monitor Mac.app"
```

Attendu : l'application s'ouvre depuis le Finder, avec son nom dans la barre de
menus.

- [ ] **Étape 5 : l'essai jetable des notifications**

Le risque de §16.7. Ce code n'est **pas** conservé : il répond à une question,
il ne devient pas une fonction. Ajouter temporairement dans `ContentView.body`,
sous `.onAppear` :

```swift
                .task {
                    let centre = UNUserNotificationCenter.current()
                    do {
                        let accorde = try await centre.requestAuthorization(
                            options: [.alert, .sound])
                        print("ESSAI notifications : autorisation = \(accorde)")
                    } catch {
                        print("ESSAI notifications : ECHEC — \(error)")
                    }
                }
```

avec `import UserNotifications` en tête de fichier.

```bash
cd app && ./make_app.sh && open "Monitor Mac.app"
```

Puis lire le résultat :

```bash
log show --last 2m --predicate 'process == "MonitorMac"' | grep ESSAI
```

Consigner la réponse dans le journal SDD, **retirer le code d'essai**, et
reconstruire. Si l'autorisation échoue depuis un bundle signé ad-hoc, le jalon 3
devra livrer les alertes autrement — un bandeau persistant dans la fenêtre
plutôt que des notifications système. Mieux vaut le savoir maintenant.

- [ ] **Étape 6 : lancer toute la suite une dernière fois**

```bash
cd app && swift test
```

Attendu : SUCCÈS.

```bash
cd /Users/jonathan/Desktop/work/monitor_mac && bash tests/run_tests.sh
```

Attendu : 125 tests réussis, 0 échec — le script n'a pas été touché par ce
jalon, et doit le rester.

- [ ] **Étape 7 : commiter**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
git add app/Sources/MonitorMac/MonitorMacApp.swift app/make_app.sh
git commit -m "feat: fenetre, bundle .app et signature ad-hoc

Monitor Mac.app est double-cliquable et n'a demande aucune ouverture d'Xcode.
L'identifiant de bundle n'est pas cosmetique : les notifications du jalon 3 en
dependent, et un essai jetable a verifie qu'elles partent depuis un bundle signe
ad-hoc."
```

- [ ] **Étape 8 : ignorer le bundle construit**

```bash
cd /Users/jonathan/Desktop/work/monitor_mac
printf 'app/Monitor Mac.app/\n' >> .gitignore
git add .gitignore
git commit -m "chore: ignorer le bundle construit"
```

---

## Ce que ce jalon ne fait pas

Aucun bouton d'arrêt (jalon 2), aucune alerte ni notification (jalon 3), aucun
historique sur disque (jalon 3), aucun capteur — `sensors.available` reste
`false` et les trois valeurs nulles, ce qui est le comportement attendu tant que
les privilèges ne sont pas demandés (spec §4.2).

## Vérification finale du jalon

1. `swift test` — toute la suite Swift au vert.
2. `bash tests/run_tests.sh` — 125 tests shell, inchangés.
3. `./make_app.sh && open "Monitor Mac.app"` — la fenêtre s'ouvre, les jauges
   bougent chaque seconde, la liste se rafraîchit plus lentement en annonçant
   son âge, le bandeau nomme le verdict et ses raisons.
4. Sur cette machine bridée à 20 %, le verdict doit être `SURCHARGE` et le
   bandeau doit mentionner `battery_service` — le diagnostic que le défaut C1
   faisait disparaître.
