import MonitorApp
import MonitorCore
import SwiftUI

/// Point d'arret unique du `Sampler`.
///
/// `.onDisappear` sur le contenu de la `WindowGroup` a ete retire a la revue
/// finale (C2) : depuis que fermer la derniere fenetre termine l'application,
/// il etait redondant — et avec une seconde fenetre, franchement nuisible,
/// puisqu'il arretait les horloges partagees a la fermeture de l'une d'elles.
/// Cmd+N est desormais desactive (voir `body`), les deux vont ensemble.
/// `applicationWillTerminate`
/// est garanti par AppKit avant la fin du processus, mais seulement a la
/// terminaison — pas a la fermeture de la fenetre. Sans
/// `applicationShouldTerminateAfterLastWindowClosed`, fermer l'unique
/// fenetre de cet utilitaire laisserait l'application vivante sans fenetre
/// ni icone de barre de menus pour la retrouver, et le `Sampler` pourrait
/// continuer de lancer `ps` indefiniment derriere une fenetre que
/// l'utilisateur croit fermee — le mauvais sens de l'erreur pour un
/// moniteur cense tourner des heures. En rendant vrai ce declencheur, la
/// fermeture de la derniere fenetre devient une vraie terminaison : les
/// deux chemins de sortie (Cmd+Q / menu Quitter, et fermeture de fenetre)
/// convergent vers ce seul point d'arret, `applicationWillTerminate`.
final class MonitorMacAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct MonitorMacApp: App {
    @StateObject private var sampler = Sampler(source: NativeSource())
    @StateObject private var espaceDisque = EspaceDisqueModele(
        catalogue: Catalogue.standard(home: URL(fileURLWithPath: NSHomeDirectory())))
    @StateObject private var explorateur = ExplorateurModele()
    @StateObject private var desinstallation = DesinstallationModele()
    @NSApplicationDelegateAdaptor(MonitorMacAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Monitor Mac") {
            ContentView(sampler: sampler, espaceDisque: espaceDisque, explorateur: explorateur,
                        desinstallation: desinstallation)
                .frame(minWidth: 900, minHeight: 640)
                .onAppear {
                    sampler.start()
                    appDelegate.onTerminate = { sampler.stop() }
                }
        }
        .windowResizability(.contentMinSize)
        // Fichier > Nouvelle fenetre (Cmd+N) est offert par defaut par
        // `WindowGroup`, alors que le `Sampler` est un `@StateObject` de
        // l'`App`, donc partage par toutes les fenetres. Ouvrir une seconde
        // fenetre puis en fermer une arretait les horloges pendant que la
        // fenetre restante continuait d'afficher le dernier instantane : sans
        // bandeau d'erreur, sans age qui augmente, sans aucun moyen de
        // redemarrer. Un moniteur qui a cesse de mesurer en pretendant mesurer
        // — le mode de defaillance fondateur de ce projet, reproduit dans son
        // propre outil (revue finale, C2). Cet utilitaire est a fenetre
        // unique ; le menu doit le dire.
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

enum Onglet: Hashable { case surveillance, espaceDisque, explorateur, applications }

struct ContentView: View {
    @ObservedObject var sampler: Sampler
    @ObservedObject var espaceDisque: EspaceDisqueModele
    @ObservedObject var explorateur: ExplorateurModele
    @ObservedObject var desinstallation: DesinstallationModele
    @State private var onglet: Onglet = .surveillance

    var body: some View {
        TabView(selection: $onglet) {
            surveillance
                .tabItem { Label("Surveillance", systemImage: "gauge") }
                .tag(Onglet.surveillance)
            EspaceDisqueView(modele: espaceDisque)
                .tabItem { Label("Espace disque", systemImage: "internaldrive") }
                .tag(Onglet.espaceDisque)
            ExplorateurView(modele: explorateur, ouvrirEspaceDisque: { onglet = .espaceDisque })
                .tabItem { Label("Explorateur", systemImage: "folder") }
                .tag(Onglet.explorateur)
            ApplicationsView(modele: desinstallation)
                .tabItem { Label("Applications", systemImage: "app.badge.checkmark") }
                .tag(Onglet.applications)
        }
    }

    private var surveillance: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snap = sampler.latest {
                GaugesView(snapshot: snap,
                           cpu: sampler.cpuHistory,
                           mem: sampler.memHistory,
                           load: sampler.loadHistory,
                           swap: sampler.swapHistory,
                           throttle: sampler.throttleHistory)
                Divider()
                DiagnosticView(verdict: snap.verdict, diagnostics: snap.diagnostics)
                Divider()
                ProcessListView(snapshot: snap)
                Divider()
                ActionBarView()
            } else {
                // Premier instantane : les compteurs CPU ont besoin d'une
                // reference precedente, il n'y a rien a montrer avant.
                ProgressView("Première mesure…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let erreur = sampler.lastError {
                Text("Dernière mesure en échec : \(erreur)")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
            }
        }
        .padding(.vertical)
    }
}
