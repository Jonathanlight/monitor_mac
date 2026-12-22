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

    func testGoForceGOMODCACHE() {
        let home = URL(fileURLWithPath: "/Users/t")
        XCTAssertEqual(OutilCommande.goNettoieModules.environnementSupplementaire(home: home)["GOMODCACHE"],
                       "/Users/t/go/pkg/mod")
        XCTAssertEqual(OutilCommande.goNettoieModules.executable, "go")
        XCTAssertEqual(OutilCommande.goNettoieModules.arguments, ["clean", "-modcache"])
        XCTAssertEqual(OutilCommande.goNettoieModules.delai.souple, 300)
        XCTAssertEqual(OutilCommande.goNettoieModules.delai.dur, 330)
    }

    func testAutresCommandesSansEnvironnementSupplementaire() {
        let home = URL(fileURLWithPath: "/Users/t")
        for c in OutilCommande.allCases where c != .goNettoieModules {
            XCTAssertTrue(c.environnementSupplementaire(home: home).isEmpty, "\(c)")
        }
    }

    func testGoDansLesRepertoiresCandidats() {
        let reps = ExecuteurOutilSysteme.repertoiresCandidats(home: URL(fileURLWithPath: "/Users/test")).map(\.path)
        let local = reps.firstIndex(of: "/usr/local/bin")
        let go = reps.firstIndex(of: "/usr/local/go/bin")
        XCTAssertNotNil(go)
        XCTAssertEqual(go, local.map { $0 + 1 })
    }

    func testDelais() {
        XCTAssertEqual(OutilCommande.simctlListeIndisponibles.delai.souple, 60)
        XCTAssertEqual(OutilCommande.simctlSupprimeIndisponibles.delai.dur, 330)
        XCTAssertEqual(OutilCommande.dockerInfo.delai.dur, 8)
        XCTAssertEqual(OutilCommande.dockerPrune.delai.souple, 600)
        XCTAssertEqual(OutilCommande.npmNettoie.delai.dur, 150)
        for c in OutilCommande.allCases { XCTAssertLessThan(c.delai.souple, c.delai.dur) }
    }

    func testPremiereLigneDErreur() {
        XCTAssertEqual(SortieOutil.premiereLigne(de: "\n  \n  boom  \nsuite\n"), "boom")
        XCTAssertEqual(SortieOutil.premiereLigne(de: ""), "")
        XCTAssertEqual(SortieOutil.premiereLigne(de: String(repeating: "x", count: 500)).count, 200)
        XCTAssertEqual(SortieOutil(sortie: "", statut: 0, delaiDepasse: false).erreur, "")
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

    func testEnvironnementForceHomeEtPathOutilEnTete() {
        let home = URL(fileURLWithPath: "/Users/test")
        let env = ExecuteurOutilSysteme.environnement(
            base: ["HOME": "/autre", "TMPDIR": "/tmp/x", "PATH": "/ancien"],
            home: home, repertoireOutil: URL(fileURLWithPath: "/opt/nvm/bin"),
            repertoires: [URL(fileURLWithPath: "/usr/bin"), URL(fileURLWithPath: "/opt/homebrew/bin")])
        XCTAssertEqual(env["HOME"], "/Users/test")
        XCTAssertEqual(env["PATH"], "/opt/nvm/bin:/usr/bin:/opt/homebrew/bin")
        XCTAssertEqual(env["TMPDIR"], "/tmp/x")
    }

    func testRepertoiresNvmDerniereVersionDabord() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        for v in ["v9.0.0", "v20.11.0"] {
            try fm.createDirectory(at: home.appendingPathComponent(".nvm/versions/node/\(v)/bin"),
                                   withIntermediateDirectories: true)
        }
        let reps = ExecuteurOutilSysteme.repertoiresCandidats(home: home).map(\.path)
        let n = home.appendingPathComponent(".nvm/versions/node").path
        let i20 = try XCTUnwrap(reps.firstIndex(of: n + "/v20.11.0/bin"))
        let i9 = try XCTUnwrap(reps.firstIndex(of: n + "/v9.0.0/bin"))
        XCTAssertLessThan(i20, i9)
        XCTAssertGreaterThan(i20, try XCTUnwrap(reps.firstIndex(of: "/Applications/Docker.app/Contents/Resources/bin")))
    }
}
