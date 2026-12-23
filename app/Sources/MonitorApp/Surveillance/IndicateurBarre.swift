import Foundation
import MonitorCore

/// Ce que montre l'icone de la barre des menus : le CPU, la memoire et un
/// verdict tire des seules jauges.
///
/// Le verdict de la fenetre compte aussi les processus coupables. Fenetre
/// fermee, leur liste n'est plus relevee (mode leger du `Sampler`), et une
/// liste vieille de plusieurs minutes ne peut pas designer un coupable
/// maintenant. L'icone ecarte donc les diagnostics de processus, fenetre
/// ouverte comme fermee : elle ne change pas d'avis a la fermeture.
@MainActor
public final class IndicateurBarre: ObservableObject {

    public struct Etat: Equatable, Sendable {
        /// `nil` : mesure absente ou dernier tour en echec, affiche « — ».
        public let cpu: Int?
        public let memoire: Int?
        public let verdict: VerdictLabel?

        public static let vide = Etat(cpu: nil, memoire: nil, verdict: nil)
    }

    /// Ne change que si ce qui s'affiche change : l'icone n'est pas
    /// redessinee a chaque tour pour rien.
    @Published public private(set) var etat = Etat.vide

    public init() {}

    /// Un tour de jauge : l'instantane, ou `nil` quand la mesure a echoue.
    /// Un echec efface les chiffres plutot que de laisser l'ancien etat
    /// passer pour l'etat present.
    public func recevoir(_ snapshot: Snapshot?) {
        let nouvel = Self.etat(snapshot)
        if nouvel != etat { etat = nouvel }
    }

    /// Les diagnostics qui dependent de la liste des processus.
    static let codesProcessus: Set<String> = ["guilty_procs", "procs_unavailable"]

    static func etat(_ snapshot: Snapshot?) -> Etat {
        guard let snapshot else { return .vide }
        let severite = snapshot.diagnostics
            .filter { !codesProcessus.contains($0.code) }
            .map(\.severity).max() ?? 0
        return Etat(cpu: snapshot.cpu.map { Int($0.busy.rounded()) },
                    memoire: snapshot.memory?.percent,
                    verdict: VerdictLabel(level: severite))
    }
}
