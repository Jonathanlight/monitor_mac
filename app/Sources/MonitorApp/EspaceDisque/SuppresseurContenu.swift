import Foundation
import MonitorCore

/// Supprime le contenu (pas la racine) de dossiers, en epargnant les
/// exclusions. Ne suit jamais un lien symbolique, racine comprise : le lien
/// est supprime, pas sa cible. A appeler hors du fil principal.
///
/// Opportuniste element par element : un fichier verrouille est saute, les
/// autres sont supprimes. Une racine absente n'est pas une erreur. Une racine
/// egale a une exclusion, ou dans une exclusion, n'est pas touchee.
public struct SuppresseurContenu: Sendable {

    public enum Echec: Error, Equatable, Sendable {
        /// Une racine est un lien symbolique : refusee avant toute suppression.
        case racineLienSymbolique(String)
        /// Mesure avant ou apres impossible. Si elle echoue apres, la
        /// suppression a pu avoir lieu mais le volume libere est inconnu ;
        /// jamais converti en nombre.
        case mesureImpossible
    }

    public init() {}

    /// Rend les octets liberes (avant - apres, mesures). Leve l'erreur
    /// systeme si le contenu d'une racine existante n'a pas pu etre liste, et
    /// `Echec.racineLienSymbolique` si une racine est un lien (dans les deux
    /// cas rien n'a ete supprime). Leve `Echec.mesureImpossible` si une mesure
    /// n'est pas des octets : apres suppression, le contenu a pu etre efface
    /// mais le montant est inconnu.
    @discardableResult
    public func vider(racines: [URL], exclusions: [URL]) throws -> Int64 {
        let fm = FileManager.default
        let exclues = Set(exclusions.map(CheminsEspaceDisque.normalise))
        // Tout est liste avant de supprimer quoi que ce soit : un echec
        // global ne laisse pas un vidage a moitie fait.
        var listes: [[URL]] = []
        for racine in racines {
            if CheminsEspaceDisque.estCouvert(CheminsEspaceDisque.normalise(racine), par: exclues) {
                continue
            }
            // Controle sur l'URL telle que donnee, avant toute resolution.
            if CheminsEspaceDisque.estLienSymbolique(racine) {
                throw Echec.racineLienSymbolique(racine.path)
            }
            do {
                listes.append(try fm.contentsOfDirectory(at: racine,
                                                         includingPropertiesForKeys: nil))
            } catch {
                if CheminsEspaceDisque.est(error, absente: true) { continue }
                throw error
            }
        }
        if listes.isEmpty { return 0 }
        let mesureur = MesureurOccupe()
        guard case .octets(let avant) = mesureur.mesurer(racines: racines, exclusions: exclusions)
        else { throw Echec.mesureImpossible }
        for contenu in listes {
            for element in contenu { supprimer(element, exclues: exclues) }
        }
        guard case .octets(let apres) = mesureur.mesurer(racines: racines, exclusions: exclusions)
        else { throw Echec.mesureImpossible }
        return max(0, avant - apres)
    }

    private func supprimer(_ element: URL, exclues: Set<String>) {
        let fm = FileManager.default
        let chemin = CheminsEspaceDisque.normalise(element)
        // Deuxieme garde : jamais toucher ce qui est couvert par une exclusion.
        if CheminsEspaceDisque.estCouvert(chemin, par: exclues) { return }
        let valeurs = try? element.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let vraiDossier = valeurs?.isDirectory == true && valeurs?.isSymbolicLink != true
        if vraiDossier, exclues.contains(where: { $0.hasPrefix(chemin + "/") }) {
            // Une exclusion vit dedans : on vide autour d'elle, le dossier reste.
            if let enfants = try? fm.contentsOfDirectory(at: element, includingPropertiesForKeys: nil) {
                for enfant in enfants { supprimer(enfant, exclues: exclues) }
            }
            return
        }
        try? fm.removeItem(at: element)
    }
}

extension SuppresseurContenu.Echec: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .racineLienSymbolique(let chemin):
            return tr("« \(chemin) » est un lien symbolique : rien n'a été supprimé.", "“\(chemin)” is a symbolic link: nothing was deleted.")
        case .mesureImpossible:
            return tr("le contenu a peut-être été supprimé, mais l'espace libéré n'a pas pu être mesuré.", "the contents may have been deleted, but the space freed could not be measured.")
        }
    }
}
