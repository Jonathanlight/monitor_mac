import MonitorApp
import MonitorCore
import SwiftUI

/// Espace disque du theme A, « Cartes sombres » (maquette A, spec étape 2
/// §4.3) : le volume en tete avec un anneau d'occupation et le recuperable
/// repere, puis une carte de lignes, chacune avec sa barre relative au plus
/// gros emplacement mesure.
///
/// Tout le contenu vient de `PresentationEspaceDisque`, deja mis en forme ;
/// les dialogues sont poses par le conteneur. L'ecran defile verticalement
/// quand il ne tient pas (900 × 640 au minimum).
struct EspaceDisqueCartes: View {
    let p: PresentationEspaceDisque
    let actions: ActionsEspaceDisque

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    CarteVolume(volume: p.volume, recuperable: p.recuperable)
                    CarteMesure(heure: p.heureMesure, mesurer: actions.mesurer)
                }
                .fixedSize(horizontal: false, vertical: true)

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(p.lignes.enumerated()), id: \.element.id) { i, ligne in
                        if i > 0 { Rectangle().fill(palette.bordure).frame(height: 1) }
                        LigneCartes(ligne: ligne, actions: actions)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .carteSombre()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
    }

    @Environment(\.palette) private var palette
}

// MARK: Volume

private struct CarteVolume: View {
    let volume: PresentationEspaceDisque.EnteteVolume
    let recuperable: PresentationEspaceDisque.TotalRecuperable

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TitreCarte(texte: volume.nom.uppercased())
            HStack(alignment: .center, spacing: 16) {
                // Total inconnu : la piste seule, sans arc (spec étape 1 §5.4).
                Anneau(fraction: volume.fraction, couleurs: palette.degrade, epaisseur: 8,
                       texte: volume.pourcentage ?? "—")
                    .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 4) {
                    if volume.inconnu {
                        Text(PresentationEspaceDisque.EnteteVolume.texteInconnu)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.secondaire)
                    } else {
                        Text(tr("\(volume.libre) libres", "\(volume.libre) free"))
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(palette.texte)
                        Text(tr("sur \(volume.total) · \(volume.occupe) occupés", "of \(volume.total) · \(volume.occupe) used"))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaire)
                    }
                    LigneRecuperable(recuperable: recuperable)
                        .padding(.top, 2)
                    if let note = volume.note {
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.tendu)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .carteSombre()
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
                Squelette(style: .reflet).frame(width: 64, height: 11)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaire)
        } else if let montant = recuperable.montant {
            (Text(tr("Récupérable repéré : ", "Reclaimable found: ")) + Text(montant).bold().foregroundColor(palette.texte))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(palette.secondaire)
        }
    }
}

private struct CarteMesure: View {
    let heure: String?
    let mesurer: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoutonCartes(titre: tr("Mesurer à nouveau", "Measure Again"), principal: true, action: mesurer)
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
        .frame(width: 190)
        .frame(maxHeight: .infinity)
        .carteSombre()
    }
}

// MARK: Lignes

private enum Colonne {
    static let taille: CGFloat = 132
    static let action: CGFloat = 96
}

private struct LigneCartes: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // VoiceOver lit la ligne d'un bloc ; le bouton reste a part, un
            // element a lui, pour rester activable.
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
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
                    barre.padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    TailleCartes(taille: ligne.taille)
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

            ActionCartes(ligne: ligne, actions: actions)
                .frame(width: Colonne.action, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(survol ? palette.creux : .clear))
        .onHover { survol = $0 }
    }

    /// Barre relative au plus gros emplacement mesure. Sans fraction (pas
    /// mesure en octets), aucune barre, pas meme la piste : une barre vide se
    /// lirait comme un zero. Pendant la mesure, un reflet a sa place.
    @ViewBuilder
    private var barre: some View {
        if let fraction = ligne.fractionBarre {
            Barre(fraction: fraction, couleurs: palette.degrade)
                .background(Capsule().fill(palette.creux))
                .frame(height: 5)
        } else if ligne.taille == .enMesure {
            Squelette(style: .reflet).frame(height: 5)
        }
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
            .background(Capsule().fill(couleur.opacity(0.16)))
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

private struct TailleCartes: View {
    let taille: PresentationEspaceDisque.TexteTaille

    @Environment(\.palette) private var palette

    var body: some View {
        switch taille {
        case .enMesure:
            Squelette(style: .reflet).frame(width: 64, height: 13)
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

private struct ActionCartes: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    var body: some View {
        switch ligne.action {
        case .afficher:
            BoutonCartes(titre: tr("Afficher", "Show"), principal: false) { actions.afficher(ligne.id) }
        case .reglages:
            BoutonCartes(titre: tr("Réglages…", "Settings…"), principal: false, action: actions.ouvrirReglages)
        case .aucune:
            Color.clear.frame(height: 1)
        case .enCours:
            Squelette(style: .reflet).frame(width: 78, height: 22)
        case .nettoyer(let actif):
            // Suppression definitive, sans Corbeille : teinte critique comme
            // les autres actions destructrices (rulings E8, E9).
            BoutonCartes(titre: tr("Nettoyer", "Clean"), principal: false, destructif: true) { actions.nettoyer(ligne.id) }
                .disabled(!actif)
        }
    }
}

// MARK: Briques

/// Bouton du theme : degrade d'accent pour l'action principale, contour
/// clair sinon, teinte critique pour une action destructrice.
private struct BoutonCartes: View {
    let titre: String
    let principal: Bool
    var destructif = false
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Text(titre)
                .font(.system(size: 11.5, weight: .semibold))
                // Blanc sur le degrade fonce des boutons (`boutonFond`).
                .foregroundStyle(destructif ? palette.critique : principal ? palette.boutonTexte : palette.texte)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background {
                    if destructif {
                        Capsule().fill(palette.critique.opacity(0.12))
                            .overlay(Capsule().strokeBorder(palette.critique.opacity(0.5), lineWidth: 1))
                    } else if principal {
                        Capsule().fill(palette.boutonDegrade)
                    } else {
                        Capsule().strokeBorder(palette.texte.opacity(0.22), lineWidth: 1)
                    }
                }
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
            .tracking(0.7)
            .foregroundStyle(palette.secondaire)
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
