import AppKit
import MonitorApp
import SwiftUI

/// Onglet Espace disque : le volume en tete, puis une ligne par emplacement.
///
/// Une mesure manquante ne s'affiche jamais 0 : `nil` = indicateur, `.absent`
/// = « Plus rien », `.accesRefuse` et `.illisible` disent leur cause. Chaque
/// nettoyage se confirme en reprenant l'explication de l'entree et le montant
/// recuperable connu.
struct EspaceDisqueView: View {
    @ObservedObject var modele: EspaceDisqueModele
    /// Premiere apparition seulement : changer d'onglet ne relance pas la mesure.
    @State private var aMesure = false
    @State private var aNettoyer: EspaceDisqueModele.Ligne?

    static let reglagesAccesComplet =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")

    private static let nomVolume: String = {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "Disque"
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            entete
            List(modele.lignes) { ligne in
                LigneView(ligne: ligne, modele: modele, demander: { aNettoyer = $0 })
            }
            // Le fond du theme, pas celui, opaque, de la liste systeme (spec §5.8).
            .scrollContentBackground(.hidden)
        }
        .padding(.vertical)
        .task {
            guard !aMesure else { return }
            aMesure = true
            await modele.mesurerTout()
        }
        .confirmationDialog(
            "Nettoyer « \(aNettoyer?.emplacement.libelle ?? "") » ?",
            isPresented: Binding(get: { aNettoyer != nil }, set: { if !$0 { aNettoyer = nil } }),
            titleVisibility: .visible,
            presenting: aNettoyer
        ) { ligne in
            Button("Nettoyer", role: .destructive) {
                let id = ligne.id
                Task { await modele.nettoyer(id) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { ligne in
            Text(Self.texteConfirmation(ligne))
        }
    }

    static func texteConfirmation(_ ligne: EspaceDisqueModele.Ligne) -> String {
        var texte = ligne.emplacement.explication
        if ligne.emplacement.action == .supprimerContenu {
            // Recuperable = occupe pour ces entrees (spec 8.1) ; pas de mesure, pas de montant.
            if case .octets(let n) = ligne.occupe { texte += " Espace libéré : \(formater(n))." }
        } else if let r = ligne.recuperable {
            let montant = formater(r)
            texte += ligne.emplacement.partiel
                ? " Récupérable : une partie de \(montant)."
                : " Récupérable : \(montant)."
        } else if ligne.emplacement.partiel {
            texte += " Une partie seulement sera récupérée."
        }
        return texte
    }

    private var entete: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Self.nomVolume).font(.headline)
                Spacer()
                Button("Mesurer à nouveau") { Task { await modele.mesurerTout() } }
            }
            if let v = modele.volume, v.total > 0 {
                ProgressView(value: Double(v.total - v.libre), total: Double(v.total))
                Text("\(formater(v.libre)) libres sur \(formater(v.total))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Espace du volume inconnu").font(.caption).foregroundStyle(.secondary)
            }
            if let note = modele.noteVolume {
                Text(note).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal)
    }

    private struct LigneView: View {
        let ligne: EspaceDisqueModele.Ligne
        let modele: EspaceDisqueModele
        let demander: (EspaceDisqueModele.Ligne) -> Void

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ligne.emplacement.libelle)
                    Text(ligne.emplacement.explication)
                        .font(.caption).foregroundStyle(.secondary)
                    if let message = ligne.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    taille
                    if let r = ligne.recuperable, case .octets? = ligne.occupe {
                        Text("récupérable : \(formater(r))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if ligne.emplacement.partiel {
                        Text("une partie seulement").font(.caption).foregroundStyle(.secondary)
                    }
                }
                pastille
                bouton
            }
            .padding(.vertical, 2)
        }

        @ViewBuilder private var taille: some View {
            switch ligne.occupe {
            case nil:
                ProgressView().controlSize(.small)
            case .octets(let n)?:
                Text(formater(n)).monospacedDigit()
            case .absent?:
                Text("Plus rien à cet emplacement").font(.caption).foregroundStyle(.secondary)
            case .accesRefuse?:
                Text("Accès refusé par macOS").font(.caption).foregroundStyle(.orange)
            case .illisible?:
                Text("Taille inconnue").font(.caption).foregroundStyle(.orange)
            }
        }

        private var pastille: some View {
            let (texte, couleur): (String, Color) = switch ligne.emplacement.risque {
            case .sur: ("sûr", .green)
            case .aVerifier: ("à vérifier", .orange)
            case .lectureSeule: ("lecture seule", .gray)
            }
            return Text(texte)
                .font(.caption2)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(couleur.opacity(0.2), in: Capsule())
        }

        @ViewBuilder private var bouton: some View {
            if ligne.emplacement.action == .afficherDansFinder {
                Button("Afficher") {
                    NSWorkspace.shared.activateFileViewerSelecting(ligne.emplacement.racines)
                }
            } else if ligne.occupe == .accesRefuse {
                Button("Réglages…") {
                    if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
                }
            } else if ligne.occupe == .absent {
                EmptyView()
            } else if ligne.actionEnCours {
                ProgressView().controlSize(.small)
            } else {
                Button("Nettoyer") { demander(ligne) }
                    .disabled(!modele.peutNettoyer(ligne.id))
            }
        }
    }
}

/// Meme rendu que les messages du modele (unites decimales, jamais « Zero »).
private func formater(_ octets: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: octets)
}
