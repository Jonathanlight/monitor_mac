import XCTest
@testable import MonitorCore

final class NativeSourceTests: XCTestCase {

    func testInstantaneComplet() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        _ = try src.snapshot()              // amorce les compteurs
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let s = try src.snapshot()

        XCTAssertGreaterThan(s.ncpu, 0)
        let cpu = try XCTUnwrap(s.cpu, "host_statistics muet sur cette machine")
        XCTAssertTrue(cpu.busy >= 0 && cpu.busy <= 100)
        XCTAssertFalse(cpu.busy.isNaN)
        XCTAssertGreaterThan(try XCTUnwrap(s.memory).totalMB, 512)
        let speedLimit = try XCTUnwrap(s.throttle.speedLimit)
        XCTAssertTrue(speedLimit > 0 && speedLimit <= 100)
        XCTAssertTrue(s.procsAvailable, "ps n'a pas repondu")
        XCTAssertFalse(s.processes.isEmpty)
        XCTAssertFalse(s.diagnostics.isEmpty, "un instantane explique toujours son verdict")
        XCTAssertEqual(s.verdict.level, s.diagnostics.map(\.severity).max() ?? 0)
    }

    // La vue doit pouvoir trier par memoire ou par CPU (spec 16.2), ce qu'un
    // top-10 deja trie par score interdit. Le Snapshot porte donc tout.
    func testLaListeEstComplete() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        _ = try src.snapshot()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let s = try src.snapshot()

        XCTAssertGreaterThan(s.processes.count, 50,
                             "la liste est tronquee : le tri par memoire serait faux")
        XCTAssertTrue(s.processes.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
        XCTAssertEqual(s.processes, s.processes.sorted { $0.score > $1.score })
    }

    // Le comptage des coupables reste sur le top-10 par score : c'est ce que la
    // vue montrera par defaut, et un coupable compte mais jamais montre est un
    // diagnostic que l'utilisateur ne peut pas verifier.
    func testGuiltyProcsCompteSurLeTopDix() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        _ = try src.snapshot()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let s = try src.snapshot()

        let attendu = s.processes.prefix(Scoring.rankingSize).filter(\.guilty).count
        let annonce = s.diagnostics.first { $0.code == "guilty_procs" }
        if attendu > 0 {
            XCTAssertTrue(try XCTUnwrap(annonce).message.hasPrefix("\(attendu) processus"))
        } else {
            XCTAssertNil(annonce)
        }
    }

    // Sans rafraichissement, ps n'est pas relance : la liste et sa date ne
    // bougent pas, tout le reste est neuf. C'est ce qui permet aux jauges de
    // battre a 1 s pendant que la liste coute une seconde.
    func testSansRafraichissementLaListeEstReutilisee() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        _ = try src.snapshot()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let avec = try src.snapshot()

        Thread.sleep(forTimeInterval: 0.3)
        let debut = Date()
        let sans = try src.snapshot()
        let cout = Date().timeIntervalSince(debut)

        XCTAssertEqual(sans.processes.map(\.pid), avec.processes.map(\.pid),
                       "la liste a change alors qu'on ne l'a pas rafraichie")
        XCTAssertEqual(sans.procsSampledAt, avec.procsSampledAt,
                       "la date de l'echantillon doit rester celle du dernier ps")
        XCTAssertGreaterThan(sans.timestamp, avec.timestamp,
                             "le reste de l'instantane, lui, est neuf")
        XCTAssertLessThan(cout, 0.5,
                          "un instantane sans ps doit couter bien moins qu'avec")
    }

    // Premier instantane sans liste demandee : il n'y a rien en cache. Une
    // liste vide doit alors s'annoncer indisponible, pas calme.
    func testPremierInstantaneSansListeEstAnnonceIndisponible() throws {
        let s = try NativeSource().snapshot()
        XCTAssertTrue(s.processes.isEmpty)
        XCTAssertFalse(s.procsAvailable)
        XCTAssertTrue(s.diagnostics.map(\.code).contains("procs_unavailable"))
    }

    // La liste complete, elle, reste celle de ps : c'est la raison d'etre du
    // choix de ps contre proc_pid_rusage (445/750 processus lisibles). La
    // troncature du classement ne doit pas masquer une collecte devenue
    // aveugle en amont.
    func testCollecteCompleteAvantTroncature() throws {
        let sampler = ProcessSampler()
        _ = try sampler.sample()
        Thread.sleep(forTimeInterval: 0.3)
        let rates = try sampler.sample().rates
        XCTAssertGreaterThan(rates.count, 50)
        XCTAssertTrue(rates.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
    }

    // Revue finale (I4) : le premier instantane n'a pas de relevé de compteurs
    // precedent, donc aucune occupation CPU a rendre. Il rendait
    // `CPUSample(busy: 0, ..., idle: 100)` — une machine au repos fabriquee a
    // partir d'une absence de mesure, qu'aucun diagnostic ne signalait.
    func testLePremierInstantaneNAPasDOccupationCpu() throws {
        let s = try NativeSource().snapshot()
        XCTAssertNil(s.cpu, "un taux sans reference precedente est invente")
        XCTAssertTrue(s.diagnostics.map(\.code).contains("cpu_unavailable"),
                      "occupation CPU absente sans diagnostic")
        XCTAssertNotEqual(s.verdict, .sain)
    }

    // Le second instantane, lui, a sa reference : le nil ne dure que le temps
    // de l'amorcage.
    func testLeSecondInstantaneAUneOccupationCpu() throws {
        let src = NativeSource()
        _ = try src.snapshot()
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot()
        XCTAssertNotNil(s.cpu)
        XCTAssertFalse(s.diagnostics.map(\.code).contains("cpu_unavailable"))
    }

    // --- Les trois etats de la liste (revue finale, C1 et I3) -----------

    // Le relevé d'amorcage ne mesure rien : `computePercent` rend zero pour
    // chaque processus faute de reference. Le publier afficherait pendant 3 a
    // 9 secondes au lancement une liste ou le processus qui brule le CPU
    // montre "0,0 %", annoncee "mesures il y a 1 s", et reduirait le
    // classement par score a un classement par memoire.
    func testLeReleveDAmorcageNEntrePasDansLeCache() throws {
        let src = NativeSource()
        try src.refreshProcesses()      // premier ps : amorcage
        let s = try src.snapshot()

        XCTAssertTrue(s.processes.isEmpty,
                      "la liste d'amorcage a ete publiee")
        XCTAssertFalse(s.procsAvailable)
        XCTAssertNil(s.procsSampledAt,
                     "une liste jamais mesuree ne peut pas porter de date")
        XCTAssertTrue(s.diagnostics.map(\.code).contains("procs_unavailable"))
    }

    // Deux passages de ps, et la liste devient une vraie mesure datee.
    func testLeSecondReleveEstMisEnCacheAvecSaDate() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let s = try src.snapshot()

        XCTAssertFalse(s.processes.isEmpty)
        XCTAssertTrue(s.procsAvailable)
        let date = try XCTUnwrap(s.procsSampledAt)
        XCTAssertLessThan(abs(date.timeIntervalSinceNow), 5)
    }

    // Un echec de ps jetait le cache encore valable ET posait la date du jour :
    // l'interface annoncait "0 processus - mesures il y a 0 s", un zero
    // presente comme frais, a cote du message "liste illisible". L'echec ne
    // doit toucher que `procsAvailable`.
    func testUnEchecDePsConserveLaListeEtSaDate() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let avant = try src.snapshot()
        XCTAssertTrue(avant.procsAvailable)

        src.appliquer(.echec)
        let apres = try src.snapshot()

        XCTAssertEqual(apres.processes.map(\.pid), avant.processes.map(\.pid),
                       "un echec passager a jete une liste encore valable")
        XCTAssertEqual(apres.procsSampledAt, avant.procsSampledAt,
                       "un echec a redate la mesure : l'age affiche redevient 0 s")
        XCTAssertFalse(apres.procsAvailable,
                       "l'echec doit se signaler, par procsAvailable seul")
        XCTAssertTrue(apres.diagnostics.map(\.code).contains("procs_unavailable"),
                      "une liste figee ne peut plus designer de coupable")
    }

    // Et le succes suivant referme l'etat d'echec : sans cela, le premier
    // `ps` muet condamnait l'affichage pour le reste de la session.
    func testUnSuccesApresUnEchecRetablitLaListe() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        src.appliquer(.echec)
        XCTAssertFalse(try src.snapshot().procsAvailable)

        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        XCTAssertTrue(try src.snapshot().procsAvailable)
    }

    // Le contrat : tout ce que l'interface lira doit survivre a un aller-retour
    // d'encodage.
    func testInstantaneEncodableEtDecodable() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        Thread.sleep(forTimeInterval: 0.3)
        try src.refreshProcesses()
        let s = try src.snapshot()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(s)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(Snapshot.self, from: data)
        XCTAssertEqual(back.ncpu, s.ncpu)
        XCTAssertEqual(back.verdict, s.verdict)
        // Le document ne porte que le top-10 (revue finale, I2) : c'est la
        // definition du format de fil, pas une perte. Le modele, lui, garde
        // tout — les deux cardinalites sont verifiees par
        // SnapshotTests.testProcsNEncodeQueLeTopDix.
        XCTAssertGreaterThan(s.processes.count, Scoring.rankingSize)
        XCTAssertEqual(back.processes.count, Scoring.rankingSize)
        XCTAssertEqual(back.processes.map(\.pid),
                       s.processes.prefix(Scoring.rankingSize).map(\.pid))
    }

    // La raison d'etre de tout ce moteur.
    func testCoutDUnInstantane() throws {
        let src = NativeSource()
        try src.refreshProcesses()
        _ = try src.snapshot()
        let t0 = Date()
        try src.refreshProcesses()
        _ = try src.snapshot()
        let ms = Date().timeIntervalSince(t0) * 1000
        print("cout d'un instantane : \(Int(ms)) ms")
        XCTAssertLessThan(ms, 5000, "un instantane doit rester tres loin des 44 s du script")
    }

    // La cause du bridage doit etre determinee tant que le CPU est bride :
    // c'est le diagnostic pour lequel ce projet existe. `.inconnue` sur une
    // machine bridee signifie que le signal thermique n'a pas ete lu.
    func testCauseDuBridageDetermineeSurMachineBridee() throws {
        let s = try NativeSource().snapshot()
        guard let speedLimit = s.throttle.speedLimit, speedLimit < 100 else {
            throw XCTSkip("machine non bridee : rien a conclure sur la cause")
        }
        let cause = try XCTUnwrap(s.throttle.cause)
        XCTAssertNotEqual(cause, .aucun, "CPU bride a \(speedLimit)% sans cause")

        // Le defaut C1, en une assertion : la chaleur ne peut etre conclue que
        // si macOS a enregistre une alerte. `ProcessInfo.thermalState`, que ce
        // moteur lisait, derive en partie du bridage lui-meme — tout bridage
        // devenait donc "chaleur", et le diagnostic batterie disparaissait.
        let alerte = try XCTUnwrap(PowerMetrics().thermalWarningRecorded(),
                                   "signal thermique illisible")
        if !alerte {
            XCTAssertNotEqual(cause, .chaleur,
                              "chaleur conclue sans aucune alerte thermique enregistree")
        }
    }
}
