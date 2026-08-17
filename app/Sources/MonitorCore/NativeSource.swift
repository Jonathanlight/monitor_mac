import Darwin      // sysctlbyname et xsw_usage, pour le swap ; uname pour l'arch
import Foundation

/// Assemble les mesures en un instantané.
///
/// Deux cadences cohabitent : les compteurs CPU et les temps par processus
/// demandent une reference precedente, tandis que la sante de la batterie ne
/// change pas d'une seconde a l'autre et coute 3 secondes a lire — elle n'est
/// donc lue qu'une fois. `os` et `arch` ne changent jamais non plus : memes
/// lus a cout negligeable (aucun sous-processus), ils sont mis en cache par
/// coherence avec le meme principe.
public final class NativeSource: MetricsSource, @unchecked Sendable {

    private let system = SystemMetrics()
    private let power = PowerMetrics()
    private let processes = ProcessSampler()

    private var previousTicks: CPUTicks?
    private var health: (condition: String?, cycles: Int?)?

    private lazy var os: String = Self.osVersion()
    private lazy var arch: String = Self.architecture()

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

        // Les trois releves suivants sont optionnels de bout en bout : ni
        // substitut neutre ici, ni releve fabrique pour le calcul. Un
        // `MemorySample` a zero eteint `mem_pressure` et `mem_critical`, un
        // `SwapSample` a zero eteint `swap_pressure` et `swap_critical`, une
        // charge a zero eteint `load_max` — chaque fois, une mesure manquante
        // se lit comme une machine qui a de la marge. `Scoring.analyze` prend
        // desormais les optionnels et emet son propre diagnostic d'absence
        // pour chacun (ronde de correction de branche).
        let memory = system.memory()
        let load = system.load(ncpu: ncpu)
        // Le swap n'a pas d'API publique simple ; sysctl le donne.
        let swap = Self.swapSample()

        if health == nil { health = power.batteryHealth() }
        let battery = BatterySample(percent: power.batteryPercent(),
                                    condition: health?.condition,
                                    cycles: health?.cycles)
        // `speedLimit` valait `?? 100` — c'est-a-dire que la disparition du
        // symbole `IOPMCopyCPUPowerStatus` s'annoncait comme un processeur a
        // pleine vitesse, exactement le contraire de ce qu'on sait. Les trois
        // champs derives restent donc absents ensemble.
        let source = power.powerSource()
        let speedLimit = power.speedLimit()
        let throttle: ThrottleSample
        if let speedLimit {
            // `pmset -g therm` n'est lance que si le CPU est effectivement
            // bride : hors bridage, `cause` vaut `.aucun` sans regarder le
            // thermique, et payer 50-60 ms de sous-processus a chaque
            // rafraichissement pour une reponse ignoree n'aurait pas de sens.
            let thermal = speedLimit < 100 ? power.thermalWarningRecorded() : nil
            throttle = ThrottleSample(
                speedLimit: speedLimit,
                level: PowerMetrics.level(speedLimit: speedLimit),
                cause: PowerMetrics.cause(speedLimit: speedLimit,
                                          thermalWarning: thermal,
                                          source: source,
                                          condition: battery.condition,
                                          percent: battery.percent),
                powerSource: source,
                battery: battery)
        } else {
            throttle = ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                      powerSource: source, battery: battery)
        }

        // `ps` qui ne repond pas ne fait plus echouer l'instantane entier :
        // toutes les autres mesures restent valables, et le classement vide
        // est signale par `procsAvailable` plutot que confondu avec une
        // machine sans processus. `guiltyCount` passe a `nil` pour que
        // `Scoring` dise qu'aucun coupable n'a pu etre cherche, au lieu de
        // conclure qu'il n'y en a aucun.
        let rates = try? processes.sample()
        var samples: [ProcessSample] = (rates ?? []).map { r in
            let sc = Scoring.score(cpu: r.cpuPercent, memMB: r.memMB)
            return ProcessSample(
                pid: r.pid, name: r.name, cpu: r.cpuPercent, memMB: r.memMB,
                score: sc,
                guilty: Scoring.isGuilty(score: sc, cpu: r.cpuPercent, memMB: r.memMB),
                isProtected: Scoring.isProtected(name: r.name, pid: r.pid))
        }
        samples.sort { $0.score > $1.score }
        // Le classement est tronque a `rankingSize` **avant** le comptage des
        // coupables, pour que le nombre annonce par `guilty_procs` porte
        // exactement sur la liste que l'interface montre. Compter sur les 782
        // processus de la machine produisait un diagnostic inverifiable :
        // "3 processus depassent les seuils" sans qu'aucun des trois
        // n'apparaisse nulle part.
        let ranked = Array(samples.prefix(Scoring.rankingSize))

        // Ecart au brief : `analyze` exige desormais `ncpu:` (tache 5), sans
        // valeur par defaut — c'est ce qui permet aux messages de charge de
        // dire "pour N threads" plutot qu'un chiffre nu.
        let (diagnostics, verdict) = Scoring.analyze(
            cpu: cpu, load: load, memory: memory, swap: swap,
            throttle: throttle,
            guiltyCount: rates == nil ? nil : ranked.filter(\.guilty).count,
            ncpu: ncpu)

        // Ecart au brief : le contrat porte aussi `version`, `os` et `arch`
        // (tache 1) ; `version` garde sa valeur par defaut (1, seule valeur
        // autorisee aujourd'hui par le contrat), `os` et `arch` sont
        // renseignes ici.
        //
        // `procsSampledAt: Date()` est provisoire : la tache 2 introduira le
        // rafraichissement differencie des processus et rendra cette date
        // juste (celle de l'echantillon `ps`, pas celle de l'instantane).
        return Snapshot(timestamp: Date(), ncpu: ncpu, os: os, arch: arch,
                        cpu: cpu, load: load,
                        memory: memory, swap: swap, throttle: throttle,
                        processes: ranked, procsAvailable: rates != nil,
                        procsSampledAt: Date(),
                        diagnostics: diagnostics, verdict: verdict)
    }

    /// `nil` si `vm.swapusage` n'a pas repondu. Cette fonction rendait un
    /// echantillon a zero dans ce cas, c'est-a-dire la signature exacte d'une
    /// machine qui ne pagine pas — le meilleur des etats annonce a partir
    /// d'une absence de mesure.
    static func swapSample() -> SwapSample? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return nil
        }
        let used = Int(usage.xsu_used / 1_048_576)
        let total = Int(usage.xsu_total / 1_048_576)
        return SwapSample(usedMB: used, totalMB: total,
                          percent: total > 0 ? used * 100 / total : 0)
    }

    /// Aligne sur `sw_vers -productVersion` (ce que lit `monitor_mac.sh`,
    /// notre reference de comparaison) : "MAJEUR.MINEUR", ou
    /// "MAJEUR.MINEUR.CORRECTIF" si le correctif est non nul. Construit a
    /// partir des composants structures de `ProcessInfo` — jamais en
    /// analysant `operatingSystemVersionString` (qui inclut "Version"/
    /// "Build" et n'est qu'une chaine d'affichage, pas une donnee).
    static func osVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.patchVersion == 0 {
            return "\(v.majorVersion).\(v.minorVersion)"
        }
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// Equivalent de `uname -m` (ce que lit `monitor_mac.sh`) sans lancer de
    /// sous-processus : meme appel systeme, via Darwin directement.
    static func architecture() -> String {
        var u = utsname()
        guard uname(&u) == 0 else { return "inconnue" }
        let capacity = MemoryLayout.size(ofValue: u.machine)
        return withUnsafePointer(to: &u.machine) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }
}
