import AppKit
import MonitorApp
import SwiftUI

/// Onglet Explorateur : le contenu du dossier personnel, par taille.
///
/// Une taille `minimum` s'affiche « ≥ X », jamais comme exacte ; un dossier refuse
/// ne montre jamais 0. La Corbeille est la seule suppression, et chaque
/// confirmation rappelle que l'espace n'est libere qu'en la videant.
struct ExplorateurView: View {
    @ObservedObject var modele: ExplorateurModele
    let ouvrirEspaceDisque: () -> Void
    @State private var selection: String?
    @State private var aJeter: Noeud?
    /// Titre garde a part : `aJeter` repasse a nil au rejet, le titre ne doit pas clignoter.
    @State private var titreDialogue = ""

    var body: some View {
        Group {
            if modele.phase == .accueil {
                accueil
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    entete
                    liste
                    Divider()
                    barreActions
                }
                .padding(.vertical)
            }
        }
        .confirmationDialog(
            titreDialogue,
            isPresented: Binding(get: { aJeter != nil }, set: { if !$0 { aJeter = nil } }),
            titleVisibility: .visible,
            presenting: aJeter
        ) { noeud in
            Button("Mettre à la Corbeille", role: .destructive) {
                let id = noeud.id
                Task {
                    await modele.jeter(id)
                    // Retire de l'arbre : la selection ne doit pas rester sur une ligne disparue.
                    if modele.courant?.enfants.contains(where: { $0.id == id }) != true { selection = nil }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("L'espace ne sera libéré qu'en vidant la Corbeille.")
        }
        .onChange(of: modele.courant?.id) { _ in selection = nil }
    }

    // MARK: - Accueil

    private var accueil: some View {
        VStack(spacing: 12) {
            Text("Explorateur de disque").font(.title2)
            Text("Le parcours de votre dossier personnel peut durer plusieurs minutes. "
                 + "macOS peut vous demander l'accès au Bureau, aux Documents et aux Téléchargements.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 480)
            Button("Analyser mon dossier personnel") { modele.analyser() }
                .buttonStyle(.borderedProminent)
            Button("Accès complet au disque…") {
                if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - En-tete

    private var entete: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                filAriane
                Spacer()
                if case .enCours = modele.phase {
                    Button("Arrêter") { modele.arreter() }
                } else {
                    Button("Analyser à nouveau") { modele.analyser() }
                }
            }
            switch modele.phase {
            case let .enCours(termines, total, dossier):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(termines)/\(total) · \(dossier)")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            case .arrete:
                Text("Analyse interrompue : les tailles affichées sont partielles.")
                    .font(.caption).foregroundStyle(.orange)
            default:
                EmptyView()
            }
        }
        .padding(.horizontal)
    }

    private var filAriane: some View {
        HStack(spacing: 4) {
            Button("~") { modele.remonter(a: -1) }.buttonStyle(.link)
            ForEach(Array(nomsChemin.enumerated()), id: \.offset) { index, nom in
                Text("›").foregroundStyle(.secondary)
                if index == nomsChemin.count - 1 {
                    Text(nom).fontWeight(.semibold)
                } else {
                    Button(nom) { modele.remonter(a: index) }.buttonStyle(.link)
                }
            }
        }
    }

    /// Noms des dossiers du chemin courant, resolus depuis la racine.
    private var nomsChemin: [String] {
        var noms: [String] = []
        var noeud = modele.racine
        for id in modele.chemin {
            guard let enfant = noeud?.enfants.first(where: { $0.id == id }) else { break }
            noms.append(enfant.nom)
            noeud = enfant
        }
        return noms
    }

    // MARK: - Liste

    @ViewBuilder private var liste: some View {
        if let courant = modele.courant {
            let plusGros = courant.enfants.map(\.taille).max() ?? 0
            List(selection: $selection) {
                ForEach(courant.enfants) { noeud in
                    VStack(alignment: .leading, spacing: 2) {
                        LigneNoeud(noeud: noeud, plusGros: plusGros,
                                   ouvrir: { modele.ouvrir(noeud.id) })
                        if let message = modele.messages[noeud.id] {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(noeud.id)
                }
                if let message = modele.messages[courant.id] {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Spacer()
        }
    }

    // MARK: - Actions

    private var noeudSelectionne: Noeud? {
        guard let selection else { return nil }
        return modele.courant?.enfants.first { $0.id == selection }
    }

    private var barreActions: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let noeud = noeudSelectionne {
                let action = modele.action(pour: noeud)
                Button("Afficher dans le Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([noeud.url])
                }
                switch action {
                case .corbeille:
                    Button("Mettre à la Corbeille") {
                        titreDialogue = "Mettre « \(noeud.nom) » (\(formaterTaille(noeud))) à la Corbeille ?"
                        aJeter = noeud
                    }
                case .gereParCatalogue:
                    Text("Géré dans Espace disque").foregroundStyle(.secondary)
                    Button("Ouvrir Espace disque") { ouvrirEspaceDisque() }
                case .afficherSeulement(let raison):
                    Button("Mettre à la Corbeille") {}.disabled(true)
                    Text(raison.explication).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Sélectionnez un élément.").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal)
    }
}

private struct LigneNoeud: View {
    let noeud: Noeud
    let plusGros: Int64
    let ouvrir: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icone).foregroundStyle(.secondary).frame(width: 18)
            Text(noeud.nom).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 140, alignment: .leading)
            barre.frame(width: 140, height: 8)
            taille.frame(minWidth: 170, alignment: .trailing)
            Spacer(minLength: 0)
            if noeud.estNavigable {
                Button(action: ouvrir) { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if noeud.estNavigable { ouvrir() } }
    }

    private var icone: String {
        switch noeud.genre {
        case .dossier: return "folder"
        case .paquet: return "shippingbox"
        case .fichier: return "doc"
        case .autres: return "ellipsis.circle"
        case .nuage: return "icloud"
        }
    }

    @ViewBuilder private var barre: some View {
        if plusGros > 0, noeud.taille > 0 {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.6))
                    .frame(width: max(2, geo.size.width * CGFloat(noeud.taille) / CGFloat(plusGros)))
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var taille: some View {
        if noeud.etat == .enCours {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Mesure en cours…").font(.caption).foregroundStyle(.secondary)
            }
        } else if noeud.genre == .nuage {
            Text("Stockage en ligne — non analysé").font(.caption).foregroundStyle(.secondary)
        } else if noeud.etat == .accesRefuse {
            Text("Accès refusé par macOS").font(.caption).foregroundStyle(.orange)
        } else if noeud.etat == .illisible {
            Text("Taille inconnue").font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                Text(formaterTaille(noeud)).monospacedDigit()
                if noeud.etat == .incomplet {
                    Text("incomplet").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}

/// Unites decimales, jamais « Zero » ; « ≥ » si la taille n'est qu'un minimum.
private func formaterTaille(_ noeud: Noeud) -> String {
    // Une mesure en cours n'a pas de taille : jamais un nombre.
    if noeud.etat == .enCours { return "mesure en cours" }
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    let texte = f.string(fromByteCount: noeud.taille)
    return noeud.minimum ? "≥ " + texte : texte
}
