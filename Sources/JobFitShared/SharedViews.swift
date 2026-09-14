import JobFitKit
import SwiftUI

// Views both the Mac and the iPhone app show. One copy, so a fix to one is a fix to both.

/// A spinner with a count, not just a spinner.
///
/// Without the number there is no way to tell work that is slow from work that has stopped, and
/// "it just keeps loading" is not a report anyone can act on. Extraction is three model calls
/// and takes a few seconds; anything past that is worth saying out loud.
struct WorkingPanel: View {
    let message: String
    @State private var elapsed = 0

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(message).foregroundStyle(.secondary)
            Text("\(elapsed)s")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
            if elapsed > 45 {
                Text("This is taking longer than it should. Console.app, filtered on \"JobFit\", shows what step it is on.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(tick) { _ in elapsed += 1 }
    }
}

/// Which of the posting's requirements the documents already prove (option A).
///
/// The first version listed every name and every point as its own card with two passages each:
/// 48 cards for one RemoteOK posting, and the user could not tell what the section was for. This
/// leads with one sentence of purpose and a count, gives one card per requirement point with the
/// names inside it as small marks, and keeps passages folded until asked for.
struct PointChecksView: View {
    @Bindable var model: ReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("How your documents compare")
                    .font(.headline)
                Spacer()
                Button(model.pointChecks.isEmpty ? "Check against my documents" : "Check again") {
                    Task { await model.checkPoints() }
                }
                .disabled(model.pointProgress?.hasPrefix("Checking") == true)
            }
            Text("Before you tailor: which of this posting's requirements your documents already prove, and which they do not. Nothing here changes your resume.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let progress = model.pointProgress {
                Text(progress).font(.caption).foregroundStyle(.secondary)
            }

            if !model.pointChecks.isEmpty {
                Text(summary)
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(model.pointChecks.filter { !$0.point.isPreferred }) { PointCard(check: $0, passages: model.passages) }
                let preferred = model.pointChecks.filter(\.point.isPreferred)
                if !preferred.isEmpty {
                    Text("Preferred").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                    ForEach(preferred) { PointCard(check: $0, passages: model.passages) }
                }
            }
        }
    }

    private var summary: String {
        let outcomes = model.pointChecks.map(PointCard.outcome)
        let count = { (o: PointCard.Outcome) in outcomes.filter { $0 == o }.count }
        var parts = ["\(count(.shown)) shown in your documents"]
        if count(.partly) > 0 { parts.append("\(count(.partly)) partly shown") }
        parts.append("\(count(.notShown)) not shown")
        if count(.yours) > 0 { parts.append("\(count(.yours)) yours to judge") }
        return "\(model.pointChecks.count) requirements: " + parts.joined(separator: ", ") + "."
    }
}

struct PointCard: View {
    let check: ReviewModel.PointCheck
    let passages: [String: String]

    enum Outcome { case shown, partly, notShown, yours }

    static func outcome(_ check: ReviewModel.PointCheck) -> Outcome {
        let results = check.results
        if results.contains(where: { $0.classification == .yourCall }) { return .yours }
        let shown = results.filter { $0.classification == .evidenced }.count
        if shown == results.count { return .shown }
        return shown == 0 ? .notShown : .partly
    }

    private var badge: (String, Color) {
        switch Self.outcome(check) {
        case .shown: ("Shown", .green)
        case .partly: ("Partly shown", .yellow)
        case .notShown: ("Not shown", .secondary)
        case .yours: ("Yours to judge", .blue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(check.point.text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(badge.0).font(.caption.weight(.semibold)).foregroundStyle(badge.1)
            }
            if !check.point.named.isEmpty {
                HStack(spacing: 10) {
                    ForEach(check.results, id: \.skill) { result in
                        Label(result.skill, systemImage: mark(result).0)
                            .font(.caption2)
                            .foregroundStyle(mark(result).1)
                            .help(mark(result).2)
                    }
                }
            }
            let quoted = check.results.flatMap(\.evidenceIds).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if !quoted.isEmpty {
                DisclosureGroup("Passages") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(quoted.prefix(3), id: \.self) { id in
                            if let text = passages[id] {
                                Text("\u{201C}\(text.prefix(220))\(text.count > 220 ? "…" : "")\u{201D}")
                                    .font(.caption2).italic().foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .font(.caption2)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: .rect(cornerRadius: 6))
    }

    /// "Not confirmed" rather than "Claimed, but could not be verified", which read as though the
    /// user had claimed it. The model suggested it; no passage proved it.
    private func mark(_ result: SkillResult) -> (String, Color, String) {
        switch result.classification {
        case .evidenced: ("checkmark", .green, "Shown in your documents")
        case .notEvidenced where result.wasDowngraded:
            ("questionmark", .orange, "Not confirmed: the model thought so, but no passage in your documents proves it")
        case .notEvidenced: ("xmark", .secondary, "Not shown in your documents")
        case .yourCall: ("person", .blue, "Yours to judge")
        }
    }
}

struct FailurePanel: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text(message)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 480)
            Button("Back", action: retry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
