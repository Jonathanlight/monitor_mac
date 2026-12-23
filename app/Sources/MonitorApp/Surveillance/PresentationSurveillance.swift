import Foundation
import MonitorCore

/// Gravite d'une jauge ou du verdict, partagee par les trois themes.
public enum Niveau: Int, Comparable, Sendable {
    case normal, attention, tendu, critique

    /// Severite brute des diagnostics, bornee a 0...3.
    public init(severite: Int) {
        self = Niveau(rawValue: min(3, max(0, severite))) ?? .normal
    }

    public static func < (a: Niveau, b: Niveau) -> Bool { a.rawValue < b.rawValue }

    /// Le verdict CORRECT (attention) se montre en couleur neutre, pas dans
    /// le jaune d'attention : il ne demande rien (decision F1). Les jauges et
    /// les diagnostics gardent la couleur de leur niveau.
    public var verdictNeutre: Bool { self == .attention }

    /// Prefixe du verdict dans la console : `[ok]` sain, `[i]` correct,
    /// `[!]` tendu ou surcharge.
    public var prefixeConsole: String {
        switch self {
        case .normal: return "[ok]"
        case .attention: return "[i]"
        case .tendu, .critique: return "[!]"
        }
    }
}

extension VerdictLabel {
    /// Texte affiche du verdict (la valeur brute reste celle du contrat).
    public var libelle: String {
        switch self {
        case .sain: return tr("SAIN", "HEALTHY")
        case .correct: return tr("CORRECT", "OK")
        case .tendu: return tr("TENDU", "STRAINED")
        case .surcharge: return tr("SURCHARGE", "OVERLOADED")
        }
    }
}

public enum MesureJauge: CaseIterable, Sendable {
    case cpu, charge, memoire, swap, bridage

    /// Echelle fixe de la jauge : la charge peut depasser 100 %.
    public var maximum: Double {
        switch self {
        case .charge: return 200
        default: return 100
        }
    }

    public var titre: String {
        switch self {
        case .cpu: return "CPU"
        case .charge: return tr("CHARGE", "LOAD")
        case .memoire: return tr("MÉMOIRE", "MEMORY")
        case .swap: return "SWAP"
        case .bridage: return tr("BRIDAGE", "THROTTLING")
        }
    }

    /// Nom lu par VoiceOver : sans les capitales du titre, qu'il epellerait.
    public var nomAccessible: String {
        switch self {
        case .cpu: return "CPU"
        case .charge: return tr("Charge", "Load")
        case .memoire: return tr("Mémoire", "Memory")
        case .swap: return "Swap"
        case .bridage: return tr("Bridage", "Throttling")
        }
    }
}

public struct Historiques: Equatable, Sendable {
    public var cpu: [Double?]
    public var charge: [Double?]
    public var memoire: [Double?]
    public var swap: [Double?]
    public var bridage: [Double?]

    public init(cpu: [Double?] = [], charge: [Double?] = [], memoire: [Double?] = [],
                swap: [Double?] = [], bridage: [Double?] = []) {
        self.cpu = cpu; self.charge = charge; self.memoire = memoire
        self.swap = swap; self.bridage = bridage
    }

    public subscript(_ m: MesureJauge) -> [Double?] {
        switch m {
        case .cpu: return cpu
        case .charge: return charge
        case .memoire: return memoire
        case .swap: return swap
        case .bridage: return bridage
        }
    }
}

public struct JaugePresentee: Equatable, Sendable {
    public let mesure: MesureJauge
    public let titre: String
    public let valeur: String
    public let fraction: Double?
    public let detail: String
    /// `nil` : jauge neutre (pas de gravite a afficher).
    public let niveau: Niveau?
    public let historique: [Double?]
    public let maximum: Double

    public init(mesure: MesureJauge, titre: String, valeur: String, fraction: Double?,
                detail: String, niveau: Niveau?, historique: [Double?], maximum: Double) {
        self.mesure = mesure; self.titre = titre; self.valeur = valeur
        self.fraction = fraction; self.detail = detail; self.niveau = niveau
        self.historique = historique; self.maximum = maximum
    }

    /// Ce que VoiceOver lit pour la jauge, le meme dans les trois themes :
    /// « mesure absente », jamais le tiret affiche a l'ecran.
    public var libelleAccessible: String {
        "\(mesure.nomAccessible), \(fraction == nil ? tr("mesure absente", "no measurement") : valeur)"
    }
}

public struct DiagnosticPresente: Equatable, Sendable, Identifiable {
    public let id: String
    public let code: String
    public let message: String
    public let niveau: Niveau

    public init(code: String, message: String, niveau: Niveau) {
        self.id = code; self.code = code; self.message = message; self.niveau = niveau
    }
}

/// Constructeurs purs de la presentation, assembles par `PresentationSurveillance`.
public enum ConstructionPresentation {
    public static var noteSwap: String {
        tr("SWAP : macOS n'offre aucun moyen supporté de libérer le swap. "
           + "Seule la baisse de la pression mémoire y contribue, et le "
           + "swap déjà alloué ne rétrécit généralement qu'au redémarrage.",
           "SWAP: macOS offers no supported way to free swap. "
           + "Only lower memory pressure helps, and swap that is already "
           + "allocated usually only shrinks after a restart.")
    }

    public static func niveauVerdict(_ v: VerdictLabel) -> Niveau {
        Niveau(severite: v.level)
    }

    public static func diagnostics(_ snapshot: Snapshot) -> [DiagnosticPresente] {
        snapshot.diagnostics.map {
            DiagnosticPresente(code: $0.code, message: $0.message,
                               niveau: Niveau(severite: $0.severity))
        }
    }

    public static func jauges(snapshot: Snapshot, historiques: Historiques) -> [JaugePresentee] {
        MesureJauge.allCases.map { jauge($0, snapshot, historiques[$0]) }
    }

    private static func jauge(_ m: MesureJauge, _ s: Snapshot, _ historique: [Double?]) -> JaugePresentee {
        let valeur: Double?
        let detail: String
        let niveau: Niveau?
        switch m {
        case .cpu:
            valeur = s.cpu?.busy
            detail = s.cpu.map { String(format: "usr %.0f · sys %.0f", $0.user, $0.system) }
                ?? tr("host_statistics muet", "host_statistics returned nothing")
            niveau = nil
        case .charge:
            valeur = s.load.map { Double($0.percent) }
            detail = s.load.map { String(format: tr("%.2f pour %d threads", "%.2f for %d threads"), $0.m1, s.ncpu) }
                ?? tr("getloadavg muet", "getloadavg returned nothing")
            niveau = valeur == nil ? nil : niveauDiagnostics(s, ["load_saturated", "load_max"])
        case .memoire:
            valeur = s.memory.map { Double($0.percent) }
            detail = s.memory.map { "\($0.usedMB) / \($0.totalMB) " + tr("Mo", "MB") }
                ?? tr("host_statistics64 muet", "host_statistics64 returned nothing")
            niveau = valeur == nil ? nil : niveauDiagnostics(s, ["mem_critical", "mem_pressure"])
        case .swap:
            valeur = s.swap.map { Double($0.percent) }
            detail = s.swap.map { tr("\($0.usedMB) Mo actifs", "\($0.usedMB) MB in use") }
                ?? tr("vm.swapusage muet", "vm.swapusage returned nothing")
            niveau = valeur == nil ? nil : niveauDiagnostics(s, ["swap_critical", "swap_pressure"])
        case .bridage:
            valeur = s.throttle.speedLimit.map(Double.init)
            detail = s.throttle.cause.map(texteCause) ?? tr("IOPM muet", "IOPM returned nothing")
            niveau = s.throttle.level.map(niveauBridage)
        }
        return JaugePresentee(
            mesure: m, titre: m.titre,
            valeur: valeur.map { String(format: "%.0f %%", $0) } ?? "—",
            fraction: valeur.map { min(1, max(0, $0 / m.maximum)) },
            detail: detail, niveau: niveau, historique: historique, maximum: m.maximum)
    }

    /// Cause du bridage sous la jauge : en francais, la valeur brute, comme
    /// avant (elle est deja un mot francais).
    private static func texteCause(_ cause: ThrottleCause) -> String {
        switch cause {
        case .aucun: return tr(cause.rawValue, "none")
        case .chaleur: return tr(cause.rawValue, "heat")
        case .alimentation: return tr(cause.rawValue, "power")
        case .inconnue: return tr(cause.rawValue, "unknown")
        }
    }

    private static func niveauDiagnostics(_ s: Snapshot, _ codes: Set<String>) -> Niveau {
        let severite = s.diagnostics.filter { codes.contains($0.code) }.map(\.severity).max() ?? 0
        return Niveau(severite: severite)
    }

    private static func niveauBridage(_ l: ThrottleLevel) -> Niveau {
        switch l {
        case .normal: return .normal
        case .modere: return .attention
        case .eleve: return .tendu
        case .critique: return .critique
        }
    }
}

/// Bulles d'aide des marques d'une ligne de processus, communes aux trois
/// themes.
public enum TextesProcessus {
    public static var protege: String {
        tr("Processus protégé : son arrêt casserait la session ou le système",
           "Protected process: stopping it would break your session or the system")
    }
    public static var nonPossede: String {
        tr("Ce processus ne vous appartient pas", "This process doesn’t belong to you")
    }
    public static var coupable: String {
        tr("Dépasse les seuils de surcharge", "Exceeds the overload thresholds")
    }
}

/// Cle de tri de la liste des processus.
public enum CleTri: String, CaseIterable, Sendable {
    case score = "Score", cpu = "CPU", memoire = "Mémoire"

    /// Texte affiche dans le selecteur (la valeur brute reste le francais).
    public var libelle: String {
        switch self {
        case .score: return "Score"
        case .cpu: return "CPU"
        case .memoire: return tr("Mémoire", "Memory")
        }
    }
}

public struct LigneProcessus: Equatable, Sendable, Identifiable {
    public let id: Int32
    public let nom: String
    public let pid: String
    public let cpu: String
    public let memoire: String
    public let score: String
    /// `nil` : pas de barre a dessiner (total memoire inconnu).
    public let fractionBarre: Double?
    public let protege: Bool
    public let nonPossede: Bool
    public let coupable: Bool
    public let arretable: Bool
    public let echantillon: ProcessSample

    public init(id: Int32, nom: String, pid: String, cpu: String, memoire: String, score: String,
                fractionBarre: Double?, protege: Bool, nonPossede: Bool, coupable: Bool,
                arretable: Bool, echantillon: ProcessSample) {
        self.id = id; self.nom = nom; self.pid = pid; self.cpu = cpu
        self.memoire = memoire; self.score = score; self.fractionBarre = fractionBarre
        self.protege = protege; self.nonPossede = nonPossede; self.coupable = coupable
        self.arretable = arretable; self.echantillon = echantillon
    }
}

/// Tout ce que les trois themes affichent, calcule une fois et sans vue.
public struct PresentationSurveillance: Equatable, Sendable {
    public let verdict: VerdictLabel
    public let niveauVerdict: Niveau
    public let diagnostics: [DiagnosticPresente]
    public let jauges: [JaugePresentee]
    public let noteSwap: String
    public let processus: [LigneProcessus]
    public let ageListe: String?
    /// La liste n'a encore jamais ete mesuree et `ps` n'a pas echoue : les
    /// deux premiers passages sont en cours (3 a 9 s au lancement). Les themes
    /// y montrent un squelette de lignes ; pas apres un echec, qui ne promet
    /// aucune liste.
    public let listeEnAmorcage: Bool
    public let bandeauPs: String?
    public let bandeauErreur: String?

    public init(snapshot: Snapshot, historiques: Historiques, tri: CleTri,
                erreur: String?, maintenant: Date) {
        verdict = snapshot.verdict
        niveauVerdict = ConstructionPresentation.niveauVerdict(snapshot.verdict)
        diagnostics = ConstructionPresentation.diagnostics(snapshot)
        jauges = ConstructionPresentation.jauges(snapshot: snapshot, historiques: historiques)
        noteSwap = ConstructionPresentation.noteSwap
        processus = Self.lignes(snapshot, tri)
        ageListe = Self.age(snapshot, maintenant)
        listeEnAmorcage = snapshot.procsSampledAt == nil && !snapshot.procsFailed
        bandeauPs = Self.bandeau(snapshot)
        bandeauErreur = erreur.map(Self.texteEchec)
    }

    /// Texte du bandeau d'echec de la derniere mesure, avec ou sans
    /// instantane (avant le premier, il n'y a pas de presentation pour le
    /// porter).
    public static func texteEchec(_ erreur: String) -> String {
        tr("Dernière mesure en échec : \(erreur)", "Last measurement failed: \(erreur)")
    }

    /// Tri et dix premiers : le top-10 par memoire n'est pas le top-10 par score
    /// reordonne, d'ou le tri avant la coupe.
    private static func lignes(_ s: Snapshot, _ tri: CleTri) -> [LigneProcessus] {
        let tries: [ProcessSample]
        switch tri {
        case .score:   tries = s.processes.sorted { $0.score > $1.score }
        case .cpu:     tries = s.processes.sorted { $0.cpu > $1.cpu }
        case .memoire: tries = s.processes.sorted { $0.memMB > $1.memMB }
        }
        let total = s.memory.map { Double($0.totalMB) }
        return tries.prefix(Scoring.rankingSize).map { p in
            let fraction: Double?
            switch tri {
            case .score, .cpu:
                fraction = min(1, p.cpu / 100)
            case .memoire:
                fraction = total.flatMap { $0 > 0 ? min(1, Double(p.memMB) / $0) : nil }
            }
            return LigneProcessus(
                id: p.pid, nom: p.name, pid: "\(p.pid)",
                cpu: String(format: "%.1f %%", p.cpu), memoire: "\(p.memMB) " + tr("Mo", "MB"),
                score: String(format: "%.1f", p.score), fractionBarre: fraction,
                protege: p.isProtected, nonPossede: !p.isOwned, coupable: p.guilty,
                arretable: !p.isProtected && p.isOwned, echantillon: p)
        }
    }

    /// Quatre etats : amorcage, `ps` mort depuis le lancement, mesuree, figee.
    private static func age(_ s: Snapshot, _ maintenant: Date) -> String? {
        guard let date = s.procsSampledAt else {
            return s.procsFailed ? nil : tr("Première mesure de la liste en cours…",
                                            "First measurement of the list in progress…")
        }
        let age = max(0, Int(maintenant.timeIntervalSince(date).rounded()))
        let total = s.processes.count
        if !s.procsAvailable {
            return tr("\(total) processus · dernière mesure valable il y a \(age) s",
                      "\(total) processes · last valid measurement \(age) s ago")
        }
        return tr("\(total) processus · mesurés il y a \(age) s",
                  "\(total) processes · measured \(age) s ago")
    }

    /// Le bandeau suit `procsFailed`, jamais l'absence de date.
    private static func bandeau(_ s: Snapshot) -> String? {
        guard s.procsFailed else { return nil }
        return s.procsSampledAt == nil
            ? tr("Liste des processus illisible (ps n'a pas répondu) — "
                 + "aucune mesure valable depuis le lancement.",
                 "Process list can’t be read (ps did not respond) — "
                 + "no valid measurement since launch.")
            : tr("Liste des processus illisible (ps n'a pas répondu) — "
                 + "affichage figé sur la dernière mesure.",
                 "Process list can’t be read (ps did not respond) — "
                 + "showing the last measurement.")
    }
}
