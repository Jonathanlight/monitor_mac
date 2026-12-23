import MonitorApp
import MonitorCore
import SwiftUI

/// Espace disque du theme C, « Console néon » (maquette C, spec étape 2
/// §4.3) : le volume avec une jauge en caracteres, puis un tableau en chasse
/// fixe EMPLACEMENT / RISQUE / TAILLE / RÉCUP. Une valeur absente s'ecrit
/// `--`, jamais un zero ; la cause d'une taille manquante reste ecrite.
///
/// Tout le contenu vient de `PresentationEspaceDisque`, deja mis en forme ;
/// les dialogues sont poses par le conteneur. L'ecran defile verticalement
/// quand il ne tient pas (900 × 640 au minimum).
struct EspaceDisqueConsole: View {
    let p: PresentationEspaceDisque
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                CadreVolume(volume: p.volume, recuperable: p.recuperable, heure: p.heureMesure,
                            mesurer: actions.mesurer)

                VStack(alignment: .leading, spacing: 0) {
                    EnteteColonnes()
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(p.lignes) { ligne in
                            Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .frame(height: 1)
                            LigneConsole(ligne: ligne, actions: actions)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .cadreConsole()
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

// MARK: Volume

private struct CadreVolume: View {
    let volume: PresentationEspaceDisque.EnteteVolume
    let recuperable: PresentationEspaceDisque.TotalRecuperable
    let heure: String?
    let mesurer: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("volume ").foregroundStyle(palette.secondaire)
                Text(volume.nom).foregroundStyle(palette.texte)
                if let resume = volume.resume {
                    // Le texte de reference « X libres sur Y », tel quel.
                    Text("  \(resume)")
                        .font(mono(15, .bold))
                        .foregroundStyle(palette.accent)
                        .shadow(color: palette.lueur ? palette.accent.opacity(0.55) : .clear, radius: 6)
                    Text(tr(" · \(volume.occupe) occupés", " · \(volume.occupe) used"))
                        .foregroundStyle(palette.secondaire)
                } else {
                    Text("  \(PresentationEspaceDisque.EnteteVolume.texteInconnu)")
                        .foregroundStyle(palette.secondaire)
                }
                Spacer(minLength: 0)
            }
            .font(mono(11.5))
            .accessibilityElement(children: .combine)

            if let fraction = volume.fraction, let pourcentage = volume.pourcentage {
                JaugeCaracteres(fraction: fraction, pourcentage: pourcentage)
            }

            if let note = volume.note {
                Text("[!] \(note)")
                    .font(mono(11))
                    .foregroundStyle(palette.tendu)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 10) {
                LigneRecuperable(recuperable: recuperable)
                BoutonConsole(titre: tr("[mesurer à nouveau]", "[measure again]"), libelle: tr("Mesurer à nouveau", "Measure Again"),
                              principal: true, action: mesurer)
                Spacer(minLength: 0)
                // Heure absolue de la mesure : juste sans horloge (ruling E10).
                if let heure {
                    Text(heure).font(mono(10.5)).foregroundStyle(palette.secondaire)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cadreConsole()
    }
}

/// Jauge en caracteres, `[█████░░░] 91 %`. Une occupation non nulle garde au
/// moins une case : arrondie a zero case, elle se lirait comme un disque vide.
private struct JaugeCaracteres: View {
    let fraction: Double
    let pourcentage: String

    private static let cases = 40

    @Environment(\.palette) private var palette

    var body: some View {
        let f = max(0, min(1, fraction))
        let pleines = f > 0 ? max(1, Int((f * Double(Self.cases)).rounded())) : 0
        (Text("[").foregroundColor(palette.secondaire)
         + Text(String(repeating: "█", count: pleines)).foregroundColor(palette.accent)
         + Text(String(repeating: "░", count: Self.cases - pleines))
            .foregroundColor(palette.secondaire.opacity(0.35))
         + Text("] ").foregroundColor(palette.secondaire)
         + Text(pourcentage).foregroundColor(palette.texte))
            .font(mono(11))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(pourcentage)
    }
}

/// « récupérable repéré X » ; curseur tant qu'une entree est en mesure (pas
/// de chiffre provisoire), rien si aucun montant n'est connu.
private struct LigneRecuperable: View {
    let recuperable: PresentationEspaceDisque.TotalRecuperable

    @Environment(\.palette) private var palette

    var body: some View {
        if recuperable == .enMesure {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(tr("récupérable repéré", "reclaimable found")).foregroundStyle(palette.secondaire)
                Squelette(style: .curseur).frame(width: 48, height: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            }
            .font(mono(11))
        } else if let montant = recuperable.montant {
            (Text(tr("récupérable repéré ", "reclaimable found ")).foregroundColor(palette.secondaire)
             + Text(montant).foregroundColor(palette.accent).bold())
                .font(mono(11))
        }
    }
}

// MARK: Tableau

/// Largeurs des colonnes : fixes, pour que les colonnes ne bougent pas quand
/// le nombre de chiffres change.
private enum Colonne {
    static let risque: CGFloat = 100
    static let taille: CGFloat = 120
    static let recup: CGFloat = 80
    static let action: CGFloat = 104
    static let espace: CGFloat = 10
}

private struct EnteteColonnes: View {
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Colonne.espace) {
            Text(tr("EMPLACEMENT", "LOCATION")).frame(maxWidth: .infinity, alignment: .leading)
            Text(tr("RISQUE", "RISK")).frame(width: Colonne.risque, alignment: .leading)
            Text(tr("TAILLE", "SIZE")).frame(width: Colonne.taille, alignment: .trailing)
            Text(tr("RÉCUP.", "RECLAIM")).frame(width: Colonne.recup, alignment: .trailing)
            Color.clear.frame(width: Colonne.action, height: 1)
        }
        .font(mono(10.5, .semibold))
        .foregroundStyle(palette.secondaire)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }
}

private struct LigneConsole: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Colonne.espace) {
            // VoiceOver lit les colonnes d'un bloc ; le bouton reste a part,
            // un element a lui, pour rester activable.
            HStack(alignment: .firstTextBaseline, spacing: Colonne.espace) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ligne.libelle)
                        .font(mono(12, .semibold))
                        .foregroundStyle(palette.texte)
                    Text(ligne.explication)
                        .font(mono(10.5))
                        .foregroundStyle(palette.secondaire)
                        .fixedSize(horizontal: false, vertical: true)
                    if ligne.partiel {
                        Text(tr("une partie seulement", "only part of it"))
                            .font(mono(10.5))
                            .foregroundStyle(palette.secondaire)
                    }
                    if let message = ligne.message {
                        Text("\(prefixe)\(message)")
                            .font(mono(10.5, .medium))
                            .foregroundStyle(palette.couleur(ligne.statut))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(ligne.risque.texte)
                    .font(mono(11.5))
                    .foregroundStyle(couleurRisque)
                    .frame(width: Colonne.risque, alignment: .leading)

                TailleConsole(taille: ligne.taille)
                    .frame(width: Colonne.taille, alignment: .trailing)

                Text(ligne.colonneRecuperable ?? "--")
                    .font(mono(11.5))
                    .foregroundStyle(ligne.colonneRecuperable == nil ? palette.secondaire : palette.texte)
                    .frame(width: Colonne.recup, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)

            ActionConsole(ligne: ligne, actions: actions)
                .frame(width: Colonne.action, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(Rectangle().fill(survol ? palette.accent.opacity(0.06) : .clear))
        .onHover { survol = $0 }
    }

    /// Issue du nettoyage en tete du message, en plus de sa couleur.
    private var prefixe: String {
        switch ligne.statut {
        case nil: return "> "
        case .succes?: return "✓ "
        case .succesPartiel?: return "[!] "
        case .echec?: return "[err] "
        }
    }

    /// Le niveau neutre de la console est l'accent : « sûr » le prend.
    private var couleurRisque: Color {
        switch ligne.risque {
        case .sur: return palette.accent
        case .aVerifier: return palette.aVerifier
        case .lectureSeule: return palette.secondaire
        }
    }
}

private struct TailleConsole: View {
    let taille: PresentationEspaceDisque.TexteTaille

    @Environment(\.palette) private var palette

    var body: some View {
        switch taille {
        case .enMesure:
            Squelette(style: .curseur).frame(width: 56, height: 14)
        case .octets(let t):
            Text(t)
                .font(mono(12, .bold))
                .foregroundStyle(palette.texte)
        case .absent:
            Text(taille.texte ?? "")
                .font(mono(10.5))
                .foregroundStyle(palette.secondaire)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        case .refuse, .illisible:
            Text(taille.texte ?? "")
                .font(mono(10.5))
                .foregroundStyle(palette.tendu)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ActionConsole: View {
    let ligne: PresentationEspaceDisque.LigneEmplacement
    let actions: ActionsEspaceDisque

    @Environment(\.palette) private var palette

    var body: some View {
        switch ligne.action {
        case .afficher:
            BoutonConsole(titre: tr("[afficher]", "[show]"), libelle: tr("Afficher", "Show"), principal: false) {
                actions.afficher(ligne.id)
            }
        case .reglages:
            BoutonConsole(titre: tr("[réglages…]", "[settings…]"), libelle: tr("Réglages…", "Settings…"), principal: false,
                          action: actions.ouvrirReglages)
        case .aucune:
            Color.clear.frame(height: 1)
        case .enCours:
            Curseur(couleur: palette.accent).frame(width: 7, height: 13)
        case .nettoyer(let actif):
            // Suppression definitive, sans Corbeille : teinte critique comme
            // les autres actions destructrices (rulings E8, E9).
            BoutonConsole(titre: tr("[nettoyer]", "[clean]"), libelle: tr("Nettoyer", "Clean"), principal: true,
                          couleur: palette.critique) {
                actions.nettoyer(ligne.id)
            }
            .disabled(!actif)
        }
    }
}

// MARK: Briques

/// Bouton entre crochets, comme `[arrêter]` dans la Surveillance ; VoiceOver
/// lit le titre exact de l'action.
private struct BoutonConsole: View {
    let titre: String
    let libelle: String
    let principal: Bool
    /// Teinte imposee (critique pour une action destructrice).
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
