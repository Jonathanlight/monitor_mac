import XCTest
@testable import MonitorApp

final class SortiesOutilsTests: XCTestCase {

    func testDossiersSimulateurs() throws {
        let racine = URL(fileURLWithPath: "/Users/t/Library/Developer/CoreSimulator")
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-15-0":[
          {"udid":"A","isAvailable":false,"dataPath":"/Users/t/Library/Developer/CoreSimulator/Devices/A/data"},
          {"udid":"B","isAvailable":false,"dataPath":"/tmp/ailleurs/B/data"}]}}
        """.data(using: .utf8)!
        XCTAssertEqual(SortiesOutils.dossiersSimulateurs(json: json, racine: racine).map(\.path),
                       ["/Users/t/Library/Developer/CoreSimulator/Devices/A"])
        XCTAssertEqual(SortiesOutils.dossiersSimulateurs(json: Data("pas du json".utf8), racine: racine), [])
    }

    func testRecuperableDockerIgnoreLesVolumes() {
        let df = "Images\t8.2GB (78%)\nContainers\t512MB (100%)\nLocal Volumes\t20GB (90%)\nBuild Cache\t1.5GB\n"
        XCTAssertEqual(SortiesOutils.recuperableDocker(df: df), 8_200_000_000 + 512_000_000 + 1_500_000_000)
        XCTAssertNil(SortiesOutils.recuperableDocker(df: ""))
    }

    func testRendParDocker() {
        XCTAssertEqual(SortiesOutils.rendParDocker(prune: "Deleted Images:\n...\n\nTotal reclaimed space: 3.4GB\n"), 3_400_000_000)
        XCTAssertEqual(SortiesOutils.rendParDocker(prune: "Total reclaimed space: 0B"), 0)
        XCTAssertNil(SortiesOutils.rendParDocker(prune: "Cannot connect to the Docker daemon"))
    }

    func testRecuperableBrew() {
        let s = "Would remove: /x/a.tar.gz (2.3MB)\n==> This operation would free approximately 1.5GB of disk space.\n"
        XCTAssertEqual(SortiesOutils.recuperableBrew(aBlanc: s), Int64(1.5 * 1024 * 1024 * 1024))
        XCTAssertEqual(SortiesOutils.recuperableBrew(aBlanc: ""), 0)
    }

    func testTaille() {
        XCTAssertEqual(SortiesOutils.taille("12.5GB", base: 1000), 12_500_000_000)
        XCTAssertEqual(SortiesOutils.taille("0B", base: 1000), 0)
        XCTAssertEqual(SortiesOutils.taille("1.2kB", base: 1000), 1200)
        XCTAssertEqual(SortiesOutils.taille("2KB", base: 1024), 2048)
        XCTAssertNil(SortiesOutils.taille("beaucoup", base: 1000))
        XCTAssertNil(SortiesOutils.taille("", base: 1000))
    }
}
