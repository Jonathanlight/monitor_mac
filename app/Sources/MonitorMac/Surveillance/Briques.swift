import AppKit
import MonitorApp
import SwiftUI

// Briques visuelles partagees par les trois Surveillances : anneau, barre,
// courbe, squelette de chargement, curseur et selecteur a segments.
// Dessinees en SwiftUI (formes et boutons `.plain`), sans controle AppKit mis
// a jour a chaque tour (spec §5.7). Ce qui bouge (arc, barre, squelette,
// curseur) est confie a Core Animation, qui l'anime hors du processus.

// MARK: Anneau

/// Anneau de jauge. Une mesure absente n'a pas d'arc du tout : un arc a zero
/// et une mesure illisible se ressembleraient trop (spec §5.4).
struct Anneau: View {
    /// 0...1 ; `nil` = mesure absente.
    let fraction: Double?
    /// Degrade de l'arc (une seule couleur = arc uni).
    let couleurs: [Color]
    let epaisseur: CGFloat
    /// Texte au centre (la vraie valeur, meme au-dela de l'echelle).
    let texte: String

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduire

    var body: some View {
        let teinte = couleurs.first ?? palette.accent
        ZStack {
            Circle()
                .stroke(teinte.opacity(0.14), lineWidth: epaisseur)
            if let fraction {
                ArcAnneau(configuration: .init(
                    fraction: max(0, min(1, fraction)),
                    couleurs: (couleurs.count > 1 ? couleurs : [teinte, teinte]).map { NSColor($0) },
                    epaisseur: epaisseur, lueur: palette.lueur, anime: !reduire))
                    .padding(-epaisseur / 2)
            }
            GeometryReader { geo in
                Text(texte)
                    .font(.system(size: min(geo.size.width, geo.size.height) * 0.24, weight: .bold,
                                  design: palette.mono ? .monospaced : .rounded))
                    .monospacedDigit()
                    .foregroundStyle(fraction == nil ? palette.secondaire : palette.texte)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(epaisseur)
        }
        .padding(epaisseur / 2)
        // Lu par la carte qui le porte (`JaugePresentee.libelleAccessible`) :
        // le texte affiche serait lu « — » pour une mesure absente.
        .accessibilityHidden(true)
    }
}

/// L'arc de l'anneau, sur Core Animation : anime en SwiftUI, chaque glissement
/// (0,4 s par anneau a chaque tour) faisait redessiner toute la fenetre a la
/// cadence de l'ecran, soit 10 % d'un coeur pour cinq anneaux (mesure du
/// 23 decembre). La couche glisse seule dans le serveur de rendu.
private struct ArcAnneau: NSViewRepresentable {
    struct Configuration: Equatable {
        let fraction: Double
        let couleurs: [NSColor]
        let epaisseur: CGFloat
        let lueur: Bool
        let anime: Bool
    }

    let configuration: Configuration

    func makeNSView(context: Context) -> VueArc { VueArc() }

    func updateNSView(_ vue: VueArc, context: Context) {
        vue.configurer(configuration)
    }
}

private final class VueArc: NSView {
    private var configuration: ArcAnneau.Configuration?
    private let degrade = CAGradientLayer()
    private let trace = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Degrade conique depuis midi, dans le sens des aiguilles d'une
        // montre, masque par le trace de l'arc.
        degrade.type = .conic
        degrade.startPoint = CGPoint(x: 0.5, y: 0.5)
        degrade.endPoint = CGPoint(x: 0.5, y: 0)
        trace.fillColor = nil
        trace.strokeColor = NSColor.black.cgColor
        trace.lineCap = .round
        trace.strokeEnd = 0
        degrade.mask = trace
        layer?.addSublayer(degrade)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Decor : jamais la cible d'un clic.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configurer(_ nouvelle: ArcAnneau.Configuration) {
        guard nouvelle != configuration else { return }
        let ancienne = configuration
        configuration = nouvelle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        degrade.colors = nouvelle.couleurs.map(\.cgColor)
        trace.lineWidth = nouvelle.epaisseur
        layer?.shadowColor = nouvelle.couleurs.first?.cgColor
        layer?.shadowOpacity = nouvelle.lueur ? 0.6 : 0
        layer?.shadowRadius = 4
        layer?.shadowOffset = .zero
        CATransaction.commit()
        if ancienne?.epaisseur != nouvelle.epaisseur { needsLayout = true }
        glisser(vers: nouvelle.fraction,
                anime: nouvelle.anime && ancienne != nil && ancienne?.fraction != nouvelle.fraction)
    }

    override func layout() {
        super.layout()
        guard let configuration else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        degrade.frame = bounds
        trace.frame = bounds
        let rayon = max(0, min(bounds.width, bounds.height) / 2 - configuration.epaisseur / 2)
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        // Vue retournee : y croit vers le bas, et les angles croissants
        // tournent dans le sens des aiguilles d'une montre a l'ecran.
        let chemin = CGMutablePath()
        chemin.addArc(center: centre, radius: rayon, startAngle: -.pi / 2,
                      endAngle: 3 * .pi / 2, clockwise: false)
        trace.path = chemin
        CATransaction.commit()
    }

    /// Glissement vers la nouvelle valeur (0,4 s, sans rebond), depuis la
    /// position affichee, meme au milieu d'un glissement precedent.
    private func glisser(vers fraction: Double, anime: Bool) {
        let cible = CGFloat(fraction)
        let depart = trace.presentation()?.strokeEnd ?? trace.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trace.strokeEnd = cible
        CATransaction.commit()
        trace.removeAnimation(forKey: "glissement")
        guard anime, depart != cible else { return }
        let a = CABasicAnimation(keyPath: "strokeEnd")
        a.fromValue = depart
        a.toValue = cible
        a.duration = 0.4
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        trace.add(a, forKey: "glissement")
    }
}

// MARK: Barre

/// Barre horizontale d'une fraction 0...1 (barres des processus de A), le
/// remplissage en degrade glissant sur Core Animation, pour la meme raison
/// que l'arc de l'anneau. La piste et le cadre sont donnes par l'appelant ;
/// une valeur absente ne doit pas construire de `Barre` du tout.
struct Barre: View {
    let fraction: Double
    let couleurs: [Color]

    @Environment(\.accessibilityReduceMotion) private var reduire

    var body: some View {
        CoucheBarre(configuration: .init(fraction: max(0, min(1, fraction)),
                                         couleurs: couleurs.map { NSColor($0) }, anime: !reduire))
            .accessibilityHidden(true)
    }
}

private struct CoucheBarre: NSViewRepresentable {
    struct Configuration: Equatable {
        let fraction: Double
        let couleurs: [NSColor]
        let anime: Bool
    }

    let configuration: Configuration

    func makeNSView(context: Context) -> VueBarre { VueBarre() }

    func updateNSView(_ vue: VueBarre, context: Context) {
        vue.configurer(configuration)
    }
}

private final class VueBarre: NSView {
    private var configuration: CoucheBarre.Configuration?
    private let remplissage = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        remplissage.startPoint = CGPoint(x: 0, y: 0.5)
        remplissage.endPoint = CGPoint(x: 1, y: 0.5)
        remplissage.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer?.addSublayer(remplissage)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configurer(_ nouvelle: CoucheBarre.Configuration) {
        guard nouvelle != configuration else { return }
        let ancienne = configuration
        configuration = nouvelle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        remplissage.colors = nouvelle.couleurs.map(\.cgColor)
        CATransaction.commit()
        placer(anime: nouvelle.anime && ancienne != nil && ancienne?.fraction != nouvelle.fraction)
    }

    override func layout() {
        super.layout()
        placer(anime: false)
    }

    /// Largeur du remplissage : glisse (0,4 s, sans rebond) vers la nouvelle
    /// valeur, sauf au premier affichage et aux changements de taille.
    private func placer(anime: Bool) {
        guard let configuration else { return }
        let largeur = bounds.width * CGFloat(configuration.fraction)
        CATransaction.begin()
        if anime {
            CATransaction.setAnimationDuration(0.4)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        remplissage.cornerRadius = bounds.height / 2
        remplissage.position = CGPoint(x: 0, y: bounds.midY)
        remplissage.bounds = CGRect(x: 0, y: 0, width: largeur, height: bounds.height)
        CATransaction.commit()
    }
}

// MARK: Courbe

/// Trace d'un historique sur une echelle fixe, rompu a chaque trou (`nil`) :
/// une ligne recousue par-dessus une mesure absente serait indiscernable
/// d'une mesure stable. La geometrie vient de `GeometrieCourbe`.
struct Courbe: View {
    let valeurs: [Double?]
    let maximum: Double
    let couleur: Color
    /// Aplat degrade sous le trace.
    let remplissage: Bool
    /// Halo autour du trace (C).
    let lueur: Bool

    @Environment(\.accessibilityReduceMotion) private var reduire
    /// Avancement du trace : progressif a la premiere apparition seulement,
    /// les tours suivants remplacent la courbe sans la redessiner.
    @State private var trace: CGFloat = 0

    var body: some View {
        ZStack {
            if remplissage {
                TraceCourbe(valeurs: valeurs, maximum: maximum, ferme: true)
                    .fill(LinearGradient(colors: [couleur.opacity(0.22), couleur.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .opacity(Double(trace))
            }
            TraceCourbe(valeurs: valeurs, maximum: maximum, ferme: false)
                .trim(from: 0, to: trace)
                .stroke(couleur, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .shadow(color: lueur ? couleur.opacity(0.8) : .clear, radius: 3)
        }
        .onAppear {
            guard trace < 1 else { return }
            withAnimation(reduire ? nil : .easeOut(duration: 0.8)) { trace = 1 }
        }
        .accessibilityHidden(true)
    }
}

/// Les segments de `GeometrieCourbe` en chemin ; `ferme` referme chaque
/// segment sur le bas du cadre pour l'aplat.
private struct TraceCourbe: Shape {
    let valeurs: [Double?]
    let maximum: Double
    let ferme: Bool

    func path(in cadre: CGRect) -> Path {
        // Un trace colle au bord haut (valeur au maximum) y perdrait la
        // moitie de son epaisseur.
        let rect = cadre.insetBy(dx: 0, dy: 1)
        var chemin = Path()
        let segments = GeometrieCourbe.segments(valeurs: valeurs, maximum: maximum,
                                                largeur: rect.width, hauteur: rect.height)
        for segment in segments where segment.count >= 2 {
            let points = segment.map { CGPoint(x: rect.minX + $0.x, y: rect.minY + $0.y) }
            chemin.move(to: points[0])
            for p in points.dropFirst() { chemin.addLine(to: p) }
            if ferme, let premier = points.first, let dernier = points.last {
                chemin.addLine(to: CGPoint(x: dernier.x, y: rect.maxY))
                chemin.addLine(to: CGPoint(x: premier.x, y: rect.maxY))
                chemin.closeSubpath()
            }
        }
        return chemin
    }
}

// MARK: Squelette

/// Effet d'attente propre a chaque theme (spec §5.5).
enum StyleSquelette {
    /// Reflet qui glisse (A).
    case reflet
    /// Gris qui pulse (B).
    case pulsation
    /// Curseur qui clignote (C).
    case curseur
}

/// Emplacement d'une valeur pas encore mesuree. Le cadre est donne par
/// l'appelant. L'animation ne tourne que si la vue est a l'ecran (fenetre
/// visible et onglet affiche, voir `fenetreVisible`) et que « Reduire les
/// animations » est inactif ; sinon le squelette reste fixe.
///
/// L'animation est confiee a Core Animation, qui la joue hors du processus
/// (serveur de rendu) : un ecran de chargement porte une cinquantaine de
/// squelettes, et animes par une horloge SwiftUI ils coutaient de 15 a 25 %
/// d'un coeur, contre 2 % fixes. La couche ne depend que de sa
/// configuration : un tour de mesure qui la reevalue ne relance rien.
struct Squelette: View {
    let style: StyleSquelette

    @Environment(\.palette) private var palette
    @Environment(\.fenetreVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduire

    var body: some View {
        let configuration: CoucheSquelette.Configuration = {
            switch style {
            case .pulsation:
                return .init(style: style, fond: NSColor(palette.secondaire.opacity(0.18)),
                             bordure: nil, trait: nil, anime: visible && !reduire)
            case .reflet:
                return .init(style: style, fond: NSColor(palette.secondaire.opacity(0.14)),
                             bordure: nil, trait: NSColor(white: 1, alpha: 0.16), anime: visible && !reduire)
            case .curseur:
                return .init(style: style, fond: NSColor(palette.accent.opacity(0.05)),
                             bordure: NSColor(palette.bordure), trait: NSColor(palette.accent),
                             anime: visible && !reduire)
            }
        }()
        CoucheSquelette(configuration: configuration)
            .accessibilityHidden(true)
    }
}

private struct CoucheSquelette: NSViewRepresentable {
    struct Configuration: Equatable {
        let style: StyleSquelette
        let fond: NSColor
        /// Contour (C).
        let bordure: NSColor?
        /// Reflet (A) ou curseur (C).
        let trait: NSColor?
        let anime: Bool
    }

    let configuration: Configuration

    func makeNSView(context: Context) -> VueSquelette { VueSquelette() }

    func updateNSView(_ vue: VueSquelette, context: Context) {
        vue.configurer(configuration)
    }
}

private final class VueSquelette: NSView {
    private var configuration: CoucheSquelette.Configuration?
    private let trait = CALayer()
    private let reflet = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        reflet.startPoint = CGPoint(x: 0, y: 0.5)
        reflet.endPoint = CGPoint(x: 1, y: 0.5)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Decor : jamais la cible d'un clic.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configurer(_ nouvelle: CoucheSquelette.Configuration) {
        guard nouvelle != configuration else { return }
        configuration = nouvelle
        guard let couche = layer else { return }
        couche.backgroundColor = nouvelle.fond.cgColor
        couche.borderColor = nouvelle.bordure?.cgColor
        couche.borderWidth = nouvelle.bordure == nil ? 0 : 1
        // Les animations vivent aussi sur les sous-couches : les retirer de
        // leur parent ne les arrete pas.
        couche.removeAllAnimations()
        trait.removeAllAnimations()
        reflet.removeAllAnimations()
        trait.removeFromSuperlayer()
        reflet.removeFromSuperlayer()
        couche.opacity = 1
        switch nouvelle.style {
        case .pulsation:
            break
        case .reflet:
            if nouvelle.anime, let blanc = nouvelle.trait {
                reflet.colors = [blanc.withAlphaComponent(0).cgColor, blanc.cgColor,
                                 blanc.withAlphaComponent(0).cgColor]
                couche.addSublayer(reflet)
            }
        case .curseur:
            trait.backgroundColor = nouvelle.trait?.cgColor
            couche.addSublayer(trait)
        }
        needsLayout = true
        animer()
    }

    override func layout() {
        super.layout()
        // Les sous-couches suivent la taille ; l'animation du reflet depend
        // de la largeur, elle repart donc avec elle.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trait.frame = CGRect(x: 5, y: 3, width: 7, height: max(0, bounds.height - 6))
        let largeur = max(40, bounds.width * 0.5)
        // La course du reflet depend de la largeur : seule une nouvelle
        // largeur relance son animation.
        if reflet.frame.size != CGSize(width: largeur, height: bounds.height) {
            reflet.removeAnimation(forKey: "reflet")
        }
        reflet.frame = CGRect(x: -largeur, y: 0, width: largeur, height: bounds.height)
        CATransaction.commit()
        animer()
    }

    private func animer() {
        guard let configuration, configuration.anime, let couche = layer else { return }
        switch configuration.style {
        case .pulsation:
            guard couche.animation(forKey: "pulsation") == nil else { return }
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0.45
            a.duration = 0.8
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            couche.add(a, forKey: "pulsation")
        case .reflet:
            guard reflet.superlayer != nil, reflet.animation(forKey: "reflet") == nil else { return }
            let largeur = reflet.bounds.width
            let a = CABasicAnimation(keyPath: "position.x")
            a.fromValue = -largeur / 2
            a.toValue = bounds.width + largeur / 2
            a.duration = 1.6
            a.repeatCount = .infinity
            reflet.add(a, forKey: "reflet")
        case .curseur:
            guard trait.superlayer != nil, trait.animation(forKey: "curseur") == nil else { return }
            trait.add(animationCurseur(), forKey: "curseur")
        }
    }
}

// MARK: Curseur

/// Bloc de curseur qui clignote, sur Core Animation : l'opacite bascule dans
/// le serveur de rendu, sans aucun tour de SwiftUI. Il ne clignote que si la
/// vue est a l'ecran (fenetre visible et onglet affiche) et que « Reduire les
/// animations » est inactif ; sinon il reste allume, fixe. Le cadre est
/// donne par l'appelant.
struct Curseur: View {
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
        bloc.add(animationCurseur(), forKey: "curseur")
    }
}

/// Clignotement commun aux curseurs du theme C (`Curseur` et
/// `Squelette(.curseur)`) : allume puis eteint, en mode discret.
private func animationCurseur() -> CAKeyframeAnimation {
    let a = CAKeyframeAnimation(keyPath: "opacity")
    a.values = [1, 0]
    // En mode discret, une cle de temps de plus que de valeurs, la
    // derniere a 1 (documentation de `keyTimes`) : avec deux cles, le
    // curseur ne clignotait pas.
    a.keyTimes = [0, 0.55, 1]
    a.calculationMode = .discrete
    a.duration = 1.1
    a.repeatCount = .infinity
    return a
}

// MARK: Selecteur a segments

/// Selecteur dessine (tri, mesure de la courbe) : un `Picker` segmente,
/// reconstruit a chaque tour, laissait des registres de suivi jamais liberes
/// sur macOS 26 (mesure du 22 decembre).
struct SelecteurSegments<V: Hashable>: View {
    let options: [(V, String)]
    @Binding var selection: V

    @Environment(\.palette) private var palette
    @Environment(\.reglagesApparence) private var reglages
    @Environment(\.accessibilityReduceMotion) private var reduire
    @Namespace private var espace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let (valeur, titre) = options[i]
                let actif = valeur == selection
                Button {
                    withAnimation(Mouvement.onglet(reduire)) { selection = valeur }
                } label: {
                    Text(titre)
                        .font(.system(size: 11.5, weight: actif ? .semibold : .medium))
                        .foregroundStyle(couleurTexte(actif))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if actif {
                                fondActif.matchedGeometryEffect(id: "segment", in: espace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(actif ? .isSelected : [])
            }
        }
        .padding(2)
        .background(fondRail)
    }

    private func couleurTexte(_ actif: Bool) -> Color {
        guard actif else { return palette.secondaire }
        switch reglages.theme {
        // Le fond sur le degrade d'accent : le blanc y tombe sous 4,5:1 avec
        // les trois accents (2,4:1 sur le cyan).
        case .cartesSombres: return palette.fond
        case .clairEpure: return palette.texte
        case .consoleNeon: return palette.fond
        }
    }

    @ViewBuilder
    private var fondActif: some View {
        switch reglages.theme {
        case .cartesSombres:
            Capsule().fill(LinearGradient(colors: palette.degrade,
                                          startPoint: .leading, endPoint: .trailing))
        case .clairEpure:
            Capsule()
                .fill(palette.schema == .dark ? Color.white.opacity(0.13) : palette.surface)
                .shadow(color: palette.ombre, radius: 1, y: 0.5)
                .shadow(color: palette.ombre, radius: 3, y: 1)
        case .consoleNeon:
            RoundedRectangle(cornerRadius: 3)
                .fill(palette.accent)
                .shadow(color: palette.lueur ? palette.accent.opacity(0.5) : .clear, radius: 5)
        }
    }

    @ViewBuilder
    private var fondRail: some View {
        switch reglages.theme {
        case .consoleNeon:
            RoundedRectangle(cornerRadius: 4).strokeBorder(palette.bordure, lineWidth: 1)
        default:
            Capsule().fill(palette.creux)
        }
    }
}

// MARK: Bouton et niveau

/// Bouton dessine : s'assombrit a la pression, s'estompe desactive.
struct StyleBoutonDessine: ButtonStyle {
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

extension Niveau {
    /// Symbole du verdict, le meme dans les trois themes.
    var symbole: String {
        switch self {
        case .normal: return "checkmark.circle.fill"
        case .attention: return "info.circle.fill"
        case .tendu: return "exclamationmark.triangle.fill"
        case .critique: return "xmark.octagon.fill"
        }
    }
}
