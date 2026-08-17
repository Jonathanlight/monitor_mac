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

        let memory = system.memory()
            ?? MemorySample(usedMB: 0, totalMB: 0, wiredMB: 0, compressedMB: 0, percent: 0)

        // Ecart au brief : `load(ncpu:)` renvoie `LoadSample?` (tache 2), pas
        // une valeur garantie — `getloadavg` peut echouer, meme si c'est
        // rarissime sur macOS (aucun cas observe, non testable de maniere
        // fiable : cf. rapport tache 2). Le champ expose dans le `Snapshot`
        // reste `nil` dans ce cas : une charge illisible n'est jamais un zero
        // qui se ferait passer pour une machine au repos.
        //
        // `Scoring.analyze` (tache 5), lui, exige une `LoadSample` concrete —
        // c'est une fonction pure qui ne connait pas la notion d'echec de
        // lecture. On lui fournit un releve neutre a 0% uniquement pour ce
        // calcul interne : inoffensif, puisque les seuils de diagnostic
        // (`load_max` >= 100%, `load_saturated` >= 200%) ne se declenchent
        // jamais a 0%. L'absence de mesure ne peut donc jamais se travestir
        // en diagnostic favorable ; elle est en plus signalee explicitement
        // ci-dessous par un diagnostic dedie.
        let load = system.load(ncpu: ncpu)
        let loadForScoring = load
            ?? LoadSample(m1: 0, m5: 0, m15: 0, percent: 0, trend: .stable)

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

        // Ecart au brief : `analyze` exige desormais `ncpu:` (tache 5), sans
        // valeur par defaut — c'est ce qui permet aux messages de charge de
        // dire "pour N threads" plutot qu'un chiffre nu.
        let (diags, verdict) = Scoring.analyze(
            cpu: cpu, load: loadForScoring, memory: memory, swap: swap,
            throttle: throttle,
            guiltyCount: samples.filter(\.guilty).count,
            ncpu: ncpu)

        var diagnostics = diags
        if load == nil {
            diagnostics.append(Diagnostic(
                code: "load_unavailable", severity: 0,
                message: "Charge systeme illisible (getloadavg a echoue) : "
                       + "aucune donnee de charge pour cet instantane."))
        }

        // Ecart au brief : le contrat porte aussi `version`, `os` et `arch`
        // (tache 1) ; `version` garde sa valeur par defaut (1, seule valeur
        // autorisee aujourd'hui par le contrat), `os` et `arch` sont
        // renseignes ici.
        return Snapshot(timestamp: Date(), ncpu: ncpu, os: os, arch: arch,
                        cpu: cpu, load: load,
                        memory: memory, swap: swap, throttle: throttle,
                        processes: samples, diagnostics: diagnostics, verdict: verdict)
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
