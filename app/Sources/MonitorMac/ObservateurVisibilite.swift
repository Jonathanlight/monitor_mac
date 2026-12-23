import AppKit
import SwiftUI

/// Signale si la fenetre qui le contient est visible a l'ecran : ni reduite
/// dans le Dock, ni masquee (Cmd+H), ni entierement recouverte, selon
/// `NSWindow.occlusionState`. SwiftUI ne le dit pas sur macOS 13 : `scenePhase`
/// reste `.active` derriere une autre fenetre.
///
/// Impose aussi a cette fenetre l'apparence du theme (`apparence`, `nil` pour
/// suivre le systeme) : elle seule, ni les Reglages ni `NSApp`, dont
/// l'apparence effective reste celle du systeme (`ApparenceSysteme`).
///
/// Termine aussi l'application quand cette fenetre se ferme, meme si les
/// Reglages restent ouverts : `applicationShouldTerminateAfterLastWindowClosed`
/// ne joue qu'a la fermeture de la derniere fenetre, et une application sans
/// fenetre de surveillance qui continue de lancer `ps` est le mode de
/// defaillance fondateur du projet (revue finale, C2).
struct ObservateurVisibilite: NSViewRepresentable {
    let apparence: ColorScheme?
    let changement: (Bool) -> Void

    func makeNSView(context: Context) -> VueSonde {
        let vue = VueSonde()
        vue.changement = changement
        vue.apparence = apparence
        return vue
    }

    func updateNSView(_ vue: VueSonde, context: Context) {
        vue.changement = changement
        vue.apparence = apparence
    }

    final class VueSonde: NSView {
        var changement: ((Bool) -> Void)?
        var apparence: ColorScheme? {
            didSet { if apparence != oldValue { imposerApparence() } }
        }

        // Observateur par selecteur : desinscrit automatiquement a la
        // liberation de la vue, sans `deinit` a ecrire.
        override func viewWillMove(toWindow nouvelle: NSWindow?) {
            super.viewWillMove(toWindow: nouvelle)
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.willCloseNotification, object: nil)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            imposerApparence()
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChangee),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
            // Cette fenetre seulement : fermer les Reglages ne termine rien.
            NotificationCenter.default.addObserver(
                self, selector: #selector(fenetreFermee),
                name: NSWindow.willCloseNotification, object: window)
            // Hors de la mise a jour de vue en cours : modifier un `@State`
            // pendant celle-ci est refuse par SwiftUI.
            DispatchQueue.main.async { [weak self] in self?.signaler() }
        }

        @objc private func occlusionChangee(_ notification: Notification) {
            signaler()
        }

        @objc private func fenetreFermee(_ notification: Notification) {
            NSApp.terminate(nil)
        }

        private func imposerApparence() {
            guard let window else { return }
            switch apparence {
            case .dark?: window.appearance = NSAppearance(named: .darkAqua)
            case .light?: window.appearance = NSAppearance(named: .aqua)
            default: window.appearance = nil
            }
        }

        private func signaler() {
            guard let window else { return }
            changement?(window.occlusionState.contains(.visible))
        }
    }
}
