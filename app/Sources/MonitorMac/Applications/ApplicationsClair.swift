import MonitorApp
import SwiftUI

/// Applications du theme B, « Clair épuré » (maquette B, spec étape 2 §4.3) :
/// deux cartes blanches. A gauche, la recherche et la liste des apps ; a
/// droite, l'en-tete de l'app choisie, ses traces par section avec leurs
/// cases, puis le pied (recapitulatif et « Désinstaller… », l'action en
/// cours ou le bilan).
///
/// Tout le contenu vient de `PresentationApplications`, deja mis en forme ;
/// le filtre, le clavier et la confirmation sont tenus par le conteneur.
struct ApplicationsClair: View {
    let p: PresentationApplications
    let filtre: Binding<String>
    let actions: ActionsApplications

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ColonneListe(p: p, filtre: filtre, actions: actions)
                .frame(width: 270)
            ColonneDetail(p: p, actions: actions)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 20)
    }
}

// MARK: Liste

private struct ColonneListe: View {
    let p: PresentationApplications
    let filtre: Binding<String>
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                        .accessibilityHidden(true)
                    TextField(TextesApplications.rechercher, text: filtre)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.texte)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.creux))
                Button(action: actions.relire) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StyleBoutonDessine())
                .help(TextesApplications.relire)
                .accessibilityLabel(TextesApplications.relire)
                .disabled(p.enCours)
            }
            .padding(.horizontal, 4)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if p.chargement {
                            ForEach(0..<5, id: \.self) { _ in
                                Squelette(style: .pulsation).frame(height: 26).padding(.vertical, 5)
                            }
                            Text(TextesApplications.lecture)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaire)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 6)
                        }
                        ForEach(p.lignes) { ligne in
                            LigneClair(ligne: ligne, selectionnee: ligne.id == p.selection, actions: actions)
                                .equatable()
                        }
                    }
                }
                .disabled(p.enCours)
                .onChange(of: p.selection) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .carteClair()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une taille qui
/// arrive ne redessine que sa ligne.
private struct LigneClair: View, Equatable {
    let ligne: PresentationApplications.LigneApplication
    let selectionnee: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneClair, b: LigneClair) -> Bool {
        a.ligne == b.ligne && a.selectionnee == b.selectionnee
    }

    var body: some View {
        Button { actions.choisir(ligne.id) } label: {
            HStack(spacing: 8) {
                IconeApplication(url: ligne.url, cote: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ligne.nom)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.texte)
                        .lineLimit(1)
                    if let sousTitre = ligne.sousTitre {
                        Text(sousTitre)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.secondaire)
                            .lineLimit(1)
                    }
                    if let dossier = ligne.dossierParent {
                        Text(dossier)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.secondaire)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 6)
                TailleClair(texte: ligne.taille, enCours: ligne.tailleEnCours, alerte: ligne.tailleAlerte)
            }
            .opacity(ligne.attenue ? 0.45 : 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selectionnee ? palette.accent.opacity(0.12) : survol ? palette.creux.opacity(0.5) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(StyleBoutonDessine())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selectionnee ? .isSelected : [])
        .onHover { survol = $0 }
    }
}

// MARK: Detail

private struct ColonneDetail: View {
    let p: PresentationApplications
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            if let d = p.detail {
                VStack(alignment: .leading, spacing: 0) {
                    EnteteClair(d: d)
                        .padding(14)
                    Rectangle().fill(palette.bordure).frame(height: 1)
                    ScrollView(.vertical) {
                        CorpsClair(d: d, verrou: p.enCours, actions: actions)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .frame(maxHeight: .infinity)
                    Rectangle().fill(palette.bordure).frame(height: 1)
                    PiedClair(d: d, enCours: p.enCours, bilan: p.bilan, actions: actions)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            } else if let bilan = p.bilan {
                // L'app a quitte la liste : son bilan reste affiche.
                ScrollView(.vertical) {
                    BilanClair(bilan: bilan, fermer: actions.fermerIssue)
                        .padding(16)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                    Text(TextesApplications.choisissez)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaire)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .carteClair()
    }
}

private struct EnteteClair: View {
    let d: PresentationApplications.DetailApplication

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconeApplication(url: d.url, cote: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.nom)
                    .font(.system(size: 16, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(palette.texte)
                    .lineLimit(1)
                Text(d.ligneIdentite)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaire)
                    .lineLimit(1).truncationMode(.middle)
                Text(d.chemin)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaire)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            TailleClair(texte: d.taille, enCours: d.tailleEnCours, alerte: d.tailleAlerte, grande: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CorpsClair: View {
    let d: PresentationApplications.DetailApplication
    /// Desinstallation en cours : les cases ne bougent plus.
    let verrou: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if d.rechercheEnCours {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        Squelette(style: .pulsation).frame(height: 16)
                    }
                    Text(TextesApplications.rechercheTraces)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaire)
                }
            }
            if let avertissement = d.avertissementAutreCopie {
                Label(avertissement, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.tendu)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(palette.tendu.opacity(0.1)))
            }
            if let sansTrace = d.sansTrace {
                Text(sansTrace)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !d.compte.isEmpty {
                SectionClair(titre: TextesApplications.compte, traces: d.compte, actions: actions)
                    .disabled(verrou)
            }
            if !d.systeme.isEmpty {
                SectionClair(titre: TextesApplications.systeme, traces: d.systeme, actions: actions)
                    .disabled(verrou)
            }
            if !d.illisibles.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    TitreSection(titre: d.titreIllisibles)
                    Text(d.noteIllisibles)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                    ForEach(d.illisibles, id: \.chemin) { e in
                        HStack(spacing: 6) {
                            Text(e.chemin)
                                .foregroundStyle(palette.texte)
                                .lineLimit(1).truncationMode(.middle)
                            Text(e.raison)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.tendu)
                        }
                        .font(.system(size: 12))
                        .accessibilityElement(children: .combine)
                    }
                    if d.boutonAccesComplet {
                        BoutonClair(titre: TextesApplications.accesComplet, style: .gris,
                                    action: actions.ouvrirReglagesAcces)
                            .padding(.top, 2)
                    }
                }
            }
        }
    }
}

private struct TitreSection: View {
    let titre: String

    @Environment(\.palette) private var palette

    var body: some View {
        Text(titre)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(palette.secondaire)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionClair: View {
    let titre: String
    let traces: [PresentationApplications.LigneTrace]
    let actions: ActionsApplications

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitreSection(titre: titre).padding(.bottom, 4)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(traces.enumerated()), id: \.element.id) { i, trace in
                    LigneTraceClair(trace: trace, premiere: i == 0, actions: actions)
                        .equatable()
                }
            }
        }
    }
}

/// Une trace : sa case a part (un element VoiceOver a elle), le reste lu
/// d'un bloc.
private struct LigneTraceClair: View, Equatable {
    let trace: PresentationApplications.LigneTrace
    let premiere: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    nonisolated static func == (a: LigneTraceClair, b: LigneTraceClair) -> Bool {
        a.trace == b.trace && a.premiere == b.premiere
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CaseTrace(coche: trace.coche, chemin: trace.chemin, basculer: { actions.basculer(trace.id) }) { coche in
                CaseDessinee(coche: coche)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(trace.chemin)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.texte)
                            .lineLimit(1).truncationMode(.middle)
                            .help(trace.cheminComplet)
                        if trace.service {
                            Pastille(texte: TextesApplications.service, fond: Color(hex: 0x8B5CF6).opacity(0.15),
                                     couleur: palette.schema == .dark ? Color(hex: 0xC4A8FF) : Color(hex: 0x6B3FC4))
                        }
                        if trace.lien {
                            Pastille(texte: TextesApplications.lien, fond: palette.creux, couleur: palette.secondaire)
                        }
                    }
                    if let verifier = trace.aVerifier {
                        Text(verifier)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.aVerifier)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 6)
                TailleClair(texte: trace.taille, enCours: trace.tailleEnCours, alerte: trace.tailleAlerte)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .overlay(alignment: .top) {
            if !premiere { Rectangle().fill(palette.bordure).frame(height: 1) }
        }
    }
}

/// Case arrondie : aplat d'accent et coche blanche, contour gris vide.
private struct CaseDessinee: View {
    let coche: Bool

    @Environment(\.palette) private var palette

    var body: some View {
        let forme = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            if coche {
                forme.fill(palette.boutonUni)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(palette.boutonTexte)
            } else {
                forme.strokeBorder(palette.secondaire.opacity(0.6), lineWidth: 1.2)
            }
        }
        .frame(width: 14, height: 14)
    }
}

private struct Pastille: View {
    let texte: String
    let fond: Color
    let couleur: Color

    var body: some View {
        Text(texte)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(couleur)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(fond))
    }
}

// MARK: Pied et bilan

private struct PiedClair: View {
    let d: PresentationApplications.DetailApplication
    let enCours: Bool
    let bilan: PresentationApplications.BilanPresente?
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        if enCours {
            HStack(spacing: 10) {
                Squelette(style: .pulsation).frame(width: 90, height: 6)
                Text(TextesApplications.enCours)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
                Spacer(minLength: 0)
            }
        } else if let bilan {
            // Beaucoup d'echecs : le bilan defile, le detail garde sa place.
            if bilan.echecs.count > 3 {
                ScrollView(.vertical) { BilanClair(bilan: bilan, fermer: actions.fermerIssue) }
                    .frame(height: 200)
            } else {
                BilanClair(bilan: bilan, fermer: actions.fermerIssue)
            }
        } else {
            HStack(spacing: 10) {
                if let recap = d.recapitulatif {
                    Text(recap)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaire)
                }
                Spacer(minLength: 8)
                BoutonClair(titre: TextesApplications.desinstaller, style: .destructif, action: actions.desinstaller)
                    .disabled(!d.peutDesinstaller)
            }
        }
    }
}

/// Bilan de la desinstallation : titre, message (en tendu pour un arret
/// refuse), echecs un par un, puis « OK ».
private struct BilanClair: View {
    let bilan: PresentationApplications.BilanPresente
    let fermer: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bilan.titre)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.texte)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(bilan.messages.enumerated()), id: \.offset) { i, message in
                Text(message)
                    .font(.system(size: i == 0 ? 12 : 11, weight: i == 0 && bilan.refus ? .medium : .regular))
                    .foregroundStyle(i == 0 ? (bilan.refus ? palette.tendu : palette.texte) : palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !bilan.echecs.isEmpty {
                Text(bilan.titreEchecs)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.texte)
                    .padding(.top, 4)
                ForEach(bilan.echecs, id: \.chemin) { echec in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(echec.chemin)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.texte)
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        Text(echec.raison)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.tendu)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            BoutonClair(titre: TextesApplications.ok, style: .principal, action: fermer)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Briques

/// Taille ecrite ; pendant la mesure, un gris qui pulse a la place du chiffre.
private struct TailleClair: View {
    let texte: String
    let enCours: Bool
    let alerte: Bool
    var grande = false

    @Environment(\.palette) private var palette

    private var police: Font { grande ? .system(size: 20, weight: .bold) : .system(size: 11.5, weight: .medium) }

    var body: some View {
        if enCours {
            // Un blanc a la police du chiffre porte la ligne de base : la
            // ligne garde sa hauteur et son alignement quand le chiffre arrive.
            Text(" ")
                .font(police)
                .frame(width: grande ? 70 : 44)
                .overlay(Squelette(style: .pulsation).frame(height: grande ? 16 : 10))
        } else {
            Text(texte)
                .font(police)
                .tracking(grande ? -0.3 : 0)
                .monospacedDigit()
                .foregroundStyle(alerte ? palette.tendu : grande ? palette.texte : palette.secondaire)
                .lineLimit(1)
        }
    }
}

/// Bouton du theme : aplat d'accent pour l'action principale, gris clair
/// sinon, teinte critique pour la desinstallation.
private struct BoutonClair: View {
    enum Style { case principal, gris, destructif }

    let titre: String
    let style: Style
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Text(titre)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(couleurTexte)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(couleurFond))
                .contentShape(Capsule())
        }
        .buttonStyle(StyleBoutonDessine())
    }

    private var couleurTexte: Color {
        switch style {
        case .principal: return palette.boutonTexte
        case .gris: return palette.texte
        case .destructif: return palette.critique
        }
    }

    private var couleurFond: Color {
        switch style {
        case .principal: return palette.boutonUni
        case .gris: return palette.creux
        case .destructif: return palette.critique.opacity(0.1)
        }
    }
}

private extension View {
    /// Carte du theme B, comme celles de la Surveillance : blanche et ombree
    /// en clair, un ton au-dessus du fond et bordee en sombre.
    func carteClair() -> some View {
        modifier(CarteClair())
    }
}

private struct CarteClair: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let forme = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(forme.fill(palette.surface)
                .shadow(color: palette.ombre.opacity(0.7), radius: 1, y: 0.5)
                .shadow(color: palette.ombre, radius: 10, y: 4))
            .overlay(forme.strokeBorder(palette.schema == .dark ? palette.bordure : .clear, lineWidth: 1))
    }
}

private extension Palette {
    /// Texte pose sur l'aplat d'accent : blanc en clair, le fond en sombre.
    var surAplat: Color { schema == .dark ? fond : .white }
}
