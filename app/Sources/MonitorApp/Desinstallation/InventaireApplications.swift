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
    /// sure (Ruling 8). Jamais lue par l'inventaire (trop lente pour toutes
    /// les apps) : posee par le modele au choix de l'app.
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

    /// Copie avec le resultat de la verification de signature.
    public func avecSignature(_ verifiee: Bool) -> ApplicationInstallee {
        ApplicationInstallee(id: id, url: url, nom: nom, identifiant: identifiant, version: version,
                             teamID: teamID, appartientAUtilisateur: appartientAUtilisateur,
                             signatureVerifiee: verifiee)
    }
}

public struct InventaireApplications: Sendable {
    private let racines: [URL]
    private let identifiantPropre: String?
    private let lireTeamID: @Sendable (URL) -> String?
    private let proprietaire: @Sendable (URL) -> uid_t?

    public init(racines: [URL] = [URL(fileURLWithPath: "/Applications"),
                                  FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")],
                identifiantPropre: String? = Bundle.main.bundleIdentifier,
                lireTeamID: @escaping @Sendable (URL) -> String? = InventaireApplications.teamIDReel,
                proprietaire: @escaping @Sendable (URL) -> uid_t? = InventaireApplications.proprietaireReel) {
        self.racines = racines
        self.identifiantPropre = identifiantPropre
        self.lireTeamID = lireTeamID
        self.proprietaire = proprietaire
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
            appartientAUtilisateur: proprietaire(url) == getuid())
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

    /// Identite prouvee (Ruling 8, 9) : signature valide ancree chez Apple
    /// (`anchor apple generic` : Developer ID ou App Store, jamais un
    /// certificat fabrique), non ad hoc, Team ID non vide, et identifiant de
    /// signature egal a l'identifiant du bundle. Toute lecture impossible :
    /// faux. Les ressources scellees ne sont pas re-hachees
    /// (`kSecCSDoNotValidateResources`) : l'identite vit dans le CodeDirectory.
    /// Lecture de signature : a appeler hors du fil principal, une app a la fois.
    public static func signatureVerifieeReelle(_ url: URL, _ identifiant: String?) -> Bool {
        guard let identifiant, !identifiant.isEmpty else { return false }
        var statique: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &statique) == errSecSuccess,
              let code = statique else { return false }
        var exigence: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &exigence) == errSecSuccess,
              let exigence else { return false }
        let drapeauxVerification = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        guard SecStaticCodeCheckValidity(code, drapeauxVerification, exigence) == errSecSuccess else { return false }
        // Une seule lecture des informations, pour le Team ID, l'identifiant et les drapeaux.
        var infos: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infos)
                == errSecSuccess,
              let dict = infos as? [String: Any],
              let drapeaux = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value
        else { return false }
        guard drapeaux & SecCodeSignatureFlags.adhoc.rawValue == 0 else { return false }
        guard let equipe = dict[kSecCodeInfoTeamIdentifier as String] as? String, !equipe.isEmpty
        else { return false }
        return dict[kSecCodeInfoIdentifier as String] as? String == identifiant
    }

    /// Copie de l'app avec le resultat de la verification de signature.
        public static func proprietaireReel(_ url: URL) -> uid_t? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return (attrs?[.ownerAccountID] as? NSNumber).map { uid_t($0.uint32Value) }
    }
}
