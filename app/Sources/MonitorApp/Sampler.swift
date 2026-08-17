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
