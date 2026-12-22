import MonitorApp
import MonitorCore
import SwiftUI

/// Surveillance du theme B, « Clair epure » (maquette B, spec §5.4) : verdict
/// en pastille coloree, cinq cartes a grand chiffre, pastille de detail et
/// petite courbe, liste des processus en carte a colonnes alignees.
///
/// Tout le contenu vient de `PresentationSurveillance`, deja mis en forme ;
/// cette vue ne fait que disposer. L'ecran defile verticalement quand il ne
/// tient pas (900 × 640 au minimum) : rien ne s'y chevauche.
struct SurveillanceClair: View {
    /// `nil` : premiere mesure en cours.
    let presentation: PresentationSurveillance?
    @ObservedObject var etat: EtatSurveillance

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                if let presentation {
                    Contenu(p: presentation, etat: etat)
                } else {
                    Chargement(etat: etat)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
    }
}

// MARK: Ecran mesure

private struct Contenu: View {
    let p: PresentationSurveillance
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        // L'echec de la derniere mesure qualifie toutes les valeurs dessous :
        // il passe en tete.
        if let erreur = p.bandeauErreur {
            Bandeau(texte: erreur)
        }

        BandeauVerdict(verdict: p.verdict, niveau: p.niveauVerdict, diagnostics: p.diagnostics)

        HStack(alignment: .top, spacing: 10) {
            ForEach(p.jauges, id: \.titre) { CarteJauge(jauge: $0) }
        }

        // Le swap n'a pas de bouton, et ce n'est pas un oubli : un bouton qui
        // ne libererait rien serait un mensonge. La phrase le dit, sous la
        // rangee entiere (une carte est trop etroite pour elle).
        Label(p.noteSwap, systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(palette.secondaire)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)

        CarteProcessus(p: p, etat: etat)

        BarrePurge(etat: etat)
    }
}

// MARK: Ecran de premiere mesure

/// Le squelette de l'ecran, aux places des vraies valeurs (spec §5.5).
private struct Chargement: View {
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Squelette(style: .pulsation)
                .frame(width: 92, height: 24)
                .clipShape(Capsule())
            Text("Première mesure…")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.secondaire)
            Spacer(minLength: 0)
        }
        .padding(12)
        .carteClair()

        HStack(alignment: .top, spacing: 10) {
            ForEach(MesureJauge.allCases, id: \.titre) { mesure in
                VStack(alignment: .leading, spacing: 8) {
                    TitreCarte(texte: mesure.titre)
                    Squelette(style: .pulsation).frame(width: 64, height: 26)
                    Squelette(style: .pulsation).frame(width: 96, height: 15).clipShape(Capsule())
                    Squelette(style: .pulsation).frame(height: 30)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .carteClair()
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            EnteteProcessus(etat: etat, age: nil)
            LignesSquelettes()
        }
        .padding(14)
        .carteClair()
    }
}

// MARK: Verdict

private struct BandeauVerdict: View {
    let verdict: VerdictLabel
    let niveau: Niveau
    let diagnostics: [DiagnosticPresente]

    @Environment(\.palette) private var palette

    var body: some View {
        let couleur = palette.couleur(niveau)
        HStack(alignment: .top, spacing: 14) {
            Label(verdict.rawValue, systemImage: niveau.symbole)
                .font(.system(size: 12.5, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(palette.surAplat)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(couleur))
                .fixedSize()

            // Le verdict se derive du maximum des severites : un verdict non
            // sain a toujours au moins un diagnostic pour le justifier, et les
            // deux s'affichent ensemble.
            if !diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(diagnostics) { d in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle()
                                .fill(palette.couleur(d.niveau))
                                .frame(width: 7, height: 7)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(d.message)
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.texte)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(d.code)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(palette.secondaire)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 4)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(couleur.opacity(palette.schema == .dark ? 0.12 : 0.07)))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(couleur.opacity(0.28), lineWidth: 1))
    }
}

/// Bandeau d'avertissement (echec de mesure, `ps` illisible).
private struct Bandeau: View {
    let texte: String

    @Environment(\.palette) private var palette

    var body: some View {
        Label(texte, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.tendu)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.tendu.opacity(0.09)))
    }
}

// MARK: Jauges

private struct CarteJauge: View {
    let jauge: JaugePresentee

    @Environment(\.palette) private var palette

    var body: some View {
        let absente = jauge.fraction == nil
        let couleur = palette.couleur(jauge.niveau)
        VStack(alignment: .leading, spacing: 7) {
            TitreCarte(texte: jauge.titre)
            chiffre
            // Mesure absente : la pastille dit pourquoi (« … muet »), en
            // gris, sans la couleur d'un niveau qu'elle n'a pas.
            Text(jauge.detail)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(absente ? palette.secondaire : couleur)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.middle)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill((absente ? palette.secondaire : couleur).opacity(0.11)))
            Courbe(valeurs: jauge.historique, maximum: jauge.maximum, couleur: couleur,
                   remplissage: true, lueur: false)
                .frame(height: 30)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .carteClair()
        .accessibilityElement(children: .combine)
    }

    /// Grand chiffre, unite en petit ; « — » pour une mesure absente, jamais
    /// un zero. Colore seulement quand le niveau signale quelque chose.
    @ViewBuilder
    private var chiffre: some View {
        let couleur: Color = {
            guard let n = jauge.niveau, n > .normal else { return palette.texte }
            return palette.couleur(n)
        }()
        if jauge.fraction == nil {
            Text(jauge.valeur)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(palette.secondaire)
        } else if jauge.valeur.hasSuffix(" %") {
            (Text(String(jauge.valeur.dropLast(2)))
                .font(.system(size: 26, weight: .bold, design: .rounded))
             + Text(" %")
                .font(.system(size: 13, weight: .semibold, design: .rounded)))
                .monospacedDigit()
                .foregroundStyle(couleur)
        } else {
            Text(jauge.valeur)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(couleur)
        }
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

// MARK: Processus

/// Largeurs des colonnes : fixes, pour que les colonnes ne bougent pas quand
/// le nombre de chiffres change.
private enum Colonne {
    static let pid: CGFloat = 52
    static let cpu: CGFloat = 64
    static let memoire: CGFloat = 84
    static let score: CGFloat = 52
    static let action: CGFloat = 92
    static let espace: CGFloat = 12
}

private struct CarteProcessus: View {
    let p: PresentationSurveillance
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EnteteProcessus(etat: etat, age: p.ageListe)

            // Le bandeau suit `procsFailed`, jamais l'absence de date : un
            // `ps` mort depuis le lancement doit se dire.
            if let bandeau = p.bandeauPs {
                Bandeau(texte: bandeau)
            }

            if p.listeEnAmorcage {
                LignesSquelettes()
            } else if !p.processus.isEmpty {
                VStack(spacing: 0) {
                    EnteteColonnes(tri: etat.tri)
                    ForEach(p.processus) { ligne in
                        Rectangle().fill(palette.bordure).frame(height: 1)
                        LigneClair(ligne: ligne, enCours: etat.pidsEnCours.contains(ligne.id)) {
                            etat.cibleArret = ligne.echantillon
                        }
                    }
                }
            }

            if let message = etat.messageArret {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .carteClair()
    }
}

private struct EnteteProcessus: View {
    @ObservedObject var etat: EtatSurveillance
    let age: String?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            TitreCarte(texte: "PROCESSUS")
            SelecteurSegments(options: CleTri.allCases.map { ($0, $0.rawValue) }, selection: $etat.tri)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Trier par")
            Spacer(minLength: 8)
            // L'age s'affiche en permanence, sans seuil : un seuil creerait
            // deux regimes d'affichage dont l'un mentirait par omission.
            if let age {
                Text(age)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaire)
                    .lineLimit(1)
            }
        }
    }
}

private struct EnteteColonnes: View {
    let tri: CleTri

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Colonne.espace) {
            titre("PID", largeur: Colonne.pid, actif: false)
            Text("Processus")
                .frame(maxWidth: .infinity, alignment: .leading)
            titre("CPU", largeur: Colonne.cpu, actif: tri == .cpu)
            titre("Mémoire", largeur: Colonne.memoire, actif: tri == .memoire)
            titre("Score", largeur: Colonne.score, actif: tri == .score)
            Color.clear.frame(width: Colonne.action, height: 1)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(palette.secondaire)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    /// La colonne du tri prend l'accent.
    private func titre(_ texte: String, largeur: CGFloat, actif: Bool) -> some View {
        Text(texte)
            .foregroundStyle(actif ? palette.accent : palette.secondaire)
            .frame(width: largeur, alignment: .trailing)
    }
}

private struct LigneClair: View {
    let ligne: LigneProcessus
    let enCours: Bool
    let arreter: () -> Void

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        HStack(spacing: Colonne.espace) {
            Text(ligne.pid)
                .foregroundStyle(palette.secondaire)
                .frame(width: Colonne.pid, alignment: .trailing)
            nom.frame(maxWidth: .infinity, alignment: .leading)
            Text(ligne.cpu).frame(width: Colonne.cpu, alignment: .trailing)
            Text(ligne.memoire).frame(width: Colonne.memoire, alignment: .trailing)
            Text(ligne.score).frame(width: Colonne.score, alignment: .trailing)
            action.frame(width: Colonne.action, alignment: .trailing)
        }
        .font(.system(size: 12.5))
        .monospacedDigit()
        .foregroundStyle(palette.texte)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(survol ? palette.creux.opacity(palette.schema == .dark ? 0.7 : 0.55) : .clear))
        .onHover { survol = $0 }
        // VoiceOver lit la ligne d'un bloc.
        .accessibilityElement(children: .combine)
    }

    private var nom: some View {
        HStack(spacing: 6) {
            // Protege, non possede et coupable se cumulent : un processus
            // protege peut etre celui qui pese, et appartenir a un autre
            // utilisateur en meme temps.
            if ligne.protege {
                Image(systemName: "lock.fill")
                    .foregroundStyle(palette.secondaire)
                    .help("Processus protégé : son arrêt casserait la session ou le système")
            }
            if ligne.nonPossede {
                Image(systemName: "person.crop.circle.badge.xmark")
                    .foregroundStyle(palette.secondaire)
                    .help("Ce processus ne vous appartient pas")
            }
            if ligne.coupable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.tendu)
                    .help("Dépasse les seuils de surcharge")
            }
            Text(ligne.nom)
                .fontWeight(ligne.coupable ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 12.5))
    }

    /// Ni bouton ni texte pour un processus protege ou non possede : l'icone
    /// dans la colonne du nom dit deja pourquoi il n'y a rien a cliquer.
    @ViewBuilder
    private var action: some View {
        if ligne.arretable {
            HStack(spacing: 6) {
                if enCours {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                }
                Button(action: arreter) {
                    Text("Arrêter")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.critique)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.critique.opacity(survol ? 0.16 : 0.10)))
                        .contentShape(Capsule())
                }
                .buttonStyle(StyleBoutonClair())
                .disabled(enCours)
            }
        } else {
            // Une cellule vide mais presente : sans elle, la ligne perdait la
            // largeur de la colonne et ses chiffres glissaient a droite.
            Color.clear.frame(height: 1)
        }
    }
}

/// Lignes grises a la place des processus pendant les premiers passages de
/// `ps` (3 a 9 s au lancement), l'age dans l'en-tete le dit en toutes lettres.
private struct LignesSquelettes: View {
    @Environment(\.palette) private var palette

    private static let largeursNom: [CGFloat] = [170, 120, 200, 140, 110, 160, 130, 180]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.largeursNom.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(palette.bordure).frame(height: 1) }
                HStack(spacing: Colonne.espace) {
                    Squelette(style: .pulsation).frame(width: 36, height: 10)
                        .frame(width: Colonne.pid, alignment: .trailing)
                    Squelette(style: .pulsation).frame(width: Self.largeursNom[i], height: 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Squelette(style: .pulsation).frame(width: 40, height: 10)
                        .frame(width: Colonne.cpu, alignment: .trailing)
                    Squelette(style: .pulsation).frame(width: 56, height: 10)
                        .frame(width: Colonne.memoire, alignment: .trailing)
                    Squelette(style: .pulsation).frame(width: 30, height: 10)
                        .frame(width: Colonne.score, alignment: .trailing)
                    Color.clear.frame(width: Colonne.action, height: 1)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
            }
        }
    }
}

// MARK: Liberer la memoire

private struct BarrePurge: View {
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Button { etat.confirmationPurge = true } label: {
                Label("Libérer la mémoire", systemImage: "memorychip")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.surAplat)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(palette.accent))
                    .shadow(color: palette.accent.opacity(0.25), radius: 4, y: 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(StyleBoutonClair())
            .disabled(etat.purgeEnCours)

            if etat.purgeEnCours {
                ProgressView().controlSize(.small)
            }

            if let erreur = etat.messagePurgeErreur {
                Text(erreur)
                    .font(.caption)
                    .foregroundStyle(palette.tendu)
            }
            if let succes = etat.messagePurgeSucces {
                Text(succes)
                    .font(.caption)
                    .foregroundStyle(palette.secondaire)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: Style

/// Bouton dessine : s'assombrit a la pression, s'estompe desactive.
private struct StyleBoutonClair: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Corps(configuration: configuration)
    }

    private struct Corps: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var actif

        var body: some View {
            configuration.label
                .opacity(!actif ? 0.45 : configuration.isPressed ? 0.75 : 1)
        }
    }
}

private extension View {
    /// Carte du theme B : blanche et ombree en clair, un ton au-dessus du
    /// fond et bordee en sombre.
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
    /// Texte pose sur un aplat de couleur (pastille du verdict, bouton
    /// d'accent) : blanc sur les teintes sombres du mode clair, le fond sur
    /// les teintes vives du mode sombre, pour tenir le contraste.
    var surAplat: Color { schema == .dark ? fond : .white }
}

private extension Niveau {
    var symbole: String {
        switch self {
        case .normal: return "checkmark.circle.fill"
        case .attention: return "info.circle.fill"
        case .tendu: return "exclamationmark.triangle.fill"
        case .critique: return "xmark.octagon.fill"
        }
    }
}
