import Foundation
import MonitorCore

public enum EchecLot: Error, Equatable, Sendable {
    case autorisationRefusee
    case annule
    case echec(String)
}

public protocol CorbeilleLot: Sendable {
    /// Un echec peut etre PARTIEL : le Finder a pu deplacer certains elements
    /// avant l'erreur. L'appelant doit verifier l'existence de chaque chemin ensuite.
    func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot>
}

/// Met un lot de fichiers a la Corbeille par le Finder, en une seule commande
/// (le mot de passe n'est demande qu'une fois, par le Finder lui-meme).
/// Le script est une constante ; les chemins ne voyagent qu'en arguments
/// finaux de osascript (`on run argv`), jamais dans le texte du script, jamais
/// par un shell. osascript n'est pas eleve.
public struct CorbeilleFinder: CorbeilleLot {
    static let script: [String] = [
        "on run argv",
        "set lesFichiers to {}",
        "repeat with p in argv",
        "set end of lesFichiers to (POSIX file (p as text))",
        "end repeat",
        "with timeout of 600 seconds",
        "tell application \"Finder\" to delete lesFichiers",
        "end timeout",
        "end run",
    ]

    private let executeur: @Sendable ([String]) -> SortieOutil?

    public init(executeur: @escaping @Sendable ([String]) -> SortieOutil? = CorbeilleFinder.osascriptReel) {
        self.executeur = executeur
    }

    /// Lance /usr/bin/osascript avec les arguments complets, sans shell.
    @Sendable
    public static func osascriptReel(_ arguments: [String]) -> SortieOutil? {
        guard let r = GuardedProcess.runDetaille(executable: "/usr/bin/osascript",
                                                 arguments: arguments,
                                                 softTimeout: 660, hardTimeout: 690) else { return nil }
        return SortieOutil(sortie: String(decoding: r.donnees, as: UTF8.self),
                           statut: r.statut,
                           delaiDepasse: r.delaiDepasse,
                           erreur: SortieOutil.premiereLigne(de: String(decoding: r.erreur, as: UTF8.self)))
    }

    public func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot> {
        if urls.isEmpty { return .success(()) }
        // Fichiers locaux d'au moins 3 composantes ("/", "Library", "x") : refuse "/" et "/Library".
        guard urls.allSatisfy({ $0.isFileURL && $0.pathComponents.count >= 3 }) else {
            return .failure(.echec(tr("chemin refus\u{E9}", "path refused")))
        }
        let chemins = urls.map(\.path)
        // Un chemin absolu commence par "/" : il ne peut pas passer pour une option.
        guard chemins.allSatisfy({ $0.hasPrefix("/") }) else { return .failure(.echec(tr("chemin non absolu", "path is not absolute"))) }
        // Jamais de lien symbolique au Finder (lstat, sans cache : l'URL telle que donnee).
        for url in urls where CheminsEspaceDisque.estLienSymbolique(url) {
            return .failure(.echec(tr("lien symbolique", "symbolic link")))
        }
        var arguments: [String] = []
        for ligne in Self.script { arguments += ["-e", ligne] }
        arguments += chemins
        guard let sortie = executeur(arguments) else { return .failure(.echec(tr("osascript introuvable", "osascript not found"))) }
        if sortie.delaiDepasse { return .failure(.echec(tr("delai depasse", "timed out"))) }
        if sortie.statut == 0 { return .success(()) }
        // Code final seulement : "... (-128)" ; un nom de fichier contenant -128 ne compte pas.
        let erreur = sortie.erreur.trimmingCharacters(in: .whitespacesAndNewlines)
        if erreur.hasSuffix("(-1743)") { return .failure(.autorisationRefusee) }
        if erreur.hasSuffix("(-128)") { return .failure(.annule) }
        return .failure(.echec(sortie.erreur))
    }
}
