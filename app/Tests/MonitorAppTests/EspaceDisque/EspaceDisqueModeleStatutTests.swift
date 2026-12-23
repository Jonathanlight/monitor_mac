import XCTest
@testable import MonitorApp

@MainActor
final class EspaceDisqueModeleStatutTests: XCTestCase {

    private final class Bac {
        let racine: URL
        init() throws {
            racine = FileManager.default.temporaryDirectory
                .appendingPathComponent("mm_statut_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        }
        func nettoyer() {
            if let tout = FileManager.default.enumerator(atPath: racine.path) {
                for case let chemin as String in tout {
                    try? FileManager.default.setAttributes(
                        [.posixPermissions: 0o755],
                        ofItemAtPath: racine.appendingPathComponent(chemin).path)
                }
            }
            try? FileManager.default.removeItem(at: racine)
        }
        func url(_ chemin: String) -> URL { racine.appendingPathComponent(chemin) }
        func ecrire(_ chemin: String, octets: Int) throws {
            let u = url(chemin)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(repeating: 0, count: octets).write(to: u)
        }
    }

    private func emplacement(_ id: String, racine: URL, action: ActionNettoyage,
                             outil: String? = nil) -> Emplacement {
        Emplacement(id: id, libelle: id, explication: "", racines: [racine], exclusions: [],
                    action: action, risque: .sur, aBlanc: nil, partiel: false, outilRequis: outil)
    }

    private func ligne(_ modele: EspaceDisqueModele, _ id: String) -> EspaceDisqueModele.Ligne? {
        modele.lignes.first { $0.id == id }
    }

    func testRenduDonneSucces() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("cache/f", octets: 30_000)
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [emplacement("cache", racine: bac.url("cache"), action: .supprimerContenu)])
        await modele.mesurerTout()
        XCTAssertNil(ligne(modele, "cache")?.statut)
        await modele.nettoyer("cache")
        XCTAssertEqual(ligne(modele, "cache")?.statut, .succes)
    }

    func testDockerDonneSucces() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("docker/raw", octets: 10_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "ok", statut: 0, delaiDepasse: false))
        executeur.repondre(.dockerPrune, SortieOutil(sortie: "rien d'utile", statut: 0, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("docker", racine: bac.url("docker"), action: .outil(.dockerPrune), outil: "docker")])
        await modele.mesurerTout()
        await modele.nettoyer("docker")
        XCTAssertEqual(ligne(modele, "docker")?.statut, .succes)
    }

    func testEchecSansRienLibereDonneEchec() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 40_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        await modele.mesurerTout()
        await modele.nettoyer("uv")
        XCTAssertEqual(ligne(modele, "uv")?.statut, .echec)
    }

    func testEchecAvecRenduPartielDonneSuccesPartiel() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 40_000)
        let executeur = ExecuteurOutilFactice()
        executeur.avantRetour = { try? FileManager.default.removeItem(at: bac.url("uv/blob")) }
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 15, delaiDepasse: true))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        await modele.mesurerTout()
        await modele.nettoyer("uv")
        XCTAssertEqual(ligne(modele, "uv")?.statut, .succesPartiel)
    }

    func testErreurLeveeDonneEchec() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("cache/f", octets: 30_000)
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [emplacement("cache", racine: bac.url("cache"), action: .supprimerContenu)])
        await modele.mesurerTout()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: bac.url("cache").path)
        await modele.nettoyer("cache")
        XCTAssertEqual(ligne(modele, "cache")?.statut, .echec)
    }

    func testMesureLeRenseigneApresMesurerTout() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [])
        XCTAssertNil(modele.mesureLe)
        await modele.mesurerTout()
        XCTAssertNotNil(modele.mesureLe)
    }
}
