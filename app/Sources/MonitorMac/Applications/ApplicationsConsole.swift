import MonitorApp
import MonitorCore
import SwiftUI

/// Applications du theme C, « Console néon » (maquette C, spec étape 2
/// §4.3) : deux cadres en chasse fixe. A gauche, une invite `filtre>` et la
/// liste des apps, la selection marquee `>` ; a droite, l'app choisie, ses
/// traces par section `# …` avec des cases `[x]` / `[ ]`, puis le pied
/// (recapitulatif et `[désinstaller…]`, l'action en cours ou le bilan).
///
/// Tout le contenu vient de `PresentationApplications`, deja mis en forme ;
/// le filtre, le clavier et la confirmation sont tenus par le conteneur.
struct ApplicationsConsole: View {
    let p: PresentationApplications
    let filtre: Binding<String>
    let actions: ActionsApplications

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ColonneListe(p: p, filtre: filtre, actions: actions)
                .frame(width: 290)
            ColonneDetail(p: p, actions: actions)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 18)
    }
}

/// Police du theme : chasse fixe, quelle que soit la taille.
private func mono(_ taille: CGFloat, _ graisse: Font.Weight = .regular) -> Font {
    .system(size: taille, weight: graisse, design: .monospaced)
}

// MARK: Liste

private struct ColonneListe: View {
    let p: PresentationApplications
    let filtre: Binding<String>
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(tr("filtre>", "filter>"))
                    .foregroundStyle(palette.secondaire)
                    .accessibilityHidden(true)
                TextField(TextesApplications.rechercher, text: filtre)
                    .textFieldStyle(.plain)
                    .foregroundStyle(palette.texte)
                BoutonConsole(titre: tr("[relire]", "[reload]"), libelle: TextesApplications.relire, principal: false,
                              action: actions.relire)
                    .help(TextesApplications.relire)
                    .disabled(p.enCours)
            }
            .font(mono(11))
            .padding(.horizontal, 4)
            .padding(.bottom, 2)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if p.chargement {
                            HStack(spacing: 4) {
                                Text("> \(TextesApplications.lecture)")
                                    .font(mono(11))
                                    .foregroundStyle(palette.secondaire)
                                Curseur(couleur: palette.accent).frame(width: 7, height: 13)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            ForEach(0..<5, id: \.self) { _ in
                                Squelette(style: .curseur).frame(height: 14).padding(.vertical, 4)
                            }
                        }
                        ForEach(p.lignes) { ligne in
                            LigneConsole(ligne: ligne, selectionnee: ligne.id == p.selection, actions: actions)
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
        .padding(6)
        .frame(maxHeight: .infinity, alignment: .top)
        .cadreConsole()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une taille qui
/// arrive ne redessine que sa ligne.
private struct LigneConsole: View, Equatable {
    let ligne: PresentationApplications.LigneApplication
    let selectionnee: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneConsole, b: LigneConsole) -> Bool {
        a.ligne == b.ligne && a.selectionnee == b.selectionnee
    }

    var body: some View {
        Button { actions.choisir(ligne.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(selectionnee ? ">" : " ")
                    .font(mono(12, .bold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 14, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ligne.nom)
                        .font(mono(12, selectionnee ? .bold : .regular))
                        .foregroundStyle(selectionnee ? palette.accent : palette.texte)
                        .lineLimit(1)
                    if let sousTitre = ligne.sousTitre {
                        Text(sousTitre)
                            .font(mono(10))
                            .foregroundStyle(palette.secondaire)
                            .lineLimit(1)
                    }
                    if let dossier = ligne.dossierParent {
                        Text(dossier)
                            .font(mono(10))
                            .foregroundStyle(palette.secondaire)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 6)
                TailleConsole(texte: ligne.taille, enCours: ligne.tailleEnCours, alerte: ligne.tailleAlerte)
            }
            .opacity(ligne.attenue ? 0.45 : 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Rectangle().fill(selectionnee ? palette.accent.opacity(0.13)
                                         : survol ? palette.accent.opacity(0.05) : .clear))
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
                    EnteteConsole(d: d)
                        .padding(12)
                    Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: 1)
                    ScrollView(.vertical) {
                        CorpsConsole(d: d, verrou: p.enCours, actions: actions)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(maxHeight: .infinity)
                    Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: 1)
                    PiedConsole(d: d, enCours: p.enCours, bilan: p.bilan, actions: actions)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                }
            } else if let bilan = p.bilan {
                // L'app a quitte la liste : son bilan reste affiche.
                ScrollView(.vertical) {
                    BilanConsole(bilan: bilan, fermer: actions.fermerIssue)
                        .padding(14)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // Curseur fixe : au repos, rien ne clignote (spec étape 2 §4.6).
                (Text("> \(TextesApplications.choisissez) ").foregroundColor(palette.secondaire)
                 + Text("▌").foregroundColor(palette.accent))
                    .font(mono(12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .cadreConsole()
    }
}

private struct EnteteConsole: View {
    let d: PresentationApplications.DetailApplication

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(d.nom)
                    .font(mono(16, .bold))
                    .foregroundStyle(palette.accent)
                    .shadow(color: palette.lueur ? palette.accent.opacity(0.5) : .clear, radius: 6)
                    .lineLimit(1)
                Text(d.ligneIdentite)
                    .font(mono(10.5))
                    .foregroundStyle(palette.secondaire)
                    .lineLimit(1).truncationMode(.middle)
                Text(d.chemin)
                    .font(mono(10.5))
                    .foregroundStyle(palette.secondaire)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            TailleConsole(texte: d.taille, enCours: d.tailleEnCours, alerte: d.tailleAlerte, grande: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CorpsConsole: View {
    let d: PresentationApplications.DetailApplication
    /// Desinstallation en cours : les cases ne bougent plus.
    let verrou: Bool
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if d.rechercheEnCours {
                HStack(spacing: 4) {
                    Text("> \(TextesApplications.rechercheTraces)")
                        .foregroundStyle(palette.secondaire)
                    Curseur(couleur: palette.accent).frame(width: 7, height: 13)
                }
                .font(mono(11.5))
            }
            if let avertissement = d.avertissementAutreCopie {
                Text("[!] \(avertissement)")
                    .font(mono(11))
                    .foregroundStyle(palette.tendu)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let sansTrace = d.sansTrace {
                Text("> \(sansTrace)")
                    .font(mono(11))
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !d.compte.isEmpty {
                SectionConsole(titre: TextesApplications.compte, traces: d.compte, actions: actions)
                    .disabled(verrou)
            }
            if !d.systeme.isEmpty {
                SectionConsole(titre: TextesApplications.systeme, traces: d.systeme, actions: actions)
                    .disabled(verrou)
            }
            if !d.illisibles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    TitreSection(titre: d.titreIllisibles)
                    Text("> \(d.noteIllisibles)")
                        .foregroundStyle(palette.secondaire)
                    ForEach(d.illisibles, id: \.chemin) { e in
                        HStack(spacing: 6) {
                            Text(e.chemin)
                                .foregroundStyle(palette.texte)
                                .lineLimit(1).truncationMode(.middle)
                            Text(e.raison)
                                .foregroundStyle(palette.tendu)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if d.boutonAccesComplet {
                        BoutonConsole(titre: tr("[accès complet au disque…]", "[full disk access…]"), libelle: TextesApplications.accesComplet,
                                      principal: false, action: actions.ouvrirReglagesAcces)
                            .padding(.top, 2)
                    }
                }
                .font(mono(11))
            }
        }
    }
}

/// Titre de section en commentaire : `# votre compte`.
private struct TitreSection: View {
    let titre: String

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            Text("# ").accessibilityHidden(true)
            Text(titre).textCase(.lowercase)
        }
        .font(mono(11, .semibold))
        .foregroundStyle(palette.secondaire)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionConsole: View {
    let titre: String
    let traces: [PresentationApplications.LigneTrace]
    let actions: ActionsApplications

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitreSection(titre: titre).padding(.bottom, 3)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(traces) { trace in
                    LigneTraceConsole(trace: trace, actions: actions)
                        .equatable()
                }
            }
        }
    }
}

/// Une trace : sa case `[x]` a part (un element VoiceOver a elle), le reste
/// lu d'un bloc.
private struct LigneTraceConsole: View, Equatable {
    let trace: PresentationApplications.LigneTrace
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    nonisolated static func == (a: LigneTraceConsole, b: LigneTraceConsole) -> Bool {
        a.trace == b.trace
    }

    var body: some View {
        VStack(spacing: 0) {
            Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CaseTrace(coche: trace.coche, chemin: trace.chemin,
                          basculer: { actions.basculer(trace.id) }) { coche in
                    Text(coche ? "[x]" : "[ ]")
                        .font(mono(12, .bold))
                        .foregroundStyle(coche ? palette.accent : palette.secondaire)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(trace.chemin)
                                .foregroundStyle(palette.texte)
                                .lineLimit(1).truncationMode(.middle)
                                .help(trace.cheminComplet)
                            if trace.service {
                                // Le violet des services du theme A, comme dans A et B.
                                Text("(\(TextesApplications.service))").foregroundStyle(Color(hex: 0xD2A4FF))
                            }
                            if trace.lien {
                                Text("(\(TextesApplications.lien))").foregroundStyle(palette.secondaire)
                            }
                        }
                        .font(mono(11.5))
                        if let verifier = trace.aVerifier {
                            Text("! \(verifier)")
                                .font(mono(10.5))
                                .foregroundStyle(palette.aVerifier)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 6)
                    TailleConsole(texte: trace.taille, enCours: trace.tailleEnCours, alerte: trace.tailleAlerte)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 5)
        }
    }
}

// MARK: Pied et bilan

private struct PiedConsole: View {
    let d: PresentationApplications.DetailApplication
    let enCours: Bool
    let bilan: PresentationApplications.BilanPresente?
    let actions: ActionsApplications

    @Environment(\.palette) private var palette

    var body: some View {
        if enCours {
            HStack(spacing: 4) {
                Text("> \(TextesApplications.enCours)")
                    .font(mono(11.5))
                    .foregroundStyle(palette.secondaire)
                Curseur(couleur: palette.accent).frame(width: 7, height: 13)
                Spacer(minLength: 0)
            }
        } else if let bilan {
            // Beaucoup d'echecs : le bilan defile, le detail garde sa place.
            if bilan.echecs.count > 3 {
                ScrollView(.vertical) { BilanConsole(bilan: bilan, fermer: actions.fermerIssue) }
                    .frame(height: 200)
            } else {
                BilanConsole(bilan: bilan, fermer: actions.fermerIssue)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let recap = d.recapitulatif {
                    Text(recap)
                        .font(mono(11.5))
                        .foregroundStyle(palette.texte)
                }
                Spacer(minLength: 8)
                BoutonConsole(titre: tr("[désinstaller…]", "[uninstall…]"), libelle: TextesApplications.desinstaller,
                              principal: true, couleur: palette.critique, action: actions.desinstaller)
                    .disabled(!d.peutDesinstaller)
            }
        }
    }
}

/// Bilan de la desinstallation : titre, message (en tendu pour un arret
/// refuse), echecs un par un, puis `[OK]`.
private struct BilanConsole: View {
    let bilan: PresentationApplications.BilanPresente
    let fermer: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(bilan.titre)
                .font(mono(13, .bold))
                .foregroundStyle(palette.accent)
                .shadow(color: palette.lueur ? palette.accent.opacity(0.45) : .clear, radius: 5)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(bilan.messages.enumerated()), id: \.offset) { i, message in
                Text(i == 0 && bilan.refus ? "[!] \(message)" : "> \(message)")
                    .font(mono(i == 0 ? 11.5 : 10.5))
                    .foregroundStyle(i == 0 ? (bilan.refus ? palette.tendu : palette.texte) : palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !bilan.echecs.isEmpty {
                TitreSection(titre: bilan.titreEchecs)
                    .padding(.top, 4)
                ForEach(bilan.echecs, id: \.chemin) { echec in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(echec.chemin)
                            .foregroundStyle(palette.texte)
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        Text("  \(echec.raison)")
                            .foregroundStyle(palette.tendu)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(mono(11))
                    .accessibilityElement(children: .combine)
                }
            }
            BoutonConsole(titre: "[OK]", libelle: TextesApplications.ok, principal: true, action: fermer)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Briques

/// Taille ecrite ; pendant la mesure, un curseur a la place du chiffre.
private struct TailleConsole: View {
    let texte: String
    let enCours: Bool
    let alerte: Bool
    var grande = false

    @Environment(\.palette) private var palette

    private var police: Font { mono(grande ? 15 : 11, grande ? .bold : .regular) }

    var body: some View {
        if enCours {
            // Un blanc a la police du chiffre porte la ligne de base : la
            // ligne garde sa hauteur et son alignement quand le chiffre arrive.
            Text(" ")
                .font(police)
                .frame(width: grande ? 64 : 40)
                .overlay(Squelette(style: .curseur).frame(height: grande ? 16 : 12))
        } else {
            Text(texte)
                .font(police)
                .foregroundStyle(alerte ? palette.tendu : grande ? palette.accent : palette.texte)
                .shadow(color: grande && palette.lueur && !alerte ? palette.accent.opacity(0.5) : .clear, radius: 6)
                .lineLimit(1)
        }
    }
}

/// Bouton entre crochets, comme `[arrêter]` dans la Surveillance ; VoiceOver
/// lit le titre exact de l'action.
private struct BoutonConsole: View {
    let titre: String
    let libelle: String
    let principal: Bool
    var couleur: Color?
    let action: () -> Void

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        let teinte = couleur ?? (principal ? palette.accent : palette.texte)
        Button(action: action) {
            Text(titre)
                .font(mono(11.5, .semibold))
                .foregroundStyle(teinte)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(teinte.opacity(survol ? 0.14 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(StyleBoutonDessine())
        .onHover { survol = $0 }
        .accessibilityLabel(libelle)
    }
}

/// Une ligne horizontale au milieu du cadre, a tracer en tirets.
private struct Tirets: Shape {
    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        chemin.move(to: CGPoint(x: rect.minX, y: rect.midY))
        chemin.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return chemin
    }
}

private extension View {
    /// Cadre du theme C, comme ceux de la Surveillance : liseré de la
    /// palette, coins a peine arrondis, fond qui descend de la surface au noir.
    func cadreConsole() -> some View {
        modifier(CadreConsole())
    }
}

private struct CadreConsole: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let forme = RoundedRectangle(cornerRadius: 6)
        content
            .background(forme.fill(LinearGradient(colors: [palette.surface, palette.fond],
                                                  startPoint: .top, endPoint: .bottom)))
            .overlay(forme.strokeBorder(palette.bordure, lineWidth: 1))
    }
}
