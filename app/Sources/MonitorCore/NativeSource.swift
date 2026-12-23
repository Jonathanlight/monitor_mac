import Darwin      // sysctlbyname et xsw_usage, pour le swap ; uname pour l'arch
import Foundation

/// Assemble les mesures en un instantane.
///
/// Deux cadences cohabitent, portees par deux verbes separes (`snapshot()` et
/// `refreshProcesses()`, ronde de correction de la tache 4) : les compteurs
/// CPU et les temps par processus demandent une reference precedente, tandis
/// que la sante de la batterie ne change pas d'une seconde a l'autre et coute
/// 3 secondes a lire — elle n'est donc lue qu'une fois. `os` et `arch` ne
/// changent jamais non plus : memes lus a cout negligeable (aucun sous-
/// processus), ils sont calcules une fois dans `init` par coherence avec le
/// meme principe.
public final class NativeSource: MetricsSource, @unchecked Sendable {

    private let system = SystemMetrics()
    private let power = PowerMetrics()
    private let processes = ProcessSampler()

    /// Proprietaire exclusif du delta CPU. Ronde de correction de la tache 4 :
    /// dans la conception du `Sampler`, seule l'horloge des jauges appelle
    /// `snapshot()` — cette propriete n'a donc plus besoin de verrou, mais
    /// elle ne doit plus jamais etre touchee que par cette seule methode : la
    /// partager avec un second appelant est precisement ce qui rendait un
    /// `CPUSample` a zero quand les deux cadences se rejoignaient.
    private var previousTicks: CPUTicks?

    /// `pmset -g therm`, relance chaque seconde tant que le CPU est bride,
    /// repond a « une alerte thermique a-t-elle ete enregistree ? », qui
    /// change rarement : sa reponse est gardee 30 s. Meme proprietaire
    /// unique que `previousTicks`.
    private var alerteThermique = ReponseMemorisee<Bool>(duree: 30)

    /// Cache de processus : ecrit par `refreshProcesses()` (horloge des
    /// processus), lu par `snapshot()` (horloge des jauges). Ces deux
    /// methodes tournent sur des fils distincts et se recouvrent des que `ps`
    /// (250 ms a 1,5 s) deborde un tour de jauge (~1 s) — le cas courant sur
    /// machine bridee. Sans verrou, une lecture Swift pendant une ecriture
    /// est une course sur le compteur de references du tableau : sur-
    /// liberation possible, donc un crash, pas seulement une valeur fausse.
    private let processLock = NSLock()
    private var lastProcesses: [ProcessSample]?
    private var lastProcessesAt: Date?
    /// Vrai depuis le dernier echec de `ps`, faux des le succes suivant. Il
    /// fallait un drapeau distinct du cache : un echec ne jette plus la liste
    /// precedente ni sa date (revue finale, I3), donc l'absence de liste ne
    /// peut plus servir a la fois de "jamais mesuree" et de "illisible".
    private var psEnEchec = false

    /// Meme risque que le cache de processus si `health` restait mutable
    /// sans protection ; verrouille pour la meme raison. Jamais tenu pendant
    /// les 3 s que coute `batteryHealth()` : on lit hors verrou, on n'ecrit
    /// sous verrou que le resultat deja obtenu.
    private let healthLock = NSLock()
    private var health: (condition: String?, cycles: Int?)?

    // `os`/`arch` ne changent jamais pendant la vie du processus : les
    // calculer une fois dans `init` les rend immuables, donc surs a lire
    // depuis n'importe quel fil sans verrou — contrairement a `lazy var`,
    // dont l'initialisation au premier acces n'est pas atomique et pouvait
    // s'executer deux fois en parallele.
    private let os: String
    private let arch: String

    public init() {
        os = Self.osVersion()
        arch = Self.architecture()
    }

    /// Instantane complet. Reutilise TOUJOURS le cache de processus pose par
    /// `refreshProcesses()` : cette methode ne relance jamais `ps` elle-meme,
    /// et reste seule proprietaire du delta CPU (`previousTicks`) — voir la
    /// documentation de la propriete.
    public func snapshot() throws -> Snapshot {
        let ncpu = ProcessInfo.processInfo.activeProcessorCount

        // CPU : sans releve precedent, on ne peut pas calculer de taux — et on
        // n'en fabrique pas. `CPUSample(busy: 0, ..., idle: 100)` etait rendu
        // ici des que `cpuTicks()` echouait, pas seulement au premier tour, et
        // aucun diagnostic ne s'en apercevait (revue finale, I4).
        let ticks = system.cpuTicks()
        let cpu: CPUSample? = {
            guard let now = ticks, let before = previousTicks else { return nil }
            return SystemMetrics.cpuSample(from: before, to: now)
        }()
        // N'ecraser la reference que par une lecture reussie : `previousTicks =
        // ticks` avec `ticks == nil` fabriquait un second tour aveugle apres
        // chaque echec, en detruisant une reference encore parfaitement bonne.
        // Le delta suivant couvrira alors deux periodes, ce qui reste une
        // mesure vraie de la periode ecoulee.
        if let ticks { previousTicks = ticks }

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

        healthLock.lock()
        var currentHealth = health
        healthLock.unlock()
        if currentHealth == nil {
            // Hors verrou : `batteryHealth()` coute jusqu'a 3 s, et un verrou
            // tenu pendant ce temps bloquerait `refreshProcesses()` pour rien
            // — ce champ n'a rien a voir avec la liste de processus.
            let mesure = power.batteryHealth()
            healthLock.lock()
            if health == nil { health = mesure }
            currentHealth = health
            healthLock.unlock()
        }
        let battery = BatterySample(percent: power.batteryPercent(),
                                    condition: currentHealth?.condition,
                                    cycles: currentHealth?.cycles)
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
            let power = self.power
            let thermal = speedLimit < 100
                ? alerteThermique.lire { power.thermalWarningRecorded() }
                : nil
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

        // La liste vient toujours du cache : c'est `refreshProcesses()` qui
        // relance `ps`. Une mesure reutilisee est une mesure datee, jamais
        // une mesure presentee comme neuve. Et une liste jamais mesuree n'a
        // pas de date du tout : `Date()` par defaut annoncait "mesures il y a
        // 0 s" pour une liste qui n'existait pas (revue finale, C1).
        processLock.lock()
        let samples = lastProcesses
        let sampledAt = lastProcessesAt
        let enEchec = psEnEchec
        processLock.unlock()

        // Une liste conservee apres un echec de `ps` reste affichable, avec son
        // age reel, mais elle n'est plus une mesure de l'instant : elle ne peut
        // donc pas designer un coupable maintenant.
        let procsAvailable = samples != nil && !enEchec

        // Le comptage porte sur le classement montre par defaut, pas sur les
        // 780 processus de la machine : un coupable annonce doit etre trouvable
        // dans la liste que l'interface affiche.
        let guiltyCount = procsAvailable
            ? samples?.prefix(Scoring.rankingSize).filter(\.guilty).count
            : nil

        // Ecart au brief : `analyze` exige desormais `ncpu:` (tache 5), sans
        // valeur par defaut — c'est ce qui permet aux messages de charge de
        // dire "pour N threads" plutot qu'un chiffre nu.
        let (diagnostics, verdict) = Scoring.analyze(
            cpu: cpu, load: load, memory: memory, swap: swap,
            throttle: throttle, guiltyCount: guiltyCount, ncpu: ncpu)

        // Ecart au brief : le contrat porte aussi `version`, `os` et `arch`
        // (tache 1) ; `version` garde sa valeur par defaut (1, seule valeur
        // autorisee aujourd'hui par le contrat), `os` et `arch` sont
        // renseignes ici.
        return Snapshot(timestamp: Date(), ncpu: ncpu, os: os, arch: arch,
                        cpu: cpu, load: load,
                        memory: memory, swap: swap, throttle: throttle,
                        processes: samples ?? [], procsAvailable: procsAvailable,
                        procsSampledAt: sampledAt, procsFailed: enEchec,
                        diagnostics: diagnostics, verdict: verdict)
    }

    /// Relance `ps` et ne met a jour QUE le cache de processus. Ne touche ni
    /// `previousTicks`, ni rien d'autre : c'est ce qui permet aux deux
    /// horloges de tourner en parallele sans jamais se disputer autre chose
    /// que ce cache, protege par `processLock`.
    public func refreshProcesses() throws {
        // `ps` s'execute hors verrou : le tenir pendant les 250 ms a 1,5 s
        // que coute le sous-processus bloquerait `snapshot()`, qui doit
        // rester libre de battre a sa propre cadence pendant ce temps.
        guard let releve = try? processes.sample() else {
            appliquer(.echec)
            return
        }
        guard !releve.amorcage else {
            // Le releve d'amorcage n'a pas de reference : tous ses taux valent
            // zero par construction. Le mettre en cache afficherait pendant 3 a
            // 9 secondes une liste ou le processus qui brule le CPU montre
            // "0,0 %", annoncee "mesures il y a 1 s", et reduirait le
            // classement par score a un classement par memoire.
            appliquer(.amorcage)
            return
        }
        let uidCourant = getuid()
        var samples: [ProcessSample] = releve.rates.map {
            ProcessSample(releve: $0, uidCourant: uidCourant)
        }
        samples.sort { $0.score > $1.score }
        appliquer(.mesure(samples, Date()))
    }

    /// Meme appelant que `refreshProcesses()`, jamais en meme temps : le
    /// `ProcessSampler` n'a pas d'autre protection.
    public func oublierProcessus() {
        processes.reinitialiser()
        processLock.lock()
        lastProcesses = nil
        lastProcessesAt = nil
        psEnEchec = false
        processLock.unlock()
    }

    /// Ce qu'un tour de `refreshProcesses()` a produit.
    ///
    /// Isole du sous-processus `ps` pour que les trois regles du cache soient
    /// verifiables sans avoir a faire echouer `ps` : le releve d'amorcage
    /// n'entre pas dans le cache, un echec ne touche ni la liste ni sa date, et
    /// une mesure remplace les deux.
    enum ResultatDeReleve {
        case amorcage
        case echec
        case mesure([ProcessSample], Date)
    }

    func appliquer(_ resultat: ResultatDeReleve) {
        processLock.lock()
        switch resultat {
        case .amorcage:
            // Rien a poser : ce releve ne mesure rien. Le cache reste dans
            // l'etat "jamais mesuree", et l'echec precedent (s'il y en avait
            // un) reste vrai jusqu'a une vraie mesure.
            break
        case .echec:
            // La liste et sa date restent intactes : l'age affiche devient
            // "il y a 14 s", ce qui est vrai, au lieu de "0 processus mesures
            // il y a 0 s", un zero presente comme frais (revue finale, I3).
            psEnEchec = true
        case .mesure(let samples, let date):
            lastProcesses = samples
            lastProcessesAt = date
            psEnEchec = false
        }
        processLock.unlock()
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
