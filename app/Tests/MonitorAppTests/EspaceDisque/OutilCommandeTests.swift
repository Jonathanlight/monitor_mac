import XCTest
@testable import MonitorApp

final class OutilCommandeTests: XCTestCase {

    func testAucuneCommandeDockerNeTouchAuxVolumes() {
        for c in OutilCommande.allCases where c.executable == "docker" {
            XCTAssertFalse(c.arguments.contains("--volumes"), "\(c)")
        }
    }

    func testArgumentsSansMetacaracteres() {
        for c in OutilCommande.allCases {
            XCTAssertFalse(c.executable.contains("/"))
            for a in c.arguments {
                XCTAssertNil(a.rangeOfCharacter(from: CharacterSet(charactersIn: ";|&`$<>\n")), "\(c) \(a)")
            }
        }
    }

    func testRepertoiresCandidatsSousHomeOuSysteme() {
        let home = URL(fileURLWithPath: "/Users/test")
        let reps = ExecuteurOutilSysteme.repertoiresCandidats(home: home).map(\.path)
        XCTAssertEqual(reps.first, "/usr/bin")
        XCTAssertTrue(reps.contains("/opt/homebrew/bin"))
        XCTAssertTrue(reps.contains("/Users/test/.local/bin"))
        XCTAssertEqual(reps.last, "/Applications/Docker.app/Contents/Resources/bin")
    }

    func testDelais() {
        XCTAssertEqual(OutilCommande.simctlListeIndisponibles.delai.souple, 60)
        XCTAssertEqual(OutilCommande.simctlSupprimeIndisponibles.delai.dur, 330)
        XCTAssertEqual(OutilCommande.dockerInfo.delai.dur, 8)
        XCTAssertEqual(OutilCommande.dockerPrune.delai.souple, 600)
        XCTAssertEqual(OutilCommande.brewNettoie.delai.dur, 150)
        for c in OutilCommande.allCases { XCTAssertLessThan(c.delai.souple, c.delai.dur) }
    }

    func testResoudrePrendLePremierExecutable() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("outils-\(UUID().uuidString)")
        let a = base.appendingPathComponent("a"), b = base.appendingPathComponent("b")
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        // a/outil non executable, b/outil executable
        fm.createFile(atPath: a.appendingPathComponent("outil").path, contents: Data(), attributes: [.posixPermissions: 0o644])
        fm.createFile(atPath: b.appendingPathComponent("outil").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        XCTAssertEqual(ExecuteurOutilSysteme.resoudre("outil", dans: [a, b])?.path, b.appendingPathComponent("outil").path)
        XCTAssertNil(ExecuteurOutilSysteme.resoudre("absent", dans: [a, b]))
    }
}
