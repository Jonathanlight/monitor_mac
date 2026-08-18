import MonitorApp
import MonitorCore
import SwiftUI

/// Filet de securite pour l'arret du `Sampler`.
///
/// `.onDisappear` sur le contenu de la `WindowGroup` ne se declenche pas de
/// facon fiable a la fermeture sur macOS (constat documente du framework,
/// non reproductible ici faute d'automatisation d'interface disponible dans
/// cet environnement — voir le rapport de la tache 8). `applicationWillTerminate`
/// est le seul point garanti par AppKit avant la fin du processus : il ferme
/// la boucle si `onDisappear` n'a rien fait, sans consequence si les deux
/// se declenchent puisque `stop()` est sans effet une seconde fois.
final class MonitorMacAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct MonitorMacApp: App {
    @StateObject private var sampler = Sampler(source: NativeSource())
    @NSApplicationDelegateAdaptor(MonitorMacAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Monitor Mac") {
            ContentView(sampler: sampler)
                .frame(minWidth: 900, minHeight: 640)
                .onAppear {
                    sampler.start()
                    appDelegate.onTerminate = { sampler.stop() }
                }
                .onDisappear { sampler.stop() }
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @ObservedObject var sampler: Sampler

    var body: some View {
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
