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
        XCTAssertGreaterThan(s.memory.totalMB, 512)
        XCTAssertTrue(s.throttle.speedLimit > 0 && s.throttle.speedLimit <= 100)
        XCTAssertGreaterThan(s.processes.count, 50)
        XCTAssertFalse(s.diagnostics.isEmpty, "un instantane explique toujours son verdict")
        XCTAssertEqual(s.verdict.level, s.diagnostics.map(\.severity).max() ?? 0)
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

    func testProcessusSystemeVisibles() throws {
        let s = try NativeSource().snapshot()
        XCTAssertTrue(s.processes.contains { $0.pid == 1 },
                      "launchd absent : le choix de ps perd sa raison d'etre")
        XCTAssertTrue(s.processes.contains { $0.isProtected },
                      "aucun processus protege detecte")
    }
}
