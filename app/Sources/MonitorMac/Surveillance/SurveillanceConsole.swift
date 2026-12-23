import AppKit
import MonitorApp
import MonitorCore
import SwiftUI

/// Surveillance du theme C, « Console neon » (maquette C, spec §5.4) : ligne
/// de verdict facon console avec curseur clignotant, diagnostics en lignes
/// `code  message`, cinq cellules, grande courbe a lueur, tableau dense.
/// Chasse fixe partout.
///
/// Tout le contenu vient de `PresentationSurveillance`, deja mis en forme ;
/// cette vue ne fait que disposer. L'ecran defile verticalement quand il ne
/// tient pas (900 × 640 au minimum) : rien ne s'y chevauche.
struct SurveillanceConsole: View {
    /// `nil` : premiere mesure en cours.
    let presentation: PresentationSurveillance?
    @ObservedObject var etat: EtatSurveillance

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                if let presentation {
                    Contenu(p: presentation, etat: etat)
                } else {
                    Chargement(etat: etat)
                }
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

/// Une mesure absente s'ecrit `--` dans la console (spec §5.4), jamais une
/// valeur.
private func texteValeur(_ jauge: JaugePresentee) -> String {
    jauge.fraction == nil ? "--" : jauge.valeur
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
            Bandeau(prefixe: "[err]", texte: erreur)
        }

        LigneVerdict(verdict: p.verdict, niveau: p.niveauVerdict, diagnostics: p.diagnostics)

        if !p.diagnostics.isEmpty {
            Diagnostics(diagnostics: p.diagnostics)
        }

        HStack(alignment: .top, spacing: 8) {
            ForEach(p.jauges, id: \.titre) { Cellule(jauge: $0) }
        }

        // Le swap n'a pas de bouton, et ce n'est pas un oubli : un bouton qui
        // ne libererait rien serait un mensonge. La phrase le dit.
        (Text("# ").foregroundColor(palette.accent) + Text(p.noteSwap))
            .font(mono(10.5))
            .foregroundStyle(palette.secondaire)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)

        CadreCourbe(jauges: p.jauges, etat: etat)

        CadreProcessus(p: p, etat: etat)

        BarrePurge(etat: etat)
    }
}

// MARK: Ecran de premiere mesure

/// Le squelette de l'ecran, aux places des vraies valeurs (spec §5.5) : des
/// blocs a curseur et « mesure en cours… ».
private struct Chargement: View {
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("[..] Première mesure…")
                .font(mono(13, .bold))
                .foregroundStyle(palette.accent)
            Curseur(couleur: palette.accent)
                .frame(width: 8, height: 15)
                .padding(.leading, 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .cadreConsole(bordure: palette.accent.opacity(0.6))

        HStack(alignment: .top, spacing: 8) {
            ForEach(MesureJauge.allCases, id: \.titre) { mesure in
                VStack(alignment: .leading, spacing: 6) {
                    TitreCellule(texte: mesure.titre)
                    Squelette(style: .curseur).frame(width: 70, height: 24)
                    Text("mesure en cours…")
                        .font(mono(10))
                        .foregroundStyle(palette.secondaire)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .cadreConsole()
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            EnteteCourbe(etat: etat, jauge: nil)
            Squelette(style: .curseur).frame(height: Courbes.hauteur)
        }
        .padding(12)
        .cadreConsole()

        VStack(alignment: .leading, spacing: 8) {
            EnteteProcessus(etat: etat, age: nil)
            LignesSquelettes()
        }
        .padding(12)
        .cadreConsole()
    }
}

// MARK: Verdict

/// `[!] TENDU — <diagnostic le plus grave>`, ou `[ok] SAIN`, suivi du curseur.
private struct LigneVerdict: View {
    let verdict: VerdictLabel
    let niveau: Niveau
    let diagnostics: [DiagnosticPresente]

    @Environment(\.palette) private var palette

    var body: some View {
        let couleur = palette.couleur(niveau)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(texte)
                .font(mono(13, .bold))
                .foregroundStyle(couleur)
                .shadow(color: palette.lueur ? couleur.opacity(0.45) : .clear, radius: 6)
                .fixedSize(horizontal: false, vertical: true)
            Curseur(couleur: couleur)
                .frame(width: 8, height: 15)
                .padding(.leading, 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 6).fill(couleur.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(couleur, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(texte)
    }

    /// Le verdict se derive du maximum des severites : un verdict non sain a
    /// toujours un diagnostic pour le justifier, le plus grave est cite.
    private var texte: String {
        guard niveau > .normal else { return "[ok] \(verdict.rawValue)" }
        let plusGrave = diagnostics.first { d in !diagnostics.contains { $0.niveau > d.niveau } }
        guard let plusGrave else { return "[!] \(verdict.rawValue)" }
        return "[!] \(verdict.rawValue) — \(plusGrave.message)"
    }
}

/// Les diagnostics, un par ligne : code dans la couleur de son niveau, puis
/// le message.
private struct Diagnostics: View {
    let diagnostics: [DiagnosticPresente]

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(diagnostics) { d in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(d.code)
                        .foregroundStyle(palette.couleur(d.niveau))
                        .frame(width: 150, alignment: .leading)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(d.message)
                        .foregroundStyle(palette.texte)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(mono(11.5))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 12)
    }
}

/// Bandeau d'avertissement (echec de mesure, `ps` illisible).
private struct Bandeau: View {
    let prefixe: String
    let texte: String

    @Environment(\.palette) private var palette

    var body: some View {
        Text("\(prefixe) \(texte)")
            .font(mono(11.5, .medium))
            .foregroundStyle(palette.tendu)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(palette.tendu.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(palette.tendu.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }
}

// MARK: Cellules

private struct Cellule: View {
    let jauge: JaugePresentee

    @Environment(\.palette) private var palette

    var body: some View {
        let absente = jauge.fraction == nil
        let couleur = palette.couleur(jauge.niveau)
        VStack(alignment: .leading, spacing: 5) {
            TitreCellule(texte: jauge.titre)
            Text(texteValeur(jauge))
                .font(mono(22, .bold))
                .foregroundStyle(absente ? palette.secondaire : couleur)
                .shadow(color: !absente && palette.lueur ? couleur.opacity(0.55) : .clear, radius: 6)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            JaugeTexte(fraction: jauge.fraction, couleur: couleur)
            Text(jauge.detail)
                .font(mono(10))
                .foregroundStyle(palette.secondaire)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .cadreConsole()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(jauge.titre) \(jauge.fraction == nil ? "mesure absente" : jauge.valeur), \(jauge.detail)")
    }
}

/// Jauge en caracteres, `██████░░░░`, sur l'echelle fixe de la mesure. Une
/// mesure absente n'a pas de jauge du tout : une rangee vide se lirait zero.
private struct JaugeTexte: View {
    let fraction: Double?
    let couleur: Color

    private static let cases = 12

    @Environment(\.palette) private var palette

    var body: some View {
        if let fraction {
            // Une valeur non nulle garde au moins une case : 3 % arrondi a
            // zero case se lirait comme une mesure a zero.
            let f = max(0, min(1, fraction))
            let pleines = f > 0 ? max(1, Int((f * Double(Self.cases)).rounded())) : 0
            (Text(String(repeating: "█", count: pleines)).foregroundColor(couleur)
             + Text(String(repeating: "░", count: Self.cases - pleines))
                .foregroundColor(palette.secondaire.opacity(0.35)))
                .font(mono(9))
                .lineLimit(1)
        } else {
            // La place reste, vide, pour que les cellules gardent leur hauteur.
            Text(" ").font(mono(9))
        }
    }
}

private struct TitreCellule: View {
    let texte: String

    @Environment(\.palette) private var palette

    var body: some View {
        Text(texte.lowercased())
            .font(mono(10.5))
            .foregroundStyle(palette.secondaire)
    }
}

/// Titre d'une section : `── processus`.
private struct TitreSection: View {
    let texte: String

    @Environment(\.palette) private var palette

    var body: some View {
        (Text("── ").foregroundColor(palette.bordure) + Text(texte))
            .font(mono(11, .semibold))
            .foregroundStyle(palette.secondaire)
            .fixedSize()
    }
}

// MARK: Grande courbe

private enum Courbes {
    static let hauteur: CGFloat = 140
    static let largeurEchelle: CGFloat = 44
}

private struct CadreCourbe: View {
    let jauges: [JaugePresentee]
    @ObservedObject var etat: EtatSurveillance

    var body: some View {
        let jauge = jauges.first { $0.mesure == etat.mesureCourbe }
        VStack(alignment: .leading, spacing: 10) {
            EnteteCourbe(etat: etat, jauge: jauge)
            if let jauge {
                Graphique(jauge: jauge)
                    .frame(height: Courbes.hauteur)
            }
        }
        .padding(12)
        .cadreConsole()
    }
}

private struct EnteteCourbe: View {
    @ObservedObject var etat: EtatSurveillance
    /// `nil` pendant la premiere mesure.
    let jauge: JaugePresentee?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TitreSection(texte: "historique")
            SelecteurSegments(options: MesureJauge.allCases.map { ($0, $0.titre) },
                              selection: $etat.mesureCourbe)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Mesure de la courbe")
            Spacer(minLength: 8)
            if let jauge {
                let couleur = palette.couleur(jauge.niveau)
                let absente = jauge.fraction == nil
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(jauge.detail)
                        .font(mono(10.5))
                        .foregroundStyle(palette.secondaire)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(texteValeur(jauge))
                        .font(mono(18, .bold))
                        .foregroundStyle(absente ? palette.secondaire : couleur)
                        .shadow(color: !absente && palette.lueur ? couleur.opacity(0.55) : .clear, radius: 6)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// La courbe a lueur sur l'echelle fixe de sa jauge, avec ses graduations :
/// 0, la moitie et le maximum (200 % pour la charge), jamais une echelle
/// ajustee aux valeurs affichees.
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
                        .font(mono(9.5))
                        .foregroundStyle(palette.secondaire)
                        .frame(width: geo.size.width, alignment: .trailing)
                        .position(x: geo.size.width / 2, y: min(h - 5, max(5, (1 - part) * h)))
                }
            }
            .frame(width: Courbes.largeurEchelle)
            .accessibilityHidden(true)

            ZStack {
                Graduations()
                    .stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                Courbe(valeurs: jauge.historique, maximum: maximum, couleur: palette.couleur(jauge.niveau),
                       remplissage: true, lueur: palette.lueur)
            }
        }
    }
}

/// Quatre lignes horizontales : haut, quarts et bas de l'echelle.
private struct Graduations: Shape {
    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        // Meme retrait que le trace de `Courbe`, pour que le maximum tombe
        // sur la ligne du haut.
        let cadre = rect.insetBy(dx: 0, dy: 1)
        for part in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let y = cadre.minY + cadre.height * part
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
    static let pid: CGFloat = 52
    static let cpu: CGFloat = 70
    static let memoire: CGFloat = 86
    static let score: CGFloat = 56
    static let action: CGFloat = 104
    static let espace: CGFloat = 12
    static let hauteurLigne: CGFloat = 23
}

private struct CadreProcessus: View {
    let p: PresentationSurveillance
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            EnteteProcessus(etat: etat, age: p.ageListe)

            // Le bandeau suit `procsFailed`, jamais l'absence de date : un
            // `ps` mort depuis le lancement doit se dire.
            if let bandeau = p.bandeauPs {
                Bandeau(prefixe: "[ps]", texte: bandeau)
            }

            if p.listeEnAmorcage {
                LignesSquelettes()
            } else if !p.processus.isEmpty {
                VStack(spacing: 0) {
                    EnteteColonnes(tri: etat.tri)
                    ForEach(p.processus) { ligne in
                        Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(height: 1)
                        LigneConsole(ligne: ligne, enCours: etat.pidsEnCours.contains(ligne.id)) {
                            etat.cibleArret = ligne.echantillon
                        }
                    }
                }
            }

            if let message = etat.messageArret {
                Text("> \(message)")
                    .font(mono(11))
                    .foregroundStyle(palette.secondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .cadreConsole()
    }
}

private struct EnteteProcessus: View {
    @ObservedObject var etat: EtatSurveillance
    let age: String?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            TitreSection(texte: "processus")
            SelecteurSegments(options: CleTri.allCases.map { ($0, $0.rawValue) }, selection: $etat.tri)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Trier par")
            Spacer(minLength: 8)
            // L'age s'affiche en permanence, sans seuil : un seuil creerait
            // deux regimes d'affichage dont l'un mentirait par omission.
            if let age {
                Text(age)
                    .font(mono(10.5))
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
            Text("NOM")
                .frame(maxWidth: .infinity, alignment: .leading)
            titre("CPU", largeur: Colonne.cpu, actif: tri == .cpu)
            titre("MÉM", largeur: Colonne.memoire, actif: tri == .memoire)
            titre("SCORE", largeur: Colonne.score, actif: tri == .score)
            Color.clear.frame(width: Colonne.action, height: 1)
        }
        .font(mono(10.5, .semibold))
        .foregroundStyle(palette.secondaire)
        .padding(.horizontal, 6)
        .padding(.bottom, 5)
    }

    /// La colonne du tri prend l'accent et un `▼`.
    private func titre(_ texte: String, largeur: CGFloat, actif: Bool) -> some View {
        Text(actif ? "▼\(texte)" : texte)
            .foregroundStyle(actif ? palette.accent : palette.secondaire)
            .frame(width: largeur, alignment: .trailing)
    }
}

private struct LigneConsole: View {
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
        .font(mono(11.5))
        .foregroundStyle(palette.texte)
        .padding(.horizontal, 6)
        .frame(height: Colonne.hauteurLigne)
        .background(Rectangle().fill(survol ? palette.accent.opacity(0.07) : .clear))
        .onHover { survol = $0 }
        // VoiceOver lit la ligne d'un bloc.
        .accessibilityElement(children: .combine)
    }

    private var nom: some View {
        HStack(spacing: 5) {
            // Protege, non possede et coupable se cumulent : un processus
            // protege peut etre celui qui pese, et appartenir a un autre
            // utilisateur en meme temps.
            if ligne.protege {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.secondaire)
                    .help("Processus protégé : son arrêt casserait la session ou le système")
            }
            if ligne.nonPossede {
                Image(systemName: "person.crop.circle.badge.xmark")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.secondaire)
                    .help("Ce processus ne vous appartient pas")
            }
            if ligne.coupable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.tendu)
                    .help("Dépasse les seuils de surcharge")
            }
            Text(ligne.nom)
                .fontWeight(ligne.coupable ? .bold : .regular)
                .foregroundStyle(ligne.coupable ? palette.tendu : palette.texte)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// Ni bouton ni texte pour un processus protege ou non possede : l'icone
    /// dans la colonne du nom dit deja pourquoi il n'y a rien a cliquer.
    @ViewBuilder
    private var action: some View {
        if ligne.arretable {
            HStack(spacing: 5) {
                if enCours {
                    Curseur(couleur: palette.critique)
                        .frame(width: 6, height: 12)
                }
                Button(action: arreter) {
                    Text("[arrêter]")
                        .font(mono(11, .semibold))
                        .foregroundStyle(palette.critique)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3)
                            .fill(palette.critique.opacity(survol ? 0.14 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(StyleBoutonDessine())
                .disabled(enCours)
                .accessibilityLabel("Arrêter")
            }
        } else {
            // Une cellule vide mais presente : sans elle, la ligne perdait la
            // largeur de la colonne et ses chiffres glissaient a droite.
            Color.clear.frame(height: 1)
        }
    }
}

/// Lignes a curseur a la place des processus pendant les premiers passages
/// de `ps` (3 a 9 s au lancement), l'age dans l'en-tete le dit en toutes
/// lettres.
private struct LignesSquelettes: View {
    @Environment(\.palette) private var palette

    private static let largeursNom: [CGFloat] = [150, 110, 180, 120, 100, 140, 115, 160]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.largeursNom.indices, id: \.self) { i in
                if i > 0 {
                    Tirets().stroke(palette.bordure, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: 1)
                }
                HStack(spacing: Colonne.espace) {
                    Squelette(style: .curseur).frame(width: 40, height: 14)
                        .frame(width: Colonne.pid, alignment: .trailing)
                    Squelette(style: .curseur).frame(width: Self.largeursNom[i], height: 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Squelette(style: .curseur).frame(width: 48, height: 14)
                        .frame(width: Colonne.cpu, alignment: .trailing)
                    Squelette(style: .curseur).frame(width: 60, height: 14)
                        .frame(width: Colonne.memoire, alignment: .trailing)
                    Squelette(style: .curseur).frame(width: 36, height: 14)
                        .frame(width: Colonne.score, alignment: .trailing)
                    Color.clear.frame(width: Colonne.action, height: 1)
                }
                .padding(.horizontal, 6)
                .frame(height: Colonne.hauteurLigne)
            }
        }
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

// MARK: Liberer la memoire

private struct BarrePurge: View {
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.palette) private var palette
    @State private var survol = false

    var body: some View {
        HStack(spacing: 12) {
            Button { etat.confirmationPurge = true } label: {
                Text("[libérer la mémoire]")
                    .font(mono(12, .bold))
                    .foregroundStyle(survol ? palette.fond : palette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 4).fill(survol ? palette.accent : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(palette.accent, lineWidth: 1))
                    .shadow(color: palette.lueur ? palette.accent.opacity(0.4) : .clear, radius: 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StyleBoutonDessine())
            .disabled(etat.purgeEnCours)
            .onHover { survol = $0 }
            .accessibilityLabel("Libérer la mémoire")

            if etat.purgeEnCours {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("purge en cours")
                        .font(mono(11))
                        .foregroundStyle(palette.secondaire)
                    Curseur(couleur: palette.accent)
                        .frame(width: 7, height: 13)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                }
            }

            if let erreur = etat.messagePurgeErreur {
                Text("[err] \(erreur)")
                    .font(mono(11))
                    .foregroundStyle(palette.tendu)
            }
            if let succes = etat.messagePurgeSucces {
                Text("> \(succes)")
                    .font(mono(11))
                    .foregroundStyle(palette.secondaire)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: Curseur

/// Bloc de curseur qui clignote, sur Core Animation : l'opacite bascule dans
/// le serveur de rendu, sans aucun tour de SwiftUI. Il ne clignote que si la
/// vue est a l'ecran (fenetre visible et onglet affiche) et que « Reduire les
/// animations » est inactif ; sinon il reste allume, fixe.
private struct Curseur: View {
    let couleur: Color

    @Environment(\.palette) private var palette
    @Environment(\.fenetreVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduire

    var body: some View {
        CoucheCurseur(configuration: .init(couleur: NSColor(couleur), lueur: palette.lueur,
                                           anime: visible && !reduire))
            .accessibilityHidden(true)
    }
}

private struct CoucheCurseur: NSViewRepresentable {
    struct Configuration: Equatable {
        let couleur: NSColor
        let lueur: Bool
        let anime: Bool
    }

    let configuration: Configuration

    func makeNSView(context: Context) -> VueCurseur { VueCurseur() }

    func updateNSView(_ vue: VueCurseur, context: Context) {
        vue.configurer(configuration)
    }
}

private final class VueCurseur: NSView {
    private var configuration: CoucheCurseur.Configuration?
    /// Le bloc est une sous-couche : l'ombre (la lueur) posee sur la couche
    /// propre de la vue peut etre reecrite par AppKit.
    private let bloc = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        bloc.shadowOffset = .zero
        bloc.shadowRadius = 4
        layer?.addSublayer(bloc)
    }

    required init?(coder: NSCoder) { nil }

    /// Decor : jamais la cible d'un clic.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configurer(_ nouvelle: CoucheCurseur.Configuration) {
        guard nouvelle != configuration else { return }
        configuration = nouvelle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bloc.backgroundColor = nouvelle.couleur.cgColor
        bloc.shadowColor = nouvelle.couleur.cgColor
        bloc.shadowOpacity = nouvelle.lueur ? 0.8 : 0
        bloc.opacity = 1
        CATransaction.commit()
        bloc.removeAnimation(forKey: "curseur")
        animer()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bloc.frame = bounds
        CATransaction.commit()
        animer()
    }

    // L'animation n'est posee qu'une fois la vue dans une fenetre.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animer()
    }

    private func animer() {
        guard let configuration, configuration.anime, window != nil,
              bloc.animation(forKey: "curseur") == nil else { return }
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 0]
        // En mode discret, une cle de temps de plus que de valeurs, la
        // derniere a 1 (documentation de `keyTimes`).
        a.keyTimes = [0, 0.55, 1]
        a.calculationMode = .discrete
        a.duration = 1.1
        a.repeatCount = .infinity
        bloc.add(a, forKey: "curseur")
    }
}

// MARK: Style

private extension View {
    /// Cadre du theme C : liseré de la palette, coins a peine arrondis, fond
    /// qui descend de la surface au noir.
    func cadreConsole(bordure: Color? = nil) -> some View {
        modifier(CadreConsole(bordure: bordure))
    }
}

private struct CadreConsole: ViewModifier {
    let bordure: Color?

    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let forme = RoundedRectangle(cornerRadius: 6)
        content
            .background(forme.fill(LinearGradient(colors: [palette.surface, palette.fond],
                                                  startPoint: .top, endPoint: .bottom)))
            .overlay(forme.strokeBorder(bordure ?? palette.bordure, lineWidth: 1))
    }
}
