import Foundation

public enum GenreNoeud: Equatable, Sendable { case dossier, paquet, fichier, autres(nombre: Int), nuage }
public enum EtatNoeud: Equatable, Sendable { case complet, enCours, incomplet, accesRefuse, illisible }

/// Noeud de l'arbre de l'explorateur de disque.
public struct Noeud: Identifiable, Equatable, Sendable {
    public let id: String          // chemin normalise ; pour « autres » : chemin du parent + "#autres"
    public let url: URL
    public let nom: String
    public let genre: GenreNoeud
    public var taille: Int64
    public var etat: EtatNoeud
    public var minimum: Bool       // vrai si ce noeud ou un descendant n'est pas `.complet`
    public var enfants: [Noeud]    // tries par taille decroissante ; vide hors .dossier

    public init(id: String, url: URL, nom: String, genre: GenreNoeud, taille: Int64,
                etat: EtatNoeud, minimum: Bool, enfants: [Noeud]) {
        self.id = id; self.url = url; self.nom = nom; self.genre = genre
        self.taille = taille; self.etat = etat; self.minimum = minimum; self.enfants = enfants
    }

    public var estNavigable: Bool {
        guard genre == .dossier, !enfants.isEmpty else { return false }
        return etat == .complet || etat == .incomplet
    }

    public func descendant(chemin ids: [String]) -> Noeud? {
        guard let premier = ids.first else { return self }
        guard let enfant = enfants.first(where: { $0.id == premier }) else { return nil }
        return enfant.descendant(chemin: Array(ids.dropFirst()))
    }

    /// Retire le descendant `id`, soustrait sa taille de chaque ancetre ; rend la taille retiree.
    @discardableResult
    public mutating func retirer(id cible: String) -> Int64? {
        if let i = enfants.firstIndex(where: { $0.id == cible }) {
            let retiree = enfants[i].taille
            enfants.remove(at: i)
            taille -= retiree
            trierEnfants()
            recalculerMinimum()
            return retiree
        }
        for i in enfants.indices {
            if let retiree = enfants[i].retirer(id: cible) {
                taille -= retiree
                trierEnfants()
                recalculerMinimum()
                return retiree
            }
        }
        return nil
    }

    /// Remplace l'enfant direct de meme id (publication au fil de l'eau), re-trie, recalcule taille et minimum.
    /// Attention : un id inconnu est AJOUTE ; l'appelant doit ecarter les publications perimees.
    public mutating func remplacerEnfant(_ enfant: Noeud) {
        if let i = enfants.firstIndex(where: { $0.id == enfant.id }) {
            enfants[i] = enfant
        } else {
            enfants.append(enfant)
        }
        trierEnfants()
        taille = enfants.reduce(0) { $0 + $1.taille }
        recalculerMinimum()
    }

    /// Construit un noeud a partir de ses enfants : somme des tailles, tri, minimum.
    static func assembler(id: String, url: URL, nom: String, genre: GenreNoeud,
                          etat: EtatNoeud, enfants: [Noeud]) -> Noeud {
        var n = Noeud(id: id, url: url, nom: nom, genre: genre,
                      taille: enfants.reduce(0) { $0 + $1.taille },
                      etat: etat, minimum: false, enfants: enfants)
        n.trierEnfants()
        n.recalculerMinimum()
        return n
    }

    /// Ordre deterministe : taille decroissante, puis nom croissant.
    static func precede(_ a: Noeud, _ b: Noeud) -> Bool {
        a.taille != b.taille ? a.taille > b.taille : a.nom < b.nom
    }

    private mutating func trierEnfants() {
        enfants.sort(by: Noeud.precede)
    }

    private mutating func recalculerMinimum() {
        minimum = etat != .complet || enfants.contains(where: \.minimum)
    }
}
