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
                                  "telechargements", "gradle", "cargo", "pubCache", "cocoapods",
                                  "bun", "goModules", "huggingface", "deviceSupport"])
    }

    func testNouvellesEntrees() {
        let ids = catalogue().map(\.id)
        XCTAssertTrue(Set(ids).isSuperset(of: ["gradle", "cargo", "pubCache", "cocoapods", "bun",
                                               "goModules", "huggingface", "deviceSupport"]))
    }

    private func parId() -> [String: Emplacement] {
        Dictionary(uniqueKeysWithValues: catalogue().map { ($0.id, $0) })
    }

    func testHuggingfaceSortDesCachesOutils() {
        let c = parId()
        XCTAssertTrue(c["cachesOutils"]!.exclusions.contains(URL(fileURLWithPath: "/Users/test/.cache/huggingface")))
        XCTAssertTrue(c["cachesOutils"]!.exclusions.contains(c["uv"]!.racines[0]))
                XCTAssertEqual(c["huggingface"]!.risque, .aVerifier)
    }

    func testRacinesEtRisquesDesNouvellesEntrees() {
        let c = parId()
        let attendu: [String: ([String], Risque)] = [
            "gradle": ([".gradle/caches", ".gradle/wrapper/dists"], .sur),
            "cargo": ([".cargo/registry", ".cargo/git"], .sur),
            "pubCache": ([".pub-cache/hosted", ".pub-cache/git"], .sur),
            "cocoapods": ([".cocoapods/repos"], .aVerifier),
            "bun": ([".bun/install/cache"], .sur),
            "goModules": (["go/pkg/mod"], .sur),
            "huggingface": ([".cache/huggingface/hub", ".cache/huggingface/datasets", ".cache/huggingface/xet"], .aVerifier),
            "deviceSupport": (["Library/Developer/Xcode/iOS DeviceSupport"], .sur),
        ]
        for (id, (racines, risque)) in attendu {
            XCTAssertEqual(c[id]!.racines.map(\.path), racines.map { "/Users/test/" + $0 }, id)
            XCTAssertEqual(c[id]!.risque, risque, id)
            XCTAssertTrue(c[id]!.exclusions.isEmpty, id)
            XCTAssertNil(c[id]!.aBlanc, id)
            XCTAssertFalse(c[id]!.partiel, id)
            if id != "goModules" {
                XCTAssertEqual(c[id]!.action, .supprimerContenu, id)
                XCTAssertNil(c[id]!.outilRequis, id)
            }
        }
    }

    func testGoModulesLanceLaCommandeOfficielle() {
        let g = parId()["goModules"]!
        XCTAssertEqual(g.action, .outil(.goNettoieModules))
        XCTAssertEqual(g.outilRequis, "go")
    }

    func testTelechargementsJamaisSupprimes() {
        let t = catalogue().first { $0.id == "telechargements" }!
        XCTAssertEqual(t.action, .afficherDansFinder)
    }

    func testExclusionsCroisees() {
        let c = Dictionary(uniqueKeysWithValues: catalogue().map { ($0.id, $0) })
        XCTAssertEqual(c["cachesOutils"]!.exclusions, c["uv"]!.racines + [URL(fileURLWithPath: "/Users/test/.cache/huggingface")])
        XCTAssertEqual(c["cachesApplications"]!.exclusions, c["homebrew"]!.racines)
    }

    func testEgaliteParIdentifiant() {
        let a = Emplacement(id: "x", libelle: "A", explication: "a", racines: [], exclusions: [],
                            action: .supprimerContenu, risque: .sur, aBlanc: nil,
                            partiel: false, outilRequis: nil)
        let b = Emplacement(id: "x", libelle: "B", explication: "b", racines: [home], exclusions: [],
                            action: .afficherDansFinder, risque: .lectureSeule, aBlanc: .docker,
                            partiel: true, outilRequis: "docker")
        XCTAssertEqual(a, b)
    }

    func testUneSeuleEntreePartielleUvEtDocker() {
        let c = Dictionary(uniqueKeysWithValues: catalogue().map { ($0.id, $0) })
        XCTAssertTrue(c["uv"]!.partiel)
        XCTAssertFalse(c["docker"]!.partiel)
        XCTAssertEqual(c["docker"]!.aBlanc, .docker)
        XCTAssertNil(c["homebrew"]!.aBlanc)
        XCTAssertEqual(c["simulateurs"]!.aBlanc, .simulateurs)
    }

    func testHomebrewSupprimeSeulementLeCacheSousHome() {
        let h = catalogue().first { $0.id == "homebrew" }!
        XCTAssertEqual(h.action, .supprimerContenu)
        XCTAssertNil(h.outilRequis)
        XCTAssertNil(h.aBlanc)
        XCTAssertEqual(h.racines.map(\.path), ["/Users/test/Library/Caches/Homebrew"])
    }

    func testDockerMesureLeFichierDeDonnees() {
        let d = catalogue().first { $0.id == "docker" }!
        XCTAssertEqual(d.racines.map(\.path),
                       ["/Users/test/Library/Containers/com.docker.docker/Data/vms/0/data"])
        XCTAssertTrue(d.explication.contains("images"))
        XCTAssertTrue(d.explication.contains("volumes sont conservés"))
    }

    func testExplicationUvSansJargon() {
        let uv = catalogue().first { $0.id == "uv" }!
        XCTAssertFalse(uv.explication.contains("à blanc"))
        XCTAssertTrue(uv.explication.contains("inférieure à la taille affichée"))
    }

    func testLibellesEtExplicationsNonVides() {
        for e in catalogue() {
            XCTAssertFalse(e.libelle.isEmpty, e.id)
            XCTAssertFalse(e.explication.isEmpty, e.id)
        }
    }

    func testGoModcacheDeLOutilEstLaRacineDuCatalogue() {
        let h = URL(fileURLWithPath: "/Users/test")
        let racine = Catalogue.standard(home: h).first { $0.id == "goModules" }!.racines[0].path
        XCTAssertEqual(OutilCommande.goNettoieModules.environnementSupplementaire(home: h)["GOMODCACHE"], racine)
    }
}
