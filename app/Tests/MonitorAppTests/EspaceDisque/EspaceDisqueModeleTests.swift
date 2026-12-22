import XCTest
@testable import MonitorApp

@MainActor
final class EspaceDisqueModeleTests: XCTestCase {

    /// Dossier temporaire propre a chaque test : rien n'est supprime ailleurs.
    private final class Bac {
        let racine: URL
        init() throws {
            racine = FileManager.default.temporaryDirectory
                .appendingPathComponent("mm_modele_\(UUID().uuidString)")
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
        @discardableResult
        func ecrire(_ chemin: String, octets: Int) throws -> Int64 {
            let u = url(chemin)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(repeating: 0, count: octets).write(to: u)
            let valeurs = try u.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            return Int64(valeurs.totalFileAllocatedSize ?? octets)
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

    func testDeuxClicsNeLancentQuUneAction() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 20_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 0, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        executeur.bloquer()
        await modele.mesurerTout()
        XCTAssertTrue(modele.peutNettoyer("uv"))
        async let a: Void = modele.nettoyer("uv")
        let enCours = await sonderAsync { self.ligne(modele, "uv")?.actionEnCours == true }
        XCTAssertTrue(enCours)
        XCTAssertFalse(modele.peutNettoyer("uv"))
        await modele.nettoyer("uv")            // ignore
        executeur.liberer()
        await a
        XCTAssertEqual(executeur.recues.filter { $0 == .uvPrune }.count, 1)
        XCTAssertEqual(ligne(modele, "uv")?.actionEnCours, false)
    }

    func testUneNouvelleMesureNEffacePasUneActionEnCours() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 20_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 0, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        await modele.mesurerTout()
        executeur.bloquer()
        async let a: Void = modele.nettoyer("uv")
        let enCours = await sonderAsync { executeur.recues.contains(.uvPrune) }
        XCTAssertTrue(enCours)
        await modele.mesurerTout()
        XCTAssertEqual(ligne(modele, "uv")?.actionEnCours, true)
        XCTAssertFalse(modele.peutNettoyer("uv"))
        executeur.liberer()
        await a
        XCTAssertEqual(executeur.recues.filter { $0 == .uvPrune }.count, 1)
    }

    func testLignesTrieesParTailleEtAbsentesRetirees() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("petit/f", octets: 10_000)
        try bac.ecrire("grand/f", octets: 50_000)
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [
                emplacement("petit", racine: bac.url("petit"), action: .supprimerContenu),
                emplacement("absent", racine: bac.url("absent"), action: .supprimerContenu),
                emplacement("grand", racine: bac.url("grand"), action: .supprimerContenu),
            ])
        await modele.mesurerTout()
        XCTAssertEqual(modele.lignes.map(\.id), ["grand", "petit"])
        XCTAssertTrue(modele.lignes.allSatisfy { if case .octets = $0.occupe { true } else { false } })
    }

    func testRacineDisparueAvantLaMesureRetireLaLigne() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("garde/f", octets: 10_000)
        try bac.ecrire("part/f", octets: 10_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "ok", statut: 0, delaiDepasse: false))
        // La racine de "part" disparait entre le filtre et la mesure.
        executeur.avantRetour = { try? FileManager.default.removeItem(at: bac.url("part")) }
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [
                emplacement("part", racine: bac.url("part"), action: .outil(.dockerPrune), outil: "docker"),
                emplacement("garde", racine: bac.url("garde"), action: .supprimerContenu),
            ])
        await modele.mesurerTout()
        XCTAssertEqual(modele.lignes.map(\.id), ["garde"])
    }

    func testTelechargementsNeSeNettoientPas() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("Downloads/f", octets: 10_000)
        let executeur = ExecuteurOutilFactice()
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("telechargements", racine: bac.url("Downloads"),
                                    action: .afficherDansFinder)])
        await modele.mesurerTout()
        guard case .octets(let n) = ligne(modele, "telechargements")?.occupe else { return XCTFail() }
        XCTAssertGreaterThan(n, 0)
        XCTAssertFalse(modele.peutNettoyer("telechargements"))
        await modele.nettoyer("telechargements")   // no-op, jamais le nettoyeur
        XCTAssertNil(ligne(modele, "telechargements")?.message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bac.url("Downloads/f").path))
    }

    func testMessageEchecAvecRenduPartiel() async throws {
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
        let l = try XCTUnwrap(ligne(modele, "uv"))
        let message = try XCTUnwrap(l.message)
        XCTAssertTrue(message.hasPrefix("uv cache prune n'a pas répondu à temps. — "), message)
        XCTAssertTrue(message.hasSuffix("ont quand même été libérés."), message)
        XCTAssertEqual(l.occupe, .octets(0))   // re-mesuree
        XCTAssertFalse(l.actionEnCours)
    }

    func testEchecSansRienRenduNAnnonceQueLeMessage() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 40_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 1, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        await modele.mesurerTout()
        await modele.nettoyer("uv")
        XCTAssertEqual(ligne(modele, "uv")?.message, "uv cache prune a échoué (statut 1).")
        XCTAssertNil(modele.noteVolume)
    }

    func testDockerAnnonceLeChiffreDeDocker() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("docker/raw", octets: 10_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.dockerInfo, SortieOutil(sortie: "ok", statut: 0, delaiDepasse: false))
        executeur.repondre(.dockerPrune, SortieOutil(sortie: "Total reclaimed space: 2GB", statut: 0, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("docker", racine: bac.url("docker"), action: .outil(.dockerPrune), outil: "docker")])
        await modele.mesurerTout()
        await modele.nettoyer("docker")
        let message = try XCTUnwrap(ligne(modele, "docker")?.message)
        XCTAssertTrue(message.hasSuffix(" rendus à l'intérieur de Docker ; le fichier Docker.raw ne rétrécit pas tout de suite."), message)
        XCTAssertTrue(message.hasPrefix(EspaceDisqueModele.formater(2_000_000_000)), message)
    }

    func testSuppressionReussieAnnonceLEspaceMesure() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        let n = try bac.ecrire("cache/f", octets: 30_000)
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [emplacement("cache", racine: bac.url("cache"), action: .supprimerContenu)])
        await modele.mesurerTout()
        XCTAssertNotNil(modele.volume)
        await modele.nettoyer("cache")
        XCTAssertEqual(ligne(modele, "cache")?.message, "\(EspaceDisqueModele.formater(n)) libérés.")
        XCTAssertEqual(ligne(modele, "cache")?.occupe, .octets(0))
        XCTAssertFalse(modele.peutNettoyer("cache"))   // plus rien a rendre
    }

    func testErreurDuNettoyeurDevientUnMessageEtReMesure() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("cache/f", octets: 30_000)
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: ExecuteurOutilFactice(), home: bac.racine),
            catalogue: [emplacement("cache", racine: bac.url("cache"), action: .supprimerContenu)])
        await modele.mesurerTout()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: bac.url("cache").path)
        await modele.nettoyer("cache")
        let l = try XCTUnwrap(ligne(modele, "cache"))
        let message = try XCTUnwrap(l.message)
        XCTAssertTrue(message.hasPrefix("Échec du nettoyage : "), message)
        XCTAssertFalse(message.contains("libérés"), message)
        XCTAssertEqual(l.occupe, .accesRefuse)   // re-mesuree, jamais 0
        XCTAssertEqual(l.occupeEnOctets, 0)
        XCTAssertFalse(modele.peutNettoyer("cache"))
        XCTAssertFalse(l.actionEnCours)
    }
}
