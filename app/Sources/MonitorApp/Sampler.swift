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

    // Aucun `@Published` : un tour change jusqu'a sept proprietes, et
    // chacune envoyait sa propre notification, donc sept invalidations de
    // l'interface par seconde. `publier()` en envoie une seule par tour,
    // et aucune pendant `affichageSuspendu`.
    public private(set) var latest: Snapshot?
    public private(set) var lastError: String?

    /// Vrai quand l'onglet Surveillance n'est pas visible (fenetre cachee,
    /// reduite ou recouverte, autre onglet). La collecte et l'historique
    /// continuent ; seule l'interface n'est plus prevenue, ce qui lui evite
    /// de se recalculer chaque seconde pour rien. Repasser a faux la previent
    /// une fois, avec l'etat courant.
    public var affichageSuspendu = false {
        didSet {
            if oldValue && !affichageSuspendu && enAttente {
                enAttente = false
                objectWillChange.send()
            }
        }
    }
    /// Un tour a change l'etat pendant la suspension.
    private var enAttente = false

    /// Fenetre fermee, seule l'icone de la barre des menus affiche encore
    /// quelque chose : les jauges passent a un tour toutes les
    /// `intervalleLeger` secondes et la liste des processus n'est plus
    /// relevee (`ps` est le poste le plus couteux).
    ///
    /// En entrant, l'horloge des processus fait oublier sa liste a la source
    /// (`oublierProcessus`) : a la reouverture, une liste vieille de deux
    /// heures ne designerait pas de coupable, et le premier `ps` diviserait
    /// le temps CPU par ces deux heures. Pendant le mode, App Nap est tenu a
    /// l'ecart : il espacerait les tours et l'icone montrerait un vieux
    /// chiffre comme actuel.
    ///
    /// En sortant, les deux horloges sont reveillees, pas relancees : un
    /// `stop()` n'arrete pas une collecte deja partie (detachee), et la
    /// nouvelle boucle en aurait lance une seconde en parallele sur la meme
    /// source, que rien ne protege d'un second appelant. L'historique repart
    /// de zero : ses points a 5 s, traces comme des points a 1 s,
    /// comprimeraient une demi-heure dans la largeur de six minutes.
    public var modeLeger = false {
        didSet {
            guard oldValue != modeLeger else { return }
            if modeLeger {
                activite = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Icone de la barre des menus")
            } else {
                activite.map(ProcessInfo.processInfo.endActivity)
                activite = nil
                viderHistorique()
                pauseJauges?.cancel()
                pauseProcessus?.cancel()
            }
        }
    }
    private var activite: NSObjectProtocol?
    /// Sommeils en cours des deux horloges : les annuler les reveille.
    private var pauseJauges: Task<Void, Never>?
    private var pauseProcessus: Task<Void, Never>?

    /// Cadence des jauges en mode leger.
    public static let intervalleLeger: TimeInterval = 5

    /// Appele apres chaque tour de jauge, suspension comprise : avec
    /// l'instantane, ou `nil` quand la mesure a echoue. C'est ce qui nourrit
    /// l'icone de la barre des menus quand la fenetre ne l'est plus.
    public var apresTour: ((Snapshot?) -> Void)?

    /// Les cinq historiques portent des `Double?` et sont nourris a CHAQUE tour
    /// publie, `nil` compris (revue finale, I1).
    ///
    /// Ils ne l'etaient que quand la mesure existait. Deux consequences, toutes
    /// deux invisibles a l'ecran : un trou etait trace comme un segment droit
    /// entre l'avant et l'apres, indiscernable d'une memoire parfaitement
    /// stable ; et les cinq courbes perdaient leur axe des temps commun — apres
    /// 60 s de memoire muette, la courbe memoire commencait 7 minutes en
    /// arriere quand celle du CPU commencait a 6, cote a cote, a la meme
    /// largeur. Un `nil` pousse a chaque tour garde les cinq anneaux alignes et
    /// laisse `Sparkline` rompre le trace.
    public private(set) var cpuHistory: [Double?] = []
    public private(set) var memHistory: [Double?] = []
    public private(set) var loadHistory: [Double?] = []
    public private(set) var swapHistory: [Double?] = []
    public private(set) var throttleHistory: [Double?] = []

    /// Les cinq historiques, dans la forme que consomme la presentation.
    public var historiques: Historiques {
        Historiques(cpu: cpuHistory, charge: loadHistory, memoire: memHistory,
                    swap: swapHistory, bridage: throttleHistory)
    }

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

    private var cpuRing = MetricsRing<Double?>(capacity: Sampler.historyCapacity)
    private var memRing = MetricsRing<Double?>(capacity: Sampler.historyCapacity)
    private var loadRing = MetricsRing<Double?>(capacity: Sampler.historyCapacity)
    private var swapRing = MetricsRing<Double?>(capacity: Sampler.historyCapacity)
    private var throttleRing = MetricsRing<Double?>(capacity: Sampler.historyCapacity)

    // La garde d'amorcage qui vivait ici a ete retiree a la revue finale
    // (I4). Elle existait parce que `NativeSource` fabriquait un
    // `CPUSample(busy: 0, idle: 100)` au premier tour ; c'etait un
    // contournement dans la mauvaise couche — son commentaire decrivait
    // l'implementation interne d'une source, elle privait toute source
    // conforme de son premier instantane, et elle ne couvrait que le tour 1
    // alors que le zero se refabriquait a chaque echec ulterieur.
    // `Snapshot.cpu` est desormais optionnel : le premier instantane est
    // publie, avec son CPU absent affiche comme absent.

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

    /// Part de l'intervalle garantie au repos entre deux tours de jauge.
    static let gaugeRestFraction: Double = 0.25

    /// Sommeil avant le prochain tour de jauge.
    ///
    /// Le cout du tour est deduit de l'intervalle pour que la periode reelle
    /// reste l'intervalle et ne derive pas d'autant que la machine souffre.
    /// Mais sans plancher (`max(0, intervalle - cout)`), un tour qui coute une
    /// seconde ou plus faisait repartir la boucle immediatement, sans aucune
    /// borne — et un tour lance `pmset -g therm` a chaque passage des que le
    /// CPU est bride. La boucle s'auto-amplifiait donc exactement sur la
    /// machine que cet outil existe pour observer (revue finale, C3).
    /// L'horloge des processus, elle, avait son plancher de 2 s depuis le
    /// depart ; celle des jauges garde desormais un quart de son intervalle.
    public static func gaugeSleep(interval: TimeInterval,
                                  cost: TimeInterval) -> TimeInterval {
        max(interval * gaugeRestFraction, interval - cost)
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
                let intervalle = self.modeLeger ? Self.intervalleLeger : self.gaugeInterval
                let pause = Self.pause(Self.gaugeSleep(interval: intervalle, cost: cout))
                self.pauseJauges = pause
                await Self.attendre(pause)
            }
        }

        processTask = Task { [weak self] in
            var liste = true
            while !Task.isCancelled {
                guard let self else { return }
                // En mode leger, rien n'est releve ; la sortie du mode reveille
                // cette boucle (voir `modeLeger`), qui n'attend donc pas.
                if self.modeLeger {
                    // Depuis cette boucle, seule appelante de la collecte des
                    // processus : l'oubli ne croise jamais un `ps` en cours.
                    if liste {
                        liste = false
                        await self.oublierProcessus()
                        // Sorti du mode pendant l'oubli : pas de sommeil.
                        if !self.modeLeger { continue }
                    }
                    let pause = Self.pause(Self.intervalleLeger)
                    self.pauseProcessus = pause
                    await Self.attendre(pause)
                    continue
                }
                liste = true
                let debut = Date()
                await self.processTick()
                let cout = Date().timeIntervalSince(debut)
                let pause = Self.pause(Self.nextProcessDelay(cost: cout))
                self.pauseProcessus = pause
                await Self.attendre(pause)
            }
        }
    }

    public func stop() {
        gaugeTask?.cancel(); gaugeTask = nil
        processTask?.cancel(); processTask = nil
    }

    /// Un sommeil qu'on peut interrompre sans annuler la boucle qui l'attend.
    private static func pause(_ secondes: TimeInterval) -> Task<Void, Never> {
        Task { try? await Task.sleep(for: .seconds(secondes)) }
    }

    /// Attend la pause, et l'interrompt si la boucle elle-meme est annulee
    /// (`stop()`) : sans quoi l'arret attendrait la fin du sommeil.
    private static func attendre(_ pause: Task<Void, Never>) async {
        await withTaskCancellationHandler {
            await pause.value
        } onCancel: {
            pause.cancel()
        }
    }

    private func oublierProcessus() async {
        let source = self.source
        await Task.detached(priority: .utility) { source.oublierProcessus() }.value
    }

    private func viderHistorique() {
        cpuRing = MetricsRing(capacity: Self.historyCapacity)
        memRing = MetricsRing(capacity: Self.historyCapacity)
        loadRing = MetricsRing(capacity: Self.historyCapacity)
        swapRing = MetricsRing(capacity: Self.historyCapacity)
        throttleRing = MetricsRing(capacity: Self.historyCapacity)
        cpuHistory = []; memHistory = []; loadHistory = []
        swapHistory = []; throttleHistory = []
    }

    /// Tour de l'horloge des jauges : le seul verbe qui lit l'etat complet et
    /// le seul qui publie.
    private func gaugeTick() async {
        let source = self.source
        // La collecte quitte le fil principal ; l'etat y revient.
        // La reserve d'autorelease vide a chaque tour ce que les lectures
        // systeme laissent derriere elles : les fils de la concurrence Swift
        // ne le font pas.
        let resultat = await Task.detached(priority: .utility) { () -> Result<Snapshot, Error> in
            autoreleasepool {
                do { return .success(try source.snapshot()) }
                catch { return .failure(error) }
            }
        }.value

        publier()
        switch resultat {
        case .success(let snap):
            latest = snap
            lastError = nil
            record(snap)
            apresTour?(snap)
        case .failure(let error):
            // On n'efface rien : l'interface continue d'afficher le dernier
            // etat valable, avec son age.
            lastError = String(describing: error)
            apresTour?(nil)
        }
    }

    /// Une notification par tour, envoyee avant le changement comme le veut
    /// `ObservableObject` ; aucune pendant la suspension.
    private func publier() {
        if affichageSuspendu {
            enAttente = true
        } else {
            objectWillChange.send()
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
            autoreleasepool {
                do { try source.refreshProcesses(); return .success(()) }
                catch { return .failure(error) }
            }
        }.value
    }

    /// Un point par anneau et par tour publie, quoi qu'il arrive : c'est ce qui
    /// donne aux cinq sparklines un axe des temps commun, et ce qui permet a un
    /// trou de se voir comme un trou.
    private func record(_ snap: Snapshot) {
        cpuRing.append(snap.cpu?.busy)
        memRing.append(snap.memory.map { Double($0.percent) })
        loadRing.append(snap.load.map { Double($0.percent) })
        swapRing.append(snap.swap.map { Double($0.percent) })
        throttleRing.append(snap.throttle.speedLimit.map(Double.init))

        cpuHistory = cpuRing.values
        memHistory = memRing.values
        loadHistory = loadRing.values
        swapHistory = swapRing.values
        throttleHistory = throttleRing.values
    }
}
