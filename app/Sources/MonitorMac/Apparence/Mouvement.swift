import SwiftUI

/// Les trois durees d'animation de l'interface (spec §5.6). Chacune rend
/// `nil` quand « Reduire les animations » est actif : le changement est alors
/// instantane.
enum Mouvement {
    /// Arrivee d'une valeur : anneau, barre ou courbe, sans rebond.
    static func valeur(_ reduire: Bool) -> Animation? {
        reduire ? nil : .easeOut(duration: 0.4)
    }

    /// Changement d'onglet : fondu et leger glissement.
    static func onglet(_ reduire: Bool) -> Animation? {
        reduire ? nil : .easeOut(duration: 0.2)
    }

    /// Changement de theme : fondu.
    static func theme(_ reduire: Bool) -> Animation? {
        reduire ? nil : .easeInOut(duration: 0.3)
    }
}
