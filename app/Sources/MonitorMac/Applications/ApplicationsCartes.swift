import MonitorApp
import SwiftUI

/// Applications du theme A, « Cartes sombres » (maquette A, spec étape 2
/// §4.3) : deux colonnes de cartes. A gauche, la recherche et la liste des
/// apps ; a droite, l'en-tete de l'app choisie, ses traces par section avec
/// leurs cases, puis le pied (recapitulatif et « Désinstaller… », l'action
/// en cours ou le bilan).
///
/// Tout le contenu vient de `PresentationApplications`, deja mis en forme ;
/// le filtre, le clavier et la confirmation sont tenus par le conteneur.
struct ApplicationsCartes: View {
    let p: PresentationApplications
    let filtre: Binding<String>
    let actions: ActionsApplications

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ColonneListe(p: p, filtre: filtre, actions: actions)
                .frame(width: 270)
            ColonneDetail(p: p, actions: actions)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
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
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.bordure, lineWidth: 1))
                Button(action: actions.relire) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.secondaire)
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
                                Squelette(style: .reflet).frame(height: 26).padding(.vertical, 5)
                            }
                            Text(TextesApplications.lecture)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaire)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 6)
                        }
                        ForEach(p.lignes) { ligne in
                            LigneCartes(ligne: ligne, selectionnee: ligne.id == p.selection, actions: actions)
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
        .carteSombre()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une taille qui
/// arrive ne redessine que sa ligne.
private struct LigneCartes: View, Equatable {
    let ligne: PresentationApplications.LigneApplication
    let selectionnee: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneCartes, b: LigneCartes) -> Bool {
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
                TailleCartes(texte: ligne.taille, enCours: ligne.tailleEnCours, alerte: ligne.tailleAlerte)
            }
            .opacity(ligne.attenue ? 0.45 : 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selectionnee ? palette.accent.opacity(0.2) : survol ? palette.creux : .clear))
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
        if let d = p.detail {
            VStack(alignment: .leading, spacing: 10) {
                EnteteCartes(d: d)
                    .padding(12)
                    .carteSombre()
                ScrollView(.vertical) {
                    CorpsCartes(d: d, verrou: p.enCours, actions: actions)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: .infinity)
                .carteSombre()
                PiedCartes(d: d, enCours: p.enCours, bilan: p.bilan, actions: actions)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .carteSombre()
            }
        } else if let bilan = p.bilan {
            // L'app a quitte la liste : son bilan reste affiche.
            ScrollView(.vertical) {
                BilanCartes(bilan: bilan, fermer: actions.fermerIssue)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .carteSombre()
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 26))
                    .foregroundStyle(LinearGradient(colors: palette.degrade, startPoint: .topLeading,
                                                    endPoint: .bottomTrailing))
                    .accessibilityHidden(true)
                Text(TextesApplications.choisissez)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaire)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .carteSombre()
        }
    }
}

private struct EnteteCartes: View {
    let d: PresentationApplications.DetailApplication

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconeApplication(url: d.url, cote: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.nom)
                    .font(.system(size: 15, weight: .bold))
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
            TailleCartes(texte: d.taille, enCours: d.tailleEnCours, alerte: d.tailleAlerte, grande: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CorpsCartes: View {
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
                        Squelette(style: .reflet).frame(height: 16)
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
            }
            if let sansTrace = d.sansTrace {
                Text(sansTrace)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !d.compte.isEmpty {
                SectionCartes(titre: TextesApplications.compte, traces: d.compte, actions: actions)
                    .disabled(verrou)
            }
            if !d.systeme.isEmpty {
                SectionCartes(titre: TextesApplications.systeme, traces: d.systeme, actions: actions)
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
                        BoutonCartes(titre: TextesApplications.accesComplet, style: .contour,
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
            .font(.system(size: 10.5, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.7)
            .foregroundStyle(palette.secondaire)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionCartes: View {
    let titre: String
    let traces: [PresentationApplications.LigneTrace]
    let actions: ActionsApplications

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitreSection(titre: titre).padding(.bottom, 4)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(traces.enumerated()), id: \.element.id) { i, trace in
                    LigneTraceCartes(trace: trace, premiere: i == 0, actions: actions)
                        .equatable()
                }
            }
        }
    }
}

/// Une trace : sa case a part (un element VoiceOver a elle), le reste lu
/// d'un bloc.
private struct LigneTraceCartes: View, Equatable {
    let trace: PresentationApplications.LigneTrace
    let premiere: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    nonisolated static func == (a: LigneTraceCartes, b: LigneTraceCartes) -> Bool {
        a.trace == b.trace && a.premiere == b.premiere
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CaseTrace(coche: trace.coche, chemin: trace.chemin, basculer: { actions.basculer(trace.id) }) { coche in
                Image(systemName: coche ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(coche ? palette.accent : palette.secondaire)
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
                            Pastille(texte: TextesApplications.service, fond: Color(hex: 0xB46BFF).opacity(0.2),
                                     couleur: Color(hex: 0xD2A4FF))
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
                TailleCartes(texte: trace.taille, enCours: trace.tailleEnCours, alerte: trace.tailleAlerte)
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

private struct PiedCartes: View {
    let d: PresentationApplications.DetailApplication
    let enCours: Bool
    let bilan: PresentationApplications.BilanPresente?
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        if enCours {
            HStack(spacing: 10) {
                Squelette(style: .reflet).frame(width: 90, height: 6)
                Text(TextesApplications.enCours)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
                Spacer(minLength: 0)
            }
        } else if let bilan {
            // Beaucoup d'echecs : le bilan defile, le detail garde sa place.
            if bilan.echecs.count > 3 {
                ScrollView(.vertical) { BilanCartes(bilan: bilan, fermer: actions.fermerIssue) }
                    .frame(height: 200)
            } else {
                BilanCartes(bilan: bilan, fermer: actions.fermerIssue)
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
                BoutonCartes(titre: TextesApplications.desinstaller, style: .destructif, action: actions.desinstaller)
                    .disabled(!d.peutDesinstaller)
            }
        }
    }
}

/// Bilan de la desinstallation : titre, message (en tendu pour un arret
/// refuse), echecs un par un, puis « OK ».
private struct BilanCartes: View {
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
            BoutonCartes(titre: TextesApplications.ok, style: .principal, action: fermer)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Briques

/// Taille ecrite ; pendant la mesure, un reflet a la place du chiffre.
private struct TailleCartes: View {
    let texte: String
    let enCours: Bool
    let alerte: Bool
    var grande = false

    @Environment(\.palette) private var palette

    private var police: Font { grande ? .system(size: 18, weight: .bold, design: .rounded) : .system(size: 11.5, weight: .semibold) }

    var body: some View {
        if enCours {
            // Un blanc a la police du chiffre porte la ligne de base : la
            // ligne garde sa hauteur et son alignement quand le chiffre arrive.
            Text(" ")
                .font(police)
                .frame(width: grande ? 70 : 44)
                .overlay(Squelette(style: .reflet).frame(height: grande ? 16 : 10))
        } else {
            Text(texte)
                .font(police)
                .monospacedDigit()
                .foregroundStyle(alerte ? palette.tendu : grande ? palette.texte : palette.secondaire)
                .lineLimit(1)
        }
    }
}

/// Bouton du theme : degrade d'accent pour l'action principale, contour
/// clair sinon, teinte critique pour la desinstallation.
private struct BoutonCartes: View {
    enum Style { case principal, contour, destructif }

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
                .background {
                    switch style {
                    case .principal:
                        Capsule().fill(LinearGradient(colors: palette.degrade,
                                                      startPoint: .leading, endPoint: .trailing))
                    case .contour:
                        Capsule().strokeBorder(palette.texte.opacity(0.22), lineWidth: 1)
                    case .destructif:
                        Capsule().fill(palette.critique.opacity(0.14))
                            .overlay(Capsule().strokeBorder(palette.critique.opacity(0.55), lineWidth: 1))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(StyleBoutonDessine())
    }

    private var couleurTexte: Color {
        switch style {
        case .principal: return palette.fond
        case .contour: return palette.texte
        case .destructif: return palette.critique
        }
    }
}

private extension View {
    /// Carte du theme A, comme celles de la Surveillance : surface
    /// translucide de la palette, liseré clair, sans flou ni ombre.
    func carteSombre() -> some View {
        modifier(CarteSombre())
    }
}

private struct CarteSombre: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let forme = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background(forme.fill(palette.surface))
            .clipShape(forme)
            .overlay(forme.strokeBorder(palette.bordure, lineWidth: 1))
    }
}
