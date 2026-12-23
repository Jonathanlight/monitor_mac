import XCTest
@testable import MonitorApp

final class InventaireApplicationsTests: XCTestCase {
    private var racine: URL!

    override func setUpWithError() throws {
        // Dossier unique par test : Bundle(url:) met les bundles en cache par chemin.
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("inventaire-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: racine)
    }

    @discardableResult
    private func creerApp(_ chemin: String, plist: [String: Any]?) throws -> URL {
        let app = racine.appendingPathComponent(chemin)
        let contenu = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contenu, withIntermediateDirectories: true)
        if let plist {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contenu.appendingPathComponent("Info.plist"))
        }
        return app
    }

    private func inventaire(propre: String? = nil,
                            team: @escaping @Sendable (URL) -> String? = { _ in nil }) -> InventaireApplications {
        InventaireApplications(racines: [racine], identifiantPropre: propre,
                               lireTeamID: team, proprietaire: { _ in 501 })
    }

    func testAppTrouveeAvecNomIdentifiantVersion() throws {
        let app = try creerApp("Foo.app", plist: [
            "CFBundleDisplayName": "Foo Pro", "CFBundleName": "Foo",
            "CFBundleIdentifier": "com.exemple.foo", "CFBundleShortVersionString": "1.2.3"])
        let liste = inventaire().lister()
        XCTAssertEqual(liste.count, 1)
        XCTAssertEqual(liste[0].nom, "Foo Pro")
        XCTAssertEqual(liste[0].identifiant, "com.exemple.foo")
        XCTAssertEqual(liste[0].version, "1.2.3")
        XCTAssertEqual(liste[0].id, CheminsEspaceDisque.normalise(app))
    }

    func testNomRepliSurBundleNamePuisNomDeFichier() throws {
        try creerApp("A.app", plist: ["CFBundleName": "Alpha", "CFBundleIdentifier": "x.a"])
        try creerApp("Beta.app", plist: ["CFBundleIdentifier": "x.b"])
        let noms = inventaire().lister().map(\.nom)
        XCTAssertEqual(noms, ["Alpha", "Beta"])
    }

    func testSousDossierUtilitiesTrouve() throws {
        try creerApp("Utilities/X.app", plist: ["CFBundleIdentifier": "x.util"])
        XCTAssertEqual(inventaire().lister().map(\.identifiant), ["x.util"])
    }

    func testAppImbriqueeDansAppNonListee() throws {
        try creerApp("Y.app", plist: ["CFBundleIdentifier": "x.y"])
        try creerApp("Y.app/Contents/Z.app", plist: ["CFBundleIdentifier": "x.z"])
        XCTAssertEqual(inventaire().lister().map(\.identifiant), ["x.y"])
    }

    func testDeuxiemeNiveauDeDossierNonParcouru() throws {
        try creerApp("D1/D2/Deep.app", plist: ["CFBundleIdentifier": "x.deep"])
        XCTAssertTrue(inventaire().lister().isEmpty)
    }

    func testAppleExclue() throws {
        try creerApp("Safari.app", plist: ["CFBundleIdentifier": "com.apple.Safari"])
        try creerApp("Autre.app", plist: ["CFBundleIdentifier": "com.exemple.autre"])
        XCTAssertEqual(inventaire().lister().map(\.identifiant), ["com.exemple.autre"])
    }

    func testAppleExclueSansEgardALaCasse() throws {
        try creerApp("A.app", plist: ["CFBundleIdentifier": "Com.Apple.foo"])
        try creerApp("B.app", plist: ["CFBundleIdentifier": "com.apple"])
        try creerApp("C.app", plist: ["CFBundleIdentifier": "COM.APPLE"])
        try creerApp("D.app", plist: ["CFBundleIdentifier": "com.applesauce.d"])
        XCTAssertEqual(inventaire().lister().map(\.identifiant), ["com.applesauce.d"])
    }

    func testIdentifiantPropreExclu() throws {
        try creerApp("Moi.app", plist: ["CFBundleIdentifier": "com.exemple.moi"])
        try creerApp("Autre.app", plist: ["CFBundleIdentifier": "com.exemple.autre"])
        XCTAssertEqual(inventaire(propre: "com.exemple.moi").lister().map(\.identifiant),
                       ["com.exemple.autre"])
    }

    func testSansIdentifiantGardeeAvecNil() throws {
        try creerApp("Nu.app", plist: ["CFBundleName": "Nu"])
        let liste = inventaire().lister()
        XCTAssertEqual(liste.count, 1)
        XCTAssertNil(liste[0].identifiant)
    }

    func testTeamIDInjecteRepris() throws {
        try creerApp("T.app", plist: ["CFBundleIdentifier": "x.t"])
        let liste = inventaire(team: { _ in "ABCDE12345" }).lister()
        XCTAssertEqual(liste.first?.teamID, "ABCDE12345")
    }

    func testRacineAbsenteIgnoree() {
        let inv = InventaireApplications(racines: [racine.appendingPathComponent("absent")],
                                         identifiantPropre: nil,
                                         lireTeamID: { _ in nil }, proprietaire: { _ in nil })
        XCTAssertTrue(inv.lister().isEmpty)
    }

    func testProprietaireInjecte() throws {
        try creerApp("P.app", plist: ["CFBundleIdentifier": "x.p"])
        let moi = InventaireApplications(racines: [racine], identifiantPropre: nil,
                                         lireTeamID: { _ in nil }, proprietaire: { _ in getuid() })
        let autre = InventaireApplications(racines: [racine], identifiantPropre: nil,
                                           lireTeamID: { _ in nil }, proprietaire: { _ in getuid() &+ 1 })
        XCTAssertTrue(moi.lister()[0].appartientAUtilisateur)
        XCTAssertFalse(autre.lister()[0].appartientAUtilisateur)
    }

    /// L'inventaire ne lit jamais la signature (trop lente pour toutes les
    /// apps) : c'est le modele qui la verifie au choix d'une app.
    func testInventaireNePosePasLaSignature() throws {
        try creerApp("S.app", plist: ["CFBundleIdentifier": "x.s.app"])
        let liste = inventaire().lister()
        XCTAssertEqual(liste.count, 1)
        XCTAssertFalse(liste[0].signatureVerifiee)
        XCTAssertTrue(liste[0].avecSignature(true).signatureVerifiee)
        XCTAssertEqual(liste[0].avecSignature(true).id, liste[0].id)
    }

    /// Signature ad hoc (`codesign -s -`, sans trousseau) : jamais verifiee,
    /// meme quand l'identifiant de signature egale celui du bundle.
    func testSignatureAdHocNonVerifiee() throws {
        let app = try creerApp("AdHoc.app", plist: [
            "CFBundleIdentifier": "com.exemple.adhoc", "CFBundleExecutable": "AdHoc",
            "CFBundlePackageType": "APPL"])
        let macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                         to: macos.appendingPathComponent("AdHoc"))
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", "--identifier", "com.exemple.adhoc", app.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        do { try codesign.run() } catch { throw XCTSkip("codesign indisponible : \(error)") }
        codesign.waitUntilExit()
        guard codesign.terminationStatus == 0 else {
            throw XCTSkip("codesign -s - a echoue (\(codesign.terminationStatus))")
        }
        // Le paquet est bien signe (ad hoc) avec cet identifiant...
        var statique: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(app as CFURL, [], &statique), errSecSuccess)
        var infos: CFDictionary?
        XCTAssertEqual(SecCodeCopySigningInformation(statique!, SecCSFlags(rawValue: kSecCSSigningInformation),
                                                     &infos), errSecSuccess)
        XCTAssertEqual((infos as? [String: Any])?[kSecCodeInfoIdentifier as String] as? String, "com.exemple.adhoc")
        // ...et pourtant refuse.
        XCTAssertFalse(InventaireApplications.signatureVerifieeReelle(app, "com.exemple.adhoc"))
    }

    func testImplementationsReellesSurFauxAppNeCrashentPas() throws {
        let app = try creerApp("R.app", plist: ["CFBundleIdentifier": "x.r"])
        XCTAssertNil(InventaireApplications.teamIDReel(app))
        // Paquet non signe : signature non verifiee.
        XCTAssertFalse(InventaireApplications.signatureVerifieeReelle(app, "x.r"))
        XCTAssertFalse(InventaireApplications.signatureVerifieeReelle(app, nil))
        XCTAssertEqual(InventaireApplications.proprietaireReel(app), getuid())
    }

    func testAppLieeSymboliquementIgnoree() throws {
        let ailleurs = FileManager.default.temporaryDirectory
            .appendingPathComponent("cible-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: ailleurs) }
        let contenu = ailleurs.appendingPathComponent("Reelle.app/Contents")
        try FileManager.default.createDirectory(at: contenu, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "x.lien"], format: .xml, options: 0)
        try data.write(to: contenu.appendingPathComponent("Info.plist"))
        try FileManager.default.createSymbolicLink(
            at: racine.appendingPathComponent("Lien.app"),
            withDestinationURL: ailleurs.appendingPathComponent("Reelle.app"))
        XCTAssertTrue(inventaire().lister().isEmpty)
    }

    func testDeuxCopiesMemeIdentifiantDansDeuxRacinesToutesDeuxListees() throws {
        try creerApp("racine1/Dup.app", plist: ["CFBundleIdentifier": "x.dup"])
        try creerApp("racine2/Dup.app", plist: ["CFBundleIdentifier": "x.dup"])
        let inv = InventaireApplications(
            racines: [racine.appendingPathComponent("racine1"), racine.appendingPathComponent("racine2")],
            identifiantPropre: nil, lireTeamID: { _ in nil }, proprietaire: { _ in nil })
        XCTAssertEqual(inv.lister().count, 2)
    }

    func testIdentifiantVideTraiteCommeNil() throws {
        try creerApp("V.app", plist: ["CFBundleIdentifier": ""])
        XCTAssertNil(inventaire().lister()[0].identifiant)
    }
}
