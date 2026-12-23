import MonitorApp
import MonitorCore
import SwiftUI

/// Espace disque du theme B, « Clair épuré » (maquette B, spec étape 2
/// §4.3) : le volume en tete avec une barre d'occupation, puis les
/// emplacements dans une carte blanche, sans barre par ligne (la maquette
/// n'en a pas : la taille ecrite suffit a la lecture).
///
/// Tout le contenu vient de `PresentationEspaceDisque`, deja mis en forme ;
/// les dialogues sont poses par le conteneur. L'ecran defile verticalement
/// quand il ne tient pas (900 × 640 au minimum).
struct EspaceDisqueClair: View {
    let p: PresentationEspaceDisque
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    CarteVolume(volume: p.volume, recuperable: p.recuperable)
                    CarteMesure(heure: p.heureMesure, mesurer: actions.mesurer)
                }
                .fixedSize(horizontal: false, vertical: true)

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(p.lignes.enumerated()), id: \.element.id) { i, ligne in
                        if i > 0 { Rectangle().fill(palette.bordure).frame(height: 1) }
                        LigneClair(ligne: ligne, actions: actions)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .carteClair()
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 22)
        }
    }
}

// MARK: Volume

private struct CarteVolume: View {
    let volume: PresentationEspaceDisque.EnteteVolume
    let recuperable: PresentationEspaceDisque.TotalRecuperable

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitreCarte(texte: volume.nom.uppercased())
            if volume.inconnu {
                Text(PresentationEspaceDisque.EnteteVolume.texteInconnu)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.secondaire)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(volume.libre)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(palette.texte)
                    Text(tr("libres sur \(volume.total)", "free of \(volume.total)"))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaire)
                }
            }
            // Total inconnu : ni barre ni piste, une piste vide se lirait zero.
            if let fraction = volume.fraction {
                // Deux arrets : un degrade d'une seule couleur ne dessine rien.
                Barre(fraction: fraction, couleurs: [palette.accent, palette.accent])
                    .background(Capsule().fill(palette.creux))
                    .frame(height: 10)
            }
            HStack(alignment: .center, spacing: 12) {
                if !volume.inconnu {
                    Text(tr("\(volume.occupe) occupés", "\(volume.occupe) used"))
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                LigneRecuperable(recuperable: recuperable)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaire)
            if let note = volume.note {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.tendu)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .carteClair()
        .accessibilityElement(children: .combine)
    }
}

/// « Récupérable repéré : X » ; squelette tant qu'une entree est en mesure
/// (pas de chiffre provisoire), rien si aucun montant n'est connu.
private struct LigneRecuperable: View {
    let recuperable: PresentationEspaceDisque.TotalRecuperable

    @Environment(\.palette) private var palette

    var body: some View {
        if recuperable == .enMesure {
            HStack(spacing: 6) {
                Text(tr("Récupérable repéré :", "Reclaimable found:"))
                Squelette(style: .pulsation).frame(width: 60, height: 10)
            }
        } else if let montant = recuperable.montant {
            (Text(tr("Récupérable repéré : ", "Reclaimable found: ")) + Text(montant).bold().foregroundColor(palette.texte))
                .monospacedDigit()
        }
    }
}

private struct CarteMesure: View {
    let heure: String?
    let mesurer: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoutonClair(titre: tr("Mesurer à nouveau", "Measure Again"), principal: true, action: mesurer)
            // Heure absolue de la mesure : juste sans horloge, sans travail
            // periodique au repos (ruling E10).
            if let heure {
                Text(heure)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaire)
            }
        }
        .padding(14)
        .frame(width: 180)
        .frame(maxHeight: .infinity)
        .carteClair()
    }
}

// MARK: Lignes

private enum Colonne {
    static let taille: CGFloat = 140
    static let action: CGFloat = 96
}

private struct LigneClair: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // VoiceOver lit la ligne d'un bloc ; le bouton reste a part, un
            // element a lui, pour rester activable.
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(ligne.libelle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.texte)
                        PastilleRisque(risque: ligne.risque)
                    }
                    Text(ligne.explication)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaire)
                        .fixedSize(horizontal: false, vertical: true)
                    if let message = ligne.message {
                        MessageNettoyage(message: message, statut: ligne.statut)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    TailleClair(taille: ligne.taille)
                    if let r = ligne.recuperable {
                        Text(r).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(palette.secondaire)
                    }
                    if ligne.partiel {
                        Text(tr("une partie seulement", "only part of it")).font(.system(size: 10.5)).foregroundStyle(palette.secondaire)
                    }
                }
                .multilineTextAlignment(.trailing)
                .frame(width: Colonne.taille, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)

            ActionClair(ligne: ligne, actions: actions)
                .frame(width: Colonne.action, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(survol ? palette.creux.opacity(0.5) : .clear))
        .onHover { survol = $0 }
    }
}

private struct PastilleRisque: View {
    let risque: PresentationEspaceDisque.RisqueAffiche

    @Environment(\.palette) private var palette

    var body: some View {
        let couleur = palette.couleur(risque)
        Text(risque.texte)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(couleur)
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(couleur.opacity(0.11)))
    }
}

private struct MessageNettoyage: View {
    let message: String
    let statut: StatutNettoyage?

    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            if let statut {
                Label(message, systemImage: statut.symbole)
            } else {
                Text(message)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(palette.couleur(statut))
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TailleClair: View {
    let taille: PresentationEspaceDisque.TexteTaille

    @Environment(\.palette) private var palette

    var body: some View {
        switch taille {
        case .enMesure:
            Squelette(style: .pulsation).frame(width: 60, height: 11)
        case .octets(let t):
            Text(t)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(palette.texte)
        case .absent:
            Text(taille.texte ?? "").font(.system(size: 11)).foregroundStyle(palette.secondaire)
        case .refuse, .illisible:
            Text(taille.texte ?? "").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.tendu)
        }
    }
}

private struct ActionClair: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    var body: some View {
        switch ligne.action {
        case .afficher:
            BoutonClair(titre: tr("Afficher", "Show"), principal: false) { actions.afficher(ligne.id) }
        case .reglages:
            BoutonClair(titre: tr("Réglages…", "Settings…"), principal: false, action: actions.ouvrirReglages)
        case .aucune:
            Color.clear.frame(height: 1)
        case .enCours:
            Squelette(style: .pulsation).frame(width: 76, height: 22)
        case .nettoyer(let actif):
            // Suppression definitive, sans Corbeille : teinte critique comme
            // les autres actions destructrices (rulings E8, E9).
            BoutonClair(titre: tr("Nettoyer", "Clean"), principal: false, destructif: true) { actions.nettoyer(ligne.id) }
                .disabled(!actif)
        }
    }
}

// MARK: Briques

/// Bouton du theme : aplat d'accent pour l'action principale, gris clair
/// sinon, teinte critique pour une action destructrice.
private struct BoutonClair: View {
    let titre: String
    let principal: Bool
    var destructif = false
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Text(titre)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(destructif ? palette.critique : principal ? palette.boutonTexte : palette.texte)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(destructif ? palette.critique.opacity(0.1)
                                           : principal ? palette.boutonUni : palette.creux))
                .contentShape(Capsule())
        }
        .buttonStyle(StyleBoutonDessine())
    }
}

private struct TitreCarte: View {
    let texte: String

    @Environment(\.palette) private var palette

    var body: some View {
        Text(texte)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(palette.secondaire)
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
