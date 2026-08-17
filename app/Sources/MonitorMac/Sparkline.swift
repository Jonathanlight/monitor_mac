import SwiftUI

/// Trace une serie sur toute la largeur disponible.
///
/// Dessinee a la main plutot qu'avec Swift Charts : la courbe n'a ni axes, ni
/// legende, ni interaction, et le paquet ne declare aucune dependance. Un
/// `Path` fait exactement ce qu'il faut en vingt lignes.
struct Sparkline: View {
    let values: [Double]
    /// Echelle fixe, jamais l'auto-echelle : une courbe qui se remet a l'echelle
    /// a chaque point fait paraitre identiques 3 % et 90 % de charge.
    let maximum: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            Path { path in
                guard values.count > 1, maximum > 0 else { return }
                let pas = geo.size.width / CGFloat(values.count - 1)
                for (i, v) in values.enumerated() {
                    let ratio = min(1, max(0, v / maximum))
                    let point = CGPoint(x: CGFloat(i) * pas,
                                        y: geo.size.height * (1 - ratio))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(height: 28)
        .accessibilityHidden(true)
    }
}
