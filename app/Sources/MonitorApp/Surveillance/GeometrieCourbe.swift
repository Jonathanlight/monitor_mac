import CoreGraphics

/// Geometrie pure des courbes, partagee par les themes.
public enum GeometrieCourbe {
    /// Un `nil` coupe le tracé en deux segments. Les valeurs au-dela du
    /// maximum sont plafonnees en haut ; y = 0 est le haut.
    public static func segments(valeurs: [Double?], maximum: Double,
                                largeur: Double, hauteur: Double) -> [[CGPoint]] {
        guard maximum > 0, valeurs.count >= 2 else { return [] }
        let pas = largeur / Double(valeurs.count - 1)
        var resultat: [[CGPoint]] = []
        var courant: [CGPoint] = []
        for (i, v) in valeurs.enumerated() {
            guard let v else {
                if !courant.isEmpty { resultat.append(courant); courant = [] }
                continue
            }
            let fraction = min(1, max(0, v / maximum))
            courant.append(CGPoint(x: Double(i) * pas, y: hauteur * (1 - fraction)))
        }
        if !courant.isEmpty { resultat.append(courant) }
        return resultat
    }
}
