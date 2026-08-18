import Foundation

/// Vide les caches de l'utilisateur, apres avoir dit combien ils pesent.
///
/// **Ce composant libere de l'espace disque, pas de la memoire.** Les deux sont
/// couramment confondus, et l'interface doit les distinguer explicitement
/// (spec 16.8) : un utilisateur qui clique ici pour desaturer sa RAM ne verra
/// aucune amelioration, et conclura que l'outil ment.
///
/// La racine est injectee, donc aucun test ne touche au vrai cache. Le defaut
/// est le cache de l'utilisateur : jamais `/System`, jamais `/Library`, qui
/// demanderaient des privileges et casseraient des composants systeme.
public struct CacheCleaner: Sendable {

    private let racine: URL
    // Non stocke : FileManager n'est pas Sendable sur ce SDK, meme pour son
    // instance partagee. FileManager.default est documente utilisable depuis
    // plusieurs fils ; le recalculer a chaque acces fait disparaitre la
    // contrainte sans rien changer au comportement.
    private var fm: FileManager { .default }

    public init(racine: URL = CacheCleaner.racineParDefaut()) {
        self.racine = racine
    }

    public static func racineParDefaut() -> URL {
        // ~/Library/Caches, obtenu par l'API plutot qu'en composant un chemin.
        if let url = FileManager.default.urls(for: .cachesDirectory,
                                              in: .userDomainMask).first {
            return url
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Caches")
    }

    /// Somme des tailles de fichiers sous la racine. Ne supprime rien.
    ///
    /// Rendre 0 est une reponse utile : l'interface desactive alors le bouton
    /// plutot que de proposer une action sans effet.
    public func espaceRecuperable() -> Int64 {
        var total: Int64 = 0
        guard let it = fm.enumerator(at: racine,
                                     includingPropertiesForKeys: [.fileSizeKey,
                                                                  .isRegularFileKey],
                                     options: [.skipsHiddenFiles])
        else { return 0 }
        for cas in it {
            guard let url = cas as? URL,
                  let valeurs = try? url.resourceValues(forKeys: [.fileSizeKey,
                                                                 .isRegularFileKey]),
                  valeurs.isRegularFile == true,
                  let taille = valeurs.fileSize
            else { continue }
            total += Int64(taille)
        }
        return total
    }

    /// Supprime le contenu de la racine, pas la racine elle-meme.
    ///
    /// Operation opportuniste : un element verrouille ou en cours d'usage est
    /// saute, les autres sont supprimes. Echouer en bloc parce qu'une seule
    /// application tient un fichier ouvert serait inutilement rigide.
    ///
    /// - Returns: le nombre d'octets reellement liberes.
    @discardableResult
    public func vider() throws -> Int64 {
        let avant = espaceRecuperable()
        let contenu = try fm.contentsOfDirectory(at: racine,
                                                 includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])
        for element in contenu {
            try? fm.removeItem(at: element)
        }
        return avant - espaceRecuperable()
    }
}
