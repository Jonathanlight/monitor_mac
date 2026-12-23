import Foundation
import Sparkle

/// Mises a jour par Sparkle : l'appcast du depot GitHub, signe EdDSA, est lu
/// une fois par jour si l'utilisateur le laisse faire (Reglages).
///
/// Sparkle ne demarre que dans le bundle assemble par `make_app.sh`, le seul
/// a porter `SUFeedURL` et la cle publique. Le binaire nu des mesures et des
/// captures n'en a pas : Sparkle y afficherait une erreur au lancement.
@MainActor
final class MiseAJour: ObservableObject {
    private let controleur: SPUStandardUpdaterController?

    init() {
        if Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            controleur = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        } else {
            controleur = nil
        }
    }

    var disponible: Bool { controleur != nil }

    func rechercher() {
        controleur?.checkForUpdates(nil)
    }

    /// Recherche quotidienne. Ecrite dans l'updater et non dans les
    /// preferences : Sparkle replanifie aussitot sa prochaine recherche.
    var automatique: Bool {
        get { controleur?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controleur?.updater.automaticallyChecksForUpdates = newValue
        }
    }
}
