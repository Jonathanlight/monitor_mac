import Foundation
import MonitorCore

/// Pourquoi un element ne peut pas etre jete depuis l'explorateur.
public enum RaisonProtection: Equatable, Sendable {
    case racine, dossierStandard, library, elementCache, bibliotheque, regroupement, nuage, parcoursEnCours, horsRacine

    public var explication: String {
        switch self {
        case .racine: return tr("Votre dossier personnel : ouvrez-le pour choisir ce qu'il contient.",
               "Your home folder: open it to choose what to remove.")
        case .dossierStandard: return tr("Dossier système de votre compte : videz-en le contenu.",
               "A standard folder in your account: empty its contents instead.")
        case .library: return tr("Dossier de réglages et de données des applications : supprimez plutôt un élément précis à l'intérieur.",
               "Settings and data folder for your apps: remove a specific item inside it instead.")
        case .elementCache: return tr("Élément caché de votre compte (clés, réglages) : il n'est pas supprimable depuis cette fenêtre.",
               "Hidden item in your account (keys, settings): it can’t be removed from this window.")
        case .bibliotheque: return tr("Bibliothèque d'une application (Photos, Musique, TV) : gérez-la depuis l'application.",
               "An app library (Photos, Music, TV): manage it from the app.")
        case .regroupement: return tr("Regroupement de petits éléments : ouvrez le dossier parent pour les voir un par un.",
               "A group of small items: open the parent folder to see them one by one.")
        case .nuage: return tr("Fichier stocké dans le nuage : il n'occupe pas d'espace local.",
               "File stored in the cloud: it doesn’t use local space.")
        case .parcoursEnCours: return tr("Mesure en cours : patientez avant de supprimer.",
               "Measuring: wait before deleting.")
        case .horsRacine: return tr("Hors de votre dossier personnel.",
               "Outside your home folder.")
        }
    }
}

public enum ActionPermise: Equatable, Sendable {
    case corbeille
    case afficherSeulement(RaisonProtection)
    case gereParCatalogue
}

/// Decide ce que l'on peut faire d'un noeud : le jeter, le montrer seulement, ou le laisser au catalogue.
public struct PolitiqueExplorateur: Sendable {
    public static let dossiersStandard: Set<String> = ["Library", "Desktop", "Documents", "Downloads",
                                                       "Movies", "Music", "Pictures", "Public", "Applications"]
    public static let bibliotheques: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary"]

    private let racine: String
    private let racinesCatalogue: Set<String>
    private let racineLexicale: String
    private let racinesCatalogueLexicales: Set<String>

    public init(racine: URL, racinesCatalogue: [URL]) {
        self.racine = CheminsEspaceDisque.normalise(racine)
        self.racinesCatalogue = Set(racinesCatalogue.map(CheminsEspaceDisque.normalise))
        self.racineLexicale = racine.standardizedFileURL.path
        self.racinesCatalogueLexicales = Set(racinesCatalogue.map { $0.standardizedFileURL.path })
    }

    public func action(pour noeud: Noeud) -> ActionPermise {
        switch noeud.genre {
        case .autres: return .afficherSeulement(.regroupement)
        case .nuage: return .afficherSeulement(.nuage)
        default: break
        }
        // Les regles s'appliquent au chemin tel que donne et au chemin resolu :
        // un lien symbolique ne doit pas faire perdre la protection.
        let lexical = evaluer(noeud, chemin: noeud.url.standardizedFileURL.path,
                              racine: racineLexicale, catalogue: racinesCatalogueLexicales)
        let resolu = evaluer(noeud, chemin: CheminsEspaceDisque.normalise(noeud.url),
                             racine: racine, catalogue: racinesCatalogue)
        let horsRacine = ActionPermise.afficherSeulement(.horsRacine)
        if lexical != .corbeille, lexical != horsRacine { return lexical }
        if resolu != .corbeille, resolu != horsRacine { return resolu }
        // Un lien situe sous la racine reste jetable meme s'il pointe ailleurs.
        return lexical
    }

    private func evaluer(_ noeud: Noeud, chemin: String, racine: String,
                         catalogue: Set<String>) -> ActionPermise {
        if catalogue.contains(chemin) { return .gereParCatalogue }
        if chemin == racine { return .afficherSeulement(.racine) }
        let prefixe = racine.hasSuffix("/") ? racine : racine + "/"
        guard chemin.hasPrefix(prefixe) else { return .afficherSeulement(.horsRacine) }
        let relatif = chemin.dropFirst(prefixe.count).split(separator: "/").map(String.init)
        if let premier = relatif.first {
            if relatif.count == 1 {
                if Self.dossiersStandard.contains(premier) { return .afficherSeulement(.dossierStandard) }
                if premier.hasPrefix(".") { return .afficherSeulement(.elementCache) }
            }
            // Library et un niveau dessous : proteges ; plus profond, jetable.
            if premier == "Library", relatif.count <= 2 { return .afficherSeulement(.library) }
        }
        if Self.bibliotheques.contains(noeud.url.pathExtension.lowercased()) {
            return .afficherSeulement(.bibliotheque)
        }
        return .corbeille
    }
}
