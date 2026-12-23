import AppKit
import SwiftUI

/// Signale si la fenetre qui le contient est visible a l'ecran : ni reduite
/// dans le Dock, ni masquee (Cmd+H), ni entierement recouverte, selon
/// `NSWindow.occlusionState`. SwiftUI ne le dit pas sur macOS 13 : `scenePhase`
/// reste `.active` derriere une autre fenetre.
///
/// Termine aussi l'application quand cette fenetre se ferme, meme si les
/// Reglages restent ouverts : `applicationShouldTerminateAfterLastWindowClosed`
/// ne joue qu'a la fermeture de la derniere fenetre, et une application sans
/// fenetre de surveillance qui continue de lancer `ps` est le mode de
/// defaillance fondateur du projet (revue finale, C2). Sauf quand l'icone
/// de la barre des menus est active : l'application reste alors ouverte pour
/// elle, en mode leger, sans aucun `ps` (`BarreDesMenus`).
struct ObservateurVisibilite: NSViewRepresentable {
    let changement: (Bool) -> Void

    func makeNSView(context: Context) -> VueSonde {
        let vue = VueSonde()
        vue.changement = changement
        return vue
    }

    func updateNSView(_ vue: VueSonde, context: Context) {
        vue.changement = changement
    }

    final class VueSonde: NSView {
        var changement: ((Bool) -> Void)?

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
            guard !BarreDesMenus.active else { return }
            NSApp.terminate(nil)
        }

        private func signaler() {
            guard let window else { return }
            changement?(window.occlusionState.contains(.visible))
        }
    }
}
