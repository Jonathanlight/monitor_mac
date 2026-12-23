import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// La navigation de chaque theme autour du contenu des onglets.
///
/// Le contenu garde la meme place dans l'arbre quel que soit le theme : les
/// trois barres de navigation sont toujours la, posees par-dessus lui, et
/// seule celle du theme est visible. Change de theme, un `switch` sur trois
/// types d'enveloppe aurait fait recreer les quatre onglets, avec leur
/// travail de premiere ouverture.
///
/// Changer de theme est un fondu pur (spec §5.6) : les barres se croisent en
/// opacite, et la place qu'elles reservent au contenu (marge a gauche pour
/// la barre laterale, en haut pour les onglets) change d'un coup, dans une
/// transaction sans animation. Inserees dans la mise en page, la largeur du
/// contenu glissait avec la barre laterale.
///
/// Tout est dessine en SwiftUI (boutons `.plain`, formes), sans aucun des
/// controles AppKit mesures comme fuyants sur macOS 26 des que la fenetre se
/// rafraichit chaque seconde (selecteur segmente, vue a onglets, barre
/// d'outils ; voir `ContentView`).
struct Enveloppe<Contenu: View>: View {
    let onglet: Onglet
    let choisir: (Onglet) -> Void
    @ViewBuilder let contenu: Contenu

    @Environment(\.palette) private var palette
    @Environment(\.reglagesApparence) private var reglages
    @Environment(\.langue) private var langue
    /// Theme dont le contenu suit la mise en page, mis a jour hors
    /// animation. Pose des l'apparition : laisse a `nil` jusqu'au premier
    /// changement, la mise en page suivait le nouveau theme dans la
    /// transaction animee, et les marges du contenu glissaient une fois.
    @State private var disposition: Theme?

    var body: some View {
        let theme = reglages.theme
        let mise = disposition ?? theme
        ZStack(alignment: .topLeading) {
            contenu
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.leading, mise == .cartesSombres ? Dimensions.largeurBarreLaterale : 0)
                .padding(.top, mise == .cartesSombres ? 0 : Dimensions.hauteurBarreHaut)

            // Recreees au changement de langue : leurs entrees ne changent
            // pas, SwiftUI ne redessinerait pas les noms des onglets.
            Group {
                BarreLaterale(onglet: onglet, choisir: choisir)
                    .visible(theme == .cartesSombres)
                OngletsCapsule(onglet: onglet, choisir: choisir)
                    .frame(height: Dimensions.hauteurBarreHaut)
                    .visible(theme == .clairEpure)
                OngletsConsole(onglet: onglet, choisir: choisir)
                    .frame(height: Dimensions.hauteurBarreHaut)
                    .visible(theme == .consoleNeon)
            }
            .id(langue)
        }
        .onAppear { disposition = theme }
        .onChange(of: theme) { nouveau in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { disposition = nouveau }
        }
        .fontDesign(palette.mono ? .monospaced : nil)
        .tint(palette.accent)
        .background(FondTheme())
        .background(RaccourcisOnglets(choisir: choisir))
    }
}

/// Place reservee au contenu par les barres de navigation.
private enum Dimensions {
    /// Largeur de la barre laterale (A). A 150, « Espace disque » en gras
    /// (onglet actif) etait tronque.
    static let largeurBarreLaterale: CGFloat = 160
    /// Hauteur commune des barres du haut (B et C).
    static let hauteurBarreHaut: CGFloat = 46
}

private extension View {
    /// Barre de navigation d'un autre theme : transparente, et hors d'atteinte
    /// du clic, du clavier et de la lecture d'ecran.
    func visible(_ visible: Bool) -> some View {
        self.opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .disabled(!visible)
            .accessibilityHidden(!visible)
    }
}

/// Fond de la fenetre : uni, ou halo radial depuis le coin haut gauche (A).
struct FondTheme: View {
    @Environment(\.palette) private var palette

    var body: some View {
        RadialGradient(colors: [palette.fondHalo, palette.fond],
                       center: .topLeading, startRadius: 0, endRadius: 760)
            .ignoresSafeArea()
    }
}

/// ⌘1 a ⌘4 dans les trois themes : des boutons invisibles plutot qu'un menu,
/// pour que le raccourci passe par `choisir(_:)` comme un clic.
private struct RaccourcisOnglets: View {
    let choisir: (Onglet) -> Void

    var body: some View {
        ZStack {
            ForEach(Array(Onglet.allCases.enumerated()), id: \.element) { rang, cible in
                Button(cible.titre) { choisir(cible) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String(rang + 1))), modifiers: .command)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: A — Cartes sombres : barre laterale

private struct BarreLaterale: View {
    let onglet: Onglet
    let choisir: (Onglet) -> Void
    /// L'onglet actif glisse d'un onglet a l'autre. Espace propre a cette
    /// barre : partage avec la capsule de B, le surlignage glissait d'une
    /// enveloppe a l'autre au changement de theme.
    @Namespace private var espace

    @Environment(\.palette) private var palette
    @Environment(\.reglagesApparence) private var reglages

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                LogoMonitor()
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1.5)
                Text("Monitor")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.texte)
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .accessibilityElement(children: .combine)

            ForEach(Onglet.allCases, id: \.self) { cible in
                OngletLateral(cible: cible, actif: cible == onglet, espace: espace) { choisir(cible) }
            }

            Spacer(minLength: 12)

            BoutonReglages {
                HStack(spacing: 8) {
                    Image(systemName: "paintpalette")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("Thème", "Theme"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(palette.secondaire)
                        Text(reglages.theme.nom)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.texte)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.bordure, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .accessibilityLabel(tr("Thème : \(reglages.theme.nom)", "Theme: \(reglages.theme.nom)"))
            .accessibilityHint(tr("Ouvre les Réglages", "Opens Settings"))
        }
        .padding(10)
        .frame(width: Dimensions.largeurBarreLaterale)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.035))
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.bordure).frame(width: 1)
        }
    }
}

private struct OngletLateral: View {
    let cible: Onglet
    let actif: Bool
    let espace: Namespace.ID
    let action: () -> Void

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: cible.symbole)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(actif ? palette.accent : palette.secondaire)
                    .frame(width: 18)
                Text(cible.titre)
                    .font(.system(size: 12.5, weight: actif ? .semibold : .regular))
                    .foregroundStyle(actif ? palette.texte : palette.secondaire)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if actif {
                    let teinte = palette.degrade[0]
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [teinte.opacity(0.42), teinte.opacity(0.07)],
                                             startPoint: .leading, endPoint: .trailing))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(teinte.opacity(0.35), lineWidth: 1))
                        .matchedGeometryEffect(id: "actifLateral", in: espace)
                } else if survol {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { survol = $0 }
        .accessibilityAddTraits(actif ? .isSelected : [])
    }
}

// MARK: B — Clair epure : capsule centree

private struct OngletsCapsule: View {
    let onglet: Onglet
    let choisir: (Onglet) -> Void
    /// Espace propre a la capsule (voir `BarreLaterale`).
    @Namespace private var espace

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Onglet.allCases, id: \.self) { cible in
                let actif = cible == onglet
                Button { choisir(cible) } label: {
                    Label(cible.titre, systemImage: cible.symbole)
                        .font(.system(size: 12.5, weight: actif ? .semibold : .medium))
                        .foregroundStyle(actif ? palette.texte : palette.secondaire)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background {
                            if actif {
                                // Carte de l'onglet actif : blanche en clair,
                                // un ton au-dessus du rail en sombre.
                                Capsule()
                                    .fill(palette.schema == .dark ? Color.white.opacity(0.13) : palette.surface)
                                    .shadow(color: palette.ombre, radius: 1, y: 0.5)
                                    .shadow(color: palette.ombre, radius: 4, y: 2)
                                    .matchedGeometryEffect(id: "actifCapsule", in: espace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(actif ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(palette.creux))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Le logo a gauche, hors de la mise en page : la capsule reste
        // centree sur la fenetre.
        .overlay(alignment: .leading) {
            LogoMonitor()
                .frame(width: 18, height: 18)
                .padding(.leading, 14)
                .accessibilityHidden(true)
        }
    }
}

// MARK: C — Console neon : rangee en chasse fixe

private struct OngletsConsole: View {
    let onglet: Onglet
    let choisir: (Onglet) -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                LogoMonitor()
                    .frame(width: 18, height: 18)
                    .padding(.trailing, 2)
                    .accessibilityHidden(true)
                Text("monitor@mac:~$")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.secondaire)
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                ForEach(Onglet.allCases, id: \.self) { cible in
                    let actif = cible == onglet
                    Button { choisir(cible) } label: {
                        Text(cible.titre.uppercased())
                            .font(.system(size: 11, weight: actif ? .bold : .regular, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(actif ? palette.fond : palette.secondaire)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(actif ? palette.accent : .clear))
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(actif ? palette.accent : palette.bordure, lineWidth: 1))
                            .shadow(color: actif && palette.lueur ? palette.accent.opacity(0.55) : .clear,
                                    radius: 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(cible.titre)
                    .accessibilityAddTraits(actif ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            Rectangle()
                .fill(palette.bordure)
                .frame(height: 1)
        }
    }
}

// MARK: Ouvrir les Reglages

/// Bouton qui ouvre la fenetre des Reglages. Depuis macOS 14, seul
/// `SettingsLink` y parvient (l'action `showSettingsWindow:` y est refusee) ;
/// sur macOS 13, l'action envoyee a la chaine de repondeurs.
struct BoutonReglages<Etiquette: View>: View {
    @ViewBuilder let etiquette: () -> Etiquette

    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink(label: etiquette)
                .buttonStyle(.plain)
        } else {
            Button(action: Self.ouvrirReglages, label: etiquette)
                .buttonStyle(.plain)
        }
    }

    @MainActor
    private static func ouvrirReglages() {
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }
}
