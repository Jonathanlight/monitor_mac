import XCTest
@testable import MonitorApp

final class PresentationEspaceDisqueTests: XCTestCase {

    private let go: Int64 = 1_000_000_000

    private func emplacement(_ id: String, action: ActionNettoyage = .supprimerContenu,
                             risque: Risque = .sur, partiel: Bool = false,
                             explication: String = "Explication.") -> Emplacement {
        Emplacement(id: id, libelle: "Libelle \(id)", explication: explication,
                    racines: [URL(fileURLWithPath: "/tmp/\(id)")], exclusions: [],
                    action: action, risque: risque, aBlanc: nil, partiel: partiel, outilRequis: nil)
    }

    private func ligne(_ e: Emplacement, occupe: MesureOccupe?, recuperable: Int64? = nil,
                       enCours: Bool = false, message: String? = nil,
                       statut: StatutNettoyage? = nil) -> EspaceDisqueModele.Ligne {
        EspaceDisqueModele.Ligne(emplacement: e, occupe: occupe, recuperable: recuperable,
                                 actionEnCours: enCours, message: message, statut: statut)
    }

    private func presenter(_ lignes: [EspaceDisqueModele.Ligne],
                           volume: EspaceVolume? = EspaceVolume(libre: 200 * 1_000_000_000,
                                                                total: 500 * 1_000_000_000),
                           note: String? = nil, mesureLe: Date? = nil,
                           nettoyable: Set<String>? = nil) -> PresentationEspaceDisque {
        PresentationEspaceDisque(lignes: lignes, volume: volume, noteVolume: note, mesureLe: mesureLe,
                                 peutNettoyer: { id in nettoyable?.contains(id) ?? true })
    }

    // MARK: - Volume et age

    func testEnteteVolume() {
        let p = presenter([], note: "Une note")
        XCTAssertFalse(p.volume.inconnu)
        XCTAssertEqual(p.volume.libre, EspaceDisqueModele.formater(200 * go))
        XCTAssertEqual(p.volume.total, EspaceDisqueModele.formater(500 * go))
        XCTAssertEqual(p.volume.occupe, EspaceDisqueModele.formater(300 * go))
        XCTAssertEqual(p.volume.fraction ?? -1, 0.6, accuracy: 1e-9)
        XCTAssertEqual(p.volume.note, "Une note")
        XCTAssertFalse(p.volume.nom.isEmpty)
    }

    func testVolumeInconnu() {
        XCTAssertTrue(presenter([], volume: nil).volume.inconnu)
        XCTAssertNil(presenter([], volume: nil).volume.fraction)
        let zero = presenter([], volume: EspaceVolume(libre: 0, total: 0))
        XCTAssertTrue(zero.volume.inconnu)
        XCTAssertNil(zero.volume.fraction)
    }

    /// Heure absolue (ruling E10) : un age relatif se figerait entre deux
    /// publications du modele, ou demanderait une horloge.
    func testHeureMesure() {
        XCTAssertNil(presenter([]).heureMesure)
        XCTAssertEqual(presenter([], mesureLe: heure(14, 32)).heureMesure, "mesuré à 14 h 32")
        XCTAssertEqual(presenter([], mesureLe: heure(9, 5)).heureMesure, "mesuré à 09 h 05")
        XCTAssertEqual(presenter([], mesureLe: heure(0, 0)).heureMesure, "mesuré à 00 h 00")
        XCTAssertEqual(presenter([], mesureLe: heure(23, 59)).heureMesure, "mesuré à 23 h 59")
    }

    /// Une heure du jour dans le fuseau courant, celui de l'affichage.
    private func heure(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: h, minute: m, second: 41))!
    }

    // MARK: - Recuperable

    func testRecuperableExactSommeContenuEtOutil() {
        let docker = emplacement("docker", action: .outil(.dockerPrune))
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(docker, occupe: .octets(20 * go), recuperable: 4 * go),
        ])
        XCTAssertEqual(p.recuperable, .exact(EspaceDisqueModele.formater(14 * go)))
    }

    func testRecuperableAuMoinsSiEntreePartielle() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("part", partiel: true), occupe: .octets(5 * go)),
        ])
        XCTAssertEqual(p.recuperable, .auMoins(EspaceDisqueModele.formater(10 * go)))
    }

    func testRecuperableAuMoinsSiOutilSansMesureABlanc() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("outil", action: .outil(.dockerPrune)), occupe: .octets(3 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
        ])
        XCTAssertEqual(p.recuperable, .auMoins(EspaceDisqueModele.formater(10 * go)))
    }

    func testRecuperableEnMesure() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("encore"), occupe: nil),
        ])
        XCTAssertEqual(p.recuperable, .enMesure)
    }

    func testRecuperableIgnoreMailEtAfficher() {
        let p = presenter([
            ligne(emplacement("mail", risque: .lectureSeule), occupe: .octets(30 * go)),
            ligne(emplacement("voir", action: .afficherDansFinder), occupe: nil),
            ligne(emplacement("cache"), occupe: .octets(2 * go)),
        ])
        XCTAssertEqual(p.recuperable, .exact(EspaceDisqueModele.formater(2 * go)))
    }

    func testRecuperableAucun() {
        XCTAssertEqual(presenter([]).recuperable, .aucun)
        XCTAssertEqual(presenter([
            ligne(emplacement("mail", risque: .lectureSeule), occupe: .octets(30 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
            ligne(emplacement("vide"), occupe: .absent),
        ]).recuperable, .aucun)
    }

    // MARK: - Lignes

    func testTextesDeTaille() {
        let p = presenter([
            ligne(emplacement("a"), occupe: nil),
            ligne(emplacement("b"), occupe: .octets(2 * go)),
            ligne(emplacement("c"), occupe: .absent),
            ligne(emplacement("d"), occupe: .accesRefuse),
            ligne(emplacement("e"), occupe: .illisible),
        ])
        XCTAssertEqual(p.lignes.map(\.taille), [
            .enMesure, .octets(EspaceDisqueModele.formater(2 * go)), .absent, .refuse, .illisible,
        ])
        XCTAssertEqual(p.lignes.map(\.id), ["a", "b", "c", "d", "e"])
    }

    func testTextesFixesDeTaille() {
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.absent.texte, "Plus rien à cet emplacement")
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.refuse.texte, "Accès refusé par macOS")
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.illisible.texte, "Taille inconnue")
        XCTAssertNil(PresentationEspaceDisque.TexteTaille.enMesure.texte)
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.octets("2 Go").texte, "2 Go")
    }

    func testRecuperablePartielEtRisque() {
        let p = presenter([
            ligne(emplacement("a", risque: .aVerifier, partiel: true),
                  occupe: .octets(2 * go), recuperable: go),
            ligne(emplacement("b", risque: .lectureSeule), occupe: .octets(go), recuperable: go / 2),
            ligne(emplacement("c"), occupe: .accesRefuse, recuperable: go),
            ligne(emplacement("d"), occupe: .octets(go)),
        ])
        XCTAssertEqual(p.lignes[0].recuperable, "récupérable : \(EspaceDisqueModele.formater(go))")
        XCTAssertTrue(p.lignes[0].partiel)
        XCTAssertEqual(p.lignes[0].risque, .aVerifier)
        XCTAssertEqual(p.lignes[1].risque, .lectureSeule)
        XCTAssertEqual(p.lignes[2].risque, .sur)
        // Pas de montant si l'occupe n'est pas mesure en octets.
        XCTAssertNil(p.lignes[2].recuperable)
        XCTAssertNil(p.lignes[3].recuperable)
        XCTAssertFalse(p.lignes[3].partiel)
    }

    func testColonneRecuperable() {
        let outil = ActionNettoyage.outil(.dockerPrune)
        let p = presenter([
            // Supprimer le contenu, mesure, non partiel : tout l'occupe partira.
            ligne(emplacement("contenu"), occupe: .octets(3 * go)),
            // Partiel : quantite inconnue.
            ligne(emplacement("partiel", partiel: true), occupe: .octets(2 * go)),
            // Outil mesure a blanc / sans mesure a blanc.
            ligne(emplacement("outil", action: outil), occupe: .octets(5 * go), recuperable: go),
            ligne(emplacement("outilMuet", action: outil), occupe: .octets(5 * go)),
            // Afficher et lecture seule ne liberent rien.
            ligne(emplacement("afficher", action: .afficherDansFinder, risque: .lectureSeule),
                  occupe: .octets(4 * go)),
            // Non mesure en octets.
            ligne(emplacement("refus"), occupe: .accesRefuse),
            ligne(emplacement("mesure"), occupe: nil),
        ])
        let colonne = Dictionary(uniqueKeysWithValues: p.lignes.map { ($0.id, $0.colonneRecuperable) })
        XCTAssertEqual(colonne["contenu"], EspaceDisqueModele.formater(3 * go))
        XCTAssertEqual(colonne["partiel"], .some(nil))
        XCTAssertEqual(colonne["outil"], EspaceDisqueModele.formater(go))
        XCTAssertEqual(colonne["outilMuet"], .some(nil))
        XCTAssertEqual(colonne["afficher"], .some(nil))
        XCTAssertEqual(colonne["refus"], .some(nil))
        XCTAssertEqual(colonne["mesure"], .some(nil))
        // La sous-ligne « récupérable : X » de A et B ne change pas : seul le
        // mesure a blanc l'alimente.
        XCTAssertNil(p.lignes.first { $0.id == "contenu" }?.recuperable)
        XCTAssertEqual(p.lignes.first { $0.id == "outil" }?.recuperable,
                       "récupérable : \(EspaceDisqueModele.formater(go))")
    }

    func testPourcentageDuVolume() {
        func pourcentage(libre: Int64, total: Int64) -> String? {
            presenter([], volume: EspaceVolume(libre: libre, total: total)).volume.pourcentage
        }
        XCTAssertEqual(pourcentage(libre: 45, total: 500), "91 %")
        // 0,29 × 100 = 28,999… en Double : pas 28 %.
        XCTAssertEqual(pourcentage(libre: 71, total: 100), "29 %")
        // Arrondi par defaut : 99,6 % ne s'ecrit pas 100 %.
        XCTAssertEqual(pourcentage(libre: 4, total: 1000), "99 %")
        XCTAssertEqual(pourcentage(libre: 0, total: 1000), "100 %")
        // Jamais 0 % pour une occupation non nulle.
        XCTAssertEqual(pourcentage(libre: 999, total: 1000), "< 1 %")
        XCTAssertEqual(pourcentage(libre: 1000, total: 1000), "0 %")
        XCTAssertNil(presenter([], volume: nil).volume.pourcentage)
    }

    func testMontantDuTotalRecuperable() {
        XCTAssertEqual(PresentationEspaceDisque.TotalRecuperable.exact("2 Go").montant, "2 Go")
        XCTAssertEqual(PresentationEspaceDisque.TotalRecuperable.auMoins("2 Go").montant, "au moins 2 Go")
        XCTAssertNil(PresentationEspaceDisque.TotalRecuperable.enMesure.montant)
        XCTAssertNil(PresentationEspaceDisque.TotalRecuperable.aucun.montant)
    }

    func testMessageEtStatutRepris() {
        let p = presenter([ligne(emplacement("a"), occupe: .octets(go), message: "ok",
                                 statut: .succesPartiel)])
        XCTAssertEqual(p.lignes[0].message, "ok")
        XCTAssertEqual(p.lignes[0].statut, .succesPartiel)
        XCTAssertEqual(p.lignes[0].libelle, "Libelle a")
        XCTAssertEqual(p.lignes[0].explication, "Explication.")
    }

    func testFractionBarre() {
        let p = presenter([
            ligne(emplacement("grand"), occupe: .octets(8 * go)),
            ligne(emplacement("moitie"), occupe: .octets(4 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
            ligne(emplacement("mesure"), occupe: nil),
            ligne(emplacement("absent"), occupe: .absent),
        ])
        XCTAssertEqual(p.lignes[0].fractionBarre, 1)
        XCTAssertEqual(p.lignes[1].fractionBarre ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertNil(p.lignes[2].fractionBarre)
        XCTAssertNil(p.lignes[3].fractionBarre)
        XCTAssertNil(p.lignes[4].fractionBarre)
    }

    func testFractionBarreNilSiToutEstVide() {
        let p = presenter([ligne(emplacement("a"), occupe: .octets(0))])
        XCTAssertNil(p.lignes[0].fractionBarre)
    }

    func testActionsDansLOrdreDePriorite() {
        let finder = emplacement("finder", action: .afficherDansFinder)
        let p = presenter([
            ligne(finder, occupe: .accesRefuse),
            ligne(emplacement("refus"), occupe: .accesRefuse, enCours: true),
            ligne(emplacement("absent"), occupe: .absent, enCours: true),
            ligne(emplacement("encours"), occupe: .octets(go), enCours: true),
            ligne(emplacement("actif"), occupe: .octets(go)),
            ligne(emplacement("inactif"), occupe: .octets(go)),
            ligne(emplacement("mesure"), occupe: nil),
        ], nettoyable: ["actif"])
        XCTAssertEqual(p.lignes.map(\.action), [
            .afficher, .reglages, .aucune, .enCours,
            .nettoyer(actif: true), .nettoyer(actif: false), .nettoyer(actif: false),
        ])
    }

    // MARK: - Confirmation

    func testMessageConfirmationSupprimerContenu() {
        let p = presenter([
            ligne(emplacement("a"), occupe: .octets(2 * go)),
            ligne(emplacement("b"), occupe: nil),
        ])
        XCTAssertEqual(p.lignes[0].messageConfirmation,
                       "Explication. Espace libéré : \(EspaceDisqueModele.formater(2 * go)).")
        XCTAssertEqual(p.lignes[1].messageConfirmation, "Explication.")
    }

    func testMessageConfirmationOutilRecuperable() {
        let outil = ActionNettoyage.outil(.dockerPrune)
        let p = presenter([
            ligne(emplacement("a", action: outil), occupe: .octets(go), recuperable: 4 * go),
            ligne(emplacement("b", action: outil, partiel: true), occupe: .octets(go), recuperable: 4 * go),
            ligne(emplacement("c", action: outil, partiel: true), occupe: .octets(go)),
            ligne(emplacement("d", action: outil), occupe: .octets(go)),
        ])
        let m = EspaceDisqueModele.formater(4 * go)
        XCTAssertEqual(p.lignes[0].messageConfirmation, "Explication. Récupérable : \(m).")
        XCTAssertEqual(p.lignes[1].messageConfirmation, "Explication. Récupérable : une partie de \(m).")
        XCTAssertEqual(p.lignes[2].messageConfirmation, "Explication. Une partie seulement sera récupérée.")
        XCTAssertEqual(p.lignes[3].messageConfirmation, "Explication.")
    }
}
