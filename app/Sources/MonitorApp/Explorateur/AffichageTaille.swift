import Foundation

/// Texte affiche pour la taille d'un noeud : une mesure absente n'est jamais un nombre.
public enum AffichageTaille {
    /// Lecture seule apres creation : partage sans risque.
    nonisolated(unsafe) private static let formateur: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f
    }()

    /// Noeud jamais mesure (ex. dossier de premier niveau non demarre avant l'arret).
    public static func estNonMesure(_ noeud: Noeud) -> Bool {
        noeud.etat == .incomplet && noeud.taille == 0 && noeud.enfants.isEmpty
    }

    public static func texte(pour noeud: Noeud) -> String {
        switch noeud.etat {
        case .enCours: return "Mesure en cours…"
        case .accesRefuse: return "Accès refusé par macOS"
        case .illisible: return "Taille inconnue"
        case .complet, .incomplet: break
        }
        if noeud.genre == .nuage { return "Stockage en ligne — non analysé" }
        if estNonMesure(noeud) { return "Non mesuré" }
        let texte = formateur.string(fromByteCount: noeud.taille)
        return noeud.minimum ? "≥ " + texte : texte
    }

    /// Taille d'un `node_modules` releve : « ≥ X » tant qu'il n'est pas complet.
    public static func texte(pour dossier: DossierNodeModules) -> String {
        let texte = formateur.string(fromByteCount: dossier.taille)
        return dossier.complet ? texte : "≥ " + texte
    }

    /// Taille brute formatee (sans « ≥ »), pour les totaux de jetables.
    public static func texte(octets: Int64) -> String {
        formateur.string(fromByteCount: octets)
    }

    /// Chemin du projet relatif a la racine d'analyse, sans le `/node_modules` final.
    public static func cheminProjet(id: String, racineId: String?) -> String {
        var chemin = id
        if let racineId {
            let prefixe = racineId.hasSuffix("/") ? racineId : racineId + "/"
            if chemin.hasPrefix(prefixe) { chemin = String(chemin.dropFirst(prefixe.count)) }
        }
        if chemin.hasSuffix("/node_modules") { chemin = String(chemin.dropLast("/node_modules".count)) }
        else if chemin == "node_modules" { chemin = "" }
        return chemin.isEmpty ? "~" : chemin
    }

    /// Titre de confirmation de « Tout mettre a la Corbeille » : accord en nombre.
    public static func titreTout(nombre: Int, octets: Int64) -> String {
        let dossiers = nombre == 1 ? "1 dossier" : "\(nombre) dossiers"
        return "Mettre \(dossiers) node_modules (\(texte(octets: octets))) à la Corbeille ?"
    }

    /// Libelle du bouton d'en-tete ; sans taille si le total jetable est nul, et avec le
    /// nombre de dossiers complets quand certains sont partiels.
    public static func libelleNodeModules(nombre: Int, octets: Int64, complets: Int? = nil) -> String {
        let compte: String
        if let complets, complets < nombre {
            compte = "\(nombre), dont \(complets) complet" + (complets > 1 ? "s" : "")
        } else {
            compte = "\(nombre)"
        }
        return octets == 0 ? "node_modules (\(compte))" : "node_modules (\(compte)) — " + texte(octets: octets)
    }
}
