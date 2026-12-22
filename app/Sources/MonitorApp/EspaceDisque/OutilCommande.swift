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
    case goNettoieModules

    public var executable: String {
        switch self {
        case .simctlListeIndisponibles, .simctlSupprimeIndisponibles: return "xcrun"
        case .dockerInfo, .dockerDf, .dockerPrune: return "docker"
        case .uvPrune: return "uv"
        case .npmNettoie: return "npm"
        case .goNettoieModules: return "go"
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
        case .goNettoieModules: return ["clean", "-modcache"]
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
        case .goNettoieModules: return (300, 330)
        }
    }

    /// Variables d'environnement ajoutees a celles du sous-processus. Go vide
    /// exactement le cache mesure (~/go/pkg/mod), meme si GOMODCACHE pointe ailleurs.
    public func environnementSupplementaire(home: URL) -> [String: String] {
        switch self {
        case .goNettoieModules:
            return ["GOMODCACHE": home.appendingPathComponent("go/pkg/mod").path]
        default:
            return [:]
        }
    }
}

public struct SortieOutil: Sendable, Equatable {
    public let sortie: String
    public let statut: Int32
    public let delaiDepasse: Bool
    /// Premiere ligne non vide de stderr, nettoyee, 200 caracteres au plus.
    public let erreur: String
    public var reussi: Bool { statut == 0 && !delaiDepasse }

    public init(sortie: String, statut: Int32, delaiDepasse: Bool, erreur: String = "") {
        self.sortie = sortie
        self.statut = statut
        self.delaiDepasse = delaiDepasse
        self.erreur = erreur
    }

    /// Premiere ligne non vide du texte d'erreur, sans blancs autour, tronquee
    /// a 200 caracteres ; "" s'il n'y en a pas.
    static func premiereLigne(de texte: String) -> String {
        for ligne in texte.split(whereSeparator: \.isNewline) {
            let propre = ligne.trimmingCharacters(in: .whitespaces)
            if !propre.isEmpty { return String(propre.prefix(200)) }
        }
        return ""
    }
}

public protocol ExecuteurOutil: Sendable {
    /// nil = executable introuvable ou lancement impossible
    func executer(_ commande: OutilCommande) -> SortieOutil?
    func estInstalle(_ executable: String) -> Bool
}

public struct ExecuteurOutilSysteme: ExecuteurOutil {
    private let repertoires: [URL]
    private let home: URL

    public init(home: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.home = home
        self.repertoires = Self.repertoiresCandidats(home: home)
    }

    static func repertoiresCandidats(home: URL) -> [URL] {
        let fixes = [
            URL(fileURLWithPath: "/usr/bin"),
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            URL(fileURLWithPath: "/usr/local/go/bin"),
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent(".cargo/bin"),
            home.appendingPathComponent(".volta/bin"),
            URL(fileURLWithPath: "/Applications/Docker.app/Contents/Resources/bin"),
        ]
        return fixes + repertoiresNvm(home: home)
    }

    /// `home/.nvm/versions/node/<version>/bin` existants, version la plus
    /// recente d'abord (comparaison numerique : v20.11.0 avant v9.0.0).
    private static func repertoiresNvm(home: URL) -> [URL] {
        let fm = FileManager.default
        let base = home.appendingPathComponent(".nvm/versions/node")
        guard let noms = try? fm.contentsOfDirectory(atPath: base.path) else { return [] }
        func composantes(_ nom: String) -> [Int] {
            nom.drop(while: { $0 == "v" }).split(separator: ".").map { Int($0) ?? 0 }
        }
        let tries = noms.sorted { a, b in
            let (x, y) = (composantes(a), composantes(b))
            for i in 0..<max(x.count, y.count) {
                let (u, v) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
                if u != v { return u > v }
            }
            return a > b
        }
        return tries.map { base.appendingPathComponent($0).appendingPathComponent("bin") }
            .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
    }

    /// Environnement du sous-processus : celui du processus courant, HOME force
    /// (brew refuse de tourner sans, uv/npm/docker y resolvent leurs caches), PATH =
    /// dossier de l'outil puis candidats (npm a un shebang `env node`).
    static func environnement(base: [String: String], home: URL,
                              repertoireOutil: URL?, repertoires: [URL]) -> [String: String] {
        var env = base
        env["HOME"] = home.path
        let dossiers = (repertoireOutil.map { [$0] } ?? []) + repertoires
        env["PATH"] = dossiers.map(\.path).joined(separator: ":")
        return env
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
        var env = Self.environnement(base: ProcessInfo.processInfo.environment, home: home,
                                     repertoireOutil: url.deletingLastPathComponent(),
                                     repertoires: repertoires)
        env.merge(commande.environnementSupplementaire(home: home)) { _, nouveau in nouveau }
        let delai = commande.delai
        guard let r = GuardedProcess.runDetaille(executable: url.path,
                                                 arguments: commande.arguments,
                                                 softTimeout: delai.souple,
                                                 hardTimeout: delai.dur,
                                                 environment: env) else { return nil }
        return SortieOutil(sortie: String(decoding: r.donnees, as: UTF8.self),
                           statut: r.statut,
                           delaiDepasse: r.delaiDepasse,
                           erreur: SortieOutil.premiereLigne(de: String(decoding: r.erreur, as: UTF8.self)))
    }
}
