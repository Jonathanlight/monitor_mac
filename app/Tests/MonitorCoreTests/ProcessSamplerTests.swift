import XCTest
@testable import MonitorCore

final class ProcessSamplerTests: XCTestCase {

    // Le format de ps est fixe, mais les noms de processus contiennent des
    // espaces, ce qui interdit un decoupage naif sur le blanc.
    func testAnalyseDeLaSortie() {
        let sortie = """
          PID     TIME      RSS COMM
          235  1:23.45   776192 /System/Library/.../WindowServer
          558    12:03   225280 /Applications/Warp.app/Contents/MacOS/stable
          712     0:04    12345 /Applications/Un Nom Avec Espaces.app/Contents/MacOS/bin
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 3)

        XCTAssertEqual(procs[0].pid, 235)
        XCTAssertEqual(procs[0].cpuSeconds, 83.45, accuracy: 0.01)
        XCTAssertEqual(procs[0].rssMB, 758)
        XCTAssertEqual(procs[0].name, "WindowServer")

        XCTAssertEqual(procs[1].cpuSeconds, 723.0, accuracy: 0.01)
        XCTAssertEqual(procs[1].name, "stable")

        // Le nom garde ses espaces, seul le chemin est retire.
        XCTAssertEqual(procs[2].name, "bin")
    }

    func testLigneMalformeeEstIgnoree() {
        let sortie = """
          PID     TIME      RSS COMM
        garbage
          235  1:23.45   776192 /usr/bin/truc

          999
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].pid, 235)
    }

    // Format long de ps pour les processus de plus d'une heure.
    func testDureeAvecHeures() {
        let sortie = """
          PID     TIME      RSS COMM
            1  2:03:04    10240 /sbin/launchd
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs[0].cpuSeconds, 7384.0, accuracy: 0.01)
    }

    // Integration : la liste reelle doit contenir les processus systeme, sinon
    // le choix de ps contre les API natives n'a plus de raison d'etre.
    func testListeReelleContientLesProcessusSysteme() throws {
        let procs = try ProcessSampler().raw()
        XCTAssertGreaterThan(procs.count, 50)
        XCTAssertTrue(procs.contains { $0.pid == 1 }, "launchd absent")
        XCTAssertTrue(procs.allSatisfy { $0.pid > 0 })
        XCTAssertTrue(procs.allSatisfy { !$0.name.isEmpty })
    }

    // Deux echantillons successifs donnent un pourcentage plausible.
    func testCalculDuPourcentage() throws {
        let s = ProcessSampler()
        _ = try s.sample()
        Thread.sleep(forTimeInterval: 0.5)
        let rates = try s.sample()
        XCTAssertFalse(rates.isEmpty)
        XCTAssertTrue(rates.allSatisfy { $0.cpuPercent >= 0 },
                      "pourcentage negatif")
        XCTAssertTrue(rates.allSatisfy { !$0.cpuPercent.isNaN })
    }

    // Le premier echantillon n'a pas de precedent : il ne doit rien inventer.
    func testPremierEchantillonNeProduitPasDeFauxPourcentages() throws {
        let s = ProcessSampler()
        let rates = try s.sample()
        XCTAssertTrue(rates.allSatisfy { $0.cpuPercent == 0 },
                      "un premier echantillon ne peut pas connaitre de taux")
    }
}
