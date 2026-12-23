import Foundation

/// Etiquette et explication affichees sous un noeud reconnu.
public struct Reconnaissance: Equatable, Sendable {
    public let etiquette: String
    public let explication: String
}

/// Reconnait les donnees d'outil et les `node_modules` ; ne decide d'aucune action.
public struct ReconnaisseurExplorateur: Sendable {
    private struct RegleChemin: Sendable {
        let composants: [String]
        let reconnaissance: Reconnaissance
    }

    private static let reglesChemin: [RegleChemin] = [
        RegleChemin(composants: [".rustup"],
                    reconnaissance: Reconnaissance(
                        etiquette: "Installations Rust",
                        explication: "Versions de Rust installées ; à retirer avec `rustup toolchain uninstall`.")),
        RegleChemin(composants: [".nvm", "versions"],
                    reconnaissance: Reconnaissance(
                        etiquette: "Versions de Node",
                        explication: "Versions de Node installées par nvm ; à retirer avec `nvm uninstall`.")),
        RegleChemin(composants: [".ollama", "models"],
                    reconnaissance: Reconnaissance(
                        etiquette: "Modèles Ollama",
                        explication: "Modèles téléchargés ; à retirer avec `ollama rm`.")),
        RegleChemin(composants: [".android"],
                    reconnaissance: Reconnaissance(
                        etiquette: "Données Android",
                        explication: "Émulateurs et réglages d'Android Studio ; à gérer depuis son gestionnaire d'appareils.")),
        RegleChemin(composants: ["Library", "Developer", "Xcode", "Archives"],
                    reconnaissance: Reconnaissance(
                        etiquette: "Archives Xcode",
                        explication: "Versions publiées de vos apps ; utiles pour lire les rapports de plantage.")),
    ]

    private static let nodeModules = Reconnaissance(
        etiquette: "Dépendances npm",
        explication: "Retéléchargées par `npm install` (ou yarn, pnpm, bun).")

    private let racine: String
    private let racineLexicale: String

    public init(racine: URL) {
        self.racine = CheminsEspaceDisque.normalise(racine)
        self.racineLexicale = racine.standardizedFileURL.path
    }

    /// nil si aucune regle ; les chemins exacts (relatifs a la racine) avant la regle de nom `node_modules`.
    public func reconnaitre(_ noeud: Noeud) -> Reconnaissance? {
        switch noeud.genre {
        case .autres, .nuage: return nil
        default: break
        }
        // Chemin tel que donne et chemin resolu : un lien symbolique sur la racine
        // ou sur le noeud ne doit pas faire perdre la reconnaissance.
        let candidats = [(noeud.url.standardizedFileURL.path, racineLexicale),
                         (CheminsEspaceDisque.normalise(noeud.url), racine)]
        for (chemin, racine) in candidats {
            guard let relatif = Self.composantsRelatifs(chemin, a: racine) else { continue }
            if let regle = Self.reglesChemin.first(where: { $0.composants == relatif }) {
                return regle.reconnaissance
            }
        }
        if noeud.genre == .dossier, noeud.url.standardizedFileURL.lastPathComponent == "node_modules" {
            // Toute base ou le noeud est sous la racine doit l'accepter ; au moins une doit le placer sous la racine.
            let relatifs = candidats.compactMap { Self.composantsRelatifs($0.0, a: $0.1) }
            if !relatifs.isEmpty, !relatifs.contains(where: { Self.estZoneOutil(composants: $0) }) {
                return Self.nodeModules
            }
        }
        return nil
    }

    /// Vrai si le chemin (composants relatifs a la racine) n'est pas une dependance de projet :
    /// racine elle-meme, element cache de premier niveau, `Library`, ou interieur d'un paquet `.app`.
    /// Reutilise par le parcours des `node_modules` (spec 8.1).
    static func estZoneOutil(composants: [String]) -> Bool {
        guard let premier = composants.first else { return true }
        if premier.hasPrefix(".") || premier == "Library" { return true }
        return composants.contains { $0.hasSuffix(".app") }
    }

    private static func composantsRelatifs(_ chemin: String, a racine: String) -> [String]? {
        let prefixe = racine.hasSuffix("/") ? racine : racine + "/"
        guard chemin.hasPrefix(prefixe) else { return nil }
        return chemin.dropFirst(prefixe.count).split(separator: "/").map(String.init)
    }
}
