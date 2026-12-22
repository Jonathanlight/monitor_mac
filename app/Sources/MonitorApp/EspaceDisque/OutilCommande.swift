import Foundation
import MonitorCore

/// Commandes d'outils externes que le diagnostic d'espace disque peut lancer.
/// Les arguments sont des constantes : jamais de shell, jamais de texte venu
/// de l'utilisateur ou d'une sortie precedente.
public enum OutilCommande: CaseIterable, Sendable {
    case simctlListeIndisponibles
    case simctlSupprimeIndisponibles
    case dockerInfo
    case dockerDf
    case dockerPrune
    case uvPrune
    case npmNettoie
    case brewABlanc
    case brewNettoie

    public var executable: String {
        switch self {
        case .simctlListeIndisponibles, .simctlSupprimeIndisponibles: return "xcrun"
        case .dockerInfo, .dockerDf, .dockerPrune: return "docker"
        case .uvPrune: return "uv"
        case .npmNettoie: return "npm"
        case .brewABlanc, .brewNettoie: return "brew"
        }
    }

    public var arguments: [String] {
        switch self {
        case .simctlListeIndisponibles: return ["simctl", "list", "devices", "unavailable", "-j"]
        case .simctlSupprimeIndisponibles: return ["simctl", "delete", "unavailable"]
        case .dockerInfo: return ["info"]
        case .dockerDf: return ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"]
        // Jamais --volumes : les volumes contiennent des donnees, pas du cache.
        case .dockerPrune: return ["system", "prune", "-a", "-f"]
        case .uvPrune: return ["cache", "prune"]
        case .npmNettoie: return ["cache", "clean", "--force"]
        case .brewABlanc: return ["cleanup", "-s", "-n"]
        case .brewNettoie: return ["cleanup", "-s"]
        }
    }

    /// Delai souple (SIGTERM) et dur (SIGKILL), en secondes.
    public var delai: (souple: TimeInterval, dur: TimeInterval) {
        switch self {
        case .simctlListeIndisponibles: return (60, 90)
        case .simctlSupprimeIndisponibles: return (300, 330)
        case .dockerInfo: return (5, 8)
        case .dockerDf: return (30, 40)
        case .dockerPrune: return (600, 630)
        case .uvPrune: return (300, 330)
        case .npmNettoie: return (120, 150)
        case .brewABlanc, .brewNettoie: return (120, 150)
        }
    }
}

public struct SortieOutil: Sendable, Equatable {
    public let sortie: String
    public let statut: Int32
    public let delaiDepasse: Bool
    public var reussi: Bool { statut == 0 && !delaiDepasse }

    public init(sortie: String, statut: Int32, delaiDepasse: Bool) {
        self.sortie = sortie
        self.statut = statut
        self.delaiDepasse = delaiDepasse
    }
}

public protocol ExecuteurOutil: Sendable {
    /// nil = executable introuvable ou lancement impossible
    func executer(_ commande: OutilCommande) -> SortieOutil?
    func estInstalle(_ executable: String) -> Bool
}

public struct ExecuteurOutilSysteme: ExecuteurOutil {
    private let repertoires: [URL]

    public init(home: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.repertoires = Self.repertoiresCandidats(home: home)
    }

    static func repertoiresCandidats(home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/usr/bin"),
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent(".cargo/bin"),
            home.appendingPathComponent(".volta/bin"),
            URL(fileURLWithPath: "/Applications/Docker.app/Contents/Resources/bin"),
        ]
    }

    /// Premier fichier executable de ce nom dans les repertoires, dans l'ordre.
    static func resoudre(_ executable: String, dans repertoires: [URL]) -> URL? {
        let fm = FileManager.default
        for dir in repertoires {
            let candidat = dir.appendingPathComponent(executable)
            var estDossier: ObjCBool = false
            if fm.fileExists(atPath: candidat.path, isDirectory: &estDossier),
               !estDossier.boolValue,
               fm.isExecutableFile(atPath: candidat.path) {
                return candidat
            }
        }
        return nil
    }

    public func estInstalle(_ executable: String) -> Bool {
        Self.resoudre(executable, dans: repertoires) != nil
    }

    public func executer(_ commande: OutilCommande) -> SortieOutil? {
        guard let url = Self.resoudre(commande.executable, dans: repertoires) else { return nil }
        // npm et brew lancent d'autres binaires : on leur donne le meme PATH.
        let env = ["PATH": repertoires.map(\.path).joined(separator: ":")]
        let delai = commande.delai
        guard let r = GuardedProcess.runDetaille(executable: url.path,
                                                 arguments: commande.arguments,
                                                 softTimeout: delai.souple,
                                                 hardTimeout: delai.dur,
                                                 environment: env) else { return nil }
        return SortieOutil(sortie: String(decoding: r.donnees, as: UTF8.self),
                           statut: r.statut,
                           delaiDepasse: r.delaiDepasse)
    }
}
