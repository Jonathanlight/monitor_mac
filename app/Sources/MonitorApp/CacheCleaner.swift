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
    /// Trois reponses, et pas deux (Ruling 32) :
    /// - `0` — rien a recuperer, y compris quand la racine n'existe pas : un
    ///   cache jamais cree est un cache vide, pas une mesure ratee.
    ///   L'interface desactive le bouton plutot que de proposer une action
    ///   sans effet.
    /// - un entier positif — l'espace mesure.
    /// - `nil` — la racine elle-meme n'a pas pu etre lue (droits retires,
    ///   volume disparu). « Je n'ai pas pu regarder » n'est pas « il n'y a
    ///   rien » : rendre 0 ici ferait afficher « Vider les caches (Zéro
    ///   octet) » et griserait le bouton pour toujours, sans jamais dire
    ///   pourquoi.
    ///
    /// Un echec plus bas dans l'arbre (un sous-dossier illisible) ne rend pas
    /// la mesure absente : il est saute, comme `vider()` saute un element
    /// qu'il ne peut pas supprimer. Seul l'echec sur la racine est global.
    public func espaceDisqueRecuperable() -> Int64? {
        var total: Int64 = 0
        // L'enumerateur de FileManager n'est jamais `nil`, meme sur un chemin
        // absent ou illisible : il rend zero element, ce qui est
        // indistinguable d'un cache vide. Seul le gestionnaire d'erreur
        // permet de faire la difference — sans lui, la mesure ne peut pas
        // dire qu'elle a echoue.
        var racineIllisible = false
        let cheminRacine = racine.standardizedFileURL.path
        let it = fm.enumerator(at: racine,
                               includingPropertiesForKeys: [.totalFileAllocatedSizeKey,
                                                            .isRegularFileKey],
                               options: [],
                               errorHandler: { url, erreur in
            guard url.standardizedFileURL.path == cheminRacine else {
                // Echec local : on continue le parcours.
                return true
            }
            // Racine absente : cache jamais cree, donc rien a recuperer.
            if (erreur as? CocoaError)?.code == .fileReadNoSuchFile { return false }
            racineIllisible = true
            return false
        })
        guard let it else { return nil }
        for cas in it {
            guard let url = cas as? URL,
                  let valeurs = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey,
                                                                 .isRegularFileKey]),
                  valeurs.isRegularFile == true,
                  let taille = valeurs.totalFileAllocatedSize
            else { continue }
            total += Int64(taille)
        }
        return racineIllisible ? nil : total
    }

    /// Supprime le contenu de la racine, pas la racine elle-meme.
    ///
    /// Balaie tout l'arbre, fichiers caches compris. La suppression porte sur
    /// un ensemble un peu plus large que ce que compte
    /// `espaceDisqueRecuperable()` : la mesure ne totalise que les fichiers
    /// reguliers (`isRegularFile == true`), la suppression emporte aussi les
    /// repertoires et les liens qui les contiennent. L'ecart est celui de
    /// l'espace occupe par les entrees de repertoire elles-memes, jamais du
    /// contenu : ce qui est annonce avant l'action reste ce qui est
    /// reellement libere, a cette approximation pres — et elle joue dans le
    /// sens prudent, en annoncant un peu moins que ce qui sera rendu.
    /// A appeler hors du fil principal.
    ///
    /// Operation opportuniste element par element : un fichier verrouille ou
    /// en cours d'usage est saute, les autres sont supprimes. Echouer en bloc
    /// parce qu'une seule application tient un fichier ouvert serait
    /// inutilement rigide. Un cache deja absent (racine inexistante) n'est pas
    /// non plus une erreur : rend 0, comme `espaceDisqueRecuperable()`.
    ///
    /// - Throws: l'erreur rendue par le systeme quand le contenu de la racine
    ///   n'a pas pu etre liste — le seul echec **global**, celui apres lequel
    ///   rien n'a ete supprime. Rendre 0 dans ce cas ferait annoncer un succes
    ///   (« Caches vidés : Zéro octet libérés ») apres une action destructrice
    ///   confirmee par l'utilisateur et jamais executee (Ruling 32).
    /// - Returns: le nombre d'octets reellement liberes.
    @discardableResult
    public func vider() throws -> Int64 {
        let avant = espaceDisqueRecuperable()
        let contenu: [URL]
        do {
            contenu = try fm.contentsOfDirectory(at: racine,
                                                 includingPropertiesForKeys: nil)
        } catch let erreur as CocoaError where erreur.code == .fileReadNoSuchFile {
            return 0
        }
        for element in contenu {
            try? fm.removeItem(at: element)
        }
        // Le listing ci-dessus a reussi, donc la racine est lisible et les
        // deux mesures ne peuvent pas echouer globalement ; `?? 0` est un
        // repli qui, dans le pire des cas, annonce moins d'octets liberes
        // qu'il n'y en a eu — jamais plus.
        let apres = espaceDisqueRecuperable() ?? 0
        return max(0, (avant ?? 0) - apres)
    }
}
