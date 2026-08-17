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

public enum VerdictLabel: String, Sendable {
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

/// Le verdict s'encode en objet `{ "level": 3, "label": "SURCHARGE" }`, comme
/// l'impose la spec §4.1 et comme l'emet deja `monitor_mac.sh`
/// (monitor_mac.sh:1014). Il s'encodait en chaine nue : `level` existait,
/// etait teste, et n'atteignait jamais le consommateur, qui n'avait d'autre
/// choix que de le re-deriver du libelle — c'est-a-dire de deriver une donnee
/// d'une chaine d'affichage, ce que ce projet interdit (spec §3).
///
/// Le decodage refuse un libelle inconnu (spec §4.3 : "toute valeur imprevue
/// fait echouer le decodage") et refuse aussi un couple incoherent : un
/// document qui annoncerait `{ "level": 0, "label": "SURCHARGE" }` porte deux
/// verites contradictoires, et en choisir une silencieusement serait pire que
/// l'erreur franche.
extension VerdictLabel: Codable {
    private enum CodingKeys: String, CodingKey {
        case level, label
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(level, forKey: .level)
        try c.encode(rawValue, forKey: .label)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let label = try c.decode(String.self, forKey: .label)
        guard let value = VerdictLabel(rawValue: label) else {
            throw DecodingError.dataCorruptedError(
                forKey: .label, in: c,
                debugDescription: "libelle de verdict inconnu : \(label)")
        }
        let level = try c.decode(Int.self, forKey: .level)
        guard level == value.level else {
            throw DecodingError.dataCorruptedError(
                forKey: .level, in: c,
                debugDescription: "niveau \(level) incoherent avec le libelle \(label)")
        }
        self = value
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

/// `speedLimit`, `level` et `cause` sont optionnels ensemble : le bridage se
/// lit par `IOPMCopyCPUPowerStatus`, un symbole non declare dans les en-tetes
/// publics que ce moteur resout a l'execution precisement parce qu'Apple peut
/// le retirer. Quand il disparait, il n'y a pas de vitesse a annoncer — et
/// surtout pas 100 %, qui est la valeur "tout va bien". Un `level` derive
/// d'une mesure absente serait `.normal`, une `cause` derivee d'une mesure
/// absente serait `.aucun` : deux affirmations fausses la ou il n'y a qu'une
/// ignorance. `Scoring.analyze` emet `throttle_unavailable` dans ce cas.
public struct ThrottleSample: Codable, Sendable, Equatable {
    public let speedLimit: Int?
    public let level: ThrottleLevel?
    public let cause: ThrottleCause?
    public let powerSource: PowerSource
    public let battery: BatterySample
    public init(speedLimit: Int?, level: ThrottleLevel?, cause: ThrottleCause?,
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
    /// Version du contrat JSON (spec §4.1). La seule valeur que le contrat
    /// autorise aujourd'hui est 1 ; elle existe pour qu'un consommateur
    /// puisse un jour detecter un changement de format sans deviner.
    public let version: Int
    public let timestamp: Date
    public let ncpu: Int
    public let os: String
    public let arch: String
    public let cpu: CPUSample
    /// `nil` si `getloadavg` a echoue au moment de l'instantane (cf.
    /// `SystemMetrics.load(ncpu:)`). Une charge illisible n'est pas une
    /// charge nulle, indiscernable d'une machine au repos : le champ doit
    /// pouvoir rester absent plutot que de mentir par zero.
    public let load: LoadSample?
    /// `nil` si `host_statistics64` a echoue. Un `MemorySample` a zero
    /// eteindrait `mem_pressure` et `mem_critical` — une machine dont la
    /// memoire est illisible passerait pour une machine qui a de la marge.
    public let memory: MemorySample?
    /// `nil` si `sysctlbyname("vm.swapusage")` a echoue. Meme raison : un swap
    /// a zero est exactement la signature d'une machine saine.
    public let swap: SwapSample?
    public let throttle: ThrottleSample
    /// Vide **et** `procsAvailable == false` quand `ps` n'a pas pu etre lu :
    /// une liste vide seule est indiscernable d'une machine sans processus,
    /// c'est-a-dire d'une machine parfaitement calme.
    public let processes: [ProcessSample]
    public let procsAvailable: Bool
    public let diagnostics: [Diagnostic]
    public let verdict: VerdictLabel
    public init(version: Int = 1, timestamp: Date, ncpu: Int, os: String, arch: String,
                cpu: CPUSample, load: LoadSample?,
                memory: MemorySample?, swap: SwapSample?, throttle: ThrottleSample,
                processes: [ProcessSample], procsAvailable: Bool = true,
                diagnostics: [Diagnostic],
                verdict: VerdictLabel) {
        self.version = version
        self.timestamp = timestamp; self.ncpu = ncpu; self.os = os; self.arch = arch
        self.cpu = cpu
        self.load = load; self.memory = memory; self.swap = swap
        self.throttle = throttle; self.processes = processes
        self.procsAvailable = procsAvailable
        self.diagnostics = diagnostics; self.verdict = verdict
    }
}
