import Foundation

/// Ce que l'interface connait du monde. Elle ignore si les chiffres viennent
/// d'un appel systeme, d'un sous-processus ou d'un fichier de test : c'est la
/// seule raison pour laquelle le moteur a pu changer entre deux etapes sans
/// qu'une ligne de vue soit reecrite.
public protocol MetricsSource: Sendable {
    /// - Parameter refreshingProcesses: relancer `ps` ou reutiliser le dernier
    ///   echantillon. Les jauges coutent ~100 ms, `ps` de 250 ms a 1,5 s : les
    ///   deux cadences sont decouplees (spec 16.3), et l'appelant dit laquelle
    ///   il sert. Un conformant incapable de dissocier les deux — `ScriptSource`,
    ///   dont le script fait tout ou rien — ignore le drapeau et rafraichit
    ///   toujours.
    func snapshot(refreshingProcesses: Bool) throws -> Snapshot
}
