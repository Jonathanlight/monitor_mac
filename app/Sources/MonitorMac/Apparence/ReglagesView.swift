import MonitorApp
import MonitorCore
import SwiftUI

/// Fenetre des Reglages, page Apparence : le theme en vignettes, puis la
/// variante du theme choisi. Chaque theme garde sa variante quand on en
/// change (une cle par theme). Hors de la fenetre principale et pas
/// rafraichie chaque seconde : les controles standard y seraient permis,
/// mais les pastilles dessinees montrent mieux une couleur qu'un menu.
struct ReglagesView: View {
    @AppStorage(ReglagesApparence.cleTheme) private var theme: String?
    @AppStorage(ReglagesApparence.cleAccent) private var accent: String?
    @AppStorage(ReglagesApparence.cleApparence) private var apparence: String?
    @AppStorage(ReglagesApparence.cleCouleur) private var couleur: String?
    /// « fr », « en », ou absente pour suivre la langue du systeme.
    @AppStorage(Langue.cle) private var langue: String?
    @AppStorage(BarreDesMenus.cle) private var iconeBarre = true
    @ObservedObject var miseAJour: MiseAJour
    // L'apparence du systeme : « B Auto » se montre tel qu'il s'afficherait,
    // quelle que soit celle imposee a la fenetre principale.
    @ObservedObject private var apparenceSysteme = ApparenceSysteme.partagee
    private var schema: ColorScheme { apparenceSysteme.schema }

    private var reglages: ReglagesApparence {
        ReglagesApparence(theme: theme, accent: accent, apparence: apparence, couleur: couleur)
    }

    var body: some View {
        let reglages = self.reglages
        // Cette fenetre peut se redessiner avant la principale : elle pose
        // aussi la langue avant ses propres textes.
        let langueEnVigueur = Langue.appliquer(reglage: langue)
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                LogoMonitor()
                    .frame(width: 44, height: 44)
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1.5)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Apparence", "Appearance"))
                        .font(.title2.weight(.semibold))
                    Text(tr("Le thème s'applique tout de suite à la fenêtre principale.",
                            "The theme applies right away to the main window."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Thème", "Theme")).font(.headline)
                HStack(spacing: 16) {
                    ForEach(Theme.allCases, id: \.self) { t in
                        Vignette(theme: t, palette: Palette.pour(reglages.avec { $0.theme = t }, schema: schema),
                                 choisie: t == reglages.theme) { theme = t.rawValue }
                    }
                }
            }

            Divider()

            variante(reglages)

            Divider()

            choixLangue

            Divider()

            general
        }
        // Les vignettes et selecteurs ne changent pas d'entrees : recrees
        // pour reprendre leurs noms dans la nouvelle langue.
        .id(langueEnVigueur)
        .padding(24)
        .frame(width: 560, alignment: .leading)
        // Celle du systeme, explicitement : sans elle, la fenetre des
        // Reglages prenait celle imposee par le theme a la fenetre principale.
        .preferredColorScheme(schema)
    }

    /// Systeme, Francais ou English. Les menus d'AppKit (Fichier, Edition…)
    /// suivent la langue de l'app au lancement suivant : macOS les choisit
    /// une fois, d'apres `AppleLanguages`.
    private var choixLangue: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Langue", "Language")).font(.headline)
            Picker(tr("Langue", "Language"), selection: Binding(
                get: { langue ?? "" },
                set: { choisirLangue($0.isEmpty ? nil : $0) })
            ) {
                Text(tr("Langue du Mac", "Mac language")).tag("")
                ForEach(Langue.allCases, id: \.self) { l in Text(l.nom).tag(l.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            Text(tr("Les menus de la barre des menus changent au prochain lancement.",
                    "The menu bar menus change the next time you open the app."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// L'icone de la barre des menus et les mises a jour.
    private var general: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Général", "General")).font(.headline)
            Toggle(tr("Icône dans la barre des menus", "Icon in the menu bar"), isOn: $iconeBarre)
            Text(tr("Fenêtre fermée, l'app reste dans la barre des menus : elle relève les "
                    + "jauges toutes les 5 secondes, sans la liste des processus. Décochée, "
                    + "fermer la fenêtre quitte l'app.",
                    "With the window closed, the app stays in the menu bar: it reads the "
                    + "gauges every 5 seconds, without the process list. Unchecked, closing "
                    + "the window quits the app."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if miseAJour.disponible {
                HStack(spacing: 12) {
                    Toggle(tr("Rechercher les mises à jour chaque jour",
                              "Check for updates every day"),
                           isOn: Binding(get: { miseAJour.automatique },
                                         set: { miseAJour.automatique = $0 }))
                    Button(tr("Rechercher maintenant", "Check Now")) { miseAJour.rechercher() }
                }
                Text(tr("La seule connexion de l'app : elle lit sur GitHub le numéro de la "
                        + "dernière version. Aucune information sur votre Mac n'est envoyée.",
                        "The app's only connection: it reads the latest version number "
                        + "from GitHub. Nothing about your Mac is sent."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choisirLangue(_ code: String?) {
        langue = code
        if let code {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
    }

    @ViewBuilder
    private func variante(_ r: ReglagesApparence) -> some View {
        switch r.theme {
        case .cartesSombres:
            SelecteurVariante(titre: tr("Couleur d'accent", "Accent color"), options: AccentCartes.allCases,
                              choisie: r.accent, nom: \.nom, choisir: { accent = $0.rawValue }) { a in
                Circle().fill(LinearGradient(colors: Palette.pour(r.avec { $0.accent = a }, schema: schema).degrade,
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        case .clairEpure:
            SelecteurVariante(titre: tr("Apparence", "Appearance"), options: ApparenceClair.allCases,
                              choisie: r.apparence, nom: \.nom, choisir: { apparence = $0.rawValue }) { a in
                PastilleApparence(apparence: a)
            }
        case .consoleNeon:
            SelecteurVariante(titre: tr("Couleur", "Color"), options: CouleurConsole.allCases,
                              choisie: r.couleur, nom: \.nom, choisir: { couleur = $0.rawValue }) { c in
                let p = Palette.pour(r.avec { $0.couleur = c }, schema: schema)
                Circle().fill(p.fond)
                    .overlay(Circle().inset(by: 5).fill(p.accent).shadow(color: p.accent, radius: 4))
            }
        }
    }
}

private extension ReglagesApparence {
    /// Copie modifiee, pour l'apercu d'un autre theme ou d'une autre variante.
    func avec(_ changement: (inout ReglagesApparence) -> Void) -> ReglagesApparence {
        var copie = self
        changement(&copie)
        return copie
    }
}

/// Une vignette de theme : son apercu miniature et son nom.
private struct Vignette: View {
    let theme: Theme
    let palette: Palette
    let choisie: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Miniature(theme: theme, palette: palette)
                    .frame(width: 150, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(choisie ? Color.accentColor : Color.primary.opacity(0.12),
                                      lineWidth: choisie ? 2.5 : 1))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                HStack(spacing: 5) {
                    Image(systemName: choisie ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(choisie ? Color.accentColor : Color.secondary)
                    Text(theme.nom)
                        .fontWeight(choisie ? .semibold : .regular)
                }
                .font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.nom)
        .accessibilityAddTraits(choisie ? [.isButton, .isSelected] : .isButton)
    }
}

/// Rangee de pastilles pour choisir la variante du theme.
private struct SelecteurVariante<Option: Hashable, Pastille: View>: View {
    let titre: String
    let options: [Option]
    let choisie: Option
    let nom: KeyPath<Option, String>
    let choisir: (Option) -> Void
    @ViewBuilder let pastille: (Option) -> Pastille

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(titre).font(.headline)
            HStack(spacing: 18) {
                ForEach(options, id: \.self) { option in
                    let active = option == choisie
                    Button { choisir(option) } label: {
                        HStack(spacing: 7) {
                            pastille(option)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                                .padding(3)
                                .overlay(Circle().strokeBorder(active ? Color.accentColor : .clear,
                                                               lineWidth: 2))
                            Text(option[keyPath: nom])
                                .fontWeight(active ? .semibold : .regular)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(option[keyPath: nom])
                    .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }
}

/// Pastille d'apparence de B : claire, sombre, ou coupee en deux (Auto).
private struct PastilleApparence: View {
    let apparence: ApparenceClair

    var body: some View {
        let clair = Color(hex: 0xF5F6F8)
        let sombre = Color(hex: 0x232326)
        switch apparence {
        case .clair: Circle().fill(clair)
        case .sombre: Circle().fill(sombre)
        case .auto:
            Circle().fill(LinearGradient(stops: [.init(color: clair, location: 0.5),
                                                 .init(color: sombre, location: 0.5)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

// MARK: Apercus miniatures

/// L'ecran de chaque theme en miniature, dessine avec ses vraies couleurs.
private struct Miniature: View {
    let theme: Theme
    let palette: Palette

    var body: some View {
        switch theme {
        case .cartesSombres: cartes
        case .clairEpure: clair
        case .consoleNeon: console
        }
    }

    private var degrade: LinearGradient {
        LinearGradient(colors: palette.degrade, startPoint: .leading, endPoint: .trailing)
    }

    private var cartes: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(degrade).frame(width: 11, height: 11)
                    .padding(.bottom, 3)
                RoundedRectangle(cornerRadius: 3).fill(palette.degrade[0].opacity(0.5)).frame(height: 7)
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2).fill(palette.secondaire.opacity(0.3))
                        .frame(width: 20, height: 4).padding(.leading, 3)
                }
                Spacer()
            }
            .padding(6)
            .frame(width: 36)
            .background(Color.white.opacity(0.04))
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [palette.tendu, palette.critique],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 9)
                HStack(spacing: 4) {
                    ForEach([0.42, 0.23, 0.2], id: \.self) { f in
                        RoundedRectangle(cornerRadius: 4).fill(palette.surface)
                            .overlay(Circle().trim(from: 0, to: f)
                                .stroke(degrade, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .background(Circle().stroke(Color.white.opacity(0.08), lineWidth: 2.5))
                                .padding(5))
                    }
                }
                .frame(height: 26)
                RoundedRectangle(cornerRadius: 4).fill(palette.surface)
                    .overlay(CourbeMiniature().stroke(palette.accent, lineWidth: 1.2).padding(4))
            }
            .padding(6)
        }
        .background(RadialGradient(colors: [palette.fondHalo, palette.fond],
                                   center: .topLeading, startRadius: 0, endRadius: 140))
    }

    private var clair: some View {
        VStack(spacing: 5) {
            HStack(spacing: 2) {
                Capsule().fill(palette.schema == .dark ? Color.white.opacity(0.13) : palette.surface)
                    .frame(width: 22)
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(palette.secondaire.opacity(0.25)).frame(width: 16).padding(.vertical, 2)
                }
            }
            .frame(height: 8)
            .padding(2)
            .background(Capsule().fill(palette.creux))
            RoundedRectangle(cornerRadius: 4).fill(palette.tendu.opacity(0.15)).frame(height: 9)
            HStack(spacing: 4) {
                ForEach([palette.accent, palette.normal, palette.tendu], id: \.self) { teinte in
                    RoundedRectangle(cornerRadius: 5).fill(palette.surface)
                        .shadow(color: palette.ombre, radius: 2, y: 1)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 1.5).fill(palette.texte).frame(width: 14, height: 6)
                                CourbeMiniature().stroke(teinte, lineWidth: 1).frame(height: 7)
                            }
                            .padding(4)
                        }
                }
            }
            .frame(height: 26)
            RoundedRectangle(cornerRadius: 5).fill(palette.surface)
                .shadow(color: palette.ombre, radius: 2, y: 1)
        }
        .padding(7)
        .background(palette.fond)
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 1.5).fill(palette.accent).frame(width: 24, height: 7)
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1.5).strokeBorder(palette.bordure, lineWidth: 1)
                        .frame(width: 18, height: 7)
                }
            }
            RoundedRectangle(cornerRadius: 2).strokeBorder(palette.attention, lineWidth: 1).frame(height: 9)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let teinte = i == 2 ? palette.attention : palette.accent
                    RoundedRectangle(cornerRadius: 2).strokeBorder(palette.bordure, lineWidth: 1)
                        .overlay(RoundedRectangle(cornerRadius: 1).fill(teinte)
                            .frame(width: 14, height: 5).shadow(color: teinte, radius: 3))
                }
            }
            .frame(height: 20)
            RoundedRectangle(cornerRadius: 2).strokeBorder(palette.bordure, lineWidth: 1)
                .overlay(CourbeMiniature(anguleuse: true).stroke(palette.accent, lineWidth: 1)
                    .shadow(color: palette.accent, radius: 2).padding(4))
        }
        .padding(7)
        .background(palette.fond)
    }
}

/// Une courbe d'allure plausible pour les apercus.
private struct CourbeMiniature: Shape {
    var anguleuse = false

    func path(in rect: CGRect) -> Path {
        let ordonnees: [CGFloat] = [0.7, 0.45, 0.75, 0.35, 0.5, 0.2, 0.55, 0.3, 0.4]
        let points = ordonnees.enumerated().map { i, y in
            CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(ordonnees.count - 1),
                    y: rect.minY + rect.height * y)
        }
        var p = Path()
        p.move(to: points[0])
        for (precedent, point) in zip(points, points.dropFirst()) {
            if anguleuse {
                p.addLine(to: point)
            } else {
                let milieu = (precedent.x + point.x) / 2
                p.addCurve(to: point, control1: CGPoint(x: milieu, y: precedent.y),
                           control2: CGPoint(x: milieu, y: point.y))
            }
        }
        return p
    }
}
