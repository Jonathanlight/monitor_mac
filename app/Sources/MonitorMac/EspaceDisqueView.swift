import AppKit
import MonitorApp
import SwiftUI

/// Onglet Espace disque : la seule vue qui observe le modele.
///
/// Elle construit la presentation (le volume en tete, puis une ligne par
/// emplacement) et la passe, en valeur, a la vue du theme. Elle garde ce qui
/// doit survivre a un changement de theme (« a mesure », la ligne a
/// confirmer) et pose une seule fois le dialogue de nettoyage, que chaque
/// theme declenche avec son propre bouton (spec étape 2 §4.2).
///
/// Une mesure manquante ne s'affiche jamais 0 : la presentation le dit
/// (squelette, « Plus rien », refus, illisible). Chaque nettoyage se confirme
/// en reprenant l'explication de l'entree et le montant recuperable connu.
struct EspaceDisqueView: View {
    @ObservedObject var modele: EspaceDisqueModele
    /// Premiere apparition seulement : changer d'onglet ne relance pas la mesure.
    @State private var aMesure = false
    @State private var aNettoyer: Emplacement.ID?

    @Environment(\.reglagesApparence) private var reglages

    static let reglagesAccesComplet =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")

    var body: some View {
        let presentation = PresentationEspaceDisque(
            lignes: modele.lignes, volume: modele.volume, noteVolume: modele.noteVolume,
            mesureLe: modele.mesureLe, peutNettoyer: modele.peutNettoyer, maintenant: Date())
        let actions = ActionsEspaceDisque(
            mesurer: { Task { await modele.mesurerTout() } },
            nettoyer: { aNettoyer = $0 },
            afficher: afficher,
            ouvrirReglages: {
                if let url = Self.reglagesAccesComplet { NSWorkspace.shared.open(url) }
            })
        let cible = aNettoyer.flatMap { id in presentation.lignes.first { $0.id == id } }
        Group {
            switch reglages.theme {
            case .cartesSombres: EspaceDisqueCartes(p: presentation, actions: actions)
            case .clairEpure: EspaceDisqueClair(p: presentation, actions: actions)
            case .consoleNeon: EspaceDisqueConsole(p: presentation, actions: actions)
            }
        }
        .task {
            guard !aMesure else { return }
            aMesure = true
            await modele.mesurerTout()
        }
        .confirmationDialog(
            "Nettoyer « \(cible?.libelle ?? "") » ?",
            isPresented: Binding(get: { cible != nil }, set: { if !$0 { aNettoyer = nil } }),
            titleVisibility: .visible,
            presenting: cible
        ) { ligne in
            Button("Nettoyer", role: .destructive) {
                let id = ligne.id
                Task { await modele.nettoyer(id) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { ligne in
            Text(ligne.messageConfirmation)
        }
    }

    private func afficher(_ id: Emplacement.ID) {
        guard let ligne = modele.lignes.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting(ligne.emplacement.racines)
    }
}

/// Ce que les vues de theme peuvent declencher ; la logique et les textes
/// des dialogues restent dans le conteneur.
struct ActionsEspaceDisque {
    let mesurer: () -> Void
    /// Demande la confirmation du nettoyage de cette ligne.
    let nettoyer: (Emplacement.ID) -> Void
    let afficher: (Emplacement.ID) -> Void
    let ouvrirReglages: () -> Void
}

// MARK: Mise en forme commune aux trois themes

extension PresentationEspaceDisque.EnteteVolume {
    /// Pourcentage occupe, arrondi par defaut (un disque plein a 99,6 % ne
    /// s'ecrit pas « 100 % ») ; nil si le total est inconnu.
    var pourcentage: String? {
        fraction.map { "\(Int((max(0, min(1, $0)) * 100).rounded(.down))) %" }
    }
}

extension PresentationEspaceDisque.TotalRecuperable {
    /// Le montant tel qu'il s'ecrit apres « Récupérable repéré » ; nil sans
    /// total (rien de connu) ou pendant la mesure (squelette, pas de chiffre).
    var montant: String? {
        switch self {
        case .aucun, .enMesure: return nil
        case .exact(let t): return t
        case .auMoins(let t): return "au moins \(t)"
        }
    }
}

extension Palette {
    /// Couleur du message d'un nettoyage selon son issue ; secondaire sans
    /// statut. Les trois tiennent 4,5:1 sur le fond et la surface.
    func couleur(_ statut: StatutNettoyage?) -> Color {
        switch statut {
        case nil: return secondaire
        case .succes: return normal
        case .succesPartiel: return attention
        case .echec: return critique
        }
    }

    /// Couleur de la pastille de risque.
    func couleur(_ risque: PresentationEspaceDisque.RisqueAffiche) -> Color {
        switch risque {
        case .sur: return normal
        case .aVerifier: return tendu
        case .lectureSeule: return secondaire
        }
    }
}

extension StatutNettoyage {
    /// Symbole devant le message d'un nettoyage (A et B).
    var symbole: String {
        switch self {
        case .succes: return "checkmark.circle.fill"
        case .succesPartiel: return "exclamationmark.triangle.fill"
        case .echec: return "xmark.octagon.fill"
        }
    }
}
