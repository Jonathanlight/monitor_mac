import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// Onglet Applications : la seule vue qui observe le modele.
///
/// Elle construit la presentation (une fois par publication du modele) et la
/// passe, en valeur, a la vue du theme : la liste des apps installees a
/// gauche (par taille), le detail de l'app choisie a droite (traces, cases,
/// tailles, bouton). Elle garde ce qui doit survivre a un changement de theme
/// (le filtre, la confirmation), lance l'inventaire une fois, pose une seule
/// fois la confirmation et porte la navigation au clavier (fleches haut et
/// bas dans la liste) (spec étape 2 §4.2, §4.3).
///
/// Tout va a la Corbeille ; la confirmation le dit, avec le mot de passe des
/// elements systeme et les services actifs jusqu'au redemarrage. Le bilan
/// remplace le bouton apres l'action ; « desinstallee » n'apparait que si le
/// bilan est complet.
struct ApplicationsView: View {
    @ObservedObject var modele: DesinstallationModele
    /// Premiere apparition seulement : changer d'onglet ne relance pas l'inventaire.
    @State private var aCharge = false
    @State private var filtre = ""
    /// App dont la desinstallation attend confirmation. La confirmation ne
    /// vaut que pour elle : si la selection change (autre choix, ou un
    /// `charger()` en vol qui la retire), elle tombe au lieu de se rouvrir
    /// sur une autre app.
    @State private var aDesinstaller: String?

    @Environment(\.reglagesApparence) private var reglages
    @Environment(\.langue) private var langue
    /// Faux quand l'onglet est masque : le clavier ne va qu'a l'onglet affiche.
    @Environment(\.isEnabled) private var actif

    var body: some View {
        let p = PresentationApplications(modele: modele, filtre: filtre)
        let actions = ActionsApplications(
            choisir: choisir,
            basculer: { id in
                guard !modele.enCours else { return }
                if modele.cochees.contains(id) { modele.cochees.remove(id) } else { modele.cochees.insert(id) }
            },
            relire: { Task { await modele.charger() } },
            desinstaller: {
                if p.detail?.peutDesinstaller == true { aDesinstaller = modele.selection }
            },
            fermerIssue: { modele.fermerIssue() },
            ouvrirReglagesAcces: {
                if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
            })
        Group {
            switch reglages.theme {
            case .cartesSombres: ApplicationsCartes(p: p, filtre: $filtre, actions: actions)
            case .clairEpure: ApplicationsClair(p: p, filtre: $filtre, actions: actions)
            case .consoleNeon: ApplicationsConsole(p: p, filtre: $filtre, actions: actions)
            }
        }
        // Recreee au changement de langue, sous l'etat garde ici.
        .id(langue)
        .background(ClavierListe(actif: actif && !p.enCours && !p.lignes.isEmpty) { toucher($0, p) })
        .onChange(of: modele.selection) { _ in aDesinstaller = nil }
        .task {
            guard !aCharge else { return }
            aCharge = true
            await modele.charger()
        }
        .confirmationDialog(
            p.detail?.titreConfirmation ?? "",
            isPresented: Binding(
                get: { aDesinstaller != nil && aDesinstaller == modele.selection && p.detail != nil },
                set: { if !$0 { aDesinstaller = nil } }),
            titleVisibility: .visible
        ) {
            // Lue au rendu : le dialogue peut remettre `aDesinstaller` a nil
            // en se fermant avant que l'action du bouton ne s'execute.
            let cible = aDesinstaller
            Button(tr("Désinstaller", "Uninstall"), role: .destructive) {
                guard let cible, modele.selection == cible else { return }
                Task { await modele.desinstaller() }
            }
            Button(tr("Annuler", "Cancel"), role: .cancel) {}
        } message: {
            Text(p.detail?.messageConfirmation ?? "")
        }
    }

    // MARK: Actions

    /// Choisir l'app deja choisie relancerait la recherche et decocherait
    /// tout : comme la liste d'avant, un clic sur la selection ne fait rien.
    /// Comme la liste d'avant aussi, choisir une ligne termine la saisie du
    /// filtre, pour que les fleches reviennent a la liste.
    private func choisir(_ id: String) {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.keyWindow?.makeFirstResponder(nil) }
        guard id != modele.selection, !modele.enCours else { return }
        Task { await modele.choisir(id) }
    }

    // MARK: Clavier

    /// Fleche haut ou bas : app precedente ou suivante (la derniere ou la
    /// premiere sans selection). Entree n'a rien a ouvrir ici : laissee passer.
    private func toucher(_ touche: ClavierListe.Touche, _ p: PresentationApplications) -> Bool {
        let ids = p.lignes.map(\.id)
        guard !ids.isEmpty else { return false }
        let rang = p.selection.flatMap { ids.firstIndex(of: $0) }
        switch touche {
        case .haut: choisir(ids[rang.map { max(0, $0 - 1) } ?? ids.count - 1])
        case .bas: choisir(ids[rang.map { min(ids.count - 1, $0 + 1) } ?? 0])
        case .entree: return false
        }
        return true
    }
}

/// Ce que les vues de theme peuvent declencher ; la logique, le filtre et les
/// textes de la confirmation restent dans le conteneur.
struct ActionsApplications {
    let choisir: (String) -> Void
    /// Coche ou decoche une trace (son id).
    let basculer: (String) -> Void
    let relire: () -> Void
    /// Demande la confirmation pour l'app choisie.
    let desinstaller: () -> Void
    let fermerIssue: () -> Void
    let ouvrirReglagesAcces: () -> Void
}

// MARK: Textes communs aux trois themes

/// Textes de la vue d'avant, mot pour mot, que la presentation ne porte pas.
enum TextesApplications {
    static var rechercher: String { tr("Rechercher par nom", "Search by name") }
    static var relire: String { tr("Relire la liste des applications", "Reload the list of apps") }
    static var lecture: String { tr("Lecture des applications…", "Reading apps…") }
    static var rechercheTraces: String { tr("Recherche des traces…", "Looking for leftovers…") }
    static var compte: String { tr("Votre compte", "Your account") }
    static var systeme: String { tr("Système", "System") }
    static var enCours: String { tr("Désinstallation en cours…", "Uninstalling…") }
    static var desinstaller: String { tr("Désinstaller…", "Uninstall…") }
    static let ok = "OK"
    static var accesComplet: String { tr("Accès complet au disque…", "Full Disk Access…") }
    static var choisissez: String { tr("Choisissez une application.", "Choose an app.") }
    static var service: String { tr("service", "service") }
    static var lien: String { tr("lien", "link") }

    /// Libelle VoiceOver de la case d'une trace.
    static func libelleCase(_ chemin: String) -> String {
        tr("Mettre à la Corbeille \(chemin)", "Move \(chemin) to the Trash")
    }
}

// MARK: Briques communes

/// Icone d'une app, chargee depuis son paquet comme avant les themes.
struct IconeApplication: View {
    let url: URL
    let cote: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .frame(width: cote, height: cote)
            .accessibilityHidden(true)
    }
}

/// Case d'une trace, dessinee par le theme. VoiceOver la lit comme une case
/// a cocher systeme, avec le libelle d'avant les themes.
struct CaseTrace<Dessin: View>: View {
    let coche: Bool
    let chemin: String
    let basculer: () -> Void
    @ViewBuilder let dessin: (Bool) -> Dessin

    var body: some View {
        Button(action: basculer) {
            dessin(coche).contentShape(Rectangle())
        }
        .buttonStyle(StyleBoutonDessine())
        .accessibilityRepresentation {
            Toggle(TextesApplications.libelleCase(chemin), isOn: Binding(get: { coche }, set: { if $0 != coche { basculer() } }))
        }
    }
}
