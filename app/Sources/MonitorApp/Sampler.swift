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
///
/// Ronde de correction de la tache 4 — deux defauts corriges ici :
///
/// 1. Les deux horloges appelaient `MetricsSource.snapshot(refreshingProcesses:)`
///    sur la MEME instance. Comme l'`await` sur la collecte detachee rend la
///    main a l'acteur principal, les deux fils entraient dans `snapshot`
///    pendant que l'autre y etait deja — sur machine bridee, `ps` dure 1,5 s
///    pour des jauges a 1,1 s, le recouvrement est la regle, pas
///    l'exception. Le protocole distingue maintenant deux verbes
///    (`snapshot()` et `refreshProcesses()`) : seule l'horloge des jauges
///    appelle `snapshot()` et publie ; celle des processus appelle
///    `refreshProcesses()` et ne publie rien. Un seul publieur, donc plus de
///    publication hors ordre qui ecraserait `latest` par un instantane plus
///    vieux, et l'anneau d'historique n'est plus nourri qu'une fois par tour
///    de jauge — il retrouve ses six minutes a 1 s.
/// 2. `[weak self]` avec un `guard` place hors de la boucle ne protege rien :
///    `self` reste retenu fortement pour toute la duree de vie de la tache,
///    tenue elle-meme par `self`. Le `guard` est maintenant a l'interieur du
///    `while`, repete a chaque tour.
@MainActor
public final class Sampler: ObservableObject {

    @Published public private(set) var latest: Snapshot?
    @Published public private(set) var lastError: String?
    @Published public private(set) var cpuHistory: [Double] = []
    @Published public private(set) var memHistory: [Double] = []
    @Published public private(set) var loadHistory: [Double] = []
    @Published public private(set) var swapHistory: [Double] = []
    @Published public private(set) var throttleHistory: [Double] = []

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
    private var swapRing = MetricsRing<Double>(capacity: Sampler.historyCapacity)
    private var throttleRing = MetricsRing<Double>(capacity: Sampler.historyCapacity)

    /// Vrai jusqu'a la fin du tout premier tour de jauge, puis fige a faux.
    ///
    /// Au tout premier appel, `NativeSource.snapshot()` n'a pas encore de
    /// reference de compteurs CPU precedente et rend un `CPUSample` fabrique
    /// (busy: 0, idle: 100) faute de mieux. Publier ce zero afficherait une
    /// machine au repos pendant une seconde, y compris quand elle brule — ce
    /// qu'interdit la regle "une mesure absente vaut nil, jamais zero". Ce
    /// tour d'amorcage n'est donc jamais pose dans `latest` ni pousse dans les
    /// anneaux ; l'interface garde sa phrase "Premiere mesure..." une seconde
    /// de plus, ce qui reste vrai.
    private var estTourDAmorcage = true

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
            while !Task.isCancelled {
                guard let self else { return }
                // Le cout du tour est mesure et deduit du sommeil : sans ca,
                // la periode reelle vaut intervalle + cout et derive d'autant
                // plus que la machine souffre — exactement l'inverse de ce
                // qu'une jauge doit faire.
                let debut = Date()
                await self.gaugeTick()
                let cout = Date().timeIntervalSince(debut)
                try? await Task.sleep(for: .seconds(max(0, self.gaugeInterval - cout)))
            }
        }

        processTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let debut = Date()
                await self.processTick()
                let cout = Date().timeIntervalSince(debut)
                try? await Task.sleep(for: .seconds(Self.nextProcessDelay(cost: cout)))
            }
        }
    }

    public func stop() {
        gaugeTask?.cancel(); gaugeTask = nil
        processTask?.cancel(); processTask = nil
    }

    /// Tour de l'horloge des jauges : le seul verbe qui lit l'etat complet et
    /// le seul qui publie.
    private func gaugeTick() async {
        let source = self.source
        // Le tour d'amorcage est consomme ici, avant meme l'appel : c'est le
        // tout premier appel a snapshot() par cette horloge qui compte, pas
        // le premier succes — un echec initial ne doit pas repousser le
        // filtre sur le tour suivant.
        let etaitTourDAmorcage = estTourDAmorcage
        estTourDAmorcage = false

        // La collecte quitte le fil principal ; l'etat y revient.
        let resultat = await Task.detached(priority: .utility) { () -> Result<Snapshot, Error> in
            do { return .success(try source.snapshot()) }
            catch { return .failure(error) }
        }.value

        switch resultat {
        case .success(let snap):
            guard !etaitTourDAmorcage else { return }
            latest = snap
            lastError = nil
            record(snap)
        case .failure(let error):
            // On n'efface rien : l'interface continue d'afficher le dernier
            // etat valable, avec son age.
            lastError = String(describing: error)
        }
    }

    /// Tour de l'horloge des processus : relance `ps` via `refreshProcesses()`
    /// et ne touche a rien de publie. La liste rafraichie n'apparait dans
    /// l'interface qu'au prochain tour de jauge, qui la lira depuis le cache
    /// de la source. Une erreur ici n'interrompt pas la boucle : la liste
    /// precedente reste en cache cote source avec sa date d'origine, ce que
    /// `snapshot()` continuera de rendre — seul `procsAvailable` bascule, et
    /// l'age affiche continue de grandir (revue finale, I3 ; cette phrase
    /// decrivait jusque-la un comportement que `NativeSource` n'avait pas).
    private func processTick() async {
        let source = self.source
        _ = await Task.detached(priority: .utility) { () -> Result<Void, Error> in
            do { try source.refreshProcesses(); return .success(()) }
            catch { return .failure(error) }
        }.value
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
        if let swap = snap.swap {
            swapRing.append(Double(swap.percent))
            swapHistory = swapRing.values
        }
        if let limite = snap.throttle.speedLimit {
            throttleRing.append(Double(limite))
            throttleHistory = throttleRing.values
        }
    }
}
