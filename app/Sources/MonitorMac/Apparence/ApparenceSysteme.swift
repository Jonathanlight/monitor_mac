import AppKit
import Combine
import SwiftUI

/// L'apparence du systeme (clair ou sombre), lue sur `NSApp` et non dans
/// l'environnement d'une fenetre : la fenetre principale impose la sienne
/// (A et C toujours sombres, B en Clair ou Sombre), et son `colorScheme` ne
/// dirait alors que ce qu'on lui a impose. B en Auto calcule sa palette
/// depuis ici, sans boucle avec l'apparence de la fenetre ; les vignettes des
/// Reglages aussi, pour montrer chaque theme tel qu'il s'afficherait.
///
/// Seules les fenetres recoivent une apparence (`.preferredColorScheme`) ;
/// celle de `NSApp` reste `nil`, son apparence effective suit donc le
/// systeme.
@MainActor
final class ApparenceSysteme: ObservableObject {
    static let partagee = ApparenceSysteme()

    @Published private(set) var schema: ColorScheme
    private var abonnement: AnyCancellable?

    private init() {
        let application = NSApplication.shared
        schema = Self.schema(application.effectiveAppearance)
        // KVO de `effectiveAppearance` : AppKit le publie sur le fil
        // principal quand l'utilisateur change d'apparence.
        abonnement = application.publisher(for: \.effectiveAppearance)
            .map(Self.schema)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] nouveau in
                MainActor.assumeIsolated { self?.schema = nouveau }
            }
    }

    nonisolated private static func schema(_ apparence: NSAppearance) -> ColorScheme {
        apparence.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}
