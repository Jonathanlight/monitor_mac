import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// L'icone de la barre des menus : le CPU en chiffres, une aiguille qui suit
/// le verdict des jauges, et un menu pour rouvrir la fenetre.
///
/// Fenetre fermee, l'application reste ouverte pour elle, sans icone dans le
/// Dock, et le `Sampler` passe en mode leger. Desactivee dans les Reglages,
/// fermer la fenetre quitte l'application comme avant.
enum BarreDesMenus {
    static let cle = "iconeBarreMenus"

    /// Active par defaut : la cle absente vaut vrai. `bool(forKey:)` lit
    /// aussi la chaine « NO » d'un argument de lancement, comme `@AppStorage`.
    static var active: Bool {
        let defauts = UserDefaults.standard
        return defauts.object(forKey: cle) == nil || defauts.bool(forKey: cle)
    }

    /// Une aiguille par niveau de verdict ; sans mesure, le cadran vide.
    static func symbole(_ verdict: VerdictLabel?) -> String {
        switch verdict {
        case .sain?: return "gauge.with.dots.needle.0percent"
        case .correct?: return "gauge.with.dots.needle.33percent"
        case .tendu?: return "gauge.with.dots.needle.67percent"
        case .surcharge?: return "gauge.with.dots.needle.100percent"
        case nil: return "gauge.with.dots.needle.bottom.0percent"
        }
    }

    /// « 12 % », ou le tiret d'une mesure absente.
    static func texte(_ valeur: Int?) -> String {
        valeur.map { "\($0) %" } ?? "—"
    }
}

/// Ce qui s'affiche dans la barre des menus. Seule cette vue observe
/// l'indicateur, qui ne publie que quand le chiffre arrondi ou le verdict
/// change.
struct EtiquetteBarre: View {
    @ObservedObject var indicateur: IndicateurBarre

    var body: some View {
        let etat = indicateur.etat
        HStack(spacing: 3) {
            Image(systemName: BarreDesMenus.symbole(etat.verdict))
            Text(BarreDesMenus.texte(etat.cpu)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monitor Mac, CPU \(BarreDesMenus.texte(etat.cpu))")
    }
}

/// Le menu de l'icone.
struct MenuBarre: View {
    @ObservedObject var indicateur: IndicateurBarre
    @ObservedObject var miseAJour: MiseAJour
    @AppStorage(Langue.cle) private var langue: String?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Le menu peut s'ouvrir fenetre fermee : il pose la langue lui-meme.
        let _ = Langue.appliquer(reglage: langue)
        let etat = indicateur.etat
        Text(etat.verdict.map { tr("État : \($0.libelle)", "Status: \($0.libelle)") }
             ?? tr("Mesure indisponible", "No measurement"))
        Text(tr("CPU \(BarreDesMenus.texte(etat.cpu)) · Mémoire \(BarreDesMenus.texte(etat.memoire))",
                "CPU \(BarreDesMenus.texte(etat.cpu)) · Memory \(BarreDesMenus.texte(etat.memoire))"))
        Divider()
        Button(tr("Ouvrir Monitor Mac", "Open Monitor Mac")) {
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "principale")
            NSApp.activate(ignoringOtherApps: true)
        }
        if miseAJour.disponible {
            Button(tr("Rechercher les mises à jour…", "Check for Updates…")) {
                NSApp.activate(ignoringOtherApps: true)
                miseAJour.rechercher()
            }
        }
        Divider()
        Button(tr("Quitter Monitor Mac", "Quit Monitor Mac")) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
