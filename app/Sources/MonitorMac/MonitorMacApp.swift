import AppKit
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
///
/// Une exception depuis l'icone de la barre des menus : tant qu'elle est
/// active, c'est elle qui permet de retrouver l'application, et fermer la
/// fenetre n'est plus une terminaison. Le `Sampler` passe alors en mode
/// leger (jauges toutes les 5 s, aucun `ps`) ; `Quitter` reste dans son menu.
final class MonitorMacAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    /// L'icone retiree (Reglages, ou glissee hors de la barre avec Cmd)
    /// alors qu'aucune fenetre n'est ouverte : plus rien ne permettrait de
    /// retrouver l'application, qui continuerait de mesurer pour personne.
    /// Elle quitte. Une fenetre ouverte (les Reglages par exemple) suffit a
    /// l'attendre : sa fermeture, derniere fenetre, terminera.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                // `.accessory` : la fenetre a ete fermee pour l'icone. Au
                // lancement, avant la premiere fenetre, rien a faire.
                guard !BarreDesMenus.active, NSApp.activationPolicy() == .accessory,
                      !NSApp.windows.contains(where: { $0.isVisible || $0.isMiniaturized })
                else { return }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !BarreDesMenus.active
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
    /// L'etat des actions de la Surveillance (tri, arret, purge) : cree ici,
    /// il survit aux changements de theme et d'onglet.
    @StateObject private var etatSurveillance = EtatSurveillance()
    @StateObject private var indicateur = IndicateurBarre()
    @StateObject private var miseAJour = MiseAJour()
    @AppStorage(BarreDesMenus.cle) private var iconeBarre = true
    @NSApplicationDelegateAdaptor(MonitorMacAppDelegate.self) private var appDelegate

    var body: some Scene {
        // `Window`, pas `WindowGroup` : une seule fenetre, garantie par la
        // scene elle-meme (ni Cmd+N, ni onglets de fenetre, ni fusion). La
        // pause d'affichage du `Sampler` est un seul etat ; une seconde
        // fenetre visible aurait pu rester figee pendant que la premiere
        // etait cachee.
        Window("Monitor Mac", id: "principale") {
            ContentView(sampler: sampler, etatSurveillance: etatSurveillance,
                        espaceDisque: espaceDisque, explorateur: explorateur,
                        desinstallation: desinstallation)
                .frame(minWidth: 900, minHeight: 640)
                .onAppear {
                    sampler.apresTour = { [indicateur] in indicateur.recevoir($0) }
                    sampler.modeLeger = false
                    NSApp.setActivationPolicy(.regular)
                    sampler.start()
                    appDelegate.onTerminate = { sampler.stop() }
                }
                .onDisappear {
                    // Fenetre fermee, application restee ouverte pour l'icone.
                    guard BarreDesMenus.active else { return }
                    sampler.modeLeger = true
                    NSApp.setActivationPolicy(.accessory)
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
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                if miseAJour.disponible {
                    Button(tr("Rechercher les mises à jour…", "Check for Updates…")) {
                        miseAJour.rechercher()
                    }
                }
            }
        }

        // Monitor Mac > Reglages… (Cmd+,), page Apparence.
        Settings { ReglagesView(miseAJour: miseAJour) }

        MenuBarExtra(isInserted: $iconeBarre) {
            MenuBarre(indicateur: indicateur, miseAJour: miseAJour)
        } label: {
            EtiquetteBarre(indicateur: indicateur)
        }
    }
}

enum Onglet: Hashable, CaseIterable {
    case surveillance, espaceDisque, explorateur, applications

    var titre: String {
        switch self {
        case .surveillance: return tr("Surveillance", "Monitoring")
        case .espaceDisque: return tr("Espace disque", "Disk Space")
        case .explorateur: return tr("Explorateur", "Explorer")
        case .applications: return tr("Applications", "Apps")
        }
    }

    var symbole: String {
        switch self {
        case .surveillance: return "gauge"
        case .espaceDisque: return "internaldrive"
        case .explorateur: return "folder"
        case .applications: return "app.badge.checkmark"
        }
    }
}

struct ContentView: View {
    // Ni le `Sampler` ni les modeles ne sont observes ici : chacun l'est par
    // la vue de son onglet. Observes a ce niveau, chaque tour de jauge (une
    // fois par seconde) recalculait la fenetre entiere, quatre onglets compris.
    let sampler: Sampler
    let etatSurveillance: EtatSurveillance
    let espaceDisque: EspaceDisqueModele
    let explorateur: ExplorateurModele
    let desinstallation: DesinstallationModele
    @State private var onglet: Onglet = .surveillance
    /// Onglets deja ouverts : un onglet n'est cree qu'a sa premiere ouverture,
    /// comme dans un `TabView` (Espace disque mesure tout le disque a ce
    /// moment-la, pas au lancement).
    @State private var ouverts: Set<Onglet> = [.surveillance]
    @State private var fenetreVisible = true
    /// L'ecran de lancement a fini : il quitte alors la hierarchie, avec la
    /// seule observation du `Sampler` faite hors de ses onglets.
    @State private var lancementFini = false
    // Les reglages bruts, lus a chaque changement (y compris depuis la
    // fenetre des Reglages) ; `ReglagesApparence` y applique les replis.
    @AppStorage(ReglagesApparence.cleTheme) private var themeBrut: String?
    @AppStorage(ReglagesApparence.cleAccent) private var accentBrut: String?
    @AppStorage(ReglagesApparence.cleApparence) private var apparenceBrute: String?
    @AppStorage(ReglagesApparence.cleCouleur) private var couleurBrute: String?
    /// « fr », « en », ou absente pour suivre la langue du systeme.
    @AppStorage(Langue.cle) private var langueBrute: String?
    // L'apparence du systeme, pas celle de cette fenetre : celle-ci est
    // imposee par le theme (voir `ApparenceSysteme`).
    @ObservedObject private var apparenceSysteme = ApparenceSysteme.partagee
    @Environment(\.accessibilityReduceMotion) private var reduireAnimations

    var body: some View {
        let reglages = ReglagesApparence(theme: themeBrut, accent: accentBrut,
                                         apparence: apparenceBrute, couleur: couleurBrute)
        let palette = Palette.pour(reglages, schema: apparenceSysteme.schema)
        // Avant tout texte de cette passe : les presentations et les vues des
        // themes construisent leurs textes avec `tr`, qui lit `courante`.
        let langue = Langue.appliquer(reglage: langueBrute)
        // Pas de `TabView` : sur macOS 26, chaque mise a jour du contenu d'un
        // onglet y laissait des registres de suivi que SwiftUI ne liberait
        // jamais (environ deux par seconde avec la Surveillance ouverte), et
        // chaque rafraichissement coutait un peu plus que le precedent. Le
        // meme contenu hors `TabView` n'en laisse aucun (mesure du 22
        // decembre). Les quatre onglets restent vivants, comme dans un
        // `TabView` : seuls les autres sont masques. Recreer un onglet a
        // chaque retour relancerait son travail de premiere ouverture (la
        // mesure de tout le disque, l'inventaire des apps) et annulerait celui
        // en cours en le quittant.
        //
        // La navigation est l'enveloppe du theme, dessinee en SwiftUI, ni
        // `.toolbar` ni `Picker` segmente : sous l'un ou l'autre, le
        // selecteur d'onglets retombait dans la meme fuite que le `TabView`
        // (registres de suivi jamais liberes a chaque rafraichissement de la
        // fenetre ; mesure du 22 decembre).
        Enveloppe(onglet: onglet, choisir: choisir) {
            ZStack {
                onglet(.surveillance) { SurveillanceView(sampler: sampler, etat: etatSurveillance) }
                onglet(.espaceDisque) { EspaceDisqueView(modele: espaceDisque) }
                onglet(.explorateur) {
                    ExplorateurView(modele: explorateur, ouvrirEspaceDisque: { choisir(.espaceDisque) })
                }
                onglet(.applications) { ApplicationsView(modele: desinstallation) }
            }
        }
        // Le logo couvre la fenetre jusqu'a la premiere mesure (spec logo,
        // decision 2), puis s'efface en fondu, sans fondu avec « Reduire les
        // animations ».
        .overlay {
            if !lancementFini {
                EcranLancement(sampler: sampler) {
                    withAnimation(Mouvement.theme(reduireAnimations)) { lancementFini = true }
                }
                .transition(.opacity)
            }
        }
        .environment(\.palette, palette)
        .environment(\.reglagesApparence, reglages)
        .environment(\.langue, langue)
        .environment(\.fenetreVisible, fenetreVisible)
        .animation(Mouvement.theme(reduireAnimations), value: reglages)
        .background(ObservateurVisibilite { fenetreVisible = $0 })
        // A et C sont toujours sombres : la fenetre (barre de titre, champs
        // et menus standard) l'est aussi. B impose sa variante, ou suit le
        // systeme en Auto. Toujours une valeur, jamais `nil`, qui ne revenait
        // pas toujours au systeme. Par SwiftUI et non `NSWindow.appearance`,
        // que SwiftUI remettait a `nil` a chaque mise a jour de la scene : la
        // barre de titre restait claire et le texte indicatif des champs
        // sombre sur fond sombre (mesure du 23 decembre). Les Reglages
        // imposent la leur (`ReglagesView`).
        .preferredColorScheme(palette.schemaImpose ?? apparenceSysteme.schema)
        .onChange(of: fenetreVisible) { visible in
            JournalAffichage.noter(fenetreVisible: visible)
            ajusterSuspension()
        }
        // Etat de depart, pour le journal de l'affichage (rien ne change
        // sinon : l'affichage part actif).
        .onAppear {
            JournalAffichage.noter(fenetreVisible: fenetreVisible)
            ajusterSuspension()
            demarrerMesureExplorateur()
        }
        .onReceive(explorateur.$phase) { phase in
            if case .termine = phase { JournalAffichage.noterAnalyseTerminee() }
        }
    }

    /// Arguments de lancement de `scripts/mesure-perf.sh --explorateur` :
    /// `-onglet explorateur` ouvre cet onglet (ou tout autre par son nom de
    /// cas, `espaceDisque` par exemple, pour les captures), `-analyseAuLancement
    /// YES` lance la meme analyse que le bouton. Sans eux, rien ne change.
    private func demarrerMesureExplorateur() {
        let defauts = UserDefaults.standard
        if let nom = defauts.string(forKey: "onglet"),
           let cible = Onglet.allCases.first(where: { "\($0)" == nom }) { choisir(cible) }
        if defauts.bool(forKey: "analyseAuLancement") {
            explorateur.analyser()
            JournalAffichage.noterAnalyseDemarree()
        }
    }

    /// Masque sans detruire : l'onglet garde son etat et ses taches, mais ne
    /// recoit ni clic, ni clavier, ni lecture d'ecran.
    @ViewBuilder
    private func onglet<Contenu: View>(_ cible: Onglet,
                                       @ViewBuilder contenu: () -> Contenu) -> some View {
        if ouverts.contains(cible) {
            let actif = onglet == cible
            contenu()
                .opacity(actif ? 1 : 0)
                .offset(y: actif ? 0 : 6)
                .allowsHitTesting(actif)
                .accessibilityHidden(!actif)
                .disabled(!actif)
                // Un onglet masque n'est pas a l'ecran : ses animations
                // continues (squelettes) s'arretent comme fenetre cachee.
                .environment(\.fenetreVisible, fenetreVisible && actif)
        }
    }

    /// Changer d'onglet, le creer s'il est nouveau et reprendre ou suspendre
    /// l'affichage dans la meme transaction : fait apres coup (`onChange`),
    /// un rendu montrait une zone vide, ou la Surveillance avec l'instantane
    /// du moment ou on l'avait quittee. Seul le changement d'onglet est
    /// anime (fondu et leger glissement) : la reprise de l'affichage reste
    /// hors de l'animation, les jauges n'ont pas a glisser pour autant.
    ///
    /// Un champ de texte de l'onglet quitte resterait sinon le premier
    /// repondant : la frappe irait dans un filtre invisible et les fleches
    /// de l'Explorateur resteraient bloquees.
    private func choisir(_ nouveau: Onglet) {
        if nouveau != onglet, let fenetre = NSApp.keyWindow, fenetre.firstResponder is NSText {
            fenetre.makeFirstResponder(nil)
        }
        withAnimation(Mouvement.onglet(reduireAnimations)) {
            ouverts.insert(nouveau)
            onglet = nouveau
        }
        ajusterSuspension()
    }

    /// La collecte continue toujours ; seule la mise a jour de l'ecran
    /// s'arrete quand personne ne peut la voir.
    private func ajusterSuspension() {
        sampler.affichageSuspendu = !(fenetreVisible && onglet == .surveillance)
        JournalAffichage.noter(suspendu: sampler.affichageSuspendu)
    }
}

/// Avec l'argument `-journalAffichage YES`, ecrit sur la sortie d'erreur
/// chaque changement de la pause d'affichage (`affichage: suspendu` ou
/// `affichage: actif`). `scripts/mesure-perf.sh` s'en sert pour refuser une
/// mesure prise fenetre cachee, ou la consommation tombe d'elle-meme.
@MainActor
enum JournalAffichage {
    private static let actif = UserDefaults.standard.bool(forKey: "journalAffichage")
    private static var dernier: Bool?

    static func noter(suspendu: Bool) {
        guard actif, suspendu != dernier else { return }
        dernier = suspendu
        ecrire("affichage: \(suspendu ? "suspendu" : "actif")")
    }

    /// `fenetre: cachee` / `fenetre: visible` : sur l'Explorateur,
    /// l'affichage de la Surveillance est toujours suspendu ; c'est la
    /// visibilite de la fenetre qui dit si la mesure vaut quelque chose.
    static func noter(fenetreVisible: Bool) {
        ecrire("fenetre: \(fenetreVisible ? "visible" : "cachee")")
    }

    /// `analyse: demarree`, quand `-analyseAuLancement YES` l'a lancee :
    /// le script y releve le temps CPU de depart.
    static func noterAnalyseDemarree() {
        ecrire("analyse: demarree")
    }

    /// `analyse: terminee`, quand l'Explorateur a fini son parcours.
    static func noterAnalyseTerminee() {
        ecrire("analyse: terminee")
    }

    private static func ecrire(_ ligne: String) {
        guard actif else { return }
        FileHandle.standardError.write(Data((ligne + "\n").utf8))
    }
}
