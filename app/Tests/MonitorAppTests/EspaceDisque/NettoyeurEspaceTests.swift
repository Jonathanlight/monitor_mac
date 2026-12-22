import XCTest
@testable import MonitorApp

final class NettoyeurEspaceTests: XCTestCase {

    private var racine: URL!
    private var executeur: ExecuteurOutilFactice!
    private var nettoyeur: NettoyeurEspace!

    override func setUpWithError() throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_nett_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        executeur = ExecuteurOutilFactice()
        nettoyeur = NettoyeurEspace(executeur: executeur, home: racine)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: racine.path)
        try? FileManager.default.removeItem(at: racine)
    }

    @discardableResult
    private func ecrire(_ chemin: String, octets: Int) throws -> Int64 {
        let url = racine.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0, count: octets).write(to: url)
        let valeurs = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(valeurs.totalFileAllocatedSize ?? octets)
    }

    private func emplacement(racines: [URL]? = nil, action: ActionNettoyage,
                             aBlanc: MesureABlanc? = nil, outil: String? = nil) -> Emplacement {
        Emplacement(id: "test", libelle: "Test", explication: "", racines: racines ?? [racine],
                    exclusions: [], action: action, risque: .sur, aBlanc: aBlanc,
                    partiel: false, outilRequis: outil)
    }

    func testOutilEnEchecNAnnoncePasDeSucces() throws {
        let e = emplacement(action: .outil(.uvPrune), outil: "uv")
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        XCTAssertEqual(try nettoyeur.nettoyer(e), .echec(message: "uv cache prune a échoué (statut 1).", renduMesure: 0))
    }

    func testOutilQuiDepasseSonDelaiMaisARenduDeLEspace() throws {
        let n = try ecrire("blob", octets: 40_000)
        let e = emplacement(action: .outil(.uvPrune), outil: "uv")
        executeur.avantRetour = { try? FileManager.default.removeItem(at: self.racine.appendingPathComponent("blob")) }
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 15, delaiDepasse: true))
        guard case .echec(_, let rendu) = try nettoyeur.nettoyer(e) else { return XCTFail() }
        XCTAssertEqual(rendu, n)
    }

    func testOutilIntrouvable() throws {
        let e = emplacement(action: .outil(.uvPrune), outil: "uv")
        XCTAssertEqual(try nettoyeur.nettoyer(e), .echec(message: "uv est introuvable.", renduMesure: 0))
    }

    func testDockerAnnonceLeChiffreDeDocker() throws {
        let e = emplacement(action: .outil(.dockerPrune), outil: "docker")
        executeur.repondre(.dockerPrune, SortieOutil(sortie: "Total reclaimed space: 2GB", statut: 0, delaiDepasse: false))
        XCTAssertEqual(try nettoyeur.nettoyer(e), .renduParDocker(octets: 2_000_000_000))
    }

    func testDockerSansTotalNAnnoncePasZero() throws {
        let e = emplacement(action: .outil(.dockerPrune), outil: "docker")
        executeur.repondre(.dockerPrune, SortieOutil(sortie: "Deleted Images:\n", statut: 0, delaiDepasse: false))
        XCTAssertEqual(try nettoyeur.nettoyer(e), .renduParDocker(octets: nil))
    }

    func testRecuperableSimulateursNilSiJsonIllisible() {
        executeur.repondre(.simctlListeIndisponibles, SortieOutil(sortie: "pas du json", statut: 0, delaiDepasse: false))
        XCTAssertNil(nettoyeur.recuperable(emplacement(action: .outil(.simctlSupprimeIndisponibles), aBlanc: .simulateurs)))
        executeur.repondre(.simctlListeIndisponibles, SortieOutil(sortie: #"{"devices":{}}"#, statut: 0, delaiDepasse: false))
        XCTAssertEqual(nettoyeur.recuperable(emplacement(action: .outil(.simctlSupprimeIndisponibles), aBlanc: .simulateurs)), 0)
    }

    func testEchecAjouteLaPremiereLigneDErreur() throws {
        let e = emplacement(action: .outil(.uvPrune), outil: "uv")
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 2, delaiDepasse: false, erreur: "permission denied"))
        XCTAssertEqual(try nettoyeur.nettoyer(e),
                       .echec(message: "uv cache prune a échoué (statut 2) : permission denied.", renduMesure: 0))
    }

    func testEmplacementDisparuAvantLAction() throws {
        let e = emplacement(racines: [racine.appendingPathComponent("parti")], action: .supprimerContenu)
        XCTAssertEqual(try nettoyeur.nettoyer(e), .rendu(octets: 0))
    }

    func testDockerNonProposableSiLeDemonNeRepondPas() throws {
        try ecrire("f", octets: 10)
        executeur.installes = ["docker"]
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        XCTAssertFalse(nettoyeur.estProposable(emplacement(action: .outil(.dockerPrune), outil: "docker")))
    }

    func testDockerProposableSiLeDemonRepond() throws {
        try ecrire("f", octets: 10)
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "ok", statut: 0, delaiDepasse: false))
        XCTAssertTrue(nettoyeur.estProposable(emplacement(action: .outil(.dockerPrune), outil: "docker")))
    }

    func testOutilAbsentNonProposable() throws {
        try ecrire("f", octets: 10)
        executeur.installes = []
        XCTAssertFalse(nettoyeur.estProposable(emplacement(action: .outil(.npmNettoie), outil: "npm")))
    }

    func testRacineAbsenteNonProposable() {
        let e = emplacement(racines: [racine.appendingPathComponent("parti")], action: .supprimerContenu)
        XCTAssertFalse(nettoyeur.estProposable(e))
    }

    func testRecuperableSimulateursMesureLesSeulsIndisponibles() throws {
        let a = try ecrire("Devices/A/data/f", octets: 30_000)
        _ = try ecrire("Devices/B/data/f", octets: 90_000)
        executeur.repondre(.simctlListeIndisponibles, SortieOutil(
            sortie: #"{"devices":{"r":[{"dataPath":"\#(racine.path)/Devices/A/data"}]}}"#, statut: 0, delaiDepasse: false))
        XCTAssertEqual(nettoyeur.recuperable(emplacement(action: .outil(.simctlSupprimeIndisponibles), aBlanc: .simulateurs)), a)
    }

    func testRecuperableNilSiOutilEnEchec() {
        executeur.repondre(.dockerDf, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        XCTAssertNil(nettoyeur.recuperable(emplacement(action: .outil(.dockerPrune), aBlanc: .docker)))
        XCTAssertNil(nettoyeur.recuperable(emplacement(action: .supprimerContenu)))
    }

    func testMesureApresIllisibleNAnnonceRienDeRendu() throws {
        try ecrire("blob", octets: 40_000)
        let e = emplacement(action: .outil(.uvPrune), outil: "uv")
        executeur.avantRetour = {
            try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: self.racine.path)
        }
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 0, delaiDepasse: false))
        XCTAssertEqual(try nettoyeur.nettoyer(e), .rendu(octets: 0))
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        XCTAssertEqual(try nettoyeur.nettoyer(e), .echec(message: "uv cache prune a échoué (statut 1).", renduMesure: 0))
    }

    func testBloquerPuisLibererPlusieursFois() {
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "", statut: 0, delaiDepasse: false))
        for tour in 1...2 {
            executeur.bloquer()
            let fini = Atomique()
            let fil = Thread { _ = self.executeur.executer(.dockerInfo); fini.poser() }
            fil.start()
            XCTAssertTrue(sonder { self.executeur.recues.count >= tour })
            XCTAssertFalse(fini.valeur)
            executeur.liberer()
            XCTAssertTrue(sonder { fini.valeur })
            executeur.avantRetour = nil
        }
        XCTAssertEqual(executeur.recues.count, 2)
    }
}

final class Atomique: @unchecked Sendable {
    private let l = NSLock(); private var v = false
    var valeur: Bool { l.lock(); defer { l.unlock() }; return v }
    func poser() { l.lock(); v = true; l.unlock() }
}
