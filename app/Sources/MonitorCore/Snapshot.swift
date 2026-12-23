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

    private enum CodingKeys: String, CodingKey {
        case busy, idle
        case user = "usr"
        case system = "sys"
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

    private enum CodingKeys: String, CodingKey {
        case m1, m5, m15, trend
        case percent = "pct"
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

    private enum CodingKeys: String, CodingKey {
        case usedMB = "used_mb", totalMB = "total_mb", wiredMB = "wired_mb"
        case compressedMB = "compressed_mb", percent = "pct"
    }
}

public struct SwapSample: Codable, Sendable, Equatable {
    public let usedMB: Int
    public let totalMB: Int
    public let percent: Int
    public init(usedMB: Int, totalMB: Int, percent: Int) {
        self.usedMB = usedMB; self.totalMB = totalMB; self.percent = percent
    }

    private enum CodingKeys: String, CodingKey {
        case usedMB = "used_mb", totalMB = "total_mb", percent = "pct"
    }
}

public struct BatterySample: Codable, Sendable, Equatable {
    public let percent: Int?
    public let condition: String?
    public let cycles: Int?
    public init(percent: Int?, condition: String?, cycles: Int?) {
        self.percent = percent; self.condition = condition; self.cycles = cycles
    }

    private enum CodingKeys: String, CodingKey {
        case percent = "pct", condition, cycles
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(percent, forKey: .percent)
        try c.encode(condition, forKey: .condition)
        try c.encode(cycles, forKey: .cycles)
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
}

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

public struct ProcessSample: Codable, Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpu: Double
    public let memMB: Int
    public let score: Double
    public let guilty: Bool
    public let isProtected: Bool
    /// Le processus appartient-il a l'utilisateur courant ?
    ///
    /// Un `kill` sur un processus root ou d'un autre utilisateur echoue sans
    /// privileges. La v1 ne les eleve jamais pour tuer (spec 16.9) : ces
    /// processus portent un cadenas au lieu d'un bouton, comme les proteges,
    /// et les deux etats se cumulent.
    public let isOwned: Bool
    /// Instant de lancement du processus, lu par sysctl (`KERN_PROC_ALL`,
    /// `kinfo_proc.kp_proc.p_starttime`) — jamais par `ps -o lstart`, un texte
    /// destine a l'affichage la ou une mesure existe deja ailleurs.
    ///
    /// Le nom seul ne suffit pas a identifier un processus :
    /// `ProcessSampler.computePercent` le sait deja pour le taux CPU (les
    /// homonymes sont le cas courant avec des processus auxiliaires relances
    /// en boucle), et c'est le composant irreversible — `KillAction` — qui en
    /// avait le plus besoin. Deux gardes valent mieux qu'une seule quand
    /// l'erreur est irreversible (ronde de correction 1, Ruling 20).
    ///
    /// `nil` si la date n'a pas pu etre lue pour ce PID (sysctl echoue ou
    /// processus absent de l'instantane sysctl au moment du releve `ps`) : un
    /// composant qui ne dispose pas de cette seconde mesure se rabat sur le
    /// nom seul plutot que de refuser par prudence excessive.
    ///
    /// Encodee independamment de `JSONEncoder.dateEncodingStrategy` (ronde de
    /// correction 2, Ruling F) : `KillAction` compare cette date a la
    /// microseconde pres, mais `.iso8601` — la strategie utilisee ailleurs
    /// dans ce projet — n'ecrit pas de fraction de seconde. Un document
    /// encode puis redecode perdrait alors assez de precision pour que la
    /// comparaison echoue systematiquement, transformant la garde en refus
    /// permanent. Personne ne redecode ce champ aujourd'hui pour reconstruire
    /// une cible de `KillAction`, donc ce n'est pas une panne active — mais
    /// c'est un piege pose pour le premier code qui le fera. `encode(to:)` et
    /// `init(from:)` ci-dessous portent donc leur propre encodage en secondes
    /// decimales depuis l'epoque, qui ne passe jamais par `Date` cote JSON et
    /// ne depend donc pas de la strategie de l'appelant.
    public let startedAt: Date?
    public init(pid: Int32, name: String, cpu: Double, memMB: Int,
                score: Double, guilty: Bool, isProtected: Bool, isOwned: Bool,
                startedAt: Date? = nil) {
        self.pid = pid; self.name = name; self.cpu = cpu; self.memMB = memMB
        self.score = score; self.guilty = guilty; self.isProtected = isProtected
        self.isOwned = isOwned; self.startedAt = startedAt
    }

    private enum CodingKeys: String, CodingKey {
        case pid, name, cpu, score, guilty, power
        case memMB = "mem_mb"
        case isProtected = "protected"
        case isOwned = "owned"
        case startedAt = "started_at"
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
        try c.encode(isOwned, forKey: .isOwned)
        // Secondes decimales depuis l'epoque, jamais `Date` directement :
        // voir le commentaire de `startedAt`. `encode` et non
        // `encodeIfPresent`, comme les autres mesures optionnelles de ce
        // fichier : l'absence s'ecrit null, la cle reste presente.
        try c.encode(startedAt?.timeIntervalSince1970, forKey: .startedAt)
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
        // Absente d'un document du script — qui n'a pas cette notion, cf.
        // `ConcordanceTests` — ou d'une ligne d'historique ecrite avant que
        // ce champ existe. Decodee en dur, cette cle faisait echouer le
        // decodage de tout document etranger a ce moteur (Ruling 33). Le
        // defaut est `false`, jamais `true` : un champ absent se lit « ne
        // vous appartient pas », donc pas de bouton d'arret, qui est le cote
        // prudent pour une action irreversible.
        isOwned = try c.decodeIfPresent(Bool.self, forKey: .isOwned) ?? false
        // Secondes decimales depuis l'epoque, symetrique de l'encodage
        // ci-dessus ; absente d'un document plus ancien ou d'un producteur
        // qui n'a pas cette notion, auquel cas `nil`.
        if let secondes = try c.decodeIfPresent(Double.self, forKey: .startedAt) {
            startedAt = Date(timeIntervalSince1970: secondes)
        } else {
            startedAt = nil
        }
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

/// Instantane complet de la machine.
///
/// L'encodage suit le schema de la spec 4.1 terme a terme, parce que c'est le
/// document qu'emet deja `monitor_mac.sh --json` : une ligne d'historique et
/// une sortie de script doivent se lire avec les memes outils. Deux cles s'y
/// ajoutent, `procs_available`, `procs_sampled_at` et `procs_failed`, que le
/// script n'a pas les moyens de produire ; un decodeur qui ne les trouve pas
/// prend leurs defauts.
public struct Snapshot: Codable, Sendable {
    /// Version du contrat JSON (spec §4.1). La seule valeur que le contrat
    /// autorise aujourd'hui est 1 ; elle existe pour qu'un consommateur
    /// puisse un jour detecter un changement de format sans deviner.
    public let version: Int
    public let timestamp: Date
    public let ncpu: Int
    public let os: String
    public let arch: String
    /// `nil` si `host_statistics` a echoue, ou tant qu'aucun releve precedent
    /// ne permet de calculer un taux (un compteur cumule seul ne dit rien).
    /// Ce champ etait le dernier de la chaine a coder un zero en dur —
    /// `busy: 0, idle: 100`, soit la signature d'une machine au repos rendue a
    /// partir d'une absence de mesure (revue finale, I4). `Scoring.analyze`
    /// emet `cpu_unavailable` dans ce cas.
    public let cpu: CPUSample?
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
    public let sensors: SensorsSample
    /// Vide **et** `procsAvailable == false` quand `ps` n'a pas pu etre lu :
    /// une liste vide seule est indiscernable d'une machine sans processus,
    /// c'est-a-dire d'une machine parfaitement calme.
    ///
    /// Porte les ~780 processus de la machine, tries par score decroissant. Un
    /// aller-retour JSON n'en restitue que les `Scoring.rankingSize` premiers :
    /// c'est voulu, voir le commentaire de `encode(to:)`.
    public let processes: [ProcessSample]
    public let procsAvailable: Bool
    /// Le dernier `ps` a echoue. Distinct de `procsAvailable`, qui dit
    /// seulement "il n'y a pas de mesure exploitable maintenant".
    ///
    /// Sans ce bit, deux situations tres differentes se confondaient dans le
    /// couple (`procsSampledAt == nil`, `procsAvailable == false`) : les 3 a 9
    /// secondes d'amorcage, legitimes, et un `ps` mort depuis le lancement
    /// (bac a sable, borne de duree atteinte, machine en detresse). La vue
    /// annoncait alors "Premiere mesure de la liste en cours…" indefiniment,
    /// pour une mesure qui ne viendrait jamais — un panneau qui ment en
    /// permanence sur l'etat de la mesure, c'est-a-dire le mode de defaillance
    /// fondateur de ce projet (re-revue de la vague finale).
    ///
    /// Les quatre etats se lisent maintenant :
    ///
    /// | `procsSampledAt` | `procsFailed` | situation |
    /// |---|---|---|
    /// | `nil` | `false` | amorcage, la premiere mesure arrive |
    /// | `nil` | `true` | `ps` mort depuis le lancement |
    /// | date | `false` | mesuree, l'age est celui de la mesure |
    /// | date | `true` | mesuree puis devenue illisible, liste figee |
    public let procsFailed: Bool
    /// Date de l'echantillon `ps` dont provient `processes`. Les jauges et la
    /// liste ne battent pas a la meme cadence (spec 16.3) : sans cette date,
    /// une liste vieille de cinq secondes passerait pour aussi fraiche que le
    /// reste.
    ///
    /// `nil` signifie **jamais mesuree** — pas "mesuree a l'instant". Au
    /// lancement, la liste n'existe qu'apres deux passages de `ps` (le premier
    /// n'a pas de reference pour calculer un taux) : pendant ces quelques
    /// secondes, poser `Date()` ici annoncait "mesures il y a 0 s" pour une
    /// liste qui n'avait jamais ete mesuree, et un echec de `ps` faisait de
    /// meme (revue finale, C1 et I3). Trois etats existent donc, et se
    /// distinguent : jamais mesuree (`nil`), mesuree a telle date, illisible
    /// depuis telle date (`procsAvailable == false` avec une date).
    public let procsSampledAt: Date?
    public let diagnostics: [Diagnostic]
    public let verdict: VerdictLabel

    public init(version: Int = 1, timestamp: Date, ncpu: Int, os: String, arch: String,
                cpu: CPUSample?, load: LoadSample?,
                memory: MemorySample?, swap: SwapSample?, throttle: ThrottleSample,
                sensors: SensorsSample = SensorsSample(),
                processes: [ProcessSample], procsAvailable: Bool = true,
                procsSampledAt: Date?, procsFailed: Bool = false,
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
        self.procsFailed = procsFailed
        self.diagnostics = diagnostics; self.verdict = verdict
    }

    private enum CodingKeys: String, CodingKey {
        case version, timestamp, host, cpu, load, mem, swap, throttle
        case sensors, verdict, procs, diagnostics
        case procsAvailable = "procs_available"
        case procsSampledAt = "procs_sampled_at"
        case procsFailed = "procs_failed"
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
        // Le modele en memoire et le document encode n'ont volontairement pas
        // la meme cardinalite (revue finale, I2). Le modele porte les ~780
        // processus de la machine, parce que la vue doit pouvoir trier par
        // memoire ou par CPU honnetement : un top-10 par score reordonne par
        // memoire n'est pas le top-10 par memoire (spec 16.2). Le document,
        // lui, est celui de la spec 4.1, que `monitor_mac.sh --json` emet
        // deja, et dont `procs` est le top-10 par score (spec 16.1) — les deux
        // documents doivent rester interchangeables, et `HistoryStore` n'a pas
        // a ecrire 780 lignes toutes les dix secondes. La liste est deja triee
        // par score decroissant, la troncature garde donc bien la tete.
        try c.encode(Array(processes.prefix(Scoring.rankingSize)), forKey: .procs)
        try c.encode(diagnostics, forKey: .diagnostics)
        try c.encode(procsAvailable, forKey: .procsAvailable)
        // `encode` et non `encodeIfPresent` : "jamais mesuree" s'ecrit null, la
        // cle reste presente. Une cle omise voudrait dire "document d'un
        // producteur qui ignore cette notion" — c'est le cas du script, et le
        // decodage ci-dessous les distingue par la presence de la cle.
        try c.encode(procsSampledAt, forKey: .procsSampledAt)
        try c.encode(procsFailed, forKey: .procsFailed)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        timestamp = try c.decode(Date.self, forKey: .timestamp)

        let host = try c.nestedContainer(keyedBy: HostKeys.self, forKey: .host)
        ncpu = try host.decode(Int.self, forKey: .ncpu)
        os = try host.decode(String.self, forKey: .os)
        arch = try host.decode(String.self, forKey: .arch)

        cpu = try c.decodeIfPresent(CPUSample.self, forKey: .cpu)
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
        // La presence de la cle, pas sa valeur : un `null` explicite est un
        // producteur qui dit "jamais mesuree" et doit se relire tel quel,
        // tandis qu'une cle absente est un document du script, dont la liste
        // est prise au meme instant que le reste.
        if c.contains(.procsSampledAt) {
            procsSampledAt = try c.decodeIfPresent(Date.self, forKey: .procsSampledAt)
        } else {
            procsSampledAt = timestamp
        }
        // Absente d'un document du script, qui n'a pas de notion d'echec
        // partiel : son `ps` reussit ou son instantane n'existe pas.
        procsFailed = try c.decodeIfPresent(Bool.self, forKey: .procsFailed) ?? false
    }
}
