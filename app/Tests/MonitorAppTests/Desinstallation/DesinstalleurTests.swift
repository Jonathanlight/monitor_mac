import XCTest
@testable import MonitorApp

final class DesinstalleurTests: XCTestCase {

    // MARK: - Factices

    /// Corbeille du compte factice : enregistre, ne deplace rien.
    final class CorbeilleFactice: Corbeille, @unchecked Sendable {
        private let verrou = NSLock()
        private var _jetes: [URL] = []
        private let echouePour: Set<String>
        init(echouePour: Set<String> = []) { self.echouePour = echouePour }
        var jetes: [URL] { verrou.lock(); defer { verrou.unlock() }; return _jetes }
        func jeter(_ url: URL) throws {
            verrou.lock(); _jetes.append(url); verrou.unlock()
            if echouePour.contains(url.path) {
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "refus simulé"])
            }
        }
    }

    /// Lot Finder factice : enregistre les appels, ne deplace rien ; marque
    /// comme partis les chemins que le Finder aurait deplaces. `deplaces` nil :
    /// tout sur succes, rien sur echec.
    final class LotFactice: CorbeilleLot, @unchecked Sendable {
        private let verrou = NSLock()
        private var _appels: [[URL]] = []
        private var _partis: Set<String> = []
        private let resultat: Result<Void, EchecLot>
        private let deplaces: Set<String>?
        init(_ resultat: Result<Void, EchecLot> = .success(()), deplaces: Set<String>? = nil) {
            self.resultat = resultat
            self.deplaces = deplaces
        }
        var appels: [[URL]] { verrou.lock(); defer { verrou.unlock() }; return _appels }
        func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot> {
            verrou.lock(); defer { verrou.unlock() }
            _appels.append(urls)
            for url in urls {
                let part: Bool
                if let deplaces { part = deplaces.contains(url.path) }
                else if case .success = resultat { part = true } else { part = false }
                if part { _partis.insert(url.path) }
            }
            return resultat
        }
        /// Existence apres l'appel, injectee dans le desinstalleur.
        func existe(_ url: URL) -> Bool {
            verrou.lock(); defer { verrou.unlock() }
            return !_partis.contains(url.path)
        }
    }

    // MARK: - Racines temporaires

    private var base: URL!
    private var compte: URL!
    private var systeme: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("desinstalleur-\(UUID().uuidString)")
        compte = base.appendingPathComponent("home")
        systeme = base.appendingPathComponent("racine")
        try FileManager.default.createDirectory(at: compte, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: systeme, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private let identifiant = "com.exemple.app"

    /// Un vrai paquet `.app` minimal sous la racine temporaire.
    private func paquet(identifiant: String? = nil, possede: Bool = true) throws -> ApplicationInstallee {
        let url = base.appendingPathComponent("Applications/Exemple.app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let id = identifiant ?? self.identifiant
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id],
                                                      format: .xml, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        return ApplicationInstallee(id: url.path, url: url, nom: "Exemple", identifiant: self.identifiant,
                                    version: "1.0", teamID: nil, appartientAUtilisateur: possede,
                                    signatureVerifiee: true)
    }

    @discardableResult
    private func fichier(_ relatif: String, sous racine: URL) throws -> URL {
        let url = racine.appendingPathComponent(relatif)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    @discardableResult
    private func dossier(_ relatif: String, sous racine: URL) throws -> URL {
        let url = racine.appendingPathComponent(relatif)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func recherche() -> RechercheTraces {
        RechercheTraces(racineCompte: compte, racineSysteme: systeme)
    }

    private func traces(_ app: ApplicationInstallee) -> [Trace] {
        recherche().rechercher(pour: app, toutes: [app]).traces
    }

    /// Aucun processus dans le paquet : l'arret n'a rien a faire.
    private let sansProcessus = ArretApplication(processus: { [] })

    /// Un processus du paquet qui survit a tout : refus. Rien ne dort, rien
    /// n'est signale (pas d'echantillon, donc pas de KillAction).
    private func arretQuiRefuse(_ app: ApplicationInstallee) -> ArretApplication {
        let executable = app.url.path + "/Contents/MacOS/Exemple"
        return ArretApplication(processus: { [(pid: Int32(4242), chemin: executable)] },
                                chemin: { _ in nil }, demanderFermeture: { _ in },
                                echantillon: { _ in nil }, attente: 0, pause: { _ in })
    }

    private func desinstalleur(_ corbeille: CorbeilleFactice, _ lot: LotFactice,
                               arret: ArretApplication? = nil) -> Desinstalleur {
        Desinstalleur(recherche: recherche(), arret: arret ?? sansProcessus,
                      corbeille: corbeille, lot: lot, existe: lot.existe)
    }

    private func bilan(_ issue: IssueDesinstallation, file: StaticString = #filePath,
                       line: UInt = #line) throws -> BilanDesinstallation {
        guard case .bilan(let b) = issue else {
            XCTFail("bilan attendu, obtenu \(issue)", file: file, line: line)
            throw PasDeBilan()
        }
        return b
    }

    private struct PasDeBilan: Error {}

    private let phraseCorbeille = "L'espace sera libéré quand vous viderez la Corbeille."
    private let phraseSysteme = "Pour les éléments système, videz-la depuis le Finder : il demandera votre mot de passe."
    private let phraseRedemarrage = "Redémarrez le Mac pour arrêter ses services."

    // MARK: - Arret

    func testArretRefuseRienNEstDeplace() throws {
        let app = try paquet()
        try dossier("Library/Caches/com.exemple.app", sous: compte)
        try dossier("Library/Caches/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice()
        let issue = desinstalleur(c, l, arret: arretQuiRefuse(app)).desinstaller(app, traces: traces(app))
        XCTAssertEqual(issue, .arretRefuse("Exemple est toujours en cours d'exécution (un service de l'app la relance peut-être ; redémarrez ou retirez ses services d'abord)."))
        XCTAssertTrue(c.jetes.isEmpty)
        XCTAssertTrue(l.appels.isEmpty)
    }

    // MARK: - Succes complet

    func testSuccesCompletCompteParCorbeilleSystemeEnUnLot() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let prefs = try fichier("Library/Preferences/com.exemple.app.plist", sous: compte)
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let logs = try dossier("Library/Logs/com.exemple.app", sous: systeme)
        let ts = traces(app)
        XCTAssertEqual(ts.count, 4)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: ts))

        XCTAssertEqual(c.jetes.map(\.path), [app.url.path, cache.path, prefs.path])
        XCTAssertEqual(l.appels.count, 1)
        XCTAssertEqual(Set(l.appels[0].map(\.path)), [support.path, logs.path])
        XCTAssertEqual(b.deplaces, 5)
        XCTAssertTrue(b.echecs.isEmpty)
        XCTAssertTrue(b.complete)
        XCTAssertFalse(b.redemarrageConseille)
        XCTAssertTrue(b.elementsSystemeDeplaces)
        XCTAssertEqual(b.message,
                       "L'application et 4 éléments ont été déplacés dans la Corbeille. "
                       + phraseCorbeille + " " + phraseSysteme)
    }

    func testSansElementSystemePasDAppelAuFinder() throws {
        let app = try paquet()
        try dossier("Library/Caches/com.exemple.app", sous: compte)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertTrue(l.appels.isEmpty)
        XCTAssertFalse(b.elementsSystemeDeplaces)
        XCTAssertEqual(b.message, "L'application et 1 élément ont été déplacés dans la Corbeille. " + phraseCorbeille)
    }

    func testAppNonPossedeeVaDansLeLot() throws {
        let app = try paquet(possede: false)
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [cache.path])
        XCTAssertEqual(l.appels.map { $0.map(\.path) }, [[app.url.path]])
        XCTAssertTrue(b.complete)
        XCTAssertTrue(b.elementsSystemeDeplaces)
        XCTAssertEqual(b.deplaces, 2)
    }

    // MARK: - Ordre (Ruling 11)

    private let raisonAppRestee = "non tentée : l'application est restée"

    func testAppNonPossedeeMotDePasseAnnuleAucuneTraceDuCompteTouchee() throws {
        let app = try paquet(possede: false)
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let prefs = try fichier("Library/Preferences/com.exemple.app.plist", sous: compte)
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice(.failure(.annule))
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertTrue(c.jetes.isEmpty, "une trace du compte a ete touchee alors que l'app est restee")
        XCTAssertEqual(l.appels.count, 1)
        XCTAssertEqual(Set(l.appels[0].map(\.path)), [app.url.path, support.path])
        XCTAssertEqual(b.deplaces, 0)
        let attendus = [ElementBilan(chemin: app.url.path, raison: "annulé"),
                        ElementBilan(chemin: support.path, raison: "annulé"),
                        ElementBilan(chemin: cache.path, raison: raisonAppRestee),
                        ElementBilan(chemin: prefs.path, raison: raisonAppRestee)]
        XCTAssertEqual(b.echecs.sorted { $0.chemin < $1.chemin }, attendus.sorted { $0.chemin < $1.chemin })
    }

    func testAppNonPossedeeDeplaceeLesTracesDuCompteSuivent() throws {
        let app = try paquet(possede: false)
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        // Le lot echoue pour la trace systeme mais l'app est bien partie.
        let c = CorbeilleFactice(), l = LotFactice(.failure(.echec("erreur Finder")), deplaces: [app.url.path])
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [cache.path])
        XCTAssertEqual(b.deplaces, 2)
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: support.path, raison: "erreur Finder")])
    }

    func testAppPossedeeEchecDeLaCorbeilleAucuneTraceNiLotSysteme() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice(echouePour: [app.url.path]), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path])
        XCTAssertTrue(l.appels.isEmpty, "le Finder a ete appele alors que l'app est restee")
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: app.url.path, raison: "refus simulé"),
                                  ElementBilan(chemin: cache.path, raison: raisonAppRestee),
                                  ElementBilan(chemin: support.path, raison: raisonAppRestee)])
        XCTAssertEqual(b.deplaces, 0)
        XCTAssertFalse(b.elementsSystemeDeplaces)
    }

    func testAppPossedeeChangeeAucuneTraceNiLotSysteme() throws {
        let app = try paquet()
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let ts = traces(app)
        try FileManager.default.removeItem(at: app.url)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: ts))
        XCTAssertTrue(c.jetes.isEmpty)
        XCTAssertTrue(l.appels.isEmpty)
        XCTAssertEqual(b.echecs.last, ElementBilan(chemin: support.path, raison: raisonAppRestee))
    }

    // MARK: - Reverification

    func testTraceRemplaceeParUnLienEchoueAChange() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let ts = traces(app)
        // Entre la recherche et l'action : le dossier devient un lien.
        try FileManager.default.removeItem(at: cache)
        let ailleurs = try dossier("ailleurs", sous: base)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: ailleurs)

        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: ts))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path])
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: cache.path, raison: "a changé depuis la recherche")])
        XCTAssertFalse(b.complete)
        XCTAssertEqual(b.message, "1 élément déplacé, 1 échec. " + phraseCorbeille)
    }

    func testTraceDisparueOuDeplaceeHorsEmplacementEchoue() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let prefs = try fichier("Library/Preferences/com.exemple.app.plist", sous: compte)
        let ts = traces(app)
        try FileManager.default.removeItem(at: cache)
        // Meme trace, mais pretendue systeme : la portee ne correspond plus.
        let t = try XCTUnwrap(ts.first { $0.url.path == prefs.path })
        let fausse = Trace(id: t.id, url: t.url, emplacement: t.emplacement, portee: .systeme,
                           confiance: t.confiance, estService: false, estLien: false, estDossier: false)
        let horsEmplacement = Trace(id: "x", url: base.appendingPathComponent("Applications/x"),
                                    emplacement: "Library/Caches", portee: .compte, confiance: .sure,
                                    estService: false, estLien: false, estDossier: false)
        try fichier("Applications/x", sous: base)

        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: ts.filter { $0.url.path == cache.path }
                                                           + [fausse, horsEmplacement]))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path])
        XCTAssertTrue(l.appels.isEmpty)
        XCTAssertEqual(Set(b.echecs.map(\.chemin)), [cache.path, prefs.path, horsEmplacement.url.path])
        XCTAssertTrue(b.echecs.allSatisfy { $0.raison == "a changé depuis la recherche" })
    }

    func testAppDontLIdentifiantAChangeEchoue() throws {
        let app = try paquet(identifiant: "com.autre.app")
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: []))
        XCTAssertTrue(c.jetes.isEmpty)
        XCTAssertTrue(l.appels.isEmpty)
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: app.url.path, raison: "a changé depuis la recherche")])
        XCTAssertEqual(b.message, "0 élément déplacé, 1 échec. " + phraseCorbeille)
    }

    func testAppRemplaceeParUnLienEchoue() throws {
        let app = try paquet()
        let vraie = base.appendingPathComponent("Vraie.app")
        try FileManager.default.moveItem(at: app.url, to: vraie)
        try FileManager.default.createSymbolicLink(at: app.url, withDestinationURL: vraie)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: []))
        XCTAssertTrue(c.jetes.isEmpty)
        XCTAssertEqual(b.echecs.map(\.chemin), [app.url.path])
    }

    func testAppAbsenteOuPasUnPaquetEchoue() throws {
        let absente = ApplicationInstallee(id: "a", url: base.appendingPathComponent("Absente.app"), nom: "A",
                                           identifiant: nil, version: nil, teamID: nil,
                                           appartientAUtilisateur: true)
        let dossierSimple = try dossier("Applications/Dossier", sous: base)
        let pasApp = ApplicationInstallee(id: "d", url: dossierSimple, nom: "D", identifiant: nil,
                                          version: nil, teamID: nil, appartientAUtilisateur: true)
        for app in [absente, pasApp] {
            let c = CorbeilleFactice(), l = LotFactice()
            let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: []))
            XCTAssertTrue(c.jetes.isEmpty)
            XCTAssertEqual(b.echecs.map(\.chemin), [app.url.path])
        }
    }

    // MARK: - Lot Finder

    func testLotAutorisationRefuseeCompteDeplaceSystemeEnEchec() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice(.failure(.autorisationRefusee))
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path, cache.path])
        XCTAssertEqual(b.deplaces, 2)
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: support.path,
                                               raison: "autorisation de piloter le Finder refusée")])
        XCTAssertFalse(b.complete)
        XCTAssertFalse(b.elementsSystemeDeplaces)
        XCTAssertEqual(b.message, "2 éléments déplacés, 1 échec. " + phraseCorbeille)
    }

    func testLotAnnuleEtEchecPortentLeurRaison() throws {
        let app = try paquet()
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        for (resultat, raison) in [(EchecLot.annule, "annulé"), (.echec("délai dépassé"), "délai dépassé")] {
            let c = CorbeilleFactice(), l = LotFactice(.failure(resultat))
            let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
            XCTAssertEqual(b.echecs, [ElementBilan(chemin: support.path, raison: raison)])
        }
    }

    // Ruling 7 : un echec du lot peut etre partiel ; le sort de chaque
    // element est relu sur le disque.
    func testLotEnEchecMaisUnElementPartiCompteDeplace() throws {
        let app = try paquet()
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let logs = try dossier("Library/Logs/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice()
        let l = LotFactice(.failure(.echec("erreur Finder")), deplaces: [support.path])
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(b.deplaces, 2)
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: logs.path, raison: "erreur Finder")])
        XCTAssertTrue(b.elementsSystemeDeplaces)
        XCTAssertEqual(b.message, "2 éléments déplacés, 1 échec. " + phraseCorbeille + " " + phraseSysteme)
    }

    func testLotEnSuccesMaisElementToujoursPresentEchoue() throws {
        let app = try paquet()
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let logs = try dossier("Library/Logs/com.exemple.app", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice(.success(()), deplaces: [support.path])
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: logs.path, raison: "toujours présent")])
        XCTAssertFalse(b.complete)
    }

    // Ruling 6 : un lien systeme n'entre jamais dans le lot Finder.
    func testLienSystemeExcluDuLot() throws {
        let app = try paquet()
        let support = try dossier("Library/Application Support/com.exemple.app", sous: systeme)
        let cible = try dossier("cible", sous: base)
        let lien = systeme.appendingPathComponent("Library/Caches/com.exemple.app")
        try FileManager.default.createDirectory(at: lien.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: cible)
        let ts = traces(app)
        XCTAssertTrue(try XCTUnwrap(ts.first { $0.url.path == lien.path }).estLien)

        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: ts))
        XCTAssertEqual(l.appels.map { $0.map(\.path) }, [[support.path]])
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: lien.path,
                                               raison: "lien système non déplacé — à retirer à la main")])
        XCTAssertEqual(b.deplaces, 2)
    }

    func testLienDuCompteVaALaCorbeille() throws {
        let app = try paquet()
        let cible = try dossier("cible", sous: base)
        let lien = compte.appendingPathComponent("Library/Caches/com.exemple.app")
        try FileManager.default.createDirectory(at: lien.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: cible)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path, lien.path])
        XCTAssertTrue(b.complete)
    }

    // MARK: - Services

    func testPlistDeServiceSystemeDeplaceConseilleLeRedemarrage() throws {
        let app = try paquet()
        try fichier("Library/LaunchDaemons/com.exemple.app.helper.plist", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertTrue(b.redemarrageConseille)
        XCTAssertEqual(b.message,
                       "L'application et 1 élément ont été déplacés dans la Corbeille. "
                       + phraseRedemarrage + " " + phraseCorbeille + " " + phraseSysteme)
    }

    func testPlistDeServiceNonDeplacePasDeRedemarrage() throws {
        let app = try paquet()
        try fichier("Library/LaunchDaemons/com.exemple.app.helper.plist", sous: systeme)
        let c = CorbeilleFactice(), l = LotFactice(.failure(.annule))
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertFalse(b.redemarrageConseille)
        XCTAssertFalse(b.message.contains("Redémarrez"))
    }

    func testPlistDeServiceDuCompteDeplaceConseilleLeRedemarrage() throws {
        let app = try paquet()
        try fichier("Library/LaunchAgents/com.exemple.app.agent.plist", sous: compte)
        let c = CorbeilleFactice(), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertTrue(b.redemarrageConseille)
        XCTAssertFalse(b.elementsSystemeDeplaces)
    }

    // MARK: - Echecs du compte

    func testEchecDeLaCorbeilleNArretePasLesSuivants() throws {
        let app = try paquet()
        let cache = try dossier("Library/Caches/com.exemple.app", sous: compte)
        let prefs = try fichier("Library/Preferences/com.exemple.app.plist", sous: compte)
        let c = CorbeilleFactice(echouePour: [cache.path]), l = LotFactice()
        let b = try bilan(desinstalleur(c, l).desinstaller(app, traces: traces(app)))
        XCTAssertEqual(c.jetes.map(\.path), [app.url.path, cache.path, prefs.path])
        XCTAssertEqual(b.echecs, [ElementBilan(chemin: cache.path, raison: "refus simulé")])
        XCTAssertEqual(b.deplaces, 2)
    }

    // MARK: - Message

    func testMessageAccordeEnNombre() {
        func m(_ d: Int, _ e: Int) -> String {
            BilanDesinstallation(deplaces: d,
                                 echecs: Array(repeating: ElementBilan(chemin: "/x", raison: "r"), count: e),
                                 redemarrageConseille: false, elementsSystemeDeplaces: false).message
        }
        XCTAssertEqual(m(1, 0), "L'application a été déplacée dans la Corbeille. " + phraseCorbeille)
        XCTAssertEqual(m(2, 0), "L'application et 1 élément ont été déplacés dans la Corbeille. " + phraseCorbeille)
        XCTAssertEqual(m(3, 0), "L'application et 2 éléments ont été déplacés dans la Corbeille. " + phraseCorbeille)
        XCTAssertEqual(m(0, 1), "0 élément déplacé, 1 échec. " + phraseCorbeille)
        XCTAssertEqual(m(1, 2), "1 élément déplacé, 2 échecs. " + phraseCorbeille)
        XCTAssertEqual(m(3, 1), "3 éléments déplacés, 1 échec. " + phraseCorbeille)
    }
}

extension DesinstalleurTests {
    func testExisteReelSansSuivreLesLiens() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("existe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let lienCasse = tmp.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(atPath: lienCasse.path, withDestinationPath: "/nulle/part")
        XCTAssertTrue(Desinstalleur.existeReel(tmp))
        XCTAssertTrue(Desinstalleur.existeReel(lienCasse), "un lien casse existe encore")
        XCTAssertFalse(Desinstalleur.existeReel(tmp.appendingPathComponent("absent")))
    }
}
