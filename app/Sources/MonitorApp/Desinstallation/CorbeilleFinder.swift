import Foundation
import MonitorCore

public enum EchecLot: Error, Equatable, Sendable {
    case autorisationRefusee
    case annule
    case echec(String)
}

public protocol CorbeilleLot: Sendable {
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
        "tell application \"Finder\" to delete lesFichiers",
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
                                                 softTimeout: 120, hardTimeout: 150) else { return nil }
        return SortieOutil(sortie: String(decoding: r.donnees, as: UTF8.self),
                           statut: r.statut,
                           delaiDepasse: r.delaiDepasse,
                           erreur: SortieOutil.premiereLigne(de: String(decoding: r.erreur, as: UTF8.self)))
    }

    public func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot> {
        if urls.isEmpty { return .success(()) }
        let chemins = urls.map(\.path)
        // Un chemin absolu commence par "/" : il ne peut pas passer pour une option.
        guard chemins.allSatisfy({ $0.hasPrefix("/") }) else { return .failure(.echec("chemin non absolu")) }
        var arguments: [String] = []
        for ligne in Self.script { arguments += ["-e", ligne] }
        arguments += chemins
        guard let sortie = executeur(arguments) else { return .failure(.echec("osascript introuvable")) }
        if sortie.delaiDepasse { return .failure(.echec("delai depasse")) }
        if sortie.statut == 0 { return .success(()) }
        if sortie.erreur.contains("-1743") { return .failure(.autorisationRefusee) }
        if sortie.erreur.contains("-128") { return .failure(.annule) }
        return .failure(.echec(sortie.erreur))
    }
}
