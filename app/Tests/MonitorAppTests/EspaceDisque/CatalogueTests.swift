import XCTest
@testable import MonitorApp

final class CatalogueTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/test")

    private func catalogue() -> [Emplacement] {
        Catalogue.standard(home: home)
    }

    func testToutSousHome() {
        for e in catalogue() {
            for u in e.racines + e.exclusions {
                XCTAssertTrue(u.standardizedFileURL.path.hasPrefix("/Users/test/"), e.id)
            }
        }
    }

    func testIdentifiantsUniquesEtListeAttendue() {
        let ids = catalogue().map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(Set(ids), ["simulateurs", "deriveesXcode", "docker", "uv", "npm", "homebrew",
                                  "cachesOutils", "cachesApplications", "journaux", "corbeille",
                                  "telechargements"])
    }

    func testTelechargementsJamaisSupprimes() {
        let t = catalogue().first { $0.id == "telechargements" }!
        XCTAssertEqual(t.action, .afficherDansFinder)
    }

    func testExclusionsCroisees() {
        let c = Dictionary(uniqueKeysWithValues: catalogue().map { ($0.id, $0) })
        XCTAssertEqual(c["cachesOutils"]!.exclusions, c["uv"]!.racines)
        XCTAssertEqual(c["cachesApplications"]!.exclusions, c["homebrew"]!.racines)
    }

    func testEgaliteParIdentifiant() {
        let a = Emplacement(id: "x", libelle: "A", explication: "a", racines: [], exclusions: [],
                            action: .supprimerContenu, risque: .sur, aBlanc: nil,
                            partiel: false, outilRequis: nil)
        let b = Emplacement(id: "x", libelle: "B", explication: "b", racines: [home], exclusions: [],
                            action: .afficherDansFinder, risque: .lectureSeule, aBlanc: .brew,
                            partiel: true, outilRequis: "brew")
        XCTAssertEqual(a, b)
    }

    func testUneSeuleEntreePartielleUvEtDocker() {
        let c = Dictionary(uniqueKeysWithValues: catalogue().map { ($0.id, $0) })
        XCTAssertTrue(c["uv"]!.partiel)
        XCTAssertFalse(c["docker"]!.partiel)
        XCTAssertEqual(c["docker"]!.aBlanc, .docker)
        XCTAssertEqual(c["homebrew"]!.aBlanc, .brew)
        XCTAssertEqual(c["simulateurs"]!.aBlanc, .simulateurs)
    }

    func testLibellesEtExplicationsNonVides() {
        for e in catalogue() {
            XCTAssertFalse(e.libelle.isEmpty, e.id)
            XCTAssertFalse(e.explication.isEmpty, e.id)
        }
    }
}
