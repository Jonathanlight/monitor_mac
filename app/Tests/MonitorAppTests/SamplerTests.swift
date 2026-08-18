import XCTest
@testable import MonitorApp
@testable import MonitorCore

/// Source de test : rend ce qu'on lui dit, compte ce qu'on lui demande.
///
/// Ronde de correction de la tache 4 : le protocole distingue maintenant
/// `snapshot()` et `refreshProcesses()`. Les compteurs sont accessibles
/// depuis le fil `@MainActor` du test alors qu'ils sont incrementes depuis
/// les fils detaches du `Sampler` : un `NSLock` les protege, sans quoi les
/// tests de cadence ajoutes ici compteraient faux (Mineur 10 de la relecture).
final class FakeSource: MetricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshotCount = 0
    private var _refreshCount = 0
    private var _erreurALaProchaine = false

    /// Delai simule par `refreshProcesses()` : sert a verifier que les
    /// jauges continuent de battre pendant que la liste de processus est
    /// lente a revenir (la propriete centrale du composant, spec 16.3).
    var refreshDelay: TimeInterval = 0

    var erreurALaProchaine: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _erreurALaProchaine }
        set { lock.lock(); _erreurALaProchaine = newValue; lock.unlock() }
    }

    var snapshotCount: Int { lock.lock(); defer { lock.unlock() }; return _snapshotCount }
    var refreshCount: Int { lock.lock(); defer { lock.unlock() }; return _refreshCount }

    struct Boom: Error {}

    func snapshot() throws -> Snapshot {
        lock.lock()
        _snapshotCount += 1
        let echoue = _erreurALaProchaine
        // Comme toute source honnete, le premier instantane n'a pas
        // d'occupation CPU a rendre : un taux se calcule entre deux relevés de
        // compteurs cumules, et le premier appel n'en a qu'un (revue finale,
        // I4). C'est ce qui rend testable la publication d'un instantane a
        // `cpu == nil` sans passer par `NativeSource`.
        let premier = _snapshotCount == 1
        if echoue { _erreurALaProchaine = false }
        lock.unlock()
        if echoue { throw Boom() }

        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: premier ? nil : CPUSample(busy: 42, user: 30, system: 12, idle: 58),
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

    func refreshProcesses() throws {
        if refreshDelay > 0 { Thread.sleep(forTimeInterval: refreshDelay) }
        lock.lock()
        _refreshCount += 1
        lock.unlock()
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

    func testLEtatEstPublie() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertNotNil(sampler.latest)
        XCTAssertEqual(sampler.latest?.cpu?.busy, 42)
        XCTAssertGreaterThan(source.snapshotCount, 1)
    }

    // Remplace testLePremierTourDeJaugeNEstPasPublie (revue finale, I4). La
    // garde d'amorcage du `Sampler` a disparu : elle vivait dans la mauvaise
    // couche et ne couvrait que le tour 1. Le premier instantane est donc
    // publie — mais avec son occupation CPU absente, jamais un zero fabrique.
    // Le perdre serait tout aussi faux : la memoire, le swap, le bridage et la
    // liste, eux, sont mesures des le premier tour.
    func testLePremierInstantaneEstPublieAvecUnCpuAbsent() async throws {
        let source = FakeSource()
        // Intervalle large : la fenetre d'observation ne laisse passer qu'un
        // seul tour, le premier.
        let sampler = Sampler(source: source, gaugeInterval: 5.0)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertEqual(source.snapshotCount, 1,
                       "le premier tour doit avoir appele snapshot() une fois")
        let premier = try XCTUnwrap(sampler.latest,
                                    "le premier instantane a ete perdu")
        XCTAssertNil(premier.cpu,
                     "le premier tour ne peut pas connaitre d'occupation CPU")
        XCTAssertEqual(premier.memory?.percent, 50,
                       "le reste de l'instantane, lui, est bien mesure")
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

    // Les cinq jauges doivent toutes avoir leur courbe (exigence ajoutee a la
    // tache 8) : SWAP et BRIDAGE ne doivent plus rester des bandes vides en
    // permanence.
    func testLHistoriqueSwapEtBridageSeRemplitAussi() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertGreaterThan(sampler.swapHistory.count, 1)
        XCTAssertEqual(sampler.swapHistory.last, 0)
        XCTAssertGreaterThan(sampler.throttleHistory.count, 1)
        XCTAssertEqual(sampler.throttleHistory.last, 100)
    }

    // Un echantillon en echec ne casse pas la boucle et n'efface rien : une
    // fenetre vide serait indiscernable d'une machine eteinte.
    func testUneErreurNEffacePasLEtat() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(150))
        source.erreurALaProchaine = true

        // Attente active plutot que delai fixe : a cette cadence (50 ms),
        // lastError redevient nil des le tour suivant celui en echec (dernier
        // etat, par conception). Un delai fixe, meme allonge, observe alors
        // presque toujours un etat deja reefface par un succes ulterieur —
        // ce n'est pas une instabilite que resout un delai plus long, il faut
        // observer l'etat au plus tot apres l'echec. Le sondage est borne
        // (2 s) pour echouer franchement si l'erreur n'est jamais signalee.
        var erreurVue = false
        for _ in 0..<400 {
            if sampler.lastError != nil { erreurVue = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(erreurVue, "l'erreur n'est pas signalee")
        XCTAssertNotNil(sampler.latest, "l'etat precedent a ete efface par une erreur")

        // Le commentaire de ce test annonce que la boucle ne casse pas : ni
        // la version d'origine ni la premiere reecriture ne le verifiaient.
        // Le tour suivant doit reussir et effacer lastError.
        var repartie = false
        for _ in 0..<400 {
            if sampler.lastError == nil { repartie = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        sampler.stop()

        XCTAssertTrue(repartie, "la boucle ne redemarre pas apres l'echec")
    }

    func testStopArreteLesHorloges() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(200))
        sampler.stop()
        let snapshotsApresArret = source.snapshotCount
        let refreshApresArret = source.refreshCount
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(source.snapshotCount, snapshotsApresArret,
                       "l'horloge des jauges tourne encore apres stop()")
        XCTAssertEqual(source.refreshCount, refreshApresArret,
                       "l'horloge des processus tourne encore apres stop()")
    }

    // Rien ne verifiait explicitement que l'horloge des jauges appelle
    // snapshot() et celle des processus refreshProcesses() : intervertir les
    // deux dans start() laissait les autres tests verts tout en relancant ps
    // a la cadence des jauges, ce qui detruit la raison d'etre de la tache.
    func testChaqueHorlogeAppelleLeBonVerbe() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        // A 50 ms, l'horloge des jauges doit avoir appele snapshot() plus
        // d'une fois. L'horloge des processus, plafonnee a 2 s minimum entre
        // deux tours (source quasi instantanee ici), ne doit en avoir appele
        // refreshProcesses() qu'une seule fois : le tour immediat de
        // demarrage.
        XCTAssertGreaterThan(source.snapshotCount, 1,
                             "l'horloge des jauges n'appelle pas snapshot() a sa cadence")
        XCTAssertEqual(source.refreshCount, 1,
                       "l'horloge des processus a appele refreshProcesses() plus d'une "
                       + "fois en 300 ms : elle ne respecte pas son propre plancher de 2 s")
    }

    // La propriete centrale du composant : la liste de processus peut couter
    // jusqu'a 1,5 s sans jamais bloquer les jauges. Avant la separation des
    // deux verbes, les deux horloges appelaient la meme methode sur la meme
    // source ; ce test aurait pu rester vert par accident si l'une bloquait
    // l'autre a une cadence qui masquait le probleme. Ici, refreshProcesses()
    // dort volontairement plus longtemps que la fenetre d'observation.
    func testLesJaugesContinuentPendantUneListeLente() async throws {
        let source = FakeSource()
        source.refreshDelay = 0.5
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(400))
        sampler.stop()

        // 400 ms se situent pendant les 500 ms que dort refreshProcesses().
        // Si la liste bloquait la boucle des jauges, snapshot() n'aurait ete
        // appele qu'une fois (le tour immediat de demarrage).
        XCTAssertGreaterThan(source.snapshotCount, 1,
                             "les jauges se sont arretees pendant la collecte des processus")
    }
}
