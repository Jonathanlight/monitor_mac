import Foundation

/// Vide les caches de l'utilisateur, apres avoir dit combien ils pesent.
///
/// **Ce composant libere de l'espace disque, pas de la memoire.** Les deux
/// sont couramment confondus, et l'interface doit les distinguer
/// explicitement (spec 16.8) : un utilisateur qui clique ici pour desaturer
/// sa RAM ne verra aucune amelioration, et conclura que l'outil ment.
/// `explication` porte cette distinction dans l'API elle-meme, symetrique de
/// `PrivilegedRunner.Commande.explication` — la confusion est le risque nomme
/// en tete du brief de cette tache, et rien dans les types ne l'empechait
/// avant : seule la documentation le disait.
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

    /// Texte destine a l'utilisateur, symetrique de
    /// `PrivilegedRunner.Commande.purge.explication` : l'un dit explicitement
    /// « memoire, pas disque », l'autre dit explicitement « disque, pas
    /// memoire ».
    public var explication: String {
        "Supprime les fichiers de cache de vos applications. "
        + "Libère de l'espace disque. Sans effet sur la mémoire disponible."
    }

    /// Somme de l'espace disque reellement occupe par les fichiers sous la
    /// racine. Ne supprime rien.
    ///
    /// Balaie tout l'arbre, fichiers caches compris — un cache cache reste du
    /// cache, et l'exclure ici alors que `vider()` le supprime quand meme
    /// ferait annoncer un chiffre different de ce qui est reellement libere.
    /// Utilise la taille reellement allouee sur disque
    /// (`.totalFileAllocatedSizeKey`), pas la taille logique
    /// (`.fileSizeKey`) : c'est l'espace alloue qui est rendu au systeme de
    /// fichiers, et donc ce qu'on annonce avant une action destructrice.
    ///
    /// Peut prendre du temps sur un cache volumineux : a appeler hors du fil
    /// principal.
    ///
    /// Rendre 0 est une reponse utile — y compris quand la racine n'existe
    /// pas — : l'interface desactive alors le bouton plutot que de proposer
    /// une action sans effet.
    public func espaceDisqueRecuperable() -> Int64 {
        var total: Int64 = 0
        guard let it = fm.enumerator(at: racine,
                                     includingPropertiesForKeys: [.totalFileAllocatedSizeKey,
                                                                  .isRegularFileKey])
        else { return 0 }
        for cas in it {
            guard let url = cas as? URL,
                  let valeurs = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey,
                                                                 .isRegularFileKey]),
                  valeurs.isRegularFile == true,
                  let taille = valeurs.totalFileAllocatedSize
            else { continue }
            total += Int64(taille)
        }
        return total
    }

    /// Supprime le contenu de la racine, pas la racine elle-meme.
    ///
    /// Balaie tout l'arbre, fichiers caches compris — le meme ensemble que
    /// `espaceDisqueRecuperable()`, pour que ce qui est annonce avant l'action
    /// soit exactement ce qui est supprime. A appeler hors du fil principal.
    ///
    /// Operation opportuniste : un element verrouille ou en cours d'usage est
    /// saute, les autres sont supprimes. Echouer en bloc parce qu'une seule
    /// application tient un fichier ouvert serait inutilement rigide. Un
    /// cache deja absent (racine inexistante) n'est pas non plus une erreur :
    /// rend 0, comme `espaceDisqueRecuperable()`.
    ///
    /// - Returns: le nombre d'octets reellement liberes.
    @discardableResult
    public func vider() throws -> Int64 {
        let avant = espaceDisqueRecuperable()
        guard let contenu = try? fm.contentsOfDirectory(at: racine,
                                                        includingPropertiesForKeys: nil)
        else { return 0 }
        for element in contenu {
            try? fm.removeItem(at: element)
        }
        return avant - espaceDisqueRecuperable()
    }
}
