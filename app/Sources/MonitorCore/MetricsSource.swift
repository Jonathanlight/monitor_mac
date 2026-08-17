import Foundation

/// Ce que l'interface connait du monde. Elle ignore si les chiffres viennent
/// d'un appel systeme, d'un sous-processus ou d'un fichier de test : c'est la
/// seule raison pour laquelle le moteur a pu changer entre deux etapes sans
/// qu'une ligne de vue soit reecrite.
public protocol MetricsSource: Sendable {
    func snapshot() throws -> Snapshot
}
