import MonitorApp
import SwiftUI

/// Explorateur du theme A, « Cartes sombres » (maquette A, spec étape 2
/// §4.3) : le fil d'Ariane et les commandes dans une carte en tete, la liste
/// dans une carte, chaque ligne avec sa barre relative au plus gros enfant
/// mesure, et la selection dans un panneau a droite.
///
/// Tout le contenu vient de `PresentationExplorateur`, deja mis en forme ; la
/// selection, le clavier et les dialogues sont tenus par le conteneur.
struct ExplorateurCartes: View {
    let p: PresentationExplorateur
    let selection: String?
    let actions: ActionsExplorateur

    var body: some View {
        if p.phase == .accueil {
            AccueilCartes(actions: actions)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                CarteEntete(p: p, actions: actions)
                HStack(alignment: .top, spacing: 10) {
                    ListeCartes(p: p, selection: selection, actions: actions)
                    PanneauSelection(selection: p.selection, actions: actions)
                        .frame(width: 200)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
    }
}

// MARK: Accueil

private struct AccueilCartes: View {
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(LinearGradient(colors: palette.degrade, startPoint: .topLeading,
                                                endPoint: .bottomTrailing))
                .accessibilityHidden(true)
            Text(TextesExplorateur.titreAccueil)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(palette.texte)
            Text(TextesExplorateur.texteAccueil)
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.secondaire)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 460)
            VStack(spacing: 8) {
                BoutonCartes(titre: TextesExplorateur.analyserDossier, style: .principal, action: actions.analyser)
                BoutonCartes(titre: TextesExplorateur.accesComplet, style: .contour,
                             action: actions.ouvrirReglagesAcces)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 560)
        .carteSombre()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: En-tete

private struct CarteEntete: View {
    let p: PresentationExplorateur
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FilAriane(elements: p.filAriane, remonter: actions.remonter)
                Spacer(minLength: 8)
                if let libelle = p.boutonNodeModules {
                    BoutonCartes(titre: libelle, style: .contour, action: actions.afficherNodeModules)
                }
                if p.phase.enCours {
                    BoutonCartes(titre: TextesExplorateur.arreter, style: .contour, action: actions.arreter)
                } else {
                    BoutonCartes(titre: TextesExplorateur.analyserANouveau, style: .principal,
                                 action: actions.analyser)
                }
            }
            switch p.phase {
            case let .enCours(avancement, fraction):
                HStack(spacing: 10) {
                    // Total encore inconnu : un reflet, pas une barre a zero.
                    Group {
                        if let fraction {
                            Barre(fraction: fraction, couleurs: palette.degrade)
                                .background(Capsule().fill(palette.creux))
                        } else {
                            Squelette(style: .reflet)
                        }
                    }
                    .frame(width: 160, height: 5)
                    Text(avancement)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaire)
                        .lineLimit(1).truncationMode(.middle)
                }
                .accessibilityElement(children: .combine)
            case .arretee:
                Label(TextesExplorateur.interrompue, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.tendu)
            case .accueil, .terminee:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .carteSombre()
    }
}

private struct FilAriane: View {
    let elements: [PresentationExplorateur.ElementAriane]
    let remonter: (Int) -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(elements.enumerated()), id: \.element.id) { i, element in
                if i > 0 {
                    Text("›").foregroundStyle(palette.secondaire).accessibilityHidden(true)
                }
                if element.courant {
                    Text(element.nom)
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.texte)
                } else {
                    Button { remonter(i - 1) } label: {
                        Text(element.nom).foregroundStyle(palette.secondaire)
                    }
                    .buttonStyle(StyleBoutonDessine())
                }
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

// MARK: Liste

private struct ListeCartes: View {
    let p: PresentationExplorateur
    let selection: String?
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if p.lignes.isEmpty, p.phase.enCours {
                        ForEach(0..<4, id: \.self) { _ in
                            Squelette(style: .reflet).frame(height: 22).padding(.vertical, 8)
                        }
                    }
                    ForEach(Array(p.lignes.enumerated()), id: \.element.id) { i, ligne in
                        LigneCartes(ligne: ligne, selectionnee: ligne.id == selection, premiere: i == 0,
                                    actions: actions)
                            .equatable()
                    }
                    if let message = p.messageDossier {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaire)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .onChange(of: selection) { id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .carteSombre()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une publication
/// du modele pendant l'analyse ne redessine que les lignes qui ont change.
private struct LigneCartes: View, Equatable {
    let ligne: PresentationExplorateur.LigneNoeud
    let selectionnee: Bool
    let premiere: Bool
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneCartes, b: LigneCartes) -> Bool {
        a.ligne == b.ligne && a.selectionnee == b.selectionnee && a.premiere == b.premiere
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // VoiceOver lit la ligne d'un bloc ; le bouton d'ouverture reste
            // a part, un element a lui.
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: ligne.genre.symbole)
                    .font(.system(size: 13))
                    .foregroundStyle(selectionnee ? palette.accent : palette.secondaire)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ligne.nom)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.texte)
                        .lineLimit(1).truncationMode(.middle)
                    if let reco = ligne.reconnaissance {
                        (Text(reco.titre).bold() + Text(" — " + reco.explication))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaire)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let message = ligne.message {
                        Text(message)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.secondaire)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    barre.padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                TailleLigne(ligne: ligne)
                    .frame(width: 150, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selectionnee ? .isSelected : [])
            .accessibilityAction { actions.selectionner(ligne.id) }

            Group {
                if ligne.navigable {
                    Button { actions.ouvrir(ligne.id) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.secondaire)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(StyleBoutonDessine())
                    .accessibilityLabel(TextesExplorateur.ouvrir)
                } else {
                    Color.clear.frame(width: 22, height: 22)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(selectionnee ? palette.accent.opacity(0.16) : survol ? palette.creux : .clear))
        .overlay(alignment: .top) {
            if !premiere { Rectangle().fill(palette.bordure).frame(height: 1).padding(.horizontal, 4) }
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { if ligne.navigable { actions.ouvrir(ligne.id) } })
        .simultaneousGesture(TapGesture().onEnded { actions.selectionner(ligne.id) })
        .onHover { survol = $0 }
    }

    /// Barre relative au plus gros enfant mesure ; sans fraction, aucune
    /// barre, pas meme la piste : une piste vide se lirait comme un zero.
    @ViewBuilder
    private var barre: some View {
        if let fraction = ligne.fractionBarre {
            Barre(fraction: fraction, couleurs: palette.degrade)
                .background(Capsule().fill(palette.creux))
                .frame(height: 5)
        } else if ligne.natureTaille == .enMesure {
            Squelette(style: .reflet).frame(height: 5)
        }
    }
}

private struct TailleLigne: View {
    let ligne: PresentationExplorateur.LigneNoeud

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if ligne.natureTaille == .octets {
                Text(ligne.taille)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.texte)
            } else {
                Text(ligne.taille)
                    .font(.system(size: 11, weight: ligne.natureTaille == .refusee ? .medium : .regular))
                    .foregroundStyle(palette.couleur(ligne.natureTaille))
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ligne.incomplet {
                Text(TextesExplorateur.incomplet)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.tendu)
            }
        }
    }
}

// MARK: Selection

private struct PanneauSelection: View {
    let selection: PresentationExplorateur.SelectionExplorateur?
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SÉLECTION")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(palette.secondaire)
                .accessibilityHidden(true)
            if let s = selection {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.nom)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.texte)
                        .lineLimit(2).truncationMode(.middle)
                    // Un refus ou une mesure en cours n'est pas un chiffre :
                    // habille comme dans les lignes.
                    if s.natureTaille == .octets {
                        Text(s.taille)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(palette.texte)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(s.taille)
                            .font(.system(size: 11, weight: s.natureTaille == .refusee ? .medium : .regular))
                            .foregroundStyle(palette.couleur(s.natureTaille))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                switch s.politique {
                case .corbeille:
                    BoutonCartes(titre: TextesExplorateur.corbeille, style: .destructif,
                                 action: actions.mettreALaCorbeille)
                case .gereParCatalogue:
                    Text(TextesExplorateur.gere)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                    BoutonCartes(titre: TextesExplorateur.ouvrirEspaceDisque, style: .principal,
                                 action: actions.ouvrirEspaceDisque)
                case .afficherSeulement(let raison):
                    BoutonCartes(titre: TextesExplorateur.corbeille, style: .destructif) {}
                        .disabled(true)
                    Text(raison)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                BoutonCartes(titre: TextesExplorateur.afficherFinder, style: .contour,
                             action: actions.afficherDansFinder)
            } else {
                Text(TextesExplorateur.selectionnez)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .carteSombre()
    }
}

// MARK: Briques

/// Bouton du theme : degrade d'accent pour l'action principale, contour
/// clair sinon, contour critique pour la Corbeille.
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
                // Le fond sur le degrade : le blanc ne tient pas 4,5:1 sur
                // l'accent cyan.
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
                        Capsule().fill(palette.critique.opacity(0.12))
                            .overlay(Capsule().strokeBorder(palette.critique.opacity(0.5), lineWidth: 1))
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
