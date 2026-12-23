import XCTest
@testable import MonitorApp

@MainActor
final class PresentationExplorateurTests: XCTestCase {
    private var racine: URL!
    private var corbeille: CorbeilleFactice!

    override func setUp() async throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresentationExplorateurTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        corbeille = CorbeilleFactice()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: racine)
    }

    // MARK: - Aides

    private func noeud(_ nom: String, _ taille: Int64, genre: GenreNoeud = .dossier, etat: EtatNoeud = .complet,
                       minimum: Bool = false, enfants: [Noeud] = []) -> Noeud {
        Noeud(id: "/r/\(nom)", url: URL(fileURLWithPath: "/r/\(nom)"), nom: nom, genre: genre,
              taille: taille, etat: etat, minimum: minimum || etat != .complet, enfants: enfants)
    }

    private func presentation(enfants: [Noeud], phase: ExplorateurModele.Phase = .termine,
                              chemin: [String] = [], messages: [String: String] = [:],
                              selection: String? = nil,
                              nodeModules: [DossierNodeModules] = [],
                              messageNodeModules: String? = nil,
                              action: (Noeud) -> ActionPermise = { _ in .corbeille }) -> PresentationExplorateur {
        let racine = Noeud(id: "/r", url: URL(fileURLWithPath: "/r"), nom: "r", genre: .dossier,
                           taille: enfants.reduce(0) { $0 + $1.taille }, etat: .complet,
                           minimum: false, enfants: enfants)
        return PresentationExplorateur(phase: phase, racine: racine, chemin: chemin, messages: messages,
                                       nodeModules: nodeModules, messageNodeModules: messageNodeModules,
                                       selection: selection, action: action,
                                       reconnaissance: { _ in nil })
    }

    private func nm(_ chemin: String, _ taille: Int64, complet: Bool = true) -> DossierNodeModules {
        DossierNodeModules(id: "/r/\(chemin)/node_modules", url: URL(fileURLWithPath: "/r/\(chemin)/node_modules"),
                           taille: taille, complet: complet)
    }

    // MARK: - Lignes

    func testEnfantEnMesureSansBarreEtPlusGrosMesureAUn() {
        let gros = noeud("gros", 4_000_000), moyen = noeud("moyen", 1_000_000)
        let enMesure = noeud("encours", 9_000_000, etat: .enCours)
        let p = presentation(enfants: [enMesure, gros, moyen])
        let par = Dictionary(uniqueKeysWithValues: p.lignes.map { ($0.nom, $0) })
        XCTAssertEqual(par["encours"]?.taille, "Mesure en cours…")
        XCTAssertNil(par["encours"]?.fractionBarre)
        XCTAssertEqual(par["encours"]?.natureTaille, .enMesure)
        XCTAssertEqual(par["gros"]?.natureTaille, .octets)
        XCTAssertEqual(par["gros"]?.fractionBarre, 1.0)
        XCTAssertEqual(par["moyen"]?.fractionBarre ?? 0, 0.25, accuracy: 1e-9)
    }

    func testEnfantAMinimumAffichePlusDeEtIncomplet() {
        let partiel = noeud("partiel", 2_000_000, etat: .incomplet,
                            enfants: [noeud("x", 2_000_000, genre: .fichier)])
        let l = presentation(enfants: [partiel]).lignes[0]
        XCTAssertEqual(l.taille, "≥ " + AffichageTaille.texte(octets: 2_000_000))
        XCTAssertTrue(l.incomplet)
        XCTAssertEqual(l.fractionBarre, 1.0)
        XCTAssertEqual(l.natureTaille, .octets)
    }

    func testEtatsSansBarreNiMesure() {
        let nonMesure = noeud("nm", 0, etat: .incomplet)
        let refuse = noeud("refus", 0, etat: .accesRefuse)
        let illisible = noeud("illisible", 0, etat: .illisible)
        let nuage = noeud("nuage", 0, genre: .nuage)
        let ok = noeud("ok", 100)
        let par = Dictionary(uniqueKeysWithValues: presentation(enfants: [ok, nonMesure, refuse, illisible, nuage])
            .lignes.map { ($0.nom, $0) })
        XCTAssertEqual(par["nm"]?.taille, "Non mesuré")
        XCTAssertEqual(par["nm"]?.incomplet, false)
        XCTAssertEqual(par["refus"]?.taille, "Accès refusé par macOS")
        XCTAssertEqual(par["illisible"]?.taille, "Taille inconnue")
        XCTAssertEqual(par["nuage"]?.taille, "Stockage en ligne — non analysé")
        for nom in ["nm", "refus", "illisible", "nuage"] { XCTAssertNil(par[nom]?.fractionBarre, nom) }
        XCTAssertEqual(par["ok"]?.fractionBarre, 1.0)
        XCTAssertEqual(par["ok"]?.natureTaille, .octets)
        XCTAssertEqual(par["refus"]?.natureTaille, .refusee)
        for nom in ["nm", "illisible", "nuage"] { XCTAssertEqual(par[nom]?.natureTaille, .sansMesure, nom) }
    }

    func testNavigableEtMessage() {
        let dossier = noeud("d", 10, enfants: [noeud("f", 10, genre: .fichier)])
        let fichier = noeud("f2", 5, genre: .fichier)
        let p = presentation(enfants: [dossier, fichier], messages: [dossier.id: "Mis à la Corbeille", "/r": "Message du dossier"])
        XCTAssertEqual(p.lignes[0].navigable, true)
        XCTAssertEqual(p.lignes[0].message, "Mis à la Corbeille")
        XCTAssertEqual(p.lignes[1].navigable, false)
        XCTAssertNil(p.lignes[1].message)
        XCTAssertEqual(p.messageDossier, "Message du dossier")
    }

    func testReconnaissanceReprise() {
        let racine = Noeud(id: "/r", url: URL(fileURLWithPath: "/r"), nom: "r", genre: .dossier, taille: 10,
                           etat: .complet, minimum: false, enfants: [noeud("n", 10)])
        let p = PresentationExplorateur(phase: .termine, racine: racine, chemin: [], messages: [:],
                                        nodeModules: [], messageNodeModules: nil, selection: nil,
                                        action: { _ in .corbeille },
                                        reconnaissance: { _ in Reconnaissance(etiquette: "Dépendances npm", explication: "Retéléchargées.") })
        XCTAssertEqual(p.lignes[0].reconnaissance, .init(titre: "Dépendances npm", explication: "Retéléchargées."))
    }

    // MARK: - Phase et fil d'Ariane

    func testPhases() {
        XCTAssertEqual(presentation(enfants: [], phase: .accueil).phase, .accueil)
        XCTAssertEqual(presentation(enfants: [], phase: .arrete).phase, .arretee)
        XCTAssertEqual(presentation(enfants: [], phase: .termine).phase, .terminee)
        XCTAssertEqual(presentation(enfants: [], phase: .enCours(termines: 3, total: 12, dossier: "Projets")).phase,
                       .enCours(avancement: "3/12 · Projets", fraction: 0.25))
        XCTAssertEqual(presentation(enfants: [], phase: .enCours(termines: 0, total: 0, dossier: "")).phase,
                       .enCours(avancement: "0/0 · ", fraction: nil))
    }

    func testFilAriane() {
        let sous = noeud("sous", 10, enfants: [noeud("f", 10, genre: .fichier)])
        let haut = noeud("haut", 10, enfants: [sous])
        let p = presentation(enfants: [haut], chemin: [haut.id, sous.id])
        XCTAssertEqual(p.filAriane.map(\.nom), ["~", "haut", "sous"])
        XCTAssertEqual(p.filAriane.map(\.courant), [false, false, true])
        XCTAssertEqual(p.filAriane.map(\.id), ["/r", haut.id, sous.id])
        XCTAssertEqual(presentation(enfants: [haut]).filAriane.map(\.courant), [true])
        XCTAssertEqual(presentation(enfants: [], phase: .accueil).filAriane.map(\.nom), ["~"])
    }

    // MARK: - Selection

    func testSelectionCorbeilleEtTitreExact() {
        let f = noeud("Film.mov", 2_000_000, genre: .fichier)
        let s = presentation(enfants: [f], selection: f.id).selection
        XCTAssertEqual(s?.nom, "Film.mov")
        XCTAssertEqual(s?.taille, AffichageTaille.texte(pour: f))
        XCTAssertEqual(s?.politique, .corbeille)
        XCTAssertEqual(s?.titreConfirmation,
                       "Mettre « Film.mov » (\(AffichageTaille.texte(pour: f))) à la Corbeille ?")
    }

    func testTitreConfirmationDUnNonMesure() {
        let f = noeud("Vide", 0, etat: .incomplet)
        let s = presentation(enfants: [f], selection: f.id).selection
        XCTAssertEqual(s?.titreConfirmation, "Mettre « Vide » (taille inconnue) à la Corbeille ?")
    }

    /// La taille de la selection porte sa nature, comme les lignes : un refus
    /// ou une mesure en cours ne s'affiche pas comme un chiffre.
    func testNatureTailleDeLaSelection() {
        let ok = noeud("ok", 100), refus = noeud("refus", 0, etat: .accesRefuse)
        let enCours = noeud("encours", 0, etat: .enCours), nuage = noeud("nuage", 0, genre: .nuage)
        let enfants = [ok, refus, enCours, nuage]
        XCTAssertEqual(presentation(enfants: enfants, selection: ok.id).selection?.natureTaille, .octets)
        XCTAssertEqual(presentation(enfants: enfants, selection: refus.id).selection?.natureTaille, .refusee)
        XCTAssertEqual(presentation(enfants: enfants, selection: enCours.id).selection?.natureTaille, .enMesure)
        XCTAssertEqual(presentation(enfants: enfants, selection: nuage.id).selection?.natureTaille, .sansMesure)
    }

    func testSelectionGereeParCatalogueEtSelectionAbsente() {
        let f = noeud("Caches", 10)
        XCTAssertEqual(presentation(enfants: [f], selection: f.id, action: { _ in .gereParCatalogue })
            .selection?.politique, .gereParCatalogue)
        XCTAssertNil(presentation(enfants: [f], selection: nil).selection)
        XCTAssertNil(presentation(enfants: [f], selection: "/r/disparu").selection)
    }

    // MARK: - node_modules

    func testBoutonNodeModulesAvecEtSansPartiels() {
        let tous = [nm("a", 3_000_000), nm("b", 1_000_000)]
        XCTAssertEqual(presentation(enfants: [], nodeModules: tous).boutonNodeModules,
                       AffichageTaille.libelleNodeModules(nombre: 2, octets: 4_000_000, complets: 2))
        XCTAssertEqual(presentation(enfants: [], nodeModules: tous).boutonNodeModules,
                       "node_modules (2) — " + AffichageTaille.texte(octets: 4_000_000))
        let partiels = [nm("a", 3_000_000), nm("b", 1_000_000, complet: false)]
        let p = presentation(enfants: [], phase: .arrete, nodeModules: partiels)
        XCTAssertEqual(p.boutonNodeModules,
                       "node_modules (2, dont 1 complet) — " + AffichageTaille.texte(octets: 3_000_000))
    }

    func testBoutonNodeModulesAbsent() {
        XCTAssertNil(presentation(enfants: [], nodeModules: []).boutonNodeModules)
        XCTAssertNil(presentation(enfants: [], phase: .enCours(termines: 1, total: 2, dossier: "x"),
                                  nodeModules: [nm("a", 10)]).boutonNodeModules)
        XCTAssertNil(presentation(enfants: [], phase: .accueil, nodeModules: [nm("a", 10)]).boutonNodeModules)
    }

    func testFeuilleNodeModules() {
        let liste = [nm("p1", 3_000_000), nm("p2", 1_000_000, complet: false)]
        let p = presentation(enfants: [], nodeModules: liste, messageNodeModules: "Un node_modules mis à la Corbeille.")
        let f = p.feuilleNodeModules
        XCTAssertEqual(f.lignes.map(\.projet), ["p1", "p2"])
        XCTAssertEqual(f.lignes.map(\.complet), [true, false])
        XCTAssertEqual(f.lignes[0].taille, AffichageTaille.texte(pour: liste[0]))
        XCTAssertEqual(f.lignes[1].taille, "≥ " + AffichageTaille.texte(octets: 1_000_000))
        XCTAssertEqual(f.lignes[0].titreConfirmation,
                       "Mettre ce node_modules (\(f.lignes[0].taille)) à la Corbeille ?")
        XCTAssertEqual(f.total, AffichageTaille.texte(octets: 3_000_000))
        XCTAssertEqual(f.titreToutConfirmation,
                       AffichageTaille.titreTout(nombre: 1, octets: 3_000_000))
        XCTAssertTrue(f.toutActif)
        XCTAssertEqual(f.message, "Un node_modules mis à la Corbeille.")
        let aucunComplet = presentation(enfants: [], nodeModules: [nm("p", 5, complet: false)]).feuilleNodeModules
        XCTAssertFalse(aucunComplet.toutActif)
    }

    // MARK: - Avec le vrai modele

    func testDossierProtegeAvecLaPolitiqueDuModele() async throws {
        let dossier = racine.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 50_000).write(to: dossier.appendingPathComponent("a.bin"))
        let m = ExplorateurModele(parcoureur: Parcoureur(racine: racine, seuil: 10_000),
                                  corbeille: corbeille, racinesCatalogue: [], file: nil)
        XCTAssertEqual(PresentationExplorateur(modele: m, selection: nil).phase, .accueil)
        m.analyser()
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")

        let id = CheminsEspaceDisque.normalise(racine) + "/Library"
        let p = PresentationExplorateur(modele: m, selection: id)
        XCTAssertEqual(p.phase, .terminee)
        XCTAssertEqual(p.selection?.politique,
                       .afficherSeulement(raison: RaisonProtection.dossierStandard.explication))
        XCTAssertEqual(p.lignes.map { $0.nom }, ["Library"])
    }
}
