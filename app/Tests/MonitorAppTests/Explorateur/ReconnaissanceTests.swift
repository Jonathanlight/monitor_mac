import XCTest
@testable import MonitorApp

final class ReconnaissanceTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/test")
    var r: ReconnaisseurExplorateur { ReconnaisseurExplorateur(racine: home) }

    func noeud(_ chemin: String, racine: URL? = nil, genre: GenreNoeud = .dossier) -> Noeud {
        let url = (racine ?? home).appendingPathComponent(chemin)
        return Noeud(id: url.path, url: url, nom: url.lastPathComponent, genre: genre,
                     taille: 1, etat: .complet, minimum: false, enfants: [])
    }

    func testRustup() {
        XCTAssertEqual(r.reconnaitre(noeud(".rustup")),
                       Reconnaissance(etiquette: "Installations Rust",
                                      explication: "Versions de Rust installées ; à retirer avec `rustup toolchain uninstall`."))
    }

    func testNvmVersions() {
        XCTAssertEqual(r.reconnaitre(noeud(".nvm/versions")),
                       Reconnaissance(etiquette: "Versions de Node",
                                      explication: "Versions de Node installées par nvm ; à retirer avec `nvm uninstall`."))
    }

    func testOllamaModels() {
        XCTAssertEqual(r.reconnaitre(noeud(".ollama/models")),
                       Reconnaissance(etiquette: "Modèles Ollama",
                                      explication: "Modèles téléchargés ; à retirer avec `ollama rm`."))
    }

    func testAndroid() {
        XCTAssertEqual(r.reconnaitre(noeud(".android")),
                       Reconnaissance(etiquette: "Données Android",
                                      explication: "Émulateurs et réglages d'Android Studio ; à gérer depuis son gestionnaire d'appareils."))
    }

    func testArchivesXcode() {
        XCTAssertEqual(r.reconnaitre(noeud("Library/Developer/Xcode/Archives")),
                       Reconnaissance(etiquette: "Archives Xcode",
                                      explication: "Versions publiées de vos apps ; utiles pour lire les rapports de plantage."))
    }

    func testNodeModules() {
        XCTAssertEqual(r.reconnaitre(noeud("Desktop/p/node_modules")),
                       Reconnaissance(etiquette: "Dépendances npm",
                                      explication: "Retéléchargées par `npm install` (ou yarn, pnpm, bun)."))
    }

    func testSansRegle() {
        XCTAssertNil(r.reconnaitre(noeud("Desktop/p")))
    }

    func testParentNvmNonReconnu() {
        XCTAssertNil(r.reconnaitre(noeud(".nvm")))
        XCTAssertNil(r.reconnaitre(noeud(".nvm/versions/node")))
    }

    func testNomProcheDeNodeModulesNonReconnu() {
        XCTAssertNil(r.reconnaitre(noeud("Desktop/node_modules_old")))
        XCTAssertNil(r.reconnaitre(noeud("Desktop/mes_node_modules")))
    }

    func testNodeModulesDOutilsNonReconnus() {
        XCTAssertNil(r.reconnaitre(noeud(".nvm/versions/node/v20/lib/node_modules")))
        XCTAssertNil(r.reconnaitre(noeud(".vscode/extensions/x/node_modules")))
        XCTAssertNil(r.reconnaitre(noeud("Library/x/node_modules")))
        XCTAssertNil(r.reconnaitre(noeud("Desktop/App.app/Contents/node_modules")))
        XCTAssertNil(r.reconnaitre(noeud("x/node_modules", racine: URL(fileURLWithPath: "/tmp"))))
        XCTAssertNotNil(r.reconnaitre(noeud("Desktop/p/node_modules")))
    }

    func testRacineLieeSymboliquement() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("reco-\(UUID().uuidString)")
        let reel = base.appendingPathComponent("reel")
        let lien = base.appendingPathComponent("lien")
        try fm.createDirectory(at: reel.appendingPathComponent(".rustup"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: lien, withDestinationURL: reel)
        defer { try? fm.removeItem(at: base) }
        // Racine donnee par le lien, noeud par le chemin reel, et inversement.
        XCTAssertNotNil(ReconnaisseurExplorateur(racine: lien).reconnaitre(noeud(".rustup", racine: reel)))
        XCTAssertNotNil(ReconnaisseurExplorateur(racine: reel).reconnaitre(noeud(".rustup", racine: lien)))
        XCTAssertNotNil(ReconnaisseurExplorateur(racine: lien).reconnaitre(noeud(".rustup", racine: lien)))
    }
}
