import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// Onglet Explorateur : la seule vue qui observe le modele.
///
/// Elle construit la presentation (une fois par publication du modele) et la
/// passe, en valeur, a la vue du theme. Elle garde ce qui doit survivre a un
/// changement de theme (la selection, l'element a confirmer, la feuille des
/// `node_modules`), pose une seule fois la confirmation de la Corbeille et la
/// feuille, et porte la navigation au clavier : fleches haut et bas pour la
/// selection, Entree pour ouvrir un dossier (spec étape 2 §4.2, §4.3).
///
/// Une taille `minimum` s'affiche « ≥ X », jamais comme exacte ; un dossier
/// refuse ne montre jamais 0. La Corbeille est la seule suppression, et chaque
/// confirmation rappelle que l'espace n'est libere qu'en la videant.
struct ExplorateurView: View {
    @ObservedObject var modele: ExplorateurModele
    let ouvrirEspaceDisque: () -> Void
    @State private var selection: String?
    @State private var aJeter: String?
    /// Titre garde a part : `aJeter` repasse a nil au rejet, le titre ne doit pas clignoter.
    @State private var titreDialogue = ""
    @State private var feuilleNodeModules = false

    @Environment(\.reglagesApparence) private var reglages
    @Environment(\.langue) private var langue
    @Environment(\.palette) private var palette
    /// Faux quand l'onglet est masque : le clavier ne va qu'a l'onglet affiche.
    @Environment(\.isEnabled) private var actif

    var body: some View {
        let p = PresentationExplorateur(modele: modele, selection: selection)
        let actions = ActionsExplorateur(
            analyser: { modele.analyser() },
            arreter: { modele.arreter() },
            selectionner: { selection = $0 },
            ouvrir: { modele.ouvrir($0) },
            remonter: { modele.remonter(a: $0) },
            afficherNodeModules: { feuilleNodeModules = true },
            afficherDansFinder: afficherSelection,
            mettreALaCorbeille: { demanderCorbeille(p) },
            ouvrirEspaceDisque: ouvrirEspaceDisque,
            ouvrirReglagesAcces: {
                if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
            })
        Group {
            switch reglages.theme {
            case .cartesSombres: ExplorateurCartes(p: p, selection: selection, actions: actions)
            case .clairEpure: ExplorateurClair(p: p, selection: selection, actions: actions)
            case .consoleNeon: ExplorateurConsole(p: p, selection: selection, actions: actions)
            }
        }
        // Recreee au changement de langue, sous l'etat garde ici.
        .id(langue)
        .background(ClavierListe(actif: actif && p.phase != .accueil) { toucher($0, p) })
        .confirmationDialog(
            titreDialogue,
            isPresented: Binding(get: { aJeter != nil }, set: { if !$0 { aJeter = nil } }),
            titleVisibility: .visible,
            presenting: aJeter
        ) { id in
            Button(tr("Mettre à la Corbeille", "Move to Trash"), role: .destructive) {
                Task {
                    await modele.jeter(id)
                    // Retire de l'arbre : la selection ne doit pas rester sur une ligne disparue.
                    if modele.courant?.enfants.contains(where: { $0.id == id }) != true { selection = nil }
                }
            }
            Button(tr("Annuler", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(tr("L'espace ne sera libéré qu'en vidant la Corbeille.",
                    "The space is only freed once you empty the Trash."))
        }
        .onChange(of: modele.courant?.id) { _ in selection = nil }
        .sheet(isPresented: $feuilleNodeModules) {
            NodeModulesSheet(modele: modele) { feuilleNodeModules = false }
                // La feuille est une autre fenetre : la palette et l'apparence
                // du theme lui sont passees explicitement.
                .environment(\.palette, palette)
                .environment(\.reglagesApparence, reglages)
                .environment(\.colorScheme, palette.schema)
        }
    }

    // MARK: Actions

    /// La confirmation n'est posee que pour une selection que la politique
    /// envoie a la Corbeille ; le modele la reverifie au moment de l'envoi.
    private func demanderCorbeille(_ p: PresentationExplorateur) {
        guard let id = selection, let choisi = p.selection, choisi.politique == .corbeille else { return }
        titreDialogue = choisi.titreConfirmation
        aJeter = id
    }

    private func afficherSelection() {
        guard let id = selection, let noeud = modele.courant?.enfants.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([noeud.url])
    }

    // MARK: Clavier

    /// Fleche haut ou bas : ligne precedente ou suivante (la derniere ou la
    /// premiere sans selection) ; Entree : ouvre la selection si c'est un
    /// dossier navigable.
    private func toucher(_ touche: ClavierListe.Touche, _ p: PresentationExplorateur) -> Bool {
        let ids = p.lignes.map(\.id)
        guard !ids.isEmpty else { return false }
        let rang = selection.flatMap { ids.firstIndex(of: $0) }
        switch touche {
        case .haut: selection = ids[rang.map { max(0, $0 - 1) } ?? ids.count - 1]
        case .bas: selection = ids[rang.map { min(ids.count - 1, $0 + 1) } ?? 0]
        case .entree:
            guard let rang, p.lignes[rang].navigable else { return false }
            modele.ouvrir(ids[rang])
        }
        return true
    }
}

/// Fleches et Entree pour la liste de l'Explorateur. Sur macOS 13, ni
/// `onKeyPress` ni liste systeme ; un raccourci `keyboardShortcut` sur une
/// fleche sans modificateur ne se declenche pas (essaye). Un moniteur local
/// des touches, actif seulement quand la fenetre de la vue a le clavier, sans
/// feuille ouverte ni champ de texte en saisie, et onglet affiche.
struct ClavierListe: NSViewRepresentable {
    enum Touche { case haut, bas, entree }

    let actif: Bool
    /// Rend vrai si la touche a ete consommee.
    let touche: (Touche) -> Bool

    func makeNSView(context: Context) -> VueClavier { VueClavier() }

    func updateNSView(_ vue: VueClavier, context: Context) {
        vue.actif = actif
        vue.touche = touche
    }

    final class VueClavier: NSView {
        var actif = false
        var touche: ((Touche) -> Bool)?
        private var moniteur: Any?

        /// Decor : jamais la cible d'un clic.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let moniteur { NSEvent.removeMonitor(moniteur) }
            moniteur = nil
            guard window != nil else { return }
            moniteur = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] evenement in
                // Les moniteurs locaux sont appeles sur le fil principal.
                let code = evenement.keyCode
                let modificateurs = evenement.modifierFlags.intersection([.command, .option, .control, .shift])
                let numero = evenement.windowNumber
                let consomme = MainActor.assumeIsolated {
                    self?.traiter(code: code, modificateurs: modificateurs, fenetre: numero) ?? false
                }
                return consomme ? nil : evenement
            }
        }

        private func traiter(code: UInt16, modificateurs: NSEvent.ModifierFlags, fenetre: Int) -> Bool {
            guard actif, modificateurs.isEmpty, let window, fenetre == window.windowNumber, window.isKeyWindow,
                  window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
            switch code {
            case 126: return touche?(.haut) ?? false
            case 125: return touche?(.bas) ?? false
            case 36, 76: return touche?(.entree) ?? false
            default: return false
            }
        }
    }
}

/// Ce que les vues de theme peuvent declencher ; la logique, la selection et
/// les textes des dialogues restent dans le conteneur.
struct ActionsExplorateur {
    let analyser: () -> Void
    let arreter: () -> Void
    let selectionner: (String) -> Void
    /// Descend dans un dossier navigable (l'id d'une ligne).
    let ouvrir: (String) -> Void
    /// Remonte au niveau du fil d'Ariane ; -1 = racine.
    let remonter: (Int) -> Void
    let afficherNodeModules: () -> Void
    /// Agit sur la selection courante.
    let afficherDansFinder: () -> Void
    /// Demande la confirmation pour la selection courante.
    let mettreALaCorbeille: () -> Void
    let ouvrirEspaceDisque: () -> Void
    let ouvrirReglagesAcces: () -> Void
}

// MARK: Textes communs aux trois themes

enum TextesExplorateur {
    static var titreAccueil: String { tr("Explorateur de disque", "Disk Explorer") }
    static var texteAccueil: String {
        tr("Le parcours de votre dossier personnel peut durer plusieurs minutes. "
        + "macOS peut vous demander l'accès au Bureau, aux Documents et aux Téléchargements, "
        + "ou aux données d'autres apps.",
           "Scanning your home folder can take several minutes. "
        + "macOS may ask for access to your Desktop, Documents and Downloads, "
        + "or to other apps’ data.")
    }
    static var analyserDossier: String { tr("Analyser mon dossier personnel", "Scan My Home Folder") }
    static var accesComplet: String { tr("Accès complet au disque…", "Full Disk Access…") }
    static var arreter: String { tr("Arrêter", "Stop") }
    static var analyserANouveau: String { tr("Analyser à nouveau", "Scan Again") }
    static var interrompue: String {
        tr("Analyse interrompue : les tailles affichées sont partielles.",
           "Scan interrupted: the sizes shown are partial.")
    }
    static var selectionnez: String { tr("Sélectionnez un élément.", "Select an item.") }
    static var afficherFinder: String { tr("Afficher dans le Finder", "Show in Finder") }
    static var corbeille: String { tr("Mettre à la Corbeille", "Move to Trash") }
    static var gere: String { tr("Géré dans Espace disque", "Managed in Disk Space") }
    static var ouvrirEspaceDisque: String { tr("Ouvrir Espace disque", "Open Disk Space") }
    static var incomplet: String { tr("incomplet", "incomplete") }
    /// Libelle VoiceOver du bouton qui descend dans un dossier.
    static var ouvrir: String { tr("Ouvrir", "Open") }
}

extension PresentationExplorateur.Phase {
    var enCours: Bool {
        if case .enCours = self { return true }
        return false
    }
}

extension GenreNoeud {
    /// Symbole de la ligne (A et B), le meme qu'avant les themes.
    var symbole: String {
        switch self {
        case .dossier: return "folder"
        case .paquet: return "shippingbox"
        case .fichier: return "doc"
        case .autres: return "ellipsis.circle"
        case .nuage: return "icloud"
        }
    }
}

extension Palette {
    /// Couleur du texte de taille selon sa nature.
    func couleur(_ nature: PresentationExplorateur.NatureTaille) -> Color {
        switch nature {
        case .octets: return texte
        case .enMesure, .sansMesure: return secondaire
        case .refusee: return tendu
        }
    }
}

// MARK: Feuille node_modules

/// Feuille des `node_modules` releves : dependances de projets, jetables a la
/// Corbeille. Une seule vue pour les trois themes, habillee par la palette du
/// theme courant (spec étape 2 §4.1.1).
private struct NodeModulesSheet: View {
    @ObservedObject var modele: ExplorateurModele
    let fermer: () -> Void
    @State private var enCours = false
    @State private var demande: Demande?
    /// Titre garde a part : `demande` repasse a nil au rejet, le titre ne doit pas clignoter.
    @State private var titreDialogue = ""

    @Environment(\.palette) private var palette

    private enum Demande: Equatable {
        case un(String)
        case tout
    }

    var body: some View {
        let f = PresentationExplorateur(modele: modele, selection: nil).feuilleNodeModules
        VStack(alignment: .leading, spacing: 10) {
            Text("node_modules")
                .font(police(20, .bold))
                .foregroundStyle(palette.texte)
            Text(tr("Dépendances de vos projets, retéléchargées par npm install (ou yarn, pnpm, bun). "
                    + "Les node_modules des outils installés ne sont pas listés.",
                    "Your projects’ dependencies, re-downloaded by npm install (or yarn, pnpm, bun). "
                    + "node_modules folders of installed tools aren’t listed."))
                .font(police(12))
                .foregroundStyle(palette.secondaire)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(f.lignes.enumerated()), id: \.element.id) { i, ligne in
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Text(ligne.projet)
                                    .font(police(12.5))
                                    .foregroundStyle(palette.texte)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text(ligne.taille)
                                    .font(police(12.5, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(palette.texte)
                            }
                            .accessibilityElement(children: .combine)
                            BoutonFeuille(titre: tr("Afficher", "Show"), role: .secondaire) { afficher(ligne.id) }
                            BoutonFeuille(titre: tr("Mettre à la Corbeille", "Move to Trash"), role: .destructif) {
                                titreDialogue = ligne.titreConfirmation
                                demande = .un(ligne.id)
                            }
                            .disabled(enCours)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .overlay(alignment: .top) {
                            if i > 0 { Rectangle().fill(palette.bordure).frame(height: 1) }
                        }
                    }
                }
            }
            .frame(minHeight: 200)
            .background(RoundedRectangle(cornerRadius: palette.mono ? 6 : 12, style: .continuous)
                .fill(palette.surface))
            .overlay(RoundedRectangle(cornerRadius: palette.mono ? 6 : 12, style: .continuous)
                .strokeBorder(palette.bordure, lineWidth: 1))
            if let message = f.message {
                Text(message)
                    .font(police(11))
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if enCours { ProgressView().controlSize(.small) }
                BoutonFeuille(titre: tr("Tout mettre à la Corbeille", "Move All to Trash"), role: .destructif) {
                    titreDialogue = f.titreToutConfirmation
                    demande = .tout
                }
                .disabled(enCours || !f.toutActif)
                Spacer()
                BoutonFeuille(titre: tr("Fermer", "Close"), role: .principal, action: fermer)
                    .keyboardShortcut(.cancelAction)
                    .disabled(enCours)
            }
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 380)
        .background(palette.fond)
        .interactiveDismissDisabled(enCours)
        .confirmationDialog(
            titreDialogue,
            isPresented: Binding(get: { demande != nil }, set: { if !$0 { demande = nil } }),
            titleVisibility: .visible,
            presenting: demande
        ) { demande in
            Button(demande == .tout ? tr("Tout mettre à la Corbeille", "Move All to Trash")
                                 : tr("Mettre à la Corbeille", "Move to Trash"), role: .destructive) {
                enCours = true
                Task {
                    switch demande {
                    case .un(let id): await modele.jeterNodeModules(id)
                    case .tout: await modele.jeterTousNodeModules()
                    }
                    enCours = false
                }
            }
            Button(tr("Annuler", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(tr("L'espace ne sera libéré qu'en vidant la Corbeille.",
                    "The space is only freed once you empty the Trash."))
        }
    }

    /// Les lignes de la presentation n'ont pas d'url : elle est reprise du modele.
    private func afficher(_ id: String) {
        guard let dossier = modele.nodeModules.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dossier.url])
    }

    private func police(_ taille: CGFloat, _ graisse: Font.Weight = .regular) -> Font {
        .system(size: taille, weight: graisse, design: palette.mono ? .monospaced : .default)
    }
}

/// Bouton de la feuille, dans les couleurs du theme : accent pour l'action
/// principale, critique pour la Corbeille, contour sinon.
private struct BoutonFeuille: View {
    enum Role { case principal, secondaire, destructif }

    let titre: String
    let role: Role
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        let couleur: Color = {
            switch role {
            case .principal: return palette.accent
            case .secondaire: return palette.texte
            case .destructif: return palette.critique
            }
        }()
        let forme = RoundedRectangle(cornerRadius: palette.mono ? 3 : 7, style: .continuous)
        Button(action: action) {
            Text(titre)
                .font(.system(size: 11.5, weight: .semibold, design: palette.mono ? .monospaced : .default))
                .foregroundStyle(couleur)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(forme.fill(couleur.opacity(0.12)))
                .overlay(forme.strokeBorder(couleur.opacity(0.35), lineWidth: 1))
                .contentShape(forme)
        }
        .buttonStyle(StyleBoutonDessine())
    }
}
