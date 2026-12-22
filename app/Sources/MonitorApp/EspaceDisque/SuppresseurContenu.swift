import Foundation

/// Supprime le contenu (pas la racine) de dossiers, en epargnant les
/// exclusions. Ne suit jamais un lien symbolique : le lien est supprime, pas
/// sa cible. A appeler hors du fil principal.
///
/// Opportuniste element par element : un fichier verrouille est saute, les
/// autres sont supprimes. Une racine absente n'est pas une erreur.
public struct SuppresseurContenu: Sendable {

    public init() {}

    /// Rend les octets liberes (avant - apres, mesures). Leve l'erreur
    /// systeme si le contenu d'une racine existante n'a pas pu etre liste :
    /// rendre 0 ferait afficher un succes apres une action ratee (Ruling 32).
    @discardableResult
    public func vider(racines: [URL], exclusions: [URL]) throws -> Int64 {
        let fm = FileManager.default
        // Tout est liste avant de supprimer quoi que ce soit : un echec
        // global ne laisse pas un vidage a moitie fait.
        var listes: [[URL]] = []
        for racine in racines {
            do {
                listes.append(try fm.contentsOfDirectory(at: racine,
                                                         includingPropertiesForKeys: nil))
            } catch {
                if CheminsEspaceDisque.est(error, absente: true) { continue }
                throw error
            }
        }
        let exclues = Set(exclusions.map(CheminsEspaceDisque.normalise))
        let mesureur = MesureurOccupe()
        let avant = Self.octets(mesureur.mesurer(racines: racines, exclusions: exclusions))
        for contenu in listes {
            for element in contenu { supprimer(element, exclues: exclues) }
        }
        let apres = Self.octets(mesureur.mesurer(racines: racines, exclusions: exclusions))
        return max(0, avant - apres)
    }

    private static func octets(_ m: MesureOccupe) -> Int64 {
        if case .octets(let n) = m { return n }
        return 0
    }

    private func supprimer(_ element: URL, exclues: Set<String>) {
        let fm = FileManager.default
        let chemin = CheminsEspaceDisque.normalise(element)
        if exclues.contains(chemin) { return }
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
