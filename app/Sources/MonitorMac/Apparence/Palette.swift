import MonitorApp
import MonitorCore
import SwiftUI

/// Couleurs et effets d'un theme, resolus pour ses reglages et l'apparence du
/// systeme. Valeurs tirees des maquettes approuvees ; le texte courant
/// (`texte`, `secondaire`, `accent` et les quatre niveaux) tient 4,5:1 au
/// moins sur `fond` et sur `surface` (verifie au calcul WCAG).
struct Palette {
    /// Fond de la fenetre.
    var fond: Color
    /// Halo du fond (A : degrade radial depuis le coin haut gauche) ; egal a
    /// `fond` pour les themes a fond uni.
    var fondHalo: Color
    /// Fond des cartes et cellules.
    var surface: Color
    /// Fond en creux d'un selecteur (le rail de la capsule d'onglets de B).
    var creux: Color
    var bordure: Color
    var texte: Color
    var secondaire: Color
    var accent: Color
    /// Degrade d'accent : onglet actif de A, anneaux, barres.
    var degrade: [Color]
    /// Fond des boutons principaux et des cases cochees, plus fonce que
    /// l'accent pour que `boutonTexte` y tienne 4,5:1 au moins.
    var boutonFond: [Color]
    /// Texte sur `boutonFond` : blanc, sauf en Console neon (texte du fond
    /// sur l'accent, comme une selection de terminal).
    var boutonTexte: Color
    /// Ombre portee des cartes (transparente quand le theme n'en a pas).
    var ombre: Color
    /// Chasse fixe partout (C).
    var mono: Bool
    /// Lueur autour des chiffres et des courbes (C).
    var lueur: Bool
    /// Apparence effective : A et C toujours sombres, B selon sa variante.
    var schema: ColorScheme
    /// Apparence a imposer a la fenetre ; `nil` suit le systeme (B en Auto).
    var schemaImpose: ColorScheme?

    var normal: Color
    var attention: Color
    var tendu: Color
    var critique: Color

    /// Couleur d'un niveau ; sans niveau (le CPU, qui n'a pas de seuil),
    /// l'accent.
    func couleur(_ n: Niveau?) -> Color {
        switch n {
        case nil: return accent
        case .normal: return normal
        case .attention: return attention
        case .tendu: return tendu
        case .critique: return critique
        }
    }

    /// Fond d'un bouton principal, en degrade (`boutonFond`).
    var boutonDegrade: LinearGradient {
        LinearGradient(colors: boutonFond, startPoint: .leading, endPoint: .trailing)
    }

    /// Fond uni d'un bouton principal ou d'une case cochee.
    var boutonUni: Color { boutonFond[0] }

    /// Couleur de « a verifier », la meme dans Espace disque et Applications
    /// et dans les trois themes.
    var aVerifier: Color { tendu }

    /// Couleur du verdict : celle de son niveau, sauf CORRECT, en neutre
    /// (`Niveau.verdictNeutre`).
    func couleurVerdict(_ n: Niveau) -> Color {
        n.verdictNeutre ? secondaire : couleur(n)
    }

    static func pour(_ r: ReglagesApparence, schema: ColorScheme) -> Palette {
        switch r.theme {
        case .cartesSombres: return cartesSombres(r.accent)
        case .clairEpure:
            switch r.apparence {
            case .auto: return schema == .dark ? clairEpureSombre(impose: nil) : clairEpureClair(impose: nil)
            case .clair: return clairEpureClair(impose: .light)
            case .sombre: return clairEpureSombre(impose: .dark)
            }
        case .consoleNeon: return consoleNeon(r.couleur)
        }
    }

    // MARK: A — Cartes sombres

    private static func cartesSombres(_ accent: AccentCartes) -> Palette {
        // Le fond des boutons reprend le degrade en plus fonce : le texte
        // du fond y etait lisible au calcul mais pas a l'oeil (noir sur bleu).
        let (couleur, degrade, bouton): (Color, [Color], [Color]) = {
            switch accent {
            case .indigo: return (Color(hex: 0x8190FF), [Color(hex: 0x5B6CFF), Color(hex: 0xB46BFF)],
                                  [Color(hex: 0x4351E0), Color(hex: 0x8547D9)])
            case .violet: return (Color(hex: 0xB18CFF), [Color(hex: 0x8B5CFF), Color(hex: 0xE46BFF)],
                                  [Color(hex: 0x6E3FE0), Color(hex: 0xA63FD0)])
            case .cyan: return (Color(hex: 0x4FD4F5), [Color(hex: 0x1FB6E8), Color(hex: 0x5B8CFF)],
                                [Color(hex: 0x0E7FA8), Color(hex: 0x3F5FE0)])
            }
        }()
        return Palette(
            fond: Color(hex: 0x0D1020), fondHalo: Color(hex: 0x1D2440),
            surface: Color.white.opacity(0.05), creux: Color.white.opacity(0.04),
            bordure: Color.white.opacity(0.08),
            texte: Color(hex: 0xE8ECFF), secondaire: Color(hex: 0x9AA3C7),
            accent: couleur, degrade: degrade, boutonFond: bouton, boutonTexte: .white,
            ombre: Color.black.opacity(0.25),
            mono: false, lueur: false, schema: .dark, schemaImpose: .dark,
            normal: Color(hex: 0x3DDC97), attention: Color(hex: 0xFFD166),
            tendu: Color(hex: 0xFF9F43), critique: Color(hex: 0xFF6B6B))
    }

    // MARK: B — Clair epure

    private static func clairEpureClair(impose: ColorScheme?) -> Palette {
        Palette(
            fond: Color(hex: 0xF5F6F8), fondHalo: Color(hex: 0xF5F6F8),
            surface: .white, creux: Color(hex: 0xE7E9EE), bordure: Color(hex: 0xE4E6EB),
            texte: Color(hex: 0x1C1D21), secondaire: Color(hex: 0x5F6370),
            accent: Color(hex: 0x4B55D6), degrade: [Color(hex: 0x4B55D6), Color(hex: 0x7B84FF)],
            boutonFond: [Color(hex: 0x4B55D6)], boutonTexte: .white,
            ombre: Color.black.opacity(0.08),
            mono: false, lueur: false, schema: .light, schemaImpose: impose,
            normal: Color(hex: 0x1A7F4E), attention: Color(hex: 0x8A5A00),
            tendu: Color(hex: 0xB25500), critique: Color(hex: 0xCC2B2B))
    }

    private static func clairEpureSombre(impose: ColorScheme?) -> Palette {
        Palette(
            fond: Color(hex: 0x161618), fondHalo: Color(hex: 0x161618),
            surface: Color(hex: 0x232326), creux: Color(hex: 0x2C2C30), bordure: Color.white.opacity(0.08),
            texte: Color(hex: 0xF2F2F5), secondaire: Color(hex: 0xA0A0AB),
            accent: Color(hex: 0x8B93FF), degrade: [Color(hex: 0x6E78FF), Color(hex: 0x9BA2FF)],
            boutonFond: [Color(hex: 0x545CE0)], boutonTexte: .white,
            ombre: Color.black.opacity(0.35),
            mono: false, lueur: false, schema: .dark, schemaImpose: impose,
            normal: Color(hex: 0x34C77B), attention: Color(hex: 0xFFD60A),
            tendu: Color(hex: 0xFF9F0A), critique: Color(hex: 0xFF6961))
    }

    // MARK: C — Console neon

    private static func consoleNeon(_ couleur: CouleurConsole) -> Palette {
        // Teinte propre a chaque couleur : accent, texte, secondaire, bordure,
        // surface. Le niveau normal est l'accent (neutre dans la console).
        let t: (accent: UInt32, texte: UInt32, secondaire: UInt32, bordure: UInt32, surface: UInt32,
                attention: UInt32, tendu: UInt32) = {
            switch couleur {
            case .vert: return (0x39FF9C, 0xB8F7D4, 0x5F9B7D, 0x143A27, 0x0B1410, 0xFFE14D, 0xFF8C3A)
            // Sur un accent ambre, l'attention passe au jaune pale et le
            // tendu a l'orange vif pour rester distincts de l'accent.
            case .ambre: return (0xFFB000, 0xFFE3A8, 0xA8833F, 0x3A2A0F, 0x14100A, 0xFFF27A, 0xFF7A2E)
            case .bleu: return (0x4CC9FF, 0xBFE8FF, 0x6290B0, 0x12304A, 0x0A1018, 0xFFE14D, 0xFF8C3A)
            }
        }()
        let accent = Color(hex: t.accent)
        return Palette(
            fond: Color(hex: 0x07090C), fondHalo: Color(hex: 0x07090C),
            surface: Color(hex: t.surface), creux: Color(hex: t.surface), bordure: Color(hex: t.bordure),
            texte: Color(hex: t.texte), secondaire: Color(hex: t.secondaire),
            accent: accent, degrade: [accent, accent.opacity(0.55)],
            boutonFond: [accent], boutonTexte: Color(hex: 0x07090C), ombre: .clear,
            mono: true, lueur: true, schema: .dark, schemaImpose: .dark,
            normal: accent, attention: Color(hex: t.attention),
            tendu: Color(hex: t.tendu), critique: Color(hex: 0xFF5C6C))
    }
}

extension Color {
    /// Couleur sRGB depuis `0xRRGGBB`.
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

private struct ClePalette: EnvironmentKey {
    static let defaultValue = Palette.pour(
        ReglagesApparence(theme: nil, accent: nil, apparence: nil, couleur: nil), schema: .light)
}

private struct CleFenetreVisible: EnvironmentKey {
    static let defaultValue = true
}

private struct CleLangue: EnvironmentKey {
    static let defaultValue = Langue.courante
}

private struct CleReglagesApparence: EnvironmentKey {
    static let defaultValue = ReglagesApparence(theme: nil, accent: nil, apparence: nil, couleur: nil)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[ClePalette.self] }
        set { self[ClePalette.self] = newValue }
    }

    /// La fenetre principale est visible a l'ecran (pose par `ContentView`) :
    /// les animations continues s'arretent quand elle ne l'est pas. Faux
    /// aussi dans un onglet masque, qui n'est pas a l'ecran non plus.
    var fenetreVisible: Bool {
        get { self[CleFenetreVisible.self] }
        set { self[CleFenetreVisible.self] = newValue }
    }

    /// Langue de l'interface (pose par `ContentView`). Les vues qui gardent
    /// un etat la lisent et recreent dessous la vue du theme quand elle
    /// change : ses textes sont construits par `tr`, hors de SwiftUI.
    var langue: Langue {
        get { self[CleLangue.self] }
        set { self[CleLangue.self] = newValue }
    }

    var reglagesApparence: ReglagesApparence {
        get { self[CleReglagesApparence.self] }
        set { self[CleReglagesApparence.self] = newValue }
    }
}
