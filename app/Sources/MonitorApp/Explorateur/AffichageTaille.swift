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
}
