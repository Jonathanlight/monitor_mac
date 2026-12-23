import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// Surveillance du theme A, « Cartes sombres » (maquette A, spec §5.4) :
/// verdict en bandeau degrade de son niveau, diagnostics dessous, cinq cartes
/// a anneau, une grande courbe a selecteur de mesure, la liste des processus
/// avec une barre par ligne.
///
/// Les cartes sont translucides par la surface de la palette (blanc a 5 %
/// sur le halo du fond), sans flou : un `.ultraThinMaterial` refait son flou
/// a chaque recomposition de ce qu'il couvre, et l'ecran change chaque
/// seconde. Tout le contenu vient de `PresentationSurveillance` ; l'ecran
/// defile verticalement quand il ne tient pas (900 × 640 au minimum).
struct SurveillanceCartes: View {
    /// `nil` : premiere mesure en cours.
    let presentation: PresentationSurveillance?
    /// Echec d'une mesure avant le premier instantane, deja mis en forme ;
    /// sans presentation, rien d'autre ne le porterait.
    let echecSansMesure: String?
    @ObservedObject var etat: EtatSurveillance

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                if let presentation {
                    Contenu(p: presentation, etat: etat)
                } else {
                    // Une premiere mesure qui echoue doit se dire, pas
                    // laisser le squelette attendre en silence.
                    if let echec = echecSansMesure {
                        Bandeau(texte: echec)
                    }
                    Chargement(etat: etat)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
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

        CarteVerdict(verdict: p.verdict, niveau: p.niveauVerdict, diagnostics: p.diagnostics)

        HStack(alignment: .top, spacing: 10) {
            ForEach(p.jauges, id: \.titre) { CarteAnneau(jauge: $0) }
        }

        // Le swap n'a pas de bouton : un bouton qui ne libererait rien serait
        // un mensonge. La phrase le dit, sous la rangee des anneaux.
        Label(p.noteSwap, systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(palette.secondaire)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)

        CarteCourbe(jauges: p.jauges, etat: etat)

        CarteProcessus(p: p, etat: etat)

        BarrePurge(etat: etat)
    }
}

// MARK: Ecran de premiere mesure

/// Le squelette de l'ecran, aux places des vraies valeurs (spec §5.5). Les
/// anneaux n'y ont que leur piste : un arc, meme gris, passerait pour une
/// valeur.
private struct Chargement: View {
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Squelette(style: .reflet)
                .frame(width: 110, height: 22)
            Text(tr("Première mesure…", "First measurement…"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.secondaire)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .carteSombre()

        HStack(alignment: .top, spacing: 10) {
            ForEach(MesureJauge.allCases, id: \.titre) { mesure in
                VStack(spacing: 10) {
                    TitreCarte(texte: mesure.titre)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ZStack {
                        Circle()
                            .stroke(palette.secondaire.opacity(0.14), lineWidth: Anneaux.epaisseur)
                            .padding(Anneaux.epaisseur / 2)
                        Squelette(style: .reflet).frame(width: 40, height: 14)
                    }
                    .frame(width: Anneaux.diametre, height: Anneaux.diametre)
                    Squelette(style: .reflet).frame(width: 84, height: 10)
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .carteSombre()
            }
        }

        VStack(alignment: .leading, spacing: 12) {
            EnteteCourbe(etat: etat, jauge: nil)
            Squelette(style: .reflet).frame(height: Courbes.hauteur)
        }
        .padding(14)
        .carteSombre()

        VStack(alignment: .leading, spacing: 10) {
            EnteteProcessus(etat: etat, age: nil)
            LignesSquelettes()
        }
        .padding(14)
        .carteSombre()
    }
}

// MARK: Verdict

/// Bandeau degrade de la couleur du niveau, diagnostics dessous dans la meme
/// carte : le verdict se derive du maximum des severites, un verdict non sain
/// a donc toujours son diagnostic sous les yeux.
private struct CarteVerdict: View {
    let verdict: VerdictLabel
    let niveau: Niveau
    let diagnostics: [DiagnosticPresente]

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(verdict.libelle, systemImage: niveau.symbole)
                .font(.system(size: 13.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.fond)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: palette.degrade(niveau),
                                           startPoint: .leading, endPoint: .trailing))

            if !diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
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
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .carteSombre()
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
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.tendu.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.tendu.opacity(0.3), lineWidth: 1))
    }
}

// MARK: Anneaux

private enum Anneaux {
    static let diametre: CGFloat = 84
    static let epaisseur: CGFloat = 8
}

private struct CarteAnneau: View {
    let jauge: JaugePresentee

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 10) {
            TitreCarte(texte: jauge.titre)
                .frame(maxWidth: .infinity, alignment: .leading)
            Anneau(fraction: jauge.fraction, couleurs: couleurs, epaisseur: Anneaux.epaisseur,
                   texte: jauge.valeur)
                .frame(width: Anneaux.diametre, height: Anneaux.diametre)
            // Mesure absente : le detail dit pourquoi (« … muet »).
            Text(jauge.detail)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.secondaire)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.middle)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .carteSombre()
        // Le libelle commun aux trois themes, pas le tiret de l'anneau.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(jauge.libelleAccessible)
        .accessibilityValue(jauge.detail)
    }

    /// Couleur du niveau ; degrade d'accent pour une jauge neutre (le CPU) ;
    /// gris pour une mesure absente, dont l'anneau n'a que sa piste.
    private var couleurs: [Color] {
        guard jauge.fraction != nil else { return [palette.secondaire] }
        guard let niveau = jauge.niveau else { return palette.degrade }
        return [palette.couleur(niveau)]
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

// MARK: Grande courbe

private enum Courbes {
    static let hauteur: CGFloat = 128
    static let largeurEchelle: CGFloat = 40
}

private struct CarteCourbe: View {
    let jauges: [JaugePresentee]
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        let jauge = jauges.first { $0.mesure == etat.mesureCourbe }
        VStack(alignment: .leading, spacing: 12) {
            EnteteCourbe(etat: etat, jauge: jauge)
            if let jauge {
                Graphique(jauge: jauge)
                    .frame(height: Courbes.hauteur)
            }
        }
        .padding(14)
        .carteSombre()
    }
}

private struct EnteteCourbe: View {
    @ObservedObject var etat: EtatSurveillance
    /// `nil` pendant la premiere mesure.
    let jauge: JaugePresentee?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TitreCarte(texte: tr("HISTORIQUE", "HISTORY"))
            SelecteurSegments(options: MesureJauge.allCases.map { ($0, $0.titre) },
                              selection: $etat.mesureCourbe)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(tr("Mesure de la courbe", "Chart measurement"))
            Spacer(minLength: 8)
            if let jauge {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(jauge.detail)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaire)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(jauge.valeur)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(jauge.fraction == nil ? palette.secondaire : palette.texte)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// La courbe sur l'echelle fixe de sa jauge, avec ses graduations : 0, la
/// moitie et le maximum (200 % pour la charge), jamais une echelle ajustee
/// aux valeurs affichees.
private struct Graphique: View {
    let jauge: JaugePresentee

    @Environment(\.palette) private var palette

    var body: some View {
        let maximum = jauge.maximum
        HStack(alignment: .top, spacing: 8) {
            GeometryReader { geo in
                let h = geo.size.height
                ForEach([1.0, 0.5, 0.0], id: \.self) { part in
                    Text("\(Int(maximum * part)) %")
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaire)
                        .frame(width: geo.size.width, alignment: .trailing)
                        .position(x: geo.size.width / 2, y: min(h - 5, max(5, (1 - part) * h)))
                }
            }
            .frame(width: Courbes.largeurEchelle)
            .accessibilityHidden(true)

            ZStack {
                Graduations()
                    .stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Courbe(valeurs: jauge.historique, maximum: maximum, couleur: couleur,
                       remplissage: true, lueur: false)
            }
        }
    }

    /// Couleur du niveau ; accent pour une jauge neutre.
    private var couleur: Color { palette.couleur(jauge.niveau) }
}

/// Trois lignes horizontales : haut, milieu et bas de l'echelle.
private struct Graduations: Shape {
    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        // Meme retrait que le trace de `Courbe`, pour que le maximum tombe
        // sur la ligne du haut.
        let cadre = rect.insetBy(dx: 0, dy: 1)
        for y in [cadre.minY, cadre.midY, cadre.maxY] {
            chemin.move(to: CGPoint(x: cadre.minX, y: y))
            chemin.addLine(to: CGPoint(x: cadre.maxX, y: y))
        }
        return chemin
    }
}

// MARK: Processus

/// Largeurs des colonnes : fixes, pour que les colonnes ne bougent pas quand
/// le nombre de chiffres change.
private enum Colonne {
    static let pid: CGFloat = 46
    static let barre: CGFloat = 100
    static let cpu: CGFloat = 58
    static let memoire: CGFloat = 76
    static let score: CGFloat = 46
    static let action: CGFloat = 88
    static let espace: CGFloat = 10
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
                        LigneCartes(ligne: ligne, enCours: etat.pidsEnCours.contains(ligne.id)) {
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
        .carteSombre()
    }
}

private struct EnteteProcessus: View {
    @ObservedObject var etat: EtatSurveillance
    let age: String?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            TitreCarte(texte: tr("PROCESSUS", "PROCESSES"))
            SelecteurSegments(options: CleTri.allCases.map { ($0, $0.libelle) }, selection: $etat.tri)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(tr("Trier par", "Sort by"))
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
            Text(tr("Processus", "Process"))
                .frame(maxWidth: .infinity, alignment: .leading)
            // L'echelle de la barre, dite en toutes lettres : trie par score,
            // la barre montre le CPU (le score n'a pas de borne).
            Text(tri == .memoire ? tr("Mém. / total", "Mem. / total") : "CPU / 100 %")
                .foregroundStyle(palette.accent)
                .frame(width: Colonne.barre, alignment: .leading)
            titre("CPU", largeur: Colonne.cpu, actif: tri == .cpu)
            titre(tr("Mémoire", "Memory"), largeur: Colonne.memoire, actif: tri == .memoire)
            titre("Score", largeur: Colonne.score, actif: tri == .score)
            Color.clear.frame(width: Colonne.action, height: 1)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(palette.secondaire)
        .lineLimit(1)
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

private struct LigneCartes: View {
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
            barre.frame(width: Colonne.barre, alignment: .leading)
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
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(survol ? palette.creux : .clear))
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
                    .help(TextesProcessus.protege)
            }
            if ligne.nonPossede {
                Image(systemName: "person.crop.circle.badge.xmark")
                    .foregroundStyle(palette.secondaire)
                    .help(TextesProcessus.nonPossede)
            }
            if ligne.coupable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.tendu)
                    .help(TextesProcessus.coupable)
            }
            Text(ligne.nom)
                .fontWeight(ligne.coupable ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 12.5))
    }

    /// Barre de la mesure du tri, sur son echelle fixe. Sans fraction (total
    /// memoire inconnu), aucune barre, pas meme la piste : une barre vide
    /// se lirait comme un zero.
    @ViewBuilder
    private var barre: some View {
        if let fraction = ligne.fractionBarre {
            Barre(fraction: fraction, couleurs: palette.degrade)
                .background(Capsule().fill(palette.creux))
                .frame(height: 5)
        } else {
            // Cellule vide mais presente, pour garder la largeur de la colonne.
            Color.clear.frame(height: 1)
        }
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
                    Text(tr("Arrêter", "Stop"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.critique)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.critique.opacity(survol ? 0.18 : 0.10)))
                        .overlay(Capsule().strokeBorder(palette.critique.opacity(0.35), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(StyleBoutonDessine())
                .disabled(enCours)
            }
        } else {
            // Une cellule vide mais presente : sans elle, la ligne perdait la
            // largeur de la colonne et ses chiffres glissaient a droite.
            Color.clear.frame(height: 1)
        }
    }
}

/// Lignes a reflet a la place des processus pendant les premiers passages de
/// `ps` (3 a 9 s au lancement), l'age dans l'en-tete le dit en toutes lettres.
private struct LignesSquelettes: View {
    @Environment(\.palette) private var palette

    private static let largeursNom: [CGFloat] = [150, 110, 170, 120, 100, 140, 115, 160]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.largeursNom.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(palette.bordure).frame(height: 1) }
                HStack(spacing: Colonne.espace) {
                    Squelette(style: .reflet).frame(width: 34, height: 10)
                        .frame(width: Colonne.pid, alignment: .trailing)
                    Squelette(style: .reflet).frame(width: Self.largeursNom[i], height: 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Squelette(style: .reflet).frame(height: 5)
                        .frame(width: Colonne.barre)
                    Squelette(style: .reflet).frame(width: 40, height: 10)
                        .frame(width: Colonne.cpu, alignment: .trailing)
                    Squelette(style: .reflet).frame(width: 54, height: 10)
                        .frame(width: Colonne.memoire, alignment: .trailing)
                    Squelette(style: .reflet).frame(width: 28, height: 10)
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
                // Blanc sur le degrade fonce des boutons (`boutonFond`).
                Label(tr("Libérer la mémoire", "Free Up Memory"), systemImage: "memorychip")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.boutonTexte)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(palette.boutonDegrade))
                    .shadow(color: palette.accent.opacity(0.35), radius: 8, y: 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(StyleBoutonDessine())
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

private extension View {
    /// Carte du theme A : surface translucide de la palette, liseré clair,
    /// coins arrondis. Ni flou ni ombre : elle se pose sur le halo du fond.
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

private extension Palette {
    /// Degrade d'un niveau, pour le bandeau du verdict : de la couleur du
    /// verdict eclaircie a la couleur elle-meme. Les deux bouts restent au
    /// moins aussi clairs que la couleur du niveau, et le texte du fond y
    /// garde son contraste.
    func degrade(_ niveau: Niveau) -> [Color] {
        let couleur = couleurVerdict(niveau)
        let claire = NSColor(couleur).blended(withFraction: 0.25, of: .white).map(Color.init(nsColor:))
        return [claire ?? couleur, couleur]
    }
}
