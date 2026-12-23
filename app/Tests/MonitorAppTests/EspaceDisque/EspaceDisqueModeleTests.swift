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

    func testDockerSansTotalAnnonceQueDockerATermine() async throws {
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
        XCTAssertEqual(ligne(modele, "docker")?.message, "Docker a terminé ; espace rendu non communiqué.")
        XCTAssertNil(modele.noteVolume)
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

    // MARK: - Mesures perimees face a une action

    /// Executeur a portes par appel : retient le n-ieme appel d'une commande
    /// jusqu'a `liberer` (au plus 5 s). La reponse est figee a l'arrivee de
    /// l'appel, comme un outil qui a deja lu l'etat du disque.
    final class ExecuteurAPortes: ExecuteurOutil, @unchecked Sendable {
        private let porte = NSCondition()
        private var reponses: [OutilCommande: SortieOutil] = [:]
        private var effets: [OutilCommande: @Sendable () -> Void] = [:]
        private var retenus: Set<String> = []
        private var _arrivees: [OutilCommande] = []

        func repondre(_ c: OutilCommande, _ texte: String) {
            porte.lock(); reponses[c] = SortieOutil(sortie: texte, statut: 0, delaiDepasse: false); porte.unlock()
        }
        func effet(_ c: OutilCommande, _ f: @escaping @Sendable () -> Void) {
            porte.lock(); effets[c] = f; porte.unlock()
        }
        /// Retient l'appel numero `appel` (a partir de 1) de la commande.
        func retenir(_ c: OutilCommande, appel: Int) {
            porte.lock(); retenus.insert("\(c)#\(appel)"); porte.unlock()
        }
        func liberer(_ c: OutilCommande) {
            porte.lock(); retenus = retenus.filter { !$0.hasPrefix("\(c)#") }; porte.broadcast(); porte.unlock()
        }
        func arrivees(_ c: OutilCommande) -> Int {
            porte.lock(); defer { porte.unlock() }; return _arrivees.filter { $0 == c }.count
        }
        func executer(_ c: OutilCommande) -> SortieOutil? {
            porte.lock()
            _arrivees.append(c)
            let cle = "\(c)#\(_arrivees.filter { $0 == c }.count)"
            let reponse = reponses[c]
            let echeance = Date().addingTimeInterval(5)
            while retenus.contains(cle) && porte.wait(until: echeance) {}
            let effet = effets[c]
            porte.unlock()
            effet?()
            return reponse
        }
        func estInstalle(_ executable: String) -> Bool { true }
    }

    private func modeleBrew(_ bac: Bac, _ executeur: ExecuteurAPortes) -> EspaceDisqueModele {
        executeur.repondre(.dockerInfo, "ok")
        executeur.repondre(.dockerDf, "Images\t5MB (100%)\n")
        executeur.repondre(.dockerPrune, "Total reclaimed space: 40kB")
        let blob = bac.url("brew/blob")
        executeur.effet(.dockerPrune) { try? FileManager.default.removeItem(at: blob) }
        let e = Emplacement(id: "brew", libelle: "brew", explication: "", racines: [bac.url("brew")],
                            exclusions: [], action: .outil(.dockerPrune), risque: .sur,
                            aBlanc: .docker, partiel: false, outilRequis: "docker")
        return EspaceDisqueModele(nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
                                  catalogue: [e])
    }

    func testMesureLanceePendantLActionNEcrasePasSaReMesure() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("brew/blob", octets: 40_000)
        let executeur = ExecuteurAPortes()
        let modele = modeleBrew(bac, executeur)
        await modele.mesurerTout()
        XCTAssertEqual(ligne(modele, "brew")?.recuperable, 5_000_000)

        executeur.retenir(.dockerPrune, appel: 1)
        async let action: Void = modele.nettoyer("brew")
        let lance = await sonderAsync { executeur.arrivees(.dockerPrune) == 1 }
        XCTAssertTrue(lance)
        // "Mesurer a nouveau" pendant l'action. Si elle mesurait la ligne, sa
        // mesure a blanc lirait l'etat d'avant et serait retenue jusqu'apres
        // la re-mesure de l'action ; sinon elle finit sans la toucher.
        executeur.retenir(.dockerDf, appel: 2)
        let finie = Atomique()
        let mesure = Task { await modele.mesurerTout(); finie.poser() }
        let reglee = await sonderAsync { executeur.arrivees(.dockerDf) == 2 || finie.valeur }
        XCTAssertTrue(reglee)
        if executeur.arrivees(.dockerDf) < 2 {
            executeur.liberer(.dockerDf)        // l'appel 2 sera celui de l'action
        }
        executeur.repondre(.dockerDf, "Images\t0B (0%)\n")       // apres nettoyage : rien a rendre
        executeur.liberer(.dockerPrune)
        await action
        XCTAssertEqual(ligne(modele, "brew")?.recuperable, 0)
        executeur.liberer(.dockerDf)
        await mesure.value

        let l = try XCTUnwrap(ligne(modele, "brew"))
        XCTAssertEqual(l.occupe, .octets(0))
        XCTAssertEqual(l.recuperable, 0)
        XCTAssertFalse(l.actionEnCours)
        XCTAssertTrue(l.message?.contains("rendus à l'intérieur de Docker") == true, l.message ?? "nil")
    }

    func testRecuperableLentDeLaPremiereMesureNEcrasePasLAction() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("brew/blob", octets: 40_000)
        let executeur = ExecuteurAPortes()
        let modele = modeleBrew(bac, executeur)
        executeur.retenir(.dockerDf, appel: 1)
        let mesure = Task { await modele.mesurerTout() }
        let mesuree = await sonderAsync {
            executeur.arrivees(.dockerDf) == 1 && modele.peutNettoyer("brew")
        }
        XCTAssertTrue(mesuree)
        executeur.repondre(.dockerDf, "Images\t0B (0%)\n")
        await modele.nettoyer("brew")
        XCTAssertEqual(ligne(modele, "brew")?.recuperable, 0)
        executeur.liberer(.dockerDf)
        await mesure.value

        let l = try XCTUnwrap(ligne(modele, "brew"))
        XCTAssertEqual(l.recuperable, 0)
        XCTAssertEqual(l.occupe, .octets(0))
        XCTAssertNotNil(l.message)
    }

    func testLigneEnActionGardeeMemeSiPlusProposable() async throws {
        let bac = try Bac(); defer { bac.nettoyer() }
        try bac.ecrire("uv/blob", octets: 20_000)
        let executeur = ExecuteurOutilFactice()
        executeur.repondre(.uvPrune, SortieOutil(sortie: "", statut: 0, delaiDepasse: false))
        let modele = EspaceDisqueModele(
            nettoyeur: NettoyeurEspace(executeur: executeur, home: bac.racine),
            catalogue: [emplacement("uv", racine: bac.url("uv"), action: .outil(.uvPrune), outil: "uv")])
        await modele.mesurerTout()
        executeur.bloquer()
        async let action: Void = modele.nettoyer("uv")
        let lance = await sonderAsync { executeur.recues.contains(.uvPrune) }
        XCTAssertTrue(lance)
        executeur.installes = []                  // uv n'est plus proposable
        await modele.mesurerTout()
        XCTAssertEqual(ligne(modele, "uv")?.actionEnCours, true)
        executeur.liberer()
        await action
        let l = try XCTUnwrap(ligne(modele, "uv"))
        XCTAssertNotNil(l.message)
        XCTAssertFalse(l.actionEnCours)
    }

    // MARK: - Note sur le volume

    func testNoteVolume() {
        let avant = EspaceVolume(libre: 1_000_000, total: 10_000_000)
        func note(libreApres: Int64, _ r: ResultatNettoyage?) -> String? {
            EspaceDisqueModele.noteVolumeApres(avant: avant, apres: EspaceVolume(libre: libreApres, total: 10_000_000),
                                          resultat: r)
        }
        // Le volume a gagne au moins la moitie de l'espace libere : rien a dire.
        XCTAssertNil(note(libreApres: 1_500_000, .rendu(octets: 1_000_000)))
        // Il a gagne moins : la note explique pourquoi.
        XCTAssertEqual(note(libreApres: 1_100_000, .rendu(octets: 1_000_000)), EspaceDisqueModele.texteNoteVolume)
        XCTAssertEqual(note(libreApres: 1_000_000, .echec(message: "x", renduMesure: 1_000_000)),
                       EspaceDisqueModele.texteNoteVolume)
        // Rien de libere, Docker, ou echec leve : pas de note.
        XCTAssertNil(note(libreApres: 1_000_000, .rendu(octets: 0)))
        XCTAssertNil(note(libreApres: 1_000_000, .renduParDocker(octets: 2_000_000_000)))
        XCTAssertNil(note(libreApres: 1_000_000, .renduParDocker(octets: nil)))
        XCTAssertNil(note(libreApres: 1_000_000, nil))
        // Une lecture du volume manquante : pas de note.
        XCTAssertNil(EspaceDisqueModele.noteVolumeApres(avant: nil, apres: avant, resultat: .rendu(octets: 1_000_000)))
    }
}
