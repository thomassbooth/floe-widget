import FloeWidgetCore
import SwiftUI

/// Names the job of the rows below it and says how far it is. A finished
/// one also says how much of it floe saw for itself.
struct JobHeading: View {
    let entry: Entry
    let isOpen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(Color.quiet)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(entry.job?.name ?? "")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(entry.progress)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(entry.progressStatus?.color ?? .quiet)
                        .layoutPriority(1)
                }
                if let proof = entry.proof {
                    Text(proof)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.quiet)
                        .padding(.top, 2)
                }
            }
            .lineLimit(1)
        }
        .padding(.leading, 8)
        // In line with the statuses of the rows, which have an arrow beside them.
        .padding(.trailing, 28)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((["Job " + (entry.job?.name ?? ""), entry.progress, entry.proof] as [String?]).compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(isOpen ? "Hides its agents" : "Shows its agents")
        .accessibilityAddTraits(.isHeader)
    }

    private var help: String {
        // floe says what "shown" means where it prints the proof.
        let proof = entry.proof.map { "floe's proof: \($0). \"floe job proof \(entry.job?.name ?? "")\" has all of it" }
        let goal = entry.job?.goal.map { shortened($0, to: 400) }
        return ([goal, proof] as [String?]).compactMap { $0 }.joined(separator: "\n")
    }
}
