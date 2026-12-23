import Foundation

/// Une reponse couteuse a obtenir (un sous-processus) et lente a changer,
/// gardee pendant `duree`. Un echec (`nil`) n'est jamais garde : la question
/// est reposee au tour suivant, pour qu'une mesure absente ne le reste pas
/// trente secondes de plus.
///
/// Sans verrou : un seul appelant, comme `NativeSource.previousTicks`.
struct ReponseMemorisee<Valeur> {
    let duree: TimeInterval
    private var valeur: Valeur?
    private var obtenueLe: Date?

    init(duree: TimeInterval) {
        self.duree = duree
    }

    mutating func lire(maintenant: Date = Date(), obtenir: () -> Valeur?) -> Valeur? {
        if let valeur, let obtenueLe,
           maintenant.timeIntervalSince(obtenueLe) < duree,
           maintenant >= obtenueLe {
            return valeur
        }
        valeur = obtenir()
        obtenueLe = valeur == nil ? nil : maintenant
        return valeur
    }
}
