import MonitorCore
import SwiftUI

/// Le verdict et les phrases qui l'expliquent.
///
/// Le verdict se derive du maximum des severites : un bandeau non vert a donc
/// toujours au moins un diagnostic pour le justifier, par construction. On
/// affiche les deux ensemble parce que l'un sans l'autre a deja fait des
/// degats — un bandeau inexplique dans le script, un diagnostic invisible dans
/// le verdict.
struct DiagnosticView: View {
    let verdict: VerdictLabel
    let diagnostics: [Diagnostic]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(couleur(verdict.level)).frame(width: 10, height: 10)
                Text(verdict.rawValue)
                    .font(.headline)
                    .foregroundStyle(couleur(verdict.level))
            }

            ForEach(diagnostics, id: \.code) { d in
                HStack(alignment: .top, spacing: 6) {
                    Text(d.code)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: 160, alignment: .leading)
                    Text(d.message)
                        .font(.callout)
                        .foregroundStyle(couleur(d.severity))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private func couleur(_ severity: Int) -> Color {
        switch severity {
        case 0: return .green
        case 1: return .primary
        case 2: return .orange
        default: return .red
        }
    }
}
