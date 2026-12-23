import MonitorApp
import SwiftUI

/// Le logo de l'application, redessine en vecteur d'apres
/// `Ressources/logo.png` : un carre arrondi bleu nuit et le M en onde, un
/// seul trait arrondi vert menthe a reflet cyan en haut a droite.
///
/// Vectoriel plutot que le PNG (spec logo, approches) : net de 18 pt a la
/// taille de l'ecran de lancement, et l'onde peut s'y tracer. Statique hors
/// de l'ecran de lancement : aucune animation, aucun travail periodique.
struct LogoMonitor: View {
    /// Part de l'onde tracee, de 0 a 1.
    var progression: CGFloat = 1
    /// Carre bleu nuit derriere l'onde.
    var avecFond: Bool = true

    var body: some View {
        ZStack {
            if avecFond {
                CarreLogo()
                    .fill(LinearGradient(stops: [
                        .init(color: Color(hex: 0x142749), location: 0),
                        .init(color: Color(hex: 0x0B1B3F), location: 0.2),
                        .init(color: Color(hex: 0x071335), location: 0.5),
                        .init(color: Color(hex: 0x030A29), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
            }
            OndeM(progression: progression)
                // Menthe partout, cyan au sommet du second pic seulement.
                .fill(LinearGradient(colors: [Color(hex: 0x88F9FC), Color(hex: 0x45F3C0)],
                                     startPoint: UnitPoint(x: 0.71, y: 0.28),
                                     endPoint: UnitPoint(x: 0.62, y: 0.43)))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Le carre, coins circulaires proportionnels a sa taille (ceux du PNG).
private struct CarreLogo: Shape {
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) * 0.262, style: .circular)
            .path(in: rect)
    }
}

/// L'onde du M, deja epaissie : le trait (largeur proportionnelle a la
/// taille, bouts et angles arrondis) est rendu comme une forme a remplir,
/// pour qu'un seul degrade couvre toute l'onde et que `progression`
/// s'anime comme une donnee de forme.
private struct OndeM: Shape {
    var progression: CGFloat

    var animatableData: CGFloat {
        get { progression }
        set { progression = newValue }
    }

    /// Sommets de la ligne brisee, en fraction du carre, et rayon
    /// d'arrondi de l'axe du trait a chacun : releves au pixel sur le PNG
    /// (pentes des jambes, hauteur des sommets et du creux).
    private static let depart = CGPoint(x: 0.145, y: 0.660)
    private static let coins: [(CGPoint, CGFloat)] = [
        (CGPoint(x: 0.222, y: 0.660), 0.040),
        (CGPoint(x: 0.333, y: 0.389), 0.019),
        (CGPoint(x: 0.494, y: 0.738), 0.047),
        (CGPoint(x: 0.660, y: 0.293), 0.016),
        (CGPoint(x: 0.786, y: 0.660), 0.040),
    ]
    private static let arrivee = CGPoint(x: 0.872, y: 0.660)
    private static let epaisseur: CGFloat = 0.081

    func path(in rect: CGRect) -> Path {
        let cote = min(rect.width, rect.height)
        let origine = CGPoint(x: rect.midX - cote / 2, y: rect.midY - cote / 2)
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: origine.x + p.x * cote, y: origine.y + p.y * cote)
        }
        var ligne = Path()
        ligne.move(to: point(Self.depart))
        for (rang, (sommet, rayon)) in Self.coins.enumerated() {
            let suivant = rang + 1 < Self.coins.count ? Self.coins[rang + 1].0 : Self.arrivee
            ligne.addArc(tangent1End: point(sommet), tangent2End: point(suivant), radius: rayon * cote)
        }
        ligne.addLine(to: point(Self.arrivee))

        let fin = min(max(progression, 0), 1)
        guard fin > 0 else { return Path() }
        return ligne.trimmedPath(from: 0, to: fin)
            .strokedPath(StrokeStyle(lineWidth: Self.epaisseur * cote, lineCap: .round, lineJoin: .round))
    }
}

// MARK: Ecran de lancement

/// Couverture de la fenetre au lancement (spec logo, decision 2) : le logo
/// au centre sur le fond du theme, l'onde se trace une fois, puis
/// `termine()` est appele des que `Lancement.termine` le permet.
///
/// Seule vue a observer le `Sampler` en dehors de ses onglets, et seulement
/// le temps du lancement : `ContentView` la retire de la hierarchie une fois
/// finie, avec son observation et sa tache.
struct EcranLancement: View {
    @ObservedObject var sampler: Sampler
    let termine: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduireAnimations
    @State private var tracee = false
    @State private var debut = Date()
    @State private var fini = false

    var body: some View {
        ZStack {
            palette.fond.ignoresSafeArea()
            LogoMonitor(progression: tracee || reduireAnimations ? 1 : 0)
                .frame(width: 160, height: 160)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monitor Mac")
        .onAppear {
            debut = Date()
            // Trace acheve avant `Lancement.dureeMin` : l'onde est entiere
            // avant le fondu.
            if !reduireAnimations {
                withAnimation(.easeInOut(duration: 0.7)) { tracee = true }
            }
            evaluer()
        }
        // Chaque notification precede le changement (`ObservableObject`) :
        // la mesure ou l'echec se lisent au rendu qui la suit.
        .onChange(of: sampler.latest != nil) { _ in evaluer() }
        .onChange(of: sampler.lastError != nil) { _ in evaluer() }
        // Deux reveils uniques, pas d'horloge : fenetre cachee au lancement,
        // le `Sampler` suspend ses notifications et seuls eux concluent.
        // Annules avec la vue.
        .task {
            for attente in [Lancement.dureeMin, Lancement.dureeMax - Lancement.dureeMin] {
                do { try await Task.sleep(nanoseconds: UInt64(attente * 1_000_000_000)) } catch { return }
                evaluer()
            }
        }
    }

    private func evaluer() {
        guard !fini else { return }
        if Lancement.termine(aMesure: sampler.latest != nil, aEchoue: sampler.lastError != nil,
                             ecoule: Date().timeIntervalSince(debut)) {
            fini = true
            termine()
        }
    }
}
