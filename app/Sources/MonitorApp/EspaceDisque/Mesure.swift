import Foundation

/// Resultat d'une mesure d'espace occupe. Une mesure manquante n'est jamais
/// un zero : « je n'ai pas pu regarder » et « il n'y a rien » restent
/// distincts jusqu'a l'interface (Ruling 32).
public enum MesureOccupe: Equatable, Sendable {
    case octets(Int64)   // 0 compris
    case absent          // aucune racine n'existe
    case accesRefuse     // EPERM/EACCES sur une racine (TCC ou droits)
    case illisible       // tout autre echec sur une racine
}

/// Chemins compares avec la meme normalisation des deux cotes : les dossiers
/// temporaires vivent sous /var/folders, lien vers /private/var.
enum CheminsEspaceDisque {
    static func normalise(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Vrai si `chemin` (deja normalise) est une exclusion ou vit dedans.
    static func estCouvert(_ chemin: String, par exclues: Set<String>) -> Bool {
        exclues.contains { chemin == $0 || chemin.hasPrefix($0 + "/") }
    }

    /// Vrai si l'URL, telle que donnee (avant toute resolution), est elle-meme
    /// un lien symbolique : semantique lstat. Ne jamais suivre une racine liee.
    /// Lu par lstat a chaque appel : jamais de valeur de ressource en cache.
    static func estLienSymbolique(_ url: URL) -> Bool {
        var etat = stat()
        guard lstat(url.path, &etat) == 0 else { return false }
        return (etat.st_mode & S_IFMT) == S_IFLNK
    }

    static func est(_ erreur: Error, absente: Bool) -> Bool {
        let ns = erreur as NSError
        if absente {
            return (erreur as? CocoaError)?.code == .fileReadNoSuchFile
                || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT))
                || (ns.domain == NSCocoaErrorDomain && ns.code == CocoaError.fileNoSuchFile.rawValue)
        }
        if (erreur as? CocoaError)?.code == .fileReadNoPermission { return true }
        let sousJacente = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        for e in [ns, sousJacente].compactMap({ $0 }) where e.domain == NSPOSIXErrorDomain {
            if e.code == Int(EPERM) || e.code == Int(EACCES) { return true }
        }
        return false
    }
}

/// Mesure l'espace reellement alloue (`.totalFileAllocatedSizeKey`) par les
/// fichiers reguliers sous des racines. Ne supprime rien, ne suit aucun lien
/// symbolique. A appeler hors du fil principal.
///
/// Un echec global sur une racine (`accesRefuse`/`illisible`) l'emporte sur le
/// total ; un echec plus bas dans l'arbre est saute (Ruling 32). Une racine
/// absente parmi d'autres compte 0 ; `absent` seulement si toutes le sont.
public struct MesureurOccupe: Sendable {

    public init() {}

    public func mesurer(racines: [URL], exclusions: [URL]) -> MesureOccupe {
        let exclues = Set(exclusions.map(CheminsEspaceDisque.normalise))
        var total: Int64 = 0
        var presente = false
        var refus = false
        var illisible = false
        for racine in racines {
            switch mesurerUne(racine, exclues: exclues) {
            case .octets(let n): total += n; presente = true
            case .absent: break
            case .accesRefuse: refus = true
            case .illisible: illisible = true
            }
        }
        if refus { return .accesRefuse }
        if illisible { return .illisible }
        return presente ? .octets(total) : .absent
    }

    private func mesurerUne(_ racine: URL, exclues: Set<String>) -> MesureOccupe {
        let fm = FileManager.default
        let cheminRacine = racine.standardizedFileURL.path
        // Racine couverte par une exclusion : on n'y touche pas. Absente, elle
        // reste absente (pas de 0 invente).
        if CheminsEspaceDisque.estCouvert(CheminsEspaceDisque.normalise(racine), par: exclues) {
            return fm.fileExists(atPath: racine.path) ? .octets(0) : .absent
        }
        // Racine liee : jamais suivie (CWE-59), donc non mesurable.
        if CheminsEspaceDisque.estLienSymbolique(racine) { return .illisible }
        var absente = false
        var refus = false
        var echec = false
        // Le gestionnaire d'erreur est le seul moyen de distinguer une racine
        // illisible d'une racine vide : l'enumerateur rend zero element dans
        // les deux cas.
        let it = fm.enumerator(at: racine,
                               includingPropertiesForKeys: [.totalFileAllocatedSizeKey,
                                                            .isRegularFileKey],
                               options: [],
                               errorHandler: { url, erreur in
            guard url.standardizedFileURL.path == cheminRacine else { return true }
            if CheminsEspaceDisque.est(erreur, absente: true) { absente = true }
            else if CheminsEspaceDisque.est(erreur, absente: false) { refus = true }
            else { echec = true }
            return false
        })
        guard let it else { return .illisible }
        var total: Int64 = 0
        for cas in it {
            // Annulee : total partiel, jamais publie (la generation du modele
            // l'ecarte) ; on rend .illisible plutot qu'un montant faux.
            if Task.isCancelled { return .illisible }
            guard let url = cas as? URL else { continue }
            if !exclues.isEmpty,
               CheminsEspaceDisque.estCouvert(CheminsEspaceDisque.normalise(url), par: exclues) {
                it.skipDescendants()
                continue
            }
            guard let valeurs = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey,
                                                                  .isRegularFileKey]),
                  valeurs.isRegularFile == true,
                  let taille = valeurs.totalFileAllocatedSize
            else { continue }
            total += Int64(taille)
        }
        if absente { return .absent }
        if refus { return .accesRefuse }
        if echec { return .illisible }
        return .octets(total)
    }
}
