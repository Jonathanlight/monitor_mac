import MonitorApp
import MonitorCore
import SwiftUI

/// Explorateur du theme B, « Clair épuré » (maquette B, spec étape 2 §4.3) :
/// le fil d'Ariane et les commandes en tete, une carte d'avancement pendant
/// l'analyse, la liste dans une carte blanche (barre relative de largeur
/// fixe, taille ecrite a cote), et la selection dans une carte en bas.
///
/// Tout le contenu vient de `PresentationExplorateur`, deja mis en forme ; la
/// selection, le clavier et les dialogues sont tenus par le conteneur.
struct ExplorateurClair: View {
    let p: PresentationExplorateur
    let selection: String?
    let actions: ActionsExplorateur

    var body: some View {
        if p.phase == .accueil {
            AccueilClair(actions: actions)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Entete(p: p, actions: actions)
                switch p.phase {
                case let .enCours(avancement, fraction):
                    CarteAvancement(avancement: avancement, fraction: fraction)
                case .arretee:
                    BandeauInterrompu()
                case .accueil, .terminee:
                    EmptyView()
                }
                ListeClair(p: p, selection: selection, actions: actions)
                CarteSelection(selection: p.selection, actions: actions)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
    }
}

// MARK: Accueil

private struct AccueilClair: View {
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            Text(TextesExplorateur.titreAccueil)
                .font(.system(size: 21, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(palette.texte)
            Text(TextesExplorateur.texteAccueil)
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.secondaire)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 460)
            HStack(spacing: 8) {
                BoutonClair(titre: TextesExplorateur.analyserDossier, style: .principal, action: actions.analyser)
                BoutonClair(titre: TextesExplorateur.accesComplet, style: .gris,
                            action: actions.ouvrirReglagesAcces)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 560)
        .carteClair()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: En-tete

private struct Entete: View {
    let p: PresentationExplorateur
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(Array(p.filAriane.enumerated()), id: \.element.id) { i, element in
                    if i > 0 {
                        Text("›").foregroundStyle(palette.secondaire).accessibilityHidden(true)
                    }
                    if element.courant {
                        Text(element.nom).fontWeight(.semibold).foregroundStyle(palette.texte)
                    } else {
                        Button { actions.remonter(i - 1) } label: {
                            Text(element.nom).foregroundStyle(palette.accent)
                        }
                        .buttonStyle(StyleBoutonDessine())
                    }
                }
            }
            .font(.system(size: 13))
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if let libelle = p.boutonNodeModules {
                BoutonClair(titre: libelle, style: .gris, action: actions.afficherNodeModules)
            }
            if p.phase.enCours {
                BoutonClair(titre: TextesExplorateur.arreter, style: .gris, action: actions.arreter)
            } else {
                BoutonClair(titre: TextesExplorateur.analyserANouveau, style: .principal, action: actions.analyser)
            }
        }
    }
}

/// Carte d'avancement de la maquette B : « Analyse », la barre, puis le
/// compte et le dossier en cours.
private struct CarteAvancement: View {
    let avancement: String
    let fraction: Double?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Text(tr("Analyse", "Scan"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.secondaire)
            // Total encore inconnu : une pulsation, pas une barre a zero.
            Group {
                if let fraction {
                    // Deux arrets : un degrade d'une seule couleur ne dessine rien.
                    Barre(fraction: fraction, couleurs: [palette.accent, palette.accent])
                        .background(Capsule().fill(palette.creux))
                } else {
                    Squelette(style: .pulsation)
                }
            }
            .frame(height: 6)
            .frame(maxWidth: .infinity)
            Text(avancement)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(palette.secondaire)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 260, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .carteClair()
        .accessibilityElement(children: .combine)
    }
}

private struct BandeauInterrompu: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Label(TextesExplorateur.interrompue, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(palette.tendu)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .carteClair()
    }
}

// MARK: Liste

private struct ListeClair: View {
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
                            Squelette(style: .pulsation).frame(height: 20).padding(.vertical, 8)
                        }
                    }
                    ForEach(Array(p.lignes.enumerated()), id: \.element.id) { i, ligne in
                        LigneClair(ligne: ligne, selectionnee: ligne.id == selection, premiere: i == 0,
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
        .carteClair()
    }
}

/// Une ligne : egale tant que ses donnees le sont, pour qu'une publication
/// du modele pendant l'analyse ne redessine que les lignes qui ont change.
private struct LigneClair: View, Equatable {
    let ligne: PresentationExplorateur.LigneNoeud
    let selectionnee: Bool
    let premiere: Bool
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette
    @State private var survol = false

    nonisolated static func == (a: LigneClair, b: LigneClair) -> Bool {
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
                VStack(alignment: .leading, spacing: 2) {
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                barre.frame(width: 140, height: 5)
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
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selectionnee ? palette.accent.opacity(0.12) : survol ? palette.creux.opacity(0.5) : .clear))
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
            Barre(fraction: fraction, couleurs: [palette.accent, palette.accent])
                .background(Capsule().fill(palette.creux))
        } else if ligne.natureTaille == .enMesure {
            Squelette(style: .pulsation)
        } else {
            Color.clear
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
                    .font(.system(size: 13, weight: .semibold))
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

private struct CarteSelection: View {
    let selection: PresentationExplorateur.SelectionExplorateur?
    let actions: ActionsExplorateur

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let s = selection {
                Text("\(s.nom) · \(s.taille)")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.texte)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                switch s.politique {
                case .corbeille:
                    BoutonClair(titre: TextesExplorateur.corbeille, style: .destructif,
                                action: actions.mettreALaCorbeille)
                case .gereParCatalogue:
                    Text(TextesExplorateur.gere)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                    BoutonClair(titre: TextesExplorateur.ouvrirEspaceDisque, style: .principal,
                                action: actions.ouvrirEspaceDisque)
                case .afficherSeulement(let raison):
                    Text(raison)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    BoutonClair(titre: TextesExplorateur.corbeille, style: .destructif) {}
                        .disabled(true)
                }
                BoutonClair(titre: TextesExplorateur.afficherFinder, style: .gris,
                            action: actions.afficherDansFinder)
            } else {
                Text(TextesExplorateur.selectionnez)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaire)
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .carteClair()
    }
}

// MARK: Briques

/// Bouton du theme : aplat d'accent pour l'action principale, gris clair
/// sinon, teinte critique pour la Corbeille.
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
