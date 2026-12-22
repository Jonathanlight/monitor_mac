import Foundation
import Security

/// Une application installee, telle que listee pour la desinstallation.
public struct ApplicationInstallee: Identifiable, Equatable, Sendable {
    public let id: String            // chemin normalise du .app
    public let url: URL
    public let nom: String           // CFBundleDisplayName ?? CFBundleName ?? nom du fichier sans .app
    public let identifiant: String?  // CFBundleIdentifier
    public let version: String?      // CFBundleShortVersionString
    public let teamID: String?
    public let appartientAUtilisateur: Bool   // proprietaire du .app == utilisateur courant
    /// Signature valide et identifiant de signature egal a l'identifiant du
    /// bundle. Faux : l'identifiant est seulement declare, aucune trace n'est
    /// sure (Ruling 8).
    public let signatureVerifiee: Bool

    public init(id: String, url: URL, nom: String, identifiant: String?, version: String?,
                teamID: String?, appartientAUtilisateur: Bool, signatureVerifiee: Bool = false) {
        self.id = id
        self.url = url
        self.nom = nom
        self.identifiant = identifiant
        self.version = version
        self.teamID = teamID
        self.appartientAUtilisateur = appartientAUtilisateur
        self.signatureVerifiee = signatureVerifiee
    }
}

public struct InventaireApplications: Sendable {
    private let racines: [URL]
    private let identifiantPropre: String?
    private let lireTeamID: @Sendable (URL) -> String?
    private let proprietaire: @Sendable (URL) -> uid_t?
    private let verifierSignature: @Sendable (URL, String?) -> Bool

    public init(racines: [URL] = [URL(fileURLWithPath: "/Applications"),
                                  FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")],
                identifiantPropre: String? = Bundle.main.bundleIdentifier,
                lireTeamID: @escaping @Sendable (URL) -> String? = InventaireApplications.teamIDReel,
                proprietaire: @escaping @Sendable (URL) -> uid_t? = InventaireApplications.proprietaireReel,
                verifierSignature: @escaping @Sendable (URL, String?) -> Bool = InventaireApplications.signatureVerifieeReelle) {
        self.racines = racines
        self.identifiantPropre = identifiantPropre
        self.lireTeamID = lireTeamID
        self.proprietaire = proprietaire
        self.verifierSignature = verifierSignature
    }

    /// Apps directement sous chaque racine et un niveau de sous-dossier non-.app ;
    /// exclut com.apple et com.apple.* (sans egard a la casse) et identifiantPropre ; tri par nom.
    /// Les .app qui sont des liens symboliques sont ignores. Parcours disque
    /// et lecture de signatures : a appeler hors du thread principal.
    public func lister() -> [ApplicationInstallee] {
        var vues = Set<String>()
        var resultat: [ApplicationInstallee] = []
        for racine in racines {
            for url in candidates(sous: racine) {
                let id = CheminsEspaceDisque.normalise(url)
                guard vues.insert(id).inserted, let app = lire(url, id: id) else { continue }
                resultat.append(app)
            }
        }
        return resultat.sorted {
            let ordre = $0.nom.localizedCaseInsensitiveCompare($1.nom)
            return ordre == .orderedSame ? $0.id < $1.id : ordre == .orderedAscending
        }
    }

    private func candidates(sous racine: URL) -> [URL] {
        var apps: [URL] = []
        for entree in contenu(de: racine) {
            if entree.pathExtension == "app" {
                if !estLien(entree) { apps.append(entree) }
            } else if estDossier(entree) {
                // Un seul niveau : Utilities/X.app, jamais plus profond.
                apps.append(contentsOf: contenu(de: entree).filter { $0.pathExtension == "app" && !estLien($0) })
            }
        }
        return apps
    }

    private func contenu(de dossier: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: dossier, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles])) ?? []
    }

    private func estLien(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    private func estDossier(_ url: URL) -> Bool {
        let valeurs = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return valeurs?.isDirectory == true && valeurs?.isSymbolicLink != true
    }

    private func lire(_ url: URL, id: String) -> ApplicationInstallee? {
        let info = Bundle(url: url)?.infoDictionary ?? [:]
        let brut = info["CFBundleIdentifier"] as? String
        let identifiant = (brut?.isEmpty == false) ? brut : nil
        if let identifiant {
            let minuscule = identifiant.lowercased()
            if minuscule == "com.apple" || minuscule.hasPrefix("com.apple.") || identifiant == identifiantPropre {
                return nil
            }
        }
        let nom = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return ApplicationInstallee(
            id: id, url: url, nom: nom, identifiant: identifiant,
            version: info["CFBundleShortVersionString"] as? String,
            teamID: lireTeamID(url),
            appartientAUtilisateur: proprietaire(url) == getuid(),
            signatureVerifiee: identifiant != nil && verifierSignature(url, identifiant))
    }

    public static func teamIDReel(_ url: URL) -> String? {
        var statique: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &statique) == errSecSuccess,
              let code = statique else { return nil }
        var infos: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infos)
                == errSecSuccess,
              let dict = infos as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Signature valide (`SecStaticCodeCheckValidity`) et identifiant de
    /// signature egal a l'identifiant du bundle. Sans identifiant, non signee
    /// ou signature invalide : faux. Ad hoc : l'identifiant de signature est
    /// choisi librement par qui signe, il ne prouve rien ; faux aussi.
    public static func signatureVerifieeReelle(_ url: URL, _ identifiant: String?) -> Bool {
        guard let identifiant, !identifiant.isEmpty else { return false }
        var statique: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &statique) == errSecSuccess,
              let code = statique,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess
        else { return false }
        var infos: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infos)
                == errSecSuccess,
              let dict = infos as? [String: Any] else { return false }
        if let drapeaux = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value,
           drapeaux & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            return false
        }
        return dict[kSecCodeInfoIdentifier as String] as? String == identifiant
    }

    public static func proprietaireReel(_ url: URL) -> uid_t? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return (attrs?[.ownerAccountID] as? NSNumber).map { uid_t($0.uint32Value) }
    }
}
