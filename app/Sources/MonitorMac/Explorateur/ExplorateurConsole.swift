import MonitorApp
import MonitorCore
import SwiftUI

/// Explorateur du theme C, « Console néon » (maquette C, spec étape 2
/// §4.3) : facon `du`, une invite `$ du ~/…` avec l'avancement et un curseur
/// qui clignote pendant l'analyse, un tableau NOM / PART / TAILLE en chasse
/// fixe (la part en caracteres, relative au plus gros enfant mesure), et la
/// selection sur une ligne en bas.
///
/// Tout le contenu vient de `PresentationExplorateur`, deja mis en forme ; la
/// selection, le clavier et les dialogues sont tenus par le conteneur.
struct ExplorateurConsole: View {
    let p: PresentationExplorateur
    let selection: String?
    let actions: ActionsExplorateur

    var body: some View {
        if p.phase == .accueil {
            AccueilConsole(actions: actions)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Invite(p: p, actions: actions)
                TableauConsole(p: p, selection: selection, actions: actions)
                LigneSelection(selection: p.selection, actions: actions)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
    }
}

/// Police du theme : chasse fixe, quelle que soit la taille.
private func mono(_ taille: CGFloat, _ graisse: Font.Weight = .regular) -> Font {
    .system(size: taille, weight: graisse, design: .monospaced)
}

// MARK: Accueil

private struct AccueilConsole: View {
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Curseur fixe : au repos, rien ne clignote (spec étape 2 §4.6).
            (Text("$ du ~ ").foregroundColor(palette.secondaire) + Text("▌").foregroundColor(palette.accent))
                .font(mono(12))
                .accessibilityHidden(true)
            Text(TextesExplorateur.titreAccueil)
                .font(mono(16, .bold))
                .foregroundStyle(palette.accent)
                .shadow(color: palette.lueur ? palette.accent.opacity(0.5) : .clear, radius: 6)
            Text(TextesExplorateur.texteAccueil)
                .font(mono(11.5))
                .foregroundStyle(palette.secondaire)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                BoutonConsole(titre: tr("[analyser mon dossier personnel]", "[scan my home folder]"), libelle: TextesExplorateur.analyserDossier,
                              principal: true, action: actions.analyser)
                BoutonConsole(titre: tr("[accès complet au disque…]", "[full disk access…]"), libelle: TextesExplorateur.accesComplet,
                              principal: false, action: actions.ouvrirReglagesAcces)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: 580, alignment: .leading)
        .cadreConsole()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Invite

private struct Invite: View {
    let p: PresentationExplorateur
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 0) {
                Text("$ du ").foregroundStyle(palette.secondaire).accessibilityHidden(true)
                Chemin(elements: p.filAriane, remonter: actions.remonter)
                if case let .enCours(avancement, _) = p.phase {
                    Text(tr(" · analyse \(avancement) ", " · scan \(avancement) "))
                        .foregroundStyle(palette.secondaire)
                        .lineLimit(1).truncationMode(.middle)
                    Curseur(couleur: palette.accent).frame(width: 7, height: 13)
                }
                Spacer(minLength: 10)
                if let libelle = p.boutonNodeModules {
                    BoutonConsole(titre: "[\(libelle)]", libelle: libelle, principal: false,
                                  action: actions.afficherNodeModules)
                        .padding(.trailing, 8)
                }
                if p.phase.enCours {
                    BoutonConsole(titre: tr("[arrêter]", "[stop]"), libelle: TextesExplorateur.arreter, principal: true,
                                  action: actions.arreter)
                } else {
                    BoutonConsole(titre: tr("[analyser à nouveau]", "[scan again]"), libelle: TextesExplorateur.analyserANouveau,
                                  principal: true, action: actions.analyser)
                }
            }
            .font(mono(11.5))
            if p.phase == .arretee {
                Text("[!] \(TextesExplorateur.interrompue)")
                    .font(mono(11))
                    .foregroundStyle(palette.tendu)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cadreConsole()
    }
}

/// Le chemin comme un argument de `du` : `~/Library/Developer`, chaque
/// dossier parent cliquable pour y remonter.
private struct Chemin: View {
    let elements: [PresentationExplorateur.ElementAriane]
    let remonter: (Int) -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(elements.enumerated()), id: \.element.id) { i, element in
                if i > 0 { Text("/").foregroundStyle(palette.secondaire).accessibilityHidden(true) }
                if element.courant {
                    Text(element.nom).foregroundStyle(palette.texte).fontWeight(.semibold)
                } else {
                    Button { remonter(i - 1) } label: {
                        Text(element.nom).foregroundStyle(palette.accent)
                    }
                    .buttonStyle(StyleBoutonDessine())
                }
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .layoutPriority(1)
    }
}

// MARK: Tableau

/// Largeurs fixes, pour que les colonnes ne bougent pas pendant l'analyse.
private enum Colonne {
    static let part: CGFloat = 150
    static let taille: CGFloat = 150
    static let espace: CGFloat = 10
    /// Cases de la part : la ligne du plus gros enfant les remplit toutes.
    static let cases = 16
}

private struct TableauConsole: View {
    let p: PresentationExplorateur
    let selection: String?
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Colonne.espace) {
                Text(tr("NOM", "NAME")).frame(maxWidth: .infinity, alignment: .leading)
                Text(tr("PART", "SHARE")).frame(width: Colonne.part, alignment: .leading)
                Text(tr("TAILLE", "SIZE")).frame(width: Colonne.taille, alignment: .trailing)
            }
            .font(mono(10.5, .semibold))
            .foregroundStyle(palette.secondaire)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(p.lignes) { ligne in
                            LigneConsole(ligne: ligne, selectionnee: ligne.id == selection, actions: actions)
                                .equatable()
                        }
                        if let message = p.messageDossier {
                            Text("> \(message)")
                                .font(mono(10.5))
                                .foregroundStyle(palette.secondaire)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 8)
                        }
                    }
                }
                .onChange(of: selection) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .cadreConsole()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une publication
/// du modele pendant l'analyse ne redessine que les lignes qui ont change.
private struct LigneConsole: View, Equatable {
    let ligne: PresentationExplorateur.LigneNoeud
    let selectionnee: Bool
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneConsole, b: LigneConsole) -> Bool {
        a.ligne == b.ligne && a.selectionnee == b.selectionnee
    }

    var body: some View {
        VStack(spacing: 0) {
            Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                marque
                    .frame(width: 18, alignment: .leading)
                // VoiceOver lit les colonnes d'un bloc ; le bouton
                // d'ouverture (la marque `▸`) reste a part.
                HStack(alignment: .firstTextBaseline, spacing: Colonne.espace) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            HStack(spacing: 0) {
                                Text(ligne.nom).lineLimit(1).truncationMode(.middle)
                                if ligne.navigable { Text("/").accessibilityHidden(true) }
                            }
                            .font(mono(12, selectionnee ? .bold : .regular))
                            .foregroundStyle(selectionnee ? palette.accent : palette.texte)
                            if let reco = ligne.reconnaissance {
                                Text("# \(reco.titre)")
                                    .font(mono(10.5))
                                    .foregroundStyle(palette.secondaire)
                                    .lineLimit(1)
                            }
                        }
                        if let reco = ligne.reconnaissance {
                            Text("  \(reco.explication)")
                                .font(mono(10))
                                .foregroundStyle(palette.secondaire)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let message = ligne.message {
                            Text("> \(message)")
                                .font(mono(10.5, .medium))
                                .foregroundStyle(palette.secondaire)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    part
                        .frame(width: Colonne.part, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(ligne.taille)
                            .font(mono(ligne.natureTaille == .octets ? 12 : 10.5,
                                       ligne.natureTaille == .octets ? .bold : .regular))
                            .foregroundStyle(palette.couleur(ligne.natureTaille))
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        if ligne.incomplet {
                            Text(TextesExplorateur.incomplet)
                                .font(mono(10))
                                .foregroundStyle(palette.tendu)
                        }
                    }
                    .frame(width: Colonne.taille, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selectionnee ? .isSelected : [])
                .accessibilityAction { actions.selectionner(ligne.id) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Rectangle().fill(selectionnee ? palette.accent.opacity(0.13)
                                         : survol ? palette.accent.opacity(0.05) : .clear))
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { if ligne.navigable { actions.ouvrir(ligne.id) } })
        .simultaneousGesture(TapGesture().onEnded { actions.selectionner(ligne.id) })
        .onHover { survol = $0 }
    }

    /// `▸` ouvre un dossier navigable ; `>` marque la selection.
    @ViewBuilder
    private var marque: some View {
        if ligne.navigable {
            Button { actions.ouvrir(ligne.id) } label: {
                Text(selectionnee ? ">" : "▸")
                    .font(mono(12, .bold))
                    .foregroundStyle(selectionnee ? palette.accent : palette.secondaire)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StyleBoutonDessine())
            .accessibilityLabel(TextesExplorateur.ouvrir)
        } else {
            Text(selectionnee ? ">" : " ")
                .font(mono(12, .bold))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
        }
    }

    /// Part en caracteres. Sans fraction (pas mesure en octets), rien : une
    /// part vide se lirait comme un zero. Une part non nulle trop petite pour
    /// une case garde un trait fin.
    @ViewBuilder
    private var part: some View {
        if let fraction = ligne.fractionBarre {
            let pleines = Int((max(0, min(1, fraction)) * Double(Colonne.cases)).rounded())
            Text(pleines > 0 ? String(repeating: "█", count: pleines) : "▏")
                .font(mono(11))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .accessibilityHidden(true)
        } else {
            Text(" ").font(mono(11))
        }
    }
}

// MARK: Selection

private struct LigneSelection: View {
    let selection: PresentationExplorateur.SelectionExplorateur?
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let s = selection {
                (Text(tr("sélection : ", "selection: ")).foregroundColor(palette.secondaire)
                 + Text(s.nom).foregroundColor(palette.texte).bold()
                 + Text(" \(s.taille)")
                    .font(mono(s.natureTaille == .octets ? 11.5 : 10.5))
                    .foregroundColor(s.natureTaille == .octets ? palette.accent : palette.couleur(s.natureTaille)))
                    .lineLimit(1).truncationMode(.middle)
                switch s.politique {
                case .corbeille:
                    Spacer(minLength: 8)
                    BoutonConsole(titre: tr("[mettre à la Corbeille]", "[move to Trash]"), libelle: TextesExplorateur.corbeille,
                                  principal: true, couleur: palette.critique,
                                  action: actions.mettreALaCorbeille)
                case .gereParCatalogue:
                    Text("— \(TextesExplorateur.gere)").foregroundStyle(palette.secondaire)
                    Spacer(minLength: 8)
                    BoutonConsole(titre: tr("[ouvrir Espace disque]", "[open Disk Space]"), libelle: TextesExplorateur.ouvrirEspaceDisque,
                                  principal: true, action: actions.ouvrirEspaceDisque)
                case .afficherSeulement(let raison):
                    Text("— \(raison)")
                        .foregroundStyle(palette.secondaire)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    // Critique attenue par l'etat desactive, comme dans A et B.
                    BoutonConsole(titre: tr("[mettre à la Corbeille]", "[move to Trash]"), libelle: TextesExplorateur.corbeille,
                                  principal: true, couleur: palette.critique, action: {})
                        .disabled(true)
                }
                BoutonConsole(titre: tr("[afficher dans le Finder]", "[show in Finder]"), libelle: TextesExplorateur.afficherFinder,
                              principal: false, action: actions.afficherDansFinder)
            } else {
                Text(TextesExplorateur.selectionnez).foregroundStyle(palette.secondaire)
                Spacer(minLength: 0)
            }
        }
        .font(mono(11.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cadreConsole()
    }
}

// MARK: Briques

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
