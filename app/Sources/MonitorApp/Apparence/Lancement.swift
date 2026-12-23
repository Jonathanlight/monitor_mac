import Foundation

/// Regle de fin de l'ecran de lancement (spec logo, decision 2) : il reste
/// le temps reel de la premiere mesure, sans delai artificiel, mais au moins
/// `dureeMin` (pas d'eclair) ; un echec le retire aussitot, pour que le
/// bandeau d'echec du theme se voie ; sans mesure ni echec, il cede la place
/// au squelette du theme au bout de `dureeMax`.
public enum Lancement {
    public static let dureeMin: TimeInterval = 0.8
    public static let dureeMax: TimeInterval = 10

    public static func termine(aMesure: Bool, aEchoue: Bool, ecoule: TimeInterval) -> Bool {
        aEchoue || (aMesure && ecoule >= dureeMin) || ecoule >= dureeMax
    }
}
