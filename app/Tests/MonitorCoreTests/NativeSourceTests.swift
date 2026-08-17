import XCTest
@testable import MonitorCore

final class NativeSourceTests: XCTestCase {

    func testInstantaneComplet() throws {
        let src = NativeSource()
        _ = try src.snapshot()              // amorce les compteurs
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot()

        XCTAssertGreaterThan(s.ncpu, 0)
        XCTAssertTrue(s.cpu.busy >= 0 && s.cpu.busy <= 100)
        XCTAssertFalse(s.cpu.busy.isNaN)
        XCTAssertGreaterThan(try XCTUnwrap(s.memory).totalMB, 512)
        let speedLimit = try XCTUnwrap(s.throttle.speedLimit)
        XCTAssertTrue(speedLimit > 0 && speedLimit <= 100)
        XCTAssertTrue(s.procsAvailable, "ps n'a pas repondu")
        XCTAssertFalse(s.processes.isEmpty)
        XCTAssertFalse(s.diagnostics.isEmpty, "un instantane explique toujours son verdict")
        XCTAssertEqual(s.verdict.level, s.diagnostics.map(\.severity).max() ?? 0)
    }

    // Le classement porte au plus `rankingSize` lignes, comme le fichier top du
    // script (TOP_N). Le nombre annonce par `guilty_procs` doit se verifier sur
    // cette liste-la : un coupable compte mais jamais montre est un diagnostic
    // que l'utilisateur ne peut pas controler.
    func testClassementTronqueEtCoherentAvecGuiltyProcs() throws {
        let src = NativeSource()
        _ = try src.snapshot()
        Thread.sleep(forTimeInterval: 0.3)
        let s = try src.snapshot()

        XCTAssertLessThanOrEqual(s.processes.count, Scoring.rankingSize)
        XCTAssertEqual(s.processes, s.processes.sorted { $0.score > $1.score },
                       "le classement doit etre trie par score decroissant")

        let annonces = s.diagnostics.first { $0.code == "guilty_procs" }
        let comptes = s.processes.filter(\.guilty).count
        if comptes > 0 {
            XCTAssertNotNil(annonces, "\(comptes) coupables classes mais aucun guilty_procs")
            XCTAssertTrue(try XCTUnwrap(annonces).message.hasPrefix("\(comptes) processus"),
                          "le nombre annonce ne correspond pas a la liste montree")
        } else {
            XCTAssertNil(annonces, "guilty_procs sans aucun coupable dans la liste")
        }
    }

    // La liste complete, elle, reste celle de ps : c'est la raison d'etre du
    // choix de ps contre proc_pid_rusage (445/750 processus lisibles). La
    // troncature du classement ne doit pas masquer une collecte devenue
    // aveugle en amont.
    func testCollecteCompleteAvantTroncature() throws {
        let sampler = ProcessSampler()
        _ = try sampler.sample()
        Thread.sleep(forTimeInterval: 0.3)
        let rates = try sampler.sample()
        XCTAssertGreaterThan(rates.count, 50)
        XCTAssertTrue(rates.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
    }

    // Le contrat : tout ce que l'interface lira doit survivre a un aller-retour
    // d'encodage.
    func testInstantaneEncodableEtDecodable() throws {
        let s = try NativeSource().snapshot()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(s)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(Snapshot.self, from: data)
        XCTAssertEqual(back.ncpu, s.ncpu)
        XCTAssertEqual(back.verdict, s.verdict)
        XCTAssertEqual(back.processes.count, s.processes.count)
    }

    // La raison d'etre de tout ce moteur.
    func testCoutDUnInstantane() throws {
        let src = NativeSource()
        _ = try src.snapshot()
        let t0 = Date()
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
